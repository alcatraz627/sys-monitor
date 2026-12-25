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
        controller.onShowSettings = { print("  -> Settings opens on \(UserDefaults.standard.string(forKey: "settings.page") ?? "")") }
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
            return "\(controller.window?.isVisible == true ? "open" : "CLOSED"), \(settings.listView.rawValue), by \(settings.defaultSort.rawValue), search \"\(s.search)\", row \(s.selected.map(String.init) ?? "none")" + (settings.listView == .sensors ? ", \(SensorModel.shared.past.count) sensor readings, at \(SensorModel.shared.pinned.name)\(SensorModel.shared.pinnedTile.map { " \($0 + 1)" } ?? "")\(SensorModel.shared.isClose ? ", held" : ""), \(String(format: "%.1fx", MacStage.shared.zoom)), lid \(Int((MacStage.shared.lid * 180 / .pi).rounded())), \(MacSceneNSView.drawn) pictures, \(SensorDay.shared.minutes.count) minutes" : "")
        }
        play.own = [
            "blank": { _ in },
            "open": { _ in controller.show(); wait(1) },
            "close": { _ in controller.close() },
            // As a row of the What happened widget opens it: the day, at a moment this many minutes ago.
            "ago": { controller.show(section: .day, range: .day, at: Int(Date().timeIntervalSince1970) - (Int($0) ?? 60) * 60); wait(2) },
            // Whether the window server has it, and not only the app.
            "there": { _ in
                guard let w = controller.window else { return print("  -> no window") }
                let on = (CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(w.windowNumber)) as? [[String: Any]])?.first
                print("  -> window \(w.windowNumber), \(w.isVisible ? "visible" : "not visible"), on screen: \(on?[kCGWindowIsOnscreen as String] as? Bool ?? false), alpha \(w.alphaValue)")
            },
            "settings": { how in
                MacStage.isStaged = how != "real"   // nobody can see this window, and its Mac moves all the same
                other = KitRehearsal.stage(SettingsView().environmentObject(settings).environmentObject(store), NSSize(width: 780, height: 620))
                wait(1)
            },
            // Which page of Settings, before or after `settings`.
            "page": { UserDefaults.standard.set($0, forKey: "settings.page"); wait(1) },
            // As a real window: before the others or behind the desktop, and never taking the keyboard.
            "front": { on in
                other?.level = on == "off" ? NSWindow.Level(Int(CGWindowLevelForKey(.desktopWindow)) - 1) : .floating
                // On screen for macOS, and next to nothing for whoever sits there.
                // macOS counts no window of an app like this one as seen, so for this it is one with windows.
                if on != "ghost", on != "off" { NSApplication.shared.setActivationPolicy(.accessory) }
                other?.alphaValue = on == "ghost" ? 0.02 : 1
                other?.ignoresMouseEvents = on == "ghost"
                other?.orderFrontRegardless(); wait(1)
            },
            "hide": { _ in other?.orderOut(nil); wait(1) },
            "drawn": { _ in print("  -> \(MacSceneNSView.drawn) pictures of the Mac, window \(other?.occlusionState.contains(.visible) == true ? "seen" : "not seen")") },
            "room": { (controller.window as? DropPanel)?.room = Double($0).map { CGFloat($0) }; controller.close(); wait(0.3); controller.show(); wait(1.5) },
            // As if the pointer were on this button at the foot, by its symbol.
            "light": { NSApplication.shared.appearance = NSAppearance(named: $0 == "off" ? .darkAqua : .aqua); wait(1) },
            "foot": { FootAction.Pose.shared.symbol = $0 == "off" ? nil : $0; wait(1.6) },
            "rows": { settings.processCount = Int($0) ?? 10 },
            "textsize": { settings.uiSize = UISize(rawValue: $0) ?? .medium; wait(1.5) },   // as from Settings, with the panel open
            // The Mac's own zrecover, in place of the made-up answer.
            "realmine": { _ in MineModel.fixture = nil; MineModel.shared.look(now: Date().addingTimeInterval(60)); wait(2) },
            // Turns the Mac by hand for this many seconds, sixty moves a second, and says what it cost.
            "spin": { spin(Double($0) ?? 5, in: controller.window) },
            // Opens the lid this far, in place of the real one.
            "lid": { LidFollower.pretend = Double($0); wait(1.5) },
            // The app's own memory, as Activity Monitor counts it.
            "memory": { _ in print(String(format: "  -> %.1f MB", footprint())) },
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

    private static func scene(in v: NSView?) -> MacSceneNSView? {
        guard let v else { return nil }
        return v as? MacSceneNSView ?? v.subviews.lazy.compactMap { scene(in: $0) }.first
    }
    private static func spin(_ s: Double, in window: NSWindow?) {
        guard let w = window, let v = scene(in: w.contentView) else { return print("  -> no 3D Mac") }
        func send(_ kind: NSEvent.EventType, _ x: Double, _ y: Double) {
            guard let e = NSEvent.mouseEvent(with: kind, location: v.convert(NSPoint(x: x, y: y), to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
            switch kind { case .leftMouseDown: v.mouseDown(with: e); case .leftMouseUp: v.mouseUp(with: e); default: v.mouseDragged(with: e) }
        }
        let used = { () -> Double in var u = rusage(); getrusage(RUSAGE_SELF, &u); return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6 }
        let c = used(), t = monoSeconds(), n = MacSceneNSView.presented
        MacPainter.isCounting = true
        defer { MacPainter.isCounting = false }
        _ = MacSceneNSView.slowest
        send(.leftMouseDown, 100, 100)
        var i = 0.0
        while monoSeconds() - t < s { i += 1; send(.leftMouseDragged, 100 + i * 2, 100 + 20 * sin(i / 20)); wait(1 / 62) }
        send(.leftMouseUp, 100, 100)
        let gone = monoSeconds() - t
        print(String(format: "  -> turning: %.2f%% of a core, %.0f pictures a second on screen, longest wait %.0f ms", (used() - c) / gone * 100, Double(MacSceneNSView.presented - n) / gone, MacSceneNSView.slowest * 1000))
    }
    private static func footprint() -> Double {
        var i = task_vm_info_data_t(), n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let ok = withUnsafeMutablePointer(to: &i) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }
        return ok == KERN_SUCCESS ? Double(i.phys_footprint) / 1_048_576 : 0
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
