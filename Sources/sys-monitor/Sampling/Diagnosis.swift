import Foundation

/// What is wrong with this Mac and what is behind it, in one text: for a bug
/// report, a colleague or an agent. The panel's copy button and `--diagnose`
/// both give it.
///
/// It names processes, apps and projects and nothing else. A command line, a
/// folder's path or a prompt never appears in it.
struct Diagnosis {
    let facts: [String: Any]

    /// Reads the Mac twice, 0.7 s apart. Nil when its counters cannot be read.
    /// Not for the main thread.
    static func make(now: Date = Date()) -> Diagnosis? {
        guard let r = Headless.read(hours: 1) else { return nil }
        var f = r.json
        let day = Safeguard.tool == nil ? [] : Safeguard.events(since: now.addingTimeInterval(-86_400))
        f["app_version"] = AppFacts.version
        f["mac"] = ["chip": AppFacts.chip, "macos": AppFacts.system]
        f["largest"] = r.samples.sorted { $0.memBytes > $1.memBytes }.prefix(8).map(Headless.row)
        f["left_behind"] = Leftovers.find(in: r.samples).prefix(8).map { l in
            ["name": l.title, "detail": l.detail as Any? ?? NSNull(), "mem_mb": Int(l.bytes >> 20), "processes": l.members.count,
             "started": Int(l.started.timeIntervalSince1970)]
        }
        f["paused"] = PauseModel.stored().map { ["name": $0.title, "processes": $0.members.count, "pid": Int($0.pid)] }
        f["safeguard"] = ["installed": Safeguard.tool != nil,
                          "past_day": day.filter { [.stopped, .slowed, .warned].contains($0.kind) }.suffix(12).map(Why.json)]
        return Diagnosis(facts: f)
    }

    var json: String? {
        (try? JSONSerialization.data(withJSONObject: facts, options: [.sortedKeys, .withoutEscapingSlashes])).map { String(decoding: $0, as: UTF8.self) }
    }

    // MARK: - As text

    var markdown: String {
        let f = facts
        func text(_ k: String) -> String { f[k].map { $0 is NSNull ? "not read" : "\($0)" } ?? "not read" }
        func rows(_ k: String) -> [[String: Any]] { f[k] as? [[String: Any]] ?? [] }
        func say(_ v: Any?) -> String { v.map { $0 is NSNull ? "" : "\($0)" } ?? "" }
        let mac = f["mac"] as? [String: Any] ?? [:]
        let at = Date(timeIntervalSince1970: TimeInterval(f["at"] as? Int ?? 0))
        var out = ["# This Mac now: \(text("state_text").lowercased())", ""]
        out.append("\(Self.stamp.string(from: at)), \(say(mac["macos"])), \(say(mac["chip"])), \(text("cpu_cores")) cores, \(text("mem_total_gb")) GB. Read by sys-monitor \(text("app_version")).")
        if let who = f["state_who"] as? String { out += ["", "Most of it is \(who)."] }
        out += ["", "| Reading | Now |", "|---|---|",
                "| CPU | \(text("cpu_pct"))%, \(text("cpu_waiting_per_core")) waiting per core |",
                "| Memory | \(text("mem_used_gb")) of \(text("mem_total_gb")) GB, pressure \(text("mem_pressure")), swap \(text("swap_used_gb")) GB |",
                "| Disk | \(text("disk_read_mb_s")) read and \(text("disk_write_mb_s")) written MB/s, \(text("storage_free_gb")) of \(text("storage_total_gb")) GB free |",
                "| Network | \(text("net_down_mbps")) down and \(text("net_up_mbps")) up Mbit/s |",
                "| Heat | \(text("heat")) |"]
        if let p = f["battery_pct"] as? Int { out.append("| Battery | \(p)%\((f["battery_plugged_in"] as? Bool) == true ? ", plugged in" : "") |") }

        func table(_ title: String, _ list: [[String: Any]]) {
            guard !list.isEmpty else { return }
            out += ["", "## \(title)", "", "| Process | Doing | Project | CPU cores | Memory GB | Ports | pid |", "|---|---|---|---|---|---|---|"]
            for p in list {
                let ports = (p["ports"] as? [Int] ?? []).map(String.init).joined(separator: " ")
                out.append("| \(Self.cell(say(p["name"]))) | \(Self.cell(say(p["detail"]))) | \(Self.cell(say(p["project"]))) | \(say(p["cpu_cores"])) | \(say(p["mem_gb"])) | \(ports) | \(say(p["pid"])) |")
            }
        }
        table("Most CPU", Array(rows("processes").prefix(6)))
        table("Most memory", Array(rows("largest").prefix(6)))
        let projects = rows("projects").prefix(6)
        if !projects.isEmpty {
            out += ["", "## By project", "", "| Project | Processes | CPU cores | Memory GB |", "|---|---|---|---|"]
            out += projects.map { "| \(Self.cell(say($0["name"]))) | \(say($0["processes"])) | \(say($0["cpu_cores"])) | \(say($0["mem_gb"])) |" }
        }
        func list(_ title: String, _ lines: [String]) {
            guard !lines.isEmpty else { return }
            out += ["", "## \(title)", ""] + lines.map { "- " + $0 }
        }
        list("Left running by closed sessions", rows("left_behind").map { l in
            let since = Self.stamp.string(from: Date(timeIntervalSince1970: TimeInterval(l["started"] as? Int ?? 0)))
            return "\(say(l["name"])): \(say(l["mem_mb"])) MB in \(say(l["processes"])) process\((l["processes"] as? Int) == 1 ? "" : "es"), since \(since)"
        })
        list("Paused by hand", rows("paused").map { "\(say($0["name"])), pid \(say($0["pid"])), with \(say($0["processes"])) in all" })
        list("Stopped or slowed in the past day", ((f["safeguard"] as? [String: Any])?["past_day"] as? [[String: Any]] ?? []).reversed().map { e in
            "\(Self.stamp.string(from: Date(timeIntervalSince1970: TimeInterval(e["at"] as? Int ?? 0)))) \(say(e["name"])), \(say(e["what"])): \(say(e["why"]))"
        })
        if let h = f["history"] as? [String: Any], let users = h["apps"] as? [[String: Any]], !users.isEmpty {
            list("The past hour", ["CPU \(say(h["cpu_avg_pct"]))% on average"] + users.prefix(5).map {
                "\(say($0["name"])): \(say($0["cpu_minutes"])) CPU minutes, up to \(say($0["mem_peak_gb"])) GB"
            })
        }
        return out.joined(separator: "\n") + "\n"
    }

    private static func cell(_ s: String) -> String { s.replacingOccurrences(of: "|", with: "/") }

    static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()
}

/// "What happened to it?", for a process that is gone: did the safeguard stop
/// it, did it crash, or is it still there? Asked by a pid, a name or a port.
struct Why {
    var asked: String
    /// Set when a process that fits is running now.
    var running: [String] = []
    var events: [Safeguard.Event] = []
    var crashes: [(name: String, at: Int)] = []

    var found: Bool { !events.isEmpty || !crashes.isEmpty || !running.isEmpty }

    static func json(_ e: Safeguard.Event) -> [String: Any] {
        ["at": e.at, "name": e.name, "detail": e.detail as Any? ?? NSNull(), "pid": Int(e.pid), "what": Safeguard.says(e.kind).lowercased(),
         "why": Safeguard.why(e), "limit_rule": e.rule as Any? ?? NSNull(), "mem_gb": NSDecimalNumber(string: String(format: "%.1f", e.gb)),
         "worked": e.ok, "busiest_then": e.burners.prefix(5).map { ["name": $0.name, "cores": NSDecimalNumber(string: String(format: "%.1f", $0.cores))] },
         "next_time": Safeguard.remedy(e).map(Safeguard.shellLine) as Any? ?? NSNull()]
    }

    static func ask(_ what: String, days: Double = 7, now: Date = Date(),
                    log: URL = ZrecoverLog.file, reports: URL = Why.reports) -> Why {
        var w = Why(asked: what)
        let start = now.addingTimeInterval(-days * 86_400), namer = ProcessNamer()
        let all = Safeguard.events(since: start, in: log, tail: 12_000_000).filter { $0.kind != .restored && $0.kind != .calledOff }
        func alive() -> [ProcRaw] { (try? ProcessSampler().read()) ?? [] }
        func line(_ p: ProcRaw) -> String {
            let id = namer.identity(pid: p.pid, name: p.name)
            return [id.title, id.detail, "pid \(p.pid)", String(format: "%.1f GB", Double(p.displayMemoryBytes) / 1_073_741_824)].compactMap { $0 }.joined(separator: ", ")
        }
        if what.hasPrefix(":"), let port = UInt16(what.dropFirst()) {
            w.running = alive().filter { Ports.listening($0.pid).contains(port) }.map(line)
        } else if let pid = Int32(what) {
            w.events = all.filter { $0.pid == pid }
            w.running = alive().filter { $0.pid == pid }.map(line)
        } else {
            let needle = what.lowercased()
            func fits(_ names: String?...) -> Bool { names.contains { $0?.lowercased().contains(needle) == true } }
            w.events = all.filter { fits($0.name, $0.program, $0.detail) }
            w.crashes = crashReports(in: reports, since: start).filter { fits($0.name) }
            w.running = alive().filter { p in
                let id = namer.identity(pid: p.pid, name: p.name)
                return fits(id.title, id.detail, id.owner, p.name)
            }.sorted { $0.displayMemoryBytes > $1.displayMemoryBytes }.prefix(5).map(line)
        }
        w.events = w.events.suffix(8).reversed()
        return w
    }

    static let reports = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/DiagnosticReports")

    /// macOS names each report "<program>-<date>-<time>.ips". Only the name is
    /// read. A report that begins with ExcUserFault is of a fault it survived.
    static func crashReports(in folder: URL, since start: Date) -> [(name: String, at: Int)] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).compactMap { f -> (name: String, at: Int)? in
            guard f.hasSuffix(".ips"), !f.hasPrefix("ExcUserFault"),
                  let cut = f.range(of: "-[0-9]{4}-[0-9]{2}-[0-9]{2}-[0-9]{6}", options: .regularExpression),
                  let at = fileStamp.date(from: String(f[cut].dropFirst())), at >= start else { return nil }
            return (String(f[..<cut.lowerBound]), Int(at.timeIntervalSince1970))
        }.sorted { $0.at > $1.at }
    }

    private static let fileStamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd-HHmmss"
        return f
    }()

    var facts: [String: Any] {
        ["version": 1, "asked": asked, "found": found, "running": running, "events": events.map(Self.json),
         "crashes": crashes.prefix(8).map { ["name": $0.name, "at": $0.at] }, "safeguard_installed": Safeguard.tool != nil]
    }

    var text: String {
        var out: [String] = []
        func when(_ t: Int) -> String { Diagnosis.stamp.string(from: Date(timeIntervalSince1970: TimeInterval(t))) }
        for e in events {
            out.append("\(when(e.at))  \(e.name), pid \(e.pid): \(Safeguard.says(e.kind).lowercased()) by the safeguard (zrecover)" + (e.ok ? "" : ", which did not work"))
            out.append("  Why: \(Safeguard.why(e))" + (e.rule.map { " [rule: \($0)]" } ?? ""))
            if !e.burners.isEmpty { out.append("  Busiest then: " + e.burners.prefix(4).map { "\($0.name) \(String(format: "%.1f", $0.cores))" }.joined(separator: ", ") + " (cores)") }
            if let r = Safeguard.remedy(e) { out.append("  Before the next run: \(Safeguard.shellLine(r))") }
        }
        let crashed = Dictionary(grouping: crashes, by: \.name).sorted { $0.value[0].at > $1.value[0].at }
        for (name, list) in crashed.prefix(5) {
            out.append("\(when(list[0].at))  \(name) crashed" + (list.count > 1 ? ", \(list.count) times in 7 days" : "") + ". The report is in ~/Library/Logs/DiagnosticReports")
        }
        out += running.map { "Running now: \($0)" }
        if out.isEmpty {
            out.append("Nothing known about \(asked) in the past 7 days: not running" + (Safeguard.tool == nil ? "" : ", not stopped by the safeguard") + ", no crash report.")
        }
        return out.joined(separator: "\n")
    }
}
