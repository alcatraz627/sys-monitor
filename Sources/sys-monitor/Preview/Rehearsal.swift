import AppKit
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
/// `settings` the steps go to a Settings window instead.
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
        wait(4)
        // The real choices of page and search are put back afterwards.
        let kept = ["settings.page", "settings.docs", "settings.search"].map { ($0, UserDefaults.standard.object(forKey: $0)) }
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
            case "wait":  wait(Double(rest) ?? 1)
            case "type":  for c in rest { press(controller, String(c), []); wait(0.05) }
            case "key":
                let command = rest.hasPrefix("cmd ")
                press(controller, command ? String(rest.dropFirst(4)) : rest, command ? .command : [])
            case "click":
                let xy = rest.split(separator: ",").compactMap { Double($0) }
                if xy.count == 2 { click(controller, xy[0], xy[1]) }
            case "shot":
                if let w = target(controller) { shoot(w, "\(dir)/\(rest).png") }
            default: print("unknown step: \(step)"); return 1
            }
            wait(0.5)
            let s = controller.panelState
            print("\(step)  |  \(controller.window?.isVisible == true ? "open" : "CLOSED"), \(settings.listView.rawValue), by \(settings.defaultSort.rawValue), search \"\(s.search)\", row \(s.selected.map(String.init) ?? "none")")
        }
        controller.close()
        sampler.shutdown()
        return 0
    }

    private static var other: NSWindow?
    private static func target(_ c: PanelController) -> NSWindow? { other ?? c.window }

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

    private static func shoot(_ w: NSWindow, _ file: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x", "-o", "-l", "\(w.windowNumber)", file]
        try? p.run()
        while p.isRunning { wait(0.02) }
    }
}
