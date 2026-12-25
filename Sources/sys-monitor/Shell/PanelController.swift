import AppKit
import SwiftUI
import Combine
import os

/// Shared panel-session state the SwiftUI content can both read and
/// mutate. Pinning lives here rather than in SettingsStore because it's
/// a session gesture, not a persisted preference — it resets when the
/// panel is explicitly closed.
@MainActor
final class PanelState: ObservableObject {
    /// While pinned, the panel ignores click-outside, Escape, and
    /// Space-change dismissal — only the menu-bar icon (or unpinning)
    /// closes it. Occlusion demotes the sampling tier instead of
    /// dismissing, and screen lock still closes unconditionally.
    @Published var isPinned = false
    /// The row the keyboard is on, by pid.
    @Published var selected: Int32?
    /// Someone can see the panel. A loop drawn by SwiftUI runs on in a window that
    /// is closed or covered, so anything that loops is drawn only while this is true.
    @Published var seen = false
    /// The sections alone are taller than this screen, so they scroll.
    @Published var tight = false
    /// The search text, held here so Escape can clear it before it closes.
    @Published var search = ""
    /// The find box is open with nothing in it yet.
    @Published var finding = false
    var findShown: Bool { finding || !search.isEmpty }
    /// Clears the search and puts the box away.
    func endFind() { search = ""; finding = false }
    /// The networks in use, in the order they were seen. One that falls quiet
    /// keeps its line, and so does closing the panel, so the sections below
    /// do not jump.
    @Published var networks: [String] = []
    /// Goes up when the search field should take the keyboard.
    @Published var findRequests = 0
    let keys = PassthroughSubject<PanelKeys, Never>()
    /// Opened by a link, which any program or web page can send. Until a section is
    /// opened by hand, the panel shows what it has and starts no long work.
    var openedByLink = false
    /// The search the rows on screen answer. It trails `search` by a redraw.
    var shownSearch = ""
}

/// Owns the dropdown panel and the click-outside event monitor.
///
/// Click handler (`toggle`) is wired by the status-item controller's button
/// target/action. On open, the panel anchors below the menu-bar item on
/// the screen that holds it, becomes key, and a global `NSEvent` monitor
/// listens for clicks outside the panel to dismiss. On close, the monitor
/// is removed.
@MainActor
final class PanelController {

    private let store: MetricsStore
    private let settings: SettingsStore
    private let coordinator: SamplingCoordinator
    private weak var statusItem: NSStatusItem?
    private var panel: DropPanel?
    private var clickMonitors: [Any] = []
    private var keyMonitor: Any?
    private var occlusionObserver: NSObjectProtocol?
    private var spaceObserver: NSObjectProtocol?
    private var resizeObserver: NSObjectProtocol?
    let panelState = PanelState()
    private var isPinned: Bool { panelState.isPinned }
    private let log = Logger(subsystem: "dev.sys-monitor.menubar", category: "panel")

    /// Set after construction by the AppDelegate so the panel's "Settings…"
    /// footer button has somewhere to dispatch. Captured weakly inside the
    /// SwiftUI view so a dead controller doesn't keep settings alive.
    var onShowSettings: (() -> Void)?
    /// Opens Settings on the list of keys.
    var onShowKeys: (() -> Void)?

    private var pinSync: AnyCancellable?
    private var sizeFeed: AnyCancellable?

    /// What the panel's views observe. It receives readings only while the
    /// panel is on screen. Observing the live store directly made a closed
    /// panel lay itself out and redraw on every tick, which measured about
    /// 13% of a core in bursts for a window nobody could see.
    private let panelStore = MetricsStore()
    private var panelFeed: AnyCancellable? { didSet { panelState.seen = panelFeed != nil } }
    private var sectionFeed: AnyCancellable?
    let history = HistoryModel()
    /// Reads the newest minute into the day view. Runs only while open.
    private var historyTimer: Timer?

    init(store: MetricsStore, settings: SettingsStore, coordinator: SamplingCoordinator) {
        self.store = store
        self.settings = settings
        self.coordinator = coordinator
        // Pin state round-trips through settings so it survives relaunch.
        panelState.isPinned = settings.panelPinned
        pinSync = panelState.$isPinned.dropFirst().sink { [weak settings] pinned in
            settings?.panelPinned = pinned
        }
        // Published before the change lands, so wait for it.
        sizeFeed = settings.$uiSize.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.resized() }
    }

    /// Close the panel without dismissing-via-event. Used by the settings
    /// flow so the dropdown gets out of the way before the settings window
    /// opens.
    func close() {
        MineModel.shared.panelClosed()
        SensorModel.shared.stop()
        SensorModel.shared.isClose = false
        SensorDay.shared.close()
        MacStage.shared.reset()
        // The pin deliberately SURVIVES close: it's the user's standing
        // preference for how the panel behaves, and resetting it here
        // would force re-pinning on every open.
        removeClickMonitor()
        if let m = keyMonitor { NSEvent.removeMonitor(m); keyMonitor = nil }
        typedAhead = false
        panelState.selected = nil
        panelState.openedByLink = false
        removeVisibilityObservers()
        panel?.orderOut(nil)
        panelFeed = nil
        sectionFeed = nil
        historyTimer?.invalidate()
        historyTimer = nil
        coordinator.enterIdleTier()
    }

    /// The status-item controller passes its `NSStatusItem` in so we can
    /// position the panel relative to its button on every open.
    func bind(statusItem: NSStatusItem) {
        self.statusItem = statusItem
    }

    /// Open the panel if it is closed. A second launch of the app asks for this.
    func show() { if !isVisible { open() } }

    /// Opens the panel where a link points: a section, a stretch of the history,
    /// or a search for an app.
    func show(section: SettingsStore.PanelSection?, range: HistoryModel.Range? = nil, at moment: Int? = nil, find name: String? = nil) {
        panelState.openedByLink = true
        if let range { history.range = range }
        history.pointed = moment
        if let section { settings.openSection(section) }
        show()
        if let name {
            // A project's row names only its two largest apps, so a search there can miss this one.
            if settings.listView == .projects { settings.listView = .apps }
            if !settings.listView.hasRows { settings.listView = .processes }
            panelState.search = name
        }
    }

    /// Opens the panel, or closes it if it is open.
    func toggle() { if isVisible { close() } else { open() } }

    /// A press on the menu bar icon.
    func iconPressed() {
        // The press that closed the panel as an outside click was on the icon after all.
        if !isVisible, ProcessInfo.processInfo.systemUptime - closedByClickAt < 0.4 { return }
        toggle()
    }
    var closedByClickAt: TimeInterval = -1

    /// The icon is in a menu bar, so there is something to hang the panel from.
    var iconIsPlaced: Bool { statusItem?.button?.window?.screen != nil }

    /// Set by `Rehearsal`: the panel stays out of sight and leaves the keyboard
    /// with whoever has it.
    var rehearsing = false
    var window: NSWindow? { panel }

    private var isVisible: Bool { panel?.isVisible == true }

    /// Hands every reading to the panel, starting with the current one. A panel
    /// nobody can see gets none, so it draws nothing.
    private func feed(_ panel: DropPanel) {
        panelFeed = store.$snapshot.sink { [weak panelStore, weak panel] snap in
            panelStore?.snapshot = snap
            panel?.contentMayHaveChanged()
        }
    }

    private func open() {
        let panel = panel ?? makePanel()
        self.panel = panel
        // Start feeding the panel before it is shown. A sink on a published
        // value fires at once with the current reading, so the first frame is
        // already up to date.
        feed(panel)
        panelState.tight = false
        panel.onTooTall = { [weak panelState, weak panel] in
            // Not during the layout pass that found it out.
            DispatchQueue.main.async {
                guard panelState?.tight == false else { return }
                panelState?.tight = true
                panel?.contentMayHaveChanged(settling: true)
            }
        }
        let opened = settings.$expandedSections.map { _ in () }.dropFirst(), over = settings.$sensorSections.map { _ in () }.dropFirst(), tab = settings.$listView.map { $0 == .sensors }.removeDuplicates().map { _ in () }.dropFirst()
        sectionFeed = opened.merge(with: over, tab).sink { [weak self, weak panel] _ in
            // Published before the change lands, so wait for it.
            DispatchQueue.main.async {
                self?.panelState.tight = false
                panel?.contentMayHaveChanged(settling: true)
            }
        }
        history.load()
        let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.history.load() }
        }
        timer.tolerance = 10
        RunLoop.main.add(timer, forMode: .common)
        historyTimer = timer
        // The height the owner chose. A section opened last time may have grown
        // the window past it.
        panel.hangsOn = screenToUse()
        panel.setContentSize(NSSize(width: PanelRootView.width, height: startHeight(panel)))
        anchor(panel: panel)
        // Fades in where it hangs. The window itself never moves, so nothing
        // is laid out for the sake of the effect.
        panel.alphaValue = Motion.reduced ? 1 : 0
        if rehearsing { panel.hideBehindDesktop() } else { panel.makeKeyAndOrderFront(nil) }
        panel.makeFirstResponder(nil)
        if !Motion.reduced {
            NSAnimationContext.runAnimationGroup { c in
                c.duration = Motion.fastTime
                c.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0, 0, 1)
                panel.animator().alphaValue = 1
            }
        }
        // Anchoring used the persisted height. If the content needs more, grow
        // now rather than showing a clipped first frame and correcting on the
        // next layout pass.
        panel.fitToContentHeight()
        coordinator.enterOpenTier()
        installClickMonitor()
        // Out of sight, being covered means nothing.
        guard !rehearsing else { return }
        installKeyMonitor()
        installVisibilityObservers(panel: panel)
    }

    // MARK: - Visibility-driven dismiss

    /// Close when the panel stops being visible without a click: a Space
    /// switch, Mission Control, or anything that occludes it. The panel is
    /// dismissed (not kept marooned on the old Space) and the open tier —
    /// the expensive one — ends with it. Without this, a keyboard Space
    /// switch left full process enumeration running until the next click
    /// anywhere happened to reach the global monitor.
    private func installVisibilityObservers(panel: DropPanel) {
        removeVisibilityObservers()
        occlusionObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification,
            object: panel, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let p = self.panel, p.isVisible else { return }
                let visible = p.occlusionState.contains(.visible)
                if self.isPinned {
                    // Pinned: never dismiss for visibility — but stop
                    // paying open-tier cost into an invisible panel, and
                    // resume when it can be seen again.
                    if visible {
                        self.coordinator.enterOpenTier()
                        self.feed(p)
                        self.log.info("pinned panel visible again -> open tier")
                    } else {
                        self.coordinator.enterIdleTier()
                        self.panelFeed = nil
                        self.log.info("pinned panel occluded -> idle tier (kept open)")
                    }
                } else if !visible {
                    self.log.info("panel occluded -> closing (demote to idle tier)")
                    self.close()
                }
            }
        }
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isVisible, !self.isPinned else { return }
                self.log.info("active Space changed -> closing panel")
                self.close()
            }
        }
    }

    private func removeVisibilityObservers() {
        if let o = occlusionObserver { NotificationCenter.default.removeObserver(o) }
        if let o = spaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(o) }
        occlusionObserver = nil
        spaceObserver = nil
    }


    // MARK: - Build

    private func makePanel() -> DropPanel {
        let panel = DropPanel(
            contentRect: NSRect(x: 0, y: 0, width: PanelRootView.width,
                                height: SettingsStore.usualPanelHeight.pt),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .statusBar
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.backgroundColor = .clear
        panel.hasShadow = true

        let root = PanelRootView(
            history: history,
            onShowSettings: { [weak self] in self?.onShowSettings?() },
            onShowSafeguard: { [weak self] in
                SettingsPage.safeguard.choose()
                self?.onShowSettings?()
            },
            onShowMac: { [weak self] in
                SettingsPage.mac.choose()
                self?.onShowSettings?()
            }
        )
        .environmentObject(panelStore)
        .environmentObject(settings)
        .environmentObject(panelState)
        panel.hold(NSHostingController(rootView: root))
        panel.edge?.began = { [weak self] in self?.dragBegins() }
        panel.edge?.ended = { [weak self] in self?.commitDraggedHeight() }
        panel.edge?.doubled = { [weak self] in self?.fitHeight() }
        panel.setContentSize(NSSize(width: PanelRootView.width, height: startHeight(panel)))
        panel.onCancel = { [weak self] in
            guard let self, !self.isPinned else { return }
            self.close()
        }

        // The height is dragged by `edge`, down to a list of a few rows and up
        // to the screen, and kept in settings; the width is
        // the design's. `.resizable` is deliberately NOT set: it brings
        // AppKit's zoom with it.
        limit(panel)
        // The height is where the panel OPENS, not a cap. Content that cannot
        // be drawn in it grows the window instead of being clipped by it.
        panel.fitsContentHeight = true

        return panel
    }

    private func limit(_ panel: DropPanel) {
        panel.minSize = NSSize(width: PanelRootView.width, height: 320.pt + panel.foot)
        panel.maxSize = NSSize(width: PanelRootView.width, height: .greatestFiniteMagnitude)
        panel.measureEdge()
    }

    /// The height someone set, or a usual one that grows to show every row.
    private func startHeight(_ panel: DropPanel) -> CGFloat {
        panel.heightIsChosen = settings.panelHeight != nil
        return min((settings.panelHeight ?? SettingsStore.usualPanelHeight).pt + panel.foot, panel.ceiling)
    }

    /// The size was changed in Settings. The window takes its new measurements
    /// here, and an open one is hung from the menu bar again.
    private func resized() {
        guard let panel else { return }
        limit(panel)
        panel.keepsTopEdge = false
        panel.setContentSize(NSSize(width: PanelRootView.width, height: startHeight(panel)))
        if isVisible { anchor(panel: panel) }
        panel.contentMayHaveChanged(settling: true)
    }

    // MARK: - Height drag

    private var dragStartHeight: CGFloat?

    /// Asked once a drag, because the content's height costs a full layout.
    private func dragBegins() {
        guard let panel, let edge = panel.edge else { return }
        dragStartHeight = panel.frame.height
        panel.heightIsChosen = true   // from here, or the next reading would grow it back
        let most = panel.ceiling, least = min(panel.needed, most)
        edge.minimum = NSSize(width: PanelRootView.width, height: least - panel.foot)
        edge.maximum = NSSize(width: PanelRootView.width, height: most - panel.foot)
    }

    private func commitDraggedHeight() {
        guard let panel, let start = dragStartHeight else { return }
        dragStartHeight = nil
        // A click on the grip is not a choice of height.
        guard abs(panel.frame.height - start) > 1 else { panel.heightIsChosen = settings.panelHeight != nil; return }
        settings.panelHeight = Double((panel.frame.height - panel.foot) / UISize.current)
    }

    /// Back to a panel as tall as its list.
    private func fitHeight() {
        guard let panel else { return }
        settings.panelHeight = nil
        panel.heightIsChosen = false
        panel.setFrame(NSRect(origin: panel.frame.origin, size: NSSize(width: panel.frame.width, height: min(panel.needed, panel.ceiling))), display: true)
    }

    // MARK: - Positioning

    /// Every screen shows the icon, but macOS says where only the one in use
    /// has it. A click on a widget comes from another, so the pointer decides.
    private func screenToUse() -> NSScreen? {
        let at = NSEvent.mouseLocation
        return (rehearsing ? nil : NSScreen.screens.first { NSMouseInRect(at, $0.frame, false) }) ?? statusItem?.button?.window?.screen
    }

    private func anchor(panel: NSPanel) {
        guard let button = statusItem?.button, let buttonWindow = button.window, let home = buttonWindow.screen else { return }
        let icon = buttonWindow.convertToScreen(button.frame)
        let on = (panel as? DropPanel)?.hangsOn ?? home
        panel.setFrameOrigin(Self.place(panel.frame.size, icon: icon, home: home.frame, on: on.frame, visible: on.visibleFrame))
        // Positioned. From here a content-driven resize grows downward from
        // this top edge instead of climbing into the menu bar and being shoved
        // back onto the screen.
        (panel as? DropPanel)?.keepsTopEdge = true
    }

    /// Centred under the icon, a small gap below the menu bar, and kept on the
    /// screen: icons sit near its right edge, where a centred panel would hang
    /// over. Another screen has the icon as far from its own right edge.
    static func place(_ size: NSSize, icon: NSRect, home: NSRect, on: NSRect, visible: NSRect) -> NSPoint {
        let middle = on == home ? icon.midX : on.maxX - (home.maxX - icon.midX)
        let top = on == home ? icon.minY : visible.maxY
        let x = min(max(middle - size.width / 2, visible.minX + 8), visible.maxX - 8 - size.width)
        return NSPoint(x: x, y: top - size.height - 6)
    }

    // MARK: - Keys

    private func installKeyMonitor() {
        if let m = keyMonitor { NSEvent.removeMonitor(m) }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            MainActor.assumeIsolated { self?.handle(e) == true } ? nil : e
        }
    }

    /// Letters came before the find box had the keyboard, and are already in it.
    private var typedAhead = false

    /// Some tabs have no rows to find, sort or step through.
    private var listHasRows: Bool { list.hasRows }
    /// The one on screen. The one chosen may not be on this Mac.
    private var list: ListView { ListView.shown.contains(settings.listView) ? settings.listView : .processes }

    /// The keys that turn, slide and zoom the Mac in Sensors, and change how far back its graphs go.
    private func turnMac(_ e: NSEvent, _ mods: NSEvent.ModifierFlags) -> Bool {
        let stage = MacStage.shared, by = Float(10 * Double.pi / 180)
        if e.modifierFlags.contains(.shift), mods.isEmpty, (123...126).contains(e.keyCode) {
            stage.turn(by: e.keyCode == 123 ? by : e.keyCode == 124 ? -by : 0, e.keyCode == 126 ? by : e.keyCode == 125 ? -by : 0)
            return true
        }
        if mods == .option, (123...126).contains(e.keyCode) {
            stage.slide(e.keyCode == 123 ? 24 : e.keyCode == 124 ? -24 : 0, e.keyCode == 126 ? 24 : e.keyCode == 125 ? -24 : 0)
            stage.letGo()
            return true
        }
        guard mods.isEmpty else { return false }
        switch e.charactersIgnoringModifiers {
        case "+", "=": stage.ask(.nearer)
        case "-":      stage.ask(.farther)
        case "0":      stage.goHome()
        case ",":      stage.ask(.earlier)
        case ".":      stage.ask(.later)
        case "t", "T": SensorModel.shared.span = SensorModel.shared.span == .fine ? .day : .fine
        default:       return false
        }
        return true
    }

    /// True when the panel used the key.
    func handle(_ e: NSEvent) -> Bool {
        guard let panel, e.window === panel else { return false }
        let mods = e.modifierFlags.intersection([.command, .option, .control])
        if list == .sensors, !(panel.firstResponder is NSTextView), turnMac(e, mods) { return true }
        guard mods.isEmpty || mods == .command else { return false }
        let field = panel.firstResponder as? NSTextView, typing = field != nil
        if typedAhead, let field {
            // Taking the keyboard selects what is there, and the next letter
            // would replace it.
            typedAhead = false
            field.moveToEndOfDocument(nil)
        } else if !typing, panelState.finding, listHasRows, mods.isEmpty, let c = e.characters?.unicodeScalars.first,
                  c.value >= 32, c.value != 127, c.value < 0xF700 {
            panelState.search += e.characters ?? ""
            typedAhead = true
            panelState.findRequests += 1   // after a reopen the box is there without the keyboard
            return true
        }
        // Left and right, from one sensor of a part to the next.
        if list == .sensors, !typing, mods.isEmpty, e.keyCode == 123 || e.keyCode == 124 {
            SensorModel.shared.stepSensor(e.keyCode == 123 ? -1 : 1)
            return true
        }
        guard let key = PanelKeys.action(code: e.keyCode, characters: e.charactersIgnoringModifiers,
                                         command: mods == .command, typing: typing) else { return false }
        // The arrows go from part to part there, and Return goes close.
        if list == .sensors {
            switch key {
            case .up:     SensorModel.shared.step(-1); return true
            case .down:   SensorModel.shared.step(1); return true
            case .toggle: MacStage.shared.ask(SensorModel.shared.isClose ? .back : .near); return true
            default: break
            }
        }
        if !listHasRows,
           [.cpu, .mem, .disk, .net, .power, .up, .down, .nextMatch, .previousMatch, .toggle, .copy].contains(key) { return false }
        switch key {
        case .clear:
            // Cleared first, then left, then the panel closes. A part gone close to is stepped back from.
            if list == .sensors, MacStage.shared.isLookingBack { MacStage.shared.ask(.now) }
            else if list == .sensors, SensorModel.shared.isClose || SensorModel.shared.pinnedTile != nil { SensorModel.shared.letGo() }
            else if list == .sensors, !MacStage.shared.isHome { MacStage.shared.goHome() }
            else if !listHasRows { if !isPinned { close() } }   // a search kept for the rows is out of sight here
            else if !panelState.search.isEmpty { panelState.finding = true; panelState.search = "" }
            else if panelState.finding { panelState.endFind(); panel.makeFirstResponder(nil) }
            else if !isPinned { close() }
        case .close:  close()
        case .find:
            // Known at once, so the next key counts even before the box is drawn.
            if !settings.listView.hasRows { settings.listView = .processes }
            panelState.finding = true
            panelState.findRequests += 1
        case .cpu:    settings.defaultSort = .cpu
        case .mem:    settings.defaultSort = .mem
        case .disk:   settings.defaultSort = .disk
        case .net:    settings.defaultSort = .net
        case .power:  settings.defaultSort = .pwr
        case .previousView: settings.stepListView(-1)
        case .nextView: settings.stepListView(1)
        case .bigger: settings.stepSize(1)
        case .smaller: settings.stepSize(-1)
        case .normalSize: settings.uiSize = .medium
        case .showKeys: onShowKeys?()
        case .day:    settings.toggleSection(.day)
        case .up, .previousMatch: act(.up)
        case .down, .nextMatch: act(.down)
        case .toggle, .copy: act(key)
        case .open, .settings: return false
        }
        return true
    }

    /// Passes a key for the rows on, once they answer the search as typed. Return
    /// pressed straight after a word would otherwise open a row from before it.
    private func act(_ key: PanelKeys, tries: Int = 25) {
        if panelState.shownSearch == panelState.search { panelState.keys.send(key); return }
        // A redraw from scratch, such as a new size, can lose the rows' answer. The key still counts.
        guard tries > 0 else { panelState.shownSearch = panelState.search; panelState.keys.send(key); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self] in self?.act(key, tries: tries - 1) }
    }

    // MARK: - Click-outside dismiss

    private func installClickMonitor() {
        removeClickMonitor()
        // A global monitor fires for events delivered to OTHER apps — the
        // common "click outside our panel" case. A re-click on our status
        // item is handled by the toggle action and doesn't need monitor
        // help. A press in this app's own Settings window is outside too, and only
        // a local monitor hears it. The panel has no title bar, so its own presses pass.
        let presses: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        let own = NSEvent.addLocalMonitorForEvents(matching: presses) { [weak self] e in
            if e.window?.styleMask.contains(.titled) == true {
                Task { @MainActor in
                    guard let self, self.isVisible, !self.isPinned else { return }
                    self.close()
                }
            }
            return e
        }
        // In a rehearsal, whoever is at the Mac clicks elsewhere all the time.
        let others = rehearsing ? nil : NSEvent.addGlobalMonitorForEvents(matching: presses) { [weak self] e in
            let right = e.type == .rightMouseDown, at = e.timestamp
            Task { @MainActor in
                // The app's own icon is not outside: its click closes the panel by
                // itself, and closing it here first would make it open again. The icon
                // on another display is missed here, and `iconPressed` knows it by the time.
                guard let self, self.isVisible, !self.isPinned, right || !self.pointerIsOnIcon else { return }
                self.closedByClickAt = right ? -1 : at
                self.close()
            }
        }
        clickMonitors = [own, others].compactMap { $0 }
    }

    private var pointerIsOnIcon: Bool {
        guard let b = statusItem?.button, let w = b.window else { return false }
        return NSMouseInRect(NSEvent.mouseLocation, w.convertToScreen(b.frame).insetBy(dx: -2, dy: -4), false)
    }

    private func removeClickMonitor() {
        clickMonitors.forEach(NSEvent.removeMonitor)
        clickMonitors = []
    }
}
