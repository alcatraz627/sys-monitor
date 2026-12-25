import ClaudeMacKit
import AppKit
import SwiftUI

// sys-monitor — entry point.
//
// Modes:
//   • `--self-test` → run the boundary-check suite (RateMath / formatBps) and
//                     exit 0 on pass, 1 on failure. The regression net for the
//                     math classes that shipped real bugs; replaces an XCTest
//                     target (XCTest needs full Xcode, not Command Line Tools).
//   • `--probe`     → run the Phase-1 sampler verification harness and exit.
//   • default       → start the menu-bar app (NSApplication).
//
// NSApplication is started by hand rather than through @main so the modes above
// can answer and exit first, and so the app begins with no Dock icon and takes
// one only while Settings is open and the owner asked for it (DockPresence).
//
// `MainActor.assumeIsolated` is a no-op at runtime — AppKit drives this whole
// process on the main thread — but it satisfies Swift's strict concurrency
// checker for the @MainActor-isolated AppDelegate.init() and runProbe().

MainActor.assumeIsolated {
    if CommandLine.arguments.contains("--self-test") {
        exit(runSelfTest())
    }

    if let code = Headless.run(CommandLine.arguments) { exit(code) }

    if CommandLine.arguments.contains("--probe") {
        runProbe()
        exit(0)
    }

    // Per-cluster CPU frequency validation instrument (v2.1 item 10.1). Prints
    // the computed residency-weighted GHz so it can be eyeballed against
    // `sudo powermetrics --samplers cpu_power` before the panel row is trusted.
    if CommandLine.arguments.contains("--probe-freq") {
        let fm = FrequencyMonitor()
        guard fm.isAvailable else { print("FrequencyMonitor unavailable on this machine"); exit(1) }
        _ = fm.read()                       // baseline
        Thread.sleep(forTimeInterval: 1.0)
        if let freqs = fm.read() {
            print("per-cluster frequency (residency-weighted, 1 s window):")
            for f in freqs { print(String(format: "  %-6@  %.0f MHz", f.name as NSString, f.mhz)) }
            print("compare to: sudo powermetrics --samplers cpu_power -i 1000 -n 1")
        } else {
            print("no active clusters in the window (all idle) — run under load")
        }
        exit(0)
    }

    // Memory validation instrument. Prints what the real samplers report so
    // it can be diffed against `/usr/bin/footprint -p <pid>` and against
    // Activity Monitor, which is the only way to catch a formula reading the
    // wrong quantity — every such bug still produces plausible numbers.
    if CommandLine.arguments.contains("--probe-mem") {
        if let m = try? MemorySampler().read() {
            let g = 1073741824.0
            print("system memory (GiB)")
            print(String(format: "  used         %6.2f   <- app + wired + compressed",
                         Double(m.usedBytes) / g))
            print(String(format: "  app          %6.2f   (internal %.2f - purgeable %.2f)",
                         Double(m.appBytes) / g, Double(m.internalBytes) / g,
                         Double(m.purgeableBytes) / g))
            print(String(format: "  wired        %6.2f", Double(m.wiredBytes) / g))
            print(String(format: "  compressed   %6.2f", Double(m.compressedBytes) / g))
            print(String(format: "  cached files %6.2f", Double(m.cachedFilesBytes) / g))
            print(String(format: "  free         %6.2f   (raw free %.2f - speculative %.2f)",
                         Double(m.trulyFreeBytes) / g, Double(m.freeBytes) / g,
                         Double(m.speculativeBytes) / g))
            print(String(format: "  superseded active-based figure would be %6.2f",
                         Double(m.activeBytes + m.wiredBytes + m.compressedBytes) / g))
            print("  compare to: Activity Monitor > Memory")
        } else {
            print("MemorySampler unavailable")
        }

        let top = (try? ProcessSampler().read())?
            .sorted { $0.displayMemoryBytes > $1.displayMemoryBytes }
            .prefix(10) ?? []
        print("\ntop 10 by memory — MB as displayed, with the RSS it replaced")
        print("  pid      displayed   footprint   RSS      name")
        for p in top {
            print(String(format: "  %-8d %9llu %11llu %8llu   %@",
                         p.pid, p.displayMemoryBytes / 1048576,
                         p.footprintBytes / 1048576, p.residentBytes / 1048576,
                         p.name as NSString))
        }
        print("  compare to: /usr/bin/footprint -p <pid>")

        let all = (try? ProcessSampler().read())?
            .map { ProcSample(raw: $0, cpu: 0, diskBps: 0, netBps: 0) } ?? []
        let groups = ProcGroup.group(all).sorted { $0.memBytes > $1.memBytes }
        print("\ntop 10 trees — what the grouped list shows")
        print("  total MB   procs   largest child   name")
        for g in groups.prefix(10) {
            print(String(format: "  %8llu %7d %15llu   %@",
                         g.memBytes / 1048576, g.count,
                         (g.members.first?.memBytes ?? 0) / 1048576,
                         g.name as NSString))
        }
        exit(0)
    }

    // Per-process network across a panel close/reopen. The defect this
    // exists to catch is invisible on a first open: flows that predate the
    // close simply stop being counted, so the column reads 0 for anything
    // long-lived. Run it with a download or a torrent active.
    if CommandLine.arguments.contains("--probe-net") {
        let mon = PerProcessNetworkMonitor()
        guard mon.isAvailable else { print("per-process network unavailable"); exit(1) }
        func livePids() -> Set<Int32> {
            Set((try? ProcessSampler().read())?.map(\.pid) ?? [])
        }
        func sample(_ label: String) -> Int {
            let pids = livePids()
            let m = mon.cumulativeBytesByPid(livePids: pids)
            let busy = m.filter { $0.value > 0 }
            print(String(format: "  %-28s %3d pids with bytes", (label as NSString).utf8String!, busy.count))
            for (pid, b) in busy.sorted(by: { $0.value > $1.value }).prefix(3) {
                print(String(format: "      pid %-7d %8llu KB", pid, b / 1024))
            }
            return busy.count
        }

        print("per-process network across a close/reopen")
        mon.start()
        // When does a rate start to mean something? The panel shows a dash for
        // every process until this turns true, instead of a false 0.
        let t0 = monoSeconds()
        var became: Double?
        while monoSeconds() - t0 < 4.0 {
            if became == nil, mon.isBaselined { became = monoSeconds() - t0 }
            Thread.sleep(forTimeInterval: 0.02)
        }
        print(String(format: "  baselined after %@", became.map { String(format: "%.2f s", $0) } ?? "never (4 s)"))
        let before = sample("open, 4 s of traffic")

        mon.stop()                       // panel closed
        Thread.sleep(forTimeInterval: 3.0)
        mon.start()                      // panel reopened
        Thread.sleep(forTimeInterval: 4.0)
        let after = sample("reopened, 4 s of traffic")

        print("")
        if before == 0 {
            print("INCONCLUSIVE — no traffic during the first window; re-run with a download active")
            exit(2)
        }
        // Flows that predated the close must still be counted. Some churn is
        // normal, so the bar is that most of them survived.
        let ok = after >= max(1, before / 2)
        print(ok ? "PASS pre-existing flows still counted after reopen"
                 : "FAIL flows that predated the close stopped being counted")
        exit(ok ? 0 : 1)
    }

    // How long does the panel wait for its first process list, and for the
    // per-process network column to mean something? Opens the real sampling
    // tier with no window at all and times the store, so a loading state can
    // be chosen from a measurement. Repeats for a reopen.
    if CommandLine.arguments.contains("--probe-open-timing") {
        _ = NSApplication.shared
        let store = MetricsStore()
        let coordinator = SamplingCoordinator(store: store)
        coordinator.startIdleTier()
        func wait(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
        wait(2.5)
        for round in ["first open", "reopen"] {
            coordinator.enterIdleTier()
            wait(1.5)
            let t0 = monoSeconds()
            coordinator.enterOpenTier()
            var listAt: Double?
            var netAt: Double?
            while monoSeconds() - t0 < 6.0 {
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
                if case .ok(let procs) = store.snapshot.processes {
                    if listAt == nil { listAt = monoSeconds() - t0 }
                    if netAt == nil, procs.first?.netMeasured == true { netAt = monoSeconds() - t0 }
                }
            }
            print(String(format: "%-10@ first process list %@   net column real %@",
                         round as NSString,
                         listAt.map { String(format: "%.2f s", $0) } ?? "never",
                         netAt.map { String(format: "%.2f s", $0) } ?? "never"))
        }
        coordinator.shutdown()
        exit(0)
    }

    // What does an open panel cost? Opens the real panel in the real sampling
    // tier, parked far off screen so nobody's display is touched, and reports
    // this process's CPU over a window after a warm-up. `sample <pid>` can be
    // pointed at the printed pid meanwhile. Sitting still only: there is no
    // pointer, so hover cost is not in this number.
    //   --probe-cpu [seconds] [--list mine]
    if let i = CommandLine.arguments.firstIndex(of: "--probe-cpu") {
        let seconds = (i + 1 < CommandLine.arguments.count ? Double(CommandLine.arguments[i + 1]) : nil) ?? 20
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let suite = "probe.cpu"
        let defaults = ScratchDefaults.make(suite)
        let settings = SettingsStore(defaults: defaults)
        // --look dots,segments,columns measures those in place of the usual ones.
        if let l = CommandLine.arguments.firstIndex(of: "--look"), l + 1 < CommandLine.arguments.count {
            let names = CommandLine.arguments[l + 1].split(separator: ",").map(String.init)
            settings.graphLook = names.first.flatMap(GraphLook.init) ?? .area
            settings.barLook = names.dropFirst().first.flatMap(BarLook.init) ?? .solid
            settings.coreLook = names.dropFirst(2).first.flatMap(CoreLook.init) ?? .bars
            settings.verdictGlow = true
        }
        // --list sensors measures the panel with that tab showing.
        if let l = CommandLine.arguments.firstIndex(of: "--list"), l + 1 < CommandLine.arguments.count {
            settings.listView = ListView(rawValue: CommandLine.arguments[l + 1]) ?? .processes
        }
        let store = MetricsStore()
        let coordinator = SamplingCoordinator(store: store)
        coordinator.startIdleTier()
        let panel = DropPanel(contentRect: NSRect(x: -20000, y: -20000, width: 360, height: 720),
                              styleMask: [.borderless, .nonactivatingPanel],
                              backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isReleasedWhenClosed = false
        let root = PanelRootView(onShowSettings: {})
            .environmentObject(store)
            .environmentObject(settings)
            .environmentObject(PanelState())
        panel.hold(NSHostingController(rootView: root))
        // --glow keeps the edge lit, as with the pointer resting on it.
        if CommandLine.arguments.contains("--glow") { panel.edge?.light(.bottom, over: true) }
        panel.fitsContentHeight = true
        panel.setFrame(NSRect(x: -20000, y: -20000, width: 360, height: 720), display: true)
        panel.orderFront(nil)
        // As the panel controller does it: one height check per reading.
        let feed = store.$snapshot.sink { [weak panel] _ in panel?.contentMayHaveChanged() }
        defer { feed.cancel() }
        coordinator.enterOpenTier()
        func cpuSeconds() -> Double {
            var u = rusage()
            getrusage(RUSAGE_SELF, &u)
            return Double(u.ru_utime.tv_sec) + Double(u.ru_utime.tv_usec) / 1e6
                 + Double(u.ru_stime.tv_sec) + Double(u.ru_stime.tv_usec) / 1e6
        }
        print("pid \(getpid()), panel visible to the window server: \(panel.occlusionState.contains(.visible))")
        fflush(stdout)
        RunLoop.main.run(until: Date().addingTimeInterval(5))      // warm-up
        let c0 = cpuSeconds(), t0 = monoSeconds()
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
        let c1 = cpuSeconds(), t1 = monoSeconds()
        print(String(format: "open panel, still: %.1f%% CPU over %.0f s (rows: %d)",
                     (c1 - c0) / (t1 - t0) * 100, t1 - t0,
                     { if case .ok(let p) = store.snapshot.processes { return p.count }; return 0 }()))
        coordinator.shutdown()
        exit(0)
    }

    // Render each glyph profile to a PNG so the pixels can be looked at
    // without restarting the live widget. A width in points is not a render;
    // spacing and legibility only show up in the image.
    if let i = CommandLine.arguments.firstIndex(of: "--probe-glyph") {
        let dir = (i + 1 < CommandLine.arguments.count && !CommandLine.arguments[i + 1].hasPrefix("--"))
            ? CommandLine.arguments[i + 1] : NSTemporaryDirectory()
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        var snap = MetricsSnapshot.initial()
        snap.cpu = .ok(CPUSample(overall: 0.26, perCore: []))
        snap.memory = .ok(MemorySample(usedBytes: 32 << 30, totalBytes: 64 << 30,
                                       swapUsedBytes: 0, pressure: .normal,
                                       severity: .normal, reclaim: nil,
                                       pools: MemoryPools(appBytes: 0, wiredBytes: 0, compressedBytes: 0, cachedFilesBytes: 0, freeBytes: 0)))
        snap.net = .ok(Throughput(inPerSec: 1_572_864, outPerSec: 138_240))
        snap.disk = .ok(Throughput(inPerSec: 361_472, outPerSec: 12_582_912))

        var warned = snap
        warned.memory = .ok(MemorySample(usedBytes: 46 << 30, totalBytes: 64 << 30,
                                         swapUsedBytes: 0, pressure: .normal,
                                         severity: .warn, reclaim: nil,
                                         pools: MemoryPools(appBytes: 0, wiredBytes: 0, compressedBytes: 0, cachedFilesBytes: 0, freeBytes: 0)))

        let profiles: [(String, [BarCell], GlyphDensity, MetricsSnapshot)] = [
            ("full-standard", [.cpu, .mem, .net, .disk], .standard, snap),
            ("full-compact",  [.cpu, .mem, .net, .disk], .compact, snap),
            ("narrow",        SettingsStore.defaultNarrowBarCells, .compact, snap),
            ("warning",       [.cpu, .mem, .net, .disk], .standard, warned),
        ]
        for (name, cells, density, snap) in profiles {
            let r = GlyphRenderer(cells: cells, activityArrows: true,
                                  throughputUnit: .bytesPerSec,
                                  thresholds: .defaults, density: density)
            let img = r.render(snapshot: snap)
            // Draw on the menu bar's own grey; a bare alpha channel reads as
            // white in a viewer and hides every contrast problem.
            let out = NSImage(size: img.size)
            out.lockFocus()
            NSColor(calibratedWhite: 0.22, alpha: 1).setFill()
            NSRect(origin: .zero, size: img.size).fill()
            img.draw(at: .zero, from: .zero, operation: .sourceOver, fraction: 1)
            out.unlockFocus()
            guard let tiff = out.tiffRepresentation,
                  let rep = NSBitmapImageRep(data: tiff),
                  let png = rep.representation(using: .png, properties: [:]) else { continue }
            let path = (dir as NSString).appendingPathComponent("glyph-\(name).png")
            try? png.write(to: URL(fileURLWithPath: path))
            print(String(format: "%-16s %6.0f pt  %@", (name as NSString).utf8String!,
                         r.totalWidth(snapshot: snap), path))
        }
        exit(0)
    }

    // Render the panel itself to a PNG, the same reason --probe-glyph exists:
    // a layout reasoned about is not a layout seen. Runs headless, with the
    // window parked far offscreen and the activation policy set to prohibited,
    // so it never takes focus from whoever is at the keyboard.
    if let i = CommandLine.arguments.firstIndex(where: { ["--probe-panel", "--snapshot"].contains($0) }) {
        let dir = (i + 1 < CommandLine.arguments.count && !CommandLine.arguments[i + 1].hasPrefix("--"))
            ? CommandLine.arguments[i + 1] : NSTemporaryDirectory()

        // A probe whose output is read as evidence must not report a file it
        // did not write. Create the directory up front and fail loudly here,
        // rather than per-case at a write that used to be `try?`.
        do {
            try FileManager.default.createDirectory(atPath: dir,
                                                    withIntermediateDirectories: true)
        } catch {
            FileHandle.standardError.write(
                Data("probe-panel: cannot create \(dir): \(error.localizedDescription)\n".utf8))
            exit(1)
        }
        var probeFailures = 0

        // `--appearance dark|light` pins every render to one appearance, so a
        // state can be read in both. Without it the render follows the system.
        var appearanceName: NSAppearance.Name?
        if let ai = CommandLine.arguments.firstIndex(of: "--appearance"),
           ai + 1 < CommandLine.arguments.count {
            appearanceName = CommandLine.arguments[ai + 1] == "dark" ? .darkAqua : .aqua
        }

        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        func procs(_ n: Int) -> [ProcSample] {
            let names = ["firefox", "node", "Xcode", "WindowServer", "kernel_task",
                         "Slack", "zsh", "mds_stores", "sys-monitor", "Terminal"]
            var out: [ProcSample] = []
            for k in 0..<n {
                let pid = Int32(100 + k)
                let name: String = names[k % names.count]
                let cpu: Double = Double(20 - k) / 12.0
                let mem: UInt64 = UInt64(2_400_000_000 / (k + 1))
                let disk: Double = Double(9_000_000 / (k + 1))
                let net: Double = Double(4_000_000 / (k + 1))
                let watts: Double = Double(30 - k * 3) / 100.0
                var p = ProcSample(pid: pid, ppid: 1, name: name, cpu: cpu,
                                   memBytes: mem, diskBps: disk, netBps: net,
                                   watts: watts)
                p.identity = PanelFixture.identities[k % PanelFixture.identities.count]
                out.append(p)
            }
            return out
        }

        // `warm: false` models a panel opened seconds ago: the history rings are
        // still empty because per-core samples accrue only in the open tier.
        func snapshot(reclaim: ReclaimRate?, severity: MetricSeverity,
                      pressure: MemoryPressure, warm: Bool = true) -> MetricsSnapshot {
            var s = MetricsSnapshot.initial()
            s.cpu = .ok(CPUSample(overall: 0.34,
                                  perCore: (0..<18).map { Double(($0 * 7) % 100) / 100.0 }))
            s.memory = .ok(MemorySample(
                usedBytes: 40_200 * 1_048_576, totalBytes: 65_536 * 1_048_576,
                swapUsedBytes: 0, pressure: pressure, severity: severity,
                reclaim: reclaim,
                pools: MemoryPools(appBytes: 21_000 * 1_048_576,
                                   wiredBytes: 7_060 * 1_048_576,
                                   compressedBytes: 24 * 1_048_576,
                                   cachedFilesBytes: 22_652 * 1_048_576,
                                   freeBytes: 2_196 * 1_048_576)))
            s.net = .ok(Throughput(inPerSec: 1_572_864, outPerSec: 138_240))
            s.disk = .ok(Throughput(inPerSec: 361_472, outPerSec: 12_582_912))
            s.diskSpace = DiskSpaceSample(freeBytes: 210 * 1_073_741_824,
                                          totalBytes: 994 * 1_073_741_824)
            // A parked cluster beside a saturated one: the exact structure an
            // aggregate hides, and the only reason the heatmap exists.
            var hist: [RingBuffer] = []
            for core in 0..<18 {
                var rb = RingBuffer(windowSeconds: 60)
                for t in 0..<60 {
                    // Slow drift plus small noise, which is what a core's load
                    // actually looks like. The first fixture alternated on both
                    // axes and rendered as a checkerboard, exercising a shape
                    // no real machine produces.
                    let base: Double = core < 6 ? 0.06 : 0.72
                    let drift = sin((Double(t) / 9.0) + Double(core) * 0.4) * 0.12
                    let noise = Double((core * 7 + t * 3) % 5) / 100.0
                    rb.append(HistoryPoint(timestamp: Double(t),
                                           value: min(1, max(0, base + drift + noise))))
                }
                hist.append(rb)
            }
            s.perCoreHistory = warm ? hist : []
            s.processes = .ok(procs(10))
            s.processGeneration = 1
            s.apps = AppUse.total(procs(10)) { $0.owner }
            for t in 0..<60 {
                let x = Double(t)
                s.cpuHistory.append(HistoryPoint(timestamp: x, value: 0.3 + 0.22 * sin(x / 6) + Double((t * 7) % 9) / 60))
                s.memHistory.append(HistoryPoint(timestamp: x, value: 0.60 + 0.02 * sin(x / 14)))
                s.netHistory.append(HistoryPoint(timestamp: x, value: max(0, 0.5 + 0.4 * sin(x / 4))))
                s.diskHistory.append(HistoryPoint(timestamp: x, value: t % 13 < 4 ? 0.8 : 0.15))
            }
            s.perProcessNetAvailable = true
            s.loadAverage = LoadAverage(one: 3.1, five: 2.8, fifteen: 2.4,
                                        uptimeSeconds: 3 * 86400 + 4 * 3600)
            return s
        }

        struct PanelCase {
            let name: String
            let snap: MetricsSnapshot
            let expanded: Set<SettingsStore.PanelSection>
            let sort: SettingsStore.ProcSort
            /// Leave SettingsStore at whatever its own initialiser produces.
            /// Every other case forces `expandedSections`, so the probe could
            /// only ever render surfaces as if the user had already opened
            /// them, and could not fail on a default that hides one.
            var storedDefaults = false
            var size: UISize = .medium
            /// Said in the hint line, standing in for a pointer.
            var hint: String? = nil
            /// After the first render, switch to this snapshot and render again.
            var then: MetricsSnapshot? = nil
            var showCoverageRow = true
            /// A scan frozen part-way, for the Storage section.
            var scan: DiskUsageScanner.Preview? = nil
            /// Where along the day chart the pointer rests, 0 to 1.
            var pointer: Double? = nil
            /// The moment a widget's row asked for, in minutes ago.
            var asked: Int? = nil
            var emptyDay = false
            var view = ListView.processes
            /// How many seconds back the graphs are pointed at.
            var cursor: Double? = nil
            var leftovers: [Leftover] = []
            var guarding = false
            var mine: (mine: Mine, turns: [AgentTurn], waiting: Int)? = nil
            var choosing = false
            var sensors: SensorReading? = nil
            var spot: SensorSpot? = nil
            var tile: Int? = nil
            var close = false
            var ago: Double? = nil
            var near = false
            var span: SensorSpan? = nil
            var flat = false
            var soon = false
            var paused = false
            var open: Int32? = nil
            var limits: [AppLimit] = []
            var change: String? = nil
            var looks = Looks()
            var glow = false
            /// Typed once the panel is up, as a person would.
            var search = ""
        }
        let calm = ReclaimRate(stallPagesPerSec: 0, evictPagesPerSec: 0)
        let busy = ReclaimRate(stallPagesPerSec: 640, evictPagesPerSec: 900)
        var cases: [PanelCase] = []
        cases.append(PanelCase(name: "collapsed-calm",
                               snap: snapshot(reclaim: calm, severity: .normal, pressure: .normal),
                               expanded: [], sort: .cpu))
        cases.append(PanelCase(name: "mem-expanded",
                               snap: snapshot(reclaim: calm, severity: .normal, pressure: .normal),
                               expanded: [.mem], sort: .cpu))
        cases.append(PanelCase(name: "mem-thrashing",
                               snap: snapshot(reclaim: busy, severity: .warn, pressure: .normal),
                               expanded: [.mem], sort: .cpu))
        cases.append(PanelCase(name: "cpu-expanded",
                               snap: snapshot(reclaim: calm, severity: .normal, pressure: .normal),
                               expanded: [.cpu], sort: .cpu))
        cases.append(PanelCase(name: "netdisk-expanded",
                               snap: snapshot(reclaim: calm, severity: .normal, pressure: .normal),
                               expanded: [.net, .disk], sort: .cpu))
        // Only NET expanded: the asymmetric case. With the row's default centre
        // alignment, growing one cell slid the other's header down the screen.
        cases.append(PanelCase(name: "net-only-expanded",
                               snap: snapshot(reclaim: calm, severity: .normal, pressure: .normal),
                               expanded: [.net], sort: .cpu))
        cases.append(PanelCase(name: "power-sort",
                               snap: snapshot(reclaim: calm, severity: .normal, pressure: .normal),
                               expanded: [], sort: .pwr))
        // What a person actually meets on a fresh install: no settings written,
        // so every section is collapsed. The other cases force the expanded set
        // and so can never show this.
        cases.append(PanelCase(name: "first-launch",
                               snap: snapshot(reclaim: calm, severity: .normal, pressure: .normal,
                                              warm: false),
                               expanded: [], sort: .cpu, storedDefaults: true))
        // CPU opened before any per-core history has accrued. The heatmap is
        // blank here and stays blank for a full window; the warm cpu-expanded
        // case renders the same surface at its best and hides that entirely.
        cases.append(PanelCase(name: "cpu-expanded-cold",
                               snap: snapshot(reclaim: calm, severity: .normal, pressure: .normal,
                                              warm: false),
                               expanded: [.cpu], sort: .cpu))
        // Storage opened, with fixed folders: the probe must never start a real
        // scan of the home directory just to take a picture.
        DiskUsageScanner.fixture = [
            .init(path: "/Users/x/Library", name: "Library", bytes: 182 << 30),
            .init(path: "/Users/x/Code", name: "Code", bytes: 96 << 30),
            .init(path: "/Users/x/Movies", name: "Movies", bytes: 41 << 30),
            .init(path: "/Users/x/.cache", name: ".cache", bytes: 23 << 30),
            .init(path: "/Users/x/Downloads", name: "Downloads", bytes: 9 << 30),
            .init(path: "/Users/x/Documents", name: "Documents", bytes: 700 << 20),
        ]
        cases.append(PanelCase(name: "storage-expanded",
                               snap: snapshot(reclaim: calm, severity: .normal, pressure: .normal),
                               expanded: [.storage], sort: .cpu))
        // The loading and hint states from the 2026-12-06 tooltip audit.
        var firstOpen = snapshot(reclaim: calm, severity: .normal, pressure: .normal)
        firstOpen.processes = .measuring
        cases.append(PanelCase(name: "first-open-processes", snap: firstOpen,
                               expanded: [], sort: .cpu))
        // The panel reopened: the last list stays, and a marker shows once the
        // wait passes half a second.
        var reopened = snapshot(reclaim: calm, severity: .normal, pressure: .normal)
        reopened.processes = .measuring
        cases.append(PanelCase(name: "reopen-processes",
                               snap: snapshot(reclaim: calm, severity: .normal, pressure: .normal),
                               expanded: [], sort: .cpu, then: reopened))
        // Sorted by NET with no baseline yet: a dash, not a row of zeros.
        var netWaiting = snapshot(reclaim: calm, severity: .normal, pressure: .normal)
        netWaiting.processes = .ok(procs(10).map {
            ProcSample(pid: $0.pid, ppid: $0.ppid, name: $0.name, cpu: $0.cpu,
                       memBytes: $0.memBytes, diskBps: $0.diskBps, netBps: 0,
                       watts: $0.watts, netMeasured: false)
        })
        cases.append(PanelCase(name: "net-sort-unmeasured", snap: netWaiting,
                               expanded: [.net], sort: .net))
        cases.append(PanelCase(name: "net-sort-measured",
                               snap: snapshot(reclaim: calm, severity: .normal, pressure: .normal),
                               expanded: [.net], sort: .net))
        let storageEntries: [DiskUsageScanner.Entry] = [
            .init(path: "/Users/x/Code", name: "Code", bytes: 96 << 30),
            .init(path: "/Users/x/Library", name: "Library", bytes: 182 << 30),
        ]
        cases.append(PanelCase(name: "storage-scanning-first",
                               snap: snapshot(reclaim: calm, severity: .normal, pressure: .normal),
                               expanded: [.storage], sort: .cpu,
                               scan: .init(entries: storageEntries.sorted { $0.bytes > $1.bytes },
                                           folder: "Movies", done: 5, total: 62,
                                           keepsOldList: false, slow: true)))
        cases.append(PanelCase(name: "storage-scanning-again",
                               snap: snapshot(reclaim: calm, severity: .normal, pressure: .normal),
                               expanded: [.storage], sort: .cpu,
                               scan: .init(entries: storageEntries.sorted { $0.bytes > $1.bytes },
                                           folder: "Library", done: 17, total: 62,
                                           keepsOldList: true, slow: false)))
        cases.append(PanelCase(name: "storage-nothing-read",
                               snap: snapshot(reclaim: calm, severity: .normal, pressure: .normal),
                               expanded: [.storage], sort: .cpu,
                               scan: .init(entries: [], folder: "", done: 0, total: 62,
                                           keepsOldList: false, slow: false, finishedEmpty: true)))
        cases.append(PanelCase(name: "hint-longest",
                               snap: snapshot(reclaim: calm, severity: .normal, pressure: .normal),
                               expanded: [], sort: .cpu,
                               hint: PanelHints.all().max { $0.count < $1.count }))
        // The coverage row switched off must not take the hint line with it.
        cases.append(PanelCase(name: "hint-coverage-off",
                               snap: snapshot(reclaim: calm, severity: .normal, pressure: .normal),
                               expanded: [], sort: .cpu,
                               hint: PanelHints.cpuHeader(open: false), showCoverageRow: false))
        cases.append(PanelCase(name: "hint-resting-calm",
                               snap: snapshot(reclaim: calm, severity: .normal, pressure: .normal),
                               expanded: [], sort: .cpu))
        cases.append(PanelCase(name: "size-small",
                               snap: snapshot(reclaim: calm, severity: .normal, pressure: .normal),
                               expanded: [.mem], sort: .cpu, size: .small))
        cases.append(PanelCase(name: "size-large",
                               snap: snapshot(reclaim: calm, severity: .normal, pressure: .normal),
                               expanded: [.mem], sort: .cpu, size: .large))

        var busy2 = snapshot(reclaim: calm, severity: .normal, pressure: .normal)
        busy2.loadAverage = LoadAverage(one: 60, five: 40, fifteen: 20, uptimeSeconds: 247_000)
        busy2.cpu = .ok(CPUSample(overall: 0.97, perCore: (0..<18).map { 0.8 + Double($0 % 4) / 20 }))
        busy2.heat = .slowed
        cases.append(PanelCase(name: "day-expanded", snap: busy2, expanded: [.day], sort: .cpu))
        cases.append(PanelCase(name: "day-pointed", snap: snapshot(reclaim: calm, severity: .normal, pressure: .normal),
                               expanded: [.day], sort: .mem, pointer: 0.62))
        cases.append(PanelCase(name: "day-from-widget", snap: snapshot(reclaim: calm, severity: .normal, pressure: .normal), expanded: [.day], sort: .mem, asked: 360))
        cases.append(PanelCase(name: "day-empty", snap: snapshot(reclaim: calm, severity: .normal, pressure: .normal),
                               expanded: [.day], sort: .cpu, emptyDay: true))
        cases.append(PanelCase(name: "by-app", snap: snapshot(reclaim: calm, severity: .normal, pressure: .normal),
                               expanded: [], sort: .cpu, view: .apps))
        cases.append(PanelCase(name: "graphs-pointed", snap: snapshot(reclaim: calm, severity: .normal, pressure: .normal),
                               expanded: [], sort: .net, cursor: 22))
        cases.append(PanelCase(name: "left-behind", snap: snapshot(reclaim: calm, severity: .normal, pressure: .normal),
                               expanded: [.leftovers], sort: .cpu, leftovers: PanelFixture.leftovers()))
        cases.append(PanelCase(name: "left-behind-closed", snap: snapshot(reclaim: calm, severity: .normal, pressure: .normal),
                               expanded: [], sort: .mem, leftovers: PanelFixture.leftovers()))
        let plain = snapshot(reclaim: calm, severity: .normal, pressure: .normal)
        cases.append(PanelCase(name: "by-project", snap: plain, expanded: [.day], sort: .mem, view: .projects,
                               change: "Google Chrome +3.1 GB, 14 GB less disk free"))
        cases.append(PanelCase(name: "project-open", snap: plain, expanded: [], sort: .mem, view: .projects, open: 102,
                               limits: [.init(name: "web-shop", project: true, gb: 6)]))
        cases.append(PanelCase(name: "process-open", snap: plain, expanded: [], sort: .cpu, open: 102))
        cases.append(PanelCase(name: "safeguard", snap: plain, expanded: [], sort: .cpu, view: .safeguard, guarding: true))
        cases.append(PanelCase(name: "safeguard-soon", snap: plain, expanded: [], sort: .cpu, view: .safeguard, guarding: true, soon: true))
        cases.append(PanelCase(name: "safeguard-alarm", snap: plain, expanded: [], sort: .cpu, guarding: true, soon: true))
        let t0 = Int(Date().timeIntervalSince1970)
        let turns = [AgentTurn(who: "sb", from: t0 - 200, until: t0 + 900, held: true), AgentTurn(who: "idream-audit-monthly", from: t0 + 7_200, until: t0 + 9_000, held: false)]
        func mine(_ name: String, _ m: Mine, _ turns: [AgentTurn] = [], waiting: Int = 0, choosing: Bool = false, view: ListView = .mine, size: UISize = .medium) {
            cases.append(PanelCase(name: "mine-" + name, snap: plain, expanded: [], sort: .cpu, size: size, view: view, guarding: true, mine: (m, turns, waiting), choosing: choosing))
        }
        mine("off", Mine())
        mine("on", Mine(on: true, from: t0 - 1_000, until: t0 + 8_130, slowed: 3), turns, waiting: 2)
        mine("choosing", Mine(on: true, from: t0 - 1_000, until: t0 + 8_130, slowed: 3), turns, choosing: true)
        mine("game", Mine(on: true, startedBy: "Kerbal Space Program", from: t0 - 900, slowed: 3))
        mine("booked", Mine(booked: .init(from: t0 + 7_200, until: t0 + 10_800)))
        mine("elsewhere", Mine(on: true, from: t0 - 3_000, until: t0 + 4_000, slowed: 3), view: .processes)
        mine("largest", Mine(on: true, from: t0 - 1_000, until: t0 + 8_130, slowed: 3), turns, choosing: true, size: .largest)
        var laptop = plain
        laptop.battery = BatterySample(percent: 68, charging: true, charged: false, onAC: true, minutesRemaining: 50)
        // The word at the top and the drawing come from the same made-up moment.
        var warmLaptop = laptop
        warmLaptop.heat = .slowed
        cases.append(PanelCase(name: "sensors-hot", snap: warmLaptop, expanded: [], sort: .cpu, view: .sensors, guarding: true, mine: (Mine(), [], 0), sensors: PanelFixture.sensors(hot: true)))
        cases.append(PanelCase(name: "sensors-calm", snap: laptop, expanded: [], sort: .cpu, view: .sensors, guarding: true, mine: (Mine(), [], 0), sensors: PanelFixture.sensors(hot: false), spot: .part(.battery)))
        func sensors(_ name: String, _ change: (inout PanelCase) -> Void) {
            var c = PanelCase(name: "sensors-" + name, snap: warmLaptop, expanded: [], sort: .cpu, view: .sensors, guarding: true, mine: (Mine(), [], 0), sensors: PanelFixture.sensors(hot: true))
            change(&c)
            cases.append(c)
        }
        for (name, spot) in [("cpu", SensorSpot.part(.cpu)), ("core", .core(14)), ("graphics", .part(.gpu)), ("memory", .memory), ("battery", .part(.battery)), ("fan", .fan(0)), ("ssd", .part(.ssd)),
                             ("wifi", .part(.wifi)), ("magsafe", .socket(.magsafe)), ("usb", .socket(.usbLeftBack)), ("display", .part(.display)), ("light", .light), ("lid", .lid)] {
            sensors("near-\(name)") { ($0.spot, $0.close, $0.near) = (spot, true, true) }
        }
        sensors("held") { ($0.spot, $0.close) = (.part(.gpu), true) }
        sensors("shut") { $0.sensors?.levels.links.lid = 0 }
        sensors("half") { $0.sensors?.levels.links.lid = 65 }
        sensors("graphs") { $0.span = .fine }
        sensors("graphs-day") { $0.span = .day }
        sensors("day") { $0.span = .day }
        sensors("day-ago") { ($0.span, $0.ago) = (.day, 30_000) }
        sensors("flat") { $0.flat = true }
        cases.append(PanelCase(name: "sensors-ago", snap: warmLaptop, expanded: [], sort: .cpu, view: .sensors, guarding: true, mine: (Mine(), [], 0), sensors: PanelFixture.sensors(hot: true), ago: 400))
        cases.append(PanelCase(name: "sensors-gap", snap: warmLaptop, expanded: [], sort: .cpu, view: .sensors, guarding: true, mine: (Mine(), [], 0), sensors: PanelFixture.sensors(hot: true), ago: 274))
        cases.append(PanelCase(name: "sensors-odd", snap: plain, expanded: [], sort: .cpu, view: .sensors, guarding: true, mine: (Mine(), [], 0), sensors: PanelFixture.oddSensors, spot: .part(.battery)))
        cases.append(PanelCase(name: "sensors-stopped", snap: laptop, expanded: [], sort: .cpu, view: .sensors, guarding: true, mine: (Mine(), [], 0), sensors: PanelFixture.sensors(hot: false), spot: .fan(0)))
        cases.append(PanelCase(name: "sensors-desktop", snap: plain, expanded: [], sort: .cpu, view: .sensors, sensors: PanelFixture.desktopSensors, spot: .power))
        cases.append(PanelCase(name: "sensors-largest", snap: warmLaptop, expanded: [], sort: .cpu, size: .largest, view: .sensors, guarding: true, mine: (Mine(), [], 0), sensors: PanelFixture.sensors(hot: true), spot: .fan(1)))
        cases.append(PanelCase(name: "paused", snap: plain, expanded: [], sort: .cpu, paused: true))
        for (name, looks) in [("look-studio", Looks(graph: .columns, bar: .peaks, cores: .columns)), ("look-board", Looks(graph: .dots, bar: .segments, cores: .bars)),
                              ("look-map", Looks(graph: .contour, bar: .solid, cores: .tiles)), ("look-night", Looks(graph: .neon, bar: .glow, cores: .columns))] {
            cases.append(PanelCase(name: name, snap: name == "look-night" ? busy2 : plain, expanded: [.mem], sort: .cpu, looks: looks, glow: name == "look-night"))
        }
        cases.append(PanelCase(name: "search", snap: plain, expanded: [], sort: .cpu, search: "chrome"))
        // `--case <name>` renders one state, for looking at a change quickly.
        if let ci = CommandLine.arguments.firstIndex(of: "--case"), ci + 1 < CommandLine.arguments.count {
            cases = cases.filter { $0.name.contains(CommandLine.arguments[ci + 1]) }
        }

        for c in cases {
            let name = c.name, snap = c.snap, expanded = c.expanded, sort = c.sort
            let store = MetricsStore()
            store.snapshot = snap
            let suite = "probe.panel.\(name)"
            let defaults = ScratchDefaults.make(suite)
            let settings = SettingsStore(defaults: defaults)
            if !c.storedDefaults {
                (settings.expandedSections, settings.sensorSections) = (expanded, expanded)
                settings.defaultSort = sort
            }
            settings.uiSize = c.size
            settings.showCoverageRow = c.showCoverageRow
            settings.listView = c.view
            HistoryModel.fixture = c.emptyDay ? ([], []) : PanelFixture.day()
            DayDetail.previewPointer = c.pointer
            LeftoverModel.fixture = c.leftovers
            HistoryModel.fixtureChange = c.change
            PortModel.fixture = [102: [3000, 9229], 107: [51_300]]
            Safeguard.pretend = c.guarding
            SafeguardModel.fixture = PanelFixture.safeguard(soon: c.soon)
            MineModel.fixture = c.mine
            MineView.previewChoosing = c.choosing
            MineModel.fixtureJobs = c.mine.map { PanelFixture.agentJobs(slow: $0.0.on) }
            SensorModel.shared.stop()
            SensorModel.fixture = c.sensors ?? PanelFixture.sensors(hot: false)
            (SensorsView.previewSpot, SensorsView.previewTile, SensorsView.previewClose, SensorsView.previewAgo) = (c.spot ?? .part(.cpu), c.tile, c.close, c.ago)
            (SensorsView.previewNear, SensorsView.previewSpan, SensorsView.previewFlat) = (c.near, c.span ?? .fine, c.flat)
            SensorsView.previewCharts = name.hasPrefix("sensors-graphs")
            SensorDay.shared.close()
            SensorDay.fixture = PanelFixture.sensorDay()
            MacStage.shared.reset()
            if c.mine != nil { MineModel.shared.look() } else { MineModel.shared.forget() }
            SafeguardView.previewOpen = c.soon ? nil : SafeguardModel.fixture?.events[1].id
            ProcessList.previewOpen = c.open
            settings.appLimits = c.limits
            (settings.graphLook, settings.barLook, settings.coreLook) = (c.looks.graph, c.looks.bar, c.looks.cores)
            settings.verdictGlow = c.glow
            PauseModel.shared.show(c.paused ? [.init(pid: 102, title: "server.js", members: [.init(pid: 102, started: 0)])] : [])
            let history = HistoryModel()
            history.load()
            history.pointed = c.asked.map { Int(Date().timeIntervalSince1970) - $0 * 60 }
            let panelState = PanelState()
            DiskUsageScanner.preview = c.scan
            PanelRootView.skeletonDelayNanos = 0

            let root = PanelRootView(history: history, onShowSettings: {}, previewCursor: c.cursor, previewHint: c.hint)
                .environmentObject(store)
                .environmentObject(settings)
                .environmentObject(panelState)
            let host = NSHostingController(rootView: root)

            // Parked at -20000: rendered by the window server, visible to
            // nobody. orderFront on a .prohibited app cannot activate it.
            let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000,
                                                      width: PanelRootView.width,
                                                      height: (c.view == .sensors ? 1_060 : 720).pt),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentViewController = host
            // Emptied as well as hidden: a panel left behind goes on fitting the one shared Mac to its own size.
            defer { window.orderOut(nil); window.contentViewController = nil }
            window.backgroundColor = .clear
            if let a = appearanceName { window.appearance = NSAppearance(named: a) }
            window.orderFront(nil)
            // Re-state the size. The panel now fills its container, so the
            // hosting controller sizes the window to the view's MINIMUM unless
            // told otherwise; the real PanelController sets the frame the same
            // way. Without this every case renders truncated at min height.
            window.setFrame(NSRect(x: -20000, y: -20000,
                                   width: PanelRootView.width, height: (c.view == .sensors ? 1_060 : 720).pt),
                            display: true)
            window.displayIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(c.guarding || c.open != nil || c.view == .sensors ? 1.5 : 0.6))
            if !c.search.isEmpty {
                panelState.search = c.search
                RunLoop.main.run(until: Date().addingTimeInterval(0.6))
            }
            if let later = c.then {
                store.snapshot = later
                RunLoop.main.run(until: Date().addingTimeInterval(1.0))
            }

            guard let view = window.contentView else {
                FileHandle.standardError.write(Data("probe-panel: \(name): no content view\n".utf8))
                probeFailures += 1
                continue
            }
            view.layoutSubtreeIfNeeded()
            let bounds = view.bounds
            guard let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else {
                FileHandle.standardError.write(
                    Data("probe-panel: \(name): no bitmap for bounds \(bounds.size)\n".utf8))
                probeFailures += 1
                continue
            }
            view.cacheDisplay(in: bounds, to: rep)

            // Composite onto a mid grey. The panel's material is vibrancy,
            // which caches as transparent, and a bare alpha channel reads as
            // white in a viewer and hides every contrast problem.
            let out = NSImage(size: bounds.size)
            out.lockFocus()
            NSColor(calibratedWhite: 0.16, alpha: 1).setFill()
            NSRect(origin: .zero, size: bounds.size).fill()
            NSImage(size: bounds.size, flipped: false, drawingHandler: { r in
                rep.draw(in: r); return true
            }).draw(at: .zero, from: .zero, operation: .sourceOver, fraction: 1)
            out.unlockFocus()

            guard let tiff = out.tiffRepresentation,
                  let bmp = NSBitmapImageRep(data: tiff),
                  let png = bmp.representation(using: .png, properties: [:]) else {
                FileHandle.standardError.write(Data("probe-panel: \(name): PNG encode failed\n".utf8))
                probeFailures += 1
                continue
            }
            let path = (dir as NSString).appendingPathComponent("panel-\(name).png")
            do {
                try png.write(to: URL(fileURLWithPath: path))
            } catch {
                FileHandle.standardError.write(
                    Data("probe-panel: \(name): write failed: \(error.localizedDescription)\n".utf8))
                probeFailures += 1
                continue
            }
            print(String(format: "%-16s %4.0f x %4.0f  %@", (name as NSString).utf8String!,
                         bounds.width, bounds.height, path))
        }
        // The exit code is the contract: a caller citing these renders as
        // evidence needs one signal that every case actually reached disk.
        if probeFailures > 0 {
            FileHandle.standardError.write(
                Data("probe-panel: \(probeFailures) of \(cases.count) case(s) produced no file\n".utf8))
        }
        exit(probeFailures == 0 ? 0 : 1)
    }

    // Render each Settings page to a PNG, off screen, on this Mac's readings.
    //   --probe-settings <dir> [--appearance dark|light]
    if let i = CommandLine.arguments.firstIndex(of: "--probe-settings"), i + 1 < CommandLine.arguments.count {
        exit(renderSettings(into: CommandLine.arguments[i + 1],
                            dark: !CommandLine.arguments.contains("light"),
                            size: UISize.allCases.first { CommandLine.arguments.contains($0.rawValue) } ?? .medium))
    }

    // Changes the size with the real panel open: its width must follow, its top
    // edge stay where it hangs, and its content fit. Shows the panel for a few
    // seconds. Then asks GitHub once, as the About page does.
    //   --probe-size-change
    if let i = CommandLine.arguments.firstIndex(of: "--probe-motion"), i + 1 < CommandLine.arguments.count {
        exit(MotionProbe.run(into: CommandLine.arguments[i + 1]))
    }
    if let i = CommandLine.arguments.firstIndex(of: "--rehearse"), i + 2 < CommandLine.arguments.count {
        exit(Rehearsal.run(into: CommandLine.arguments[i + 1], steps: CommandLine.arguments[i + 2]))
    }
    if CommandLine.arguments.contains("--probe-size-change") {
        NSApplication.shared.setActivationPolicy(.accessory)
        let item = NSStatusBar.system.statusItem(withLength: 40)
        let settings = SettingsStore(defaults: ScratchDefaults.make("probe.sizechange"))
        let store = MetricsStore(), coordinator = SamplingCoordinator(store: store)
        coordinator.startIdleTier()
        let controller = PanelController(store: store, settings: settings, coordinator: coordinator)
        controller.bind(statusItem: item)
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        controller.show()
        RunLoop.main.run(until: Date().addingTimeInterval(2))
        var failed = false
        let panel = NSApp.windows.compactMap { $0 as? DropPanel }.first
        let top = panel?.frame.maxY ?? 0
        for size in [UISize.large, .small, .medium] {
            settings.uiSize = size
            RunLoop.main.run(until: Date().addingTimeInterval(1.2))
            guard let panel, let need = panel.contentViewController?.view.fittingSize.height else { failed = true; break }
            let ok = panel.isVisible && abs(panel.frame.width - 360 * size.factor) < 1
                && abs(panel.frame.maxY - top) < 1 && panel.frame.height >= need - 1
            if !ok { failed = true }
            print(size.rawValue, panel.frame, "content \(need)", "top \(top)", ok ? "ok" : "WRONG")
        }
        controller.close()
        coordinator.shutdown()
        NSStatusBar.system.removeStatusItem(item)
        let check = SettingsKit.UpdateCheck()
        check.run(AppFacts.kit)
        for _ in 0..<60 where check.state == .checking { RunLoop.main.run(until: Date().addingTimeInterval(0.2)) }
        print("update check: \(check.state)")
        exit(failed ? 1 : 0)
    }

    // What the panel would list as left behind, as text.
    //   --left-behind
    if CommandLine.arguments.contains("--left-behind") {
        let store = MetricsStore(), coordinator = SamplingCoordinator(store: store)
        coordinator.startIdleTier()
        coordinator.enterOpenTier()
        RunLoop.main.run(until: Date().addingTimeInterval(6))
        coordinator.shutdown()
        guard case .ok(let all) = store.snapshot.processes else { print("no reading"); exit(1) }
        let found = Leftovers.find(in: all)
        for l in found {
            print("\(l.pid)\t\(l.bytes >> 20) MB\t\(DayDetail.duration(Date().timeIntervalSince(l.started)))\t\(l.members.count)\t\(l.title)\(l.detail.map { ", " + $0 } ?? "")")
        }
        print("\(found.count) of \(all.count) processes")
        exit(0)
    }

    // Moves a pointer over the panel and draws what it says. The moves go to the
    // hosting view as AppKit would send them, so the real hover code runs, and
    // nobody's pointer is touched.
    //   --probe-hover <dir> <x,y> [<x,y> ...]
    if let i = CommandLine.arguments.firstIndex(of: "--probe-hover"), i + 1 < CommandLine.arguments.count {
        let dir = CommandLine.arguments[i + 1]
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        NSApplication.shared.setActivationPolicy(.prohibited)
        let settings = SettingsStore(defaults: ScratchDefaults.make("probe.hover"))
        settings.expandedSections = [.cpu, .mem]
        HistoryModel.fixture = PanelFixture.day()
        LeftoverModel.fixture = PanelFixture.leftovers()
        let store = MetricsStore(), coordinator = SamplingCoordinator(store: store), history = HistoryModel()
        history.load()
        coordinator.startIdleTier()
        coordinator.enterOpenTier()
        let host = NSHostingController(rootView: PanelRootView(history: history, onShowSettings: {})
            .environmentObject(store).environmentObject(settings).environmentObject(PanelState()))
        let box = NSRect(x: -20000, y: -20000, width: PanelRootView.width, height: 900)
        let w = NSWindow(contentRect: box, styleMask: [.borderless], backing: .buffered, defer: false)
        w.contentViewController = host
        w.acceptsMouseMovedEvents = true
        w.setFrame(box, display: true)
        w.orderFront(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(12))
        print("tracking areas \(host.view.trackingAreas.count), height \(w.frame.height)")
        for (n, arg) in CommandLine.arguments[(i + 2)...].enumerated() {
            let xy = arg.split(separator: ",").compactMap { Double($0) }
            guard xy.count == 2 else { continue }
            let at = NSPoint(x: xy[0], y: w.frame.height - xy[1]), now = ProcessInfo.processInfo.systemUptime
            for area in host.view.trackingAreas {
                if let e = NSEvent.enterExitEvent(with: .mouseEntered, location: at, modifierFlags: [], timestamp: now,
                                                  windowNumber: w.windowNumber, context: nil, eventNumber: 0,
                                                  trackingNumber: Int(bitPattern: Unmanaged.passUnretained(area).toOpaque()), userData: nil) {
                    (area.owner as? NSResponder)?.mouseEntered(with: e)
                }
            }
            for step in 0..<3 {
                if let e = NSEvent.mouseEvent(with: .mouseMoved, location: NSPoint(x: at.x + Double(step) * 0.5, y: at.y), modifierFlags: [],
                                              timestamp: now + Double(step) / 10, windowNumber: w.windowNumber,
                                              context: nil, eventNumber: 0, clickCount: 0, pressure: 0) {
                    w.sendEvent(e)
                    host.view.mouseMoved(with: e)
                }
                RunLoop.main.run(until: Date().addingTimeInterval(0.15))
            }
            if let v = w.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                v.cacheDisplay(in: v.bounds, to: rep)
                let path = "\(dir)/hover-\(n)-\(Int(xy[0]))-\(Int(xy[1])).png"
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
                print(path)
            }
        }
        coordinator.shutdown()
        exit(0)
    }

    // Do the three sizes keep the panel's proportions? Each is laid out for
    // real, so its natural size is the medium one times its factor, give or take
    // the rounding of each line of text.
    //   --probe-sizes
    if CommandLine.arguments.contains("--probe-sizes") {
        NSApplication.shared.setActivationPolicy(.prohibited)
        var natural: [UISize: CGSize] = [:]
        for size in UISize.allCases {
            let settings = SettingsStore(defaults: ScratchDefaults.make("probe.sizes.\(size.rawValue)"))
            settings.uiSize = size
            HistoryModel.fixture = PanelFixture.day()
            let host = NSHostingController(rootView: PanelRootView(onShowSettings: {})
                .environmentObject(MetricsStore()).environmentObject(settings).environmentObject(PanelState()))
            host.view.layoutSubtreeIfNeeded()
            natural[size] = host.view.fittingSize
        }
        guard let base = natural[.medium], base.height > 100 else { print("no layout"); exit(1) }
        var failed = false
        for size in UISize.allCases {
            let n = natural[size]!, w = n.width / base.width, h = n.height / base.height
            let ok = abs(w - size.factor) <= 0.01 && abs(h - size.factor) <= 0.03
            if !ok { failed = true }
            print(size.rawValue, String(format: "%4.0f x %4.0f  width %.3f  height %.3f  %@",
                                        n.width, n.height, w, h, ok ? "ok" : "NOT PROPORTIONAL"))
        }
        exit(failed ? 1 : 0)
    }

    // What does the WINDOW SERVER actually composite? --probe-panel renders via
    // cacheDisplay, which re-draws the view tree into a fresh bitmap at final
    // resolution, so it cannot see a layer that was rasterised small and then
    // scaled up. This puts a real window on screen and reads back what was
    // composited, which is what a person sees.
    //   --probe-live <out.png> [--size small|medium|large]
    if let i = CommandLine.arguments.firstIndex(of: "--probe-live") {
        guard i + 1 < CommandLine.arguments.count else {
            FileHandle.standardError.write(Data("probe-live: needs an output path\n".utf8))
            exit(2)
        }
        let outPath = CommandLine.arguments[i + 1]
        var size = UISize.large
        if let zi = CommandLine.arguments.firstIndex(of: "--size"), zi + 1 < CommandLine.arguments.count {
            size = UISize(rawValue: CommandLine.arguments[zi + 1]) ?? .large
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        let suite = "probe.live"
        let defaults = ScratchDefaults.make(suite)
        let settings = SettingsStore(defaults: defaults)
        settings.uiSize = size
        let store = MetricsStore()
        let panelState = PanelState()
        let root = PanelRootView(onShowSettings: {})
            .environmentObject(store)
            .environmentObject(settings)
            .environmentObject(panelState)
        let host = NSHostingController(rootView: root)
        let win = NSWindow(contentRect: NSRect(x: 60, y: 120, width: PanelRootView.width, height: 500.pt),
                           styleMask: [.borderless], backing: .buffered, defer: false)
        win.contentViewController = host
        win.backgroundColor = .black
        win.level = .floating
        win.orderFront(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        // Re-state the size: the hosting controller sizes the window from the
        // content, and the content only knows its height after a layout pass.
        win.setFrame(NSRect(x: 60, y: 120, width: PanelRootView.width, height: 500.pt),
                     display: true)
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))

        let wid = CGWindowID(win.windowNumber)
        guard let img = CGWindowListCreateImage(.null, .optionIncludingWindow, wid,
                                                [.boundsIgnoreFraming, .bestResolution]) else {
            FileHandle.standardError.write(Data("probe-live: window capture failed\n".utf8))
            exit(1)
        }
        let rep = NSBitmapImageRep(cgImage: img)
        guard let png = rep.representation(using: .png, properties: [:]) else {
            FileHandle.standardError.write(Data("probe-live: PNG encode failed\n".utf8))
            exit(1)
        }
        do { try png.write(to: URL(fileURLWithPath: outPath)) } catch {
            FileHandle.standardError.write(
                Data("probe-live: write failed: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
        // Also write the cacheDisplay render of the SAME window, so the two
        // paths can be compared at the same content. If the composited one is
        // softer, the transform is upscaling a raster.
        if let v = win.contentView,
           let crep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
            v.cacheDisplay(in: v.bounds, to: crep)
            if let cpng = crep.representation(using: .png, properties: [:]) {
                try? cpng.write(to: URL(fileURLWithPath: outPath + ".cachedisplay.png"))
                print("cacheDisplay rep \(crep.pixelsWide)x\(crep.pixelsHigh) px")
            }
        }
        print("live size \(size.rawValue)  composited \(img.width)x\(img.height) px  "
              + "backingScale \(win.backingScaleFactor)  "
              + "screen \(NSScreen.main?.backingScaleFactor ?? -1)  -> \(outPath)")
        win.orderOut(nil)
        exit(0)
    }

    // Does the panel keep the height the user dragged when a section expands?
    // It did not: NSHostingController pushes the content's size extrema onto
    // the window, and `updateWindowContentSizeExtremaIfNecessary` re-framed it.
    // `--regress` restores the default sizingOptions so the guard can be seen
    // failing; without it the frame must not move.
    if CommandLine.arguments.contains("--probe-resize") {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let regress = CommandLine.arguments.contains("--regress")

        let suite = "probe.resize"
        let defaults = ScratchDefaults.make(suite)
        let settings = SettingsStore(defaults: defaults)
        // Start empty. The trace shows the real drift happening as metrics
        // stream in after launch, not as a response to any click.
        let store = MetricsStore()
        var snap = MetricsSnapshot.initial()
        snap.cpu = .ok(CPUSample(overall: 0.34,
                                 perCore: (0..<18).map { Double(($0 * 7) % 100) / 100.0 }))
        var hist: [RingBuffer] = []
        for core in 0..<18 {
            var rb = RingBuffer(windowSeconds: 60)
            for t in 0..<60 {
                rb.append(HistoryPoint(timestamp: Double(t),
                                       value: Double((core * 7 + t * 3) % 100) / 100.0))
            }
            hist.append(rb)
        }
        snap.perCoreHistory = hist
        var rows: [ProcSample] = []
        for k in 0..<20 {
            let pid = Int32(100 + k)
            let cpu: Double = Double(20 - k) / 12.0
            let mem: UInt64 = UInt64(2_400_000_000 / (k + 1))
            rows.append(ProcSample(pid: pid, ppid: 1, name: "proc\(k)", cpu: cpu,
                                   memBytes: mem, diskBps: 0, netBps: 0, watts: 0.1))
        }
        snap.processes = .ok(rows)
        snap.loadAverage = LoadAverage(one: 3.1, five: 2.8, fifteen: 2.4,
                                       uptimeSeconds: 3 * 86400)
        snap.diskSpace = DiskSpaceSample(freeBytes: 210 * 1_073_741_824,
                                         totalBytes: 994 * 1_073_741_824)

        let panelState = PanelState()
        let root = PanelRootView(onShowSettings: {})
            .environmentObject(store)
            .environmentObject(settings)
            .environmentObject(panelState)
        let host = NSHostingController(rootView: root)
        // The fix that broke the app on 2026-09-07: it pins the height
        // perfectly and the panel opens blank. Kept as a mutation switch so the
        // content assertion below is proven to catch it.
        if CommandLine.arguments.contains("--break-content") { host.sizingOptions = [] }

        let chosenHeight: CGFloat = 609
        let panel = DropPanel(
            contentRect: NSRect(x: -20000, y: -20000, width: 360, height: chosenHeight),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        panel.hold(host)
        panel.minSize = NSSize(width: 360, height: 320)
        panel.maxSize = NSSize(width: 360, height: 900)
        panel.backgroundColor = .clear
        panel.orderFront(nil)
        panel.setFrame(NSRect(x: -20000, y: -20000, width: 360, height: chosenHeight),
                       display: true)
        if !regress { panel.keepsTopEdge = true }
        // The shipped panel sets this; without it here the probe would measure a
        // window this app never creates.
        if !CommandLine.arguments.contains("--break-fit") { panel.fitsContentHeight = true }
        let topBefore = panel.frame.maxY
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        let before = panel.frame.height

        // Metrics arrive, then a section opens. Both grow the content, and the
        // trace shows both re-framing the window in the shipped build.
        store.snapshot = snap
        panel.contentMayHaveChanged()
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        let afterData = panel.frame.height
        settings.expandedSections = [.cpu]
        panel.contentMayHaveChanged(settling: true)
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        let after = panel.frame.height

        // Height alone is not the contract. Clearing sizingOptions held the
        // height perfectly and stopped the content laying out, so the panel
        // opened blank; the probe passed and the app was broken. Measure that
        // the content actually occupies the window too.
        let contentH = host.view.frame.height
        let fitting = host.view.fittingSize
        let topAfter = panel.frame.maxY
        print(String(format: "topEdge %@  height %.0f -> %.0f (data) -> %.0f (expand)  top %.0f -> %.0f  content %.0f  fitting %.0fx%.0f",
                     regress ? "free" : "kept", before, afterData, after,
                     topBefore, topAfter, contentH, fitting.width, fitting.height))

        // Numbers said the panel was fine while it was blank, and again while
        // its header was clipped off the top. Write the pixels at the pinned
        // height so the check is something a person can look at.
        if let i = CommandLine.arguments.firstIndex(of: "--shot"),
           i + 1 < CommandLine.arguments.count,
           let view = panel.contentView,
           let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
            let out = NSImage(size: view.bounds.size)
            out.lockFocus()
            NSColor(calibratedWhite: 0.16, alpha: 1).setFill()
            NSRect(origin: .zero, size: view.bounds.size).fill()
            NSImage(size: view.bounds.size, flipped: false, drawingHandler: { r in
                rep.draw(in: r); return true
            }).draw(at: .zero, from: .zero, operation: .sourceOver, fraction: 1)
            out.unlockFocus()
            if let tiff = out.tiffRepresentation,
               let bmp = NSBitmapImageRep(data: tiff),
               let png = bmp.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
            }
        }

        var failed = false
        // The height may grow to fit an opened section. What must not move is
        // the top edge: letting it climb into the menu bar is what got the
        // window shoved back onto the screen, which reads as a snap to centre.
        if abs(topAfter - topBefore) > 0.5 {
            FileHandle.standardError.write(
                Data("probe-resize: the top edge moved; AppKit will re-seat the panel\n".utf8))
            failed = true
        }
        if contentH < min(after - panel.foot, chosenHeight) - 1 || fitting.width < 100 || fitting.height < 100 {
            FileHandle.standardError.write(
                Data("probe-resize: the content did not lay out to fill the window\n".utf8))
            failed = true
        }
        // The other direction of the same comparison, and the one that shipped.
        // The check above asserts content >= window, which an OVERSIZED content
        // satisfies, so a window short of its content passed here for as long as
        // the probe existed while the panel clipped its header off the top. Both
        // directions or neither: this is the assertion that fails when the window
        // stops following the content.
        if after - panel.foot < fitting.height - 1 {
            FileHandle.standardError.write(
                Data(String(format: "probe-resize: window %.0f is shorter than content %.0f; the panel clips\n",
                            after - panel.foot, fitting.height).utf8))
            failed = true
        }
        exit(failed ? 1 : 0)
    }

    // Does a REAL status item resolve to a screen, and what does that screen
    // classify as? The per-display glyph profile hangs entirely on
    // `statusItem.button?.window?.screen`, and no unit test can exercise it:
    // the window is created by AppKit when the item is added to the menu bar.
    // Creates a transient item, reads the accessor, and exits.
    // What the minute's background reading costs on this Mac, taken alone as it is in life, into a file of its own.
    // Draws the widget's picture of the Mac a few times and says what each one took of the processor.
    //   --probe-portrait
    if CommandLine.arguments.contains("--probe-portrait") {
        func spent() -> Double { var u = rusage(); getrusage(RUSAGE_SELF, &u); return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) * 1_000 + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1_000 }
        var left = 4
        Task { @MainActor in
            while left > 0 {
                let c = spent(), t = monoSeconds(), ok = await MacPortrait.make()
                print(String(format: "%@  %.0f ms of processor, %.2f s, %.4f%% of a core every %.0f minutes", ok ? "drawn" : "nothing", spent() - c, monoSeconds() - t, (spent() - c) / 10 / MacPortrait.every, MacPortrait.every / 60))
                left -= 1
            }
        }
        while left > 0 { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        exit(0)
    }
    // What the What happened widget would say on this Mac now, and what looking for it costs.
    //
    //   --probe-felt
    if CommandLine.arguments.contains("--probe-felt") {
        func spent() -> Double { var u = rusage(); getrusage(RUSAGE_SELF, &u); return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) * 1_000 + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1_000 }
        var finder = GoneFinder(), gone: [Felt.Gone] = []
        for _ in 0..<4 {
            let c = spent()
            gone = finder.find(costs: Array(CostBook().apps.values))
            print(String(format: "%.1f ms of processor, %.4f%% of a core every %.0f minutes", spent() - c, (spent() - c) / 10 / GoneFinder.every, GoneFinder.every / 60))
        }
        let now = Date()
        for f in Felt.all(HistoryStore().load(HistoryMinute.self, since: now.addingTimeInterval(-86_400), now: now), gone: gone, now: Int(now.timeIntervalSince1970)) {
            print("\(f.word)\(f.isNow ? " now" : ""), \(f.who.joined(separator: ", ")), \(f.spells.count) spells, \(f.minutes) min, \(f.times) times, last \(Date(timeIntervalSince1970: Double(f.last)).formatted(date: .omitted, time: .shortened)), \(f.detail ?? "")")
        }
        exit(0)
    }
    if CommandLine.arguments.contains("--probe-minute") {
        let k = SensorKeeper(), dir = FileManager.default.temporaryDirectory.appendingPathComponent("sys-monitor-minute")
        k.ring = SensorRing(folder: dir)
        for i in 0..<12 {
            if let m = try? MemorySampler().read() { k.tick(memory: m, apart: 1) }
            Thread.sleep(forTimeInterval: 3)
            if i == 11, let all = k.ring?.load() {
                let costs = all.compactMap(\.cost)
                print("first \(costs.first.map { String(format: "%.1f", $0) } ?? "-") ms, then " + costs.dropFirst().map { String(format: "%.1f", $0) }.joined(separator: " ") + " ms")
                print("reason: \(k.reason?.rawValue ?? "none"), share of one core: \(k.share.map { String(format: "%.4f%%", $0 * 100) } ?? "-"), file \(k.ring?.bytes() ?? 0) bytes, last \(all.last.map { "\($0)" } ?? "-")")
            }
        }
        k.ring?.clear()
        exit(0)
    }
    if let i = CommandLine.arguments.firstIndex(of: "--probe-mac"), i + 1 < CommandLine.arguments.count {
        exit(MacProbe.run(into: CommandLine.arguments[i + 1]))
    }
    if CommandLine.arguments.contains("--probe-room") {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.title = "?"
        // AppKit materialises the window asynchronously; poll briefly rather
        // than sleeping a fixed guess.
        var window: NSWindow?
        for _ in 0..<40 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            if let w = item.button?.window { window = w; break }
        }
        print("status item window: \(window == nil ? "nil" : "present")")
        if let w = window {
            print(String(format: "  window.frame    : x %.0f y %.0f w %.0f h %.0f",
                         w.frame.minX, w.frame.minY, w.frame.width, w.frame.height))
            print("  window.screen   : \(w.screen?.localizedName ?? "nil")")
            for s in NSScreen.screens {
                let contains = s.frame.intersects(w.frame)
                print(String(format: "    %@ frame x %.0f y %.0f w %.0f h %.0f  contains: %@",
                             s.localizedName, s.frame.minX, s.frame.minY,
                             s.frame.width, s.frame.height, contains ? "YES" : "no"))
            }
        }
        if let screen = window?.screen {
            let room = MenuBarRoom.classify(screen)
            print("  resolved screen : \(screen.localizedName)")
            print(String(format: "  safeArea.top    : %.1f", screen.safeAreaInsets.top))
            print("  classified as   : \(room.isNarrow ? "NARROW" : "roomy")")
            print(String(format: "  status-item room: %.0f pt", room.statusItemWidth))
            let profile = room.isNarrow
                ? (SettingsStore.defaultNarrowBarCells, GlyphDensity.compact)
                : ([BarCell.cpu, .mem, .net, .disk], GlyphDensity.standard)
            let r = GlyphRenderer(cells: profile.0, activityArrows: true,
                                  throughputUnit: .bytesPerSec,
                                  thresholds: .defaults, density: profile.1)
            let w = r.totalWidth(snapshot: MetricsSnapshot.initial())
            print(String(format: "  glyph it picks  : %d cells, %.0f pt (%.0f%% of the strip)",
                         profile.0.count, w, w / room.statusItemWidth * 100))
            print(w <= room.statusItemWidth / 3 ? "PASS fits within a third of the strip"
                                                : "NOTE wider than a third of the strip")
        } else {
            print("  window has no screen — cannot classify")
        }
        NSStatusBar.system.removeStatusItem(item)
        exit(0)
    }

    if CommandLine.arguments.contains("--preview-widget") {
        let app = NSApplication.shared
        WidgetPreview.show()
        app.run()
        exit(0)
    }

    // What was asked for is none of the above, and starting the app is no answer to it.
    if let what = CommandLine.arguments.dropFirst().first(where: { $0 == "-h" || ($0.hasPrefix("--") && $0 != "--dev-autoquit" && $0 != "--here") }) {
        if what != "-h", what != "--help" { FileHandle.standardError.write(Data("sys-monitor: no such command as \(what)\n\n".utf8)) }
        print("""
        sys-monitor                       start the app, or show the one that runs
        sys-monitor --diagnose            what is wrong and what is behind it; --json for data
        sys-monitor --why <pid, name, :port>   what happened to a process in the past 7 days
        sys-monitor --who <pid, :port>    what a process is, in plain words
        sys-monitor --json [--hours 24]   every reading, with history
        sys-monitor --sensors [--hours 24]   heat, fans, watts, cores and ports as data
        sys-monitor --left-behind         what closed sessions left running
        sys-monitor --self-test           run every check
        """)
        exit(what == "-h" || what == "--help" ? 0 : 2)
    }

    if SingleInstance.handOver() || SingleInstance.gaveWay() { exit(0) }

    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)

    // Dev safety net: `--dev-autoquit <seconds>` makes this instance terminate
    // itself after the interval. Only the isolated dev bundle (build.sh --dev)
    // passes it, so a dev build launched for a quick check can never outlive
    // the work session even if nobody remembers to quit it. The real .app is
    // never launched with this flag, so production runs forever as normal.
    if let i = CommandLine.arguments.firstIndex(of: "--dev-autoquit"),
       i + 1 < CommandLine.arguments.count,
       let seconds = Double(CommandLine.arguments[i + 1]), seconds > 0 {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            NSApp.terminate(nil)
        }
    }

    app.run()
}
