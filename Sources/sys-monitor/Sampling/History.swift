import Darwin
import Foundation

/// One minute of the machine, as kept on disk.
///
/// Field names are short because a day holds 1,440 of these.
public struct HistoryMinute: Codable, Sendable, Equatable {
    /// End of the minute, seconds since 1970.
    public var t: Int
    /// Average CPU over the minute, 0 to 1 across all cores.
    public var cpu: Double
    /// Memory in use, 0 to 1.
    public var mem: Double
    /// Swap in use, in megabytes.
    public var swap: Int
    /// Bytes per second over the minute.
    public var down: Int
    public var up: Int
    public var read: Int
    public var write: Int
    /// Battery percent, absent on a desktop Mac.
    public var bat: Int?
    /// Load average over a minute, per core. Over 1 means work was waiting.
    public var queue: Double
    /// 1 when macOS was slowing the Mac down to cool it, else absent.
    public var hot: Int?
    /// How many seconds the reading covers: longer than 60 after a pause.
    public var span: Int
    /// Who used the CPU, busiest first.
    public var who: [HistoryUser]
}

/// One app or job's share of a minute.
public struct HistoryUser: Codable, Sendable, Equatable {
    /// The app or job: "Claude Code", "Google Chrome", "server.js".
    public var n: String
    /// CPU seconds it used in the minute.
    public var c: Double
    /// Its memory in megabytes.
    public var m: Int
}

/// Writes one line a minute saying how busy the Mac was and with what, so
/// "what was slowing it down an hour ago" has an answer.
///
/// It reads the same counters the live view reads, but only once a minute:
/// they count up from boot, so two readings a minute apart give the exact
/// average between them. The panel does not have to be open, and it keeps
/// going while the display sleeps, when the live sampling stops.
///
/// Everything here runs on `queue`.
final class HistoryKeeper: @unchecked Sendable {
    private let queue = DispatchQueue(label: "sys-monitor.history", qos: .background)
    private var timer: DispatchSourceTimer?
    private let store: HistoryStore

    private let cpu = CPUSampler()
    private let memory = MemorySampler()
    private let net = NetworkSampler()
    private let disk = DiskSampler()
    private let processes = ProcessSampler()
    private let namer = ProcessNamer()
    private let heat = HeatSampler()

    private var before: Reading?

    private struct Reading {
        var at: TimeInterval
        var cpu: CPUTicks
        var net: NetCounters?
        var disk: DiskCounters?
        var used: [Int32: (cpuNs: UInt64, name: String)]
    }

    static let interval: TimeInterval = 60
    /// Names kept for each minute. The rest is the difference from the total.
    static let namesKept = 6

    init(store: HistoryStore = HistoryStore()) { self.store = store }

    func start() {
        queue.async { [self] in
            guard timer == nil else { return }
            store.prune()
            before = read()?.reading
            let t = DispatchSource.makeTimerSource(queue: queue)
            // A wide leeway lets macOS run this with other work it is awake for.
            t.schedule(deadline: .now() + Self.interval, repeating: Self.interval, leeway: .seconds(12))
            t.setEventHandler { [weak self] in self?.tick() }
            t.resume()
            timer = t
        }
    }

    func stop() {
        queue.async { [self] in
            timer?.cancel()
            timer = nil
            before = nil
        }
    }

    private func tick() {
        guard let now = read() else { before = nil; return }
        defer { before = now.reading }
        guard let before, let minute = Self.minute(from: before, to: now, namer: namer, hot: heat.read() >= .slowed) else { return }
        store.append(minute)
    }

    private struct Now { var reading: Reading; var memory: MemoryRaw; var procs: [ProcRaw] }

    private func read() -> Now? {
        guard let ticks = try? cpu.readOverallTicks(), let mem = try? memory.read() else { return nil }
        let procs = (try? processes.read()) ?? []
        var used: [Int32: (cpuNs: UInt64, name: String)] = [:]
        used.reserveCapacity(procs.count)
        for p in procs { used[p.pid] = (p.cpuTimeNs, p.name) }
        return Now(reading: Reading(at: monoSeconds(), cpu: ticks, net: try? net.read(),
                                    disk: try? disk.read(), used: used),
                   memory: mem, procs: procs)
    }

    private static func minute(from a: Reading, to now: Now, namer: ProcessNamer, hot: Bool) -> HistoryMinute? {
        let b = now.reading
        let span = b.at - a.at
        // Under a few seconds is a timer firing twice after sleep.
        guard span > 5 else { return nil }
        func rate(_ x: UInt64?, _ y: UInt64?) -> Int {
            guard let x, let y else { return 0 }
            return Int(RateMath.bytesPerSec(prev: x, now: y, elapsed: span) ?? 0)
        }
        // A network interface coming or going makes the two totals incomparable.
        let sameNet = a.net?.ifaceSet == b.net?.ifaceSet
        var load = [0.0]
        getloadavg(&load, 1)
        let total = Double(max(now.memory.physicalTotalBytes, 1))
        return HistoryMinute(
            t: Int(Date().timeIntervalSince1970),
            cpu: round3(RateMath.cpuUtilization(prev: a.cpu, now: b.cpu)),
            mem: round3(Double(now.memory.usedBytes) / total),
            swap: Int(now.memory.swapUsedBytes / 1_048_576),
            down: sameNet ? rate(a.net?.inBytes, b.net?.inBytes) : 0,
            up: sameNet ? rate(a.net?.outBytes, b.net?.outBytes) : 0,
            read: rate(a.disk?.readBytes, b.disk?.readBytes),
            write: rate(a.disk?.writeBytes, b.disk?.writeBytes),
            bat: BatterySampler().read()?.percent,
            queue: round3(load[0] / Double(max(ProcessInfo.processInfo.activeProcessorCount, 1))),
            hot: hot ? 1 : nil,
            span: Int(span.rounded()),
            who: users(before: a.used, now: now.procs, namer: namer))
    }

    private static func users(before: [Int32: (cpuNs: UInt64, name: String)],
                              now: [ProcRaw], namer: ProcessNamer) -> [HistoryUser] {
        var spent: [(raw: ProcRaw, seconds: Double)] = []
        for p in now {
            // A process that was not there a minute ago did all its work since.
            let old = before[p.pid].flatMap { $0.name == p.name ? $0.cpuNs : nil } ?? 0
            guard p.cpuTimeNs > old else { continue }
            let s = Double(p.cpuTimeNs - old) / 1e9
            if s >= 0.05 { spent.append((p, s)) }
        }
        namer.forget(except: Set(now.map(\.pid)))
        let rows = spent.map { (owner: namer.identity(pid: $0.raw.pid, name: $0.raw.name).owner,
                                seconds: $0.seconds, bytes: $0.raw.displayMemoryBytes) }
        return totals(rows, keep: namesKept)
    }

    /// Add up what each app used, busiest first.
    static func totals(_ rows: [(owner: String, seconds: Double, bytes: UInt64)], keep: Int) -> [HistoryUser] {
        var sum: [String: (c: Double, m: UInt64)] = [:]
        for r in rows {
            let old = sum[r.owner] ?? (0, 0)
            sum[r.owner] = (old.c + r.seconds, old.m + r.bytes)
        }
        return sum.map { HistoryUser(n: $0.key, c: round2($0.value.c), m: Int($0.value.m / 1_048_576)) }
            .sorted { ($0.c, $1.n) > ($1.c, $0.n) }
            .prefix(keep).map { $0 }
    }

    private static func round3(_ v: Double) -> Double { (v * 1000).rounded() / 1000 }
    private static func round2(_ v: Double) -> Double { (v * 100).rounded() / 100 }
}

/// The history on disk: one file a day, one line a minute, two weeks kept.
struct HistoryStore: Sendable {
    let folder: URL
    static let daysKept = 14

    static var defaultFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("sys-monitor/history", isDirectory: true)
    }

    init(folder: URL = HistoryStore.defaultFolder) { self.folder = folder }

    func append(_ m: HistoryMinute) {
        guard var line = try? JSONEncoder().encode(m) else { return }
        line.append(0x0A)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = file(for: Date(timeIntervalSince1970: TimeInterval(m.t)))
        // O_APPEND keeps a line whole even if two copies of the app are running.
        let fd = open(url.path, O_WRONLY | O_CREAT | O_APPEND, 0o600)
        guard fd >= 0 else { return }
        defer { close(fd) }
        line.withUnsafeBytes { _ = write(fd, $0.baseAddress, $0.count) }
    }

    /// The minutes since `start`, oldest first. A line that does not read (cut
    /// off by a crash) is left out.
    func load(since start: Date, now: Date = Date()) -> [HistoryMinute] {
        var out: [HistoryMinute] = []
        let decoder = JSONDecoder()
        var day = Calendar.current.startOfDay(for: start)
        while day <= now {
            if let data = try? Data(contentsOf: file(for: day)) {
                for line in data.split(separator: 0x0A) {
                    if let m = try? decoder.decode(HistoryMinute.self, from: line),
                       m.t >= Int(start.timeIntervalSince1970) { out.append(m) }
                }
            }
            guard let next = Calendar.current.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return out.sorted { $0.t < $1.t }
    }

    func prune(now: Date = Date()) {
        guard let oldest = Calendar.current.date(byAdding: .day, value: -Self.daysKept, to: now),
              let files = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return }
        let keepFrom = file(for: oldest).lastPathComponent
        for f in files where f.hasSuffix(".jsonl") && f < keepFrom {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(f))
        }
    }

    func file(for day: Date) -> URL {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: day)
        return folder.appendingPathComponent(
            String(format: "%04d-%02d-%02d.jsonl", c.year ?? 0, c.month ?? 0, c.day ?? 0))
    }
}

/// What a stretch of history adds up to.
struct HistorySummary: Equatable {
    struct User: Equatable, Identifiable {
        var name: String
        /// CPU time in seconds.
        var seconds: Double
        /// The most memory it held in any minute, in megabytes.
        var peakMB: Int
        var id: String { name }
    }
    /// A stretch when work was queueing for the CPU.
    struct Busy: Equatable { var from: Int; var to: Int; var who: String? }

    var users: [User] = []
    var averageCPU = 0.0
    var busiest: HistoryMinute?
    var longestBusy: Busy?
    var minutes = 0
    var hotMinutes = 0

    init() {}

    init(_ all: [HistoryMinute]) {
        minutes = all.reduce(0) { $0 + $1.span } / 60
        hotMinutes = all.reduce(0) { $0 + ($1.hot == 1 ? $1.span : 0) } / 60
        var sum: [String: User] = [:]
        var weighted = 0.0, seconds = 0.0
        for m in all {
            weighted += m.cpu * Double(m.span)
            seconds += Double(m.span)
            if m.cpu > (busiest?.cpu ?? -1) { busiest = m }
            for w in m.who {
                var u = sum[w.n] ?? User(name: w.n, seconds: 0, peakMB: 0)
                u.seconds += w.c
                u.peakMB = max(u.peakMB, w.m)
                sum[w.n] = u
            }
        }
        averageCPU = seconds > 0 ? weighted / seconds : 0
        users = sum.values.sorted { ($0.seconds, $1.name) > ($1.seconds, $0.name) }
        longestBusy = Self.longestBusy(all)
    }

    /// Busy means more work waiting than cores to run it. Two quiet minutes in
    /// a row end a stretch; one does not.
    static func longestBusy(_ all: [HistoryMinute]) -> Busy? {
        var best: Busy?, run: [HistoryMinute] = [], quiet = 0
        func close() {
            defer { run = []; quiet = 0 }
            guard let a = run.first, let b = run.last, b.t - a.t >= 300 else { return }
            if b.t - a.t <= (best.map { $0.to - $0.from } ?? 0) { return }
            var who: [String: Double] = [:]
            for m in run { for w in m.who { who[w.n, default: 0] += w.c } }
            best = Busy(from: a.t, to: b.t, who: who.max { $0.value < $1.value }?.key)
        }
        for m in all {
            if let last = run.last, m.t - last.t > 240 { close() }
            if m.queue >= 1 { run.append(m); quiet = 0 }
            else if !run.isEmpty { quiet += 1; if quiet >= 2 { close() } }
        }
        close()
        return best
    }
}
