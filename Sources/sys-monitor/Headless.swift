import Foundation

/// The commands other tools call: they print one answer and exit, so nothing
/// polls this Mac while nobody is asking.
///
///   --json [--hours N]   the machine now, plus N hours of history (--dump is the
///                        same, under the name every Mac app here answers to)
///   --sensors [--hours N]   heat, fans, watts, cores, ports and radios now, plus up
///                        to 24 hours of the background record
///   --who <pid|:port>    what one process is, or what holds a port, on one line
///   --why <pid|name|:port> [--json]   what happened to it: stopped, crashed, running
///   --diagnose [--json]  what is wrong now and what is behind it, as text
///   --names              what every process is, for checking the naming rules
///
/// The format is written down in docs/19-phone-contract.md. Process arguments never
/// appear in it: only app, script and project names do.
enum Headless {
    static func run(_ args: [String]) -> Int32? {
        if args.contains("--diagnose") {
            let d = Diagnosis.make()
            guard let text = args.contains("--json") ? d?.json : d?.markdown else {
                FileHandle.standardError.write(Data("sys-monitor could not read this Mac's counters.\n".utf8))
                return 1
            }
            print(text)
            return 0
        }
        if args.contains("--why") {
            guard let what = value("--why", in: args), !what.isEmpty, !what.hasPrefix("--") else {
                FileHandle.standardError.write(Data("usage: sys-monitor --why <pid|name|:port> [--json]\n".utf8))
                return 2
            }
            let w = Why.ask(what)
            if args.contains("--json"), let d = try? JSONSerialization.data(withJSONObject: w.facts, options: [.sortedKeys, .withoutEscapingSlashes]) {
                print(String(decoding: d, as: UTF8.self))
            } else { print(w.text) }
            return w.found ? 0 : 1
        }
        if args.contains("--sensors") {
            let hours = value("--hours", in: args).flatMap(Double.init) ?? 0
            guard let answer = sensors(hours: min(max(hours, 0), 24)) else {
                FileHandle.standardError.write(Data("this Mac's sensors did not answer\n".utf8))
                return 1
            }
            print(answer)
            return 0
        }
        if args.contains("--json") || args.contains("--dump") {
            let hours = value("--hours", in: args).flatMap(Double.init) ?? 0
            guard let answer = json(hours: min(max(hours, 0), 24 * Double(HistoryStore.daysKept))) else {
                FileHandle.standardError.write(Data("sys-monitor could not read this Mac's counters.\n".utf8))
                return 1
            }
            print(answer)
            return 0
        }
        if args.contains("--who") {
            if let v = value("--who", in: args), v.hasPrefix(":"), let port = UInt16(v.dropFirst()) {
                return whoHolds(port)
            }
            guard let pid = value("--who", in: args).flatMap(Int32.init) else {
                FileHandle.standardError.write(Data("usage: sys-monitor --who <pid|:port>\n".utf8))
                return 2
            }
            guard kill(pid, 0) == 0 || errno == EPERM else {
                FileHandle.standardError.write(Data("no process \(pid)\n".utf8))
                return 1
            }
            let id = ProcessNamer().identity(pid: pid, name: ProcessIntrospection.name(for: pid) ?? "")
            print([id.title, id.detail].compactMap { $0 }.joined(separator: " \u{00B7} "))
            return 0
        }
        if args.contains("--names") { names(); return 0 }
        return nil
    }

    /// What listens on a port: name, what it does, pid, CPU and memory. Other
    /// tools show it beside the service they know.
    private static func whoHolds(_ port: UInt16) -> Int32 {
        let holders = ((try? ProcessSampler().read()) ?? []).filter { Ports.listening($0.pid).contains(port) }
        guard !holders.isEmpty else {
            FileHandle.standardError.write(Data("nothing of yours listens on \(port)\n".utf8))
            return 1
        }
        let namer = ProcessNamer()
        for p in holders {
            let id = namer.identity(pid: p.pid, name: p.name)
            print([id.title, id.detail, "pid \(p.pid)", "\(p.displayMemoryBytes >> 20) MB"].compactMap { $0 }.joined(separator: " \u{00B7} "))
        }
        return 0
    }

    private static func value(_ flag: String, in args: [String]) -> String? {
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    // MARK: - The sensors

    /// What the Sensors tab draws from, on one line. Nil on a Mac that has none or did not answer.
    static func sensors(hours: Double) -> String? {
        let cpu = CPUSampler(), c0 = try? cpu.read().perCore, began = monoSeconds()
        guard let r = SensorReader()?.read(), !r.heat.isEmpty || !r.fans.isEmpty else { return nil }
        let l = LinkReader().read(), memory = try? MemorySampler().read(), battery = BatterySampler().read()
        // Long enough for the cores to have done something to count.
        Thread.sleep(forTimeInterval: max(0.2 - (monoSeconds() - began), 0))
        let c1 = try? cpu.read().perCore
        let use = c0.flatMap { a in c1.map { RateMath.cpuPerCore(prev: a, now: $0) } } ?? [], fits = CoreCluster.fits(use)
        let gigabytes = { (b: UInt64) in number(Double(b) / 1_073_741_824, 1) }, one = { (v: Double?) in orNull(v.map { number($0, 1) }) }
        let share = { (v: Double?) in orNull(v.map { number($0 * 100, 1) }) }
        let grid = r.heat[.display].flatMap { $0.spots.count == 15 ? $0.spots.map { $0 > 0 ? number($0, 1) as Any : NSNull() } : nil }
        var out: [String: Any] = [
            "version": 1, "at": Int(Date().timeIntervalSince1970), "chip": MacDrawing.chipName, "is_laptop": r.isLaptop,
            "parts": SensorReading.Part.allCases.compactMap { p -> [String: Any]? in
                guard let h = r.heat[p] else { return nil }
                return ["id": p.rawValue, "name": SensorSpot.part(p).name, "c": one(h.average), "max_c": one(h.hottest), "sensors": h.spots.count,
                        "warmth": orNull(h.average.map { number(p.warmth($0), 2) })]
            },
            "display_c": orNull(grid),
            "fans": r.fans.map { ["rpm": orNull($0.rpm.map { Int($0) }), "max_rpm": Int($0.most)] },
            "draw_w": one(r.draw), "charger_w": one(r.input),
            "cores": use.enumerated().map { i, v in ["kind": orNull(fits ? CoreCluster.kinds.first { $0.cores.contains(i) }?.name : nil), "pct": share(v)] },
            "gpu_pct": share(LinkReader.graphics()?.whole),
            "memory": orNull(memory.map { ["apps_gb": gigabytes($0.appBytes), "system_gb": gigabytes($0.wiredBytes), "compressed_gb": gigabytes($0.compressedBytes), "total_gb": gigabytes($0.physicalTotalBytes)] }),
            "battery": orNull(battery.map { ["pct": $0.percent, "amps": orNull(l.batteryAmps.map { number($0, 2) }), "volts": orNull(r.pack.map { number($0.volts, 2) }), "cycles": orNull(r.pack?.cycles), "health_pct": orNull(r.pack?.health)] as [String: Any] }),
            "ports": MacLinks.Socket.allCases.compactMap { s in l.ports[s].map { ["id": s.rawValue, "name": SensorSpot.socket(s).name, "connected": $0.isConnected, "carries": $0.carries] as [String: Any] } },
            "wifi": orNull(l.wifi.map { ["on": $0.isOn, "signal_dbm": orNull($0.signal), "rate_mbps": orNull($0.rate), "band": $0.band.isEmpty ? NSNull() : $0.band as Any] as [String: Any] }),
            "bluetooth_devices": orNull(l.inputs?.count), "screens": orNull(l.screens),
            "lid_deg": orNull(l.lid.map { Int($0) }), "room_lux": orNull(l.light.map { Int($0.rounded()) }), "screen_nits": orNull(l.glow.map { Int($0.nits.rounded()) }), "points": NSNull()]
        if hours > 0 {
            let now = Int(Date().timeIntervalSince1970), ids = SensorReading.Part.allCases
            out["points"] = SensorRing.lastDay(SensorRing().load(), now: now).filter { $0.at > now - Int(hours * 3_600) }.map { m -> [String: Any] in
                ["t": m.at, "every_s": m.pace, "starts": m.isFirst, "c": Dictionary(uniqueKeysWithValues: ids.compactMap { p in m[p].map { (p.rawValue, number($0, 1)) } }), "fans_rpm": m.fans.map { orNull($0.map { Int($0) }) },
                 "draw_w": one(m.draw), "charger_w": one(m.input), "cores_fast": orNull(m.fast.map { number($0, 2) }), "cores_other": orNull(m.even.map { number($0, 2) }), "gpu_pct": share(m.graphics)]
            }
        }
        guard let d = try? JSONSerialization.data(withJSONObject: out, options: [.sortedKeys, .withoutEscapingSlashes]) else { return nil }
        return String(decoding: d, as: UTF8.self)
    }

    // MARK: - The snapshot

    /// At most this many points: one every five minutes over a day.
    static let maxPoints = 288

    /// The whole answer, or nil when the Mac's own counters cannot be read.
    /// Every key is always present; a figure that was not read is null.
    static func json(hours: Double) -> String? {
        guard let s = read(hours: hours)?.json,
              let data = try? JSONSerialization.data(withJSONObject: s, options: [.sortedKeys, .withoutEscapingSlashes])
        else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    private static func orNull(_ v: Any?) -> Any { v ?? NSNull() }
    private static func gb(_ bytes: UInt64) -> NSDecimalNumber { number(Double(bytes) / 1_073_741_824, 1) }
    private static func mbps(_ bytesPerSecond: Double?) -> Any {
        orNull(bytesPerSecond.map { number($0 * 8 / 1_000_000, 2) })
    }
    /// A decimal that prints as written: 0.3 and not 0.29999999999999999.
    private static func number(_ v: Double, _ places: Int) -> NSDecimalNumber {
        NSDecimalNumber(string: String(format: "%.\(places)f", v.isFinite ? v : 0))
    }

    /// One process as the format writes it.
    static func row(_ p: ProcSample) -> [String: Any] {
        ["pid": Int(p.pid), "name": p.title, "detail": orNull(p.identity?.detail), "project": orNull(p.identity?.project),
         "cpu_cores": number(p.cpu, 2), "mem_gb": number(Double(p.memBytes) / 1_073_741_824, 2),
         "ports": (p.isRestricted ? [] : Ports.listening(p.pid)).map { Int($0) }]
    }

    /// The machine now, as the format writes it and as the panel holds it.
    static func read(hours: Double) -> (json: [String: Any], samples: [ProcSample])? {
        let cpu = CPUSampler(), memory = MemorySampler(), net = NetworkSampler(), disk = DiskSampler()
        let processes = ProcessSampler(), restricted = RestrictedProcessReader()
        func procs() -> [ProcRaw] {
            let own = (try? processes.read()) ?? []
            return own + restricted.read(excluding: Set(own.map(\.pid)))
        }
        // macOS answers the memory question from a copy up to a second old, so
        // both ends of the measurement wait for a new one.
        func fresh(after old: MemoryRaw?) -> MemoryRaw? {
            var m = try? memory.read()
            for _ in 0..<20 {
                guard let now = m, let old, now.isSameReading(as: old) else { return m }
                Thread.sleep(forTimeInterval: 0.05)
                m = try? memory.read()
            }
            return m
        }
        let earlier = try? memory.read()
        let p0 = procs(), tp0 = monoSeconds()
        guard let m0 = fresh(after: earlier) else { return nil }
        guard let c0 = try? cpu.read().overall else { return nil }
        let n0 = try? net.read(), d0 = try? disk.read(), t0 = monoSeconds()
        Thread.sleep(forTimeInterval: 0.7)
        guard let m1 = fresh(after: m0), let c1 = try? cpu.read().overall else { return nil }
        let n1 = try? net.read(), d1 = try? disk.read(), t1 = monoSeconds(), p1 = procs(), tp1 = monoSeconds()
        let dt = t1 - t0

        func rate(_ a: UInt64?, _ b: UInt64?) -> Double? {
            guard let a, let b else { return nil }
            return RateMath.bytesPerSec(prev: a, now: b, elapsed: dt)
        }
        var before: [Int32: UInt64] = [:]
        for p in p0 { before[p.pid] = p.cpuTimeNs }
        let namer = ProcessNamer()
        let samples = p1.compactMap { p -> ProcSample? in
            guard let b = before[p.pid], p.cpuTimeNs >= b else { return nil }
            var s = ProcSample(raw: p, cpu: Double(p.cpuTimeNs - b) / 1e9 / max(tp1 - tp0, 0.1), diskBps: 0, netBps: 0)
            s.identity = namer.identity(pid: p.pid, name: p.name)
            return s
        }
        let apps = AppUse.total(samples) { $0.owner }
        let projects = AppUse.total(samples.filter { $0.identity?.project != nil }) { $0.identity?.project ?? "" }
            .sorted { ($0.bytes, $1.name) > ($1.bytes, $0.name) }

        let load = RateMath.cpuUtilization(prev: c0, now: c1)
        let cores = ProcessInfo.processInfo.activeProcessorCount
        let average = LoadSampler().read()
        let queue = average.map { $0.one / Double(max(cores, 1)) }
        var raw: Int32 = 1, size = MemoryLayout<Int32>.size
        sysctlbyname("kern.memorystatus_vm_pressure_level", &raw, &size, nil, 0)
        let pressure: MemoryPressure = raw >= 4 ? .critical : raw >= 2 ? .warn : .normal
        let stall = (RateMath.pagesPerSec(prev: m0.decompressions, now: m1.decompressions, elapsed: dt) ?? 0)
            + (RateMath.pagesPerSec(prev: m0.swapins, now: m1.swapins, elapsed: dt) ?? 0)
        let mem = m1.toSample(pressure: pressure, reclaim: ReclaimRate(stallPagesPerSec: stall, evictPagesPerSec: 0))
        let heat = HeatSampler().read()
        let verdict = Verdict.make(
            cpu: RateMath.cpuSeverity(utilisation: load, runQueuePerCore: queue, gate: SettingsStore.savedBusyGate),
            memory: mem.severity, utilisation: load, users: apps, heat: heat)
        let space = DiskSpaceSampler().read(), battery = BatterySampler().read()

        return ([
            "version": 1,
            "at": Int(Date().timeIntervalSince1970),
            "state": verdict.level.rawValue,
            "state_text": verdict.headline,
            "state_who": orNull(verdict.who),
            "cpu_pct": number(load * 100, 0),
            "cpu_cores": cores,
            "cpu_waiting_per_core": orNull(queue.map { number($0, 2) }),
            "mem_used_gb": gb(mem.usedBytes),
            "mem_total_gb": gb(mem.totalBytes),
            "swap_used_gb": gb(mem.swapUsedBytes),
            "mem_pressure": String(describing: pressure),
            "net_down_mbps": mbps(rate(n0?.inBytes, n1?.inBytes)),
            "net_up_mbps": mbps(rate(n0?.outBytes, n1?.outBytes)),
            "disk_read_mb_s": orNull(rate(d0?.readBytes, d1?.readBytes).map { number($0 / 1_048_576, 1) }),
            "disk_write_mb_s": orNull(rate(d0?.writeBytes, d1?.writeBytes).map { number($0 / 1_048_576, 1) }),
            "storage_free_gb": orNull(space.map { number(Double($0.freeBytes) / 1e9, 1) }),
            "storage_total_gb": orNull(space.map { number(Double($0.totalBytes) / 1e9, 1) }),
            "heat": heat.word,
            "battery_pct": orNull(battery?.percent),
            "battery_charging": orNull(battery?.charging),
            "battery_plugged_in": orNull(battery?.onAC),
            "battery_minutes_left": orNull(battery?.minutesRemaining),
            "uptime_s": orNull(average.map { Int($0.uptimeSeconds) }),
            "apps": apps.prefix(8).map {
                ["name": $0.name, "cpu_cores": number($0.cores, 2), "mem_gb": gb($0.bytes), "processes": $0.processes]
            },
            "projects": projects.prefix(8).map {
                ["name": $0.name, "cpu_cores": number($0.cores, 2), "mem_gb": gb($0.bytes), "processes": $0.processes]
            },
            "processes": samples.sorted { $0.cpu > $1.cpu }.prefix(12).map(row),
            "history": hours > 0 ? history(hours: hours) : NSNull(),
        ], samples)
    }

    private static func history(hours: Double) -> [String: Any] {
        let all = HistoryStore().load(since: Date().addingTimeInterval(-hours * 3600))
        let s = HistorySummary(all)
        return [
            "hours": number(hours, 1),
            "minutes_recorded": s.minutes,
            "minutes_hot": s.hotMinutes,
            "cpu_avg_pct": all.isEmpty ? NSNull() : number(s.averageCPU * 100, 0),
            "apps": s.users.prefix(8).map {
                ["name": $0.name, "cpu_minutes": number($0.seconds / 60, 1), "mem_peak_gb": number(Double($0.peakMB) / 1024, 1)]
            },
            "projects": s.projects.prefix(8).map {
                ["name": $0.name, "cpu_minutes": number($0.seconds / 60, 1), "mem_peak_gb": number(Double($0.peakMB) / 1024, 1)]
            },
            "longest_busy": orNull(s.longestBusy.map {
                ["from": $0.from, "to": $0.to, "who": orNull($0.who)] as [String: Any]
            }),
            "points": points(all, atMost: maxPoints).map {
                ["t": $0.t, "cpu_pct": number($0.cpu * 100, 0), "mem_pct": number($0.mem * 100, 0)]
            },
        ]
    }

    /// Thin a long stretch by keeping the busiest minute of each group, so a
    /// short spike is still there after thinning.
    static func points(_ all: [HistoryMinute], atMost n: Int) -> [HistoryMinute] {
        let step = max(1, Int((Double(all.count) / Double(max(n, 1))).rounded(.up)))
        return stride(from: 0, to: all.count, by: step).compactMap { i in
            all[i..<min(i + step, all.count)].max { $0.cpu < $1.cpu }
        }
    }

    // MARK: - Names

    private static func names() {
        let namer = ProcessNamer()
        let own = (try? ProcessSampler().read()) ?? []
        let all = own + RestrictedProcessReader().read(excluding: Set(own.map(\.pid)))
        var rows: [String: (n: Int, mb: UInt64)] = [:]
        for p in all {
            let id = namer.identity(pid: p.pid, name: p.name)
            let key = [id.owner, id.title, id.detail ?? "", p.name].joined(separator: "\t")
            rows[key, default: (0, 0)].n += 1
            rows[key]!.mb += p.displayMemoryBytes / 1_048_576
        }
        print("count\tMB\tcounts towards\tshown as\tdetail\tsystem name")
        for (k, v) in rows.sorted(by: { $0.value.mb > $1.value.mb }) { print("\(v.n)\t\(v.mb)\t\(k)") }
    }
}
