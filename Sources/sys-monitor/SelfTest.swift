import AppKit
import ClaudeMacKit
import Foundation
import Metal
import simd
import SwiftUI

// Boundary-check harness, run via `sys-monitor --self-test` (exits 0 if all
// pass, 1 otherwise). This is the project's regression suite for the math
// classes that caused real bugs — kept as a runnable mode rather than an
// XCTest target because XCTest ships with full Xcode, not the Command Line
// Tools this project builds under. The two headline cases reproduce the two
// shipped crashes/bugs:
//   • CPU tick counters above Int32.max  → commit 0de4eae (launch crash)
//   • formatBps width at every magnitude → commit fa31022 (cell clip)

@MainActor
func runSelfTest() -> Int32 {
    var failures = 0
    func check(_ name: String, _ cond: Bool, _ detail: @autoclosure () -> String = "") {
        if cond { print("  ok   \(name)") }
        else { failures += 1; print("  FAIL \(name)\(detail().isEmpty ? "" : " — \(detail())")") }
    }

    print("RateMath — CPU utilization")
    // 0de4eae regression: cumulative host idle ticks exceed Int32.max within
    // weeks of uptime. CPUTicks is UInt32, so values past 2^31 must be
    // constructible and computed correctly (the crash was an Int32() round-
    // trip in the sampler; this guards the whole counter path stays UInt32).
    do {
        let prev = CPUTicks(user: 3_000_000_000, system: 100, idle: 4_000_000_000, nice: 0)
        let now  = CPUTicks(user: 3_000_000_050, system: 110, idle: 4_000_000_150, nice: 0)
        let u = RateMath.cpuUtilization(prev: prev, now: now)   // must not trap
        // busy Δ = 50+10 = 60, idle Δ = 150 → 60/210 ≈ 0.286
        check("ticks above Int32.max compute, no trap", abs(u - 60.0/210.0) < 0.001, "got \(u)")
    }
    // Counter wrap (UInt32 rollover): &- must yield the small forward delta,
    // never a huge value or a trap.
    do {
        let prev = CPUTicks(user: 10, system: 0, idle: UInt32.max - 4, nice: 0)
        let now  = CPUTicks(user: 20, system: 0, idle: 5, nice: 0)  // idle wrapped past 0
        let u = RateMath.cpuUtilization(prev: prev, now: now)
        // idle Δ via &- = 5 &- (max-4) = 10 ; busy Δ = 10 → 10/20 = 0.5
        check("UInt32 wrap yields small forward delta", abs(u - 0.5) < 0.001, "got \(u)")
    }
    // Idle-only tick, zero total guard.
    check("zero total → 0", RateMath.cpuUtilization(
        prev: CPUTicks(user: 1, system: 1, idle: 1, nice: 1),
        now:  CPUTicks(user: 1, system: 1, idle: 1, nice: 1)) == 0)
    // Clamp to 0…1.
    do {
        let u = RateMath.cpuUtilization(
            prev: CPUTicks(user: 0, system: 0, idle: 100, nice: 0),
            now:  CPUTicks(user: 50, system: 50, idle: 100, nice: 0))
        check("utilization in 0…1", u >= 0 && u <= 1, "got \(u)")
    }

    print("RateMath — bytes/sec")
    check("normal rate", RateMath.bytesPerSec(prev: 0, now: 1_048_576, elapsed: 1.0) == 1_048_576)
    check("counter wrap/reset → nil", RateMath.bytesPerSec(prev: 1000, now: 500, elapsed: 1.0) == nil)
    check("zero elapsed → nil", RateMath.bytesPerSec(prev: 0, now: 1000, elapsed: 0) == nil)

    print("RateMath — gap detection (FB-2 / FB-4 transition-gap class)")
    // The regression that blanked NET/DISK on panel-open and settings-change:
    // the first tick after idle(5s)→open(1s) sees a ~5 s interval. It must be
    // judged against the LARGER cadence (5), not the new 1 s threshold.
    check("idle→open transition interval is NOT a gap",
          RateMath.isGap(elapsed: 4.0, cadence: 1.0, prevCadence: 5.0, gapMultiplier: 2.0) == false,
          "4 s after a 5 s-cadence tick must not be a gap")
    // The bug, asserted as the wrong answer the old code gave: judged against
    // only the new 1 s cadence (×2 = 2 s), 4 s WOULD have been a gap.
    check("…and would have been a gap under new-cadence-only judging",
          RateMath.isGap(elapsed: 4.0, cadence: 1.0, prevCadence: 1.0, gapMultiplier: 2.0) == true)
    check("cadence raised (idle 2→4) mid-interval is not a gap",
          RateMath.isGap(elapsed: 3.9, cadence: 4.0, prevCadence: 2.0, gapMultiplier: 2.0) == false)
    check("genuine long gap IS a gap",
          RateMath.isGap(elapsed: 15.0, cadence: 1.0, prevCadence: 1.0, gapMultiplier: 2.0) == true)
    check("steady same-cadence tick is not a gap",
          RateMath.isGap(elapsed: 1.0, cadence: 1.0, prevCadence: 1.0, gapMultiplier: 2.0) == false)
    check("first tick (elapsed 0) is a gap → re-baseline",
          RateMath.isGap(elapsed: 0, cadence: 1.0, prevCadence: 0, gapMultiplier: 2.0) == true)

    print("GlyphRenderer.formatBps — width-safe at every magnitude (fa31022)")
    // Every value must render to EXACTLY 5 chars so the throughput cell never
    // clips. The bug was %3.0f rounding 999.7 KB/s → "1000KB" (6 chars).
    let boundaries: [(String, Double)] = [
        ("zero",        0),
        ("1 B/s",       1),
        ("sub-KB",      500),
        ("1 KB",        1024),
        ("999 KB",      999 * 1024),
        ("KB→MB bdry",  999.7 * 1024),     // the original overflow value
        ("1 MB",        1_048_576),
        ("99 MB",       99.0 * 1_048_576),
        ("999 MB",      999.0 * 1_048_576),
        ("MB→GB bdry",  999.7 * 1_048_576),
        ("7 GB NVMe",   7.0 * 1_073_741_824),
        ("1 TB cap",    1_099_511_627_776),
        ("measuring",   -1),
    ]
    for (name, v) in boundaries {
        let s = GlyphRenderer.formatBps(v)
        check("formatBps \(name) is 5 chars", s.count == 5, "got \"\(s)\" (\(s.count))")
    }
    // bits/s mode (9.1): same width invariant must hold for the ×8 path, and
    // the unit letter must be lowercase 'b'. A few values also push a tier
    // higher than their byte form (×8), exercising the KB→MB→GB carries.
    print("GlyphRenderer.formatBps — bits/s mode width-safe (9.1)")
    for (name, v) in boundaries where v >= 0 {
        let s = GlyphRenderer.formatBps(v, unit: .bitsPerSec)
        check("formatBps bits \(name) is 5 chars", s.count == 5, "got \"\(s)\" (\(s.count))")
        check("formatBps bits \(name) uses 'b' not 'B'", !s.contains("B"), "got \"\(s)\"")
    }
    // Spot-check the ×8 scaling crosses a tier: 200 KB/s = 1600 Kb/s ≈ 1.6 Mb/s.
    check("bits scaling crosses tier (200KB/s → ~1.6Mb/s)",
          GlyphRenderer.formatBps(200 * 1024, unit: .bitsPerSec).contains("Mb"),
          "got \"\(GlyphRenderer.formatBps(200 * 1024, unit: .bitsPerSec))\"")

    print("SettingsStore — bar-cell migration + reorder (9.4)")
    // Fresh store backed by an isolated, cleared defaults suite.
    func freshStore(_ suite: String, seed: (UserDefaults) -> Void = { _ in }) -> SettingsStore {
        let d = ScratchDefaults.make(suite)
        seed(d)
        return SettingsStore(defaults: d)
    }
    // Legacy OptionSet Int (cpu|net = 1|4 = 5) migrates to the legacy fixed
    // order CPU>MEM>NET>DISK → [.cpu, .net].
    let legacy = freshStore("selftest.bc.legacy") { $0.set(5, forKey: "barCells") }
    check("legacy Int 5 → [.cpu, .net]", legacy.barCells == [.cpu, .net], "got \(legacy.barCells)")
    // New [String] format preserves the stored order verbatim.
    let arr = freshStore("selftest.bc.arr") { $0.set(["disk", "cpu"], forKey: "barCells") }
    check("array [disk,cpu] preserves order", arr.barCells == [.disk, .cpu], "got \(arr.barCells)")
    // Absent → default.
    check("absent → default [.cpu,.mem]", freshStore("selftest.bc.empty").barCells == [.cpu, .mem])
    // setBarCell: enable appends; the last cell can never be removed.
    let g = freshStore("selftest.bc.guard")
    g.setBarCell(.net, enabled: true)
    check("enable appends at end", g.barCells == [.cpu, .mem, .net], "got \(g.barCells)")
    g.setBarCell(.cpu, enabled: false)
    g.setBarCell(.mem, enabled: false)
    g.setBarCell(.net, enabled: false)   // would empty the bar → refused
    check("last cell cannot be removed", g.barCells.count == 1, "got \(g.barCells)")
    // moveBarCell: adjacent swap, clamped at both ends.
    let m = freshStore("selftest.bc.move") { $0.set(["cpu", "mem", "net"], forKey: "barCells") }
    m.moveBarCell(.net, up: true)
    check("move up swaps with predecessor", m.barCells == [.cpu, .net, .mem], "got \(m.barCells)")
    m.moveBarCell(.cpu, up: true)        // already first
    check("move up at front is a no-op", m.barCells == [.cpu, .net, .mem], "got \(m.barCells)")
    m.moveBarCell(.mem, up: false)       // already last
    check("move down at back is a no-op", m.barCells == [.cpu, .net, .mem], "got \(m.barCells)")

    print("SettingsStore — severity thresholds persistence (9.2)")
    // Absent → ship defaults.
    let td = freshStore("selftest.thr.empty")
    check("thresholds default to shipped values",
          td.severityThresholds == .defaults, "got \(td.severityThresholds)")
    // Mutate → persists across a reload of the same suite.
    let suite = "selftest.thr.rt"
    let d1 = ScratchDefaults.make(suite)
    let s1 = SettingsStore(defaults: d1)
    s1.severityThresholds = SeverityThresholds(cpuWarn: 0.50, cpuCritical: 0.80)
    let s2 = SettingsStore(defaults: d1)   // reload from the same backing store
    check("thresholds round-trip through defaults",
          s2.severityThresholds == SeverityThresholds(cpuWarn: 0.50, cpuCritical: 0.80),
          "got \(s2.severityThresholds)")

    print("Size")
    do {
        let d = ScratchDefaults.make("selftest.size"), s = SettingsStore(defaults: d)
        check("size starts at medium, which changes nothing", s.uiSize == .medium && 12.pt == 12)
        s.uiSize = .large
        check("a measurement follows the size", abs(10.pt - 12) < 0.001)
        check("the size is kept", SettingsStore(defaults: d).uiSize == .large)
        s.uiSize = .medium
        // Read from the sources, so it runs only on a Mac that has them.
        let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let raw = try! NSRegularExpression(pattern:
            #"(\.system\(size: |[wW]idth: |[hH]eight: |cornerRadius: |spacing: |minLength: |\.padding\((\.\w+, )?)-?[1-9][0-9]*(\.[0-9]+)?[,)]"#)
        var stray: [String] = []
        var read = 0
        for dir in ["UI", "Settings"] {
            // Every folder below, so a view moved into a new one is still read.
            for f in (FileManager.default.enumerator(at: here.appendingPathComponent(dir), includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []) where f.pathExtension == "swift" {
                read += 1
                // Drawn in a space of its own and scaled whole to the panel's width, which follows the size.
                if f.lastPathComponent == "MacDrawing.swift" { continue }
                for (n, line) in ((try? String(contentsOf: f, encoding: .utf8)) ?? "").components(separatedBy: "\n").enumerated() {
                    let code = line.components(separatedBy: "//")[0]
                    if code.contains("lineWidth") || code.contains("GraphView(") || code.contains("bar(width") || code.contains("UsageBar(") { continue }
                    if raw.firstMatch(in: code, range: NSRange(code.startIndex..., in: code)) != nil {
                        stray.append("\(f.lastPathComponent):\(n + 1)")
                    }
                }
            }
        }
        let hasSources = FileManager.default.fileExists(atPath: here.path)
        check("the check on measurements found the sources", !hasSources || read >= 20, "\(read) files")
        check("every measurement goes through the size", stray.isEmpty, stray.prefix(12).joined(separator: ", "))
    }

    print("SettingsStore — alert config persistence (6.1 / 9.5)")
    let ac0 = freshStore("selftest.alert.empty")
    check("alert config defaults to OFF", ac0.alertConfig == .defaults, "got \(ac0.alertConfig)")
    let asuite = "selftest.alert.rt"
    let ad1 = ScratchDefaults.make(asuite)
    let as1 = SettingsStore(defaults: ad1)
    as1.alertConfig = AlertConfig(enabled: true, cpuThreshold: 0.70, memThreshold: 0.88,
                                  sustainTicks: 8, cooldownSeconds: 120)
    let as2 = SettingsStore(defaults: ad1)
    check("alert config round-trips (incl. enabled + ticks)",
          as2.alertConfig == AlertConfig(enabled: true, cpuThreshold: 0.70, memThreshold: 0.88,
                                         sustainTicks: 8, cooldownSeconds: 120),
          "got \(as2.alertConfig)")

    print("AlertEvaluator — debounce + cooldown (6.1)")
    do {
        var ev = AlertEvaluator(config: AlertConfig(enabled: true, cpuThreshold: 0.80,
                                memThreshold: 0.90, sustainTicks: 3, cooldownSeconds: 100))
        check("below threshold → no fire", ev.evaluate(cpuLoad: 0.5, memLoad: 0.5, now: 0).isEmpty)
        check("1/3 high → no fire", ev.evaluate(cpuLoad: 0.85, memLoad: 0.1, now: 1).isEmpty)
        check("2/3 high → no fire", ev.evaluate(cpuLoad: 0.85, memLoad: 0.1, now: 2).isEmpty)
        let fire = ev.evaluate(cpuLoad: 0.85, memLoad: 0.1, now: 3)
        check("3/3 high → cpu fires once", fire.count == 1 && fire.first?.kind == .cpu, "got \(fire)")
        _ = ev.evaluate(cpuLoad: 0.9, memLoad: 0.1, now: 4)
        _ = ev.evaluate(cpuLoad: 0.9, memLoad: 0.1, now: 5)
        var later = 0
        // An hour more of it, with a dip every minute.
        for t in stride(from: 6.0, to: 3_600, by: 5) { later += ev.evaluate(cpuLoad: Int(t) % 60 < 10 ? 0.4 : 0.9, memLoad: 0.1, now: t).count }
        check("a busy hour is one notice, not one a minute", later == 0, "\(later) more")
        for t in stride(from: 3_600.0, to: 3_960, by: 5) { _ = ev.evaluate(cpuLoad: 0.2, memLoad: 0.1, now: t) }
        let again = stride(from: 3_960.0, to: 4_200, by: 5).reduce(0) { $0 + ev.evaluate(cpuLoad: 0.9, memLoad: 0.1, now: $1).count }
        check("after a calm the next stretch is told once", again == 1, "\(again)")
    }
    do {
        let cfg = AlertConfig(enabled: true, cpuThreshold: 0.80, memThreshold: 0.90,
                              sustainTicks: 3, cooldownSeconds: 100)
        var ev = AlertEvaluator(config: cfg)
        _ = ev.evaluate(cpuLoad: 0.85, memLoad: 0.1, now: 1)
        _ = ev.evaluate(cpuLoad: 0.85, memLoad: 0.1, now: 2)
        _ = ev.evaluate(cpuLoad: 0.10, memLoad: 0.1, now: 3)   // drop resets
        check("drop below threshold resets streak",
              ev.evaluate(cpuLoad: 0.85, memLoad: 0.1, now: 4).isEmpty)
        // The menu bar reads every 2 s and "for at least" is three of those. An
        // open panel reads every second.
        var quick = AlertEvaluator(config: cfg)
        let fired = (0...6).map { !quick.evaluate(cpuLoad: 0.9, memLoad: nil, now: Double($0), every: 2).isEmpty }
        check("an open panel does not make an alert come sooner", fired == [false, false, false, false, false, false, true], "\(fired)")
        var ev2 = AlertEvaluator(config: cfg)
        _ = ev2.evaluate(cpuLoad: 0.85, memLoad: nil, now: 1)
        _ = ev2.evaluate(cpuLoad: nil, memLoad: nil, now: 2)   // unavailable resets
        check("unavailable resets streak",
              ev2.evaluate(cpuLoad: 0.85, memLoad: nil, now: 3).isEmpty)
        var ev3 = AlertEvaluator(config: cfg)
        _ = ev3.evaluate(cpuLoad: 0.1, memLoad: 0.95, now: 1)
        _ = ev3.evaluate(cpuLoad: 0.1, memLoad: 0.95, now: 2)
        check("memory fires independently of cpu",
              ev3.evaluate(cpuLoad: 0.1, memLoad: 0.95, now: 3).first?.kind == .memory)
        let apps = [AppUse(name: "node", cores: 3, bytes: 1 << 30, processes: 1), AppUse(name: "Chrome", cores: 0.2, bytes: 9 << 30, processes: 9)]
        let busy = AlertEvent.high(.cpu, 0.834).behind(apps), short = AlertEvent.high(.memory, 0.9).behind(apps)
        check("a notice names the app behind it, and a click goes there",
              busy.title == "CPU: node" && busy.body == "CPU 83%" && busy.place == .find("node") && short.title == "Memory: Chrome" && short.place == .find("Chrome"), "\(busy) \(short)")
        check("with nobody to name it still says what it is", AlertEvent.high(.cpu, 0.834).behind([]).title == "CPU 83%" && AlertEvent.high(.cpu, 0.9).behind([apps[1]]).title == "CPU 90%")
        var ev4 = AlertEvaluator(config: AlertConfig(enabled: false, cpuThreshold: 0.1,
                                 memThreshold: 0.1, sustainTicks: 1, cooldownSeconds: 0))
        check("disabled → no fire even at trivial threshold",
              ev4.evaluate(cpuLoad: 1.0, memLoad: 1.0, now: 1).isEmpty)
    }

    print("SettingsStore — reset to defaults + display toggles (9.6)")
    do {
        let rs = freshStore("selftest.reset")
        rs.processCount = 25
        rs.throughputUnit = .bitsPerSec
        rs.severityThresholds = SeverityThresholds(cpuWarn: 0.1, cpuCritical: 0.2)
        rs.alertConfig = AlertConfig(enabled: true, cpuThreshold: 0.1, memThreshold: 0.1,
                                     sustainTicks: 2, cooldownSeconds: 10)
        rs.pinnedPids = [1, 2, 3]
        rs.showSparklines = false
        rs.historyWindowSeconds = 240
        rs.compactGlyph = true
        rs.resetToDefaults()
        check("reset restores history window", rs.historyWindowSeconds == 60, "got \(rs.historyWindowSeconds)")
        check("reset restores standard glyph", rs.compactGlyph == false, "got \(rs.compactGlyph)")
        check("reset restores processCount", rs.processCount == 10)
        check("reset restores throughputUnit", rs.throughputUnit == .bytesPerSec)
        check("reset restores thresholds", rs.severityThresholds == .defaults)
        check("reset restores alertConfig", rs.alertConfig == .defaults)
        check("reset clears pins", rs.pinnedPids.isEmpty)
        check("reset restores sparklines toggle", rs.showSparklines)
        // a display toggle loads from its stored value
        let dt = freshStore("selftest.disp") { $0.set(false, forKey: "showSparklines") }
        check("display toggle loads stored false", dt.showSparklines == false)
    }

    print("Process power segment — per-process watts")
    do {
        // Sub-watt is the common case, so a column that printed "0.0 W" for
        // everything would rank rows the reader cannot tell apart.
        check("sub-watt reads in milliwatts",
              PanelRootView.formatWatts(0.112) == "112mW",
              "got \(PanelRootView.formatWatts(0.112))")
        check("a tiny draw is still distinguishable from zero",
              PanelRootView.formatWatts(0.002) != PanelRootView.formatWatts(0),
              "both render as \(PanelRootView.formatWatts(0))")
        check("a watt or more reads in watts",
              PanelRootView.formatWatts(3.5) == "3.50W",
              "got \(PanelRootView.formatWatts(3.5))")

        // Per-process network comes and goes with the system; its tab with it.
        check("the control offers five segments when per-process net is up",
              PanelRootView.pickerSorts(perProcessNet: true).count == 5,
              "got \(PanelRootView.pickerSorts(perProcessNet: true))")
        check("and four when it is not",
              PanelRootView.pickerSorts(perProcessNet: false).count == 4,
              "got \(PanelRootView.pickerSorts(perProcessNet: false))")
        check("PWR reaches the control in both cases",
              PanelRootView.pickerSorts(perProcessNet: true).contains(.pwr)
                  && PanelRootView.pickerSorts(perProcessNet: false).contains(.pwr))
        check("NET is the one that drops out, not PWR",
              !PanelRootView.pickerSorts(perProcessNet: false).contains(.net))

        // Watts must survive the raw path, the same wiring a revert to RSS
        // once broke silently for memory.
        let raw = ProcRaw(pid: 9, ppid: 0, name: "p", cpuTimeNs: 0,
                          residentBytes: 1, footprintBytes: 1, diskBytes: 0,
                          energyNanojoules: 0)
        check("ProcSample(raw:) carries watts through",
              ProcSample(raw: raw, cpu: 0, diskBps: 0, netBps: 0, watts: 0.25).watts == 0.25)
        check("watts defaults to zero rather than nil-ing the row",
              ProcSample(raw: raw, cpu: 0, diskBps: 0, netBps: 0).watts == 0)

        // Grouping and watts shipped in the same diff and cancelled each other:
        // the grouped row was rebuilt without watts, so the PWR column read
        // 0mW for every row and the pwr sort fell back to its tiebreaker.
        // Nothing crossed the two features until a reviewer's probe did.
        do {
            func proc(_ pid: Int32, _ ppid: Int32, _ name: String, _ w: Double) -> ProcSample {
                ProcSample(pid: pid, ppid: ppid, name: name, cpu: 0, memBytes: 0,
                           diskBps: 0, netBps: 0, watts: w)
            }
            let tree = [proc(10, 1, "app", 0.10), proc(11, 10, "app helper", 0.20),
                        proc(12, 11, "app renderer", 0.05)]
            let groups = ProcGroup.group(tree)
            // Summed doubles, so compare with a tolerance: 0.10 + 0.20 + 0.05
            // is 0.35000000000000003 and an exact test fails on a correct sum.
            check("a tree rolls its watts up like every other rate",
                  abs((groups.first?.watts ?? -1) - 0.35) < 1e-9,
                  "got \(groups.first?.watts ?? -1); a grouped PWR column would read 0mW")
            check("…and the roll-up is not just the root's own draw",
                  groups.first?.watts != 0.10)

            // The wiring, not the aggregate. The bug was in the row rebuild
            // while every ProcGroup aggregate was already correct, so a guard
            // pointed at ProcGroup stays green through it.
            let rows = PanelRootView.addUp(tree, by: .apps)
            check("the grouped ROW carries the tree's watts",
                  abs((rows.first?.watts ?? -1) - 0.35) < 1e-9,
                  "got \(rows.first?.watts ?? -1); this is the PWR column reading 0mW")
            check("grouping off leaves the rows alone",
                  PanelRootView.addUp(tree, by: .processes).count == 3)
        }

        check("every sort option has a short segment label",
              SettingsStore.ProcSort.allCases.allSatisfy { $0.segmentLabel.count <= 4 },
              "a long label will not fit 31 pt")
    }

    print("CPU severity — utilisation gates, run queue decides")
    do {
        func sev(_ util: Double, _ q: Double?) -> MetricSeverity {
            RateMath.cpuSeverity(utilisation: util, runQueuePerCore: q)
        }
        // The plan's own two cases, which motivated the whole change.
        check("94% busy with a queue of 2.1 on 18 cores stays calm",
              sev(0.94, 2.1 / 18) == .normal,
              "a machine doing exactly what it was asked must not read alarming")
        check("91% busy with a queue of 37 on 18 cores does not",
              sev(0.91, 37.0 / 18) == .critical,
              "got \(sev(0.91, 37.0 / 18))")

        // The gate is what fixes the decay. getloadavg still read 0.80x cores
        // a full minute after the load stopped; utilisation collapses in one
        // tick, so the colour clears with it.
        check("an idle machine is calm even while the 1-minute average is high",
              sev(0.04, 1.9) == .normal,
              "this is the steady-state amber the plan calls a bug")
        check("…and that is the gate doing it, not the queue",
              sev(0.99, 1.9) != .normal,
              "the same queue above the gate must still fire")

        check("no load reading makes no claim", sev(0.99, nil) == .normal,
              "falling back to utilisation here restores the trigger this replaces")
        check("utilisation alone never fires", sev(1.0, 0.1) == .normal,
              "a fully busy but unqueued machine is the case that must stay calm")
        check("queue crossing one core deep warns", sev(0.95, 1.2) == .warn)

        // The gate is the user's own cpuWarn. It went hardcoded at 0.85 for
        // one commit, which silently stopped a tuned threshold from applying
        // to anything the user could see.
        check("a lower gate lets an earlier queue fire",
              RateMath.cpuSeverity(utilisation: 0.6, runQueuePerCore: 1.5, gate: 0.5) == .warn,
              "a user who set the gate to 0.5 must see it honoured")
        check("…and the shipped gate would have stayed calm there",
              RateMath.cpuSeverity(utilisation: 0.6, runQueuePerCore: 1.5, gate: 0.85) == .normal,
              "the pair cannot detect a hardcoded gate if both gates agree")

        // The glyph must reach the same verdict as the panel. Memory had this
        // guard and CPU did not, so a mutation putting the glyph back on
        // utilisation passed silently.
        let cores = Double(ProcessInfo.processInfo.activeProcessorCount)
        func cpuSnap(loadOne: Double) -> MetricsSnapshot {
            var s = MetricsSnapshot.initial()
            s.cpu = .ok(CPUSample(overall: 0.95, perCore: []))
            s.loadAverage = LoadAverage(one: loadOne, five: loadOne, fifteen: loadOne,
                                        uptimeSeconds: 1)
            return s
        }
        let calmQueue = cpuSnap(loadOne: 0.2 * cores)
        let deepQueue = cpuSnap(loadOne: 3.0 * cores)
        let cpuGlyph = GlyphRenderer(cells: [.cpu])
        check("glyph CPU colour follows the queue, at an identical percentage",
              cpuGlyph.renderKey(snapshot: calmQueue) != cpuGlyph.renderKey(snapshot: deepQueue),
              "both keys are \(cpuGlyph.renderKey(snapshot: calmQueue)), so the glyph still decides on utilisation")
        func withoutSeverity(_ k: String) -> String {
            k.split(separator: "|").dropLast().joined(separator: "|")
        }
        check("…and the percent-driven half is identical in that pair",
              withoutSeverity(cpuGlyph.renderKey(snapshot: calmQueue))
                  == withoutSeverity(cpuGlyph.renderKey(snapshot: deepQueue)),
              "the fixture varies utilisation too, so it cannot detect a revert")
    }

    print("CPU expanded — per-core heatmap")
    do {
        // The topology is read, never assumed. A hardcoded P/E split would be
        // wrong on this machine, which reports "Super" and "Performance".
        let cl = PanelRootView.clusters
        check("the machine reports at least one performance cluster", !cl.isEmpty)
        let total = cl.reduce(0) { $0 + $1.cores }
        check("cluster core counts add up to the machine's cores",
              total == ProcessInfo.processInfo.activeProcessorCount,
              "clusters sum to \(total), machine has \(ProcessInfo.processInfo.activeProcessorCount)")
        check("every cluster carries a name from the hardware",
              cl.allSatisfy { !$0.name.isEmpty && !$0.name.hasPrefix("cluster ") },
              "got \(cl.map(\.name))")
        print("  clusters: \(cl.map { "\($0.name) x\($0.cores)" }.joined(separator: ", "))")

        // An idle core must still draw. A zero-opacity row and a core that is
        // missing from the map look identical, and only one of them is a bug.
        // Asserted on the opacity, not on the Color: orange-at-zero-opacity
        // and Color.clear are different values that render the same, so a
        // Color comparison passes no matter what the opacity is. That guard
        // was written first and survived a mutation that made every idle core
        // invisible.
        check("an idle core is still visible", DesignTokens.cpuHeatOpacity(0) >= 0.05,
              "got \(DesignTokens.cpuHeatOpacity(0)), an idle core would render as a gap")
        check("heat rises with load",
              DesignTokens.cpuHeatOpacity(0) < DesignTokens.cpuHeatOpacity(0.5)
                  && DesignTokens.cpuHeatOpacity(0.5) < DesignTokens.cpuHeatOpacity(1.0))
        check("a saturated core is near solid", DesignTokens.cpuHeatOpacity(1) >= 0.85,
              "got \(DesignTokens.cpuHeatOpacity(1))")
        check("out-of-range load clamps rather than over-saturating",
              DesignTokens.cpuHeatOpacity(2.0) == DesignTokens.cpuHeatOpacity(1.0))
        check("a negative load clamps to the idle end",
              DesignTokens.cpuHeatOpacity(-1) == DesignTokens.cpuHeatOpacity(0))
    }

    print("NET and DISK expanded — who is behind the number")
    do {
        func proc(_ name: String, net: Double, disk: Double) -> ProcSample {
            ProcSample(pid: 1, ppid: 0, name: name, cpu: 0, memBytes: 0,
                       diskBps: disk, netBps: net)
        }
        let list: Metric<[ProcSample]> = .ok([
            proc("quiet", net: 0, disk: 0),
            proc("small", net: 100, disk: 5),
            proc("big", net: 9_000, disk: 50),
            proc("mid", net: 500, disk: 900),
        ])
        let byNet = PanelRootView.topConsumers(list, by: { $0.netBps })
        check("busiest first", byNet.first?.name == "big", "got \(byNet.map(\.name))")
        check("a process doing nothing is not listed",
              !byNet.contains { $0.name == "quiet" },
              "an idle machine would list every process at 0")
        check("the limit is honoured",
              PanelRootView.topConsumers(list, by: { $0.netBps }, limit: 2).count == 2)
        check("net and disk rank independently",
              PanelRootView.topConsumers(list, by: { $0.diskBps }).first?.name == "mid",
              "got \(PanelRootView.topConsumers(list, by: { $0.diskBps }).map(\.name))")
        check("no processes yields no rows",
              PanelRootView.topConsumers(.measuring, by: { $0.netBps }).isEmpty)
        check("an empty list says idle, still measuring and unreadable apart",
              PanelRootView.emptyConsumers(.ok([])) == "no traffic"
              && PanelRootView.emptyConsumers(.measuring) == "measuring"
              && PanelRootView.emptyConsumers(.unavailable) == "not available"
              && PanelRootView.emptyConsumers(.ok([]), available: false) == "not available")

        // NET and DISK share a row but not a caret: one asks which process is
        // talking, the other which is reading.
        let suite = "selftest.netdisk.sections"
        let d = ScratchDefaults.make(suite)
        let st = SettingsStore(defaults: d)
        st.toggleSection(.net)
        check("expanding NET leaves DISK collapsed",
              st.expandedSections == [.net], "got \(st.expandedSections)")
    }

    print("SettingsStore — expanded metric sections")
    do {
        let suite = "selftest.expanded.rt"
        let d = ScratchDefaults.make(suite)
        let s = SettingsStore(defaults: d)
        check("every section starts collapsed", s.expandedSections.isEmpty,
              "collapsed is the state the panel ships in, so empty is correct")
        s.toggleSection(.mem)
        check("toggleSection expands", s.expandedSections == [.mem], "got \(s.expandedSections)")
        s.toggleSection(.cpu)
        s.toggleSection(.mem)
        check("toggleSection collapses on the second call",
              s.expandedSections == [.cpu], "got \(s.expandedSections)")
        let reloaded = SettingsStore(defaults: d)
        check("expansion round-trips through defaults",
              reloaded.expandedSections == [.cpu], "got \(reloaded.expandedSections)")
        // A section removed in a later build must not come back as a phantom.
        // The junk sits beside .mem, never beside .cpu: a first version of
        // this paired it with .cpu, and a mutation that defaulted junk to .cpu
        // produced the same set, so the guard could not fail.
        d.set(["mem", "notASection"], forKey: "expandedSections")
        let withJunk = SettingsStore(defaults: d)
        check("an unknown stored section is dropped, not defaulted",
              withJunk.expandedSections == [.mem], "got \(withJunk.expandedSections)")
        d.set(["notASection"], forKey: "expandedSections")
        check("junk alone leaves everything collapsed",
              SettingsStore(defaults: d).expandedSections.isEmpty,
              "got \(SettingsStore(defaults: d).expandedSections)")
        withJunk.resetToDefaults()
        check("reset collapses everything", withJunk.expandedSections.isEmpty,
              "got \(withJunk.expandedSections)")
        withJunk.expandedSections = [.mem]
        withJunk.listView = .sensors
        let atFirst = withJunk.openSections
        withJunk.toggleSection(.cpu)
        let there = withJunk.openSections
        withJunk.listView = .processes
        check("Sensors opens with its room to itself, and leaves the other tabs as they were", atFirst.isEmpty && there == [.cpu] && withJunk.openSections == [.mem] && SettingsStore(defaults: d).sensorSections == [.cpu], "\(atFirst) \(there) \(withJunk.openSections)")
    }

    print("SettingsStore — pinned pids (8.1)")
    do {
        let suite = "selftest.pins.rt"
        let d = ScratchDefaults.make(suite)
        let s = SettingsStore(defaults: d)
        check("pins start empty", s.pinnedPids.isEmpty)
        s.togglePin(42); s.togglePin(7)
        check("togglePin inserts", s.pinnedPids == [42, 7], "got \(s.pinnedPids)")
        s.togglePin(42)
        check("togglePin removes on second call", s.pinnedPids == [7], "got \(s.pinnedPids)")
        let s2 = SettingsStore(defaults: d)   // reload
        check("pins round-trip through defaults (Int32↔Int)",
              s2.pinnedPids == [7], "got \(s2.pinnedPids)")
    }

    print("GlyphRenderer — battery cell dispatch (7.4)")
    do {
        let r = GlyphRenderer(cells: [.battery])
        var snap = MetricsSnapshot.initial()
        snap.battery = BatterySample(percent: 15, charging: false, charged: false,
                                     onAC: false, minutesRemaining: nil)
        check("battery a11y reflects percent",
              r.accessibilityValue(snapshot: snap) == "Battery 15%",
              "got \(r.accessibilityValue(snapshot: snap))")
        check("battery renderKey encodes a discharging low charge",
              r.renderKey(snapshot: snap).contains("b15"),
              "got \(r.renderKey(snapshot: snap))")
        snap.battery = BatterySample(percent: 80, charging: true, charged: false,
                                     onAC: true, minutesRemaining: 30)
        check("battery a11y shows charging",
              r.accessibilityValue(snapshot: snap).contains("charging"),
              "got \(r.accessibilityValue(snapshot: snap))")
        check("battery renderKey distinguishes charging state",
              r.renderKey(snapshot: snap).contains("b80c"),
              "got \(r.renderKey(snapshot: snap))")
        snap.battery = nil
        check("no battery → a11y says unavailable",
              r.accessibilityValue(snapshot: snap) == "Battery unavailable",
              "got \(r.accessibilityValue(snapshot: snap))")
    }

    do {
        let r = GlyphRenderer(cells: [.cpu, .mem, .net, .disk, .battery])
        var snap = MetricsSnapshot.initial()
        snap.battery = BatterySample(percent: 80, charging: true, charged: false,
                                     onAC: true, minutesRemaining: 30)
        let tip = r.tooltipValue(snapshot: snap)
        check("tooltip stays short and leaves out net and disk speeds",
              tip.count <= 60 && !tip.contains("Network") && !tip.contains("Disk"),
              "got \(tip)")
        check("tooltip keeps battery percent without the long a11y words",
              tip.contains("Battery 80%") && !tip.contains("charging"),
              "got \(tip)")
    }

    print("System facts samplers (7.1 / 7.2)")
    if let ds = DiskSpaceSampler().read() {
        check("disk space: total > 0", ds.totalBytes > 0)
        check("disk space: free <= total", ds.freeBytes <= ds.totalBytes,
              "free \(ds.freeBytes) total \(ds.totalBytes)")
    } else {
        check("disk space sampler returns a value for /", false, "got nil")
    }
    if let la = LoadSampler().read() {
        check("load averages non-negative",
              la.one >= 0 && la.five >= 0 && la.fifteen >= 0, "got \(la)")
        check("uptime is positive", la.uptimeSeconds > 0, "got \(la.uptimeSeconds)")
    } else {
        check("load sampler returns a value", false, "got nil")
    }

    print("GlyphRenderer — compact density (compact-glyph)")
    do {
        let snap = MetricsSnapshot.initial()
        let std = GlyphRenderer(cells: [.cpu, .mem], density: .standard)
        let cmp = GlyphRenderer(cells: [.cpu, .mem], density: .compact)
        let stdW = std.render(snapshot: snap).size.width
        let cmpW = cmp.render(snapshot: snap).size.width
        check("compact glyph is narrower than standard", cmpW < stdW, "compact \(cmpW) standard \(stdW)")
        check("compact glyph is shorter than standard",
              cmp.render(snapshot: snap).size.height < std.render(snapshot: snap).size.height,
              "compact \(cmp.render(snapshot: snap).size.height)")
    }
    let cg = freshStore("selftest.compact") { $0.set(true, forKey: "compactGlyph") }
    check("compact glyph loads stored value", cg.compactGlyph == true, "got \(cg.compactGlyph)")

    print("RingBuffer — adjustable window (9.3)")
    do {
        var rb = RingBuffer(windowSeconds: 60)
        for t in stride(from: 0.0, through: 100.0, by: 10.0) {
            rb.append(HistoryPoint(timestamp: t, value: 0.5))
        }
        // At now=100 with a 60 s window, points ≥40 survive: 40…100 = 7.
        check("60 s window keeps the last 60 s", rb.count == 7, "got \(rb.count)")
        rb.setWindow(30, now: 100)   // cutoff 70 → 70,80,90,100
        check("narrowing trims the stale head", rb.count == 4, "got \(rb.count)")
        rb.setWindow(200, now: 100)  // can't recover dropped points
        check("widening keeps current points (no recovery)", rb.count == 4, "got \(rb.count)")
        // A fresh point now lands within the wider window.
        rb.append(HistoryPoint(timestamp: 110, value: 0.5))
        check("wider window retains a new point", rb.count == 5, "got \(rb.count)")
    }
    let hw = freshStore("selftest.histwin") { $0.set(Double(180), forKey: "historyWindowSeconds") }
    check("history window loads stored value", hw.historyWindowSeconds == 180, "got \(hw.historyWindowSeconds)")

    print("Network per-interface split (7.3)")
    if let nc = try? NetworkSampler().read() {
        let carriers = nc.perInterface.filter { !InterfaceNames.ridesOnAnother($0.key) }
        let sumIn  = carriers.values.reduce(UInt64(0)) { $0 &+ $1.inBytes }
        let sumOut = carriers.values.reduce(UInt64(0)) { $0 &+ $1.outBytes }
        // The split is a subset of the aggregate (a name lookup can drop one),
        // so it must never exceed it.
        check("per-interface in-bytes sum ≤ aggregate", sumIn <= nc.inBytes, "sum \(sumIn) agg \(nc.inBytes)")
        check("per-interface out-bytes sum ≤ aggregate", sumOut <= nc.outBytes, "sum \(sumOut) agg \(nc.outBytes)")
        check("at least one named interface", !nc.perInterface.isEmpty)
        check("the names are the system's own", nc.perInterface.keys.allSatisfy { if_nametoindex($0) != 0 },
              nc.perInterface.keys.sorted().joined(separator: " "))
    } else {
        check("NetworkSampler reads", false, "threw")
    }
    do {
        let prev = NetCounters(inBytes: 0, outBytes: 0, ifaceSet: ["if1", "if2"], perInterface: [
            "en0":   NetIfaceBytes(inBytes: 0,    outBytes: 0),
            "utun0": NetIfaceBytes(inBytes: 1000, outBytes: 1000),
        ])
        let now = NetCounters(inBytes: 0, outBytes: 0, ifaceSet: ["if1", "if2"], perInterface: [
            "en0":   NetIfaceBytes(inBytes: 1_048_576, outBytes: 0),
            "utun0": NetIfaceBytes(inBytes: 1000, outBytes: 1000),   // unchanged → idle
        ])
        let rates = SamplingCoordinator.perInterfaceRates(prev: prev, now: now, elapsed: 1.0)
        check("per-interface rate computes en0 download",
              rates.contains { $0.name == "en0" && abs($0.inPerSec - 1_048_576) < 1 },
              "got \(rates)")
        check("idle interface is dropped from the split",
              !rates.contains { $0.name == "utun0" }, "got \(rates)")
        let first = SamplingCoordinator.perInterfaceRates(prev: now, now: now, elapsed: 1)
        check("a network in use has its line before its first rate", first.map(\.name) == ["en0"] && first.first?.inPerSec == 0, "got \(first)")
        check("Mine says nothing of agents' jobs until it has read them", MainActor.assumeIsolated { MineModel().jobs(from: .measuring, generation: 0) == nil })
    }

    MainActor.assumeIsolated {
        let store = MetricsStore(), sampler = SamplingCoordinator(store: store, idleCadenceSeconds: 1), end = Date().addingTimeInterval(5)
        sampler.startIdleTier()
        while Date() < end, store.snapshot.diskSpace == nil || store.snapshot.perInterfaceNet.isEmpty { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        check("a closed panel already has its storage and its networks", store.snapshot.diskSpace != nil && !store.snapshot.perInterfaceNet.isEmpty)
        sampler.suspendForDisplaySleep()
    }

    print("FrequencyMonitor — DVFS tables validated vs powermetrics (10.1)")
    // Pure helpers first (deterministic).
    let ambiguous = FrequencyMonitor.uniqueByCount([[1000, 2000, 3000, 4000],
                                                    [1100, 2100, 3100, 4100]])  // same count, differ
    check("uniqueByCount drops an ambiguous state count", ambiguous[4] == nil, "got \(ambiguous)")
    let identical = FrequencyMonitor.uniqueByCount([[1344, 1644, 1992, 2304],
                                                    [1344, 1644, 1992, 2304]])  // identical dup
    check("uniqueByCount keeps an identical-duplicate count", identical[4] != nil)
    check("decodeTable rejects a decreasing/out-of-range blob",
          FrequencyMonitor.decodeTable(Data([1, 0, 0, 0, 0, 0, 0, 0]) +
                                       Data(repeating: 0, count: 24)) == nil)
    // Live parse: the tables must reproduce this machine's powermetrics curves —
    // P-cluster 15 states 1344…4380, S-cluster 20 states 1308…4608. (Skips
    // cleanly on a chip where these specific clusters aren't present.)
    let tables = FrequencyMonitor.cpuFrequencyTables()
    if let p = tables.first(where: { $0.count == 15 }) {
        check("P-cluster DVFS table matches powermetrics (1344…4380)",
              abs(p.first! - 1344) < 1 && abs(p.last! - 4380) < 1, "got \(p.first ?? 0)…\(p.last ?? 0)")
    } else { print("  (no 15-state table — not this machine's P-cluster layout)") }
    if let s = tables.first(where: { $0.count == 20 }) {
        check("S-cluster DVFS table matches powermetrics (1308…4608)",
              abs(s.first! - 1308) < 1 && abs(s.last! - 4608) < 1, "got \(s.first ?? 0)…\(s.last ?? 0)")
    } else { print("  (no 20-state table — not this machine's S-cluster layout)") }
    // Live read: any reported cluster frequency must sit in CPU range.
    let fm = FrequencyMonitor()
    if fm.isAvailable {
        _ = fm.read()                                   // baseline
        Thread.sleep(forTimeInterval: 0.3)
        if let freqs = fm.read() {
            check("live cluster frequencies are in 200…6000 MHz",
                  freqs.allSatisfy { $0.mhz >= 200 && $0.mhz <= 6000 }, "got \(freqs)")
        } else { print("  (live read nil — clusters idle in window; not a failure)") }
    } else { print("  (FrequencyMonitor unavailable here — skipping live read)") }

    // ---- Per-metric sample clock (docs/12-parity-baseline.md #6) ----------
    // The reopen spike: NET/DISK counters go stale while the panel is closed,
    // but the shared tick clock keeps advancing, so their bytes-since-close
    // got divided by one tick. Measured 10741 MB/s disk against a true 0.5.
    print("SampleClock — a metric's rate divides by ITS own interval")
    do {
        let gm = 2.0
        var c = RateMath.SampleClock()
        check("first read has no baseline", !c.hasBaseline)
        check("first read is a gap", c.evaluate(now: 100, cadence: 1, gapMultiplier: gm).isGap)

        c.stamp(now: 100, cadence: 1)
        check("baseline recorded", c.hasBaseline)
        let steady = c.evaluate(now: 101, cadence: 1, gapMultiplier: gm)
        check("steady 1 s tick is not a gap", !steady.isGap)
        check("…and reports its own elapsed", abs(steady.elapsed - 1.0) < 0.001,
              "got \(steady.elapsed)")

        // The reopen case. The panel closed at t=100 and reopened at t=400.
        // Five minutes of bytes must never be divided by one tick.
        let reopen = c.evaluate(now: 400, cadence: 1, gapMultiplier: gm)
        check("300 s since this metric was last read IS a gap", reopen.isGap,
              "elapsed \(reopen.elapsed)")
        check("…and elapsed is the real 300 s, not one tick",
              abs(reopen.elapsed - 300.0) < 0.001, "got \(reopen.elapsed)")

        // A cadence change must not misread a healthy old-cadence interval
        // as a gap — the FB-2/FB-4 case, now per metric.
        var d = RateMath.SampleClock()
        d.stamp(now: 0, cadence: 5)
        check("5 s interval judged against the cadence it accrued under",
              !d.evaluate(now: 5, cadence: 1, gapMultiplier: gm).isGap)

        var e = RateMath.SampleClock()
        e.stamp(now: 0, cadence: 1)
        e.reset()
        check("reset drops the baseline", !e.hasBaseline)
        check("…so the next read only re-baselines",
              e.evaluate(now: 1, cadence: 1, gapMultiplier: gm).isGap)

        // Time going backwards (clock step) must not produce a rate.
        var f = RateMath.SampleClock()
        f.stamp(now: 500, cadence: 1)
        check("non-advancing clock is a gap, never a negative elapsed",
              f.evaluate(now: 499, cadence: 1, gapMultiplier: gm).isGap)
    }

    // ---- Process tree roll-up (docs/12-parity-baseline.md #12) ------------
    print("Process grouping — a tree reads as one consumer")
    do {
        func p(_ pid: Int32, _ ppid: Int32, _ name: String, _ mem: UInt64,
               _ cpu: Double = 0) -> ProcSample {
            ProcSample(pid: pid, ppid: ppid, name: name, cpu: cpu,
                       memBytes: mem, diskBps: 0, netBps: 0)
        }
        // The shape that motivated this: one browser, three helpers, each
        // helper smaller than an unrelated process that should not outrank
        // the tree.
        let chrome = [p(100, 1, "Google Chrome", 500 << 20, 0.1),
                      p(101, 100, "Chrome Helper", 240 << 20, 0.2),
                      p(102, 100, "Chrome Helper", 240 << 20, 0.2),
                      p(103, 101, "Chrome Renderer", 240 << 20, 0.1)]
        let other = [p(200, 1, "qbittorrent", 600 << 20, 0.05)]
        let groups = ProcGroup.group(chrome + other)

        check("one group per tree", groups.count == 2, "got \(groups.count)")
        if let g = groups.first(where: { $0.name == "Google Chrome" }),
           let q = groups.first(where: { $0.name == "qbittorrent" }) {
            check("a grandchild rolls up to the root", g.count == 4, "got \(g.count)")
            check("group memory is the sum", g.memBytes == UInt64(1220) << 20,
                  "got \(g.memBytes >> 20) MB")
            check("group cpu is the sum", abs(g.cpu - 0.6) < 0.0001, "got \(g.cpu)")
            check("the tree outranks a bigger single process", g.memBytes > q.memBytes,
                  "\(g.memBytes >> 20) vs \(q.memBytes >> 20) MB")
            check("largest child first", g.members.first?.pid == 100)
        } else {
            check("both expected groups exist", false)
        }

        // A process whose parent the sampler cannot see is its own root. This
        // is the common case, not an edge one: 321 of 941 pids are invisible.
        let orphan = ProcGroup.group([p(300, 999, "node", 100 << 20)])
        check("invisible parent means the process is its own root",
              orphan.count == 1 && orphan[0].root.pid == 300)

        // Roots stop below launchd rather than collapsing the machine into
        // one group. launchd MUST be in the fixture: without it the walk
        // stops because byPid[1] is missing, not because pid 1 is excluded,
        // and the assertion passes while testing nothing. Mutating the bound
        // from `parent > 1` to `parent > 0` left the old fixture green.
        let withLaunchd = ProcGroup.group([p(1, 0, "launchd", 1),
                                           p(10, 1, "a", 2), p(20, 1, "b", 3)])
        check("launchd is present in the fixture, so the bound is what stops the walk",
              withLaunchd.contains { $0.root.pid == 1 })
        check("pid 1 does not absorb its children",
              withLaunchd.count == 3, "got \(withLaunchd.count) groups")
        check("a child of launchd is its own root",
              withLaunchd.first { $0.root.pid == 10 }?.count == 1)
        check("launchd's own group holds only launchd",
              withLaunchd.first { $0.root.pid == 1 }?.count == 1)

        // A parent cycle must terminate rather than hang the open tier.
        let cycle = ProcGroup.group([p(50, 51, "x", 1), p(51, 50, "y", 1)])
        check("a ppid cycle terminates and keeps both processes",
              cycle.reduce(0) { $0 + $1.count } == 2,
              "got \(cycle.reduce(0) { $0 + $1.count })")
        check("self-parenting terminates",
              ProcGroup.group([p(60, 60, "z", 1)]).count == 1)
        check("empty input yields no groups", ProcGroup.group([]).isEmpty)

        // Live: a process that burns a known amount of CPU must be seen to
        // have burned that much. Guards the unit of the kernel's counter,
        // which is mach ticks and not nanoseconds on Apple Silicon.
        do {
            let me = getpid()
            func ownCpuNs() -> UInt64? {
                (try? ProcessSampler().read())?.first { $0.pid == me }?.cpuTimeNs
            }
            func clockNs() -> UInt64 { clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) }
            // Walking 1,500 processes to find this one costs CPU of its own, so
            // the reading must fall between the burn alone and the burn with
            // both walks.
            let outerStart = clockNs()
            if let before = ownCpuNs() {
                let clockBefore = clockNs()
                let until = monoSeconds() + 0.4
                var spin: UInt64 = 0
                while monoSeconds() < until { spin &+= 1 }
                let burned = Double(clockNs() - clockBefore)
                let seen = Double((ownCpuNs() ?? before) - before)
                let atMost = Double(clockNs() - outerStart)
                check("per-process CPU time is in real nanoseconds",
                      seen > burned * 0.8 && seen < atMost * 1.1,
                      "sampler saw \(Int(seen / 1e6)) ms, between \(Int(burned / 1e6)) and \(Int(atMost / 1e6)) expected")
            }
        }

        // Two readings close together must differ: a stale copy looks like 0% CPU.
        do {
            let sampler = CPUSampler()
            var same = 0, before = try? sampler.read().overall
            for _ in 0..<8 {
                Thread.sleep(forTimeInterval: 0.06)
                let now = try? sampler.read().overall
                if now == before { same += 1 }
                before = now
            }
            check("CPU readings 60 ms apart are never the same copy", same == 0 && before != nil, "\(same) of 8 repeated")
        }

        // The history's cheaper reading must agree with the panel's.
        if let full = try? ProcessSampler().read(), let quick = try? ProcessSampler().readUsage() {
            let byPid = Dictionary(quick.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
            let pairs = full.compactMap { f in byPid[f.pid].map { (f, $0) } }.filter { $0.0.cpuTimeNs > 10_000_000_000 }
            let far = pairs.filter { $0.0.name != $0.1.name || $0.1.cpuTimeNs < $0.0.cpuTimeNs / 100 * 98 }
            check("a process that has ended is not counted", quick.allSatisfy { !$0.name.isEmpty })
            check("both ways of reading a process agree", pairs.count > 5 && far.count * 20 <= pairs.count,
                  "\(far.count) of \(pairs.count) differ, such as \(far.first?.0.name ?? "")")
        }

        // System processes come from ps. The parser is fed the shapes ps
        // really prints, including a name with spaces and a junk line.
        do {
            let text = """
                1     0 464:21.60  25792 launchd
              428     1 6304:26.05 337440 WindowServer
              900     1   0:01.35   6096 Google Chrome Helper
              933     1 292:29.93 118768 sys-monitor
             5763   960   0:00.00      0 <defunct>
            not a process line
            """
            let rows = RestrictedProcessReader.parse(text, excluding: [933])
            check("ps rows parse, minus the known pid, the ended process and the junk line",
                  rows.map { $0.pid } == [1, 428, 900], "got \(rows.map { $0.pid })")
            check("a name with spaces survives whole",
                  rows.last?.name == "Google Chrome Helper", rows.last?.name ?? "nil")
            check("ps CPU time becomes nanoseconds",
                  rows.first?.cpuTimeNs == 27_861_600_000_000,
                  "\(rows.first?.cpuTimeNs ?? 0)")
            check("ps memory is kilobytes, stored as bytes",
                  rows.first?.residentBytes == 25792 * 1024)
            check("a ps row is marked as a system process",
                  rows.allSatisfy { $0.isRestricted })
            check("hours and days in a CPU time are honoured",
                  RestrictedProcessReader.cpuTimeNs("1-01:01:01.50") == 90_061_500_000_000
                  && RestrictedProcessReader.cpuTimeNs("1:02:03") == 3_723_000_000_000)
            check("a malformed CPU time is refused, not read as zero",
                  RestrictedProcessReader.cpuTimeNs("abc") == nil)

            // Footprints for system processes come from top.
            let topText = """
            Processes: 1062 total, 2 running
            PhysMem: 39G used (5697M wired, 891M compressor), 24G unused.

            PID    MEM
            428    1336M+
            1      25M
            900    8096K-
            77     2G
            """
            let mem = RestrictedProcessReader.parseTopMemory(topText)
            let expectedMem: [Int32: UInt64] = [428: 1_400_897_536, 1: 26_214_400,
                                                900: 8_290_304, 77: 2_147_483_648]
            check("top memory parses in K, M and G, ignoring the sign and the summary",
                  mem == expectedMem, "\(mem)")
            let withFoot = RestrictedProcessReader.parse(text, excluding: [933], footprints: mem)
            check("a system process shows its footprint when top supplied one",
                  withFoot.first { $0.pid == 428 }?.displayMemoryBytes == 1336 * 1_048_576)
            check("…and falls back to resident size when it did not",
                  rows.first { $0.pid == 428 }?.displayMemoryBytes == 337440 * 1024)
            let liveFoot = SystemFootprintReader.read()
            check("top reports a footprint for WindowServer-class processes live",
                  (liveFoot[1] ?? 0) > 0 && liveFoot.count > 100,
                  "\(liveFoot.count) pids, launchd \(liveFoot[1] ?? 0) bytes")

            // Live: ps must supply processes the kernel refuses us directly.
            let own = Set(((try? ProcessSampler().read()) ?? []).map { $0.pid })
            let system = RestrictedProcessReader().read(excluding: own)
            check("ps supplies system processes the app cannot read itself",
                  system.contains { $0.pid == 1 && $0.name == "launchd" },
                  "\(system.count) system processes")
            check("no process is listed twice",
                  own.isDisjoint(with: Set(system.map { $0.pid })))
            print("  \(own.count) readable directly, \(system.count) more through ps")
        }

        // Folder sizes come from du. Measure a folder of known size.
        do {
            check("du output parses as kilobytes",
                  DiskUsageScanner.parse("2048\t/Users/x/Library\n") == 2048 * 1024)
            check("junk du output is refused", DiskUsageScanner.parse("du: no such file") == nil)
            let dir = FileManager.default.temporaryDirectory
                .appendingPathComponent("sysmon-du-\(getpid())")
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let payload = Data(count: 4 * 1024 * 1024)
            try? payload.write(to: dir.appendingPathComponent("blob"))
            let measured = DiskUsageScanner.measure(dir, holder: RunningProcess()) ?? 0
            try? FileManager.default.removeItem(at: dir)
            check("a folder holding 4 MB measures as about 4 MB",
                  measured >= 4 * 1024 * 1024 && measured < 5 * 1024 * 1024,
                  "\(measured) bytes")
            let home = FileManager.default.homeDirectoryForCurrentUser
            check("the home directory has folders to measure",
                  !DiskUsageScanner.topLevelFolders(of: home).isEmpty)
        }

        // Live: grouping must not lose or duplicate a process.
        if let raws = try? ProcessSampler().read(), !raws.isEmpty {
            let live = raws.map { ProcSample(raw: $0, cpu: 0, diskBps: 0, netBps: 0) }
            let lg = ProcGroup.group(live)
            let total = lg.reduce(0) { $0 + $1.count }
            check("grouping is lossless across the live process table",
                  total == live.count, "\(total) of \(live.count)")
            let withParents = live.filter { $0.ppid > 1 }.count
            check("the live table actually has trees to roll up",
                  withParents > 0, "\(withParents) processes have a visible parent")
            if let big = lg.max(by: { $0.memBytes < $1.memBytes }) {
                print("  largest live tree: \(big.name) \(big.memBytes >> 20) MB across \(big.count)")
            }
        }
    }

    // ---- Glyph fits a notched menu bar (docs/12-parity-baseline.md #9) ----
    print("Glyph width against a notched laptop's status-item strip")
    do {
        // Measured on the 14" built-in: auxiliaryTopRightArea is 664 pt, and
        // ~15 other menu-bar apps share it. A third of the strip is already
        // generous for one monitor.
        let strip: CGFloat = 664
        let budget = strip / 3
        let snap = MetricsSnapshot.initial()

        func width(_ cells: [BarCell], _ d: GlyphDensity) -> CGFloat {
            GlyphRenderer(cells: cells, activityArrows: true,
                          throughputUnit: .bytesPerSec, thresholds: .defaults,
                          density: d).totalWidth(snapshot: snap)
        }

        let narrow = width(SettingsStore.defaultNarrowBarCells, .compact)
        check("narrow profile fits a third of the strip",
              narrow <= budget,
              String(format: "%.0f pt of a %.0f pt budget", narrow, budget))
        print(String(format: "  narrow profile %.0f pt = %.0f%% of the 664 pt strip",
                     narrow, narrow / strip * 100))

        // The configuration that prompted this: four cells at standard
        // density. It must still be MEASURED as too wide, otherwise the
        // budget above is meaningless and would pass anything.
        let full = width([.cpu, .mem, .net, .disk], .standard)
        check("the four-cell standard glyph really is too wide for the strip",
              full > budget,
              String(format: "%.0f pt", full))
        print(String(format: "  four-cell standard %.0f pt = %.0f%% of the strip",
                     full, full / strip * 100))
        check("narrow profile is materially narrower than the full one",
              narrow < full / 2, String(format: "%.0f vs %.0f", narrow, full))

        // Padding must not creep back: it is charged on top of the padding
        // NSStatusBarButton already applies.
        check("compact padding stays lean",
              GlyphDensity.compact.leftPad + GlyphDensity.compact.rightPad <= 8,
              "got \(GlyphDensity.compact.leftPad + GlyphDensity.compact.rightPad)")

        // Width stability is the property the reserved columns exist for and
        // the one most at risk from narrowing. A status item that changes
        // width shifts every neighbour on every tick.
        //
        // The first version of this varied only NET and DISK, so it passed
        // while the compute cells grew 7 pt at 100% — the reserved width was
        // "00%", not "100%". Vary EVERY cell across its full range, and walk
        // the percentages rather than sampling two of them.
        func loaded(_ frac: Double, _ inBps: Double, _ outBps: Double) -> MetricsSnapshot {
            var s = MetricsSnapshot.initial()
            s.cpu = .ok(CPUSample(overall: frac, perCore: []))
            s.memory = .ok(MemorySample(usedBytes: UInt64(frac * 64_000_000_000),
                                        totalBytes: 64_000_000_000,
                                        swapUsedBytes: 0, pressure: .normal,
                                        severity: .normal, reclaim: nil,
                                       pools: MemoryPools(appBytes: 0, wiredBytes: 0, compressedBytes: 0, cachedFilesBytes: 0, freeBytes: 0)))
            s.net = .ok(Throughput(inPerSec: inBps, outPerSec: outBps))
            s.disk = .ok(Throughput(inPerSec: outBps, outPerSec: inBps))
            return s
        }
        for cells in [[BarCell.cpu, .mem], [.cpu, .mem, .net, .disk], [.cpu, .mem, .net, .disk, .battery]] {
            for density in [GlyphDensity.standard, .compact] {
                let r = GlyphRenderer(cells: cells, activityArrows: true,
                                      throughputUnit: .bytesPerSec,
                                      thresholds: .defaults, density: density)
                let reference = r.totalWidth(snapshot: loaded(0, 0, 0))
                var widest = reference
                var culprit = "none"
                // Every whole percent, plus throughput spanning bytes to GB.
                for pct in 0...100 {
                    let f = Double(pct) / 100.0
                    for bps in [0.0, 1, 999, 1024, 1_048_576, 999_000_000, 9_999_999_999] {
                        let w = r.totalWidth(snapshot: loaded(f, bps, bps / 3))
                        if w > widest { widest = w; culprit = "\(pct)% at \(Int(bps)) B/s" }
                    }
                }
                check("width is constant across every load and rate (\(cells.count) cells, \(density.valuePt == 11 ? "standard" : "compact"))",
                      widest == reference,
                      String(format: "grew %.0f -> %.0f pt at %@", reference, widest, culprit))
            }
        }
        // The specific regression: a cell at 100% must not be wider than one
        // at 0%, which is what "00%" as the reserved string got wrong.
        let pctRenderer = GlyphRenderer(cells: [.cpu, .mem], activityArrows: true,
                                        throughputUnit: .bytesPerSec, thresholds: .defaults,
                                        density: .standard)
        check("100% is not wider than 0% (reserved string is \"100%\", not \"00%\")",
              pctRenderer.totalWidth(snapshot: loaded(1.0, 0, 0))
                == pctRenderer.totalWidth(snapshot: loaded(0.0, 0, 0)),
              String(format: "%.0f vs %.0f",
                     pctRenderer.totalWidth(snapshot: loaded(1.0, 0, 0)),
                     pctRenderer.totalWidth(snapshot: loaded(0.0, 0, 0))))
    }

    print("Menu-bar room classification")
    do {
        // No screen: the safe default is roomy, because shrinking a glyph
        // nobody asked to shrink is the worse error.
        check("nil screen classifies as roomy", !MenuBarRoom.classify(nil).isNarrow)

        // screenFor falls back when window.screen is nil. Confirmed in the
        // running app that it is normally set, but a status-item window that
        // has not been laid out reports nil, so the fallbacks must hold.
        check("no window at all still yields a screen",
              MenuBarRoom.screenFor(window: nil) != nil || NSScreen.screens.isEmpty)
        if let first = NSScreen.screens.first {
            let w = NSWindow(contentRect: NSRect(x: first.frame.midX, y: first.frame.midY,
                                                 width: 20, height: 20),
                             styleMask: [.borderless], backing: .buffered, defer: true)
            let resolved = MenuBarRoom.screenFor(window: w)
            check("a window's midpoint picks the screen containing it",
                  resolved?.localizedName == first.localizedName,
                  "got \(resolved?.localizedName ?? "nil"), wanted \(first.localizedName)")
        }
        for s in NSScreen.screens {
            let r = MenuBarRoom.classify(s)
            let notched = s.safeAreaInsets.top > 0
            check("\(s.localizedName) classified by its notch, not its size",
                  r.isNarrow == notched,
                  "insets.top \(s.safeAreaInsets.top), narrow \(r.isNarrow)")
            print(String(format: "  %@: %@ %.0f pt", s.localizedName,
                         r.isNarrow ? "narrow" : "roomy", r.statusItemWidth))
        }
    }

    print("Self memory footprint metric (perf finding #3)")
    let fp = currentProcessFootprintBytes()
    print("  self phys_footprint = \(fp / 1_048_576) MB (Activity Monitor 'Memory'; cf. RSS, which is larger)")
    check("self footprint readable + sane (1 MB … 4 GB)",
          fp > 1_048_576 && fp < 4_294_967_296, "got \(fp) bytes")

    // ---- Memory severity fires on reclaim, not on percent used -------------
    // The trigger these pin: 71% while thrashing must not read calm, and 90%
    // with no reclaim must not read alarming. RateMath says where the two
    // limits come from.
    print("Memory severity — reclaim evidence, not percent used")
    do {
        func sev(_ pressure: MemoryPressure, stall: Double, evict: Double = 0) -> MetricSeverity {
            RateMath.memorySeverity(
                pressure: pressure,
                reclaim: ReclaimRate(stallPagesPerSec: stall, evictPagesPerSec: evict))
        }

        check("first sample has no rate, so the kernel alone decides",
              RateMath.memorySeverity(pressure: .normal, reclaim: nil) == .normal)
        check("a quiet machine is calm", sev(.normal, stall: 0) == .normal)
        check("the fault-back of ordinary heavy work is calm", sev(.normal, stall: 500) == .normal)
        check("sustained fault-back warns while the kernel is still normal",
              sev(.normal, stall: 4_000) == .warn,
              "this is the 71%-while-thrashing case the old percent trigger read as calm")
        check("heavy fault-back is critical", sev(.normal, stall: 50_000) == .critical)

        // The kernel level is a floor. Both directions, because a one-way
        // guard passes while the other direction is broken.
        check("kernel warn raises a quiet reading", sev(.warn, stall: 0) == .warn)
        check("kernel critical raises a quiet reading", sev(.critical, stall: 0) == .critical)
        check("a quiet kernel cannot lower a bad rate", sev(.normal, stall: 50_000) == .critical)
        check("kernel warn cannot lower a critical rate", sev(.warn, stall: 50_000) == .critical)

        // Eviction is the OS working as designed; only fault-back costs time.
        check("eviction alone never raises severity",
              sev(.normal, stall: 0, evict: 100_000) == .normal,
              "compressions without decompressions is the compressor doing its job")

        // The whole point: severity must not track the fraction.
        let page: UInt64 = 16384
        func sample(usedPages: UInt64, stall: Double) -> MemorySample {
            let raw = MemoryRaw(
                activeBytes: 0, wiredBytes: 0, compressedBytes: 0,
                freeBytes: 0, inactiveBytes: 0,
                internalBytes: usedPages * page, externalBytes: 0, purgeableBytes: 0,
                speculativeBytes: 0, physicalTotalBytes: 100 * page, swapUsedBytes: 0,
                compressions: 0, decompressions: 0, swapins: 0, swapouts: 0)
            return raw.toSample(
                pressure: .normal,
                reclaim: ReclaimRate(stallPagesPerSec: stall, evictPagesPerSec: 0))
        }
        let thrashingAt71 = sample(usedPages: 71, stall: 4_000)
        let calmAt90 = sample(usedPages: 90, stall: 0)
        check("71% while thrashing is not calm", thrashingAt71.severity == .warn,
              "got \(thrashingAt71.severity)")
        check("90% with no reclaim is calm", calmAt90.severity == .normal,
              "got \(calmAt90.severity)")
        check("…and the fraction really is the wrong way round in that pair",
              Double(thrashingAt71.usedBytes) < Double(calmAt90.usedBytes),
              "the fixture cannot detect a percent-driven revert")
        check("toSample carries severity through, not a hardcoded normal",
              sample(usedPages: 10, stall: 50_000).severity == .critical)
        check("reclaim rate survives onto the sample",
              thrashingAt71.reclaim?.stallPagesPerSec == 4_000)

        // The glyph is the always-visible light, so it must key on the same
        // evidence as the panel. It recomputed severity from percent used
        // until 2026-09-06, which left the menu bar carrying the bug the
        // panel had just been fixed for.
        func snapWithMemory(_ s: MemorySample) -> MetricsSnapshot {
            var snap = MetricsSnapshot.initial()
            snap.memory = .ok(s)
            return snap
        }
        let glyph = GlyphRenderer(cells: [.mem])
        let quiet = snapWithMemory(sample(usedPages: 40, stall: 0))
        let thrashing = snapWithMemory(sample(usedPages: 40, stall: 50_000))
        check("glyph severity follows reclaim, at an identical percentage",
              glyph.renderKey(snapshot: quiet) != glyph.renderKey(snapshot: thrashing),
              "both keys are \(glyph.renderKey(snapshot: quiet)), so the glyph is still percent-driven")
        // The key is "m<state><pct>|<barfill>|<severity>", so everything
        // before the last separator is the percent-driven half. If that
        // differed, the pair would prove nothing about severity.
        func keyWithoutSeverity(_ k: String) -> String {
            k.split(separator: "|").dropLast().joined(separator: "|")
        }
        check("…and the percent-driven half really is identical in that pair",
              keyWithoutSeverity(glyph.renderKey(snapshot: quiet))
                  == keyWithoutSeverity(glyph.renderKey(snapshot: thrashing)),
              "the fixture varies the percent too, so it cannot detect a revert")
        check("glyph reads critical off the sample",
              glyph.renderKey(snapshot: thrashing).contains("critical"),
              "got \(glyph.renderKey(snapshot: thrashing))")

        // Pools are carried on the sample rather than recomputed in the view,
        // so this pins the wiring. The formulas themselves are pinned by the
        // "System memory formula" section below.
        let poolRaw = MemoryRaw(
            activeBytes: 0, wiredBytes: 10 * page, compressedBytes: 5 * page,
            freeBytes: 20 * page, inactiveBytes: 0,
            internalBytes: 140 * page, externalBytes: 60 * page, purgeableBytes: 10 * page,
            speculativeBytes: 8 * page, physicalTotalBytes: 200 * page, swapUsedBytes: 0,
            compressions: 0, decompressions: 0, swapins: 0, swapouts: 0)
        let pooled = poolRaw.toSample(pressure: .normal, reclaim: nil).pools
        check("pool app is the app-memory formula, not internal",
              pooled.appBytes == poolRaw.appBytes && pooled.appBytes == 130 * page,
              "got \(pooled.appBytes / page) pages")
        check("pool cached is external + purgeable", pooled.cachedFilesBytes == 70 * page)
        check("pool free excludes speculative", pooled.freeBytes == 12 * page)
        check("pool wired and compressed pass through",
              pooled.wiredBytes == 10 * page && pooled.compressedBytes == 5 * page)

        // The subtitle is the only thing that says why the MEM colour fired.
        // Text only: the owner's constraint is that no second visual signifier
        // joins the existing ramp.
        check("no reading yet says so, rather than reading as calm",
              PanelRootView.reclaimPhrase(nil) == "settling",
              "got \(PanelRootView.reclaimPhrase(nil))")
        check("a quiet machine says so out loud",
              PanelRootView.reclaimPhrase(ReclaimRate(stallPagesPerSec: 0, evictPagesPerSec: 0))
                  == "no reclaim")
        check("a measurable rate is quantified",
              PanelRootView.reclaimPhrase(ReclaimRate(stallPagesPerSec: 640, evictPagesPerSec: 0))
                  == "reclaiming 10.0 MB/s",
              "got \(PanelRootView.reclaimPhrase(ReclaimRate(stallPagesPerSec: 640, evictPagesPerSec: 0)))")
        check("a trickle is not rounded away to 0.0 MB/s",
              PanelRootView.reclaimPhrase(ReclaimRate(stallPagesPerSec: 1, evictPagesPerSec: 0))
                  == "reclaiming a trickle",
              "got \(PanelRootView.reclaimPhrase(ReclaimRate(stallPagesPerSec: 1, evictPagesPerSec: 0)))")
        check("no reading and no reclaim read differently",
              PanelRootView.reclaimPhrase(nil)
                  != PanelRootView.reclaimPhrase(ReclaimRate(stallPagesPerSec: 0, evictPagesPerSec: 0)),
              "an unmeasured machine and a calm one must not look the same")
        check("eviction alone does not claim the machine is reclaiming",
              PanelRootView.reclaimPhrase(ReclaimRate(stallPagesPerSec: 0, evictPagesPerSec: 9999))
                  == "no reclaim",
              "compressing pages costs nobody time; faulting them back does")

        // Cumulative page counters wrap the same way byte counters do.
        check("page rate over a normal delta",
              RateMath.pagesPerSec(prev: 100, now: 300, elapsed: 2) == 100)
        check("a backwards page counter re-baselines",
              RateMath.pagesPerSec(prev: 300, now: 100, elapsed: 2) == nil)
        check("zero elapsed re-baselines",
              RateMath.pagesPerSec(prev: 100, now: 300, elapsed: 0) == nil)
    }

    // ---- System memory formula (docs/12-parity-baseline.md #3) -------------
    // These fail if usedBytes reverts to active+wired+compressed.
    print("System memory formula — app memory, not page queues")
    do {
        // A machine where active and internal diverge, which is every real
        // one: half the active queue is file cache, and a third of app memory
        // has aged onto the inactive queue.
        let page: UInt64 = 16384
        let raw = MemoryRaw(
            activeBytes:      100 * page,
            wiredBytes:        10 * page,
            compressedBytes:    5 * page,
            freeBytes:         20 * page,
            inactiveBytes:     92 * page,
            internalBytes:    140 * page,   // app pages, some of them inactive
            externalBytes:     60 * page,
            purgeableBytes:    10 * page,
            speculativeBytes:   8 * page,
            physicalTotalBytes: 200 * page,
            swapUsedBytes: 0,
            compressions: 0, decompressions: 0, swapins: 0, swapouts: 0
        )
        check("app memory = internal − purgeable",
              raw.appBytes == 130 * page, "got \(raw.appBytes / page) pages")
        check("used = app + wired + compressed (NOT active-based)",
              raw.usedBytes == 145 * page, "got \(raw.usedBytes / page) pages")
        check("used differs from the old active-based formula",
              raw.usedBytes != raw.activeBytes + raw.wiredBytes + raw.compressedBytes,
              "the two formulas agree, so this fixture cannot detect a revert")
        check("cached files = external + purgeable",
              raw.cachedFilesBytes == 70 * page, "got \(raw.cachedFilesBytes / page) pages")
        check("truly free excludes speculative",
              raw.trulyFreeBytes == 12 * page, "got \(raw.trulyFreeBytes / page) pages")

        // Underflow guards: purgeable > internal and speculative > free are
        // not reachable on a healthy kernel, but the subtraction is unsigned.
        let odd = MemoryRaw(
            activeBytes: 0, wiredBytes: 0, compressedBytes: 0, freeBytes: 1 * page,
            inactiveBytes: 0,
            internalBytes: 1 * page, externalBytes: 0, purgeableBytes: 9 * page,
            speculativeBytes: 9 * page, physicalTotalBytes: 10 * page, swapUsedBytes: 0,
            compressions: 0, decompressions: 0, swapins: 0, swapouts: 0)
        check("purgeable > internal clamps to 0, no unsigned wrap", odd.appBytes == 0)
        check("speculative > free clamps to 0, no unsigned wrap", odd.trulyFreeBytes == 0)
    }

    // ---- Live memory identity (docs/12-parity-baseline.md) -----------------
    // XNU's own invariant. If it stops holding, the field meanings moved and
    // the formula above is reading the wrong counters.
    do {
        let live = try? MemorySampler().read()
        if let m = live {
            let lhs = m.activeBytes + m.inactiveBytes + m.speculativeBytes
            let rhs = m.internalBytes + m.externalBytes
            // Sampled a moment apart from the kernel's own update, so allow a
            // small drift rather than demanding equality.
            let drift = lhs > rhs ? lhs - rhs : rhs - lhs
            check("active+inactive+speculative ≈ internal+external",
                  drift < m.physicalTotalBytes / 100,
                  "drift \(drift / 1_048_576) MB")
            check("live app memory ≤ live used", m.appBytes <= m.usedBytes)
            check("live used ≤ physical total", m.usedBytes <= m.physicalTotalBytes,
                  "used \(m.usedBytes / 1_048_576) MB of \(m.physicalTotalBytes / 1_048_576) MB")
            // The expanded breakdown draws these five as one composition, so
            // they must be disjoint claims on real RAM. A synthetic fixture
            // cannot test this: the app-memory fixture spends the whole
            // physical total on internal+external by design.
            let p = m.toSample(pressure: .normal, reclaim: nil).pools
            let bandSum = p.appBytes + p.wiredBytes + p.compressedBytes
                + p.cachedFilesBytes + p.freeBytes
            check("the five pool bands do not sum past real RAM",
                  bandSum <= m.physicalTotalBytes,
                  "bands \(bandSum / 1_048_576) MB of \(m.physicalTotalBytes / 1_048_576) MB, so a band double-counts")
            print("  live pools sum = \(bandSum / 1_048_576) MB of \(m.physicalTotalBytes / 1_048_576) MB")
            print("  live used = \(m.usedBytes / 1_048_576) MB, cached files = \(m.cachedFilesBytes / 1_048_576) MB")
        } else {
            print("  (MemorySampler unavailable here — skipping live identity)")
        }
    }

    // ---- Per-process memory picks footprint (docs/12-parity-baseline.md #2)
    print("Per-process memory — footprint with an RSS fallback")
    do {
        let both = ProcRaw(pid: 1, ppid: 0, name: "x", cpuTimeNs: 0,
                           residentBytes: 900, footprintBytes: 300, diskBytes: 0,
                           energyNanojoules: 0)
        check("footprint wins when readable", both.displayMemoryBytes == 300,
              "got \(both.displayMemoryBytes)")
        check("…and is NOT the resident size", both.displayMemoryBytes != both.residentBytes)
        let denied = ProcRaw(pid: 2, ppid: 0, name: "y", cpuTimeNs: 0,
                             residentBytes: 900, footprintBytes: 0, diskBytes: 0,
                             energyNanojoules: 0)
        check("RSS fallback when rusage was denied", denied.displayMemoryBytes == 900,
              "got \(denied.displayMemoryBytes)")

        // The wiring, not just the helper. Reverting the coordinator's call
        // site to raw.residentBytes once left the whole suite green while the
        // UI showed RSS again, so the sample the coordinator actually builds
        // is asserted here.
        let wired = ProcSample(raw: both, cpu: 0.5, diskBps: 1, netBps: 2)
        check("ProcSample(raw:) carries footprint, not RSS",
              wired.memBytes == 300, "got \(wired.memBytes)")
        let wiredDenied = ProcSample(raw: denied, cpu: 0, diskBps: 0, netBps: 0)
        check("ProcSample(raw:) falls back to RSS when denied",
              wiredDenied.memBytes == 900, "got \(wiredDenied.memBytes)")
        check("ProcSample(raw:) copies pid/name through",
              wired.pid == 1 && wired.name == "x")

        // Live: every pid the sampler can see should also yield a footprint,
        // which is the measured claim the RSS decision was reversed on.
        if let procs = try? ProcessSampler().read(), !procs.isEmpty {
            // One that ended between being listed and being read has none, and is not a fault.
            let withFootprint = procs.filter { $0.footprintBytes > 0 || kill($0.pid, 0) != 0 && errno == ESRCH }.count
            check("footprint readable for every visible pid",
                  withFootprint == procs.count,
                  "\(withFootprint) of \(procs.count)")
            // The power segment's whole premise: ri_energy_nj is readable
            // without root, off the rusage call already being made.
            let withEnergy = procs.filter { $0.energyNanojoules > 0 }.count
            check("energy readable for nearly every visible pid",
                  Double(withEnergy) / Double(procs.count) > 0.9,
                  "\(withEnergy) of \(procs.count), so per-process watts would be mostly blank")
            print("  \(withEnergy) of \(procs.count) pids report an energy counter")
            let selfPid = ProcessInfo.processInfo.processIdentifier
            if let me = procs.first(where: { $0.pid == selfPid }) {
                // Same quantity from two APIs, sampled microseconds apart.
                let a = me.footprintBytes, b = currentProcessFootprintBytes()
                let d = a > b ? a - b : b - a
                check("sampler footprint agrees with the self-cost reader",
                      d < 8 * 1_048_576, "sampler \(a / 1_048_576) MB vs self \(b / 1_048_576) MB")
            }
            print("  \(procs.count) visible pids; \(withFootprint) reported a footprint")
        } else {
            print("  (ProcessSampler unavailable here — skipping live footprint)")
        }
    }

    print("Panel hints and loading states")
    do {
        // The hint line holds one short phrase. A longer one is cut in the
        // middle, which is how every hint here once went unread.
        let bad = PanelHints.all().filter { h in
            h.count > PanelHints.maxLength || h.hasSuffix(".") || h.contains("—")
                || h.contains("…") || h.contains("...") || h.hasPrefix("Click")
                || h.contains(". ")
        }
        check("every fixed hint fits the line and follows the shape", bad.isEmpty, "\(bad)")
        check("a size in another unit keeps its own", PanelHints.storage(used: "620.00 GB", total: "1.99 TB").hasPrefix("620.00 GB of 1.99 TB")
              && PanelHints.storage(used: "620.00 GB", total: "994.00 GB").hasPrefix("620.00 of 994.00 GB"))

        // Hovers nest: leaving the inner element hands the line back.
        let help = HoverHelp()
        let outer = UUID(), inner = UUID()
        help.enter(outer, "Show per-core history")
        help.enter(inner, "Pin the panel open")
        check("innermost hover wins", help.text == "Pin the panel open")
        help.leave(inner)
        do {
            let h = HoverHelp(), outer = UUID(), inner = UUID()
            h.enter(outer, "outer"); h.enter(inner, "inner"); h.enter(outer, "outer, updated")
            check("an outer hint that updates stays behind the inner one", h.text == "inner")
        }
        check("leaving the inner one restores the outer", help.text == "Show per-core history")
        help.leave(outer)
        check("leaving the last one clears the line", help.text == nil)

        // A rate with no baseline must stay marked through the tree rollup,
        // or the grouped list would show 0 for "not measured yet".
        let waiting = [ProcSample(pid: 10, ppid: 1, name: "App", cpu: 0, memBytes: 1,
                                  diskBps: 0, netBps: 0, netMeasured: false),
                       ProcSample(pid: 11, ppid: 10, name: "Helper", cpu: 0, memBytes: 1,
                                  diskBps: 0, netBps: 0, netMeasured: true)]
        let rows = PanelRootView.addUp(waiting, by: .apps)
        check("a tree with an unmeasured member reads as unmeasured",
              rows.count == 1 && rows[0].netMeasured == false)
        check("a measured tree stays measured",
              PanelRootView.addUp(waiting.map {
                  ProcSample(pid: $0.pid, ppid: $0.ppid, name: $0.name, cpu: 0, memBytes: 1,
                             diskBps: 0, netBps: 0, netMeasured: true)
              }, by: .apps)[0].netMeasured)

        // The Storage line never wears a finished label over an unfinished list.
        func status(_ scanning: Bool, _ folder: String?, _ entries: Bool, _ complete: Bool) -> String {
            DiskUsageScanner.statusText(scanning: scanning, folder: folder, done: 2, total: 14,
                                        hasEntries: entries, complete: complete)
        }
        check("a list that was never measured says so", status(false, nil, false, false) == "Not measured yet")
        let folders = DiskUsageScanner()
        folders.scanIfStale(maxAge: 0, mayStart: false)
        check("asked only to show the last list, no folder is read", !folders.scanning)
        folders.cancel()
        check("scan before the first folder is known names no path",
              status(true, nil, false, false) == "Reading your home folder")
        check("scan names a real folder and its place",
              status(true, "Library", false, false) == "Reading ~/Library, 3 of 14")
        check("a finished scan with nothing says so, and what to do next",
              status(false, nil, false, true).hasPrefix("No folders could be read")
              && DiskUsageScanner.statusDetail(scanning: false, slow: false,
                                               hasEntries: false, complete: true)?
                  .contains("Files and Folders") == true)
        check("a long scan names the wait after ten seconds, not before",
              DiskUsageScanner.statusDetail(scanning: true, slow: true,
                                            hasEntries: false, complete: false) != nil
              && DiskUsageScanner.statusDetail(scanning: true, slow: false,
                                               hasEntries: false, complete: false) == nil)
        check("a scan stopped early does not claim to be the largest folders",
              status(false, nil, true, false).hasPrefix("Stopped early"))
        check("a finished scan keeps the plain label",
              status(false, nil, true, true) == "Largest folders in your home")
    }

    print("Process names")
    do {
        func id(_ name: String, _ path: String? = nil, _ args: [String] = [], in project: String? = nil) -> ProcessIdentity {
            ProcessNaming.identify(.init(name: name, path: path, args: args, project: project))
        }
        let server = id("node", "/opt/homebrew/bin/node", ["node", "/x/web/server.js", "--port", "3000"], in: "web")
        check("node is named for its script and project", server.title == "server.js" && server.detail == "node in web", "\(server)")
        let entry = id("node", "/opt/homebrew/bin/node", ["node", "/x/payments/index.js"])
        check("an entry point called index.js takes its folder's name", entry.title == "payments/index.js", entry.title)
        let tab = id("Google Chrome Helper (Renderer)",
                     "/Applications/Google Chrome.app/Contents/Frameworks/F.framework/Helpers/Google Chrome Helper (Renderer).app/Contents/MacOS/Google Chrome Helper (Renderer)",
                     ["x", "--type=renderer"])
        check("a renderer is a Chrome tab and counts towards Chrome", tab.title == "Chrome tab" && tab.owner == "Google Chrome", "\(tab)")
        let agent = id("2.1.162", "/Users/a/.local/share/claude/versions/2.1.162", ["claude", "-n", "sb"], in: "switchboard")
        check("a tool installed under its version number is still named", agent.title == "Claude: sb" && agent.owner == "Claude Code", "\(agent)")
        let mcp = id("node", "/opt/homebrew/bin/node", ["npm exec @playwright/mcp@latest --headless"])
        check("an agent's helper is named for what it reaches", mcp.title == "playwright tools", mcp.title)
        let secret = id("python3", "/usr/bin/python3", ["python3", "-c", "login(password='hunter2')"])
        check("inline code is never shown", !"\(secret)".contains("hunter2"), "\(secret)")
        // Each has the word somewhere a file or a module could stand.
        let hidden: [(String, [String])] = [
            ("python3", ["-c", "x.hunter2"]), ("python3", ["-uc", "x.hunter2"]), ("python3", ["-m", "x('hunter2')"]), ("python3", ["worker.py", "-m", "hunter2"]),
            ("node", ["-e", "setInterval(()=>Buffer.from(\"hunter2.x\"),1)"]), ("node", ["--eval=a.hunter2"]), ("node", ["-pe", "a.hunter2"]), ("node", ["-r", "./env.js", "-e", "a.hunter2"]),
            ("node", ["https://x.test/api?key=hunter2"]), ("node", ["server.js", "hunter2.txt"]), ("bun", ["run", "dev", "hunter2.txt"]), ("deno", ["eval", "a.hunter2"]),
            ("perl", ["-lane", "a.hunter2"]), ("ruby", ["-rjson", "-e", "a.hunter2"]), ("bash", ["-lc", "KEY.hunter2"]), ("git", ["-c", "http.k=hunter2", "fetch"])]
        let leaks = hidden.filter { "\(id($0.0, "/x/bin/\($0.0)", [$0.0] + $0.1))".contains("hunter2") }
        check("nor in any of the ways to write it, nor what a script was given", leaks.isEmpty, "\(leaks)")
        let named: [(String, [String], String)] = [
            ("python3", ["-m", "http.server"], "http.server"), ("python3", ["-um", "pytest", "-c", "x"], "pytest"), ("python3", ["-W", "ignore", "/x/a.py"], "a.py"),
            ("node", ["-r", "ts-node/register", "/x/web/server.ts"], "server.ts"), ("node", ["--inspect", "app.js"], "app.js"), ("bun", ["run", "./build.ts"], "build.ts"),
            ("perl", ["-Ilib", "-w", "/x/job.pl"], "job.pl"), ("bash", ["-e", "/x/deploy.sh"], "deploy.sh"), ("git", ["-C", "/x", "fetch"], "git fetch"), ("python3", [], "python")]
        let wrong = named.filter { id($0.0, "/x/bin/\($0.0)", [$0.0] + $0.1).title != $0.2 }
        check("and what is a script or a module still has its name", wrong.isEmpty, "\(wrong.map { ($0.2, id($0.0, "/x/bin/\($0.0)", [$0.0] + $0.1).title) })")
        let clone = "/private/var/folders/x/X/com.google.Chrome.code_sign_clone/c.Y1/Google Chrome.app.bundle/Contents/MacOS/Google Chrome"
        let app = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
        check("an app that runs from a hidden copy of itself is still that app",
              ProcessNamer.path(clone, [app]) == app && ProcessNamer.path(nil, [app]) == app && ProcessNamer.path("/bin/zsh", ["-zsh"]) == "/bin/zsh"
              && id("Google Chrome", ProcessNamer.path(clone, [app])).symbol == "app")
        // The kernel's own layout: count, path, padding, arguments, environment.
        let raw: [UInt8] = [2, 0, 0, 0] + Array("/bin/x\0\0\0a\0b c\0SECRET=1\0".utf8)
        check("the environment after the arguments is never read", ProcessNamer.parseArguments(raw[...]) == ["a", "b c"],
              "\(ProcessNamer.parseArguments(raw[...]))")
        let owners = AppUse.total([
            ProcSample(pid: 1, name: "a", cpu: 0.5, memBytes: 10, diskBps: 0, netBps: 0),
            ProcSample(pid: 2, name: "b", cpu: 0.6, memBytes: 10, diskBps: 0, netBps: 0),
            ProcSample(pid: 3, name: "a", cpu: 0.4, memBytes: 10, diskBps: 0, netBps: 0),
        ]) { $0.name }
        check("usage adds up by owner, busiest first", owners.first?.name == "a" && owners.first?.processes == 2, "\(owners)")
    }

    print("History")
    do {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("sysmon-selftest-\(getpid())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = HistoryStore(folder: folder), now = Date(), end = Int(now.timeIntervalSince1970)
        func minute(_ ago: Int, cpu: Double = 0.2, queue: Double = 0.1, who: String = "x", c: Double = 6) -> HistoryMinute {
            HistoryMinute(t: end - ago * 60, cpu: cpu, mem: 0.5, swap: 0, down: 0, up: 0, read: 0, write: 0, bat: nil,
                          queue: queue, hot: nil, span: 60, who: [.init(n: who, c: c, m: 100)])
        }
        store.append(minute(2)); store.append(minute(1))
        // What a crash part-way through a line leaves behind.
        if let h = try? FileHandle(forWritingTo: store.file(for: now)) { h.seekToEndOfFile(); h.write(Data("{\"t\":1".utf8)); try? h.close() }
        store.append(minute(0))
        check("minutes read back, and a line cut short takes no other with it", store.load(since: now.addingTimeInterval(-600), now: now).count == 3)
        let old = now.addingTimeInterval(-20 * 86_400)
        try? Data("{}\n".utf8).write(to: store.file(for: old))
        store.prune(now: now)
        check("days past the limit go and today stays",
              !FileManager.default.fileExists(atPath: store.file(for: old).path)
              && FileManager.default.fileExists(atPath: store.file(for: now).path))
        // The app has run since yesterday, and the first minute of today is written.
        try? Data("{}\n".utf8).write(to: store.file(for: old))
        try? FileManager.default.removeItem(at: store.file(for: now))
        store.append(minute(0))
        check("they go while the app runs, too", !FileManager.default.fileExists(atPath: store.file(for: old).path))
        check("a night asleep is not a minute", HistoryKeeper.isMinute(60) && HistoryKeeper.isMinute(72) && !HistoryKeeper.isMinute(28_806) && !HistoryKeeper.isMinute(3))
        let gb = UInt64(1) << 30
        let kept = HistoryKeeper.worthKeeping((1...8).map { ("busy\($0)", Double($0), gb / 16) } + [("busy8", 0, gb), ("asleep", 0, 4 * gb), ("small", 0, gb / 4)])
        check("a large app that is idle is kept, and a small one is not", kept.map(\.n) == ["busy8", "busy7", "busy6", "busy5", "busy4", "busy3", "asleep"] && kept[0].m == 1_088 && kept[6].c == 0, "\(kept)")
        // Ten busy minutes with one quiet one inside, then calm, then a short burst.
        let day = (0..<40).map { i -> HistoryMinute in
            let ago = 40 - i, busy = (5..<15).contains(i) && i != 9 || (30..<33).contains(i)
            return minute(ago, cpu: busy ? 0.9 : 0.1, queue: busy ? 2 : 0.1, who: busy ? "build" : "idle", c: busy ? 60 : 1)
        }
        let s = HistorySummary(day)
        check("one quiet minute does not split a busy stretch, and a burst is not one",
              s.longestBusy.map { ($0.to - $0.from) / 60 == 9 && $0.who == "build" } == true, "\(String(describing: s.longestBusy))")
        check("time adds up by app", s.users.first?.name == "build" && s.minutes == 40, "\(s.users)")
        let thin = Headless.points(day, atMost: 10)
        check("thinning keeps the spikes", thin.count <= 10 && thin.contains { $0.cpu == 0.9 }, "\(thin.count)")
    }

    print("What each app costs, and the widgets")
    do {
        let home = "/Users/x", at = Date(timeIntervalSince1970: 1_800_000_000)
        check("only the owner's own apps count, by their outermost bundle",
              CostBook.bundle(of: "/Users/x/Applications/A.app/Contents/PlugIns/W.appex/Contents/MacOS/W", home: home) == "/Users/x/Applications/A.app"
              && CostBook.bundle(of: "/Users/x/Applications/A.app/Contents/Frameworks/B.app/Contents/MacOS/B", home: home) == "/Users/x/Applications/A.app"
              && CostBook.bundle(of: "/Users/x/.config/lm/D.app/Contents/MacOS/D", home: home) == "/Users/x/.config/lm/D.app"
              && ["/Applications/C.app/Contents/MacOS/C", "/Users/x/Code/a/A.app/Contents/MacOS/A", "/Users/x/Library/D.app/Contents/MacOS/D", "/Users/x/r/.build/E.app/Contents/MacOS/E",
                  "/Users/x/r/node_modules/F.app/Contents/MacOS/F", "/Users/x/bin/tool"].allSatisfy { CostBook.bundle(of: $0, home: home) == nil })
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("costs-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        var book = CostBook(folder: dir)
        func add(_ uses: [CostBook.Use], _ minutes: Double) {
            book.add(uses, span: 60, now: at.addingTimeInterval(minutes * 60), home: home) { _ in ("a", "A") }
        }
        let app = "/Users/x/Applications/A.app/Contents/"
        add([.init(path: app + "MacOS/A", seconds: 5, bytes: 50 << 20), .init(path: app + "PlugIns/W.appex/Contents/MacOS/W", seconds: 1, bytes: 10 << 20)], 0)
        let a = book.apps["a"]
        check("an app's cost takes in its widget", a.map { abs($0.cpu - 0.1) < 1e-6 && abs($0.widget - 1.0 / 60) < 1e-6 && $0.mem == 60 } == true, "\(String(describing: a))")
        book.save(now: at)
        book = CostBook(folder: dir, now: at)
        add([], 1)
        check("the day is kept over a relaunch, and closed is not zero use",
              AppCost.Sheet.read(from: dir, now: at)?["a"]?.hours.count == 1 && book.apps["a"].map { $0.mem == 0 && abs($0.day - 0.1) < 1e-6 } == true)
        add([], 25 * 60)
        check("a day later it is gone", book.apps.isEmpty)
        // Two builds, one after the other, in the same place.
        let place = dir.appendingPathComponent("Applications/B.app/Contents")
        try? FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        for id in ["first", "second"] {
            NSDictionary(dictionary: ["CFBundleIdentifier": id]).write(to: place.appendingPathComponent("Info.plist"), atomically: true)
            book.add([.init(path: place.path + "/MacOS/B", seconds: 6, bytes: 1 << 20)], span: 60, now: at, home: dir.path)
        }
        check("another app put in the same place has its own line", Set(book.apps.keys) == ["first", "second"] && book.apps["first"]?.mem == 0, "\(book.apps.keys)")
        check("only the real app writes the history and the costs",
              !SingleInstance.trial(id: "dev.sys-monitor.menubar", arguments: ["x"]) && SingleInstance.trial(id: "dev.sys-monitor.menubar.dev", arguments: ["x"])
              && SingleInstance.trial(id: nil, arguments: ["x"]))
        let build = URL(fileURLWithPath: "/w/sys-monitor.app"), kept = URL(fileURLWithPath: "/h/Applications/sys-monitor.app"), us = "dev.sys-monitor.menubar"
        func gives(_ at: URL, _ id: String = us, _ args: [String] = ["x"], there: Bool = true) -> Bool {
            SingleInstance.better(than: at, id: id, arguments: args, installed: kept) { _ in there } == kept
        }
        check("a build folder's copy gives way to the installed one", gives(build))
        check("and stays when it is the only one, was asked for, or is a trial",
              !gives(build, there: false) && !gives(build, us, ["x", "--here"]) && !gives(build, us + ".dev"))
        check("an installed copy never gives way", !gives(kept) && !gives(URL(fileURLWithPath: "/Applications/sys-monitor.app")))

        // Ten processes a shell started and saw end, one of them running at the last reading.
        typealias Seen = HistoryKeeper.Seen
        func proc(_ pid: Int32, _ name: String, ended: UInt64) -> ProcRaw {
            ProcRaw(pid: pid, ppid: 1, name: name, cpuTimeNs: 0, residentBytes: 0, footprintBytes: 0, diskBytes: 0, energyNanojoules: 0, endedNs: ended)
        }
        let sec: UInt64 = 1_000_000_000
        let was: [Int32: Seen] = [10: .init(cpuNs: 0, endedNs: 5 * sec, name: "agent", parent: 1), 11: .init(cpuNs: 2 * sec, endedNs: 0, name: "sh", parent: 10),
                                  12: .init(cpuNs: sec, endedNs: 0, name: "rg", parent: 11), 20: .init(cpuNs: 0, endedNs: 7 * sec, name: "other", parent: 1)]
        let gone = HistoryKeeper.ended(since: was, now: [proc(10, "agent", ended: 15 * sec), proc(20, "other", ended: 7 * sec), proc(30, "fresh", ended: 4 * sec)])
        check("time spent in processes that came and went belongs to what started them", gone[10] == 7 && gone[30] == 4, "\(gone)")
        check("and one that started nothing is given nothing", gone[20] == nil)
        check("a reused number does not carry the time of the process before it",
              HistoryKeeper.ended(since: [10: .init(cpuNs: 0, endedNs: 9 * sec, name: "old", parent: 1)], now: [proc(10, "new", ended: 2 * sec)])[10] == 2)
        check("starts a second are counted through the wrap", HistoryKeeper.started(from: 99_000, to: 5_100, span: 60) == 100
              && HistoryKeeper.started(from: 100, to: 700, span: 60) == 10 && HistoryKeeper.started(from: 0, to: 700, span: 60) == nil)

        // Half a core in the morning from one, half in the afternoon from the other.
        let halves = [0..<12, 12..<24].map { $0.map { Together.Hour(h: $0, c: 1800, s: 3600) } }
        check("two apps that never ran together are not added up as if they had", Together.share(halves) == 0.5 && Together.share([]) == 0, "\(Together.share(halves))")
        check("two that did are", Together.share([halves[0], halves[0]]) == 1)
        check("an app from a company is not one of the owner's", CostBook.isPublished("/Applications/Google Chrome.app") || !FileManager.default.fileExists(atPath: "/Applications/Google Chrome.app"))
        check("the widget's reading knows who started a process",
              HistoryKeeper.family((try? ProcessSampler().readUsage()) ?? []) { _ in 0 }.first { $0.pid == getpid() }?.ppid == getppid())

        let small = NSRect(x: 0, y: 0, width: 1500, height: 980), wide = NSRect(x: 1500, y: 0, width: 3440, height: 1440), icon = NSRect(x: 1000, y: 950, width: 40, height: 24)
        func hung(_ on: NSRect) -> NSPoint {
            PanelController.place(NSSize(width: 400, height: 700), icon: icon, home: small, on: on, visible: NSRect(x: on.minX, y: on.minY, width: on.width, height: on.height - 30))
        }
        check("the panel hangs under its icon, on another screen as far from the edge",
              hung(small) == NSPoint(x: 820, y: 244) && hung(wide) == NSPoint(x: 4260, y: 704), "\(hung(small)) \(hung(wide))")

        let places: [WidgetPlace] = [.day, .week, .memory, .storage, .left, .apps, .sensors, .find("Google Chrome"), .find("a/b?c#d"), .at(1_800_000_000)]
        check("a widget's link comes back as the place it named", places.allSatisfy { WidgetPlace($0.url) == $0 }, "\(places.map { WidgetPlace($0.url) })")
        check("any other link is refused", ["sysmonitor://quit", "sysmonitor://find/", "sysmonitor://at/", "sysmonitor://at/-5", "sysmonitor://at/noon", "https://memory", "sysmonitor:"].allSatisfy { WidgetPlace(URL(string: $0)!) == nil })

        let app2 = AppDelegate()
        app2.application(NSApplication.shared, open: [WidgetPlace.memory.url])
        check("a link that starts the app waits for it", app2.waitingLink == .memory)

        // The real panel, out of sight.
        let store = MetricsStore(), sampler = SamplingCoordinator(store: store), set = freshStore("selftest.links")
        let panel = PanelController(store: store, settings: set, coordinator: sampler)
        panel.rehearsing = true
        defer { panel.close(); sampler.shutdown() }
        set.listView = .projects
        panel.history.range = .hours6
        panel.show(section: .day, range: .week)
        check("the week's link shows the week", panel.history.range == .week && set.expandedSections == [.day])
        panel.show(section: .day, range: .day, at: 1_800_000_000)
        check("a row's link points the day at its minute", panel.history.pointed == 1_800_000_000 && panel.history.range == .day)
        panel.show(section: .day, range: .week)
        check("the next link points at nothing", panel.history.pointed == nil)
        // Once as the panel is first drawn, and once with it on screen.
        store.snapshot.diskSpace = DiskSpaceSampler().read()
        let quiet = (0..<2).map { _ in
            panel.show(section: .storage)
            RunLoop.main.run(until: Date().addingTimeInterval(0.6))
            let reads = DiskUsageScanner.runningScan.isRunning
            set.expandedSections = []
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            return !reads
        }
        check("a link to Storage reads no folder", quiet == [true, true], "\(quiet)")
        panel.show(section: nil, find: "node")
        check("an app a widget names is looked for where it has a row", set.listView == .apps && panel.panelState.search == "node")
        panel.close()
        check("closed, the next opening is a person's own", !panel.panelState.openedByLink)
        panel.closedByClickAt = ProcessInfo.processInfo.systemUptime
        panel.iconPressed()
        let still = panel.window?.isVisible == false
        panel.toggle()
        check("the press that closed the panel does not open it again, and the key does", still && panel.window?.isVisible == true)

        func free(_ day: Int, _ gb: Int?) -> StorageTrend.Minute { .init(t: 1_800_000_000 + day * 86_400, free: gb) }
        let filling = StorageTrend((0..<10).map { free($0, 200 - $0 * 10) }), cleared = StorageTrend((0..<10).map { free($0, $0 == 9 ? 260 : 200 - $0 * 10) })
        check("a disk that fills says when, from the room there is now", filling.daysLeft(free: nil) == 11 && filling.daysLeft(free: 510) == 51, "\(String(describing: filling.daysLeft(free: 510)))")
        check("one clear-out does not hide the trend", cleared.perDay.map { $0 < -5 } == true, "\(String(describing: cleared.perDay))")
        check("three days are too few to say", StorageTrend((0..<3).map { free($0, 200 - $0 * 10) }).perDay == nil && StorageTrend((0..<10).map { free($0, 200) }).daysLeft(free: 200) == nil)

        var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
        let noon = utc.date(bySettingHour: 12, minute: 30, second: 0, of: at)!, t = Int(noon.timeIntervalSince1970)
        let grid = WeekGrid([.init(t: t, cpu: 0.2, queue: 0, span: 60), .init(t: t - 60, cpu: 0.6, queue: 2, span: 60), .init(t: t - 86_400, cpu: 0.5, queue: 0, span: 60)], now: noon, calendar: utc)
        check("the week puts each minute in its hour, today last",
              grid.rows.count == 7 && grid.rows[6].hours[12] == .init(cpu: 0.4, queued: true) && grid.rows[5].hours[12]?.queued == false && grid.rows[6].hours[11] == nil && grid.peakHour == 12)
    }

    print("What happened")
    do {
        let start = 1_800_000_000
        /// Ten hours of quiet minutes with the emulator always at work, changed where a check says so.
        func day(_ change: (Int, inout HistoryMinute) -> Void) -> [HistoryMinute] {
            (0..<600).map { i in
                var m = HistoryMinute(t: start + i * 60, cpu: 0.3, mem: 0.5, swap: 0, down: 0, up: 0, read: 0, write: 0, bat: nil, queue: 0.4, hot: nil, span: 60,
                                      who: [.init(n: "Emulator", c: 200, m: 4_000), .init(n: "Chrome", c: 10, m: 2_000)])
                change(i, &m)
                return m
            }
        }
        func busy(_ m: inout HistoryMinute) { (m.cpu, m.queue) = (0.95, 3); m.who[1].c = 300 }
        let end = start + 599 * 60
        func felt(_ m: [HistoryMinute], gone: [Felt.Gone] = []) -> [Felt] { Felt.all(m, gone: gone, now: end) }

        check("an ordinary day has no rows", felt(day { _, _ in }).isEmpty && felt([]).isEmpty)
        let slow = felt(day { i, m in if [100..<110, 112..<115, 300..<305, 400..<402].contains(where: { $0.contains(i) }) { busy(&m) } })
        check("slow is one row: a short pause does not split a spell, and two minutes are none",
              slow.map(\.kind) == [.slow] && slow[0].spells.count == 2 && slow[0].minutes == 20, "\(slow)")
        check("behind it is who did more than usual, not who is always the busiest", slow.first?.who == ["Chrome"], "\(slow.first?.who ?? [])")
        check("away minutes are left out", felt(day { i, m in if (100..<110).contains(i) { busy(&m); (m.away, m.hot, m.low) = (1, 1, 4) } }).isEmpty)
        check("busy without a queue is not slow", felt(day { i, m in if (100..<110).contains(i) { m.cpu = 0.97 } }).isEmpty)
        let now = felt(day { i, m in if i >= 590 { busy(&m) } else if (570..<580).contains(i) { m.fan = 70 } })
        check("what is going on now comes first", now.map(\.kind) == [.slow, .heat] && now.map(\.isNow) == [true, false], "\(now)")

        let swapped = felt(day { i, m in m.swap = i < 200 ? 500 : i < 203 ? 500 + (i - 199) * 600 : 2_300; if (200..<203).contains(i) { m.who[1].m = 20_000 } })
        check("a gigabyte to swap in five minutes is memory short, with who grew", swapped.map(\.kind) == [.memory] && swapped[0].who == ["Chrome"] && swapped[0].spells.count == 1, "\(swapped)")
        check("the same gigabyte over an hour is not", felt(day { i, m in m.swap = min(i * 17, 1_020) }).isEmpty)
        check("macOS's very short is, and its first warning is not", felt(day { i, m in m.low = i == 200 ? 4 : i == 300 ? 2 : nil }).map(\.spells.count) == [1])
        let warm = felt(day { i, m in if (100..<110).contains(i) { m.fan = 75 } }), cooled = felt(day { i, m in if (100..<110).contains(i) { m.hot = 1 } })
        check("hot tells the fans from the Mac slowing down", warm.first?.detail == "fans loud" && cooled.first?.detail == "slowed to cool")

        let fell = felt(day { i, m in m.bat = i < 200 ? 80 : i < 220 ? 80 - (i - 199) : 60 })
        check("the battery row covers the fall and not the time before it", fell.map(\.kind) == [.battery] && fell[0].detail == "80 to 60%" && fell[0].minutes <= 45, "\(fell)")
        check("a slow fall is no row", felt(day { i, m in m.bat = 90 - i / 10 }).isEmpty)

        let gone = GoneFinder.together([.init(kind: .stopped, name: "a", at: end - 60, times: 1), .init(kind: .stopped, name: "a", at: end - 600, times: 1),
                                        .init(kind: .crashed, name: "a", at: end - 90_000, times: 1)])
        let shown = felt(day { _, _ in }, gone: gone)
        check("a program stopped twice is one row with the latest time, and a day later none", shown.map(\.times) == [2] && shown[0].last == end - 60, "\(shown)")

        let hour = start / 3600, booted = hour * 3600 + 60
        func app(_ id: String, _ hours: [Int]) -> AppCost { AppCost(id: id, name: id, cpu: 0, mem: 0, hours: hours.map { .init(h: $0, c: 1, w: 0, s: 3_500) }) }
        func lost(_ after: Int) -> [String] {
            GoneFinder.missing([app("gone", [hour - 1]), app("back", [hour - 1, hour + 1]), app("old", [hour - 5]), app("up", [hour - 1])],
                               booted: booted, now: Date(timeIntervalSince1970: Double(booted + after))) { $0 == "up" }.map(\.name)
        }
        check("after a restart, only an app that was there and never came back is missing", lost(1_800) == ["gone"], "\(lost(1_800))")
        check("not while login settles, nor a day later", lost(120).isEmpty && lost(90_000).isEmpty)

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sysmon-felt-\(getpid())")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for f in ["Finder_2026-12-25-134012_This-Mac.hang", "My-App-2026-12-25-134012.ips", "notes.txt"] {
            try? Data("{\"bundleID\":\"com.a.b\"}\n{\"more\":1}".utf8).write(to: dir.appendingPathComponent(f))
        }
        let found = GoneFinder.files(in: dir, since: .distantPast) { _ in true }
        check("a report's file name gives the program and the time", Set(found.map(\.name)) == ["Finder", "My-App"] && Set(found.map(\.at)).count == 1, "\(found)")
        check("and its first line the app", GoneFinder.app(in: dir.appendingPathComponent("My-App-2026-12-25-134012.ips")) == "com.a.b" && GoneFinder.app(in: dir.appendingPathComponent("none")) == nil)

        var a = WidgetState()
        (a.now, a.gone) = ([], [gone[0]])
        var b = a
        b.gone?[0].times = 9
        let same = a.headline == b.headline
        b.now = [.slow]
        check("the widget is drawn again for something new, not for one more of the same", same && a.headline != b.headline)
    }

    print("Left behind")
    do {
        let now = Date(), old = now.addingTimeInterval(-3 * 3600)
        func facts(_ path: String = "/opt/homebrew/bin/node") -> Leftovers.Facts {
            .init(pid: 500, path: path, title: "server.js", hasTerminal: false, started: old)
        }
        func left(_ f: Leftovers.Facts, cpu: Double = 0, tty: Bool = false, jobs: Set<Int32> = [], live: Set<Int32> = [500, 501]) -> Bool {
            Leftovers.isLeftBehind(f, treeCPU: cpu, treeHasTerminal: tty, jobs: jobs, live: live, now: now)
        }
        check("an old, idle dev server with no session is listed", left(facts()))
        // Each sign on its own must be enough to leave a process off the list.
        var f = facts(); f.hasTerminal = true
        check("one with a terminal is not", !left(f))
        check("nor one whose helper has a terminal", !left(facts(), tty: true))
        check("nor one that is doing something", !left(facts(), cpu: 0.3))
        check("nor a job macOS looks after", !left(facts(), jobs: [500]))
        f = facts(); f.started = now.addingTimeInterval(-60)
        check("nor one started a minute ago", !left(f))
        f = facts("/bin/bash"); f.numbers = [501]
        check("nor a helper serving a process that still runs", !left(f))
        f.numbers = [777]
        check("a helper whose process has gone is listed", left(f))
        f = facts(); f.isKeeper = Leftovers.isKeeper(["PM2 v7.0.1: God Daemon (/Users/x/.pm2)"])
        check("a manager that is meant to stay is not", !left(f))
        check("nor a guard that keeps a server loaded", Leftovers.isKeeper(["python", "/x/lib/guard.py", "run", "--tool", "hear"]) && !Leftovers.isKeeper(["python", "/x/serve.py"]))
        check("apps, databases and macOS are never candidates",
              !["/Applications/Slack.app/Contents/MacOS/Slack", "/usr/libexec/trustd", "/opt/homebrew/bin/postgres",
                "/System/Library/CoreServices/Dock.app/Contents/MacOS/Dock"].contains(where: Leftovers.isDevTool))
        check("Homebrew's python is a tool though it lives in an app",
              Leftovers.isDevTool("/opt/homebrew/Frameworks/Python.framework/Versions/3.15/Resources/Python.app/Contents/MacOS/Python"))
        check("the number of the process served is found in an argument",
              Leftovers.numbers(in: ["crashpad", "--monitor-pid=55927", "--quiet", "42"]) == [55927, 42])

        // Two real ones with the same shape: quitting the first must reach its
        // helper and leave the second alone.
        func spawn() -> Process {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/sh")
            p.arguments = ["-c", "sleep 30 & wait"]
            try? p.run()
            return p
        }
        let a = spawn(), b = spawn()
        usleep(300_000)
        let helper = ((try? ProcessSampler().read()) ?? []).first { $0.ppid == a.processIdentifier }?.pid ?? 0
        let started = Leftovers.basics(a.processIdentifier)?.started ?? now
        let item = Leftover(pid: a.processIdentifier, title: "sh", detail: nil, symbol: "", started: started, bytes: 0,
                            members: [a.processIdentifier, helper])
        let stranger = Leftover(pid: a.processIdentifier, title: "sh", detail: nil, symbol: "",
                                started: started.addingTimeInterval(-500), bytes: 0, members: item.members)
        check("a number that passed to another process is left alone", !Leftovers.quit(stranger) && a.isRunning)
        // Its list still has the number of a helper that ended, and the number is b's now.
        let reused = Leftover(pid: a.processIdentifier, title: "sh", detail: nil, symbol: "", started: started, bytes: 0,
                              members: [a.processIdentifier, helper, b.processIdentifier])
        check("quitting one ends it", { Leftovers.quit(reused); a.waitUntilExit(); return !a.isRunning }())
        usleep(200_000)
        check("and what it started", helper > 1 && kill(helper, 0) != 0)
        check("and nothing else", b.isRunning)

        // A real one that shuts its ears, with no parent, as the panel would list it.
        let note = FileManager.default.temporaryDirectory.appendingPathComponent("selftest-deaf-\(getpid())").path
        let starter = Process()
        starter.executableURL = URL(fileURLWithPath: "/bin/bash")
        starter.arguments = ["-c", "/bin/bash -c \"trap '' TERM; echo \\$\\$ > \(note); for i in {1..150}; do sleep 0.2; done\" </dev/null >/dev/null 2>&1 &"]
        try? starter.run()
        starter.waitUntilExit()
        // A busy Mac takes its time to start one.
        for _ in 0..<60 where ((try? String(contentsOfFile: note, encoding: .utf8)) ?? "").isEmpty { usleep(100_000) }
        if let deaf = (try? String(contentsOfFile: note, encoding: .utf8)).flatMap({ Int32($0.trimmingCharacters(in: .whitespacesAndNewlines)) }), let b = Leftovers.basics(deaf) {
            let row = Leftover(pid: deaf, title: "sh", detail: nil, symbol: "", started: b.started, bytes: 0, members: [deaf])
            let model = LeftoverModel(), asked = Date()
            model.quit(row, now: asked)
            model.settle([deaf], now: asked.addingTimeInterval(5))
            let waits = model.leaving[deaf] != nil && model.stayed.isEmpty
            model.settle([deaf], now: asked.addingTimeInterval(11))
            check("one that ignores the question is not left at Quitting", waits && model.leaving.isEmpty && model.stayed == [deaf] && kill(deaf, 0) == 0)
            model.quit(row)
            usleep(300_000)
            // Its number may be another's the moment it has gone.
            let gone = Leftovers.basics(deaf)?.started != b.started
            check("and the next press ends it", gone)
            if !gone { kill(deaf, SIGKILL) }
        } else { check("a process that ignores a quit was started", false) }
        try? FileManager.default.removeItem(atPath: note)
        b.terminate()
        _ = ((try? ProcessSampler().read()) ?? []).filter { $0.ppid == b.processIdentifier }.map { kill($0.pid, SIGTERM) }
    }

    print("About and previews")
    do {
        let notes = SettingsKit.Notes.parse("# Changelog\n\n## Unreleased\n\n- not yet\n\n## 1.10.0 (2026-12-22)\n\n### Added\n- One thing\n  that runs on.\n- Two\n\n### Fixed\n- Three\n\n## 1.0.0\nFirst.\n")
        check("release notes read by version, without what is unreleased", notes.map(\.version) == ["1.10.0", "1.0.0"])
        check("a line that runs on is one line", notes.first?.groups.first?.items == ["One thing that runs on.", "Two"])
        check("1.10 is newer than 1.9, and nothing is newer than itself",
              SettingsKit.isNewer("v1.10.0", than: "1.9.2") && !SettingsKit.isNewer("v1.2.1", than: "1.2.1") && !SettingsKit.isNewer("1.2", than: "1.2.0"))
        func minute(_ t: Int, _ cpu: Double, queue: Double = 1.2) -> HistoryMinute {
            HistoryMinute(t: t, cpu: cpu, mem: 0.5, swap: 0, down: 0, up: 0, read: 0, write: 0, bat: nil, queue: queue, hot: nil, span: 60, who: [])
        }
        let limits = AlertConfig(enabled: true, cpuThreshold: 0.8, memThreshold: 0.9, sustainTicks: 5, cooldownSeconds: 300)
        check("the preview counts a stretch once, as the notices do",
              AlertPreview.count([minute(0, 0.9), minute(60, 0.9), minute(240, 0.9), minute(540, 0.9), minute(600, 0.9)], limits) == 2)
        check("a busy CPU with nothing waiting sends no notice", AlertPreview.count([minute(0, 0.95, queue: 0.3)], limits) == 0)
        check("the widget calls a minute what the panel would", minute(0, 0.2, queue: 3).cpuSeverity == .normal && minute(0, 0.9, queue: 1.6).cpuSeverity == .warn && minute(0, 0.9, queue: 2.4).cpuSeverity == .critical)
        check("the live icon shows the busiest core of each quarter",
              LiveIcon.bars([0.1, 0.9, 0.2, 0.3, 0, 0, 1, 0]) == [0.9, 0.3, 0, 1])
    }

    print("Looks and docs")
    do {
        let gate = DispatchSemaphore(value: 0), dot = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
        let icons = AppIcons { _ in _ = gate.wait(timeout: .now() + 2); return dot }, asked = Date()
        icons.look(for: ["a"])
        let waited = Date().timeIntervalSince(asked)
        gate.signal()
        for _ in 0..<100 where icons.found.isEmpty { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        check("a slow disk holds up an icon and not the page", waited < 1 && icons.found["a"] != nil, "\(waited) s")

        func trace(_ end: Double, _ at: [Double]) -> Trace { Trace(points: at.map { ($0, $0 / 100) }, end: end, window: 10) }
        let all = (0...30).map(Double.init)
        check("a column is the highest reading in its part of the window", trace(30, all).columns(5).last == 0.30 && trace(30, all).columns(5).first == 0.23, "\(trace(30, all).columns(5))")
        check("a column keeps its height as it moves left", trace(31, all).columns(5) == trace(30, all).columns(5))
        check("a short hole is filled and a long one is left", trace(30, [21, 25, 30]).columns(10).compactMap { $0 }.count > 3
              && Trace(points: [(1, 0.5)], end: 60, window: 60).columns(60).compactMap { $0 }.count <= 7)
        let size = CGSize(width: 200, height: 40)
        for look in CoreLook.allCases {
            for n in [1, 8, 10, 18, 24] {
                let plan = CorePlan(look: look, count: n), hit = (0..<n).map { i in plan.index(at: CGPoint(x: plan.slot(i, in: size).midX, y: plan.slot(i, in: size).midY), in: size) }
                check("\(look.rawValue), \(n) cores: pointing at a core finds it", hit == (0..<n).map { $0 })
            }
        }
        let tall = BarPlan(bars: BarLayers(values: [0.25], colors: [.red], vertical: true), bounds: CGRect(x: 0, y: 0, width: 10, height: 40))
        check("a standing bar grows from its foot", tall.filled(0) == CGRect(x: 0, y: 30, width: 10, height: 10), "\(tall.filled(0))")

        let t = GuideTopic.parse(id: "x", "---\nsymbol: bolt\n---\n# Title\n\nOne\ntwo.\n\n## Part\n\n- a\n- b\n  runs on\n\n| A | B |\n|---|---|\n| 1 | 2 |\n\n```bash\n# not a title\n```\n<!-- live: keys -->\n")
        check("a guide reads as its parts", t == GuideTopic(id: "x", title: "Title", symbol: "bolt", blocks: [
            .text("One two."), .heading("Part"), .list(["a", "b runs on"], numbered: false), .table([["A", "B"], ["1", "2"]]), .code("# not a title"), .live("keys")]), "\(t)")
        let known = Set(LiveFigure.names)
        for g in GuideTopic.all {
            let odd = g.blocks.filter { b in
                if case .live(let n) = b { return !known.contains(n) }
                if case .table(let rows) = b { return Set(rows.map(\.count)).count != 1 }
                if case .text(let s) = b { return s.hasPrefix("|") || s.hasPrefix("#") }
                return false
            }
            check("guide \(g.id) has nothing the page cannot draw", odd.isEmpty && !g.title.isEmpty && g.blocks.count > 3, "\(odd)")
        }
    }

    print("Graph pointer")
    do {
        let points = [0.0, 1, 2, 30].map { HistoryPoint(timestamp: 100 + $0, value: $0 / 100) }
        check("the nearest reading answers", GraphCursor.reading(in: points, ago: 28.2)?.value == 0.02)
        check("a row that has only begun is read where it is pointed at", CoreHeatRow.ago(0.5, in: points) == 15 && CoreHeatRow.ago(1, in: points) == 0 && CoreHeatRow.ago(0.5, in: []) == 0)
        check("a gap says there was no reading", GraphCursor.reading(in: points, ago: 14) == nil)
        check("a height on the traffic graph turns back into its rate",
              abs(SamplingCoordinator.throughput(at: SamplingCoordinator.throughputFrac(1_500_000)) - 1_500_000) < 1)
    }

    print("Verdict")
    do {
        let users = [AppUse(name: "Big", cores: 0.1, bytes: 9, processes: 1), AppUse(name: "Hot", cores: 4, bytes: 1, processes: 1)]
        func v(_ c: MetricSeverity, _ m: MetricSeverity, _ u: Double? = 0.3, _ h: Heat = .normal) -> Verdict {
            Verdict.make(cpu: c, memory: m, utilisation: u, users: users, heat: h)
        }
        let blind = Verdict.make(cpu: .normal, memory: .normal, utilisation: 0.1, users: [], memoryIsRead: false)
        check("without a memory reading it is not calm, and trouble it does know is still told",
              blind.level == .waiting && PanelHints.headlines.contains(blind.headline) && Verdict.make(cpu: .critical, memory: .normal, utilisation: 1, users: [], memoryIsRead: false).level == .overloaded)
        check("short memory outranks a busy CPU and names the largest app", v(.warn, .warn).who == "Big")
        check("an overloaded CPU names the busiest app", v(.critical, .normal).level == .overloaded && v(.critical, .normal).who == "Hot")
        check("hard work with no queue stays calm", v(.normal, .normal, 0.95).level == .calm)
        check("heat is said when nothing else is wrong", v(.normal, .normal, 0.3, .slowed).headline == "Slowed by heat")
        check("no reading is not calm", v(.normal, .normal, nil).level == .waiting)
    }

    print("Process rows")
    do {
        let rows = ProcessRows()
        func sample(_ pid: Int32, _ cpu: Double) -> ProcSample {
            ProcSample(pid: pid, name: "p\(pid)", cpu: cpu, memBytes: 1, diskBps: 0, netBps: 0)
        }
        var ask = ProcessRows.Request(generation: 1, limit: 2)
        check("the list is cut to its limit, busiest first",
              rows.answer(ask, from: .ok([sample(1, 0.1), sample(2, 0.9), sample(3, 0.5)])).rows.map(\.pid) == [2, 3])
        ask.generation = 2; ask.held = [2, 3]
        check("under the pointer rows keep their places",
              rows.answer(ask, from: .ok([sample(1, 9), sample(2, 0.1), sample(3, 0.5)])).rows.map(\.pid) == [2, 3])
        ask.held = nil; ask.pins = [1]; ask.generation = 3
        var find = ProcessRows.Request(generation: 9, search: "2", limit: 3)
        check("an exact number comes first", rows.answer(find, from: .ok([sample(12, 0.9), sample(2, 0.1), sample(3, 0.5)])).rows.map(\.pid) == [2, 12])
        find.generation = 10
        check("every word has to match", ProcessRows.filter([sample(1, 0)], by: sample(1, 0).name + " zzz").isEmpty)
        let lit = ProcessRows.marked("server.js", "SERV").runs.filter { $0.backgroundColor != nil }
        check("the match is marked", lit.count == 1)
        func app(_ n: Int, _ cpu: Double) -> ProcSample {
            var p = sample(Int32(n), cpu); p.identity = ProcessIdentity("app\(n / 10)", detail: nil, symbol: "gearshape"); return p
        }
        let apps = ProcessRows()
        for g in 1...8 { _ = apps.answer(.init(generation: UInt64(g), view: .apps), from: .ok([app(10, 0.5), app(11, 0.5), app(20, 0.4), app(21, 0.4)])) }
        check("one spike does not reorder the apps",
              apps.answer(.init(generation: 9, view: .apps), from: .ok([app(10, 0.5), app(11, 0.5), app(20, 0.6), app(21, 0.5)])).rows.first?.title == "app1")
        check("a pinned row comes first", rows.answer(ask, from: .ok([sample(1, 0), sample(2, 0.9), sample(3, 0.5)])).rows.first?.pid == 1)
    }

    print("Keys, settings search and motion")
    do {
        check("⌘C copies the row, and the text while typing",
              PanelKeys.action(code: 8, characters: "c", command: true, typing: false) == .copy
              && PanelKeys.action(code: 8, characters: "c", command: true, typing: true) == nil)
        check("a plain letter is left for the search field",
              PanelKeys.action(code: 3, characters: "f", command: false, typing: false) == nil)
        // The keys every app the owner uses shares: ~/.claude/conventions/shared-keys.md
        func key(_ c: String) -> PanelKeys? { PanelKeys.action(code: 0, characters: c, command: true, typing: true) }
        check("the shared keys do the shared things, typing or not",
              key("k") == .find && key("f") == .find && key("/") == .showKeys && key("g") == .nextMatch && key("G") == .previousMatch
              && key("[") == .previousView && key("]") == .nextView && key("=") == .bigger && key("-") == .smaller && key("0") == .normalSize)
        let views = freshStore("selftest.views")
        views.stepListView(-1); let wrapped = views.listView
        views.stepListView(1); for _ in 0..<5 { views.stepSize(1) }
        check("lists go round and sizes stop at the end", wrapped == ListView.shown.last && views.listView == .processes && views.uiSize == .largest)
        views.uiSize = .medium
        check("a page this Mac no longer has gives way to the first", SettingsPage.known("safeguard", in: [.menubar, .speed]) == .menubar && SettingsPage.known("speed", in: [.menubar, .speed]) == .speed)
        check("a limit changed while others were on their way still waits", SafeguardPage.unsent(["a": 1, "b": 3, "c": 4], after: ["a": 1, "b": 2]) == ["b": 3, "c": 4])
        let ids = SettingItem.all.map(\.id)
        check("every setting is findable once", Set(ids).count == ids.count)
        check("every limit of the safeguard is in the search", SafeguardPage.findable.count == 8 && SafeguardPage.findable.allSatisfy { ids.contains($0.id) })
        check("search finds a setting by a word it does not show", SettingsKit.find("theme", in: SettingItem.all, pages: SettingsPage.shown.map(\.kit)).first?.id == "appearance")
        // Read from the sources, so it runs only on a Mac that has them.
        let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let files = FileManager.default.enumerator(at: here, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        let stray = files.filter { $0.pathExtension == "swift" && !["Motion.swift", "SelfTest.swift"].contains($0.lastPathComponent) }
            .filter { f in
                let text = (try? String(contentsOf: f, encoding: .utf8)) ?? ""
                return [".easeInOut", ".easeOut", ".spring(", ".timingCurve(", "numericText"].contains(where: text.contains)
            }
        check("the check on motion found the sources", files.isEmpty && !FileManager.default.fileExists(atPath: here.path) || files.count >= 50, "\(files.count) files")
        let code: (URL) -> String = { ((try? String(contentsOf: $0, encoding: .utf8)) ?? "").split(separator: "\n").filter { !$0.drop { $0 == " " }.hasPrefix("//") }.joined(separator: "\n") }
        let inside: ([String]) -> [URL] = { dirs in files.filter { f in f.pathExtension == "swift" && dirs.contains { f.path.contains("/sys-monitor/\($0)/") } } }
        let found = inside(["Settings"]).flatMap { f in code(f).components(separatedBy: ".setting(\"").dropFirst().compactMap { $0.split(separator: "\"").first.map(String.init) } }
            .filter { !$0.contains("\\(") && !$0.hasSuffix("-") }
        check("every control the search can light is in the search", found.allSatisfy(ids.contains) && (files.isEmpty || found.count > 25), found.filter { !ids.contains($0) }.joined(separator: ", "))
        let screens = Set(inside(["UI", "Settings", "Shell"]).flatMap { f in
            code(f).matches(of: #/^(?:@MainActor )?(?:public |final )*(?:struct|class|enum) (\w+)/#.anchorsMatchLineEndings()).map { String($0.1) }
        })
        let upward = inside(["Sampling", "Model"]).flatMap { f in
            Set(code(f).matches(of: #/\b[A-Z]\w+/#).map { String($0.0) }).intersection(screens).subtracting(code(f).matches(of: #/(?:struct|class|enum) (\w+)/#).map { String($0.1) }).map { "\(f.lastPathComponent): \($0)" }
        }
        check("sampling and the model name nothing from a screen", upward.isEmpty, upward.sorted().joined(separator: ", "))
        let quit = files.first { $0.lastPathComponent == "AppDelegate.swift" }.map(code)?.components(separatedBy: "func applicationWillTerminate").last?.components(separatedBy: "\n    }").first
        check("quitting resumes whatever is paused", quit?.contains("PauseModel.shared.resumeAll()") ?? files.isEmpty)
        check("every animation comes from Motion", stray.isEmpty, stray.map(\.lastPathComponent).joined(separator: ", "))
    }

    print("Menu bar redraws, network, storage")
    do {
        typealias Shown = GlyphRenderer.Shown
        let a = Shown(state: "ok", percents: [0.50], rates: [1_000_000])
        check("a one-point change waits", !Shown(state: "ok", percents: [0.51], rates: [1_050_000]).differs(from: a, age: 5))
        check("a real change is drawn", Shown(state: "ok", percents: [0.53], rates: [1_000_000]).differs(from: a, age: 5)
              && Shown(state: "ok", percents: [0.50], rates: [2_000_000]).differs(from: a, age: 5))
        check("a reading switched off is off on a notched display too", StatusItemController.kept([.cpu, .mem], there: [.net, .mem]) == [.mem] && StatusItemController.kept([.net, .disk], there: [.cpu]) == [.net])
        check("a change of state never waits", Shown(state: "hot", percents: [0.50], rates: [1_000_000]).differs(from: a, age: 0))
        check("a small change is drawn in the end", Shown(state: "ok", percents: [0.51], rates: [1_000_000]).differs(from: a, age: 60))
        check("a VPN is not counted on top of the Wi-Fi that carries it",
              InterfaceNames.ridesOnAnother("utun4") && !InterfaceNames.ridesOnAnother("en0"))
        if let nc = try? NetworkSampler().read() {
            let own = nc.perInterface.filter { !InterfaceNames.ridesOnAnother($0.key) }.values.reduce(UInt64(0)) { $0 &+ $1.inBytes }
            check("the network total leaves tunnels out", own == nc.inBytes, "own \(own) total \(nc.inBytes)")
        }
        func room(_ free: UInt64, of total: UInt64) -> MetricSeverity { DiskSpaceSample(freeBytes: free * 1_000_000_000, totalBytes: total * 1_000_000_000).severity }
        check("storage colours by room left", room(100, of: 994) == .normal && room(40, of: 994) == .warn && room(9, of: 994) == .critical)
        check("disk sizes count in thousands", formatDisk(100_300_000_000) == "100 GB" && formatDisk(9_700_000_000) == "9.70 GB")
        check("a size is written one way, and a part of a whole another", SizeText.gb(6.553) == "6.55 GB" && SizeText.gb(39.34) == "39.3 GB" && SizeText.gb(9.996) == "10.0 GB"
              && SizeText.gb(240.2) == "240 GB" && SizeText.of(7.42, 8) == "7.4 of 8 GB")
    }

    print("Projects and ports")
    do {
        func p(_ pid: Int32, _ owner: String, _ project: String?, _ mb: UInt64) -> ProcSample {
            var s = ProcSample(pid: pid, name: owner, cpu: 0.1, memBytes: mb << 20, diskBps: 0, netBps: 0)
            s.identity = ProcessIdentity(owner, project: project)
            return s
        }
        let all = [p(10, "Claude Code", "shop", 300), p(11, "node", "shop", 500), p(12, "Codex", "blog", 100), p(13, "Music", nil, 50), p(14, "shop", nil, 5)]
        let rows = PanelRootView.addUp(all, by: .projects)
        check("a project adds up whatever tools run in it", rows.first { $0.title == "shop" && $0.members == 2 }.map { $0.memBytes == 800 << 20 && $0.identity?.detail == "node, Claude Code" } == true, "\(rows.map(\.title))")
        check("an app of the same name stays apart, and one with no project is itself",
              rows.filter { $0.title == "shop" }.count == 2 && rows.contains { $0.title == "Music" } && rows.count == 4)
        check("a second checkout counts towards its repository, a submodule does not",
              ProcessNamer.mainCheckout("gitdir: /x/shop/.git/worktrees/wt\n") == "shop" && ProcessNamer.mainCheckout("gitdir: ../.git/modules/lib\n") == nil)
        check("a port finds its holder, in a project's row too",
              ProcessRows.filter(all, by: ":3000", ports: [11: [3000]]).map(\.pid) == [11]
              && ProcessRows.filter(rows, by: ":3000", ports: [11: [3000]]).map(\.title) == ["shop"]
              && ProcessRows.filter(all, by: ":4000", ports: [11: [3000]]).isEmpty)

        // A real socket, opened here.
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(fd) }
        var a = sockaddr_in()
        a.sin_family = sa_family_t(AF_INET); a.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } } == 0
        var got = sockaddr_in(), len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &got) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) } }
        let port = UInt16(bigEndian: got.sin_port)
        check("a port that only has a number is not listed", bound && !Ports.listening(getpid()).contains(port))
        listen(fd, 1)
        check("one that is listened on is", Ports.listening(getpid()).contains(port), "\(port)")
    }

    print("Commands")
    do {
        let began = Date()
        // It shuts its ears to the polite request, says its number and closes both outputs.
        let note = FileManager.default.temporaryDirectory.appendingPathComponent("selftest-command-\(getpid())").path
        let hung = Command.run("/bin/sh", ["-c", "trap '' TERM; echo $$ > \(note); exec >&- 2>&-; while :; do sleep 0.2; done"], limit: 5)
        let stuck = (try? String(contentsOfFile: note, encoding: .utf8)).flatMap { Int32($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        usleep(300_000)
        check("a command that hangs is given up", hung == nil && Date().timeIntervalSince(began) < 12)
        check("and does not stay behind", stuck.map { kill($0, 0) != 0 } ?? false, "pid \(stuck ?? -1)")
        try? FileManager.default.removeItem(atPath: note)
        check("one that answers is heard, however long the answer", Command.run("/bin/sh", ["-c", "head -c 300000 /dev/zero; head -c 300000 /dev/zero >&2; exit 3"], limit: 10)
            .map { $0.out.count == 300_000 && $0.err.count == 300_000 && $0.status == 3 } ?? false)
    }

    print("Pausing")
    do {
        func spawn() -> Process {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/sh")
            p.arguments = ["-c", "sleep 30 & wait"]
            try? p.run()
            return p
        }
        let a = spawn(), b = spawn()
        usleep(300_000)
        func samples() -> [ProcSample] {
            ((try? ProcessSampler().read()) ?? []).map { r in
                var s = ProcSample(raw: r, cpu: 0, diskBps: 0, netBps: 0)
                s.identity = ProcessIdentity(r.name)
                return s
            }
        }
        let all = samples()
        let suite = UserDefaults(suiteName: "sysmon.selftest.pause")!
        suite.removePersistentDomain(forName: "sysmon.selftest.pause")
        defer { suite.removePersistentDomain(forName: "sysmon.selftest.pause") }
        let model = PauseModel(defaults: suite)
        if let row = all.first(where: { $0.pid == a.processIdentifier }), let helper = all.first(where: { $0.ppid == a.processIdentifier })?.pid {
            check("a process is paused", model.pause(row, in: all) && Pauser.isStopped(row.pid))
            check("with what it started, and nothing else", Pauser.isStopped(helper) && !Pauser.isStopped(b.processIdentifier))
            check("a new run of the app finds what is paused", PauseModel(defaults: suite).items.first?.members.count == 2)
            var wrong = model.items[0]
            for i in wrong.members.indices { wrong.members[i].started -= 500 }
            Pauser.resume(wrong)
            check("a number that passed to another process is left alone", Pauser.isStopped(row.pid))
            model.resumeAll()
            usleep(100_000)
            check("resuming sets both going", !Pauser.isStopped(row.pid) && !Pauser.isStopped(helper) && a.isRunning && model.items.isEmpty)
            check("and leaves nothing written down", PauseModel(defaults: suite).items.isEmpty)
        } else { check("a process to pause was started", false) }
        for p in samples() where [a.processIdentifier, b.processIdentifier].contains(p.ppid) { kill(p.pid, SIGTERM) }
        a.terminate(); b.terminate()

        // A shell stops before its command and starts after it.
        func s(_ pid: Int32, _ up: Int32, _ owner: String) -> ProcSample {
            var x = ProcSample(pid: pid, ppid: up, name: owner, cpu: 0, memBytes: 1, diskBps: 0, netBps: 0)
            x.identity = ProcessIdentity(owner)
            return x
        }
        let tree = [s(500, 1, "Ghostty"), s(501, 500, "Shells"), s(503, 501, "node"), s(502, 503, "esbuild")]
        func plan(_ row: ProcSample, me: Int32 = 1, path: String = "/opt/homebrew/bin/node") -> [Int32]? { Pauser.plan(for: row, in: tree, me: me, pathOf: { _ in path }) }
        check("whatever started a process stops first", plan(tree[2]) == [503, 502])
        check("a terminal cannot be paused, nor anything this app runs under", plan(tree[0]) == nil && plan(tree[1], me: 502) == nil)
        // A real shell in a terminal of its own, with one command behind and one in front.
        let term = Process()
        term.executableURL = URL(fileURLWithPath: "/usr/bin/script")
        term.arguments = ["-q", "/dev/null", "/bin/bash", "-c", "set -m; sleep 31 & sleep 32; :"]
        term.standardInput = FileHandle.nullDevice; term.standardOutput = FileHandle.nullDevice
        try? term.run()
        usleep(700_000)
        let now = samples()
        if let sh = now.first(where: { $0.ppid == term.processIdentifier }) {
            let two = now.filter { $0.ppid == sh.pid }.sorted { $0.pid < $1.pid }
            var shell = sh; shell.identity = ProcessIdentity("bash", owner: "Shells")
            let plans = two.map { Pauser.plan(for: $0, in: two + [shell], pathOf: { _ in "/bin/sleep" }) }
            check("pausing a command in the background leaves its shell alone", plans.first == [two[0].pid], "\(plans)")
            check("and one in front takes its shell first", plans.last == [sh.pid, two[two.count - 1].pid] && two.count == 2, "\(plans)")
            two.forEach { kill($0.pid, SIGKILL) }
        } else { check("a shell in a terminal was started", false) }
        term.terminate()
        check("macOS cannot be paused", plan(tree[2], path: "/System/Library/CoreServices/Dock.app/Contents/MacOS/Dock") == nil)
    }

    print("Limits and yesterday")
    do {
        let chrome = AppLimit(name: "Chrome", project: false, gb: 10)
        var w = LimitWatch(limits: [chrome], quiet: 300)
        check("under the limit nothing is said", w.check(["a/Chrome": 9], now: 0).isEmpty)
        check("a project of the same name does not count", w.check(["p/Chrome": 20], now: 30).isEmpty)
        check("passing it is said once", w.check(["a/Chrome": 11], now: 60).count == 1 && w.check(["a/Chrome": 12], now: 9_000).isEmpty)
        check("hovering at the limit does not say it again", w.check(["a/Chrome": 9.5], now: 9_060).isEmpty && w.check(["a/Chrome": 11], now: 9_120).isEmpty)
        check("falling well below and passing it again does", w.check(["a/Chrome": 5], now: 9_180).isEmpty && w.check(["a/Chrome": 11], now: 9_240).count == 1)

        let cal = Calendar.current, noon = cal.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
        func day(_ ago: Int, mb: Int, free: Int, count: Int = 300) -> [HistoryMinute] {
            let end = Int(cal.date(byAdding: .day, value: -ago, to: noon)!.timeIntervalSince1970)
            return (0..<count).map { i in
                HistoryMinute(t: end - i * 60, cpu: 0.1, mem: 0.5, swap: 0, down: 0, up: 0, read: 0, write: 0, bat: nil, queue: 0, hot: nil, span: 60,
                              who: [.init(n: "Chrome", c: 1, m: mb)], p: nil, free: free)
            }
        }
        check("with no yesterday nothing is said", HistorySummary.sinceYesterday(day(0, mb: 9_000, free: 80), now: noon) == nil)
        check("two days alike say nothing", HistorySummary.sinceYesterday(day(1, mb: 5_000, free: 80) + day(0, mb: 5_100, free: 82), now: noon) == nil)
        check("a day that was mostly asleep is not compared", HistorySummary.sinceYesterday(day(1, mb: 1_000, free: 200, count: 70) + day(0, mb: 9_000, free: 80), now: noon) == nil)
        let said = HistorySummary.sinceYesterday(day(1, mb: 5_120, free: 100) + day(0, mb: 9_216, free: 80), now: noon)
        check("the largest differences are named", said == "Chrome +4.00 GB, 20 GB less disk free", said ?? "nil")
        let old = #"{"t":1,"cpu":0.1,"mem":0.5,"swap":0,"down":0,"up":0,"read":0,"write":0,"queue":0,"span":60,"who":[]}"#
        check("a minute from before 1.4 still reads", (try? JSONDecoder().decode(HistoryMinute.self, from: Data(old.utf8)))?.free == .some(nil))
    }

    print("Safeguard")
    do {
        let at = ZrecoverLog.time("2026-12-21T10:00:00")!, now = Date(timeIntervalSince1970: TimeInterval(at + 20))
        func line(_ action: String, _ cmd: String, _ reason: String, pid: Int = 77, extra: String = "") -> Safeguard.Event? {
            Safeguard.event(from: Data(#"{"ts": "2026-12-21T10:00:00", "action": "\#(action)", "pid": \#(pid), "mem_gb": 8.15, "cmd": "\#(cmd)", "reason": "\#(reason)", "ok": true\#(extra)}"#.utf8))
        }
        let server = line("kill", "/opt/homebrew/bin/node /x/shop/server.js --token hunter2", "footprint 8.1 GB >= 8 GB cap")
        check("a stop says why and what would have kept it", server.map(Safeguard.why) == "Used 8.15 GB, over its 8 GB limit"
              && server.flatMap(Safeguard.remedy) == ["allow", "--match", "server\\.js", "--gb", "13", "--for", "2h"], "\(String(describing: server.flatMap(Safeguard.remedy)))")
        check("no argument of the process is kept", !"\(String(describing: server))".contains("hunter2"))
        let busy = line("demote", "claude -p fix the login for bob", "4.2 cores for 90s", extra: #", "cores": 4.2, "burners": [{"pid": 1, "cores": 3.0, "name": "claude --model x -- write about"}, {"pid": 2, "cores": 1.0, "name": "Google Chrome Helper (Rend --type"}]"#)
        check("nor a prompt, in the names of what else was busy", busy.map { !"\($0)".contains("bob") && !"\($0)".contains("write about") && $0.burners.map(\.name) == ["Claude Code", "Google Chrome Helper (Rend"] } == true, "\(String(describing: busy))")
        check("an app whose path has spaces keeps its name",
              line("kill", "/Users/x/Library/Application Support/Steam/Frostpunk.app/Contents/MacOS/Frostpunk -w", "pressure=2 swap=1G")?.name == "Frostpunk")
        let helper = line("kill", "/Applications/Ztrash.app/Contents/MacOS/ZtrashHelper delete holiday photos", "footprint 9 GB >= 8 GB cap")
        check("words after an app's program are arguments, and are never kept", helper?.program == "ZtrashHelper" && !"\(String(describing: helper))".contains("delete"), "\(String(describing: helper))")
        check("an app whose own name has spaces is not cut short",
              line("kill", "/Applications/No Such App.app/Contents/MacOS/No Such App open letter", "pressure=2 swap=1G")?.program == "No Such App")
        check("a bare interpreter is never given room", line("kill", "/usr/bin/python3 -c print(1)", "footprint 9 GB >= 8 GB cap").map { Safeguard.remedy($0) == nil } == true)
        let soon = line("kill-countdown", "/opt/homebrew/bin/node /x/server.js", "machine frozen: load/ncpu=1.7 for 34s, top burner at 6.4 cores; kill in 45s unless it clears", extra: #", "cores": 6.4"#)!
        check("a countdown says how long is left", Safeguard.pending([soon], now: now, alive: { _ in true }).first?.left == 25)
        check("called off, ended or long past, it is not pending",
              Safeguard.pending([soon, line("kill-cancelled", "node", "the condition cleared")!], now: now, alive: { _ in true }).isEmpty
              && Safeguard.pending([soon], now: now, alive: { _ in false }).isEmpty
              && Safeguard.pending([soon], now: now.addingTimeInterval(300), alive: { _ in true }).isEmpty)
        let slow = line("demote", "qemu-system-aarch64-headless -avd pixel", "8.5 cores in a freeze")!
        check("slowed until it is given back", Safeguard.slowed([slow], alive: { _ in true }).count == 1
              && Safeguard.slowed([slow, line("restore", "qemu", "load/ncpu=1.1")!], alive: { _ in true }).isEmpty)

        let policy = Safeguard.policy(from: Data(#"{"effective": {"kill_proc_gb": 24, "freeze_load_ratio": 1.5, "notify": true, "profile": "engineering", "rules": [{"name": "servers", "match": "node", "kill_proc_gb": 8, "pressure_first": true}], "protected": ["claude"], "slow_only": []}, "path": "/x/config.json"}"#.utf8))
        check("the policy reads, and a switch is not a number", policy?.number("kill_proc_gb") == 24 && policy?.numbers["notify"] == nil && policy?.rules.first?.stopGB == 8)
        let status = Safeguard.status(from: Data(#"{"readings": {"pressure": 1, "paused": false, "paused_until": null}, "daemon": {"alive": true, "fresh": true}, "grants": [{"id": "a1", "until": 1900000000, "match": "server\\.js", "gb": 20}], "top_mem": [{"pid": 5, "mem_gb": 6.0, "class": "rule", "rule": "servers", "cmd": "node /x/a.js"}, {"pid": 6, "mem_gb": 20.0, "class": "protected", "cmd": "claude"}, {"pid": 7, "mem_gb": 15.0, "class": "grant", "grant": "a1", "cmd": "node /x/server.js"}, {"pid": 8, "mem_gb": 3.0, "class": "killable", "cmd": "/bin/x"}]}"#.utf8), policy: policy) { _, f in ProcessNaming.identify(f) }
        check("each process is held to the limit that applies to it, and one that is never stopped is left out",
              status?.held.map(\.limit) == [8, 20, 24] && status?.held.map(\.pid) == [5, 7, 8] && status?.held.first?.near == true, "\(String(describing: status?.held))")
        check("room given reads as words", status?.grants.first?.who == "server.js" && status?.grants.first?.what == "up to 20 GB" && status?.state == .watching)

        let raw = Safeguard.Failed(text: "error: unknown key at line 3")
        check("more room is offered only when it is more", Safeguard.roomFor(64) == 48 && Safeguard.roomFor(8) == 12)
        check("a refusal is a state, with the raw words kept behind it", Safeguard.Problem.refused(["config", "set", "a", "1"], raw) == .init(says: "Not changed", raw: raw.text)
              && Safeguard.Problem.refused(["daemon", "start"], raw).says == "Not started" && Safeguard.Problem.refused(["daemon", "restart"], raw).says == "Not restarted")

        // "What happened to it", on a log and a folder of crash reports made here.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("sysmon-why-\(getpid())")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = folder.appendingPathComponent("log.jsonl")
        try? Data((#"{"ts": "2026-12-21T10:00:00", "action": "kill", "pid": 4242, "mem_gb": 8.1, "cmd": "node /x/zz-shop.js", "reason": "footprint 8.1 GB >= 8 GB cap", "ok": true}"# + "\n").utf8).write(to: log)
        for f in ["zz-shop-2026-12-21-093000.ips", "ExcUserFault_zz-shop-2026-12-21-093100.ips", "notes.txt"] { try? Data().write(to: folder.appendingPathComponent(f)) }
        let then = Date(timeIntervalSince1970: TimeInterval(at + 3600))
        let why = Why.ask("zz-shop", now: then, log: log, reports: folder)
        check("asked by name it finds the stop and the crash", why.events.count == 1 && why.crashes.count == 1 && why.text.contains("stopped by the safeguard") && why.text.contains("crashed"), why.text)
        check("asked by pid it finds the stop", Why.ask("4242", now: then, log: log, reports: folder).events.count == 1)
        check("asked about nothing it says so", !Why.ask("zz-nobody", now: then, log: log, reports: folder).found)
    }

    print("Mine")
    do {
        func read(_ s: String) -> Mine? { Mine.read(Data(s.utf8)) }
        let hour = read(#"{"on": true, "why": "owner", "from": 1000, "until": 4600, "booked": null, "slowed": 3}"#)
        check("an hour says what is left", hour?.says(until: hour?.until, now: 2_100) == "41m left" && hour?.slowed == 3 && hour?.startedBy == nil, "\(String(describing: hour))")
        check("the last minute is not 0 left", hour?.says(until: 4_600, now: 4_590) == "Ending")
        let game = read(#"{"on": true, "why": "Frostpunk", "from": 1000, "until": null, "booked": null, "slowed": 0}"#)
        check("a round a game began names the game", game?.startedBy == "Frostpunk" && game?.until == nil)
        let off = read(#"{"on": false, "why": null, "from": null, "until": null, "booked": {"from": 9000, "until": 12600}, "slowed": 0}"#)
        check("off with a round booked keeps the booking", off?.on == false && off?.booked == .init(from: 9_000, until: 12_600))
        check("an older zrecover shows no tab", read(#"{"ok": false, "error": "unknown command 'mine'"}"#) == nil && read("") == nil)
        check("the end is passed on to the second", Mine.command(on: true, until: 4_600, now: 1_000) == ["mine", "3600s"] && Mine.command(on: true, until: nil, now: 1) == ["mine"]
              && Mine.command(on: true, until: 5, now: 9) == ["mine", "1s"] && Mine.command(on: false, until: 9, now: 1) == ["mine", "off"])

        var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
        let ten = Date(timeIntervalSince1970: 1_798_063_200)     // 22:00
        func typed(_ s: String) -> Int? { Mine.time(typed: s, now: ten, calendar: utc).map { ($0 - 1_798_063_200) / 60 } }
        check("a time is read the ways people type it", ["23:30", "2330", "11:30 pm", "1130PM", "23.30"].map(typed) == [90, 90, 90, 90, 90] && typed("9") == 660 && typed("12 am") == 120, "\(["23:30", "2330", "11:30 pm", "1130PM", "23.30", "9", "12 am"].map(typed))")
        check("a time gone by is tomorrow's", typed("21:59") == 1_439)
        check("anything else is not a time", ["", ":", "25:00", "12:60", "13 pm", "0 am", "abc", "-1", "12:3:4", "\u{0664}"].allSatisfy { typed($0) == nil })
        check("steps go from the end there is, or from now", Mine.moved(10_000, by: -15, now: 5_000) == 9_100 && Mine.moved(nil, by: 60, now: 1_001) == 4_601)
        check("and never into the past or past a day", Mine.moved(5_200, by: -60, now: 5_000) == 5_060 && Mine.moved(nil, by: 6_000, now: 0) == 86_400)

        let desk = #"{"watch": {"beat": 995}, "slots": [{"who": "sb", "start": 900, "end": 1500}, {"who": "old", "start": 1, "end": 900}], "queue": [{"who": "vb", "from": 4000, "secs": 600}, {"who": "lm", "secs": 60}]}"#
        let turns = AgentTurn.read(Data(desk.utf8), now: 1_000)
        check("agents' turns are read, and one with no time only counts", turns.turns == [.init(who: "sb", from: 900, until: 1_500, held: true), .init(who: "vb", from: 4_000, until: 4_600, held: false)] && turns.waiting == 1)
        check("and nothing is said once s4s has stopped", AgentTurn.read(Data(desk.utf8), now: 1_300).turns.isEmpty && AgentTurn.read(nil, now: 1).waiting == 0)
        func proc(_ pid: Int32, _ up: Int32, _ name: String, _ cpu: Double, _ owner: String) -> ProcSample {
            var p = ProcSample(pid: pid, ppid: up, name: name, cpu: cpu, memBytes: 0, diskBps: 0, netBps: 0, watts: 0)
            p.identity = ProcessIdentity(name, owner: owner, symbol: "terminal")
            return p
        }
        let jobs = AgentJob.list([proc(1, 0, "claude", 0.9, "Claude Code"), proc(2, 1, "zsh", 0, "Shells"), proc(3, 2, "swift", 1.5, "Swift"), proc(4, 1, "claude", 0.9, "Claude Code"),
                                  proc(5, 4, "ls", 0.01, "ls"), proc(6, 0, "Xcode", 3, "Xcode"), proc(7, 0, "qemu-system-aarch64", 2, "Android emulator")]) { $0 == 3 }
        check("agents' jobs are named for what does the work, without the agents or your own apps", jobs.map(\.title) == ["qemu-system-aarch64", "swift"] && jobs.map(\.isSlow) == [false, true], "\(jobs)")
        check("the strip shows six hours, or as far as it needs", HoursAhead.span(until: nil, turns: [], now: 0) == 21_600 && HoursAhead.span(until: 28_800, turns: [], now: 0) == 32_400
              && HoursAhead.span(until: 86_400, turns: [], now: 0) == 90_000)
    }

    print("Sensors")
    do {
        let sensorLinksSource = (try? String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Sampling/SensorLinks.swift"), encoding: .utf8)) ?? "", hasSensorSource = !sensorLinksSource.isEmpty
        typealias R = SensorReading
        check("a sensor is named for the part it sits on, or left out", ["Tp0G", "Tg1c", "TH0x", "TB1T", "TaLP", "Ts0P", "Ts0K", "TPD3", "TRDf", "TD14", "TVD0", "TB0X", "TPDX", "TDEL", "TPSP"].map(R.part)
              == [.cpu, .gpu, .ssd, .battery, .airLeft, .shell, .fabric, .power, .board, .display, nil, nil, nil, nil, nil])
        let half = R.heat([0, 80, 90, -9_201, 200])
        check("sensors that are asleep do not count, and keep their places", half?.average == 85 && half?.hottest == 90 && half?.coolest == 80 && half?.spots.count == 5 && half?.one(0) == nil && half?.one(1) == 80)
        check("a part whose sensors all sleep is still there, with no figure", R.heat([0, .nan])?.average == nil && R.heat([0])?.spots.count == 1 && R.heat([]) == nil && SensorsView.degrees(nil) == "\u{2013}")
        check("a fan's share is of its full speed", R.Fan(rpm: 4_000, most: 8_000).share == 0.5 && R.Fan(rpm: 9_000, most: 8_000).share == 1 && R.Fan(rpm: nil, most: 8_000).share == 0 && !R.Fan(rpm: nil, most: 0).isTurning)
        let busy = PanelFixture.sensors(hot: true), plan = MacPlan(busy)
        let middle = { (r: CGRect) in CGPoint(x: r.midX, y: r.midY) }
        check("every sensor has its own place, and the pointer finds it", busy.heat.allSatisfy { p, h in h.spots.count == 1 || p == .display || plan.tiles[p]?.count == h.spots.count }
              && plan.tiles.allSatisfy { p, all in all.enumerated().allSatisfy { i, r in plan.spot(at: middle(r)).map { $0.spot == .part(p) && $0.tile == i } == true } }
              && (0..<15).allSatisfy { MacPlan.cell(at: MacPlan.onLid((CGFloat($0 % 5) + 0.5) / 5, (CGFloat($0 / 5) + 0.5) / 3, inset: 4)) == $0 } && MacPlan.cell(at: CGPoint(x: 3, y: 4)) == nil)
        check("no two parts of the drawing lie over each other", plan.areas.enumerated().allSatisfy { i, a in plan.areas.dropFirst(i + 1).allSatisfy { !$0.rect.insetBy(dx: 0.5, dy: 0.5).intersects(a.rect) } })
        var sleepy = busy
        sleepy.heat[.battery] = R.heat([0, 0, 0])
        check("a laptop stays one while its battery sensors sleep", MacPlan(sleepy).cells.count == 6 && MacPlan(PanelFixture.desktopSensors).cells.isEmpty)
        check("a thing gone close to is whole in view", (plan.areas + MacPlan(PanelFixture.desktopSensors).areas).allSatisfy { a in
            let m = plan.areas.contains(a) ? plan : MacPlan(PanelFixture.desktopSensors), k = m.camera(on: a.spot, nil), f = m.focus(a.spot, nil) ?? .zero
            return !a.spot.hasCloseUp || k.zoom > 1.2 && CGRect(x: k.x - 0.5, y: k.y - 0.5, width: MacPlan.width / k.zoom + 1, height: m.tall / k.zoom + 1).contains(f)
        })
        let odd = MacPlan(PanelFixture.oddSensors)
        check("a place is offered only for a sensor that is there", [CGPoint(x: 210, y: 290), CGPoint(x: 40, y: 260), CGPoint(x: 170, y: 40)].allSatisfy { odd.spot(at: $0).map { $0.tile == nil } == true } && odd.pieces(.part(.battery), nil).count == 3)
        let none = busy.unread
        check("a moment nobody read has no figure at all", none.heat.count == busy.heat.count && none.heat.values.allSatisfy { $0.average == nil } && none.fans.allSatisfy { $0.rpm == nil } && none.draw == nil && none.levels == .init() && MacPlan(none) == plan)
        do {
            let two = SensorModel(), old = UUID(), new = UUID()
            (two.start(for: old), two.start(for: new), two.stop(for: old))
            let goesOn = two.isReading
            two.stop(for: new)
            check("a tab made again at a new size goes on reading, and stops with the last one", goesOn && !two.isReading)
            let m = SensorModel(), late = GraphCursor.reading(in: [.init(timestamp: 0, value: 1), .init(timestamp: 2, value: 1)], ago: 0, end: 40)
            check("a sensor that went to sleep keeps its last figure where it was", late == nil)
            SensorModel.fixture = busy
            m.start(for: UUID())
            SensorModel.fixture = nil
            m.pick(.part(.battery), tile: 2, close: true)
            m.stepSensor(1)
            let whole = m.pinnedTile
            m.stepSensor(1)
            check("the keys go from sensor to sensor, and past the last to the whole part", whole == nil && m.pinnedTile == 0 && m.isClose)
        }
        if MTLCreateSystemDefaultDevice() == nil { print("  skip the 3D Mac: no graphics to draw it with here") } else {
            let stage = MacStage(), mac = MacModel(busy, isDark: true)
            stage.fit(CGSize(width: 200, height: 190), isLaptop: true)
            let i = MacRenderer()?.picture(mac.shapes, MacMoment(camera: stage.pose, lid: MacStage.usual, isDark: true), width: 200, height: 190), d = (i?.dataProvider?.data).map { $0 as Data } ?? Data()
            let drawn = stride(from: 3, to: d.count, by: 4).filter { d[$0] > 40 }.count
            check("the 3D Mac is drawn by this Mac's graphics", drawn > 8_000 && drawn < 34_000, "\(drawn) of 38000 dots")
        }
        do {
            let mac = MacModel(busy, isDark: true), stage = MacStage(), size = CGSize(width: 344, height: 327)
            stage.fit(size, isLaptop: true)
            let at = { (s: SensorSpot, n: Int?) in mac.things.filter { $0.spot == s && (n == nil || $0.place == n) } }
            let left = at(.socket(.magsafe), nil).first.flatMap { stage.pose.point($0.middle, in: size) }, right = at(.socket(.hdmi), nil).first.flatMap { stage.pose.point($0.middle, in: size) }
            check("MagSafe is on the left and HDMI on the right", (left?.x ?? 999) < 172 && (right?.x ?? 0) > 172)
            let corners = MacModel.corners(isLaptop: true, lid: MacStage.usual).compactMap { stage.pose.point($0, in: size) }
            check("the whole Mac is in the picture, cables and lid too", corners.count == 8 && corners.allSatisfy { CGRect(origin: .zero, size: size).insetBy(dx: -1, dy: -1).contains($0) }, "\(corners)")
            check("every sensor has a bead, and every core its place", busy.heat.allSatisfy { p, h in p == .display || p == .shell || p == .battery || p == .airLeft || p == .airRight || at(.part(p), nil).filter { $0.place != nil }.count >= (h.spots.count > 1 ? h.spots.count : 0) }
                  && (0..<18).allSatisfy { at(.core($0), nil).count == 1 })
            var missed: [String] = []
            for t in mac.things where t.place != nil || { if case .core = t.spot { return true }; return false }() {
                let k = MacStage()
                k.fit(size, isLaptop: true)
                k.show(MacCamera(yaw: 0, pitch: t.isOnLid ? 0.5 : 1.45, distance: 110, target: MacModel.anchor(t, lid: MacStage.usual)))
                let f = k.pose.point(MacModel.anchor(t, lid: MacStage.usual), in: size).flatMap { k.find($0, in: mac.things) }
                if f?.spot != t.spot || t.place != nil && f?.place != t.place { missed.append("\(t.spot) \(t.place ?? -1) found \(f.map { "\($0)" } ?? "nothing")") }
            }
            check("close up, the pointer finds each of them", missed.isEmpty, "\(missed.count) missed: " + missed.prefix(4).joined(separator: "; "))
            // On the shortest drawing too, going close to a sensor makes it large enough to pick.
            let short = CGSize(width: 344, height: 170), low = MacStage(), beads = at(.part(.cpu), nil).filter { $0.place != nil }
            low.fit(short, isLaptop: true)
            low.isInstant = true
            check("on a short screen every sensor of the CPU can be picked", beads.count == 61 && beads.allSatisfy { t in
                low.goHome()
                low.approach(MacModel.anchor(t, lid: MacStage.usual), size: 4)
                guard let q = low.pose.point(MacModel.anchor(t, lid: MacStage.usual), in: short), let f = low.find(q, in: mac.things) else { return false }
                return f.place == t.place
            })
            let pane = at(.part(.display), nil)[0], glass = (MacRenderer.lid(MacStage.usual) * SIMD4(pane.middle, 1)).xyz, held = MacStage()
            held.fit(size, isLaptop: true)
            let spot = held.pose.point(glass, in: size) ?? .zero
            for _ in 0..<23 { held.zoom(by: 1.05, at: spot, on: mac.things) }
            let after = held.pose.point(glass, in: size) ?? .zero
            held.letGo()
            check("the display stays under the pointer while it is zoomed", hypot(after.x - spot.x, after.y - spot.y) < 4 && held.zoom > 2, "\(spot) then \(after)")
            let beside = MacStage()
            beside.fit(size, isLaptop: true)
            for _ in 0..<12 { beside.zoom(by: 1.1, at: CGPoint(x: 336, y: 300), on: mac.things) }
            check("zooming beside the Mac goes to the Mac", beside.pose.point(beside.pose.target, in: size) != nil && distance(beside.pose.target, stage.pose.target) < 1)
            let cpu = at(.part(.cpu), nil).first { $0.place == nil }?.face.flatMap { stage.pose.point($0.middle, in: size) }.flatMap { stage.find($0, in: mac.things) }
            check("the line to the CPU ends on its cores", cpu.map { f in if case .core = f.spot { return true }; return f.spot == .part(.cpu) } == true, "\(String(describing: cpu))")
            check("nothing beats on a Mac where nothing is measured to flow", !MacModel(R(heat: [.battery: R.heat([30, 30, 30])!]), isDark: true).flows)
            var charging = busy
            charging.input = nil
            let plug = MacModel.number(.socket(.magsafe)).part
            let still = MacModel(charging, isDark: true).shapes.tubes.filter { $0.tag.x == plug }
            charging.input = 42
            let live = MacModel(charging, isDark: true).shapes.tubes.filter { $0.tag.x == plug }
            check("MagSafe pulses require measured input", !still.isEmpty && still.allSatisfy { $0.b.w == 0 } && live.contains { $0.b.w > 0 })
            check("turning fans alone put no pulses on a heat pipe", mac.shapes.tubes.filter { $0.tag.x == MacModel.number(.cooling).part }.allSatisfy { $0.b.w == 0 })
            var lone = busy
            lone.heat[.display] = R.heat([32])
            check("one sensor in the display is not said to be fifteen", stage.pose.point(glass, in: size).flatMap { stage.find($0, in: MacModel(lone, isDark: true).things) }.map { $0.spot == .part(.display) && $0.place == nil } == true)
            let screen = at(.part(.display), nil)[0], up = MacRenderer.lid(MacStage.usual)
            check("each of the display's fifteen places answers", (0..<15).allSatisfy { i in
                let q = up * SIMD4(screen.middle + screen.size * SIMD3((Float(i % 5) + 0.5) / 5 - 0.5, 0.5, (Float(i / 5) + 0.5) / 3 - 0.5), 1)
                return stage.pose.point(q.xyz, in: size).flatMap { stage.find($0, in: [screen]) }?.place == i
            })
            let before = stage.pose.distance
            stage.zoom(by: 2, at: CGPoint(x: 172, y: 200)); stage.letGo()
            let near = stage.settled.distance
            stage.zoom(by: 0.01, at: CGPoint(x: 10, y: 10)); stage.letGo()
            check("scrolling goes nearer, and back out keeps the Mac in view", near < before * 0.65 && stage.settled.distance <= before * 1.16)
            let window = MacStage(), panel = MacStage()
            window.fit(CGSize(width: 540, height: 430), isLaptop: true); panel.fit(size, isLaptop: true)
            let panelsEye = panel.pose
            window.turn(60, 20)
            check("turning the Mac in Settings leaves the panel's where it is", panel.pose == panelsEye && window.pose != panelsEye)
            let wrote = MacCard(at: 1, cpu: "81\u{00B0}", lid: "Closed", isHot: true)
            check("the widget reads the card as the app wrote it", (try? JSONDecoder().decode(MacCard.self, from: JSONEncoder().encode(wrote))) == wrote)
            var path = LidPath(108), ends = 0, steps = 0
            check("one degree of unrest leaves the lid alone", path.step(to: 109) == .rest && path.shown == 108)
            for _ in 0..<60 { steps += 1; if path.step(to: 60) == .ended { ends += 1; break } }
            check("the lid goes where the real one is, and comes to rest there", ends == 1 && path.shown == 60 && !path.isMoving && steps < 45, "\(path) after \(steps)")
            check("the hinge's answer is read as degrees, and nonsense is not", LidSensor.degrees([1, 109, 0]) == 109 && LidSensor.degrees([1, 0, 0]) == 0 && LidSensor.degrees([1, 255, 255]) == nil && LidSensor.degrees([2, 90, 0]) == nil && LidSensor.degrees([1]) == nil)
            check("every angle of the lid is framed whole", [0.0, 30, 75, 96, 130].allSatisfy { d in
                let s = MacStage()
                s.fit(size, isLaptop: true)
                s.isInstant = true
                s.tilt(d)
                let c = MacModel.corners(isLaptop: true, lid: s.lid).compactMap { s.pose.point($0, in: size) }
                return s.isHome && !s.isMoving && c.count == 8 && c.allSatisfy { CGRect(origin: .zero, size: size).insetBy(dx: -1, dy: -1).contains($0) }
            })
            let shut = MacStage()
            shut.fit(size, isLaptop: true)
            shut.isInstant = true
            shut.tilt(0)
            let core = at(.core(3), nil)[0]
            check("a shut lid does not stand between the pointer and what is under it", { shut.show(MacCamera(yaw: 0, pitch: 1.45, distance: 110, target: core.middle)); return shut.pose.point(core.middle, in: size).flatMap { shut.find($0, in: mac.things) }?.spot == .core(3) }())
            check("the lid, the light and the screen say what was measured", SensorFacts.figure(.lid, nil, busy) == "Open 112\u{00B0}" && SensorFacts(.light, nil, busy).bars.first?.word == "460 nits" && SensorFacts.figure(.light, nil, busy) == "420 lux" && SensorFacts(.light, nil, busy).lines == ["Lit room"])
            check("the screen's light is read from its own account", LinkReader.glow(["brightness": ["value": 32_768, "max": 65_536], "BrightnessMilliNits": ["value": 381_794]]) == .init(share: 0.5, nits: 381.794) && LinkReader.glow([:]) == nil)
            let desk = MacModel(PanelFixture.desktopSensors, isDark: true)
            check("a Mac with no battery has no lid, no ports and no cells", desk.shapes.lid.isEmpty && !desk.things.contains { if case .socket = $0.spot { return true }; return $0.spot == .part(.battery) })
            let room = CGSize(width: 344, height: 327), card = CGSize(width: 178, height: 96)
            check("no card covers its part, on the shortest drawing either", (0..<60).allSatisfy { i in
                let part = CGRect(x: 10 + Double(i % 10) * 32, y: 10 + Double(i / 10) * 24, width: 26, height: 20), s = SensorCard.stand(for: part, card: card, room: CGSize(width: 344, height: 170), was: nil, inset: 6), hit = s.frame.intersection(part)
                return hit.isNull || hit.width * hit.height <= part.width * part.height * 0.12
            })
            check("the card stands clear of its part, and stays where it was while it can", (0..<40).allSatisfy { i in
                let part = CGRect(x: 20 + Double(i % 8) * 40, y: 20 + Double(i / 8) * 60, width: 20, height: 16), c = SensorCard.corner(for: part, card: card, room: room, was: nil, inset: 6)
                return !c.frame(card, in: room, inset: 6).intersects(part) && SensorCard.corner(for: part, card: card, room: room, was: c, inset: 6) == c
            })
        }
        do {
            var m = SensorMinute()
            (m.number, m.at, m.isFirst, m.fast, m.graphics, m.cost) = (77, 1_798_000_000, true, 3.25, 0.4, 7.12)
            m.take(busy)
            let b = m.packed, back = SensorMinute(b[...])
            check("a minute is 128 bytes and comes back as it was", b.count == 128 && back?.number == 77 && back?.at == m.at && back?.isFirst == true && back?.fast == 3.25 && back?.even == nil && back?.cost == 7.12
                  && abs((back?[.cpu] ?? 0) - (busy.heat[.cpu]?.average ?? 1)) < 0.06 && back?.bands == m.bands && m.bands.reduce(0, +) == busy.heat.values.reduce(0) { $0 + $1.spots.count })
            var bad = b
            bad[60] ^= 4
            check("a minute with a wrong byte is no minute", SensorMinute(bad[...]) == nil && SensorMinute([UInt8](repeating: 0, count: 128)[...]) == nil && SensorMinute(b[0..<100]) == nil)
            let ring = SensorRing(folder: FileManager.default.temporaryDirectory.appendingPathComponent("sensors-\(UUID().uuidString)"))
            defer { try? FileManager.default.removeItem(at: ring.file.deletingLastPathComponent()) }
            for i in 1...1_500 { m.number = UInt32(i); m.at = 1_798_000_000 + i * 60; ring.keep(m) }
            let all = ring.load()
            check("the file stays within a day, and the oldest gives way", ring.bytes() <= 1_440 * 128 && all.last?.number == 1_500 && !all.contains { $0.number == 20 } && all.contains { $0.number == 65 } && zip(all, all.dropFirst()).allSatisfy { $0.number < $1.number }, "\(ring.bytes())")
            let set = [(1, 100), (2, 160), (3, 220), (4, 130), (5, 190)].map { n, t -> SensorMinute in var x = SensorMinute(); (x.number, x.at) = (UInt32(n), 1_000_000 + t); return x }
            check("after a clock set back, only what came since is shown", SensorRing.lastDay(set, now: 1_000_200).map(\.number) == [4, 5])
            typealias K = SensorKeeper
            check("the background reading stops when it should", K.pace(isAway: true, lowPower: false, charge: 90, onPower: true, costly: false).0 == .off && K.pace(isAway: false, lowPower: true, charge: 90, onPower: true, costly: false).0 == .off
                  && K.pace(isAway: false, lowPower: false, charge: 10, onPower: false, costly: false).0 == .off && K.pace(isAway: false, lowPower: false, charge: 15, onPower: false, costly: false).0 == .slow
                  && K.pace(isAway: false, lowPower: false, charge: 5, onPower: true, costly: false).0 == .full && K.pace(isAway: false, lowPower: false, charge: nil, onPower: true, costly: true).0 == .slow)
            check("the background reading slows down over its limit", K.isCostly([Double](repeating: 13, count: 10), already: false) && !K.isCostly([Double](repeating: 11, count: 10), already: false) && K.isCostly([Double](repeating: 11, count: 10), already: true) && !K.isCostly([99], already: false))
            let day = PanelFixture.sensorDay(now: 1_798_000_000), dayRows = day.map { SensorRow($0, at: Double($0.at), most: [7_826, 7_826]) }
            let k = SensorKeeper()
            (k.ring, k.desk) = (nil, { _ in nil })
            if let held = try? MemorySampler().read() { for _ in 0..<3 { k.tick(memory: held, apart: -1) } }
            check("a reading that fails is counted as one that worked is", k.tries == 3 && k.report.reason == .silent || [.away, .lowPower, .battery].contains(k.report.reason), "\(k.tries) \(String(describing: k.report.reason))")
            var part = busy
            part.halved = [.cpu]
            var whole = SensorMinute(), halved = SensorMinute()
            whole.take(busy); halved.take(part)
            check("where every second sensor was read, each stands for two", halved.bands.reduce(0, +) == whole.bands.reduce(0, +) + 61)
            var mute = busy
            mute.fans[0].rpm = nil
            mute.fans[1].rpm = nil
            mute.heat[.ssd] = R.heat([R.unanswered, R.unanswered])
            check("no answer is neither a stopped fan nor a sleeping sensor", SensorRow(mute, at: 0).fans == nil && SensorFacts.figure(.part(.ssd), nil, mute) == "No answer" && SensorFacts.figure(.part(.ssd), nil, busy.unread) == "Asleep")
            var held = busy
            let gb: Double = 1_073_741_824
            held.levels.pools = .init(app: 30 * gb, wired: 5.4 * gb, squeezed: 8.7 * gb, all: 64 * gb)
            let said: String = SensorFacts(.memory, nil, held).lines.first ?? ""
            check("the memory card counts in the gigabytes of the Memory section", said == "44.1 of 64 GB", said)
            let past = busy.then(m)
            check("a kept minute says what it did not keep", SensorFacts.figure(.displayEngine, nil, past) == "Not kept" && SensorFacts.figure(.thunderbolt, nil, past) == "Not kept" && SensorFacts.figure(.part(.cpu), 3, past) == "Not kept" && !SensorFacts(.part(.charger), nil, past).lines.contains("No charger"))
            SensorModel.fixture = busy
            let shown = SensorModel()
            shown.start(for: UUID())
            SensorModel.fixture = nil
            let agree = [SensorSpan.fine, .day].allSatisfy { span in
                shown.span = span
                return stride(from: 5.0, to: span.seconds, by: span.seconds / 97).allSatisfy { ago in
                    let line = span == .day ? shown.exact(.part(.cpu), day: day) : shown.line(.part(.cpu), nil, day: day, now: 1_798_000_000)
                    let near = GraphCursor.reading(in: line.points, ago: ago, end: span == .day ? 1_798_000_000 : shown.past.last?.at, reach: span == .day ? 195 : SensorModel.wideReach)?.value
                    let strip: Double? = switch shown.found(ago: ago, day: day, now: 1_798_000_000) { case .fine(let t)?: shown.reading(at: t)?.heat[.cpu]?.average; case .minute(let m)?: m[.cpu]; case nil: nil }
                    return strip == nil || near == nil || abs(near! - strip!) < 1e-9
                }
            }
            check("the strip and the graph say one figure for one moment", agree)
            var tight = busy
            (tight.draw, tight.levels.graphicsWatts, tight.levels.neural) = (10, 8, 5)
            SensorModel.fixture = tight
            let small = SensorModel()
            small.start(for: UUID())
            SensorModel.fixture = nil
            let power = SensorSeries(model: small, day: [], now: 0, span: .fine).power, last = power.ago.count - 1
            check("parts that add up to more than the whole are not stacked", power.bands.prefix(3).allSatisfy { $0.values[last] == nil } && abs((power.bands.last?.values[last] ?? 0) - 10) < 0.01, "\(power.bands.map { $0.values[last] ?? -1 })")
            let then = busy.then(m)
            check("a kept minute has the part's figure and none of its sensors'", then.heat[.cpu]?.average != nil && then.heat[.cpu]?.spots.allSatisfy { $0 == 0 } == true && then.levels.links == .init())
            var d = StackData(ago: day.map { Double(1_798_000_000 - $0.at) }, bands: [.init(name: "a", tint: .red, values: day.map(\.draw))], span: .day, joined: SensorRow.joined(dayRows), reach: day.map { Double($0.pace) / 2 + 45 })
            check("a night with the lid closed is a gap, and five minutes on battery is not", d.runs(Array(d.ago.indices)).count == 2, "\(d.runs(Array(d.ago.indices)).count)")
            func row(_ at: Double, _ pace: Double, _ isFirst: Bool = false) -> SensorRow { var r = SensorRow(m, at: at, most: []); (r.pace, r.isFirst) = (pace, isFirst); return r }
            check("a missed minute is a gap, a slow one is not, and a new start always is", SensorRow.joined([row(0, 60), row(120, 60), row(180, 300), row(480, 300), row(540, 60), row(600, 60, true)]) == [false, false, true, true, true, false])
            check("one minute a column still makes one line on each side of the night", d.runs(d.columns(200)).count == 2, "\(d.runs(d.columns(200)).count)")
            check("fewer columns keep the highest reading", d.columns(100).count <= 101 && d.columns(100).map { day[$0].draw! }.max() == day.map { $0.draw! }.max())
            d.bands = [.init(name: "a", tint: .red, values: day.map { _ in 2 }), .init(name: "b", tint: .blue, values: day.map { _ in 2 })]
            let loud = StackData(ago: [3, 2, 1, 0], bands: [.init(name: "a", tint: .red, values: [100, 0, 100, 100]), .init(name: "hot", tint: .red, values: [0, 100, 0, 0])], span: .fine, joined: [false, true, true, true], reach: [3, 3, 3, 3], loud: [0, 100, 0, 0])
            check("a moment of heat is not thinned away", loud.columns(2).contains(1), "\(loud.columns(2))")
            var split = loud
            split.hasTotals = true
            split.bands = [.init(name: "GPU", tint: .blue, values: [3, nil, 4, 3]),
                           .init(name: "Whole Mac", tint: .red, values: [nil, 10, nil, nil])]
            let indices = Array(split.ago.indices)
            check("a missing power breakdown breaks the bands but keeps the total", split.runs(indices) == [[0], [1], [2, 3]] && split.runs(indices, split: false) == [indices] && split.band(at: 0, 1) == 1)
            split.bands.removeLast()
            split.hasTotals = false
            check("a missing reading leaves a gap even in a thinned column", split.runs(indices) == [[0], [2, 3]] && split.runs([0, 2, 3]) == [[0], [2, 3]])
            d.whole = 5
            check("the band under the pointer is the one that is there", d.band(at: 0.2, 3) == 0 && d.band(at: 0.7, 3) == 1 && d.band(at: 0.9, 3) == nil)
        }
        if hasSensorSource {
            check("the ports and radios need no permission", !["import " + "IOBluetooth", "Core" + "Bluetooth", ".ssid" + "()", "Core" + "Location"].contains { sensorLinksSource.contains($0) })
        }
        check("a graph stops where nothing was read", Trace(points: [(0, 0), (2, 0), (20, 0), (22, 0)], end: 22, window: 30, gap: 7).runs.map(\.count) == [2, 2] && GraphCursor.age(400) == "6m 40s ago" && GraphCursor.age(120) == "2 min ago")
        check("degrees follow the Mac's own region", SensorsView.degrees(100, fahrenheit: true) == "212\u{00B0}" && SensorsView.degrees(33.6, fahrenheit: false) == "34\u{00B0}")
        check("a warm battery is as warm as a hot chip", SensorsView.warmth(.battery, 46) == 1 && SensorsView.warmth(.cpu, 46) < 0.2)
        if let live = SensorReader() {
            let a = live.read(), began = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            _ = live.read()
            let ms = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - began) / 1e6
            check("this Mac's sensors answer with what a Mac can be", !a.heat.isEmpty && a.heat.values.allSatisfy { ($0.coolest ?? 6) > 5 && ($0.hottest ?? 0) < 130 } && a.fans.allSatisfy { ($0.rpm ?? 0) >= 0 && ($0.rpm ?? 0) < 12_000 }, "\(a)")
            check("one reading costs under 15 ms", ms < 15, String(format: "%.1f ms", ms))
            let some = live.read(half: 0), other = live.read(half: 1)
            check("two halves of a large part make the whole of it", a.heat.allSatisfy { p, h in h.spots.count <= 12 ? some.heat[p]?.spots.count == h.spots.count : (some.heat[p]?.spots.count ?? 0) + (other.heat[p]?.spots.count ?? 0) == h.spots.count })
        }
    }

    print("zrecover")
    do {
        let line = #"{"ts": "2026-12-21T10:00:00", "action": "kill", "ok": true, "cmd": "/opt/homebrew/bin/node /x/server.js", "reason": "cpu held"}"#
        let stop = ZrecoverLog.stop(from: Data(line.utf8))
        check("a stop is named as the panel names it", stop?.name == "server.js" && stop?.why == "held the CPU", "\(String(describing: stop))")
        check("a rehearsed stop is not one", ZrecoverLog.stop(from: Data(line.replacingOccurrences(of: "\"ok\": true", with: "\"dry_run\": true").utf8)) == nil)
    }

    print(failures == 0 ? "\nALL PASS" : "\n\(failures) FAILURE(S)")
    return failures == 0 ? 0 : 1
}
