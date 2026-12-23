import AppKit
import ClaudeMacKit
import SwiftUI

/// Borderless, status-bar-level dropdown panel.
///
/// `canBecomeKey` is overridden to `true` so SwiftUI controls inside
/// (scroll, sort toggle, hover) receive routed events. `canBecomeMain`
/// stays `false` and the style mask keeps `.nonactivatingPanel` set, so
/// taking key does NOT activate the app — the Dock stays empty and we
/// stay an `.accessory` agent.
///
/// Dismissal channels: the click-outside `NSEvent` monitor, Escape (via
/// `cancelOperation`), and the controller's occlusion / Space-change
/// observers. `resignKey` deliberately is NOT one of them — it also
/// fires on Settings window activation, which must keep the panel's
/// state machine out of the way rather than racing it.
final class DropPanel: NSPanel {
    override var canBecomeKey: Bool  { true }
    override var canBecomeMain: Bool { false }

    private var believesItIsKey = false
    override var isKeyWindow: Bool { believesItIsKey || super.isKeyWindow }

    /// For `Rehearsal`: shown where nobody sees it, without taking the keyboard.
    func hideBehindDesktop() {
        believesItIsKey = true
        level = NSWindow.Level(Int(CGWindowLevelForKey(.desktopWindow)) - 1)
        orderFront(nil)
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: self)
    }

    /// Invoked on Escape. AppKit routes `cancelOperation` here whenever
    /// no view in the responder chain claims the key — including from
    /// the search field, which is the decided behavior: Esc always
    /// closes the panel, never just clears the filter.
    var onCancel: (() -> Void)?
    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }

    /// The edge its foot is dragged by. It hangs below what is seen, so the
    /// window is that much taller than the panel looks.
    private(set) var edge: ResizeEdge?
    var foot: CGFloat { edge == nil ? 0 : ResizeEdge.outside }
    /// Everything below the rows of buttons drags: the grip and the room under it.
    static var gripHeight: CGFloat { 12.pt + DesignTokens.Space.s }

    /// Fills the panel, with the edge round it.
    func hold<V: View>(_ host: NSHostingController<V>) {
        let edge = ResizeEdge(host.view, parts: .bottom)
        // The list would rather show every row; the window's height wins.
        host.view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        shortest = { [weak host, weak self] in
            guard let host, let self else { return 0 }
            return host.sizeThatFits(in: CGSize(width: self.frame.width, height: 1)).height + self.foot
        }
        let holder = NSViewController()
        holder.view = edge
        holder.addChild(host)
        contentViewController = holder
        self.edge = edge
        measureEdge()
    }
    /// The least the content can be drawn in: every section, and a few rows of
    /// a list that scrolls.
    private var shortest: () -> CGFloat = { 0 }
    /// Someone set the height. The list then scrolls inside it, where it would
    /// otherwise have all its rows in sight.
    var heightIsChosen = false
    /// The height that shows everything, or the least one when it was chosen.
    var needed: CGFloat { heightIsChosen ? shortest() : contentViewController?.view.fittingSize.height ?? 0 }

    func measureEdge() {
        edge?.cornerRadius = 10.pt
        edge?.reach = Self.gripHeight
    }
    override func orderOut(_ sender: Any?) {
        super.orderOut(sender)
        edge?.light([], over: false)   // a panel that goes from under the pointer is not told it left
    }

    /// `.resizable` would bring AppKit's double-click-to-zoom with it. On a dropdown anchored to
    /// a status item that is never wanted: a double click anywhere in the
    /// panel re-framed it against min/max and dropped it in the screen centre.
    /// A dropdown hangs from the menu bar, so its top edge is the fixed one.
    ///
    /// AppKit's origin is the bottom-left, and `anchor()` computes it once from
    /// the height it sees. When SwiftUI later grows the window to fit an opened
    /// section, the origin stays and the top edge climbs past the menu bar, so
    /// AppKit shoves the whole window back onto the screen. That shove is what
    /// reads as the panel snapping to the middle of the display.
    ///
    /// Set once the controller has positioned the panel. Every later resize
    /// then grows downward from the same top edge.
    var keepsTopEdge = false

    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        var r = frameRect
        if keepsTopEdge, !inLiveResize, frame.height > 0, r.height != frame.height {
            r.origin.y = frame.maxY - r.height
        }
        super.setFrame(r, display: flag)
    }

    /// Never be shorter than the content.
    ///
    /// SwiftUI lays the panel out at its natural height and centres it when the
    /// window is shorter, so a window a few points short does not compress: it
    /// cuts the CPU header off the top and the footer and the resize grip off the
    /// bottom, and it takes the corner radius with them, because the rounded
    /// shape belongs to the content and its corners end up outside the window.
    /// That is what shipped, and `--probe-resize` could not see it: its content
    /// check asserts content >= window, which an oversized content satisfies.
    ///
    /// Growing only, up to the screen. A section that closes leaves the room behind rather than
    /// snapping the window shut under the pointer.
    var fitsContentHeight = false

    private var isFittingContent = false

    /// Asking SwiftUI for the content's height costs a full layout, and asking
    /// on every frame of every animation was a third of the open panel's CPU.
    /// So it is asked once after each reading, and for a moment after a section
    /// opens or closes, while its height is still moving.
    private var fitPending = true
    private var fitUntil: TimeInterval = 0

    func contentMayHaveChanged(settling: Bool = false) {
        fitPending = true
        if settling { fitUntil = CACurrentMediaTime() + 0.6 }
        contentView?.needsLayout = true
    }

    /// The screen it hangs on, set before it is moved there: until then
    /// `screen` still names the one it was last on.
    var hangsOn: NSScreen?
    /// The tallest it may be, a little clear of the menu bar and the edge.
    var ceiling: CGFloat { (room ?? (hangsOn ?? screen).map { $0.visibleFrame.height - 12 }).map { $0 + foot } ?? maxSize.height }
    /// A screen this tall, for `Rehearsal`.
    var room: CGFloat?
    /// The content does not fit the screen at any size of window.
    var onTooTall: (() -> Void)?

    func fitToContentHeight() {
        guard fitsContentHeight, !inLiveResize, !isFittingContent else { return }
        // The ceiling is the screen, not `maxSize`. AppKit does not apply
        // maxSize to a programmatic setFrame, so the window already grows past
        // 900 on a tall display and the constant was describing nothing. What
        // it must never do is grow past what the display can show, which only
        // moves the clip from the window to the screen edge.
        let natural = needed
        if natural > ceiling + 0.5 { onTooTall?() }
        let need = min(natural, ceiling)
        // Before its sections scroll, the content itself can hold the window taller than the screen.
        guard need > frame.height + 0.5 || frame.height > ceiling + 0.5 else { return }
        isFittingContent = true
        defer { isFittingContent = false }
        var r = frame
        let height = max(need, min(frame.height, ceiling))
        r.origin.y = r.maxY - height
        r.size.height = height
        setFrame(r, display: true)
    }

    /// AppKit runs this once per update cycle for a window that needs layout,
    /// which is the point at which SwiftUI has published a new content size and
    /// `fittingSize` is answerable. Doing the fit here rather than on a metrics
    /// tick means an expanded section is measured on the pass that expanded it.
    override func layoutIfNeeded() {
        super.layoutIfNeeded()
        guard fitPending || CACurrentMediaTime() < fitUntil else { return }
        fitPending = false
        fitToContentHeight()
    }
}
