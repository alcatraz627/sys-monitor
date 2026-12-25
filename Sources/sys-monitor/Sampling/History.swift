import CoreGraphics
import Darwin
import Foundation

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
    private var costs = CostBook()

    /// The widgets that need this to look at processes for them.
    private var serving: Set<String> = []
    private var state = WidgetState()
    private var leftLookedAt = -Double.infinity
    private var onWidgets: (@Sendable (WidgetState) -> Void)?
    /// Looking for what was left behind starts a program, so it is rare.
    static let leftEvery: TimeInterval = 30 * 60
    /// The last quarter of an hour, to know what is going on now without reading the file.
    private var lately: [HistoryMinute] = []
    private var finder = GoneFinder()
    private var goneLookedAt = -Double.infinity

    private struct Reading {
        var at: TimeInterval
        var cpu: CPUTicks
        var net: NetCounters?
        var disk: DiskCounters?
        var used: [Int32: Seen]
        /// The process started last, whose number says how many started before it.
        var newest: Int32
    }

    /// A process as the last reading left it.
    struct Seen: Equatable { var cpuNs: UInt64, endedNs: UInt64, name: String, parent: Int32 }

    static let interval: TimeInterval = 60
    /// Names kept for each minute. The rest is the difference from the total.
    static let namesKept = 6
    /// And of the rest, the largest that hold this many megabytes. An idle app
    /// can hold more memory than any busy one.
    static let largeKept = 3, largeMB = 500
    /// A minute is about a minute. After a longer gap the Mac was asleep, and one
    /// line would stand for all of it.
    static let longest: TimeInterval = 300
    /// Under a few seconds is a timer firing twice after sleep.
    static func isMinute(_ span: TimeInterval) -> Bool { span > 5 && span < longest }

    /// Whether the minutes are written down. Off, it still runs while there is
    /// a limit to watch.
    private var records = true
    private var watch = LimitWatch()
    private var onLimit: (@Sendable ([LimitWatch.Hit]) -> Void)?

    init(store: HistoryStore = HistoryStore()) { self.store = store }

    /// What to run for: a history, limits on apps and projects, or neither.
    func set(records: Bool, limits: [AppLimit], quiet: Double, onLimit: @escaping @Sendable ([LimitWatch.Hit]) -> Void) {
        queue.async { [self] in
            self.records = records
            if !records { SensorKeeper.shared.stop() }
            self.onLimit = onLimit
            watch.limits = limits
            watch.quiet = quiet
        }
        queue.async { [self] in wanted ? start() : stop() }
    }

    private var wanted: Bool { records || !watch.limits.isEmpty || !serving.isEmpty }

    /// Which widgets a person has added. With none, nothing is done for them.
    func serve(_ kinds: Set<String>, _ onWidgets: @escaping @Sendable (WidgetState) -> Void) {
        queue.async { [self] in
            self.onWidgets = onWidgets
            let now = kinds.intersection(WidgetKind.served), new = !now.subtracting(serving).isEmpty
            serving = now
            wanted ? start() : stop()
            if new { lookNow() }
        }
    }

    /// What each app has used since the last minute's reading, for a notice about
    /// to be sent with the panel closed. One more look at the processes, which is
    /// as rare as the notices are. Empty when no minutes are being read.
    func whoNow(_ done: @escaping @Sendable ([AppUse]) -> Void) {
        // The Mac is busy when this is asked, and in the background it would wait for that to pass.
        queue.async(qos: .userInitiated, flags: .enforceQoS) { [self] in
            guard let before else { return done([]) }
            // Right after a reading there is nothing to tell yet.
            guard monoSeconds() - before.at > 5 else {
                queue.asyncAfter(deadline: .now() + 5) { [self] in whoNow(done) }
                return
            }
            guard let now = read() else { return done([]) }
            let span = now.reading.at - before.at, ended = Self.ended(since: before.used, now: now.procs)
            done(Self.totals(now.procs.map { (namer.identity(pid: $0.pid, name: $0.name).owner, Self.spent($0, since: before.used) + (ended[$0.pid] ?? 0), $0.displayMemoryBytes) }, keep: .max)
                .map { AppUse(name: $0.n, cores: $0.c / span, bytes: UInt64($0.m) << 20, processes: 1) })
        }
    }

    /// A widget asked for a fresh reading.
    func lookAgain() { queue.async { [self] in lookNow() } }

    private func lookNow() {
        (leftLookedAt, goneLookedAt) = (-.infinity, -.infinity)
        // Without an earlier reading there is no CPU rate, and the minute does it.
        guard let before, let now = read(), now.reading.at - before.at > 2 else { return }
        feedWidgets(since: before, now: now)
    }

    private func feedWidgets(since before: Reading, now: Now) {
        guard !serving.isEmpty else { return }
        if serving.contains(WidgetKind.memory) {
            let rows = now.procs.map { (owner: namer.identity(pid: $0.pid, name: $0.name).owner, seconds: 0.0, bytes: $0.displayMemoryBytes) }
            state.memory = .init(pressure: Self.pressure(), top: Self.totals(rows, keep: 5, byMemory: true))
        } else { state.memory = nil }
        if serving.contains(WidgetKind.left) {
            if now.reading.at - leftLookedAt >= Self.leftEvery {
                leftLookedAt = now.reading.at
                let span = now.reading.at - before.at
                let all = Self.family(now.procs) { Self.spent($0, since: before.used) / span }.map { p -> ProcSample in
                    var s = p
                    s.identity = namer.identity(pid: p.pid, name: p.name)
                    return s
                }
                state.left = Leftovers.find(in: all).map {
                    .init(title: $0.title, detail: $0.detail, started: Int($0.started.timeIntervalSince1970), mb: Int($0.bytes / 1_048_576))
                }
            }
        } else { state.left = nil }
        if serving.contains(WidgetKind.felt) {
            state.now = Felt.all(lately, now: Int(Date().timeIntervalSince1970)).filter(\.isNow).map(\.kind)
            if now.reading.at - goneLookedAt >= GoneFinder.every {
                goneLookedAt = now.reading.at
                state.gone = finder.find(costs: Array(costs.apps.values))
            }
        } else { (state.now, state.gone) = (nil, nil) }
        onWidgets?(state)
    }

    /// The minute's reading leaves out who started each process, which is the
    /// first thing `Leftovers` asks. Added here, only when that is wanted.
    static func family(_ procs: [ProcRaw], cpu: (ProcRaw) -> Double) -> [ProcSample] {
        procs.map { ProcSample(pid: $0.pid, ppid: ProcessIntrospection.parent(of: $0.pid) ?? 0, name: $0.name, cpu: cpu($0),
                               memBytes: $0.displayMemoryBytes, diskBps: 0, netBps: 0) }
    }

    /// Nobody has pressed a key or moved the pointer for five minutes. Only the hardware counts: agents type too.
    private static func isUntouched() -> Bool {
        CGEventType(rawValue: ~0).map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) >= 300 } ?? false
    }

    private static func pressure() -> Int {
        var raw: Int32 = 1, size = MemoryLayout<Int32>.size
        return sysctlbyname("kern.memorystatus_vm_pressure_level", &raw, &size, nil, 0) == 0 ? Int(raw) : 1
    }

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
            SensorKeeper.shared.stop()
        }
    }

    private func tick() {
        guard let now = read() else { before = nil; return }
        defer { before = now.reading }
        guard let before, var minute = Self.minute(from: before, to: now, namer: namer, hot: heat.read() >= .slowed) else { return }
        if records {
            SensorKeeper.shared.tick(memory: now.memory)
            minute.fan = SensorKeeper.shared.fan
            store.append(minute)
            costs.add(now.procs.compactMap { p in
                ProcessIntrospection.executablePath(for: p.pid).map {
                    .init(path: $0, seconds: Self.spent(p, since: before.used), bytes: p.displayMemoryBytes)
                }
            }, span: now.reading.at - before.at)
            costs.save()
        }
        lately = lately.suffix(14) + [minute]
        feedWidgets(since: before, now: now)
        guard !watch.limits.isEmpty else { return }
        var held: [String: Double] = [:]
        for p in now.procs {
            let id = namer.identity(pid: p.pid, name: p.name), gb = Double(p.displayMemoryBytes) / 1_073_741_824
            held["a/" + id.owner, default: 0] += gb
            if let project = id.project { held["p/" + project, default: 0] += gb }
        }
        let hits = watch.check(held, now: monoSeconds())
        if !hits.isEmpty { onLimit?(hits) }
    }

    private struct Now { var reading: Reading; var memory: MemoryRaw; var procs: [ProcRaw] }

    private func read() -> Now? {
        guard let ticks = try? cpu.readOverallTicks(), let mem = try? memory.read() else { return nil }
        let procs = (try? processes.readUsage()) ?? []
        var used: [Int32: Seen] = [:]
        used.reserveCapacity(procs.count)
        for p in procs { used[p.pid] = Seen(cpuNs: p.cpuTimeNs, endedNs: p.endedNs, name: p.name, parent: p.ppid) }
        return Now(reading: Reading(at: monoSeconds(), cpu: ticks, net: try? net.read(),
                                    disk: try? disk.read(), used: used,
                                    newest: procs.max { $0.startedTicks < $1.startedTicks }?.pid ?? 0),
                   memory: mem, procs: procs)
    }

    private static func minute(from a: Reading, to now: Now, namer: ProcessNamer, hot: Bool) -> HistoryMinute? {
        let b = now.reading
        let span = b.at - a.at
        guard isMinute(span) else { return nil }
        func rate(_ x: UInt64?, _ y: UInt64?) -> Int {
            guard let x, let y else { return 0 }
            return Int(RateMath.bytesPerSec(prev: x, now: y, elapsed: span) ?? 0)
        }
        // A network interface coming or going makes the two totals incomparable.
        let sameNet = a.net?.ifaceSet == b.net?.ifaceSet
        var load = [0.0]
        getloadavg(&load, 1)
        let total = Double(max(now.memory.physicalTotalBytes, 1))
        let who = users(before: a.used, now: now.procs, namer: namer), pressure = pressure()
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
            who: who.apps,
            p: who.projects.isEmpty ? nil : who.projects,
            new: Self.started(from: a.newest, to: b.newest, span: span),
            free: DiskSpaceSampler().read().map { Int($0.freeBytes / 1_000_000_000) },
            away: isUntouched() ? 1 : nil,
            low: pressure > 1 ? pressure : nil)
    }

    private static func users(before: [Int32: Seen],
                              now: [ProcRaw], namer: ProcessNamer) -> (apps: [HistoryUser], projects: [HistoryUser]) {
        namer.forget(except: Set(now.map(\.pid)))
        let ended = ended(since: before, now: now)
        let rows = now.map { (id: namer.identity(pid: $0.pid, name: $0.name), seconds: spent($0, since: before) + (ended[$0.pid] ?? 0), bytes: $0.displayMemoryBytes) }
        return (worthKeeping(rows.map { ($0.id.owner, $0.seconds, $0.bytes) }),
                worthKeeping(rows.compactMap { r in r.id.project.map { ($0, r.seconds, r.bytes) } }))
    }

    /// The busiest, then the largest of those left out. Each counts all it holds,
    /// its idle processes included.
    static func worthKeeping(_ rows: [(owner: String, seconds: Double, bytes: UInt64)]) -> [HistoryUser] {
        let busy = totals(rows, keep: namesKept).filter { $0.c >= 0.05 }
        let large = totals(rows, keep: largeKept, byMemory: true).filter { l in l.m >= largeMB && !busy.contains { $0.n == l.n } }
        return busy + large
    }

    /// CPU seconds since the last reading. A process that was not there a
    /// minute ago did all its work since.
    private static func spent(_ p: ProcRaw, since before: [Int32: Seen]) -> Double {
        let old = before[p.pid].flatMap { $0.name == p.name ? $0.cpuNs : nil } ?? 0
        return p.cpuTimeNs > old ? Double(p.cpuTimeNs - old) / 1e9 : 0
    }

    /// CPU seconds of what each process started and saw end since the last reading.
    ///
    /// A script that runs a hundred short commands does its work in processes that
    /// are gone before a minute is up, and no list of processes ever shows them.
    /// macOS keeps their time in the parent. What had already been counted, for one
    /// that was running at the last reading, is taken off.
    static func ended(since before: [Int32: Seen], now: [ProcRaw]) -> [Int32: Double] {
        var alive: [Int32: ProcRaw] = [:]
        alive.reserveCapacity(now.count)
        for p in now { alive[p.pid] = p }
        func same(_ pid: Int32) -> Bool { alive[pid]?.name == before[pid]?.name }
        var counted: [Int32: UInt64] = [:]
        for (pid, was) in before where alive[pid] == nil || !same(pid) {
            // Up to the first ancestor still running. A loop in the numbers cannot trap it.
            var up = was.parent, steps = 0
            while let old = before[up], alive[up] == nil || !same(up), steps < 32 { up = old.parent; steps += 1 }
            if alive[up] != nil { counted[up, default: 0] += was.cpuNs &+ was.endedNs }
        }
        var out: [Int32: Double] = [:]
        for p in now where p.endedNs > 0 {
            let old = before[p.pid].flatMap { $0.name == p.name ? $0.endedNs : nil } ?? 0
            let gone = old &+ (counted[p.pid] ?? 0)
            if p.endedNs > gone { out[p.pid] = Double(p.endedNs - gone) / 1e9 }
        }
        return out
    }

    /// Processes started each second. macOS hands out their numbers in order, up
    /// to 99999 and round again, so how far the newest one moved is the count.
    static func started(from a: Int32, to b: Int32, span: TimeInterval) -> Int? {
        guard a > 0, b > 0, span > 0 else { return nil }
        return Int((Double(b >= a ? b - a : b - a + 99_900) / span).rounded())
    }

    /// Add up what each app used, busiest first.
    static func totals(_ rows: [(owner: String, seconds: Double, bytes: UInt64)], keep: Int, byMemory: Bool = false) -> [HistoryUser] {
        var sum: [String: (c: Double, m: UInt64)] = [:]
        for r in rows {
            let old = sum[r.owner] ?? (0, 0)
            sum[r.owner] = (old.c + r.seconds, old.m + r.bytes)
        }
        return sum.map { HistoryUser(n: $0.key, c: round2($0.value.c), m: Int($0.value.m / 1_048_576)) }
            .sorted { byMemory ? ($0.m, $1.n) > ($1.m, $0.n) : ($0.c, $1.n) > ($1.c, $0.n) }
            .prefix(keep).map { $0 }
    }

    private static func round3(_ v: Double) -> Double { (v * 1000).rounded() / 1000 }
    private static func round2(_ v: Double) -> Double { (v * 100).rounded() / 100 }
}

/// Notices that an app or project has passed the memory someone set for it.
/// Told once; it has to fall well below the limit before it is told again.
struct LimitWatch {
    struct Hit: Equatable, Sendable { var limit: AppLimit; var gb: Double }
    var limits: [AppLimit] = []
    /// No second notice about the same one within this many seconds.
    var quiet = 300.0
    private var told: [String: Double] = [:]

    init(limits: [AppLimit] = [], quiet: Double = 300) { self.limits = limits; self.quiet = quiet }

    mutating func check(_ held: [String: Double], now: Double) -> [Hit] {
        var hits: [Hit] = []
        for l in limits {
            let gb = held[l.id] ?? 0
            if let t = told[l.id] {
                if gb < l.gb * 0.9, now - t >= quiet { told[l.id] = nil }
            } else if gb >= l.gb {
                told[l.id] = now
                hits.append(Hit(limit: l, gb: gb))
            }
        }
        told = told.filter { t in limits.contains { $0.id == t.key } }
        return hits
    }
}
