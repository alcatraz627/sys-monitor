import AppKit
import CoreGraphics
import Foundation

/// One minute of the sensors, as kept for a day: how warm each part was, what the
/// Mac drew, how hard it worked, and what taking the reading itself cost.
struct SensorMinute: Equatable, Sendable {
    /// Counts up by one for each kept. The order of the minutes, whatever the clock did.
    var number: UInt32 = 0
    /// Seconds since 1970.
    var at: Int = 0
    /// Seconds until the next was due when this was taken.
    var pace: Int = 60
    /// The first since the Mac slept, was locked, or the app started.
    var isFirst = false
    /// Fast and other cores in use, as a number of cores.
    var fast: Double?, even: Double?
    /// Shares, 0 to 1.
    var graphics: Double?, charge: Double?
    var fans: [Double?] = [nil, nil]
    var draw: Double?, input: Double?
    /// Gigabytes: apps, system, squeezed, and all there is.
    var memory: [Double?] = [nil, nil, nil, nil]
    /// For each part in the order of `SensorReading.Part.allCases`.
    var averages = [Double?](repeating: nil, count: 13), highs = [Double?](repeating: nil, count: 13)
    /// How many sensors were cool, warm, hot and asleep, each by its own part's scale.
    var bands = [0, 0, 0, 0]
    /// Processor time the reading before this one took, writing included, in thousandths of a second.
    var cost: Double?

    static let bytes = 128
    private static let mark: UInt32 = 0x3248_4D53   // "SMH2"

    var packed: [UInt8] {
        var out = [UInt8]()
        out.reserveCapacity(Self.bytes)
        func put(_ v: UInt32) { for i in 0..<4 { out.append(UInt8(truncatingIfNeeded: v >> (8 * UInt32(i)))) } }
        func small(_ v: Double?, _ scale: Double) {
            let n = v.map { UInt16(min(max(($0 * scale).rounded(), 0), 65_534)) } ?? .max
            out += [UInt8(truncatingIfNeeded: n), UInt8(truncatingIfNeeded: n >> 8)]
        }
        put(Self.mark); put(number); put(UInt32(clamping: at))
        out += [UInt8(clamping: pace / 5), isFirst ? 1 : 0]
        small(fast, 100); small(even, 100); small(graphics, 1_000); small(charge, 1_000)
        for i in 0..<2 { small(fans[i], 1) }
        small(draw, 10); small(input, 10)
        for i in 0..<4 { small(memory[i], 10) }
        for i in 0..<13 { small(averages[i], 10) }
        for i in 0..<13 { small(highs[i], 10) }
        for b in bands { small(Double(b), 1) }
        small(cost, 100)
        out += [UInt8](repeating: 0, count: Self.bytes - 4 - out.count)
        put(Self.sum(out))
        return out
    }

    /// Nil when these are not the bytes of a minute.
    init?(_ b: ArraySlice<UInt8>) {
        guard b.count == Self.bytes else { return nil }
        var i = b.startIndex
        func take() -> UInt32 { defer { i += 4 }; return (0..<4).reduce(0) { $0 | UInt32(b[i + $1]) << (8 * UInt32($1)) } }
        func small(_ scale: Double) -> Double? { defer { i += 2 }; let n = UInt16(b[i]) | UInt16(b[i + 1]) << 8; return n == .max ? nil : Double(n) / scale }
        guard take() == Self.mark else { return nil }
        (number, at) = (take(), Int(take()))
        (pace, isFirst) = (Int(b[i]) * 5, b[i + 1] == 1)
        i += 2
        (fast, even, graphics, charge) = (small(100), small(100), small(1_000), small(1_000))
        fans = [small(1), small(1)]
        (draw, input) = (small(10), small(10))
        memory = (0..<4).map { _ in small(10) }
        averages = (0..<13).map { _ in small(10) }
        highs = (0..<13).map { _ in small(10) }
        bands = (0..<4).map { _ in Int(small(1) ?? 0) }
        cost = small(100)
        i = b.endIndex - 4
        guard take() == Self.sum(Array(b.dropLast(4))) else { return nil }
    }
    init() {}

    /// A checksum, so that half a write is never read as a figure.
    private static func sum(_ b: [UInt8]) -> UInt32 {
        ~b.reduce(UInt32.max) { c, x in (0..<8).reduce(c ^ UInt32(x)) { c, _ in c & 1 == 1 ? c >> 1 ^ 0xEDB8_8320 : c >> 1 } }
    }

    /// What of a reading is kept. Speeds and loads are added by who has them.
    mutating func take(_ r: SensorReading) {
        for (i, p) in SensorReading.Part.allCases.enumerated() {
            guard let h = r.heat[p] else { continue }
            (averages[i], highs[i]) = (h.average, h.hottest)
            // Of a large group every second one was read, and each stands for two.
            for v in h.spots where v >= 0 { bands[v > 0 ? p.band(v) : 3] += r.halved.contains(p) ? 2 : 1 }
        }
        for i in 0..<min(r.fans.count, 2) { fans[i] = r.fans[i].rpm }
        (draw, input) = (r.draw, r.input)
    }
    subscript(_ p: SensorReading.Part) -> Double? { averages[SensorReading.Part.allCases.firstIndex(of: p)!] }
    func high(_ p: SensorReading.Part) -> Double? { highs[SensorReading.Part.allCases.firstIndex(of: p)!] }
}

/// One reading as the graphs want it: worked out once, when it is taken, and not again for every picture.
struct SensorRow: Equatable, Sendable {
    /// Seconds, on whichever clock the rows beside it use.
    var at: Double
    /// Seconds until the next was due, and whether nothing before it belongs to it.
    var pace = 5.6, isFirst = false
    /// In the order of `SensorReading.Part.allCases`.
    var heat: [Double?]
    /// Of their full speed, all fans together.
    var fans: Double?
    var fast: Double?, even: Double?
    var graphics: Double?, neural: Double?, draw: Double?, input: Double?
    /// Shares of all sensors, 0 to 100: cool, warm, hot, asleep.
    var bands: [Double]?

    private static func shares(_ n: [Int]) -> [Double]? { let sum = n.reduce(0, +); return sum > 0 ? n.map { Double($0) / Double(sum) * 100 } : nil }
    init(_ r: SensorReading, at: Double) {
        self.at = at
        heat = SensorReading.Part.allCases.map { r.heat[$0]?.average }
        let turning = r.fans.filter { $0.rpm != nil }
        fans = turning.isEmpty ? nil : turning.reduce(0) { $0 + $1.share } / Double(turning.count)
        if !r.levels.cores.isEmpty { (fast, even) = CoreCluster.split(r.levels.cores) }
        (graphics, neural, draw, input) = (r.levels.graphicsWatts, r.levels.neural, r.draw, r.input)
        var m = SensorMinute()
        m.take(r)
        bands = Self.shares(m.bands)
    }
    /// `most` is the full speed of each fan.
    init(_ m: SensorMinute, at: Double, most: [Double]) {
        self.at = at
        (heat, fast, even, draw, input) = (m.averages, m.fast, m.even, m.draw, m.input)
        (pace, isFirst) = (Double(m.pace), m.isFirst)
        let f = zip(m.fans, most).compactMap { v, top in v.map { min($0 / max(top, 1), 1) } }
        fans = f.isEmpty ? nil : f.reduce(0, +) / Double(f.count)
        bands = Self.shares(m.bands)
    }
    /// For each row, whether it goes on from the one before: no longer after it than a reading was due, and a little.
    static func joined(_ rows: [SensorRow]) -> [Bool] {
        rows.indices.map { i in i > 0 && !rows[i].isFirst && rows[i].at - rows[i - 1].at <= 1.25 * max(rows[i].pace, rows[i - 1].pace) }
    }
}

extension SensorReading.Part {
    /// What is cool and what is hot for each part. A battery at 45 is as far gone as a chip at 100.
    var scale: ClosedRange<Double> {
        switch self {
        case .cpu, .gpu, .fabric:              return 35...104
        case .power:                           return 35...110
        case .board:                           return 32...95
        case .charger:                         return 28...85
        case .display:                         return 22...50
        case .ssd, .airLeft, .airRight:        return 28...75
        case .wifi:                            return 32...85
        case .battery:                         return 20...46
        case .shell:                           return 20...45
        }
    }
    func warmth(_ degrees: Double) -> Double { min(max((degrees - scale.lowerBound) / (scale.upperBound - scale.lowerBound), 0), 1) }
    /// 0 cool, 1 warm, 2 hot.
    func band(_ degrees: Double) -> Int { let w = warmth(degrees); return w < 0.35 ? 0 : w <= 0.7 ? 1 : 2 }
}

/// A day of minutes in one file that never grows: when it is full the oldest gives way.
struct SensorRing: Sendable {
    static let slots = 1_440
    let file: URL
    init(folder: URL = HistoryStore.defaultFolder) { file = folder.appendingPathComponent("sensors.bin") }

    /// Every minute kept, oldest first. A damaged one is left out.
    func load() -> [SensorMinute] {
        guard let d = try? Data(contentsOf: file), !d.isEmpty else { return [] }
        let b = [UInt8](d.prefix(Self.slots * SensorMinute.bytes))
        return stride(from: 0, to: b.count - SensorMinute.bytes + 1, by: SensorMinute.bytes).compactMap { SensorMinute(b[$0..<$0 + SensorMinute.bytes]) }.sorted { $0.number < $1.number }
    }
    /// False when it could not be written, as on a full disk.
    @discardableResult func keep(_ m: SensorMinute) -> Bool {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let fd = open(file.path, O_RDWR | O_CREAT, 0o600)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        return m.packed.withUnsafeBytes { pwrite(fd, $0.baseAddress, $0.count, off_t(Int(m.number) % Self.slots * SensorMinute.bytes)) } == SensorMinute.bytes
    }
    func clear() { try? FileManager.default.removeItem(at: file) }
    func bytes() -> Int { (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }

    /// Those of the last day, as runs whose times rise. After a clock set back, only what came since counts.
    static func lastDay(_ all: [SensorMinute], now: Int) -> [SensorMinute] {
        var out: [SensorMinute] = []
        for m in all.reversed() where m.at <= now + 90 && m.at > now - 86_400 {
            if let next = out.last, m.at >= next.at { break }
            out.append(m)
        }
        return out.reversed()
    }
}

/// Takes the minute's reading, on a tick the history already has.
///
/// It must cost next to nothing, so it reads half of each large group of sensors
/// and the other half a minute later, times itself, and slows down by itself when
/// it takes more than it may. It never reads while nobody could have used the Mac.
final class SensorKeeper: @unchecked Sendable {
    static let shared = SensorKeeper()
    /// Thousandths of a second of processor a minute may take: 0.02% of one core.
    static let limit = 12.0
    enum Pace: Equatable, Sendable { case full, slow, off }
    /// Why it is not at its full pace, for the page that shows it.
    enum Reason: String, Sendable { case battery, lowPower, away, cost, unsaved, silent, off }

    /// What the page shows of it. The history's queue writes it and the main thread reads it.
    struct Report: Sendable { var reason: Reason?, share: Double? }
    private let lock = NSLock()
    private var told = Report(), listener: (@Sendable (SensorMinute, Report) -> Void)?
    var report: Report { lock.withLock { told } }
    /// Called with each minute as it is taken, off the main thread.
    func listen(_ f: (@Sendable (SensorMinute, Report) -> Void)?) { lock.withLock { listener = f } }
    private func tell(_ m: SensorMinute?) {
        let r = Report(reason: reason, share: share), f = lock.withLock { told = r; return listener }
        if let m { f?(m, r) }
    }
    // Only on the history's queue, from here on.
    private(set) var reason: Reason?
    var ring: SensorRing? = SensorRing()
    /// Where a reading comes from. The tests put their own here.
    var desk: (Int) -> SensorReading? = { SensorDesk.shared.half($0) }
    var tries: Int { costs.count }

    private var before: [CPUTicks] = []
    private var number: UInt32?, last = -Double.infinity, half = 0
    private var isFirst = true
    private var cost: Double?, costs: [Double] = []
    private var isSlowed = false
    /// How fast the fans turned when last read, in percent of full speed. On battery that can be five
    /// minutes ago. Nil while nothing is read.
    private(set) var fan: Int?

    /// How often to read, by how the Mac is powered and used. Pure, for the tests.
    static func pace(isAway: Bool, lowPower: Bool, charge: Int?, onPower: Bool, costly: Bool) -> (Pace, Reason?) {
        if isAway { return (.off, .away) }
        if lowPower { return (.off, .lowPower) }
        if !onPower, let charge {
            if charge <= 10 { return (.off, .battery) }
            if charge <= 20 { return (.slow, .battery) }
        }
        return costly ? (.slow, .cost) : (.full, nil)
    }
    /// Over the limit it slows down, and it stays slow until it is well under it.
    static func isCostly(_ costs: [Double], already: Bool) -> Bool {
        guard costs.count >= 10 else { return false }
        return costs.suffix(10).reduce(0, +) / 10 > (already ? limit * 0.83 : limit)
    }
    /// Locked, dark, or somebody else's session. Not knowing counts as here.
    private static func isAway() -> Bool {
        if CGDisplayIsAsleep(CGMainDisplayID()) != 0 { return true }
        guard let s = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return s["CGSSessionScreenIsLocked"] as? Bool == true || s[kCGSessionOnConsoleKey as String] as? Bool == false
    }
    private static func used() -> Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e6 }

    /// Called once a minute by the history, on its own queue.
    func tick(memory: MemoryRaw, apart: Double = 45) {
        guard SensorReader.isThere else { return }
        let start = Self.used(), battery = BatterySampler().read(), now = monoSeconds()
        isSlowed = Self.isCostly(costs, already: isSlowed)
        let (pace, why) = Self.pace(isAway: Self.isAway(), lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled, charge: battery?.percent, onPower: battery?.onAC ?? true, costly: isSlowed)
        if reason != .unsaved || why != nil { reason = why }
        guard pace != .off else { (isFirst, before, cost, fan) = (true, [], nil, nil); return tell(nil) }
        // A little early counts: the tick has some play.
        guard now - last > (pace == .slow ? 285 : apart) else { return }
        if now - last > 400 { (isFirst, cost) = (true, nil) }
        last = now
        half ^= 1
        // Tried and failed costs as much as tried and read, so both are counted.
        func count() { let spent = Self.used() - start; cost = spent; costs = costs.suffix(59) + [spent] }
        guard let reading = desk(half), reading.heat.values.contains(where: { !$0.isSilent }) else {
            count()
            (reason, fan) = (.silent, nil)
            return tell(nil)
        }
        if number == nil { number = ring?.load().last?.number ?? 0 }
        number! &+= 1
        var m = SensorMinute()
        (m.number, m.at, m.pace, m.isFirst, m.cost) = (number!, Int(Date().timeIntervalSince1970), pace == .slow ? 300 : 60, isFirst, cost)
        m.take(reading)
        fan = reading.fans.filter { $0.rpm != nil }.map(\.share).max().map { Int(($0 * 100).rounded()) }
        if let ticks = try? CPUSampler().read().perCore {
            if before.count == ticks.count {
                let use = RateMath.cpuPerCore(prev: before, now: ticks)
                (m.fast, m.even) = CoreCluster.split(use)
            }
            before = ticks
        }
        m.graphics = LinkReader.graphics()?.whole
        m.charge = battery.map { Double($0.percent) / 100 }
        m.memory = [memory.appBytes, memory.wiredBytes, memory.compressedBytes, memory.physicalTotalBytes].map { Double($0) / 1e9 }
        isFirst = false
        if let ring { reason = ring.keep(m) ? why : .unsaved }
        count()
        tell(m)
    }
    func stop() { (reason, before, isFirst, cost, fan) = (.off, [], true, nil, nil); tell(nil) }
    /// The last hour, as a share of one core.
    var share: Double? { costs.isEmpty ? nil : costs.reduce(0, +) / Double(costs.count) / 60_000 }
}

extension CoreCluster {
    /// The kinds of core, each with all of its cores.
    static let kinds: [CoreCluster] = all.reduce(into: []) { k, c in
        if let i = k.firstIndex(where: { $0.name == c.name }) { k[i].cores += c.cores } else { k.append(c) }
    }
    /// The Mac's own list of cores fits what was read of them. Where it does not, no core is given a kind.
    static func fits(_ use: [Double]) -> Bool { !use.isEmpty && Set(all.flatMap(\.cores)) == Set(use.indices) }
    /// Cores in use among the fast ones and among the rest. Without kinds, all are the rest.
    static func split(_ use: [Double]) -> (fast: Double?, even: Double?) {
        guard !use.isEmpty else { return (nil, nil) }
        let first = all.first?.name, fast = Set(all.filter { $0.name == first }.flatMap(\.cores))
        guard all.contains(where: { $0.name != first }), fits(use) else { return (nil, use.reduce(0, +)) }
        let quick = use.enumerated().filter { fast.contains($0.offset) }.reduce(0) { $0 + $1.element }
        return (quick, use.reduce(0, +) - quick)
    }
}

/// The one reader of the sensors, shared by the tab and the minute's reading, one at a time.
final class SensorDesk: @unchecked Sendable {
    static let shared = SensorDesk()
    private let lock = NSLock()
    private var reader: SensorReader?
    private var last: (reading: SensorReading, at: TimeInterval)?

    /// Every sensor. `again` looks for the list anew, after one that may have been short.
    func whole(again: Bool) -> (reader: SensorReader?, reading: SensorReading?) {
        lock.lock()
        defer { lock.unlock() }
        if again || reader == nil { reader = SensorReader() ?? (again ? reader : nil) }
        // A controller that answers to nothing is asked again later, and is not a cold Mac.
        var r = reader?.read()
        if let all = r, reader?.isEmpty == false, !all.heat.values.contains(where: { !$0.isSilent }), !all.fans.contains(where: { $0.rpm != nil }) { r = nil }
        last = r.map { ($0, monoSeconds()) }
        return (reader, r)
    }
    /// Half of the large groups. A whole reading only just taken serves as well and costs nothing.
    func half(_ i: Int) -> SensorReading? {
        lock.lock()
        defer { lock.unlock() }
        if let last, monoSeconds() - last.at < 3 { return last.reading }
        if reader == nil { reader = SensorReader() }
        return reader?.read(half: i)
    }
}

/// The day of minutes, for the page. Read from the file when the page opens, let go when it closes.
@MainActor
final class SensorDay: ObservableObject {
    static let shared = SensorDay()
    @Published private(set) var minutes: [SensorMinute] = []
    /// What the keeper last said of itself.
    @Published private(set) var share: Double?
    @Published private(set) var reason: SensorKeeper.Reason?
    static var fixture: [SensorMinute]?
    private var isOpen = false
    /// Which opening or clearing a file read belongs to: one from before the last is thrown away.
    private var turn = 0

    func open() {
        guard !isOpen else { return }
        isOpen = true
        if let f = Self.fixture { (minutes, share, reason) = (f, 0.00011, nil); return }
        turn += 1
        let mine = turn
        SensorKeeper.shared.listen { m, r in Task { @MainActor in SensorDay.shared.add(m, r) } }
        note(SensorKeeper.shared.report)
        Task.detached(priority: .utility) {
            let all = SensorRing.lastDay(SensorRing().load(), now: Int(Date().timeIntervalSince1970))
            await MainActor.run {
                let d = SensorDay.shared, had = d.minutes.last?.number ?? 0
                guard d.isOpen, d.turn == mine else { return }
                // One may have come while the file was read.
                d.minutes = all.last?.number ?? 0 >= had ? all : all + d.minutes.filter { $0.number > all.last?.number ?? 0 }
                SensorModel.shared.startWhereThereIsHistory(d.minutes)
            }
        }
    }
    func close() { (isOpen, minutes) = (false, []); turn += 1; SensorKeeper.shared.listen(nil) }
    /// Forgets the day. The next minute starts a new file.
    func clear() { turn += 1; SensorRing().clear(); minutes = []; SensorModel.shared.forget() }
    private func add(_ m: SensorMinute, _ r: SensorKeeper.Report) {
        guard isOpen, m.number > minutes.last?.number ?? 0 else { return }
        minutes = SensorRing.lastDay(minutes + [m], now: m.at)
        note(r)
    }
    private func note(_ r: SensorKeeper.Report) { (share, reason) = (r.share, r.reason) }
}
