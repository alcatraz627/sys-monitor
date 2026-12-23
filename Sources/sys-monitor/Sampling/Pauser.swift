import Darwin
import Foundation

/// Something a person froze from the panel. It uses no CPU until it is resumed
/// and keeps the memory it holds.
struct PausedItem: Codable, Equatable, Identifiable, Sendable {
    struct Member: Codable, Equatable, Sendable {
        var pid: Int32
        /// When it started: a number passes to another process once its own ends.
        var started: Double
    }
    /// The row it was paused from.
    var pid: Int32
    var title: String
    /// In the order they were stopped.
    var members: [Member]
    var id: Int32 { pid }
}

/// Stops and continues processes, with everything they started.
enum Pauser {
    /// Terminals hold the sessions a person would resume from.
    private static let terminals: Set<String> = ["Ghostty", "Terminal", "iTerm", "iTerm2", "kitty", "Alacritty", "WezTerm", "Warp"]

    /// The processes to stop for a row, or nil when it must not be paused:
    /// macOS itself, another user's process, a terminal, or anything this app
    /// runs under.
    static func plan(for row: ProcSample, in all: [ProcSample], me: Int32 = getpid(),
                     pathOf: (Int32) -> String? = ProcessIntrospection.executablePath) -> [Int32]? {
        var children: [Int32: [ProcSample]] = [:], byPid: [Int32: ProcSample] = [:]
        for p in all { children[p.ppid, default: []].append(p); byPid[p.pid] = p }
        var out = row.members > 1 ? row.memberPids : [row.pid], seen = Set(out), i = 0
        while i < out.count, out.count < 800 {
            for c in children[out[i]] ?? [] where seen.insert(c.pid).inserted { out.append(c.pid) }
            i += 1
        }
        for pid in out {
            guard pid > 1, pid != me, let p = byPid[pid], !p.isRestricted, !terminals.contains(p.owner) else { return nil }
            guard let path = pathOf(pid) else { return nil }
            // The shells and small tools a script starts live in /bin and /usr/bin.
            if ["/System/", "/usr/libexec/", "/usr/sbin/", "/sbin/", "/Library/Apple/"].contains(where: path.hasPrefix) { return nil }
        }
        // A shell that sees its command stop takes the terminal back, and the
        // command could not read from it again. Stopped first, it sees nothing.
        // A command in the background never had the terminal, so its shell runs on.
        for pid in out {
            if let up = byPid[pid]?.ppid, let shell = byPid[up], shell.owner == "Shells", !shell.isRestricted,
               Leftovers.basics(up)?.terminal == true, hasTheTerminal(pid), seen.insert(up).inserted { out.append(up) }
        }
        // For the same reason, whatever started a process stops before it.
        func depth(_ pid: Int32) -> Int {
            var n = 0, at = pid
            while n < 64, let up = byPid[at]?.ppid, seen.contains(up), up != at { n += 1; at = up }
            return n
        }
        return out.map { ($0, depth($0)) }.sorted { ($0.1, $0.0) < ($1.1, $1.0) }.map(\.0)
    }

    /// Whether what is typed in its terminal goes to it.
    private static func hasTheTerminal(_ pid: Int32) -> Bool {
        var b = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &b, size) == size && b.pbi_pgid == b.e_tpgid
    }

    /// Whether a process is stopped now, by anyone.
    static func isStopped(_ pid: Int32) -> Bool {
        var b = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &b, size) == size && b.pbi_status == UInt32(SSTOP)
    }

    static func started(_ pid: Int32) -> Double? { Leftovers.basics(pid)?.started.timeIntervalSince1970 }

    /// Returns what was stopped. A process already stopped by someone else is
    /// left out, so that resuming does not start it.
    static func pause(_ pids: [Int32], pid: Int32, title: String) -> PausedItem? {
        var members: [PausedItem.Member] = []
        for p in pids {
            guard let s = started(p), !isStopped(p), kill(p, SIGSTOP) == 0 else { continue }
            members.append(.init(pid: p, started: s))
        }
        return members.isEmpty ? nil : PausedItem(pid: pid, title: title, members: members)
    }

    /// The last one stopped goes first, so a parent finds its helpers running.
    static func resume(_ item: PausedItem) {
        for m in item.members.reversed() where started(m.pid) == m.started { kill(m.pid, SIGCONT) }
    }

    /// Whether anything in it is still there and still stopped.
    static func holds(_ item: PausedItem) -> Bool {
        item.members.contains { started($0.pid) == $0.started && isStopped($0.pid) }
    }
}

/// What is paused now. It is written down the moment it changes, so a crash of
/// this app cannot leave a process frozen with nothing to say why.
@MainActor
final class PauseModel: ObservableObject {
    static let shared = PauseModel()
    nonisolated static let key = "pausedProcesses"

    @Published private(set) var items: [PausedItem] = []
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        items = Self.stored(defaults)
    }

    /// What an earlier run or another copy left paused, if it still is.
    nonisolated static func stored(_ defaults: UserDefaults = .standard) -> [PausedItem] {
        (defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([PausedItem].self, from: $0) } ?? []).filter(Pauser.holds)
    }

    var pids: Set<Int32> { Set(items.flatMap { $0.members.map(\.pid) }) }

    func isPaused(_ p: ProcSample) -> Bool {
        guard !items.isEmpty else { return false }
        return pids.contains(p.pid) || !pids.isDisjoint(with: p.memberPids)
    }

    /// False when it must not or could not be paused.
    @discardableResult
    func pause(_ row: ProcSample, in all: [ProcSample]) -> Bool {
        guard let plan = Pauser.plan(for: row, in: all),
              let item = Pauser.pause(plan, pid: row.pid, title: row.title) else { return false }
        set(items + [item])
        return true
    }

    func resume(_ row: ProcSample) {
        let mine = Set([row.pid] + row.memberPids)
        let (go, stay) = (items.filter { !mine.isDisjoint(with: $0.members.map(\.pid)) }, items.filter { mine.isDisjoint(with: $0.members.map(\.pid)) })
        go.forEach(Pauser.resume)
        set(stay)
    }

    func resumeAll() {
        items.forEach(Pauser.resume)
        set([])
    }

    /// Drops what has ended or was resumed from somewhere else.
    func check() {
        guard !items.isEmpty, !fixed else { return }
        let still = items.filter(Pauser.holds)
        if still != items { set(still) }
    }

    /// For a render, which must not stop anything.
    func show(_ fixture: [PausedItem]) { items = fixture; fixed = true }
    private var fixed = false

    private func set(_ next: [PausedItem]) {
        items = next
        defaults.set(try? JSONEncoder().encode(next), forKey: Self.key)
        defaults.synchronize()
    }
}
