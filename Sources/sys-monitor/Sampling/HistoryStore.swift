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
