import AppKit
import ClaudeMacKit
import Combine
import ServiceManagement

/// Lifecycle owner. Builds the metrics store, the settings store, the
/// sampling coordinator, the status-item + panel + settings-window
/// controllers; wires settings change observers to every reader site;
/// observes system sleep so the next sample after wake re-baselines
/// instead of computing a multi-hour cross-gap delta.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var settings: SettingsStore?
    private var store: MetricsStore?
    private var coordinator: SamplingCoordinator?
    private var statusItemController: StatusItemController?
    private var panelController: PanelController?
    private var settingsWindowController: SettingsWindowController?
    private let alertNotifier = AlertNotifier()
    private var globalHotkey: GlobalHotkey?
    private var cancellables = Set<AnyCancellable>()
    private var testHookSources: [DispatchSourceSignal] = []
    private var quitSource: DispatchSourceSignal?
    private let historyKeeper = HistoryKeeper()
    private let widgets = WidgetHost(folder: "sys-monitor")
    private let portrait = MacPortrait()
    private var widgetTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let settings = SettingsStore()
        let store = MetricsStore()

        let coordinator = SamplingCoordinator(
            store: store,
            idleCadenceSeconds: settings.idleCadenceSeconds,
            openCadenceSeconds: settings.openCadenceSeconds
        )

        let panelController = PanelController(
            store: store, settings: settings, coordinator: coordinator
        )

        let settingsWindow = SettingsWindowController(settings: settings, store: store) {
            [weak panelController] in panelController?.close()
        }
        panelController.onShowSettings = { [weak settingsWindow] in
            settingsWindow?.show()
        }
        panelController.onShowKeys = { [weak settingsWindow] in
            SettingsPage.keyboard.choose()
            settingsWindow?.show()
        }

        let statusItemController = StatusItemController(
            store: store,
            cells: settings.barCells,
            activityArrows: settings.arrowActivityIndicator,
            throughputUnit: settings.throughputUnit,
            thresholds: settings.severityThresholds,
            compactGlyph: settings.compactGlyph,
            adaptToDisplay: settings.adaptGlyphToDisplay,
            narrowCells: settings.narrowBarCells,
            onClick: { [weak panelController] in
                panelController?.iconPressed()
            },
            onShowSettings: { [weak settingsWindow] in
                settingsWindow?.show()
            }
        )
        panelController.bind(statusItem: statusItemController.statusItem)

        // Dev badge: a "·dev" label beside the glyph so an isolated dev
        // instance (build.sh --dev, which passes --dev-autoquit) is never
        // mistaken for the real widget in the menu bar. The per-tick redraw
        // only sets the button's image, so the title + position persist.
        if CommandLine.arguments.contains("--dev-autoquit"),
           let button = statusItemController.statusItem.button {
            button.title = "·dev"
            button.imagePosition = .imageLeft
        }

        // Idle-tier samplers track the bar cells: if NET / DISK is shown
        // there, we need samples to compute its rate while the panel's
        // closed.
        coordinator.configureIdleSamplers(
            net:  settings.barCells.contains(.net),
            disk: settings.barCells.contains(.disk)
        )

        // Alerts: prime the notification permission, install the main-actor
        // sink, and push the user's current config. The evaluator runs every
        // tick (idle tier too) so alerts fire with the panel closed.
        alertNotifier.requestAuthorization()
        let notifier = alertNotifier
        notifier.onOpen = { [weak self] in self?.go(to: $0) }
        coordinator.setAlertHandler { [weak store, historyKeeper] events in
            // The open panel knows who it is. Closed, someone has to look.
            if let apps = store?.snapshot.apps, !apps.isEmpty { notifier.post(events.map { $0.behind(apps) }); return }
            historyKeeper.whoNow { apps in Task { @MainActor in notifier.post(events.map { $0.behind(apps) }) } }
        }
        coordinator.updateAlertConfig(settings.alertConfig)
        coordinator.updateSeverityThresholds(settings.severityThresholds)
        coordinator.updateHistoryWindow(settings.historyWindowSeconds)

        // One key opens the panel from any app, like a click on the menu bar
        // item. It needs no Accessibility permission.
        let hotkey = GlobalHotkey { [weak panelController] in panelController?.toggle() }
        settings.$hotkey
            .sink { [weak settings] k in
                let ok = hotkey.register(k)
                DispatchQueue.main.async { settings?.hotkeyTaken = !ok }
            }
            .store(in: &cancellables)
        self.globalHotkey = hotkey

        self.settings = settings
        self.store = store
        self.coordinator = coordinator
        self.statusItemController = statusItemController
        self.panelController = panelController
        self.settingsWindowController = settingsWindow

        // Live-apply settings changes. Each `dropFirst()` skips Combine's
        // replay of the current value at subscription time so we only react
        // to genuine user-driven changes.
        settings.$idleCadenceSeconds.dropFirst()
            .sink { [weak coordinator] s in coordinator?.updateIdleCadenceSeconds(s) }
            .store(in: &cancellables)

        settings.$openCadenceSeconds.dropFirst()
            .sink { [weak coordinator] s in coordinator?.updateOpenCadenceSeconds(s) }
            .store(in: &cancellables)

        settings.$barCells.dropFirst()
            .sink { [weak statusItemController, weak coordinator] cells in
                statusItemController?.updateCells(cells)
                coordinator?.configureIdleSamplers(
                    net:  cells.contains(.net),
                    disk: cells.contains(.disk)
                )
            }
            .store(in: &cancellables)

        settings.$arrowActivityIndicator.dropFirst()
            .sink { [weak statusItemController] on in
                statusItemController?.updateActivityArrows(on)
            }
            .store(in: &cancellables)

        settings.$throughputUnit.dropFirst()
            .sink { [weak statusItemController] unit in
                statusItemController?.updateThroughputUnit(unit)
            }
            .store(in: &cancellables)

        settings.$severityThresholds.dropFirst()
            .sink { [weak coordinator] t in coordinator?.updateSeverityThresholds(t) }
            .store(in: &cancellables)

        settings.$severityThresholds.dropFirst()
            .sink { [weak statusItemController] t in
                statusItemController?.updateThresholds(t)
            }
            .store(in: &cancellables)

        settings.$alertConfig.dropFirst()
            .sink { [weak coordinator] cfg in
                coordinator?.updateAlertConfig(cfg)
            }
            .store(in: &cancellables)

        settings.$historyWindowSeconds.dropFirst()
            .sink { [weak coordinator] s in
                coordinator?.updateHistoryWindow(s)
            }
            .store(in: &cancellables)

        settings.$compactGlyph.dropFirst()
            .sink { [weak statusItemController] on in
                statusItemController?.updateCompactGlyph(on)
            }
            .store(in: &cancellables)

        settings.$adaptGlyphToDisplay.dropFirst()
            .sink { [weak statusItemController] on in
                statusItemController?.updateAdaptToDisplay(on)
            }
            .store(in: &cancellables)

        settings.$narrowBarCells.dropFirst()
            .sink { [weak statusItemController] cells in
                statusItemController?.updateNarrowCells(cells)
            }
            .store(in: &cancellables)

        // One reading a minute serves the history and the limits on apps.
        settings.$recordHistory.combineLatest(settings.$appLimits, settings.$alertConfig.map(\.cooldownSeconds).removeDuplicates())
            .sink { [historyKeeper] on, limits, quiet in
                historyKeeper.set(records: on && !SingleInstance.isTrial, limits: limits, quiet: quiet) { hits in
                    let events = hits.map { h in
                        AlertEvent(kind: .limit, title: "\(h.limit.name) passed \(SizeText.limit(h.limit.gb))",
                                   body: String(format: "%.1f GB held", h.gb), tag: "." + h.limit.id,
                                   place: h.limit.project ? .memory : .find(h.limit.name))
                    }
                    Task { @MainActor in notifier.post(events) }
                }
            }
            .store(in: &cancellables)

        // The whole app follows one appearance: panel, menus and Settings.
        settings.$appearance
            .sink { a in
                NSApp.appearance = a == .system ? nil : NSAppearance(named: a == .dark ? .darkAqua : .aqua)
            }
            .store(in: &cancellables)

        // A second launch asks this copy to show itself, then leaves.
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(showPanel), name: SingleInstance.show, object: Bundle.main.bundleIdentifier)

        settings.$launchAtLogin.dropFirst()
            .sink { enabled in
                Self.applyLaunchAtLogin(enabled, settings: settings)
            }
            .store(in: &cancellables)

        // Read current login-item status so the settings UI shows truth,
        // not just intent, on first paint.
        Self.refreshLaunchAtLoginStatus(settings: settings)

        // Re-baseline on wake — the timer is suspended during sleep, so
        // the first post-wake sample would otherwise compute deltas across
        // the entire sleep duration.
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(systemDidWake),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )

        // Pause sampling whenever nobody can see the widget: display
        // sleep (NSWorkspace) and screen lock (distributed notification —
        // there is no public NSWorkspace equivalent). Both paths are
        // idempotent in the coordinator, so a lock that also sleeps the
        // display suspends once and resumes once.
        let wsCenter = NSWorkspace.shared.notificationCenter
        wsCenter.addObserver(self, selector: #selector(displayWentDark),
                             name: NSWorkspace.screensDidSleepNotification, object: nil)
        wsCenter.addObserver(self, selector: #selector(displayCameBack),
                             name: NSWorkspace.screensDidWakeNotification, object: nil)
        let distCenter = DistributedNotificationCenter.default()
        distCenter.addObserver(self, selector: #selector(displayWentDark),
                               name: NSNotification.Name("com.apple.screenIsLocked"), object: nil)
        distCenter.addObserver(self, selector: #selector(displayCameBack),
                               name: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil)

        // Key equivalents route through NSApp.mainMenu even for a menu bar
        // app: without it, Cmd-Q, Cmd-W and the editing keys are dead in the
        // panel's filter and in Settings. The menu shows while Settings is open.
        AppMenu.install(appName: "sys-monitor", settings: (self, #selector(openSettings)))

        coordinator.startIdleTier()
        if !SingleInstance.isTrial { startWidgets() }
        followLink(tries: 40)

        // Being asked to quit from outside (an install, a shutdown) ends the
        // app the same way Quit does. Left to the default, a folder measurement
        // outlives the app and waits for good on an unanswered permission
        // question. An empty handler, not SIG_IGN, because children inherit
        // SIG_IGN and could then not be stopped.
        signal(SIGTERM) { _ in }
        let quit = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        quit.setEventHandler { NSApp.terminate(nil) }
        quit.resume()
        quitSource = quit

        // Headless test hook: `SYSMON_TEST_HOOKS=1` + SIGUSR1 toggles the
        // panel and SIGUSR2 opens Settings, letting verification drills exercise open/close paths
        // (tier transitions, open latency) without a mouse. Off unless
        // the env var is set, so a stray signal can't pop the panel in
        // normal use.
        if ProcessInfo.processInfo.environment["SYSMON_TEST_HOOKS"] == "1" {
            signal(SIGUSR1, SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
            src.setEventHandler { [weak panelController] in
                panelController?.toggle()
            }
            src.resume()
            signal(SIGUSR2, SIG_IGN)
            let open = DispatchSource.makeSignalSource(signal: SIGUSR2, queue: .main)
            open.setEventHandler { [weak settingsWindow] in settingsWindow?.show() }
            open.resume()
            testHookSources = [src, open]
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        DiskUsageScanner.runningScan.terminate()
        // Nothing stays frozen with no one left to resume it.
        PauseModel.shared.resumeAll()
        coordinator?.shutdown()
        historyKeeper.stop()
    }

    // MARK: - Desktop widgets

    private func startWidgets() {
        widgets.start()
        portrait.onFirst = { [weak self] in self?.widgets.redraw() }
        widgets.on("LookAgain") { [weak self] in
            self?.serveWidgets(asked: true)
            self?.historyKeeper.lookAgain()
        }
        serveWidgets()
        // Notices a widget that was taken away, so its work stops.
        let t = Timer(timeInterval: 1800, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.serveWidgets() } }
        t.tolerance = 300
        RunLoop.main.add(t, forMode: .common)
        widgetTimer = t
    }

    private func serveWidgets(asked: Bool = false) {
        WidgetHost.placed { [historyKeeper, weak self] kinds in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.portrait.serve(kinds.contains(WidgetKind.mac), now: asked) } }
            historyKeeper.serve(kinds) { [weak self] state in
                Task { @MainActor [weak self] in self?.publish(state) }
            }
        }
    }

    private func publish(_ read: WidgetState) {
        var state = read
        let kept = settings?.keptLeftovers ?? []
        state.left = state.left?.filter { !kept.contains("\($0.title)|\($0.detail ?? "")") }
        widgets.publish(state, headline: state.headline)
    }

    /// A click on a widget. It opens a place and changes nothing.
    func application(_ application: NSApplication, open urls: [URL]) {
        if let place = urls.lazy.compactMap(WidgetPlace.init).first { go(to: place) }
    }

    private func go(to place: WidgetPlace) {
        waitingLink = place
        followLink()
    }

    /// Where a link asked to go. A link that starts the app arrives before there
    /// is a panel to open, so it is kept until there is.
    private(set) var waitingLink: WidgetPlace?

    /// Goes there. Just after a launch the icon may not be in the menu bar yet,
    /// and the panel hangs from it, so this looks again a few times.
    private func followLink(tries: Int = 0) {
        guard let place = waitingLink, let panelController else { return }
        if tries > 0, !panelController.iconIsPlaced {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.followLink(tries: tries - 1) }
            return
        }
        waitingLink = nil
        switch place {
        case .day: panelController.show(section: .day, range: .day)
        case .week: panelController.show(section: .day, range: .week)
        case .at(let t): panelController.show(section: .day, range: .day, at: t)
        case .memory: panelController.show(section: .mem)
        case .storage: panelController.show(section: .storage)
        case .left: panelController.show(section: .leftovers)
        case .sensors:
            settings?.listView = .sensors
            panelController.show(section: nil)
        case .find(let name): panelController.show(section: nil, find: name)
        case .apps:
            SettingsPage.speed.choose()
            settingsWindowController?.show()
        }
    }

    @objc private func systemDidWake() {
        coordinator?.reBaseline()
    }

    @objc private func showPanel() { panelController?.show() }

    @objc private func openSettings() { settingsWindowController?.show() }

    /// Opening the app again, from Spotlight or by clicking its widget, shows
    /// the panel.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { panelController?.show() }
        return true
    }

    @objc private func displayWentDark() {
        panelController?.close()
        coordinator?.suspendForDisplaySleep()
    }

    @objc private func displayCameBack() {
        coordinator?.resumeFromDisplaySleep()
    }

    // MARK: - Launch at login

    private static func applyLaunchAtLogin(_ enabled: Bool, settings: SettingsStore) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else       { try SMAppService.mainApp.unregister() }
        } catch {
            settings.setLaunchAtLoginStatus("error: \(error.localizedDescription)")
            return
        }
        refreshLaunchAtLoginStatus(settings: settings)
    }

    private static func refreshLaunchAtLoginStatus(settings: SettingsStore) {
        let label: String
        switch SMAppService.mainApp.status {
        case .enabled:          label = "enabled"
        case .notRegistered:    label = "not registered"
        case .notFound:         label = "not found (move .app to ~/Applications)"
        case .requiresApproval: label = "requires approval in System Settings"
        @unknown default:       label = "unknown"
        }
        settings.setLaunchAtLoginStatus(label)
    }
}

