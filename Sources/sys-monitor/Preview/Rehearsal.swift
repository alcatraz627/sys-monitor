import AppKit
import ClaudeMacKit
import SwiftUI

/// Uses the real panel the way a person does, with live readings, and
/// photographs what each step leaves on screen.
///
/// The panel sits behind the desktop picture and only believes it has the
/// keyboard, so whoever is at the Mac is not disturbed. Settings go to a
/// scratch store. Steps are read in order:
///
///     sys-monitor --rehearse <folder> "key cmd f; type chrome; shot found; click 180,320"
///
/// A click is given in points from the panel's top left corner. After
/// `settings` the steps go to a Settings window instead. `clickwindow` presses a
/// window of this app beside the panel, which closes the panel unless `pin` came first.
@MainActor
enum Rehearsal {
    static func run(into dir: String, steps: String) -> Int32 {
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        NSApplication.shared.setActivationPolicy(.prohibited)
        Safeguard.pretend = true
        MineModel.fixture = (Mine(), [], 0)
        let settings = SettingsStore(defaults: ScratchDefaults.make("rehearsal"))
        let store = MetricsStore(), sampler = SamplingCoordinator(store: store)
        sampler.startIdleTier()
        let controller = PanelController(store: store, settings: settings, coordinator: sampler)
        controller.rehearsing = true
        controller.onShowSettings = { print("  -> Settings opens") }
        controller.onShowKeys = { print("  -> the list of keys opens") }
        controller.show()
        // `blank` first: open with the first reading still to come, as on a loaded Mac.
        if steps.hasPrefix("blank") { sampler.shutdown() }
        wait(4)
        // The real choices of page and search are put back afterwards.
        let kept = ["settings.page", "settings.docs", "settings.search", DockPresence.switcherKey].map { ($0, UserDefaults.standard.object(forKey: $0)) }
        defer { for (k, v) in kept { UserDefaults.standard.set(v, forKey: k) } }
        let play = KitRehearsal(into: dir) { other ?? controller.window }
        play.onKey = { other == nil && controller.handle($0) }
        play.state = {
            let s = controller.panelState
            return "\(controller.window?.isVisible == true ? "open" : "CLOSED"), \(settings.listView.rawValue), by \(settings.defaultSort.rawValue), search \"\(s.search)\", row \(s.selected.map(String.init) ?? "none")" + (settings.listView == .sensors ? ", \(SensorModel.shared.past.count) sensor readings, at \(SensorModel.shared.pinned.name)\(SensorModel.shared.pinnedTile.map { " \($0 + 1)" } ?? "")\(SensorModel.shared.isClose ? ", held" : ""), \(String(format: "%.1fx", MacStage.shared.zoom)), \(MacSceneNSView.drawn) pictures, \(SensorDay.shared.minutes.count) minutes" : "")
        }
        play.own = [
            "blank": { _ in },
            "open": { _ in controller.show(); wait(1) },
            "close": { _ in controller.close() },
            // Whether the window server has it, and not only the app.
            "there": { _ in
                guard let w = controller.window else { return print("  -> no window") }
                let on = (CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(w.windowNumber)) as? [[String: Any]])?.first
                print("  -> window \(w.windowNumber), \(w.isVisible ? "visible" : "not visible"), on screen: \(on?[kCGWindowIsOnscreen as String] as? Bool ?? false), alpha \(w.alphaValue)")
            },
            "settings": { _ in
                other = KitRehearsal.stage(SettingsView().environmentObject(settings).environmentObject(store), NSSize(width: 780, height: 620))
                wait(1)
            },
            "room": { (controller.window as? DropPanel)?.room = Double($0).map { CGFloat($0) }; controller.close(); wait(0.3); controller.show(); wait(1.5) },
            "rows": { settings.processCount = Int($0) ?? 10 },
            "textsize": { settings.uiSize = UISize(rawValue: $0) ?? .medium; wait(1.5) },   // as from Settings, with the panel open
            // The Mac's own zrecover, in place of the made-up answer.
            "realmine": { _ in MineModel.fixture = nil; MineModel.shared.look(now: Date().addingTimeInterval(60)); wait(2) },
            // Points at a place, and turns the wheel there: "wheel 180,560,40".
            "hover": { point($0.split(separator: ",").compactMap { Double($0) }, in: controller.window) },
            "wheel": { point($0.split(separator: ",").compactMap { Double($0) }, in: controller.window) },
            "tab": { settings.listView = ListView(rawValue: $0) ?? .processes; wait(1) },
            "tight": { _ in controller.panelState.tight = true },
            "pin": { controller.panelState.isPinned = $0 != "off" },
            "clickwindow": { _ in clickAppWindow() },
            // On the foot, as a person would to have the whole list back.
            "double": { _ in play.click(180, -4, clicks: 2) },
            "glow": { (controller.window as? DropPanel)?.edge?.light($0 == "foot" ? .bottom : [], over: $0 != "off") },
        ]
        let answer = play.run(steps)
        controller.close()
        PauseModel.shared.resumeAll()
        sampler.shutdown()
        return answer
    }

    private static func point(_ n: [Double], in window: NSWindow?) {
        guard n.count >= 2, let w = window, let root = w.contentView else { return }
        let at = NSPoint(x: n[0], y: root.bounds.height - n[1])
        guard let v = root.hitTest(root.superview?.convert(at, from: nil) ?? at) else { return print("  -> nothing there") }
        if n.count == 3, let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(n[2]), wheel2: 0, wheel3: 0) {
            let s = w.convertPoint(toScreen: at)
            cg.location = CGPoint(x: s.x, y: (NSScreen.screens.first?.frame.height ?? 0) - s.y)
            if let e = NSEvent(cgEvent: cg) { v.scrollWheel(with: e) }
        } else if let e = NSEvent.mouseEvent(with: .mouseMoved, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0) {
            v.mouseMoved(with: e)
        }
        print("  -> \(type(of: v))")
    }

    private static var other: NSWindow?
    private static func wait(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }

    /// Sent the long way, through the app's own queue, because that is where a
    /// panel listens for presses in the app's other windows.
    private static func clickAppWindow() {
        let w = NSWindow(contentRect: NSRect(x: 60, y: 60, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) - 1)
        w.orderFrontRegardless()
        defer { w.close() }
        for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let e = NSEvent.mouseEvent(with: kind, location: NSPoint(x: 150, y: 80), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { continue }
            NSApp.postEvent(e, atStart: false)
        }
        while let e = NSApp.nextEvent(matching: [.leftMouseDown, .leftMouseUp], until: Date().addingTimeInterval(0.2), inMode: .default, dequeue: true) { NSApp.sendEvent(e) }
    }
}
