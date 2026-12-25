import Foundation

/// Made-up readings for the renders, shaped like a real working day.
enum PanelFixture {
    static let identities: [ProcessIdentity] = [
        .init("Android emulator", detail: "pixel", symbol: "iphone"),
        .init("Claude: tidy docs", detail: "sys-monitor", owner: "Claude Code", symbol: "sparkles", project: "sys-monitor"),
        .init("server.js", detail: "node in web-shop", symbol: "curlybraces", project: "web-shop"),
        .init("WindowServer", detail: "draws every window", symbol: "apple.logo"),
        .init("Spotlight", detail: "writing the search index", symbol: "apple.logo"),
        .init("Chrome tab", detail: "one tab or extension", owner: "Google Chrome", symbol: "globe"),
        .init("Rust compiler", detail: "tokio", symbol: "hammer", project: "tokio"),
        .init("Claude Code", detail: "web-shop", owner: "Claude Code", symbol: "sparkles", project: "web-shop"),
        .init("Chrome", detail: "drawing", owner: "Google Chrome", symbol: "globe"),
        .init("a-very-long-script-name-that-has-to-truncate.py", detail: "python in web-shop", symbol: "curlybraces", project: "web-shop"),
    ]

    /// A morning in which the safeguard stopped one server, slowed the
    /// emulator, and is about to stop a second.
    static func safeguard(now: Date = Date(), soon: Bool = false) -> SafeguardModel.Fixture {
        let t = Int(now.timeIntervalSince1970)
        let burners: [Safeguard.Event.Burner] = [.init(name: "Android emulator", cores: 8.5), .init(name: "Rust compiler", cores: 3.1), .init(name: "server.js", cores: 0.8)]
        let stopped = Safeguard.Event(at: t - 3_000, kind: .stopped, pid: 411, name: "Next.js server", detail: "web-shop", program: "next-server", gb: 8.15,
                                      rule: "servers", reason: "footprint 8.1 GB >= 8 GB cap", burners: burners)
        let slowed = Safeguard.Event(at: t - 1_200, kind: .slowed, pid: 412, name: "Android emulator", detail: "pixel", program: "qemu-system-aarch64-headless",
                                     gb: 5.9, cores: 8.5, reason: "8.5 cores in a freeze, load/ncpu=1.59", burners: burners)
        let warned = Safeguard.Event(at: t - 9_000, kind: .warned, pid: 413, name: "Test browser", detail: "Playwright", program: "Chromium", gb: 4.4,
                                     rule: "testing-browser", reason: "footprint 4.4 GB >= 4 GB")
        let next = Safeguard.Event(at: t - 13, kind: .countdown, pid: 414, name: "server.js", detail: "node in web-shop", program: "server.js", gb: 1.2,
                                   cores: 6.4, rule: "servers", reason: "machine frozen: load/ncpu=1.72 for 34s, top burner at 6.4 cores; kill in 45s unless it clears")
        let held: [Safeguard.Held] = [.init(pid: 421, name: "Next.js server", detail: "web-shop", gb: 7.4, limit: 8),
                                      .init(pid: 422, name: "a-very-long-script-name-that-has-to-truncate.py", detail: "python in field-notes", gb: 5.9, limit: 8),
                                      .init(pid: 423, name: "Chrome tab", detail: "one tab or extension", gb: 3.1, limit: 12),
                                      .init(pid: 424, name: "Xcode", gb: 4.6, limit: 24, general: true)]
        let policy = Safeguard.Policy(profile: "engineering", about: "An engineering Mac",
                                      numbers: ["warn_proc_gb": 12, "kill_proc_gb": 24, "cpu_demote_cores": 3, "cpu_demote_after_s": 90, "swap_warn_gb": 12,
                                                "freeze_load_ratio": 1.5, "freeze_warn_s": 45, "grant_max_gb": 48],
                                      rules: [.init(name: "testing-browser", stopGB: 8, warnGB: 4, firstToGo: true), .init(name: "chrome-tab", stopGB: 12, warnGB: 6, firstToGo: true),
                                              .init(name: "ollama", stopGB: 20, firstToGo: true), .init(name: "steam", stopGB: 16, warnGB: 10, slowCores: 6, firstToGo: true),
                                              .init(name: "servers", stopGB: 8, slowCores: 4, firstToGo: true)],
                                      neverStopped: ["claude", "codex", "ghostty", "WindowServer", "Finder", "Dock", "sshd", "Switchboard", "1Password", "pm2", "tmux"],
                                      onlySlowed: ["qemu-system-aarch64"], file: "/tmp/config.json")
        return .init(status: .init(state: .watching, short: soon, grants: [.init(id: "1", who: "Frostpunk", what: "up to 30 GB", until: t + 5_400)], held: held),
                     policy: policy, events: [slowed, stopped, warned], pending: soon ? [next] : [], slowed: [slowed])
    }

    static func agentJobs(slow: Bool) -> [AgentJob] {
        [("Android emulator", "pixel", "candybarphone", 2.3, true), ("Swift compiler", "sys-monitor", "hammer", 1.8, true), ("server.js", "node in web-shop", "curlybraces", 0.9, true),
         ("Test browser", "web-shop", "globe", 0.4, false), ("search", "claude-mac-kit", "magnifyingglass", 0.2, false)]
            .enumerated().map { .init(id: Int32($0.offset), title: $0.element.0, detail: $0.element.1, symbol: $0.element.2, cores: $0.element.3, isSlow: slow && $0.element.4) }
    }

    /// A laptop at work, or at rest, with as many sensors as the real one has.
    static func sensors(hot: Bool) -> SensorReading {
        func h(_ calm: Double, _ busy: Double, _ spread: Double, _ n: Int) -> SensorReading.Heat {
            .init(spots: (0..<n).map { i in (hot ? busy : calm) + spread * (hot ? 1 : 0.35) * (sin(Double(i) * 1.7) * 0.6 + sin(Double(i) * 0.37 + 1) * 0.4) })
        }
        let screen: [Double] = hot ? [30, 31, 30, 31, 30, 32, 34, 32, 35, 32, 34, 44, 37, 46, 34] : [25, 25, 25, 25, 25, 26, 26, 26, 26, 26, 27, 28, 27, 28, 27]
        return SensorReading(heat: [.cpu: h(46, 88, 13, 61), .gpu: h(43, 78, 6, 45), .fabric: h(42, 80, 9, 12), .power: h(40, 86, 9, 16), .board: h(37, 66, 7, 32),
                                    .charger: h(33, 57, 0, 1), .ssd: h(36, 47, 2, 2), .wifi: h(41, 66, 0, 1), .battery: h(30, 34, 1.2, 3), .display: .init(spots: screen),
                                    .airLeft: h(38, 61, 0, 1), .airRight: h(37, 58, 0, 1), .shell: h(26, 31, 2, 2)],
                             fans: hot ? [.init(rpm: 6_340, most: 7_826), .init(rpm: 6_890, most: 7_826)] : [.init(rpm: 0, most: 7_826), .init(rpm: 0, most: 7_826)],
                             draw: hot ? 64.5 : 7.4, input: hot ? 71 : nil, pack: .init(volts: hot ? 12.9 : 11.8, cycles: 31, health: 89), levels: levels(hot: hot))
    }
    /// What the rest of the Mac was doing then: a dock, a display and a mouse on the busy one, nothing plugged into the other.
    static func levels(hot: Bool) -> SensorReading.Levels {
        var l = SensorReading.Levels(charge: hot ? 83 : 46, isPluggedIn: hot, memory: hot ? 0.81 : 0.42, storage: 0.62, free: "1.5 TB", read: hot ? "212 MB/s" : "0 KB/s", written: hot ? "48 MB/s" : "12 KB/s")
        l.cores = (0..<18).map { i in hot ? [0.95, 0.7, 0.32, 0.88, 0.5, 0.12][i % 6] * (i > 11 ? 1 : 0.8) : [0.08, 0.02, 0.15][i % 3] }
        l.graphics = .init(whole: hot ? 0.64 : 0.05, drawing: hot ? 0.6 : 0.05, tiling: hot ? 0.31 : 0.02)
        l.pools = .init(app: hot ? 31e9 : 18e9, wired: hot ? 9e9 : 6e9, squeezed: hot ? 15e9 : 3e9, all: 68.7e9)
        (l.diskIn, l.diskOut, l.neural) = hot ? (212e6, 48e6, 1.2) : (0, 12e3, 0)
        l.nets = ["en0": hot ? 3.3e6 : 3e3]
        l.links.screens = hot ? 2 : 1
        l.links.ports = Dictionary(uniqueKeysWithValues: MacLinks.Socket.allCases.map { ($0, .init(isConnected: false)) })
        if hot {
            l.links.ports[.magsafe] = .init(isConnected: true)
            l.links.ports[.usbLeftBack] = .init(isConnected: true, carries: ["Thunderbolt", "USB 3", "USB 2"])
            l.links.ports[.usbRight] = .init(isConnected: true, carries: ["USB 2"])
            l.links.ports[.hdmi] = .init(isConnected: true, carries: ["DisplayPort"])
            l.links.devices = [.init(name: "Desk Hub", speed: "10 Gb/s"), .init(name: "Studio Webcam", speed: "480 Mb/s"), .init(name: "A mouse with a very long name", speed: "12 Mb/s")]
            (l.links.charger, l.links.volts, l.links.amps) = (.init(watts: 94, volts: 20, amps: 4.7), 19.9, 3.6)
        }
        l.links.wifi = .init(isOn: true, id: "en0", signal: hot ? -52 : -74, noise: -96, rate: hot ? 1_200 : 144, channel: 149, width: 80, power: 16, band: "5 GHz")
        l.links.inputs = hot ? ["Travel Keyboard"] : []
        l.links.batteryAmps = hot ? 0.9 : -0.6
        (l.links.lid, l.links.light, l.links.glow) = (hot ? 112 : 96, hot ? 420 : 12, .init(share: hot ? 0.8 : 0.3, nits: hot ? 460 : 60))
        l.graphicsWatts = hot ? 17.5 : 0.4
        return l
    }
    /// A laptop with other counts than the drawing has places for, and a charge nobody knows.
    static let oddSensors: SensorReading = {
        var r = sensors(hot: true)
        r.heat[.battery] = .init(spots: [33, 35])
        r.heat[.shell] = .init(spots: [31])
        r.heat[.display] = .init(spots: [32])
        return r
    }()
    /// One fan and no battery.
    static let desktopSensors: SensorReading = {
        var r = sensors(hot: false)
        r.heat[.gpu] = .init(spots: r.heat[.gpu]!.spots.enumerated().map { $0.offset % 11 == 4 ? 0 : $0.element })   // some asleep
        for p in [SensorReading.Part.battery, .display, .shell, .charger, .wifi, .airLeft, .airRight] { r.heat[p] = nil }
        r.pack = nil
        (r.levels.charge, r.levels.links) = (nil, .init())
        (r.fans, r.draw) = ([.init(rpm: 1_700, most: 4_900)], 31)
        return r
    }()

    /// A day of the sensors: a calm night asleep, a busy morning, one hot hour, an evening on battery.
    static func sensorDay(now: Int = Int(Date().timeIntervalSince1970)) -> [SensorMinute] {
        let busy = sensors(hot: true), calm = sensors(hot: false)
        return (0..<1_440).compactMap { i in
            if (420..<560).contains(i) { return nil }                        // lid closed
            let slow = (1_180..<1_300).contains(i)                           // little charge left
            if slow, i % 5 != 0 { return nil }
            let x = Double(i), hot = (900..<970).contains(i) || i > 1_428, k = min(max((hot ? 0.86 : 0.30) + 0.16 * sin(x / 60) + 0.08 * sin(x / 13) + Double(i * 37 % 11) / 120, 0.02), 1)
            var m = SensorMinute()
            (m.number, m.at, m.pace, m.isFirst) = (UInt32(i + 1), now - (1_439 - i) * 60, slow ? 300 : 60, i == 560)
            for (n, p) in SensorReading.Part.allCases.enumerated() {
                guard let a = calm.heat[p]?.average, let b = busy.heat[p]?.average, let top = busy.heat[p]?.hottest else { continue }
                m.averages[n] = a + (b - a) * k
                m.highs[n] = m.averages[n]! + (top - b) * k
            }
            (m.fast, m.even, m.graphics, m.charge) = (5.4 * k * k, 9 * k, 0.7 * k, slow ? 0.16 : 0.8)
            m.fans = [k > 0.45 ? 7_000 * k : 0, k > 0.45 ? 7_300 * k : 0]
            (m.draw, m.input) = (8 + 60 * k, slow ? nil : 12 + 66 * k)
            m.memory = [20 + 12 * k, 7 + 2 * k, 4 + 11 * k, 68.7]
            let warm = Int(110 * k), top = hot ? 28 : Int(10 * k * k)
            m.bands = [max(104 - warm - top, 0), warm, top, 3]
            m.cost = 6.2 + 1.6 * sin(x / 9) + (i % 97 == 0 ? 4 : 0)
            return m
        }
    }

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
                      .init(n: "WindowServer", c: total * 0.05, m: 400)],
                p: [.init(n: "web-shop", c: total * 0.45, m: 7300), .init(n: "tokio", c: total * 0.2, m: 2100),
                    .init(n: "sys-monitor", c: total * 0.08, m: 900)], new: bad ? 220 : 12, free: 210)
        }
        return (minutes, [.init(at: end - 9 * 3600, name: "vitest", why: "held the CPU"),
                          .init(at: end - 31_200, name: "Ollama", why: "used too much memory")])
    }
}
