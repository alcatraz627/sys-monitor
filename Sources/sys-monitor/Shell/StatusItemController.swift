import AppKit
import Combine
import os

/// Owns the menu-bar `NSStatusItem`, keeps its image in sync with the
/// `MetricsStore`, and routes the button's click to a supplied handler
/// (the panel controller's `toggle`). Holds the Combine subscription
/// that drives per-tick redraws — letting it drop would silently freeze
/// the glyph, which is the kind of silent no-op that's painful to
/// diagnose, so it's stored explicitly.
@MainActor
final class StatusItemController {
    let statusItem: NSStatusItem
    private let store: MetricsStore
    // The three glyph inputs the user can change at runtime. Each has its
    // own setter; any change rebuilds the renderer (cheap — it just
    // re-measures reserved widths) and forces a fresh frame.
    private var cells: [BarCell]
    private var activityArrows: Bool
    private var throughputUnit: ThroughputUnit
    private var thresholds: SeverityThresholds
    private var compactGlyph: Bool
    /// The narrow-menu-bar profile: which cells, and whether to use it at all.
    private var adaptToDisplay: Bool
    private var narrowCells: [BarCell]
    /// Room on the menu bar the glyph is currently drawn on. Recomputed on
    /// screen changes; drives which profile the renderer is built from.
    private var room: MenuBarRoom = .roomy(width: 1440)
    /// False until the first real classification, so the initial resolution is
    /// logged even when it matches the placeholder above.
    private var roomEverResolved = false
    private var renderer: GlyphRenderer
    private var subscription: AnyCancellable?
    private var screenObserver: NSObjectProtocol?
    private var clickTarget: ClickTarget?

    /// Key of the last frame actually drawn — when the next snapshot
    /// would draw the same pixels, skip the NSImage rebuild entirely.
    private var lastRenderKey: String?
    private var lastShown = GlyphRenderer.Shown()
    private var lastDrawn: TimeInterval = 0

    /// On notched Macs the system can silently hide a status item that
    /// doesn't fit the menu bar. Rendering into that void is wasted work,
    /// so rendering pauses while the status window reports itself
    /// occluded. (Sampling continues — the panel must still work.)
    private var glyphOnScreen = true

    private let log = Logger(subsystem: "dev.sys-monitor.menubar", category: "glyph")

    init(
        store: MetricsStore,
        cells: [BarCell] = [.cpu, .mem],
        activityArrows: Bool = true,
        throughputUnit: ThroughputUnit = .bytesPerSec,
        thresholds: SeverityThresholds = .defaults,
        compactGlyph: Bool = false,
        adaptToDisplay: Bool = true,
        // Literal rather than SettingsStore.defaultNarrowBarCells: that is
        // main-actor isolated, and referencing it in a default argument is an
        // error under Swift 6. The real value always comes from settings.
        narrowCells: [BarCell] = [.cpu, .mem],
        onClick: @escaping () -> Void,
        onShowSettings: @escaping () -> Void
    ) {
        self.store = store
        self.cells = cells
        self.activityArrows = activityArrows
        self.throughputUnit = throughputUnit
        self.thresholds = thresholds
        self.compactGlyph = compactGlyph
        self.adaptToDisplay = adaptToDisplay
        self.narrowCells = narrowCells
        self.renderer = GlyphRenderer(cells: cells, activityArrows: activityArrows,
                                      throughputUnit: throughputUnit, thresholds: thresholds,
                                      density: compactGlyph ? .compact : .standard)
        self.statusItem = NSStatusBar.system.statusItem(
            withLength: NSStatusItem.variableLength
        )

        // Paint once immediately so the item has visible width and the
        // user sees `—` rather than an empty slot during the first tick.
        redraw(snapshot: store.snapshot)

        // Hook the button's click. AppKit's target/action wants an
        // `@objc` selector, so we route through a tiny NSObject shim
        // and keep a strong reference to it from here. Left-click
        // toggles the panel; right-click shows a small menu — the
        // standard escape hatch when the panel itself is broken or
        // off-screen.
        let target = ClickTarget(
            handler: onClick,
            onShowSettings: onShowSettings,
            statusItem: statusItem
        )
        self.clickTarget = target
        if let button = statusItem.button {
            button.target = target
            button.action = #selector(ClickTarget.fire)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        subscription = store.$snapshot.sink { [weak self] snap in
            self?.redraw(snapshot: snap)
        }

        // Docking, undocking, or a resolution change moves the menu bar the
        // item lives on. The per-redraw poll would catch it within a tick;
        // this makes it immediate.
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.refreshRoom()
                self.redraw(snapshot: self.store.snapshot)
            }
        }

        // Now that all stored properties are set, hand the click target a
        // way to read the current top consumer for its menu header.
        target.topConsumer = { [weak self] in self?.topConsumerText(orRecorded: true) }
    }

    /// Runtime settings changes. Each updates one input and rebuilds the
    /// renderer; the rebuild is cheap (it re-measures reserved widths) and
    /// resetting `lastRenderKey` guarantees the next frame draws.
    func updateCells(_ cells: [BarCell]) {
        self.cells = cells
        rebuildRenderer()
    }
    func updateActivityArrows(_ on: Bool) {
        self.activityArrows = on
        rebuildRenderer()
    }
    func updateThroughputUnit(_ unit: ThroughputUnit) {
        self.throughputUnit = unit
        rebuildRenderer()
    }
    func updateThresholds(_ t: SeverityThresholds) {
        self.thresholds = t
        rebuildRenderer()
    }
    func updateCompactGlyph(_ on: Bool) {
        self.compactGlyph = on
        rebuildRenderer()
    }

    func updateAdaptToDisplay(_ on: Bool) {
        self.adaptToDisplay = on
        rebuildRenderer()
    }
    func updateNarrowCells(_ cells: [BarCell]) {
        self.narrowCells = cells
        rebuildRenderer()
    }

    /// Which cells and density to draw, given the menu bar we are on. A
    /// notched laptop gets the narrow profile at compact density; anything
    /// roomier gets the user's chosen glyph unchanged, because the reason
    /// for this is the 664 pt strip, not a preference for smaller.
    private var activeProfile: (cells: [BarCell], density: GlyphDensity) {
        if adaptToDisplay, room.isNarrow { return (Self.kept(cells, there: narrowCells), .compact) }
        return (cells, compactGlyph ? .compact : .standard)
    }

    /// The readings for a notched display: those kept for it that are switched on
    /// at all, or the first one when none is.
    static func kept(_ cells: [BarCell], there: [BarCell]) -> [BarCell] {
        let both = cells.filter(there.contains)
        return both.isEmpty ? Array(cells.prefix(1)) : both
    }

    /// Rebuild the renderer from the active profile. Does not draw, so it is
    /// safe to call from inside `redraw`.
    private func remakeRenderer() {
        let profile = activeProfile
        renderer = GlyphRenderer(cells: profile.cells, activityArrows: activityArrows,
                                 throughputUnit: throughputUnit, thresholds: thresholds,
                                 density: profile.density)
        lastRenderKey = nil
    }

    private func rebuildRenderer() {
        remakeRenderer()
        redraw(snapshot: store.snapshot)
    }

    /// Re-read which display the item sits on and rebuild only if the answer
    /// changed. Called from `redraw`, so it must never draw: moving between
    /// displays with identical parameters posts no notification, which is why
    /// this is polled rather than purely event-driven.
    private func refreshRoom() {
        let screen = MenuBarRoom.screenFor(window: statusItem.button?.window)
        let next = MenuBarRoom.classify(screen)
        guard next != room || !roomEverResolved else { return }
        let was = room
        room = next
        // notice, not info: info is memory-only, and this is the one decision
        // that cannot be reproduced from a unit test, so it has to survive
        // into `log show` on whatever display the user was actually on.
        log.notice("""
            menu bar room \(self.roomEverResolved ? "changed" : "resolved", privacy: .public): \
            \(String(describing: was), privacy: .public) -> \
            \(String(describing: next), privacy: .public) \
            on \(screen?.localizedName ?? "no screen", privacy: .public) \
            (window.screen was \(self.statusItem.button?.window?.screen == nil ? "nil" : "set", privacy: .public))
            """)
        roomEverResolved = true
        remakeRenderer()
    }

    private func redraw(snapshot: MetricsSnapshot) {
        guard let button = statusItem.button else { return }
        refreshRoom()

        // Skip drawing while the status window reports itself occluded
        // (hidden by menu-bar overflow on notched Macs, etc.).
        // `occlusionState` is the AppKit-native signal; the classic
        // CGWindowList technique is unusable for status items on modern
        // macOS — the window is absent from even the app's own on-screen
        // list query, and `windowNumber` reads as 2^32. A nil window
        // (first paint, before AppKit materializes it) counts as visible
        // so the initial frame always lands.
        let occluded = button.window.map { !$0.occlusionState.contains(.visible) } ?? false
        if occluded {
            if glyphOnScreen {
                glyphOnScreen = false
                log.info("status item occluded — pausing glyph renders")
            }
            return
        }
        if !glyphOnScreen {
            glyphOnScreen = true
            lastRenderKey = nil      // force a fresh frame on return
            log.info("status item visible again — resuming renders")
        }

        let key = renderer.renderKey(snapshot: snapshot)
        if key == lastRenderKey {
            log.debug("render skipped (identical frame)")
            return
        }
        // While the panel is open beside it, the two must show the same figure.
        let panelClosed = snapshot.apps.isEmpty
        let shown = renderer.shown(snapshot), now = ProcessInfo.processInfo.systemUptime
        if panelClosed, lastRenderKey != nil, !shown.differs(from: lastShown, age: now - lastDrawn) { return }
        lastShown = shown
        lastDrawn = now
        lastRenderKey = key
        button.image = renderer.render(snapshot: snapshot)
        var a11y = renderer.accessibilityValue(snapshot: snapshot)
        if let top = topConsumerText() { a11y = "Busiest: \(top). " + a11y }
        // Without a label VoiceOver names the icon "status menu", not the app.
        button.setAccessibilityLabel("sys-monitor")
        button.setAccessibilityValue(a11y)
        // One line of state for the pointer. The status item is an ordinary
        // button, so this is the one place a real tooltip can show.
        let glance = renderer.tooltipValue(snapshot: snapshot)
        button.toolTip = glance.isEmpty ? nil : glance
    }

    /// The app using the most CPU, or nil when nothing says. With the panel
    /// closed no process is being read, so it comes from the last minute of
    /// history.
    private func topConsumerText(orRecorded: Bool = false) -> String? {
        if let top = store.snapshot.apps.first {
            return top.cores >= 0.05 ? Self.cores(top.name, top.cores) : nil
        }
        guard orRecorded, let last = HistoryStore().load(since: Date().addingTimeInterval(-180)).last,
              let top = last.who.first else { return nil }
        return Self.cores(top.n, top.c / Double(max(last.span, 1)))
    }

    static func cores(_ name: String, _ n: Double) -> String { String(format: "%@  %.1f cores", name, n) }
}

/// AppKit target/action only accepts `@objc` selectors on `NSObject`
/// subclasses, so we route the SwiftUI/Swift-closure click handlers
/// through this minimal shim. Lives as long as the StatusItemController.
/// Left-click runs the toggle handler; right-click pops a context menu.
@MainActor
private final class ClickTarget: NSObject {
    private let handler: () -> Void
    private let onShowSettings: () -> Void
    private weak var statusItem: NSStatusItem?
    /// Returns the busiest app for the menu header, or nil when unknown. Set after init (capturing the owner
    /// during init would reference self before it's fully initialized).
    var topConsumer: (() -> String?)?

    init(
        handler: @escaping () -> Void,
        onShowSettings: @escaping () -> Void,
        statusItem: NSStatusItem
    ) {
        self.handler = handler
        self.onShowSettings = onShowSettings
        self.statusItem = statusItem
    }

    @objc func fire() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showMenu()
        } else {
            handler()
        }
    }

    private func showMenu() {
        guard let button = statusItem?.button else { return }
        let menu = NSMenu()
        // The busiest app, shown when it is known.
        if let top = topConsumer?() {
            let header = NSMenuItem(title: top, action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
            menu.addItem(.separator())
        }
        let settings = NSMenuItem(
            title: "Settings…", action: #selector(menuShowSettings), keyEquivalent: ""
        )
        settings.target = self
        menu.addItem(settings)
        menu.addItem(.separator())
        let quit = NSMenuItem(
            title: "Quit sys-monitor", action: #selector(menuQuit), keyEquivalent: ""
        )
        quit.target = self
        menu.addItem(quit)
        menu.popUp(
            positioning: nil,
            at: NSPoint(x: 0, y: button.bounds.maxY + 4),
            in: button
        )
    }

    @objc private func menuShowSettings() { onShowSettings() }
    @objc private func menuQuit() { NSApp.terminate(nil) }
}
