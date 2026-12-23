import Foundation
import IOKit

/// The Mac's own sensors: how warm its parts are, how fast the fans turn and
/// what the whole machine draws.
///
/// They come from the controller that runs the fans, which any app may read.
/// Which sensors there are differs from one chip to the next and is written
/// down nowhere, so the first look asks for the list and keeps the ones whose
/// name says what they sit on. The rest are left out, not guessed at.
struct SensorReading: Equatable, Sendable {
    enum Part: String, CaseIterable, Sendable { case cpu, gpu, fabric, power, board, charger, ssd, wifi, battery, display, airLeft, airRight, shell }
    /// Every sensor on one part, in the order the Mac lists them. One that is asleep is 0.
    struct Heat: Equatable, Sendable {
        var spots: [Double]
        private var awake: [Double] { spots.filter { $0 > 0 } }
        var count: Int { awake.count }
        var average: Double { awake.reduce(0, +) / Double(max(awake.count, 1)) }
        var hottest: Double { spots.max() ?? 0 }
        var coolest: Double { awake.min() ?? 0 }
    }
    struct Fan: Equatable, Sendable {
        var rpm: Double, least: Double, most: Double
        /// 0 at rest or at its slowest, 1 at its fastest.
        var share: Double { most > least ? min(max((rpm - least) / (most - least), 0), 1) : 0 }
    }
    var heat: [Part: Heat] = [:]
    var fans: [Fan] = []
    /// Watts: the whole Mac, and what comes in from the charger.
    var draw: Double?
    var input: Double?
    /// The battery's own account of itself.
    struct Pack: Equatable, Sendable { var volts: Double, cycles: Int, health: Int }
    var pack: Pack?

    /// The part a sensor sits on, from the first letters of its name.
    static func part(of key: String) -> Part? {
        switch key.prefix(2) {
        case "Tp", "Te", "Tm": return .cpu
        case "Tg":             return .gpu
        case "TH":             return .ssd
        case "TW":             return .wifi
        // One power chip has 16 of these and reads the same as macOS's own "PMU tdie"
        // list. The two groups named the same way are chips on the board. An X is a group's highest.
        case "TP":             return key.dropFirst(2).first == "D" && key.last != "X" ? .power : nil
        case "TR", "TU":       return key.dropFirst(2).first == "D" && key.last != "X" ? .board : nil
        // Three rows of five up the display: the row by the hinge is the warm one, over the vents.
        case "TD":             return key.dropFirst(2).allSatisfy(\.isNumber) ? .display : nil
        case "TB":             return key.hasSuffix("T") ? .battery : nil
        case "Ts":             return key.hasSuffix("P") ? .shell : .fabric
        default:               return ["TaLP": .airLeft, "TaRF": .airRight, "TCHP": .charger][key]
        }
    }

    /// What several sensors on one part say. A sensor that is asleep reads zero or nonsense.
    static func heat(_ values: [Double]) -> Heat? {
        let spots = values.map { $0 > 5 && $0 < 130 ? $0 : 0 }
        return spots.contains { $0 > 0 } ? Heat(spots: spots) : nil
    }
}

/// Reads them. Not shared between threads: the model below owns the only one.
final class SensorReader: @unchecked Sendable {
    private struct Limits { var a: UInt16 = 0, b: UInt16 = 0; var c: UInt32 = 0, d: UInt32 = 0, e: UInt32 = 0 }
    private struct Info { var size: UInt32 = 0, type: UInt32 = 0; var attributes: UInt8 = 0 }
    /// The controller's own message, 80 bytes with these exact gaps.
    private struct Message {
        var key: UInt32 = 0
        var version: (UInt8, UInt8, UInt8, UInt8, UInt16) = (0, 0, 0, 0, 0)
        var limits = Limits()
        var info = Info()
        var padding: UInt16 = 0
        var result: UInt8 = 0, status: UInt8 = 0, command: UInt8 = 0
        var index: UInt32 = 0
        var bytes: (UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32) = (0, 0, 0, 0, 0, 0, 0, 0)
    }
    private struct Sensor { var code: UInt32; var size: UInt32; var isByte: Bool }

    private var port: io_connect_t = 0
    private var parts: [SensorReading.Part: [Sensor]] = [:]
    private var fans: [(now: Sensor, least: Double, most: Double)] = []
    private var draw: Sensor?, input: Sensor?

    /// Nil on a Mac that has no such controller or will not answer.
    init?() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0, MemoryLayout<Message>.stride == 80 else { return nil }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, 0, &port) == KERN_SUCCESS else { return nil }
        var i: UInt32 = 0
        while i < 8_000 {
            var ask = Message()
            (ask.command, ask.index) = (8, i)
            guard let answer = send(&ask) else { break }
            i += 1
            let name = Self.name(answer.key)
            if let part = SensorReading.part(of: name), let s = sensor(name), !s.isByte { parts[part, default: []].append(s) }
        }
        for n in 0..<Int(sensor("FNum").flatMap(value) ?? 0) {
            guard let now = sensor("F\(n)Ac"), let most = sensor("F\(n)Mx").flatMap(value) else { continue }
            fans.append((now, sensor("F\(n)Mn").flatMap(value) ?? 0, most))
        }
        (draw, input) = (sensor("PSTR"), sensor("PDTR"))
        if parts.isEmpty && fans.isEmpty { return nil }
    }

    deinit { if port != 0 { IOServiceClose(port) } }

    func read() -> SensorReading {
        var r = SensorReading()
        for (part, sensors) in parts { r.heat[part] = SensorReading.heat(sensors.map { value($0) ?? 0 }) }
        r.fans = fans.compactMap { f in value(f.now).map { .init(rpm: $0, least: f.least, most: f.most) } }
        r.draw = draw.flatMap(value).flatMap { $0 > 0.05 && $0 < 1_000 ? $0 : nil }
        r.input = input.flatMap(value).flatMap { $0 > 0.05 && $0 < 1_000 ? $0 : nil }
        r.pack = Self.pack()
        return r
    }

    private static func pack() -> SensorReading.Pack? {
        let s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard s != 0 else { return nil }
        defer { IOObjectRelease(s) }
        let ask = { (k: String) in IORegistryEntryCreateCFProperty(s, k as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
        guard let mv = ask("Voltage") as? Int, let cycles = ask("CycleCount") as? Int else { return nil }
        let data = ask("BatteryData") as? [String: Any]
        let now = (ask("NominalChargeCapacity") ?? data?["NominalChargeCapacity"]) as? Int, new = (ask("DesignCapacity") ?? data?["DesignCapacity"]) as? Int
        guard let now, let new, new > 0 else { return nil }
        return .init(volts: Double(mv) / 1_000, cycles: cycles, health: min(Int((Double(now) / Double(new) * 100).rounded()), 100))
    }

    private func send(_ m: inout Message) -> Message? {
        var out = Message(), size = MemoryLayout<Message>.stride
        guard IOConnectCallStructMethod(port, 2, &m, size, &out, &size) == KERN_SUCCESS, out.result == 0 else { return nil }
        return out
    }
    private func sensor(_ name: String) -> Sensor? {
        var ask = Message()
        (ask.key, ask.command) = (name.utf8.reduce(0) { $0 << 8 | UInt32($1) }, 9)
        guard let info = send(&ask)?.info else { return nil }
        let type = Self.name(info.type)
        guard type == "flt " || type == "ui8 " else { return nil }
        return Sensor(code: ask.key, size: info.size, isByte: type == "ui8 ")
    }
    private func value(_ s: Sensor) -> Double? {
        var ask = Message()
        (ask.key, ask.info.size, ask.command) = (s.code, s.size, 5)
        guard let answer = send(&ask) else { return nil }
        let v = s.isByte ? Double(answer.bytes.0 & 0xFF) : Double(Float(bitPattern: answer.bytes.0))
        return v.isFinite ? v : nil
    }
    private static func name(_ code: UInt32) -> String {
        String(decoding: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: code >> $0) }, as: UTF8.self)
    }
}

/// The readings behind the Sensors tab. Nothing is read, and the controller is
/// not even opened, until that tab is on screen, and it stops with it.
@MainActor
final class SensorModel: ObservableObject {
    static let shared = SensorModel()
    @Published private(set) var now: SensorReading?
    /// This Mac answered that it has none.
    @Published private(set) var isAbsent = false
    /// The last ten minutes, whole, so that any moment of them can be drawn again. Kept
    /// while the app runs, so a tab opened again has a line to show. About half a megabyte.
    private(set) var past: [(at: TimeInterval, reading: SensorReading)] = []
    static let window: TimeInterval = 600
    /// The piece of the drawing that is zoomed in on, in the drawing's own space.
    @Published var focus: CGRect?

    /// One figure over those ten minutes.
    func line(_ value: (SensorReading) -> Double?) -> RingBuffer {
        var b = RingBuffer(windowSeconds: Self.window)
        for p in past { if let v = value(p.reading) { b.append(.init(timestamp: p.at, value: v)) } }
        return b
    }
    /// How the Mac was, this many seconds before the newest reading.
    func reading(ago: Double) -> SensorReading? {
        guard let last = past.last else { return nil }
        let t = last.at - ago
        guard let near = past.min(by: { abs($0.at - t) < abs($1.at - t) }), abs(near.at - t) <= 6 else { return nil }
        return near.reading
    }
    static var fixture: SensorReading?

    private var reader: SensorReader?
    private var task: Task<Void, Never>?

    func start() {
        guard task == nil else { return }
        if let f = Self.fixture { return fill(f) }
        task = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let had = self.reader
                let (reader, reading) = await Task.detached(priority: .utility) { () -> (SensorReader?, SensorReading?) in
                    let r = had ?? SensorReader()
                    return (r, r?.read())
                }.value
                guard !Task.isCancelled else { return }
                self.reader = reader
                guard let reading else { self.isAbsent = true; self.task = nil; return }
                self.take(reading, at: monoSeconds())
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    func stop() { task?.cancel(); task = nil; if focus != nil { focus = nil } }

    private func take(_ r: SensorReading, at t: TimeInterval) {
        past.append((t, r))
        past.removeAll { $0.at < t - Self.window }
        now = r
    }

    /// Ten made-up minutes that end in this reading.
    private func fill(_ f: SensorReading) {
        past = []
        for i in 0...300 {
            let sway = sin(Double(i) / 21) * 0.05 + sin(Double(i) / 6) * 0.015 - Double(300 - i) / 300 * 0.14
            var r = f
            for (p, h) in f.heat { r.heat[p] = .init(spots: h.spots.map { $0 * (1 + (p == .cpu || p == .gpu ? sway : sway / 5)) }) }
            r.draw = f.draw.map { $0 * (1 + sway * 2) }
            r.fans = f.fans.map { .init(rpm: $0.rpm * (1 + sway), least: $0.least, most: $0.most) }
            take(i == 300 ? f : r, at: Double(i) * 2)
        }
    }
}
