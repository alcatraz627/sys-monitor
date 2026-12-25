import AppKit
import ClaudeMacKit

/// Which programs went away in the past day without being asked to: stopped by the safeguard,
/// crashed, frozen, or not back since the restart. For the What happened widget, and only
/// while a person has it on the desktop.
struct GoneFinder {
    static let every: TimeInterval = 300
    /// Reports already looked into, by file name. Each is opened once, for its first line.
    private var known: [String: String?] = [:]
    /// The past day's stops, and when they were last added to.
    private var stops: [Safeguard.Event] = []
    private var lookedAt = Date.distantPast

    mutating func find(costs: [AppCost], now: Date = Date()) -> [Felt.Gone] {
        let start = now.addingTimeInterval(-86_400)
        // The log is megabytes long, so after the first look only its end is read.
        let isFresh = now.timeIntervalSince(lookedAt) < 2 * Self.every, last = Set(stops.suffix(200).map(\.id))
        let new = isFresh ? Safeguard.events(since: lookedAt.addingTimeInterval(-60), tail: 200_000) : Safeguard.events(since: start)
        stops = (isFresh ? stops : []).filter { $0.at >= Int(start.timeIntervalSince1970) }
            + new.filter { $0.kind == .stopped && $0.ok && !(isFresh && last.contains($0.id)) }
        lookedAt = now
        let stopped = stops.map { Felt.Gone(kind: .stopped, name: $0.name, at: $0.at, times: 1, why: Self.why($0.reason)) }
        return Self.together(stopped + reports(since: start)) + Self.missing(costs, booted: Self.booted(), now: now) {
            !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty
        }
    }

    /// The daemon's reason, short enough for a widget.
    static func why(_ reason: String) -> String { ZrecoverLog.why(reason) }

    /// One line a program, with its latest time and how often.
    static func together(_ all: [Felt.Gone]) -> [Felt.Gone] {
        Dictionary(grouping: all) { "\($0.kind.rawValue) \($0.name)" }.values.compactMap { list in
            var g = list.max { $0.at < $1.at }
            g?.times = list.reduce(0) { $0 + $1.times }
            return g
        }.sorted { ($0.at, $1.name) > ($1.at, $0.name) }
    }

    // MARK: - Reports

    static let shared = URL(fileURLWithPath: "/Library/Logs/DiagnosticReports")

    /// Crashes and freezes of apps a person has installed. A test build or a command that
    /// crashed is somebody's work in progress, and nobody saw it happen.
    private mutating func reports(since start: Date) -> [Felt.Gone] {
        let crashed = Self.files(in: Why.reports, since: start) { $0.hasSuffix(".ips") && !$0.hasPrefix("ExcUserFault") }
        known = known.filter { k in crashed.contains { $0.file == k.key } }
        var out: [Felt.Gone] = []
        for c in crashed {
            if known[c.file] == nil {
                known[c.file] = .some(Self.app(in: Why.reports.appendingPathComponent(c.file)).flatMap(Self.installed))
            }
            if let name = known[c.file] ?? nil { out.append(.init(kind: .crashed, name: name, at: c.at, times: 1)) }
        }
        for f in Self.files(in: Self.shared, since: start, where: { $0.hasSuffix(".hang") || $0.hasSuffix(".spin") }) {
            out.append(.init(kind: .froze, name: f.name, at: f.at, times: 1))
        }
        return out
    }

    /// "Name-2026-12-25-134012.ips" and "Name_2026-12-25-134012_This-Mac.hang", as the name and the time.
    static func files(in folder: URL, since start: Date, where fits: (String) -> Bool) -> [(file: String, name: String, at: Int)] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).compactMap { f in
            guard fits(f), let cut = f.range(of: "[-_][0-9]{4}-[0-9]{2}-[0-9]{2}-[0-9]{6}", options: .regularExpression),
                  let at = stamp.date(from: String(f[cut].dropFirst())), at >= start else { return nil }
            return (f, String(f[..<cut.lowerBound]), Int(at.timeIntervalSince1970))
        }
    }

    /// The app a crash report is about. Its first line is a small record of its own, and nothing after it is read.
    static func app(in report: URL) -> String? {
        guard let h = try? FileHandle(forReadingFrom: report) else { return nil }
        defer { try? h.close() }
        guard let line = (try? h.read(upToCount: 4_096))?.split(separator: 0x0A).first,
              let d = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return nil }
        return d["bundleID"] as? String
    }

    /// The name of an app in an Applications folder, or nil.
    private static func installed(_ id: String) -> String? {
        guard let at = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id), at.path.contains("/Applications/") else { return nil }
        return at.deletingPathExtension().lastPathComponent
    }

    // MARK: - After a restart

    static func booted() -> Int {
        var t = timeval(), size = MemoryLayout<timeval>.size
        return sysctlbyname("kern.boottime", &t, &size, nil, 0) == 0 ? Int(t.tv_sec) : 0
    }

    /// The owner's apps that were there until the Mac restarted and have not run since.
    ///
    /// Asked once login has settled. An app closed by hand before the restart, or opened once
    /// after it, is where its owner wants it.
    static func missing(_ costs: [AppCost], booted: Int, now: Date, isRunning: (String) -> Bool) -> [Felt.Gone] {
        let age = Int(now.timeIntervalSince1970) - booted, hour = booted / 3600
        guard (600..<86_400).contains(age) else { return [] }
        func before(_ a: AppCost) -> Double { a.hours.filter { $0.h == hour - 1 }.reduce(0) { $0 + $1.s } }
        // What was there for the whole of the last hour, as far as anything was recorded in it.
        let most = costs.map(before).max() ?? 0
        guard most >= 600 else { return [] }
        return costs.filter { a in before(a) >= most * 0.8 && !a.hours.contains { $0.h > hour } && !isRunning(a.id) }
            .map { .init(kind: .missing, name: $0.name, at: booted, times: 1) }
    }

    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd-HHmmss"
        return f
    }()
}
