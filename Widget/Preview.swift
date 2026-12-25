import AppKit
import SwiftUI
import WidgetKit

/// Draws every widget to image files, in each size and state, dark and light.
@main
struct Preview {
    @MainActor static func main() {
        let out = CommandLine.arguments.dropFirst().first ?? "."
        let live = WidgetReading.now(), now = live.date
        var day = live, none = live, stale = live
        day.minutes = made(until: now)
        none.minutes = []
        stale.minutes = made(until: now.addingTimeInterval(-5 * 3600))
        for (name, reading) in [("live", live), ("day", day), ("none", none), ("stale", stale)] {
            WidgetShots.draw("day-\(name)", [.systemSmall, .systemMedium, .systemLarge], to: out) { SysMonitorWidgetView(family: $0, reading: reading) }
        }
        let cost = AppCost(id: "a", name: "sys-monitor", cpu: 0.004, mem: 68, hours: [.init(h: 1, c: 11, w: 1, s: 3600)])
        felt(to: out, now: now, cost: cost)
        for (name, grid) in [("live", WeekWidget.read()), ("none", WeekGrid([], now: now))] {
            WidgetShots.draw("week-\(name)", [.systemMedium, .systemLarge], to: out) { WeekView(family: $0, at: now, grid: grid, cost: cost) }
        }
        let top = [("Google Chrome", 9120), ("Claude Code", 7300), ("Android emulator", 4100), ("Visual Studio Code Helper", 2100), ("node", 900)]
            .map { HistoryUser(n: $0.0, c: 0, m: $0.1) }
        let sample = live.memory
        for (name, v) in [("fine", MemoryView.Value(sample: sample, state: .init(pressure: 1, top: top))),
                          ("short", .init(sample: sample, state: .init(pressure: 2, top: top))), ("noapp", .init(sample: sample))] {
            WidgetShots.draw("memory-\(name)", [.systemSmall, .systemMedium], to: out) { MemoryView(family: $0, at: now, value: v, cost: cost, running: name != "noapp") }
        }
        func trend(_ free: (Int) -> Int) -> StorageTrend {
            StorageTrend((0..<14).map { .init(t: Int(now.timeIntervalSince1970) - (13 - $0) * 86_400, free: free($0)) })
        }
        for (name, t) in [("live", StorageWidget.read().trend), ("filling", trend { 400 - $0 * 12 }), ("steady", trend { 300 + $0 % 2 }), ("none", StorageTrend([]))] {
            WidgetShots.draw("storage-\(name)", [.systemSmall, .systemMedium], to: out) { StorageView(family: $0, at: now, value: .init(now: live.storage, trend: t), cost: cost) }
        }
        let hour = Int(now.timeIntervalSince1970) / 3600
        func app(_ n: String, _ share: Double, _ mem: Int) -> AppCost {
            AppCost(id: n, name: n, cpu: share, mem: mem, hours: (0..<20).map { .init(h: hour - 19 + $0, c: 3600 * share * (0.5 + Double($0 % 5) / 4), w: 0, s: 3600) })
        }
        let some = [app("Switchboard", 0.041, 210), app("Audio Doctor", 0.012, 74), app("sys-monitor", 0.004, 68), app("Dictation", 0.002, 120), app("NTFSUtil", 0.0004, 41), app("i-dream", 0.0001, 0)]
        for (name, sheet) in [("some", AppCost.Sheet(at: 0, apps: some)), ("light", .init(at: 0, apps: Array(some.dropFirst()))), ("live", AppCost.Sheet.read()), ("none", nil)] {
            WidgetShots.draw("apps-\(name)", [.systemSmall, .systemMedium, .systemLarge], to: out) { AppsView(family: $0, at: now, sheet: sheet) }
        }
        WidgetShots.draw("apps-unmeasured", [.systemSmall, .systemMedium, .systemLarge], to: out) { AppsView(family: $0, at: now, sheet: nil, running: true) }
        for (name, v, runs) in [("live", MacWidget.read(), true), ("none", MacView.Value(), true), ("noapp", .init(), false)] {
            WidgetShots.draw("mac-\(name)", [.systemSmall, .systemMedium, .systemLarge], to: out) { MacView(family: $0, at: now, value: v, cost: cost, running: runs) }
        }
        let old = Int(now.timeIntervalSince1970)
        let left = [WidgetState.Left(title: "server.js", detail: "audio-doctor", started: old - 9 * 3600, mb: 420),
                    .init(title: "esbuild", detail: nil, started: old - 3 * 86_400, mb: 88), .init(title: "chrome-headless-shell", detail: "sys-monitor", started: old - 2400, mb: 310)]
        for (name, l) in [("some", left), ("none", []), ("unread", nil), ("noapp", nil)] as [(String, [WidgetState.Left]?)] {
            WidgetShots.draw("left-\(name)", [.systemSmall, .systemMedium], to: out) { LeftView(family: $0, at: now, left: l, cost: cost, running: name != "noapp") }
        }
    }

    /// The states of the What happened widget: a bad day, one thing, trouble now, this Mac's own day, and nothing to say.
    @MainActor static func felt(to out: String, now: Date, cost: AppCost) {
        let t = Int(now.timeIntervalSince1970)
        func at(_ ago: Double, _ long: Double) -> Felt.Spell { .init(from: t - Int((ago + long) * 60), to: t - Int(ago * 60)) }
        let bad: [Felt] = [
            .init(kind: .slow, who: ["Android emulator", "Gradle"], spells: [at(1100, 12), at(700, 40), at(95, 26)]),
            .init(kind: .heat, who: ["Android emulator"], spells: [at(690, 60), at(100, 40)], detail: "slowed to cool"),
            .init(kind: .stopped, who: ["a-very-long-script-name-that-will-not-fit.py"], spells: [at(160, 0)], times: 222, detail: "used too much memory"),
            .init(kind: .memory, who: ["Google Chrome"], spells: [at(300, 7)]),
            .init(kind: .battery, who: ["Test browser"], spells: [at(640, 38)], detail: "60 to 23%"),
            .init(kind: .crashed, who: ["Google Chrome"], spells: [at(900, 0)], times: 1),
        ]
        var going = bad[0]; going.isNow = true; going.spells[2] = at(0, 9)
        let missing = Felt(kind: .missing, who: ["Audio Doctor"], spells: [at(70, 0)], isNow: true, times: 1)
        let froze = Felt(kind: .froze, who: ["Finder"], spells: [at(20, 0)], times: 3)
        let states: [(String, FeltView.Value, Bool)] = [
            ("bad", .init(felt: bad, minutes: 1440, isRecording: true), true), ("now", .init(felt: [going, missing, froze], minutes: 1440, isRecording: true), true),
            ("one", .init(felt: [missing], minutes: 1440, isRecording: true), true), ("live", FeltWidget.read(), true),
            ("none", .init(minutes: 1440, isRecording: true), true), ("new", .init(minutes: 190, isRecording: true), true),
            ("off", .init(), true), ("noapp", .init(), false)]
        for (name, v, runs) in states {
            WidgetShots.draw("felt-\(name)", [.systemSmall, .systemMedium], to: out) { FeltView(family: $0, at: now, value: v, cost: cost, running: runs) }
        }
    }

    private static func made(until end: Date) -> [HistoryMinute] {
        let last = Int(end.timeIntervalSince1970)
        return stride(from: last - 86_000, through: last, by: 60).map { t in
            let x = Double(t % 86_400) / 86_400 * 2 * .pi
            let peak = (last - t) / 3600 == 6
            return HistoryMinute(t: t, cpu: peak ? 0.97 : 0.3 + 0.2 * sin(x * 3), mem: 0.6, swap: 0, down: 0, up: 0,
                                 read: 0, write: 0, bat: 80, queue: peak ? 3 : 0.4, hot: nil, span: 60,
                                 who: [.init(n: "Claude Code", c: 90, m: 3000), .init(n: "Google Chrome", c: 60, m: 4000),
                                       .init(n: "Android emulator", c: 40, m: 5000), .init(n: "Rust compiler", c: peak ? 200 : 0, m: 900),
                                       .init(n: "a-very-long-script-name-that-will-not-fit.py", c: 11, m: 90)])
        }
    }
}
