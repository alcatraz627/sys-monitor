import Foundation

/// The Mac claimed for the person at it: while it is on, zrecover runs agents'
/// heavy jobs at a low priority. This app only turns it on and off and says how
/// it stands, and is silent on a Mac whose zrecover does not have it.
struct Mine: Equatable, Sendable {
    var on = false
    /// The app that turned it on by itself, such as a game. Nil when a person did.
    var startedBy: String?
    var from: Int?
    var until: Int?
    /// A round set for later.
    var booked: Booked?
    var slowed = 0
    struct Booked: Equatable, Sendable { var from: Int; var until: Int? }

    static func read(_ data: Data) -> Mine? {
        guard let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let on = d["on"] as? Bool else { return nil }
        func time(_ v: Any?) -> Int? { (v as? NSNumber)?.intValue }
        let why = d["why"] as? String
        var m = Mine(on: on, startedBy: on && why != "owner" ? why : nil, from: on ? time(d["from"]) : nil,
                     until: on ? time(d["until"]) : nil, slowed: time(d["slowed"]) ?? 0)
        if let b = d["booked"] as? [String: Any], let from = time(b["from"]) { m.booked = .init(from: from, until: time(b["until"])) }
        return m
    }

    /// The command for a round that starts now and ends at `until`, or when it is turned off.
    static func command(on: Bool, until: Int?, now: Int) -> [String] {
        guard on else { return ["mine", "off"] }
        return until.map { ["mine", "\(max($0 - now, 1))s"] } ?? ["mine"]
    }

    /// The next time the clock shows what was typed: "23:30", "2330", "9", "11:30 pm". Nil for anything else.
    static func time(typed: String, now: Date = Date(), calendar: Calendar = .current) -> Int? {
        var s = typed.lowercased().filter { !$0.isWhitespace && $0 != "." }
        var half: Int?
        for (word, add) in [("pm", 12), ("am", 0)] where s.hasSuffix(word) { half = add; s.removeLast(2) }
        let parts: [Substring]
        if s.contains(":") { parts = s.split(separator: ":", omittingEmptySubsequences: false) }
        else if s.count > 2 { parts = [s.dropLast(2), s.suffix(2)] }
        else { parts = [s[...], "0"] }
        guard parts.count == 2, s.count <= 5, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }),
              var hour = Int(parts[0]), let minute = Int(parts[1]), minute < 60 else { return nil }
        if let half {
            guard (1...12).contains(hour) else { return nil }
            hour = hour % 12 + half
        }
        guard hour < 24 else { return nil }
        return calendar.nextDate(after: now, matching: DateComponents(hour: hour, minute: minute, second: 0), matchingPolicy: .nextTime)
            .map { Int($0.timeIntervalSince1970) }
    }

    /// `end` moved by some minutes, never into the past and never more than a day ahead.
    static func moved(_ end: Int?, by minutes: Int, now: Int) -> Int {
        min(max((end ?? now) + minutes * 60, now + 60), now + 86_400)
    }
}

/// A turn an agent has with this Mac, or has asked for, as s4s wrote it down.
struct AgentTurn: Equatable, Identifiable, Sendable {
    var who: String
    var from: Int
    var until: Int
    var held: Bool
    var id: String { "\(who)-\(from)-\(held)" }

    static let file = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".claude/state/s4s/state.json")

    /// Turns held now and booked for a set time. One that waits in line has no time yet, so it is counted only.
    static func read(_ data: Data?, now: Int) -> (turns: [AgentTurn], waiting: Int) {
        guard let data, let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              // Nothing in the file counts once whoever keeps it has stopped.
              let beat = ((d["watch"] as? [String: Any])?["beat"] as? NSNumber)?.intValue, now - beat < 30 else { return ([], 0) }
        func n(_ v: Any?) -> Int? { (v as? NSNumber)?.intValue }
        let held = (d["slots"] as? [[String: Any]] ?? []).compactMap { e -> AgentTurn? in
            guard let who = e["who"] as? String, let from = n(e["start"]), let end = n(e["end"]), end > now else { return nil }
            return .init(who: who, from: from, until: end, held: true)
        }
        let queue = d["queue"] as? [[String: Any]] ?? []
        let booked = queue.compactMap { e -> AgentTurn? in
            guard let who = e["who"] as? String, let from = n(e["from"]), from > now else { return nil }
            return .init(who: who, from: from, until: from + (n(e["secs"]) ?? 300), held: false)
        }
        return ((held + booked).sorted { $0.from < $1.from }, queue.count - booked.count)
    }
}

/// Something an agent started and is still at work, with all it started in turn.
/// Mine runs the heavy ones slower. zrecover decides which; this is only the view of them.
struct AgentJob: Equatable, Identifiable, Sendable {
    var id: Int32
    var title: String, detail: String?, symbol: String
    var cores: Double
    /// It runs at the lowest priority now.
    var isSlow = false

    /// The busiest first, from the share of a core that shows. `isSlow` is asked for those alone.
    static func list(_ all: [ProcSample], atLeast: Double = 0.1, isSlow: (Int32) -> Bool = AgentJob.isLow) -> [AgentJob] {
        let sessions = Set(all.filter { ["Claude Code", "Codex"].contains($0.owner) }.map(\.pid))
        // Slowed whoever started them, as zrecover has it.
        let always = Set(all.filter { p in ["qemu-system", "ollama", "llama-server"].contains { p.name.hasPrefix($0) } }.map(\.pid))
        var kids: [Int32: [ProcSample]] = [:]
        for p in all { kids[p.ppid, default: []].append(p) }
        return all.compactMap { top in
            guard !sessions.contains(top.pid), sessions.contains(top.ppid) || always.contains(top.pid) else { return nil }
            var tree = [top], i = 0
            while i < tree.count, tree.count < 800 {
                tree += (kids[tree[i].pid] ?? []).filter { !sessions.contains($0.pid) && !always.contains($0.pid) }
                i += 1
            }
            let cores = tree.reduce(0) { $0 + $1.cpu }
            guard cores >= atLeast else { return nil }
            // Named for what does the work: the first of them is mostly a shell.
            let working = tree.filter { $0.owner != "Shells" }, who = (working.isEmpty ? tree : working).max { $0.cpu < $1.cpu } ?? top
            return AgentJob(id: top.pid, title: who.title, detail: who.identity?.detail, symbol: who.identity?.symbol ?? "terminal", cores: cores, isSlow: isSlow(who.pid))
        }.sorted { ($0.cores, $1.id) > ($1.cores, $0.id) }
    }

    static func isLow(_ pid: Int32) -> Bool {
        var t = proc_taskinfo()
        let size = Int32(MemoryLayout<proc_taskinfo>.size)
        return proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &t, size) == size && t.pti_priority <= 4
    }
}

/// Asking costs zrecover a start of its own, so it is asked when the panel
/// opens, after a choice, and twice a minute while the panel stays open.
@MainActor
final class MineModel: ObservableObject {
    static let shared = MineModel()
    /// Nil until zrecover has answered, and for good where it has no such command.
    @Published private(set) var state: Mine?
    @Published private(set) var turns: [AgentTurn] = []
    @Published private(set) var waiting = 0
    @Published private(set) var problem: String?
    /// The end chosen while it is off. Turning it on uses it; closing the panel forgets it.
    @Published private(set) var draft: Int?
    /// The time everything counts from, moved on once a minute and only while the panel is open.
    @Published private(set) var now = Int(Date().timeIntervalSince1970)
    /// Set by a render, which must not ask the real one.
    static var fixture: (mine: Mine, turns: [AgentTurn], waiting: Int)?

    /// What agents run now, worked out once a reading. While the next one is awaited it is
    /// what the last said, and nil before the first.
    func jobs(from processes: Metric<[ProcSample]>, generation: UInt64) -> [AgentJob]? {
        if let f = Self.fixtureJobs { return f }
        guard case .ok(let all) = processes else { return jobsNow?.list }
        if let j = jobsNow, j.generation == generation { return j.list }
        let list = AgentJob.list(all)
        jobsNow = (generation, list)
        return list
    }
    private var jobsNow: (generation: UInt64, list: [AgentJob])?
    static var fixtureJobs: [AgentJob]?

    /// A choice is on its way and not yet confirmed.
    @Published private(set) var working = false
    /// What zrecover last said itself.
    private var confirmed: Mine?
    private var last = Date.distantPast
    private var asking = false
    private var wanted: [String]?

    /// When it ends, or would if it were turned on now. Nil is no end at all.
    var until: Int? { state?.on == true ? state?.until : draft.flatMap { $0 > now ? $0 : nil } }

    /// For a render of a Mac whose zrecover has no such command.
    func forget() { state = nil; draft = nil; last = Date() }
    func panelClosed() { draft = nil }

    func look(now: Date = Date()) {
        let t = Int(now.timeIntervalSince1970)
        if t / 60 != self.now / 60 { self.now = t }
        if let f = Self.fixture { (state, turns, waiting) = (f.mine, f.turns, f.waiting); return }
        guard Safeguard.tool != nil, !asking, wanted == nil, !working, now.timeIntervalSince(last) >= 30 else { return }
        last = now
        asking = true
        Task.detached(priority: .utility) {
            let answer = (try? Safeguard.run(["mine", "--json"]).get()).flatMap(Mine.read)
            let desk = AgentTurn.read(try? Data(contentsOf: AgentTurn.file), now: t)
            await MainActor.run {
                self.asking = false
                if self.turns != desk.turns { self.turns = desk.turns }
                if self.waiting != desk.waiting { self.waiting = desk.waiting }
                // A choice made in the meantime is newer than this answer.
                guard self.wanted == nil, !self.working else { return }
                // It has answered before, so this is a hitch and not a Mac without it.
                guard answer != nil || self.confirmed == nil else { self.problem = "Not answering"; return }
                if self.problem == "Not answering" { self.problem = nil }
                self.confirmed = answer
                if answer != self.state { self.state = answer }
            }
        }
    }

    func turn(on: Bool) {
        let end = until
        if !on { draft = end }
        set(on: on, until: on ? end : nil)
    }

    func end(at t: Int?) {
        if state?.on == true { set(on: true, until: t) } else { draft = t }
    }

    /// Shows the choice at once and passes it on. Of several in a row only the last is sent.
    private func set(on: Bool, until: Int?) {
        let t = Int(Date().timeIntervalSince1970)
        now = t
        problem = nil
        var m = state ?? Mine()
        (m.from, m.until, m.startedBy) = (on ? m.from ?? t : nil, until, nil)
        if !on { m.slowed = 0 }
        m.on = on
        state = m
        if Self.fixture != nil { Self.fixture?.mine = m; return }
        wanted = Mine.command(on: on, until: until, now: t)
        send()
    }

    private func send() {
        guard !working else { return }
        working = true
        Task { @MainActor in
            // Presses that follow each other quickly become one command.
            try? await Task.sleep(nanoseconds: 300_000_000)
            while let args = wanted {
                wanted = nil
                let (refused, answer) = await Task.detached(priority: .userInitiated) { () -> (String?, Mine?) in
                    var refused: String?
                    if case .failure(let e) = Safeguard.run(args, limit: 10) { refused = e.text }
                    return (refused, (try? Safeguard.run(["mine", "--json"]).get()).flatMap(Mine.read))
                }.value
                if wanted == nil {
                    problem = refused
                    if let answer { (state, confirmed) = (answer, answer) } else if refused != nil { state = confirmed }
                }
            }
            working = false
            last = Date()
        }
    }
}
