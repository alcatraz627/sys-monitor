import AppKit
import SwiftUI

/// Photographs a change while it happens, to see whether it moves or jumps.
///
/// Each step is run several times slower than usual in a window behind the
/// desktop picture, where nobody sees it and it cannot take the keyboard, and its pictures are compared with where it began and ended. A change
/// with no picture in between has no motion.
///
///     sys-monitor --probe-motion <folder> --slow 8
@MainActor
enum MotionProbe {
    static func run(into dir: String) -> Int32 {
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        NSApplication.shared.setActivationPolicy(.prohibited)
        HistoryModel.fixture = PanelFixture.day()
        LeftoverModel.fixture = PanelFixture.leftovers()
        Safeguard.pretend = true
        SafeguardModel.fixture = PanelFixture.safeguard()
        PortModel.fixture = [:]
        let store = MetricsStore(), sampler = SamplingCoordinator(store: store)
        let settings = SettingsStore(defaults: ScratchDefaults.make("probe.motion"))
        sampler.startIdleTier()
        sampler.enterOpenTier()
        wait(5)
        sampler.shutdown()   // nothing but the step under test may change

        let kept = ["settings.page", "settings.docs", "settings.search"].map { ($0, UserDefaults.standard.object(forKey: $0)) }
        defer { for (k, v) in kept { UserDefaults.standard.set(v, forKey: k) } }
        let topics = GuideTopic.all.map(\.id)
        func go(_ page: SettingsPage) { UserDefaults.standard.set(page.rawValue, forKey: "settings.page") }
        go(.panel)
        SettingsView.search.clear()
        UserDefaults.standard.set(topics.first, forKey: "settings.docs")

        var still = 0
        func check(_ name: String, _ w: NSWindow, _ change: () -> Void) {
            guard let moving = photograph(name, w, dir, change) else {
                still += 1
                print("NO PICTURES \(name)")
                return
            }
            if moving == 0 { still += 1 }
            print("\(moving == 0 ? "JUMPS" : "moves") \(name): \(moving) pictures in between")
        }
        let window = host(SettingsView().environmentObject(settings).environmentObject(store), NSSize(width: 780, height: 620))
        check("settings-form-to-form", window) { go(.alerts) }
        check("settings-form-to-docs", window) { go(.docs) }
        check("docs-tab", window) { UserDefaults.standard.set(topics.last, forKey: "settings.docs") }
        check("settings-docs-to-about", window) { go(.about) }
        window.orderOut(nil)

        let history = HistoryModel()
        history.load()
        let state = PanelState()
        let panel = host(PanelRootView(history: history, onShowSettings: {}).environmentObject(store)
            .environmentObject(settings).environmentObject(state), NSSize(width: 360, height: 900))
        check("panel-list-tab", panel) { settings.listView = .apps }
        check("panel-to-safeguard", panel) { settings.listView = .safeguard }
        check("panel-from-safeguard", panel) { settings.listView = .processes }
        check("panel-sort-tab", panel) { settings.defaultSort = .mem }
        state.keys.send(.down)
        check("panel-open-row", panel) { state.keys.send(.toggle) }
        check("panel-close-row", panel) { state.keys.send(.toggle) }
        check("panel-find", panel) { state.finding = true; state.findRequests += 1 }   // as the key does
        check("panel-open-section", panel) { settings.toggleSection(.mem) }
        check("panel-close-section", panel) { settings.toggleSection(.mem) }
        check("panel-core-look", panel) { settings.coreLook = .columns }
        panel.orderOut(nil)
        return still == 0 ? 0 : 1
    }

    private static func wait(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }

    private static func host<V: View>(_ view: V, _ size: NSSize) -> NSWindow {
        let screen = NSScreen.screens.first?.frame.origin ?? .zero
        let box = NSRect(origin: NSPoint(x: screen.x + 40, y: screen.y + 40), size: size)
        let w = NSWindow(contentRect: box, styleMask: [.borderless], backing: .buffered, defer: false)
        w.contentViewController = NSHostingController(rootView: view)
        w.backgroundColor = .windowBackgroundColor
        w.level = NSWindow.Level(Int(CGWindowLevelForKey(.desktopWindow)) - 1)
        w.ignoresMouseEvents = true
        w.setFrame(box, display: true)
        w.orderFront(nil)
        wait(1.5)
        return w
    }

    /// How many pictures differ from both the first and the last, or nil when
    /// there were too few to say.
    private static func photograph(_ name: String, _ w: NSWindow, _ dir: String, _ change: () -> Void) -> Int? {
        let id = w.windowNumber, folder = "\(dir)/\(name)"
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let done = DispatchSemaphore(value: 0), started = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            for n in 0..<18 {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                p.arguments = ["-x", "-o", "-l", "\(id)", "\(folder)/\(String(format: "%02d", n)).png"]
                try? p.run()
                p.waitUntilExit()
                if n == 0 { started.signal() }
            }
            done.signal()
        }
        while started.wait(timeout: .now()) == .timedOut { wait(0.01) }
        change()
        while done.wait(timeout: .now()) == .timedOut { wait(0.01) }
        wait(1.5)
        let shots = (0..<18).compactMap { NSImage(contentsOfFile: "\(folder)/\(String(format: "%02d", $0)).png").flatMap(small) }
        guard shots.count > 12, let first = shots.first, let last = shots.last else { return nil }
        // Only where something changed: over the whole window a small strip's movement is lost.
        let changed = first.indices.filter { abs(Int(first[$0]) - Int(last[$0])) > 8 }
        guard changed.count > 20 else { return nil }
        return shots.filter { apart($0, first, changed) > 3 && apart($0, last, changed) > 3 }.count
    }

    /// The picture as a small grey grid, which is enough to see a change.
    private static func small(_ image: NSImage) -> [UInt8]? {
        let side = 160
        var grey = [UInt8](repeating: 0, count: side * side)
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let ctx = CGContext(data: &grey, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
        return grey
    }

    /// Mean difference of two pictures in these places, out of 255.
    private static func apart(_ a: [UInt8], _ b: [UInt8], _ places: [Int]) -> Double {
        places.reduce(0.0) { $0 + abs(Double(a[$1]) - Double(b[$1])) } / Double(max(places.count, 1))
    }
}
