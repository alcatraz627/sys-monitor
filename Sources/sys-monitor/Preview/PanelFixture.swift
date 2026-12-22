import Foundation

/// Made-up readings for the renders, shaped like a real working day.
enum PanelFixture {
    static let identities: [ProcessIdentity] = [
        .init("Android emulator", detail: "pixel", symbol: "iphone"),
        .init("Claude: tidy docs", detail: "sys-monitor", owner: "Claude Code", symbol: "sparkles"),
        .init("server.js", detail: "node in web-shop", symbol: "curlybraces"),
        .init("WindowServer", detail: "draws every window", symbol: "apple.logo"),
        .init("Spotlight", detail: "writing the search index", symbol: "apple.logo"),
        .init("Chrome tab", detail: "one tab or extension", owner: "Google Chrome", symbol: "globe"),
        .init("Rust compiler", detail: "tokio", symbol: "hammer"),
        .init("Claude Code", detail: "web-shop", owner: "Claude Code", symbol: "sparkles"),
        .init("Chrome", detail: "drawing", owner: "Google Chrome", symbol: "globe"),
        .init("a-very-long-script-name-that-has-to-truncate.py", detail: "python in web-shop", symbol: "curlybraces"),
    ]

    static func leftovers(now: Date = Date()) -> [Leftover] {
        [("Gradle", "Android build", "hammer", 1_442, 3.0, 1), ("server.js", "node in web-shop", "curlybraces", 763, 52, 4),
         ("a-very-long-script-name-that-has-to-truncate.py", "python in web-shop", "curlybraces", 96, 0.7, 2)]
            .enumerated().map { i, l in
                Leftover(pid: Int32(9000 + i), title: l.0, detail: l.1, symbol: l.2,
                         started: now.addingTimeInterval(-l.4 * 3600), bytes: UInt64(l.3) << 20,
                         members: Array(0..<Int32(l.5)))
            }
    }

    /// Twenty-four hours with a quiet night, a busy morning and one bad hour.
    static func day(now: Date = Date()) -> (minutes: [HistoryMinute], stops: [ZrecoverLog.Stop]) {
        let end = Int(now.timeIntervalSince1970)
        let minutes: [HistoryMinute] = (0..<1440).compactMap { i in
            if (380..<470).contains(i) { return nil }       // lid closed
            let x = Double(i)
            let wave = 0.22 + 0.16 * sin(x / 95) + 0.10 * sin(x / 17) + Double((i * 37) % 11) / 90
            let bad = (870..<935).contains(i)
            let cpu = min(1, max(0.02, bad ? 0.92 + Double(i % 7) / 100 : (i < 380 ? wave * 0.35 : wave)))
            let total = cpu * 18 * 60
            return HistoryMinute(
                t: end - (1440 - i) * 60, cpu: cpu, mem: 0.55 + 0.12 * sin(x / 210), swap: 0,
                down: 200_000, up: 40_000, read: 900_000, write: 700_000, bat: 100,
                queue: bad ? 2.6 : cpu, hot: bad ? 1 : nil, span: 60,
                who: [.init(n: bad ? "Rust compiler" : "Claude Code", c: total * 0.4, m: 5200),
                      .init(n: "Google Chrome", c: total * 0.2, m: 6100),
                      .init(n: "Android emulator", c: total * 0.12, m: 5600),
                      .init(n: "server.js", c: total * 0.06, m: 420),
                      .init(n: "WindowServer", c: total * 0.05, m: 400)])
        }
        return (minutes, [.init(at: end - 9 * 3600, name: "vitest", why: "held the CPU"),
                          .init(at: end - 31_200, name: "Ollama", why: "used too much memory")])
    }
}
