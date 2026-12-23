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
        for step in steps.split(separator: ";").map({ $0.trimmingCharacters(in: .whitespaces) }) where !step.isEmpty {
            let words = step.split(separator: " ", maxSplits: 1).map(String.init)
            let rest = words.count > 1 ? words[1] : ""
            switch words[0] {
            case "open":  controller.show(); wait(1)
            case "settings":
                let w = DropPanel(contentRect: NSRect(x: 60, y: 60, width: 780, height: 620), styleMask: [.borderless], backing: .buffered, defer: false)
                w.contentViewController = NSHostingController(rootView: SettingsView().environmentObject(settings).environmentObject(store))
                w.setContentSize(NSSize(width: 780, height: 620))
                w.hideBehindDesktop()
                other = w
                wait(1)
            case "room":  (controller.window as? DropPanel)?.room = Double(rest).map { CGFloat($0) }; controller.close(); controller.show(); wait(1.5)
            case "wait":  wait(Double(rest) ?? 1)
            case "blank": break
            case "close": controller.close()
            case "rows": settings.processCount = Int(rest) ?? 10
            case "textsize": settings.uiSize = UISize(rawValue: rest) ?? .medium; controller.close(); controller.show(); wait(1)
            case "tight": controller.panelState.tight = true
            case "cost":
                let from = cpuSeconds(), s = Double(rest) ?? 5
                wait(s)
                print(String(format: "  -> %.2f%% of a core", (cpuSeconds() - from) / s * 100))
            case "type":  for c in rest { press(controller, String(c), []); wait(0.05) }
            // Pressed with no time to redraw in between, as on a busy Mac.
            case "burst":
                for k in rest.split(separator: ",").map(String.init) {
                    press(controller, k.hasPrefix("cmd ") ? String(k.dropFirst(4)) : k, k.hasPrefix("cmd ") ? .command : [])
                }
            case "key":
                let command = rest.hasPrefix("cmd ")
                press(controller, command ? String(rest.dropFirst(4)) : rest, command ? .command : [])
            case "click":
                let xy = rest.split(separator: ",").compactMap { Double($0) }
                if xy.count == 2 { click(controller, xy[0], xy[1]) }
            case "pin": controller.panelState.isPinned = rest != "off"
            case "clickwindow": clickAppWindow()
            case "scroll":
                if let w = target(controller), let n = Int32(rest),
                   let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -n, wheel2: 0, wheel3: 0) {
                    // Aimed at the list, which is low in the window.
                    let at = w.convertPoint(toScreen: NSPoint(x: w.frame.width / 2, y: 170))
                    cg.location = CGPoint(x: at.x, y: (NSScreen.screens.first?.frame.height ?? 0) - at.y)
                    if let e = NSEvent(cgEvent: cg) { w.contentView?.hitTest(NSPoint(x: w.frame.width / 2, y: 170))?.scrollWheel(with: e) }
                }
            case "drag":
                let n = rest.split(separator: ",").compactMap { Double($0) }
                // A height below zero is counted from the foot as it is seen, where the grip is.
                if n.count == 4, let w = target(controller) {
                    let foot = (w as? DropPanel)?.foot ?? 0
                    drag(controller, from: (n[0], n[1] < 0 ? w.frame.height - foot + n[1] : n[1]), by: (n[2], n[3]))
                }
            case "double":   // on the foot
                if let w = controller.window as? DropPanel,
                   let e = NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: w.frame.width / 2, y: w.foot + 4), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 2, pressure: 1) { w.sendEvent(e) }
            case "glow":
                (controller.window as? DropPanel)?.edge?.light(rest == "foot" ? .bottom : [], over: rest != "off")
            case "size":
                // What is seen: the clear room under the panel is left out.
                print("  -> \(target(controller).map { "\(Int($0.frame.width)) x \(Int($0.frame.height - (($0 as? DropPanel)?.foot ?? 0)))" } ?? "none")")
            case "shot":
                if let w = target(controller) { shoot(w, "\(dir)/\(rest).png") }
            default: print("unknown step: \(step)"); return 1
            }
            wait(0.5)
            let s = controller.panelState
            print("\(step)  |  \(controller.window?.isVisible == true ? "open" : "CLOSED"), \(settings.listView.rawValue), by \(settings.defaultSort.rawValue), search \"\(s.search)\", row \(s.selected.map(String.init) ?? "none")")
        }
        controller.close()
        PauseModel.shared.resumeAll()
        sampler.shutdown()
        return 0
    }

    private static var other: NSWindow?
    private static func target(_ c: PanelController) -> NSWindow? { other ?? c.window }

    private static func cpuSeconds() -> Double {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
    }

    private static func wait(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }

    private static let codes: [String: (UInt16, String)] = [
        "esc": (53, "\u{1b}"), "return": (36, "\r"), "up": (126, "\u{F700}"), "down": (125, "\u{F701}"), "delete": (51, "\u{7f}"),
    ]

    private static func press(_ c: PanelController, _ name: String, _ mods: NSEvent.ModifierFlags) {
        guard let w = target(c) else { return }
        let (code, text) = codes[name] ?? (0, name)
        for kind in [NSEvent.EventType.keyDown, .keyUp] {
            guard let e = NSEvent.keyEvent(with: kind, location: .zero, modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: w.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text,
                                           isARepeat: false, keyCode: code) else { continue }
            if kind == .keyDown, other == nil ? c.handle(e) : w.performKeyEquivalent(with: e) { continue }
            w.sendEvent(e)
        }
    }

    private static func click(_ c: PanelController, _ x: Double, _ y: Double) {
        guard let w = target(c) else { return }
        let at = NSPoint(x: x, y: w.frame.height - y)
        for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let e = NSEvent.mouseEvent(with: kind, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { continue }
            w.sendEvent(e)
            wait(0.05)
        }
    }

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

    private static func drag(_ c: PanelController, from: (Double, Double), by: (Double, Double)) {
        guard let w = target(c) else { return }
        // Measured from the top on the screen, because the window itself may grow.
        let top = w.frame.maxY, edge = (w as? DropPanel)?.edge
        defer { edge?.pointer = { NSEvent.mouseLocation } }
        func send(_ kind: NSEvent.EventType, _ part: Double) {
            let y = top - (from.1 + by.1 * part) - w.frame.minY
            let at = w.convertPoint(toScreen: NSPoint(x: from.0 + by.0 * part, y: y))
            edge?.pointer = { at }
            guard let e = NSEvent.mouseEvent(with: kind, location: NSPoint(x: from.0 + by.0 * part, y: y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
            w.sendEvent(e)
            wait(0.04)
        }
        send(.leftMouseDown, 0)
        for i in 1...10 { send(.leftMouseDragged, Double(i) / 10) }
        send(.leftMouseUp, 1)
    }

    private static func shoot(_ w: NSWindow, _ file: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x", "-o", "-l", "\(w.windowNumber)", file]
        try? p.run()
        while p.isRunning { wait(0.02) }
    }
}
