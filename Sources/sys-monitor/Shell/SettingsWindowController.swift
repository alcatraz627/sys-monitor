import AppKit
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

    init(settings: SettingsStore, onWillOpen: @escaping () -> Void) {
        self.settings = settings
        self.onWillOpen = onWillOpen
    }

    func show() {
        onWillOpen()    // tell the panel controller to dismiss its dropdown

        if window == nil {
            let host = NSHostingController(
                rootView: SettingsView().environmentObject(settings)
            )
            let w = NSWindow(contentViewController: host)
            w.title = "sys-monitor Settings"
            // The sidebar's translucent material runs up under a see-through
            // title bar, the way System Settings looks.
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            // The page heading takes the title's place, as in System Settings;
            // the title still names the window in Mission Control and menus.
            w.titleVisibility = .hidden
            DockPresence.decorate(w)
            w.setContentSize(NSSize(width: 720, height: 540))
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            window = w
        }
        DockPresence.windowOpened()
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        DockPresence.windowClosed()
    }
}
