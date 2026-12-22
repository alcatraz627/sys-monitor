import Foundation

/// What zrecover, the owner's safeguard daemon, has stopped. It answers "where
/// did my server go" next to the graph that shows why. On a Mac without
/// zrecover there is no log and nothing is shown.
enum ZrecoverLog {
    struct Stop: Equatable, Sendable, Identifiable {
        var at: Int
        var name: String
        var why: String
        var id: String { "\(at)-\(name)" }
    }

    static var file: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/logs/zrecover.jsonl")
    }

    /// The stops since `start`, oldest first. Only the end of the log is read:
    /// it is several megabytes and grows every few seconds.
    static func stops(since start: Date, in url: URL = file, tail: UInt64 = 3_000_000) -> [Stop] {
        guard let h = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? h.close() }
        let end = (try? h.seekToEnd()) ?? 0
        try? h.seek(toOffset: end > tail ? end - tail : 0)
        guard let data = try? h.readToEnd() else { return [] }
        let key = Data(#""action": "kill","#.utf8)
        return data.split(separator: 0x0A).compactMap { line in
            guard line.range(of: key) != nil else { return nil }
            return stop(from: Data(line))
        }.filter { $0.at >= Int(start.timeIntervalSince1970) }
    }

    static func stop(from line: Data) -> Stop? {
        guard let d = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              d["action"] as? String == "kill", d["dry_run"] as? Bool != true, d["ok"] as? Bool != false,
              let ts = d["ts"] as? String, let at = stamp.date(from: ts) else { return nil }
        let args = (d["cmd"] as? String ?? "").split(separator: " ").map(String.init)
        let program = args.first ?? "a process"
        let id = ProcessNaming.identify(.init(name: (program as NSString).lastPathComponent,
                                              path: program.hasPrefix("/") ? program : nil, args: args))
        return Stop(at: Int(at.timeIntervalSince1970), name: id.title, why: why(d["reason"] as? String ?? ""))
    }

    /// The daemon's reason in a few words. Its own text is full of figures.
    static func why(_ reason: String) -> String {
        if reason.contains("cap") || reason.contains("footprint") { return "used too much memory" }
        if reason.contains("pressure") || reason.contains("swap") { return "memory ran short" }
        return "held the CPU"
    }

    /// The daemon writes local time with no zone.
    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return f
    }()
}
