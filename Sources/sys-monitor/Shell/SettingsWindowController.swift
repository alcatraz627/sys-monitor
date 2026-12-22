import AppKit
import ClaudeMacKit
import Combine
import SwiftUI

/// Owns the settings window. The panel closes first, because the dropdown
/// would otherwise float above the new window and steal clicks. While the
/// window is open the app joins the Dock and the app switchers, and it leaves
/// them when the window closes.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let settings: SettingsStore
    private let onWillOpen: () -> Void
    private var window: NSWindow?
    private let live: MetricsStore
    /// What the previews draw from. Fed only while the window is open.
    private let shown = MetricsStore()
    private var feed: AnyCancellable?

    init(settings: SettingsStore, store: MetricsStore, onWillOpen: @escaping () -> Void) {
        self.settings = settings
        self.live = store
        self.onWillOpen = onWillOpen
    }

    func show() {
        onWillOpen()    // tell the panel controller to dismiss its dropdown

        if window == nil {
            let host = NSHostingController(
                rootView: SettingsView().environmentObject(settings).environmentObject(shown)
            )
            let w = NSWindow(contentViewController: host)
            w.title = "sys-monitor Settings"
            // The sidebar's translucent material runs up under a see-through
            // title bar, the way System Settings looks.
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            DockPresence.decorate(w)
            w.setContentSize(NSSize(width: 780.pt, height: 620.pt))
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.setFrameAutosaveName("settings-window")
            // On the screen under the pointer; the main one may be asleep.
            let under = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }
            if let v = (under ?? NSScreen.main)?.visibleFrame {
                w.setFrameOrigin(NSPoint(x: v.midX - w.frame.width / 2, y: v.midY - w.frame.height / 2))
            } else { w.center() }
            window = w
        }
        feed = live.$snapshot.sink { [weak shown] in shown?.snapshot = $0 }
        DockPresence.windowOpened()
        window?.makeKeyAndOrderFront(nil)
        // Nothing starts with a focus ring: on a page of tabs it reads as a
        // second lit tab. Tab still walks the controls.
        DispatchQueue.main.async { [weak self] in self?.window?.makeFirstResponder(nil) }
    }

    func windowWillClose(_ notification: Notification) {
        feed = nil
        // Let go of the window, so a closed Settings holds no memory.
        window?.contentViewController = nil
        window = nil
        DockPresence.windowClosed()
    }
}
