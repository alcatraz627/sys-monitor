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
    /// Every sensor on one part, in the order the Mac lists them. One that is asleep is 0 and
    /// one that did not answer is below 0. Neither counts, so a part of only those has no average.
    struct Heat: Equatable, Sendable {
        let spots: [Double]
        let average: Double?, hottest: Double?, coolest: Double?
        init(spots: [Double]) {
            self.spots = spots
            let awake = spots.filter { $0 > 0 }
            average = awake.isEmpty ? nil : awake.reduce(0, +) / Double(awake.count)
            hottest = awake.max()
            coolest = awake.min()
        }
        /// A part of which only the average was kept: its sensors have no figure of their own.
        init(count: Int, average: Double?, hottest: Double?) {
            (spots, self.average, self.hottest, coolest) = (.init(repeating: 0, count: count), average, hottest, nil)
        }
        /// None of them answered, which is not the same as being asleep.
        var isSilent: Bool { !spots.isEmpty && spots.allSatisfy { $0 < 0 } }
        /// This one, or the whole part, did not answer.
        func silent(_ i: Int?) -> Bool { i.map { spots.indices.contains($0) && spots[$0] < 0 } ?? isSilent }
        /// One sensor, or nil when it sleeps or there is no such one.
        func one(_ i: Int) -> Double? { spots.indices.contains(i) && spots[i] > 0 ? spots[i] : nil }
    }
    struct Fan: Equatable, Sendable {
        /// Nil when it did not answer.
        var rpm: Double?
        var most: Double
        /// Of its full speed, 0 to 1.
        var share: Double { most > 0 ? min(max((rpm ?? 0) / most, 0), 1) : 0 }
        var isTurning: Bool { (rpm ?? 0) > 1 }
    }
    var heat: [Part: Heat] = [:]
    var fans: [Fan] = []
    /// Watts: the whole Mac, and what comes in from the charger.
    var draw: Double?
    var input: Double?
    /// The battery's own account of itself.
    struct Pack: Equatable, Sendable { var volts: Double, cycles: Int, health: Int }
    var pack: Pack?
    /// What else was known at that moment, so that the past is drawn whole.
    struct Levels: Equatable, Sendable {
        var charge: Int?, isPluggedIn: Bool?
        var memory: Double?, storage: Double?
        var free = "", read = "", written = ""
        /// How busy each core is, in the order the Mac counts them, and the graphics chip.
        var cores: [Double] = [], graphics: GraphicsUse?
        /// Bytes: what apps hold, what the system keeps, what is squeezed small, and all there is.
        var pools: Pools?
        /// Bytes a second, and watts of the Neural Engine.
        var diskIn: Double?, diskOut: Double?, neural: Double?, graphicsWatts: Double?
        /// Bytes a second of each network, by the name the Mac gives it.
        var nets: [String: Double] = [:]
        var links = MacLinks()
        /// What the radio itself carries, a cable's traffic left out.
        var wifiTraffic: Double? { links.wifi.flatMap { nets[$0.id] } }
    }
    struct Pools: Equatable, Sendable { var app: Double, wired: Double, squeezed: Double, all: Double }
    var levels = Levels()
    /// Parts of which only every second sensor was read.
    var halved: Set<Part> = []
    /// From a minute that was kept, which holds each part's figure and not each sensor's.
    private(set) var isKept = false
    /// Nothing was read at that moment: the Mac is drawn without a figure on it.
    private(set) var isUnread = false
    /// The same Mac with nothing known about it.
    var unread: SensorReading {
        var r = SensorReading(heat: heat.mapValues { .init(spots: $0.spots.map { _ in 0 }) }, fans: fans.map { .init(rpm: nil, most: $0.most) })
        r.isUnread = true
        return r
    }

    /// It has a lid and a battery, whether or not their sensors answer just now.
    var isLaptop: Bool { heat[.battery] != nil || heat[.display] != nil || levels.charge != nil }

    /// The same Mac as it was in a minute gone by, as far as that was kept.
    func then(_ m: SensorMinute) -> SensorReading {
        var r = unread
        (r.isUnread, r.isKept) = (false, true)
        for (p, h) in heat { r.heat[p] = .init(count: h.spots.count, average: m[p], hottest: m.high(p)) }
        r.fans = fans.enumerated().map { .init(rpm: $0.offset < 2 ? m.fans[$0.offset] : nil, most: $0.element.most) }
        (r.draw, r.input, r.pack) = (m.draw, m.input, nil)
        r.levels.charge = m.charge.map { Int(($0 * 100).rounded()) }
        r.levels.graphics = m.graphics.map { .init(whole: $0, drawing: nil, tiling: nil) }
        if let app = m.memory[0], let wired = m.memory[1], let squeezed = m.memory[2], let all = m.memory[3], all > 0 {
            r.levels.pools = .init(app: app * 1e9, wired: wired * 1e9, squeezed: squeezed * 1e9, all: all * 1e9)
            r.levels.memory = (app + wired + squeezed) / all
        }
        return r
    }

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

    static let unanswered = -1.0
    /// What several sensors on one part say. A sensor that is asleep reads zero or nonsense.
    static func heat(_ values: [Double]) -> Heat? {
        values.isEmpty ? nil : Heat(spots: values.map { $0 > 5 && $0 < 130 ? $0 : $0 == unanswered ? $0 : 0 })
    }
}

/// What can be pointed at in the Sensors tab.
enum SensorSpot: Hashable, Sendable {
    case part(SensorReading.Part), fan(Int), power
    /// Parts with something to tell and no sensor of their own.
    case core(Int), memory, neural, media, displayEngine, thunderbolt, cooling, bluetooth, headphones, light, lid, socket(MacLinks.Socket)
    var name: String {
        switch self {
        case .part(let p):    return Self.names[p] ?? ""
        case .fan(let i):     return "Fan \(i + 1)"
        case .power:          return "Whole Mac"
        case .core(let i):    return CoreCluster.kinds.first { $0.cores.contains(i) }.map { "\($0.name) core \(($0.cores.firstIndex(of: i) ?? 0) + 1)" } ?? "Core \(i + 1)"
        case .memory:         return "Memory"
        case .neural:         return "Neural Engine"
        case .media:          return "Media engine"
        case .displayEngine:  return "Display engine"
        case .thunderbolt:    return "Thunderbolt"
        case .cooling:        return "Heat pipe"
        case .bluetooth:      return "Bluetooth"
        case .headphones:     return "Headphones"
        case .light:          return "Room light"
        case .lid:            return "Lid"
        case .socket(let s):
            switch s {
            case .magsafe:      return "MagSafe"
            case .usbLeftBack:  return "Back USB-C"
            case .usbLeftFront: return "Front USB-C"
            case .usbRight:     return "Right USB-C"
            case .hdmi:         return "HDMI"
            case .card:         return "SD card"
            }
        }
    }
    private static let names: [SensorReading.Part: String] = [
        .cpu: "CPU", .gpu: "Graphics", .fabric: "Rest of the chip", .power: "Power chip", .board: "Board", .charger: "Charging", .ssd: "Storage",
        .wifi: "Wi-Fi", .battery: "Battery", .display: "Display", .airLeft: "Air, left", .airRight: "Air, right", .shell: "Case"]
    /// Something is measured in it over time.
    var hasLine: Bool {
        switch self {
        case .part, .fan, .power, .core, .memory, .neural, .cooling, .socket(.magsafe): return true
        default: return false
        }
    }
    /// The display is as wide as the drawing, and the whole Mac is all of it.
    var hasCloseUp: Bool { self != .part(.display) && self != .power }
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
    private var fans: [(now: Sensor, most: Double)] = []
    /// It answered, and has nothing to say.
    var isEmpty: Bool { isWhole && parts.isEmpty && fans.isEmpty }
    /// Every question of the first look was answered. If not, the list may be short.
    private(set) var isWhole = true
    /// Whether this Mac has the controller at all.
    static var isThere: Bool {
        let s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        defer { if s != 0 { IOObjectRelease(s) } }
        return s != 0
    }
    private var draw: Sensor?, input: Sensor?

    /// Nil on a Mac that has no such controller or will not answer.
    init?() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0, MemoryLayout<Message>.stride == 80 else { return nil }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, 0, &port) == KERN_SUCCESS else { return nil }
        guard let count = count() else { IOServiceClose(port); port = 0; return nil }
        var highest: Sensor?
        for i in 0..<count {
            var ask = Message()
            (ask.command, ask.index) = (8, i)
            guard let answer = send(&ask) ?? send(&ask) else { isWhole = false; continue }
            let name = Self.name(answer.key)
            guard let part = SensorReading.part(of: name), let s = sensor(name), !s.isByte else { continue }
            // Storage ends in an x that is the higher of the others.
            if part == .ssd, name.hasSuffix("x") { highest = s } else { parts[part, default: []].append(s) }
        }
        if parts[.ssd] == nil, let highest { parts[.ssd] = [highest] }
        for n in 0..<Int(sensor("FNum").flatMap(value) ?? 0) {
            guard let now = sensor("F\(n)Ac"), let most = sensor("F\(n)Mx").flatMap(value) else { isWhole = false; continue }
            fans.append((now, most))
        }
        (draw, input) = (sensor("PSTR"), sensor("PDTR"))
    }

    deinit { if port != 0 { IOServiceClose(port) } }

    /// All of them, or every second one of each large group.
    func read(half: Int? = nil) -> SensorReading {
        var r = SensorReading()
        for (part, sensors) in parts {
            let some = half.map { h in sensors.count > 12 ? sensors.enumerated().filter { $0.offset % 2 == h }.map(\.element) : sensors } ?? sensors
            r.heat[part] = SensorReading.heat(some.map { value($0) ?? SensorReading.unanswered })
            if some.count < sensors.count { r.halved.insert(part) }
        }
        r.fans = fans.map { .init(rpm: value($0.now), most: $0.most) }
        r.draw = draw.flatMap(value).flatMap { $0 > 0.05 && $0 < 1_000 ? $0 : nil }
        r.input = input.flatMap(value).flatMap { $0 > 0.05 && $0 < 1_000 ? $0 : nil }
        if half == nil { r.pack = Self.pack() }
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
    /// How many names the controller has. Written the other way round from its figures.
    private func count() -> UInt32? {
        var ask = Message()
        (ask.key, ask.info.size, ask.command) = (0x234B4559, 4, 5)   // "#KEY"
        return send(&ask).map { $0.bytes.0.byteSwapped }.flatMap { (1..<20_000).contains($0) ? $0 : nil }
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

/// How far back the graphs go: the ten minutes read while the page is open, or the
/// day that is read once a minute in the background.
enum SensorSpan: String, CaseIterable, Sendable {
    case fine = "10 min", day = "24 h"
    var seconds: Double { self == .fine ? 600 : 86_400 }
}

/// The readings behind the Sensors tab, and what is picked there. Nothing is read
/// every two seconds until that tab is on screen, and it stops with it.
@MainActor
final class SensorModel: ObservableObject {
    static let shared = SensorModel()
    @Published private(set) var now: SensorReading?
    /// This Mac answered that it has none.
    @Published private(set) var isAbsent = false
    /// It has them and did not answer. Asked again every ten seconds.
    @Published private(set) var isSilent = false
    /// The last ten minutes, whole, so that any moment of them can be drawn again. Kept
    /// while the app runs, so a tab opened again has a line to show. About half a megabyte.
    private(set) var past: [(at: TimeInterval, reading: SensorReading)] = []
    /// The same ten minutes as the graphs want them.
    private(set) var rows: [SensorRow] = []
    nonisolated static let window: TimeInterval = 600
    /// Longer than this between two readings, and nothing was read in between.
    static let gap: TimeInterval = 7
    /// How far from a reading a moment may be and still be that reading.
    nonisolated static let reach: TimeInterval = 6
    static let pause = 2

    /// What the caption and the graph are about, and which of its sensors, if one.
    @Published var pinned = SensorSpot.part(.cpu)
    @Published var pinnedTile: Int?
    /// Staying with what was picked: the rest steps back until it is let go.
    @Published var isClose = false
    /// How far back the graphs go.
    @Published var span = SensorSpan.fine
    /// Counts the picks made with the keyboard, which the pointer gives way to.
    @Published var keyed = 0
    /// What the pointer is on, so that Return goes close to what is shown.
    var pointed: SensorSpot?
    /// Set by the panel, and kept with each reading.
    var levels = SensorReading.Levels()

    /// Everything that can be picked, in the order the arrow keys go.
    var spots: [SensorSpot] {
        guard let r = now else { return [] }
        let l = r.levels, isLaptop = r.isLaptop
        return SensorReading.Part.allCases.filter { r.heat[$0] != nil }.map(SensorSpot.part) + r.fans.indices.map(SensorSpot.fan) + (r.draw == nil ? [] : [.power])
            + [.memory, .neural, .thunderbolt, .displayEngine, .media] + (r.fans.isEmpty ? [] : [.cooling])
            + (isLaptop ? [.bluetooth] + MacLinks.Socket.allCases.map(SensorSpot.socket) + [.headphones] + (l.links.lid == nil ? [] : [.lid]) + (l.links.light == nil ? [] : [.light]) : []) + l.cores.indices.map(SensorSpot.core)
    }
    func pick(_ s: SensorSpot, tile: Int? = nil, close: Bool = false) {
        (pinned, pinnedTile) = (s, tile)
        isClose = close && s != .power
    }
    /// Lets go of what was picked, and of the one sensor of it.
    func letGo() { (isClose, pinnedTile) = (false, nil) }
    func step(_ by: Int) {
        let all = spots
        guard !all.isEmpty else { return }
        pick(all[((all.firstIndex(of: pinned) ?? 0) + by + all.count) % all.count], close: isClose)
        keyed += 1
    }
    /// From one sensor of a part to the next, and past the last one back to the whole part.
    func stepSensor(_ by: Int) {
        guard case .part(let p) = pinned, let n = now?.heat[p]?.spots.count, n > 1 else { return }
        let next = ((pinnedTile ?? -1) + 1 + by + n + 1) % (n + 1) - 1
        pinnedTile = next < 0 ? nil : next
        keyed += 1
    }
    /// One figure of one thing, in a reading.
    nonisolated static func value(_ s: SensorSpot, _ tile: Int?, in r: SensorReading) -> Double? {
        switch s {
        case .part(let p): return tile.map { i in r.heat[p]?.one(i) } ?? r.heat[p]?.average
        case .fan(let i):  return r.fans.indices.contains(i) ? r.fans[i].rpm : nil
        case .power:       return r.draw
        case .core(let i): return r.levels.cores.indices.contains(i) ? r.levels.cores[i] : nil
        case .memory:      return r.levels.memory
        case .neural:      return r.levels.neural
        case .cooling:     return r.heat[.cpu]?.average
        case .socket(.magsafe): return r.input
        default:           return nil
        }
    }
    /// That figure over the ten minutes. Kept until the next reading, because the pointer asks often.
    func line(_ s: SensorSpot, _ tile: Int?) -> RingBuffer {
        if let m = memo, m.spot == s, m.tile == tile, m.at == past.last?.at { return m.line }
        var b = RingBuffer(windowSeconds: Self.window)
        for p in past { if let v = Self.value(s, tile, in: p.reading) { b.append(.init(timestamp: p.at, value: v)) } }
        memo = (s, tile, past.last?.at, b)
        return b
    }
    /// The same over the day, for a whole part: the day keeps no figure for one sensor.
    func line(_ s: SensorSpot, _ tile: Int?, day: [SensorMinute], now: Int) -> RingBuffer {
        if span == .fine {
            let fine = line(s, tile), end = past.last?.at ?? 0
            guard tile == nil else { return fine }
            // Before the page was opened there is still what was read by the minute.
            var b = RingBuffer(windowSeconds: Self.window)
            let early = Self.between(day, fine: past.map(\.at), end: end, now: now).compactMap { m, at in Self.value(s, in: m).map { HistoryPoint(timestamp: at, value: $0) } }
            guard !early.isEmpty else { return fine }
            for p in (early + fine.points).sorted(by: { $0.timestamp < $1.timestamp }) { b.append(p) }
            return b
        }
        // One a column of the graph, the middle of it, or the line is as thick as a brush. The highest is a line of its own.
        var b = RingBuffer(windowSeconds: 86_400)
        guard tile == nil else { return b }
        var last: (slot: Int, sum: Double, count: Double)?
        for m in day {
            guard let v = Self.value(s, in: m) else { continue }
            let slot = m.at / Self.column
            if let l = last, l.slot == slot { last = (slot, l.sum + v, l.count + 1); continue }
            if let l = last { b.append(.init(timestamp: Double(l.slot * Self.column + Self.column / 2), value: l.sum / l.count)) }
            last = (slot, v, 1)
        }
        if let l = last { b.append(.init(timestamp: Double(min(l.slot * Self.column + Self.column / 2, now)), value: l.sum / l.count)) }
        return b
    }
    /// Seconds of the day to a column of its graph.
    nonisolated static let column = 280
    /// Every minute of the day for one thing, for the figure at the pointer.
    func exact(_ s: SensorSpot, day: [SensorMinute]) -> RingBuffer {
        var b = RingBuffer(windowSeconds: 86_400)
        for m in day { if let v = Self.value(s, in: m) { b.append(.init(timestamp: Double(m.at), value: v)) } }
        return b
    }
    /// The highest of each column of the day, for a part.
    func highs(_ s: SensorSpot, day: [SensorMinute]) -> [HistoryPoint] {
        guard case .part(let p) = s else { return [] }
        return day.reduce(into: [HistoryPoint]()) { out, m in
            guard let v = m.high(p) else { return }
            let t = Double(m.at / Self.column * Self.column + Self.column / 2)
            if out.last?.timestamp == t { out[out.count - 1] = .init(timestamp: t, value: max(out.last!.value, v)) } else { out.append(.init(timestamp: t, value: v)) }
        }
    }
    /// The minutes of the last ten that fall where nothing finer was read, with their time on the clock of the fine readings.
    nonisolated static func between(_ day: [SensorMinute], fine: [TimeInterval], end: TimeInterval, now: Int) -> [(SensorMinute, TimeInterval)] {
        day.suffix(12).compactMap { m in
            let at = end - Double(now - m.at)
            guard at > end - window, at < end, !fine.contains(where: { abs($0 - at) < Self.reach }) else { return nil }
            return (m, at)
        }
    }
    /// One figure of a whole part in a minute that was kept.
    nonisolated static func value(_ s: SensorSpot, in m: SensorMinute) -> Double? {
        switch s {
        case .part(let p):      return m[p]
        case .cooling:          return m[.cpu]
        case .fan(let i):       return i < 2 ? m.fans[i] : nil
        case .power:            return m.draw
        case .socket(.magsafe): return m.input
        case .memory:           return m.memory[3].flatMap { all in all > 0 ? m.memory.prefix(3).reduce(0) { $0 + ($1 ?? 0) } / all : nil }
        default:                return nil
        }
    }
    private var memo: (spot: SensorSpot, tile: Int?, at: TimeInterval?, line: RingBuffer)?

    /// When the reading nearest to this many seconds before the newest one was taken.
    func moment(ago: Double, reach: Double = SensorModel.reach) -> TimeInterval? {
        guard let last = past.last else { return nil }
        let t = last.at - ago
        return past.min { abs($0.at - t) < abs($1.at - t) }.flatMap { abs($0.at - t) <= reach ? $0.at : nil }
    }
    /// How far from what was read a moment of the ten minutes may be, when minutes fill in.
    nonisolated static let wideReach = 35.0
    /// The reading a moment stands for, among the very ones the graphs draw, so that no two figures of it differ.
    func found(ago: Double, day: [SensorMinute], now: Int) -> Found? {
        if span == .day {
            let at = now - Int(ago)
            return day.min { abs($0.at - at) < abs($1.at - at) }.flatMap { abs($0.at - at) <= $0.pace / 2 + 45 ? .minute($0) : nil }
        }
        guard let end = past.last?.at else { return nil }
        let t = end - ago, fine = moment(ago: ago, reach: Self.wideReach)
        let early = Self.between(day, fine: past.map(\.at), end: end, now: now).min { abs($0.1 - t) < abs($1.1 - t) }
        if let e = early, abs(e.1 - t) <= Self.wideReach, abs(e.1 - t) < abs((fine ?? -.infinity) - t) { return .minute(e.0) }
        return fine.map { .fine($0) }
    }
    enum Found { case fine(TimeInterval), minute(SensorMinute) }
    /// Forgets what was read, for when the history is cleared.
    func forget() { (past, rows, memo) = ([], [], nil) }
    func reading(at t: TimeInterval) -> SensorReading? { past.first { $0.at == t }?.reading }
    static var fixture: SensorReading?

    private var reader: SensorReader?
    private let links = LinkReader()
    /// Looks still to be made for a list that may be short.
    private var looksLeft = 3
    private var task: Task<Void, Never>?

    /// The views that want readings now. A new size makes the tab again, and the new one
    /// starts before the old one stops, so each speaks only for itself.
    private var wanted: Set<UUID> = []
    var isReading: Bool { task != nil }

    func start(for view: UUID) {
        wanted.insert(view)
        guard task == nil else { return }
        if let f = Self.fixture { return fill(f) }
        task = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let again = self.reader?.isWhole == false && self.looksLeft > 0
                if again { self.looksLeft -= 1 }
                let links = self.links
                let (reader, reading) = await Task.detached(priority: .utility) { () -> (SensorReader?, SensorReading?) in
                    let desk = SensorDesk.shared.whole(again: again)
                    var reading = desk.reading
                    reading?.levels.links = links.read()
                    reading?.levels.graphics = LinkReader.graphics()
                    return (desk.reader, reading)
                }.value
                guard !Task.isCancelled else { return }
                self.reader = reader
                if reader?.isEmpty ?? !SensorReader.isThere { self.isAbsent = true; self.task = nil; return }
                if self.isSilent != (reading == nil) { self.isSilent = reading == nil }
                if let reading, !reading.heat.isEmpty || !reading.fans.isEmpty { self.take(reading, at: monoSeconds()) }
                let isSlow = reading == nil || reader?.isWhole == false && self.looksLeft > 0
                try? await Task.sleep(nanoseconds: UInt64(isSlow ? 10 : Self.pause) * 1_000_000_000)
            }
        }
    }

    func stop(for view: UUID) {
        wanted.remove(view)
        if wanted.isEmpty { stop() }
    }
    func stop() { wanted = []; task?.cancel(); task = nil }
    /// Opened with no ten minutes to show and a day that has some, it starts on the day.
    func startWhereThereIsHistory(_ day: [SensorMinute]) {
        guard span == .fine, day.count > 1, let end = day.last, past.count < 2, Int(Date().timeIntervalSince1970) - end.at > 540 else { return }
        span = .day
    }

    private func take(_ r: SensorReading, at t: TimeInterval) {
        var r = r, l = levels
        // The panel's figures, and with them what only this page reads.
        if Self.fixture == nil { (l.links, l.graphics) = (r.levels.links, r.levels.graphics) } else { l = r.levels }
        r.levels = l
        past.append((t, r))
        rows.append(SensorRow(r, at: t))
        let old = past.prefix { $0.at < t - Self.window }.count
        past.removeFirst(old)
        rows.removeFirst(old)
        now = r
    }

    /// Ten made-up minutes that end in this reading, with a while when the tab was closed.
    private func fill(_ f: SensorReading) {
        (past, rows) = ([], [])
        for i in 0...300 where !(150..<192).contains(i) {
            let wave = { (i: Int) in sin(Double(i) / 21) * 0.05 + sin(Double(i) / 6) * 0.015 - Double(300 - i) / 300 * 0.14 }, sway = wave(i) - wave(300)
            var r = f
            for (p, h) in f.heat { r.heat[p] = .init(spots: h.spots.map { $0 * (1 + (p == .cpu || p == .gpu ? sway : sway / 5)) }) }
            r.draw = f.draw.map { $0 * (1 + sway * 2) }
            r.fans = f.fans.map { .init(rpm: $0.rpm.map { $0 * (1 + sway) }, most: $0.most) }
            take(r, at: Double(i) * 2)
        }
    }
}
