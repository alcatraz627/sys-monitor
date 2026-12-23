import Darwin
import Foundation

/// A process still running after the session that started it has closed: a dev
/// server, a build daemon, a test browser. Listed for a person to review.
/// Nothing here ends one by itself.
struct Leftover: Identifiable, Equatable, Sendable {
    let pid: Int32
    let title: String
    let detail: String?
    let symbol: String
    let started: Date
    /// Its own memory and that of everything it started.
    let bytes: UInt64
    /// It and everything it started, the first one first.
    let members: [Int32]

    var id: Int32 { pid }
    /// What "keep" remembers. A pid would be a stranger's after a restart.
    var key: String { "\(title)|\(detail ?? "")" }
}

enum Leftovers {
    /// Younger than this and it may still be somebody's work in progress.
    static let oldEnough: TimeInterval = 30 * 60
    /// Above this share of a core it is doing something.
    static let idleBelow = 0.02

    /// What is known about one process whose parent has gone.
    struct Facts: Sendable {
        var pid: Int32
        var path: String
        var title: String
        /// How it named itself, when it is one of the managers in `keepers`.
        var isKeeper = false
        var hasTerminal: Bool
        var started: Date
        /// Whole numbers among its arguments: a helper is often told the
        /// number of the process it serves.
        var numbers: [Int32] = []
    }

    /// A process with no parent is not proof of anything, so every sign has to
    /// agree: a developer's tool, no terminal, not a job macOS manages, not
    /// serving a process that still runs, half an hour old, and idle with
    /// everything it started.
    static func isLeftBehind(_ f: Facts, treeCPU: Double, treeHasTerminal: Bool,
                             jobs: Set<Int32>, live: Set<Int32>, now: Date) -> Bool {
        guard isDevTool(f.path), !f.isKeeper else { return false }
        guard !f.hasTerminal, !treeHasTerminal else { return false }
        guard !jobs.contains(f.pid) else { return false }
        guard !f.numbers.contains(where: { $0 != f.pid && $0 > 1 && live.contains($0) }) else { return false }
        return now.timeIntervalSince(f.started) >= oldEnough && treeCPU < idleBelow
    }

    private static let tools: Set<String> = [
        "node", "bun", "deno", "ruby", "perl", "java", "bash", "zsh", "sh", "fish", "esbuild",
        "opencode", "codex", "chrome-headless-shell", "headless_shell",
    ]

    static func isDevTool(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent.lowercased()
        if path.contains("ms-playwright") || path.contains("puppeteer") { return true }
        // Homebrew's python lives inside a Python.app; every other app is an app.
        if name.hasPrefix("python") { return true }
        if path.contains(".app/") || path.hasPrefix("/System/") || path.hasPrefix("/usr/libexec/") { return false }
        return tools.contains(name) || name.hasPrefix("qemu-system")
    }

    /// Programs whose job is to stay after the terminal closes.
    static func isKeeper(_ args: [String]) -> Bool {
        guard let first = args.first else { return false }
        if first.hasPrefix("PM2 ") { return true }
        // A guard keeps a model or a server loaded on purpose, and ends it itself.
        return args.dropFirst().prefix(2).contains { ["guard.py", "mem-guard.py", "supervisord"].contains(($0 as NSString).lastPathComponent) }
    }

    /// Whole numbers in the arguments, "--monitor-pid=55927" included. The
    /// arguments themselves go no further than this.
    static func numbers(in args: [String]) -> [Int32] {
        args.dropFirst().compactMap { a in Int32(a) ?? a.split(separator: "=").last.flatMap { Int32($0) } }
    }

    // MARK: - Reading this Mac

    /// `processes` is the panel's own last reading, so this adds only the few
    /// questions that reading does not answer, asked of parentless processes.
    static func find(in processes: [ProcSample], now: Date = Date()) -> [Leftover] {
        var children: [Int32: [ProcSample]] = [:]
        for p in processes { children[p.ppid, default: []].append(p) }
        let live = Set(processes.map(\.pid))
        let suspects = (children[1] ?? []).filter { !$0.isRestricted }.compactMap { p -> (ProcSample, Facts)? in
            guard let path = ProcessIntrospection.executablePath(for: p.pid), isDevTool(path),
                  let b = basics(p.pid), now.timeIntervalSince(b.started) >= oldEnough else { return nil }
            let args = ProcessNamer.arguments(of: p.pid)
            return (p, Facts(pid: p.pid, path: path, title: p.title, isKeeper: isKeeper(args),
                             hasTerminal: b.terminal, started: b.started, numbers: numbers(in: args)))
        }
        // Asking launchd starts a program, so only when there is a suspect.
        guard !suspects.isEmpty, let jobs = launchdJobs() else { return [] }
        return suspects.compactMap { p, f in
            let tree = self.tree(of: p, children)
            guard isLeftBehind(f, treeCPU: tree.reduce(0) { $0 + $1.cpu },
                               treeHasTerminal: tree.dropFirst().contains { basics($0.pid)?.terminal == true },
                               jobs: jobs, live: live, now: now) else { return nil }
            return Leftover(pid: p.pid, title: p.title, detail: p.identity?.detail,
                            symbol: p.identity?.symbol ?? "gearshape", started: f.started,
                            bytes: tree.reduce(0) { $0 &+ $1.memBytes }, members: tree.map(\.pid))
        }
        .sorted { ($0.bytes, $1.pid) > ($1.bytes, $0.pid) }
    }

    private static func tree(of root: ProcSample, _ children: [Int32: [ProcSample]]) -> [ProcSample] {
        var out = [root], i = 0
        while i < out.count, out.count < 500 { out += children[out[i].pid] ?? []; i += 1 }
        return out
    }

    /// When it started, and whether it belongs to a terminal.
    static func basics(_ pid: Int32) -> (started: Date, terminal: Bool)? {
        var b = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &b, size) == size else { return nil }
        return (Date(timeIntervalSince1970: TimeInterval(b.pbi_start_tvsec)),
                b.e_tdev != 0 && b.e_tdev != UInt32.max)
    }

    /// The processes macOS itself started and looks after, or nil when it does
    /// not say. Unknown must not read as "none", which would flag them all.
    private static func launchdJobs() -> Set<Int32>? {
        guard let a = Command.run("/bin/launchctl", ["list"], limit: 5), a.status == 0 else { return nil }
        let jobs = Set(a.text.split(separator: "\n").compactMap { $0.split(separator: "\t").first.flatMap { Int32($0) } })
        return jobs.isEmpty ? nil : jobs
    }

    /// Ask one to quit, with everything it started. Its start time is checked
    /// first: a number can pass to another process between looking and clicking.
    /// Returns false when there was nothing left to ask. `force` ends them
    /// without asking.
    @discardableResult
    static func quit(_ l: Leftover, force: Bool = false) -> Bool {
        guard let b = basics(l.pid), abs(b.started.timeIntervalSince(l.started)) < 1 else { return false }
        // A helper's number passes on in the same way, so only what still hangs
        // under it goes. Settled first, because the first to go sets the rest loose.
        let own = l.members.filter { $0 > 1 && ($0 == l.pid || isUnder($0, l.pid)) }
        // The first one first, so it does not start its helpers again.
        for pid in own { kill(pid, force ? SIGKILL : SIGTERM) }
        return true
    }

    private static func isUnder(_ pid: Int32, _ root: Int32) -> Bool {
        var at = pid
        for _ in 0..<64 {
            guard let up = ProcessIntrospection.parent(of: at), up > 1 else { return false }
            if up == root { return true }
            at = up
        }
        return false
    }
}

/// The list as the open panel shows it, read again every half minute.
@MainActor
final class LeftoverModel: ObservableObject {
    @Published private(set) var found: [Leftover] = []
    /// Asked to quit and not yet gone, and when it was asked.
    @Published private(set) var leaving: [Int32: Date] = [:]
    /// Still there long after it was asked. Asking again will not help.
    @Published private(set) var stayed: Set<Int32> = []
    static let patience: TimeInterval = 10
    /// The one hidden last, for as long as the panel stays open.
    @Published var hidden: Leftover?
    /// The section keeps its place while the first look is under way, and until the panel
    /// closes when that look finds nothing. Only where the last look, however long ago, found some.
    @Published private(set) var isHeld = UserDefaults.standard.bool(forKey: LeftoverModel.foundKey)
    @Published private(set) var hasLooked = false
    private static let foundKey = "leftoversFound"
    func panelClosed() { hidden = nil; if hasLooked { isHeld = false } }
    /// Set by a render, which must not read this Mac's processes.
    static var fixture: [Leftover]?

    private var lastLook = Date.distantPast
    private var looking = false

    func look(at processes: Metric<[ProcSample]>, now: Date = Date()) {
        if let f = Self.fixture { found = f; hasLooked = true; isHeld = false; return }
        guard case .ok(let all) = processes, !looking,
              now.timeIntervalSince(lastLook) >= (leaving.isEmpty ? 30 : 2) else { return }
        looking = true
        lastLook = now
        Task.detached(priority: .utility) {
            let next = Leftovers.find(in: all)
            await MainActor.run {
                self.looking = false
                if next != self.found { self.found = next }
                if !self.hasLooked { self.hasLooked = true }
                let any = !next.isEmpty
                if UserDefaults.standard.bool(forKey: Self.foundKey) != any { UserDefaults.standard.set(any, forKey: Self.foundKey) }
                self.settle(Set(next.map(\.pid)), now: now)
            }
        }
    }

    /// Forgets the ones that went, and gives up waiting for the ones that did not.
    func settle(_ there: Set<Int32>, now: Date) {
        let late = leaving.filter { there.contains($0.key) && now.timeIntervalSince($0.value) >= Self.patience }
        let left = leaving.filter { there.contains($0.key) && late[$0.key] == nil }, still = stayed.intersection(there).union(late.keys)
        if left != leaving { leaving = left }
        if still != stayed { stayed = still }
    }

    /// Asks it to quit. One that has already ignored that is ended.
    func quit(_ l: Leftover, now: Date = Date()) {
        if Leftovers.quit(l, force: stayed.contains(l.pid)) { leaving[l.pid] = now } else { found.removeAll { $0.pid == l.pid } }
        stayed.remove(l.pid)
    }
}
