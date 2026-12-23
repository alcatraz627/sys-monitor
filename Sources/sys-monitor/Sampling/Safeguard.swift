import Foundation

/// The Mac's safeguard, zrecover, as this app reads and steers it.
///
/// zrecover alone decides what is slowed or stopped. This app shows what it is
/// watching, says why it acted, and passes a person's choices to its own
/// command, which checks them. Without zrecover everything here is absent.
enum Safeguard {
    /// The command, or nil on a Mac without it.
    static let tool: String? = {
        let home = NSHomeDirectory()
        return ["\(home)/.local/bin/zrecover", "/opt/homebrew/bin/zrecover", "/usr/local/bin/zrecover"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }()
    /// A render sets this, so the safeguard's screens draw on any Mac.
    static var pretend = false
    static var exists: Bool { pretend || tool != nil }

    struct Failed: Error, Equatable { let text: String }

    /// Something asked of it that did not work: a state to show, and its own
    /// words for whoever wants them.
    struct Problem: Equatable, Sendable {
        var says: String, raw: String
        static let silent = "Not answering"

        /// What did not happen, by what was asked.
        static func refused(_ command: [String], _ e: Failed) -> Problem {
            Problem(says: command.first != "daemon" ? "Not changed" : command.last == "start" ? "Not started" : "Not restarted", raw: e.text)
        }
    }

    /// Run one command and wait for it. Never called on the main thread.
    /// Its daemon takes up to 45 seconds to start, because macOS waits between two
    /// starts, and it says how that went only then.
    static func run(_ args: [String], limit: TimeInterval? = nil) -> Result<Data, Failed> {
        let limit = limit ?? (args.first == "daemon" ? 50 : 6)
        guard let tool else { return .failure(Failed(text: "zrecover is not installed")) }
        guard let a = Command.run(tool, args, limit: limit) else { return .failure(Failed(text: "zrecover gave no answer")) }
        guard a.status == 0 else {
            let line = String(decoding: a.err, as: UTF8.self).split(separator: "\n").first.map { plain(String($0)) } ?? "zrecover gave no answer"
            return .failure(Failed(text: line))
        }
        return .success(a.out)
    }

    /// Text without the colours a terminal would show.
    static func plain(_ s: String) -> String {
        s.replacingOccurrences(of: "\u{1B}\\[[0-9;]*m", with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }

    // MARK: - What it did

    /// One thing the safeguard did or is about to do.
    struct Event: Equatable, Identifiable, Sendable {
        enum Kind: String, Sendable {
            case stopped = "kill", slowed = "demote", restored = "restore"
            case countdown = "kill-countdown", calledOff = "kill-cancelled", warned = "warn-size"
        }
        var at: Int
        var kind: Kind
        var pid: Int32
        var name: String
        var detail: String?
        /// What to match to give it more room: the program's own name.
        var program: String
        var gb: Double
        var cores: Double?
        var rule: String?
        /// The safeguard's own words. Figures and names of limits only.
        var reason: String
        var ok = true
        /// The busiest of this user's processes at that moment.
        var burners: [Burner] = []
        struct Burner: Equatable, Sendable { var name: String; var cores: Double }
        var id: String { "\(at)-\(pid)-\(kind.rawValue)" }
    }

    static func event(from line: Data) -> Event? {
        guard let d = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let kind = (d["action"] as? String).flatMap(Event.Kind.init(rawValue:)),
              d["dry_run"] as? Bool != true,
              let at = (d["ts"] as? String).flatMap(ZrecoverLog.time),
              let pid = d["pid"] as? Int else { return nil }
        let f = facts(d["cmd"] as? String ?? ""), id = ProcessNaming.identify(f)
        return Event(at: at, kind: kind, pid: Int32(truncatingIfNeeded: pid), name: id.title, detail: id.detail,
                     program: program(f, id), gb: d["mem_gb"] as? Double ?? 0, cores: d["cores"] as? Double,
                     rule: d["rule"] as? String, reason: d["reason"] as? String ?? "", ok: d["ok"] as? Bool ?? true,
                     burners: (d["burners"] as? [[String: Any]] ?? []).compactMap { b in
                         guard let name = b["name"] as? String, let cores = b["cores"] as? Double else { return nil }
                         return .init(name: ProcessNaming.identify(facts(name)).title, cores: cores)
                     })
    }

    /// The program of a command line that runs something inside an app, whose
    /// path can have spaces in it. What follows the program is an argument and
    /// must not be taken for part of its name, so a word belongs to the name
    /// only when the file is there or the app has that name.
    private static func appProgram(_ line: String) -> String? {
        let end = [" -", " /"].compactMap { line.range(of: $0)?.lowerBound }.min() ?? line.endIndex
        // An option can come after a space inside the path: look past it once.
        guard let app = line.range(of: ".app/Contents/") else { return nil }
        let stop = app.upperBound <= end ? end
            : [" -", " /"].compactMap { line.range(of: $0, range: app.upperBound..<line.endIndex)?.lowerBound }.min() ?? line.endIndex
        let whole = String(line[..<stop])
        guard let slash = whole.lastIndex(of: "/") else { return nil }
        let folder = String(whole[...slash]), words = whole[whole.index(after: slash)...].split(separator: " ").map(String.init)
        guard let first = words.first else { return nil }
        for n in stride(from: words.count, to: 1, by: -1) {
            let name = words.prefix(n).joined(separator: " ")
            if FileManager.default.fileExists(atPath: folder + name) { return folder + name }
        }
        let apps = folder.split(separator: "/").filter { $0.hasSuffix(".app") }.map { String($0.dropLast(4)) }
        let tail = words.joined(separator: " ")
        return folder + (apps.reversed().first { tail == $0 || tail.hasPrefix($0 + " ") } ?? first)
    }

    /// A command line as the naming rules read it.
    static func facts(_ line: String) -> ProcessNaming.Facts {
        var program = line.split(separator: " ", maxSplits: 1).first.map(String.init) ?? ""
        var rest = String(line.dropFirst(program.count))
        if line.hasPrefix("/"), let inApp = appProgram(line) {
            program = inApp
            rest = String(line.dropFirst(inApp.count))
        }
        // The log shortens a busy process to its name and first options, and an
        // app's name has spaces in it: "Google Chrome Helper --type".
        if !line.hasPrefix("/"), line.hasPrefix("Google Chrome") {
            let end = line.range(of: " --")?.lowerBound ?? line.endIndex
            program = String(line[..<end])
            rest = String(line[end...])
        }
        let args = [program] + rest.split(separator: " ").map(String.init)
        return .init(name: (program as NSString).lastPathComponent, path: program.hasPrefix("/") ? program : nil, args: args)
    }

    private static func program(_ f: ProcessNaming.Facts, _ id: ProcessIdentity) -> String {
        // An interpreter is named for its script, which is what tells it apart.
        id.symbol == "curlybraces" ? id.title : ProcessNaming.programName(f)
    }

    /// Events since `start`, oldest first. Only the end of the log is read.
    static func events(since start: Date, in url: URL = ZrecoverLog.file, tail: UInt64 = 3_000_000) -> [Event] {
        guard let h = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? h.close() }
        let end = (try? h.seekToEnd()) ?? 0
        try? h.seek(toOffset: end > tail ? end - tail : 0)
        guard let data = try? h.readToEnd() else { return [] }
        let keys = ["kill", "demote", "restore", "kill-countdown", "kill-cancelled", "warn-size"].map { Data("\"action\": \"\($0)\"".utf8) }
        return data.split(separator: 0x0A).compactMap { line in
            keys.contains { line.range(of: $0) != nil } ? event(from: Data(line)) : nil
        }.filter { $0.at >= Int(start.timeIntervalSince1970) }
    }

    /// What is counting down to a stop, and how long it has left. A countdown
    /// ends in a stop, is called off, or its process goes by itself.
    static func pending(_ all: [Event], now: Date = Date(), alive: (Int32) -> Bool = { kill($0, 0) == 0 }) -> [(event: Event, left: Int)] {
        var open: [Int32: Event] = [:]
        for e in all {
            if e.kind == .countdown { open[e.pid] = e }
            else if e.kind == .stopped || e.kind == .calledOff || e.kind == .restored { open[e.pid] = nil }
        }
        return open.values.compactMap { e in
            let left = due(e) - Int(now.timeIntervalSince1970)
            // It may run over while the safeguard makes sure, but not by much.
            return left > -30 && alive(e.pid) ? (e, max(left, 0)) : nil
        }.sorted { $0.left < $1.left }
    }

    /// When a countdown runs out.
    static func due(_ e: Event) -> Int {
        e.at + (e.reason.range(of: "kill in ([0-9]+)s", options: .regularExpression)
            .flatMap { Int(e.reason[$0].filter(\.isNumber)) } ?? 45)
    }

    /// What runs at a low priority because the safeguard put it there.
    static func slowed(_ all: [Event], alive: (Int32) -> Bool = { kill($0, 0) == 0 }) -> [Event] {
        var last: [Int32: Event] = [:]
        for e in all where e.kind == .slowed || e.kind == .restored || e.kind == .stopped { last[e.pid] = e }
        return last.values.filter { $0.kind == .slowed && $0.ok && alive($0.pid) }.sorted { $0.at > $1.at }
    }

    /// Why, in words a person can act on.
    static func why(_ e: Event) -> String {
        let r = e.reason
        func number(_ pattern: String) -> String? {
            r.range(of: pattern, options: .regularExpression).map { String(r[$0].filter { $0.isNumber || $0 == "." }) }
        }
        let cores = e.cores.map { String(format: "%.1f cores", $0) } ?? "the CPU"
        if r.hasPrefix("footprint") {
            let used = SizeText.gb(e.gb), limit = number(">= [0-9.]+")
            return limit.map { "Used \(used), over its \($0) GB \(e.kind == .warned ? "warning" : "limit")" } ?? "Used \(used)"
        }
        if r.contains("pressure=") { return "The Mac ran short of memory and it held \(SizeText.gb(e.gb))" }
        if r.contains("machine frozen") { return "The Mac was overloaded and it used the most, \(cores)" }
        if r.contains("still hot") { return "Kept using \(cores) after it was slowed" }
        if r.contains("in a freeze") { return "Used \(cores) while the Mac was overloaded" }
        if r.contains("cores for") { return "Used \(cores) for \(number("for [0-9]+s") ?? "some") s" }
        if r.contains("cleared") { return "It calmed down in time" }
        return "The Mac calmed down"
    }

    /// What came of it. One that failed left the process as it was.
    static func says(_ e: Event) -> String {
        e.ok ? says(e.kind) : e.kind == .slowed ? "Not slowed" : "Not stopped"
    }

    static func says(_ k: Event.Kind) -> String {
        switch k {
        case .stopped: return "Stopped"
        case .slowed: return "Slowed"
        case .restored: return "Back to speed"
        case .countdown: return "Stopping soon"
        case .calledOff: return "Left running"
        case .warned: return "Warned"
        }
    }

    /// The command that would have kept it running, for the next time.
    static func remedy(_ e: Event) -> [String]? {
        // A bare interpreter would give the room to every script on the Mac.
        guard !["node", "python", "bun", "deno", "ruby", "perl", "bash"].contains(where: e.program.lowercased().hasPrefix) || e.program.contains("."),
              [.stopped, .countdown, .slowed, .warned].contains(e.kind), e.program.filter({ $0.isLetter || $0.isNumber }).count >= 4 else { return nil }
        let match = NSRegularExpression.escapedPattern(for: e.program)
        if e.kind == .slowed { return ["allow", "--match", match, "--class", "protected", "--for", "2h"] }
        if e.cores != nil, !e.reason.hasPrefix("footprint"), !e.reason.contains("pressure") {
            return ["allow", "--match", match, "--class", "slow-only", "--for", "2h"]
        }
        // More than zrecover gives at most is nothing to offer.
        return Double(roomFor(e.gb)) > e.gb ? ["allow", "--match", match, "--gb", String(roomFor(e.gb)), "--for", "2h"] : nil
    }

    /// Half as much again, in whole gigabytes, inside what zrecover allows.
    static func roomFor(_ gb: Double, most: Double = 48) -> Int { Int(min(max((gb * 1.5).rounded(.up), 4), most)) }

    /// The remedy as a button says it.
    static func offer(_ args: [String]) -> String {
        guard args.count > 4 else { return "Allow it" }
        switch args[4] {
        case "protected": return "Leave it alone for 2 hours"
        case "slow-only": return "Only slow it for 2 hours"
        default: return "Allow \(args[4]) GB for 2 hours"
        }
    }

    static func shellLine(_ args: [String]) -> String {
        "zrecover " + args.map { a in
            a.allSatisfy { $0.isLetter || $0.isNumber || "-_./".contains($0) } ? a : "'" + a.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }.joined(separator: " ")
    }

    // MARK: - What it is watching

    struct Policy: Equatable, Sendable {
        struct Rule: Equatable, Identifiable, Sendable {
            var name: String
            var stopGB: Double?
            var warnGB: Double?
            var slowCores: Double?
            var firstToGo: Bool
            var id: String { name }
        }
        var profile: String?
        var about: String?
        /// The general limits, by zrecover's own names.
        var numbers: [String: Double] = [:]
        var rules: [Rule] = []
        var neverStopped: [String] = []
        var onlySlowed: [String] = []
        var file = ""
        func number(_ key: String) -> Double { numbers[key] ?? 0 }
    }

    static func policy(from data: Data) -> Policy? {
        guard let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let e = d["effective"] as? [String: Any] else { return nil }
        var p = Policy(profile: e["profile"] as? String, about: e["description"] as? String)
        for (k, v) in e { if let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() { p.numbers[k] = n.doubleValue } }
        p.rules = (e["rules"] as? [[String: Any]] ?? []).compactMap { r in
            guard let name = r["name"] as? String else { return nil }
            return .init(name: name, stopGB: (r["kill_proc_gb"] as? NSNumber)?.doubleValue, warnGB: (r["warn_proc_gb"] as? NSNumber)?.doubleValue,
                         slowCores: (r["cpu_demote_cores"] as? NSNumber)?.doubleValue, firstToGo: r["pressure_first"] as? Bool ?? false)
        }
        p.neverStopped = e["protected"] as? [String] ?? []
        p.onlySlowed = e["slow_only"] as? [String] ?? []
        p.file = d["path"] as? String ?? ""
        return p
    }

    struct Grant: Equatable, Identifiable, Sendable {
        var id: String
        var who: String
        var what: String
        var until: Int
    }

    /// One process held against the limit that applies to it.
    struct Held: Equatable, Identifiable, Sendable {
        var pid: Int32
        var name: String
        var detail: String?
        var gb: Double
        var limit: Double
        /// Held to the general limit, and not to a rule or an allowance.
        var general = false
        var id: Int32 { pid }
        var share: Double { limit > 0 ? gb / limit : 0 }
        var near: Bool { share >= 0.7 }
    }

    struct Status: Equatable, Sendable {
        enum State: Equatable, Sendable { case watching, paused(until: Int?), off }
        var state: State = .off
        var short = false
        var grants: [Grant] = []
        var held: [Held] = []
    }

    /// `name` turns a process number into the name the rest of the panel uses.
    static func status(from data: Data, policy: Policy?, name: (Int32, ProcessNaming.Facts) -> ProcessIdentity) -> Status? {
        guard let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let now = d["readings"] as? [String: Any], let daemon = d["daemon"] as? [String: Any] else { return nil }
        var s = Status()
        let runs = daemon["alive"] as? Bool == true && daemon["fresh"] as? Bool == true
        if now["paused"] as? Bool == true { s.state = .paused(until: (now["paused_until"] as? NSNumber)?.intValue) }
        else { s.state = runs ? .watching : .off }
        s.short = (now["pressure"] as? Int ?? 1) > 1
        s.grants = grants(d["grants"] as? [[String: Any]] ?? []) { pid in name(pid, .init(name: "")).title }
        let given = Dictionary((d["grants"] as? [[String: Any]] ?? []).compactMap { g in
            (g["id"] as? String).map { ($0, (g["gb"] as? NSNumber)?.doubleValue ?? 0) }
        }, uniquingKeysWith: { a, _ in a })
        s.held = (d["top_mem"] as? [[String: Any]] ?? []).compactMap { r in
            guard let pid = r["pid"] as? Int, let gb = (r["mem_gb"] as? NSNumber)?.doubleValue, let kind = r["class"] as? String else { return nil }
            let limit: Double
            switch kind {
            case "rule":
                limit = policy?.rules.first { $0.name == r["rule"] as? String }?.stopGB ?? policy?.number("kill_proc_gb") ?? 0
            case "grant": limit = (r["grant"] as? String).flatMap { given[$0] } ?? 0
            case "killable": limit = policy?.number("kill_proc_gb") ?? 0
            default: return nil   // never stopped, so nothing to be near
            }
            guard limit > 0 else { return nil }
            let id = name(Int32(truncatingIfNeeded: pid), facts(r["cmd"] as? String ?? ""))
            return Held(pid: Int32(truncatingIfNeeded: pid), name: id.title, detail: id.detail, gb: gb, limit: limit, general: kind == "killable")
        }.sorted { $0.share > $1.share }
        return s
    }

    static func grants(_ rows: [[String: Any]], name: (Int32) -> String) -> [Grant] {
        rows.compactMap { g in
            guard let id = g["id"] as? String, let until = (g["until"] as? NSNumber)?.intValue else { return nil }
            let who = (g["pid"] as? Int).map { name(Int32(truncatingIfNeeded: $0)) } ?? (g["match"] as? String ?? "").replacingOccurrences(of: "\\", with: "")
            let what: String
            switch g["class"] as? String {
            case "protected": what = "never stopped"
            case "slow-only": what = "only slowed"
            default: what = "up to \(Int((g["gb"] as? NSNumber)?.doubleValue ?? 0)) GB"
            }
            return Grant(id: id, who: who, what: what, until: until)
        }
    }

    /// What applies to one process, in a line for its details.
    static func verdict(from data: Data) -> String? {
        guard let r = (try? JSONSerialization.jsonObject(with: data) as? [[String: Any]])?.first, let kind = r["class"] as? String else { return nil }
        switch kind {
        case "protected": return "The safeguard never stops this"
        case "slow-only": return "The safeguard may slow this, never stop it"
        default:
            guard let l = r["limits"] as? [String: Any], let gb = (l["kill_proc_gb"] as? NSNumber)?.doubleValue else { return nil }
            return "The safeguard stops this above \(SizeText.limit(gb))" + (kind == "grant" ? ", for now" : "")
        }
    }


    /// Rule names are the safeguard's own; these say what each covers.
    static func ruleTitle(_ name: String) -> String {
        ["testing-browser": "Test browsers", "chrome-tab": "Chrome tabs", "ollama": "Local models", "steam": "Steam and its games",
         "servers": "Dev servers and scripts"][name] ?? name.replacingOccurrences(of: "-", with: " ").capitalizedFirst
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

/// The safeguard as the open panel and Settings show it. Asking zrecover costs
/// a quarter of a second of CPU, so it happens only while its own screen is
/// open; the rest of the time only the end of its log is looked at.
@MainActor
final class SafeguardModel: ObservableObject {
    @Published private(set) var status: Safeguard.Status?
    @Published private(set) var policy: Safeguard.Policy?
    @Published private(set) var profiles: [String] = []
    @Published private(set) var events: [Safeguard.Event] = []
    @Published private(set) var pending: [(event: Safeguard.Event, left: Int)] = []
    @Published private(set) var slowed: [Safeguard.Event] = []
    @Published private(set) var busy = false
    /// What went wrong with the last thing asked of it.
    @Published private(set) var problem: Safeguard.Problem?

    /// The panel and Settings read the same one, so a limit changed in either
    /// shows in both.
    static let shared = SafeguardModel()

    struct Fixture { var status: Safeguard.Status; var policy: Safeguard.Policy; var events: [Safeguard.Event]; var pending: [Safeguard.Event]; var slowed: [Safeguard.Event] }
    /// Set by a render, which must not ask the real one.
    static var fixture: Fixture?

    private var lastPeek = Date.distantPast, lastAsk = Date.distantPast
    private var asking = false
    /// Something changed while an answer was on its way, so ask once more.
    private var owed = false

    /// The cheap look: has a countdown begun?
    func peek(now: Date = Date()) {
        if show(Self.fixture) { return }
        guard Safeguard.exists, now.timeIntervalSince(lastPeek) >= 5 else { return }
        lastPeek = now
        Task.detached(priority: .utility) {
            let recent = Safeguard.events(since: now.addingTimeInterval(-180), tail: 60_000)
            let next = Safeguard.pending(recent)
            await MainActor.run {
                if next.map(\.event) != self.pending.map(\.event) || !next.isEmpty { self.pending = next }
            }
        }
    }

    /// The full look, for its own screen.
    func ask(force: Bool = false, now: Date = Date()) {
        if show(Self.fixture) { return }
        if asking { owed = owed || force; return }
        guard Safeguard.exists, force || now.timeIntervalSince(lastAsk) >= 15 else { return }
        asking = true
        lastAsk = now
        let known = force ? nil : policy
        Task.detached(priority: .userInitiated) {
            let day = Safeguard.events(since: now.addingTimeInterval(-86_400))
            let policy = known ?? (try? Safeguard.run(["config", "show", "--json"]).get()).flatMap(Safeguard.policy)
            let namer = ProcessNamer()
            let answer = Safeguard.run(["status", "--json"])
            let status = (try? answer.get()).flatMap { data in
                Safeguard.status(from: data, policy: policy) { pid, facts in
                    let live = namer.identity(pid: pid, name: ProcessIntrospection.name(for: pid) ?? facts.name)
                    return live.title.isEmpty ? ProcessNaming.identify(facts) : live
                }
            }
            var raw = "zrecover gave no answer"
            if case .failure(let e) = answer { raw = e.text }
            let said = raw
            let names = known == nil ? (try? Safeguard.run(["profile", "list"]).get()).map(Self.profileNames) : nil
            await MainActor.run {
                self.asking = false
                defer { if self.owed { self.owed = false; self.ask(force: true) } }
                self.events = day.reversed()
                self.slowed = Safeguard.slowed(day)
                self.pending = Safeguard.pending(day)
                if let policy { self.policy = policy }
                self.status = status
                if let names { self.profiles = names }
                if status == nil { self.problem = .init(says: Safeguard.Problem.silent, raw: said) }
                else if self.problem?.says == Safeguard.Problem.silent { self.problem = nil }
            }
        }
    }

    nonisolated static func profileNames(_ data: Data) -> [String] {
        String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap { line in
            Safeguard.plain(String(line)).drop { $0 == "*" || $0 == " " }.split(separator: " ").first.map(String.init)
        }
    }

    /// Pass a choice on, then read the result back. Several commands run in
    /// order and stop at the first that is refused.
    func tell(_ commands: [[String]], restart: Bool = false, then done: ((Bool) -> Void)? = nil) {
        guard Self.fixture == nil, !busy else { return }
        busy = true
        problem = nil
        Task.detached(priority: .userInitiated) {
            var refused: Safeguard.Problem?
            for c in commands {
                if case .failure(let e) = Safeguard.run(c) { refused = .refused(c, e); break }
            }
            // What was accepted is on disk, so it is put in force either way.
            let again = ["daemon", "restart"]
            if restart, case .failure(let e) = Safeguard.run(again) { refused = refused ?? .refused(again, e) }
            let said = refused
            await MainActor.run {
                self.busy = false
                self.problem = said
                self.ask(force: true)
                done?(said == nil)
            }
        }
    }

    private func show(_ f: Fixture?) -> Bool {
        guard let f else { return false }
        status = f.status; policy = f.policy; events = f.events; slowed = f.slowed
        pending = f.pending.map { ($0, 32) }
        profiles = ["creative", "engineering"]
        return true
    }
}
