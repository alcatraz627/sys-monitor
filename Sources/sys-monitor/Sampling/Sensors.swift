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
    enum Part: String, CaseIterable, Sendable { case cpu, gpu, ssd, wifi, battery, airLeft, airRight, shell }
    struct Heat: Equatable, Sendable { var average: Double; var hottest: Double; var count: Int }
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

    /// The part a sensor sits on, from the first letters of its name.
    static func part(of key: String) -> Part? {
        switch key.prefix(2) {
        case "Tp", "Te", "Tm": return .cpu
        case "Tg":             return .gpu
        case "TH":             return .ssd
        case "TW":             return .wifi
        case "TB":             return key.hasSuffix("T") ? .battery : nil
        case "Ts":             return key.hasSuffix("P") ? .shell : nil
        default:               return key == "TaLP" ? .airLeft : key == "TaRF" ? .airRight : nil
        }
    }

    /// What several sensors on one part say. A sensor that is asleep reads zero or nonsense.
    static func heat(_ values: [Double]) -> Heat? {
        let good = values.filter { $0 > 5 && $0 < 130 }
        guard let top = good.max() else { return nil }
        return Heat(average: good.reduce(0, +) / Double(good.count), hottest: top, count: good.count)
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
        for (part, sensors) in parts { r.heat[part] = SensorReading.heat(sensors.compactMap(value)) }
        r.fans = fans.compactMap { f in value(f.now).map { .init(rpm: $0, least: f.least, most: f.most) } }
        r.draw = draw.flatMap(value).flatMap { $0 > 0.05 && $0 < 1_000 ? $0 : nil }
        r.input = input.flatMap(value).flatMap { $0 > 0.05 && $0 < 1_000 ? $0 : nil }
        return r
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
    /// The last ten minutes of each part, kept while the app runs so that a tab opened again has a line to show.
    private(set) var past: [SensorReading.Part: RingBuffer] = [:]
    private(set) var pastDraw = RingBuffer(windowSeconds: 600)
    private(set) var pastFan = RingBuffer(windowSeconds: 600)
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

    func stop() { task?.cancel(); task = nil }

    private func take(_ r: SensorReading, at t: TimeInterval) {
        for (part, h) in r.heat { past[part, default: RingBuffer(windowSeconds: 600)].append(.init(timestamp: t, value: h.average)) }
        if let w = r.draw { pastDraw.append(.init(timestamp: t, value: w)) }
        if !r.fans.isEmpty { pastFan.append(.init(timestamp: t, value: r.fans.map(\.rpm).reduce(0, +) / Double(r.fans.count))) }
        now = r
    }

    /// Ten made-up minutes that end in this reading.
    private func fill(_ f: SensorReading) {
        (past, pastDraw, pastFan) = ([:], RingBuffer(windowSeconds: 600), RingBuffer(windowSeconds: 600))
        for i in 0...300 {
            let sway = sin(Double(i) / 21) * 0.05 + sin(Double(i) / 6) * 0.015 - Double(300 - i) / 300 * 0.14
            var r = f
            for (p, h) in f.heat { r.heat[p] = .init(average: h.average * (1 + (p == .cpu || p == .gpu ? sway : sway / 5)), hottest: h.hottest, count: h.count) }
            r.draw = f.draw.map { $0 * (1 + sway * 2) }
            r.fans = f.fans.map { .init(rpm: $0.rpm * (1 + sway), least: $0.least, most: $0.most) }
            take(i == 300 ? f : r, at: Double(i) * 2)
        }
    }
}
