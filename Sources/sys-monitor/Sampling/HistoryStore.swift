import Darwin
import Foundation

// What the app keeps about the past. The widget compiles this file too, so it
// may use nothing else from the app.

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
    /// Who used the CPU, busiest first, then anyone else who held a lot of memory.
    public var who: [HistoryUser]
    /// The same, added up by project. Absent before 1.4.
    public var p: [HistoryUser]?
    /// Processes started each second. Absent before 1.15.
    public var new: Int?
    /// Room left on the startup disk, in gigabytes. Absent before 1.4.
    public var free: Int?
    /// 1 when nobody had touched the Mac for five minutes. Absent before 1.16, and when somebody was there.
    public var away: Int?
    /// The fans, in percent of their full speed. Absent when they were not read.
    public var fan: Int?
    /// macOS's own word for memory when it is short: 2, or 4 when very short. Absent when it is not.
    public var low: Int?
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

/// Any part of a minute's line, so a reader takes only the fields it needs.
protocol HistoryStamped { var t: Int { get } }
extension HistoryMinute: HistoryStamped {}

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
        // A new day is when the oldest one goes.
        if access(url.path, F_OK) != 0 { prune(now: Date(timeIntervalSince1970: TimeInterval(m.t))) }
        // O_APPEND keeps a line whole even if two copies of the app are running.
        let fd = open(url.path, O_RDWR | O_CREAT | O_APPEND, 0o600)
        guard fd >= 0 else { return }
        defer { close(fd) }
        // A line cut short, by a full disk or a crash, must not take this one with it.
        let end = lseek(fd, 0, SEEK_END)
        var last: UInt8 = 0x0A
        if end > 0, pread(fd, &last, 1, end - 1) == 1, last != 0x0A { line.insert(0x0A, at: 0) }
        line.withUnsafeBytes { _ = write(fd, $0.baseAddress, $0.count) }
    }

    /// The minutes since `start`, oldest first. A line that does not read (cut
    /// off by a crash) is left out.
    func load(since start: Date, now: Date = Date()) -> [HistoryMinute] { load(HistoryMinute.self, since: start, now: now) }

    func load<M: Decodable & HistoryStamped>(_ kind: M.Type, since start: Date, now: Date = Date()) -> [M] {
        var out: [M] = []
        let decoder = JSONDecoder()
        var day = Calendar.current.startOfDay(for: start)
        while day <= now {
            if let data = try? Data(contentsOf: file(for: day)) {
                for line in data.split(separator: 0x0A) {
                    if let m = try? decoder.decode(M.self, from: line),
                       m.t >= Int(start.timeIntervalSince1970) { out.append(m) }
                }
            }
            guard let next = Calendar.current.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return out.sorted { $0.t < $1.t }
    }

    /// The last line of each day kept, oldest first, read from the end of each
    /// file so two weeks cost next to nothing.
    func lastOfEachDay<M: Decodable & HistoryStamped>(_ kind: M.Type) -> [M] {
        files.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { url in
            guard let f = try? FileHandle(forReadingFrom: url), let end = try? f.seekToEnd() else { return nil }
            defer { try? f.close() }
            try? f.seek(toOffset: end > 8192 ? end - 8192 : 0)
            guard let tail = try? f.readToEnd() else { return nil }
            return tail.split(separator: 0x0A).reversed().lazy.compactMap { try? JSONDecoder().decode(M.self, from: $0) }.first
        }
    }

    func prune(now: Date = Date()) {
        guard let oldest = Calendar.current.date(byAdding: .day, value: -Self.daysKept, to: now),
              let files = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return }
        let keepFrom = file(for: oldest).lastPathComponent
        for f in files where f.hasSuffix(".jsonl") && f < keepFrom {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(f))
        }
    }

    private var files: [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? [])
            .filter { $0.pathExtension == "jsonl" }
    }

    func bytes() -> Int {
        files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    func clear() { files.forEach { try? FileManager.default.removeItem(at: $0) } }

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
    var projects: [User] = []
    var averageCPU = 0.0
    var busiest: HistoryMinute?
    var longestBusy: Busy?
    var minutes = 0
    var hotMinutes = 0

    init() {}

    init(_ all: [HistoryMinute]) {
        minutes = all.reduce(0) { $0 + $1.span } / 60
        hotMinutes = all.reduce(0) { $0 + ($1.hot == 1 ? $1.span : 0) } / 60
        var sum: [String: User] = [:], work: [String: User] = [:]
        func add(_ w: HistoryUser, to all: inout [String: User]) {
            var u = all[w.n] ?? User(name: w.n, seconds: 0, peakMB: 0)
            u.seconds += w.c
            u.peakMB = max(u.peakMB, w.m)
            all[w.n] = u
        }
        var weighted = 0.0, seconds = 0.0
        for m in all {
            weighted += m.cpu * Double(m.span)
            seconds += Double(m.span)
            if m.cpu > (busiest?.cpu ?? -1) { busiest = m }
            for w in m.who { add(w, to: &sum) }
            for w in m.p ?? [] { add(w, to: &work) }
        }
        averageCPU = seconds > 0 ? weighted / seconds : 0
        users = sum.values.sorted { ($0.seconds, $1.name) > ($1.seconds, $0.name) }
        projects = work.values.sorted { ($0.seconds, $1.name) > ($1.seconds, $0.name) }
        longestBusy = Self.longestBusy(all)
    }

    /// The largest differences between today so far and the same hours
    /// yesterday, in words. Nil until there is a yesterday, and when the two
    /// days are much alike.
    static func sinceYesterday(_ all: [HistoryMinute], now: Date) -> String? {
        let cal = Calendar.current, midnight = cal.startOfDay(for: now)
        guard let before = cal.date(byAdding: .day, value: -1, to: midnight),
              let then = cal.date(byAdding: .day, value: -1, to: now) else { return nil }
        func part(_ a: Date, _ b: Date) -> [HistoryMinute] {
            all.filter { $0.t > Int(a.timeIntervalSince1970) && $0.t <= Int(b.timeIntervalSince1970) }
        }
        let today = part(midnight, now), old = part(before, then)
        // An hour of each, and not a Mac that was asleep for most of one.
        guard today.count >= 60, old.count >= 60, Double(old.count) > Double(today.count) * 0.5,
              Double(today.count) > Double(old.count) * 0.5 else { return nil }
        let a = HistorySummary(today), b = HistorySummary(old)
        let was = Dictionary(b.users.map { ($0.name, $0) }, uniquingKeysWith: { x, _ in x })
        var out: [(size: Double, text: String)] = []
        for u in a.users.prefix(12) {
            // One that did not run yesterday is new, not larger.
            guard let w = was[u.name] else { continue }
            let gb = Double(u.peakMB - w.peakMB) / 1024, cpu = u.seconds - w.seconds
            if abs(gb) >= 1 { out.append((abs(gb), "\(u.name) \(gb > 0 ? "+" : "\u{2212}")\(SizeText.gb(abs(gb)))")) }
            else if abs(cpu) >= 1200 { out.append((abs(cpu) / 1200, "\(u.name) \(cpu > 0 ? "+" : "\u{2212}")\(Int(abs(cpu) / 60)) min of CPU")) }
        }
        if let x = today.last(where: { $0.free != nil })?.free, let y = old.last(where: { $0.free != nil })?.free, abs(x - y) >= 5 {
            out.append((Double(abs(x - y)) / 5, "\(abs(x - y)) GB \(x < y ? "less" : "more") disk free"))
        }
        guard !out.isEmpty else { return nil }
        return out.sorted { $0.size > $1.size }.prefix(2).map(\.text).joined(separator: ", ")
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

    /// The busiest minute of each of `slots` equal parts of a stretch, or nil
    /// where nothing was recorded.
    static func fold(_ all: [HistoryMinute], from: Date, to: Date, slots: Int) -> [HistoryMinute?] {
        var out = [HistoryMinute?](repeating: nil, count: slots)
        let start = from.timeIntervalSince1970, span = max(to.timeIntervalSince(from), 1)
        for m in all {
            let i = Int((Double(m.t) - start) / span * Double(slots))
            guard out.indices.contains(i) else { continue }
            if m.cpu > (out[i]?.cpu ?? -1) { out[i] = m }
        }
        return out
    }
}

public extension HistoryMinute {
    /// How the CPU was doing in that minute, by the rule the panel uses. The
    /// one-minute queue goes on for a while after the work ends, so the load
    /// has to agree.
    var cpuSeverity: MetricSeverity { RateMath.cpuSeverity(utilisation: cpu, runQueuePerCore: queue, gate: 0.60) }
}
