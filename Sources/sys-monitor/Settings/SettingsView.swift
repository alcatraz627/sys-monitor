import ClaudeMacKit
import SwiftUI

/// The settings window: the kit's sidebar of pages with this app's banner and
/// search, and the selected page's controls beside it. Every control is read by
/// exactly one place in the app (cadences by the coordinator, bar style by the
/// glyph, count and sort by the panel, launch-at-login by SMAppService).
struct SettingsView: View {
    @EnvironmentObject var settings: SettingsStore

    @EnvironmentObject var store: MetricsStore
    @AppStorage("settings.page") private var page = SettingsPage.menubar.rawValue
    @State private var confirmReset = false
    @AppStorage(DockPresence.switcherKey) private var showsInSwitcher = DockPresence.switcherDefault

    /// The last search stays until it is cleared, across closing the window.
    static let search = SettingsKit.Search(SettingItem.all, pages: SettingsPage.shown.map(\.kit), kept: "settings.search")

    var body: some View {
        SettingsKit.Shell(AppFacts.kit, pages: SettingsPage.shown.map(\.kit), chosen: Binding(get: { SettingsPage.known(page).rawValue }, set: { page = $0 }), look: $settings.appearance, size: $settings.uiSize, search: Self.search,
                          icon: { LiveIcon(snapshot: store.snapshot, side: 38.pt) }, back: { waves }) { id in
            content(SettingsPage.known(id))
        }
        .environment(\.settingsKitScale, UISize.current)
        .frame(minWidth: 730.pt, minHeight: 500.pt)
        .background {
            Button("") { SettingsPage.keyboard.choose() }.keyboardShortcut("/")
                .opacity(0).allowsHitTesting(false).accessibilityHidden(true)
        }
        // Every measurement changes with the size, so the views are made again.
        .id(settings.uiSize)
    }

    private var waves: some View { LoadWaves(cpu: store.snapshot.cpuLoad ?? 0.3, memory: store.snapshot.memoryLoad ?? 0.5) }

    @ViewBuilder private func content(_ page: SettingsPage) -> some View {
        switch page {
        case .about:
            SettingsKit.About(AppFacts.kit, icon: { LiveIcon(snapshot: store.snapshot, side: 84.pt) }, back: { waves },
                              checker: { SettingsKit.UpdateButton(AppFacts.kit) })
        case .docs: DocsPage()
        case .mac: MacPage()
        default:
            VStack(alignment: .leading, spacing: 0) {
                if PagePreview.exists(for: page) {
                    PagePreview(page: page).padding(.horizontal, 20.pt).padding(.top, 8.pt)
                }
                Form { controls(page) }
                    .formStyle(.grouped)
                    .scrollContentBackground(.hidden)
                    .font(.system(size: 13.pt))
                    .controlSize([.smallest, .small].contains(settings.uiSize) ? .small : settings.uiSize == .medium ? .regular : .large)
            }
        }
    }

    @ViewBuilder private func controls(_ page: SettingsPage) -> some View {
        switch page {
        case .menubar:  menuBarPage
        case .panel:    panelPage
        case .history:  HistoryPage()
        case .alerts:   alertsPage
        case .safeguard: SafeguardPage()
        case .speed:    speedPage
        case .keyboard: keyboardPage
        case .general:  generalPage
        case .docs, .about, .mac: EmptyView()
        }
    }

    // MARK: - Pages

    @ViewBuilder private var menuBarPage: some View {
        Section("Shown, left to right") {
            // The ones in use, in their order, then the rest.
            ForEach(settings.barCells + BarCell.allCases.filter { !settings.barCells.contains($0) }, id: \.self) { cell in
                cellRow(cell).setting("cell-\(cell.rawValue)")
            }
        }
        .animation(Motion.slow, value: settings.barCells)
        Section("Style") {
            LabeledContent("Units", "ruler") {
                figures(ThroughputUnit.allCases, \.displayName, $settings.throughputUnit)
            }
            .setting("units")
            Toggle("Compact", "rectangle.compress.vertical", isOn: $settings.compactGlyph).setting("compact")
            Toggle("Fewer readings on a notched display", "laptopcomputer", isOn: $settings.adaptGlyphToDisplay)
                .setting("adapt")
            if settings.adaptGlyphToDisplay {
                LabeledContent("Kept there", "pin") {
                    HStack(spacing: 4.pt) {
                        ForEach(settings.barCells, id: \.self) { c in
                            Toggle(isOn: Binding(get: { settings.narrowBarCells.contains(c) },
                                                 set: { settings.setNarrowCell(c, enabled: $0) })) {
                                Image(systemName: c.symbol).frame(width: 18.pt)
                            }
                            .toggleStyle(.button)
                            .help(c.displayName).accessibilityLabel(c.displayName)
                        }
                    }
                }
                .setting("narrow")
            }
            Toggle("Brighter arrows for faster traffic", "arrow.up.arrow.down", isOn: $settings.arrowActivityIndicator)
                .setting("arrows")
        }
    }

    private func cellRow(_ cell: BarCell) -> some View {
        let at = settings.barCells.firstIndex(of: cell)
        let last = settings.barCells.count - 1
        return HStack(spacing: 9.pt) {
            Image(systemName: cell.symbol).font(.system(size: 12.pt, weight: .medium)).foregroundStyle(cell.tint).frame(width: 18.pt)
            Text(cell.displayName)
            Spacer()
            if let at {
                Button { settings.moveBarCell(cell, up: true) } label: { Image(systemName: "chevron.up") }
                    .buttonStyle(.borderless).disabled(at == 0)
                    .help(at == 0 ? "Already first" : "Move left in the menu bar")
                    .accessibilityLabel("Move \(cell.displayName) left")
                Button { settings.moveBarCell(cell, up: false) } label: { Image(systemName: "chevron.down") }
                    .buttonStyle(.borderless).disabled(at == last)
                    .help(at == last ? "Already last" : "Move right in the menu bar")
                    .accessibilityLabel("Move \(cell.displayName) right")
            }
            Toggle(cell.displayName, isOn: cellBinding(cell)).labelsHidden()
                .disabled(at != nil && last == 0)
                .help(at != nil && last == 0 ? "One reading has to stay" : "")
        }
    }

    @ViewBuilder private var panelPage: some View {
        Section("Look") {
            Toggle("Graphs", "chart.xyaxis.line", isOn: $settings.showSparklines).setting("sparklines")
            if settings.showSparklines {
                LookPicker(looks: GraphLook.allCases, name: \.displayName, selection: $settings.graphLook) { l in
                    GraphView(buffer: LookSample.buffer, height: 30, tint: DesignTokens.cpuTint, fixed: l)
                }
                .setting("graph-look")
            }
            LabeledContent("Bars", "chart.bar.fill") { EmptyView() }
            LookPicker(looks: BarLook.allCases, name: \.displayName, selection: $settings.barLook) { l in
                BarLayers(values: [0.74, 0.42, 0.9], colors: [DesignTokens.cpuTint, DesignTokens.memTint, DesignTokens.diskTint].map { NSColor($0) },
                          gap: 4, track: NSColor.secondaryLabelColor.withAlphaComponent(0.18), look: l)
            }
            .setting("bar-look")
            Toggle("Cores", "cpu", isOn: $settings.showPerCoreStrip).setting("percore")
            if settings.showPerCoreStrip {
                LookPicker(looks: CoreLook.allCases, name: \.displayName, selection: $settings.coreLook) { l in
                    let plan = CorePlan(look: l, count: LookSample.cores.count)
                    plan.drawing(LookSample.cores, settings.barLook) { _ in NSColor(DesignTokens.cpuTint) }.frame(height: plan.height)
                }
                .setting("core-look")
            }
            Toggle("Glow while the Mac is busy", "light.max", isOn: $settings.verdictGlow).setting("glow")
            valueSlider("Graph length", "clock", "\(Int(settings.historyWindowSeconds)) s",
                        $settings.historyWindowSeconds, 60...300, 30).setting("history")
        }
        Section("Processes") {
            stepper("Rows", "list.number", "\(settings.processCount)", $settings.processCount, 5...25)
            .setting("proc-count")
            Picker("Sorted by", "arrow.up.arrow.down.circle", selection: $settings.defaultSort) {
                ForEach(SettingsStore.ProcSort.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
            .setting("proc-sort")
            LabeledContent("List shows", "square.stack") {
                TintTabs(tabs: ListView.allCases.filter(\.hasRows).map {
                    .init(id: $0, label: $0.displayName, symbol: $0.symbol, hint: $0 == .processes ? "Every process on its own" : "Added up by \($0 == .apps ? "app" : "project")")
                }, selection: $settings.listView, inWindow: true)
            }
            .setting("group")
            Toggle("Process numbers", "number", isOn: $settings.showPids).setting("pids")
            Toggle("Count of rows left out", "ellipsis", isOn: $settings.showCoverageRow).setting("coverage")
        }
        Section("When CPU changes colour") {
            LevelSlider(title: "Busy above", symbol: "flame", value: $settings.severityThresholds.cpuWarn, now: cpuNow, tint: .orange)
                .help("Above this, colour follows how much work is waiting")
                .setting("cpu-gate")
            LevelSlider(title: "A core is full above", symbol: "exclamationmark.triangle", value: $settings.severityThresholds.cpuCritical, now: cpuNow, tint: .red)
                .setting("core-critical")
        }
    }

    @ViewBuilder private var alertsPage: some View {
        Section {
            NoticesSwitch(isOn: $settings.alertConfig.enabled)
        }
        // Always here, greyed out while alerts are off, so a search can land on them.
        Group {
            Section {
                LevelSlider(title: "CPU above", symbol: "cpu", value: $settings.alertConfig.cpuThreshold, now: cpuNow, tint: .orange)
                    .setting("cpu-alert")
                LevelSlider(title: "Memory above", symbol: "memorychip", value: $settings.alertConfig.memThreshold, now: memNow, tint: .orange)
                    .setting("mem-alert")
                stepper("For at least", "timer", sustained, $settings.alertConfig.sustainTicks, 2...30)
                    .setting("sustain")
                stepper("Again once calm for", "moon.zzz", "\(cooldownMinutes.wrappedValue) min", cooldownMinutes, 5...60)
                    .setting("quiet")
            }
        }
        .disabled(!settings.alertConfig.enabled)
        LimitList().setting("app-limits")
    }

    /// The hold is counted in readings; said here as the time they take.
    private var sustained: String {
        formatSeconds(Double(settings.alertConfig.sustainTicks) * settings.idleCadenceSeconds)
    }

    @ViewBuilder private var speedPage: some View {
        Section {
            LabeledContent("Menu bar updates every", "menubar.rectangle") {
                figures(SettingsStore.idleCadenceChoices, formatSeconds, $settings.idleCadenceSeconds)
            }
            .setting("idle-cadence")
            LabeledContent("Open panel updates every", "rectangle.split.1x2") {
                figures(SettingsStore.openCadenceChoices, formatSeconds, $settings.openCadenceSeconds)
            }
            .setting("open-cadence")
        }
        YourApps().setting("your-apps")
        Section { OwnCost() }
    }

    @ViewBuilder private var keyboardPage: some View {
        Section {
            Picker(PanelKeys.open.shown.does, "keyboard", selection: $settings.hotkey) {
                ForEach(PanelHotkey.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .setting("key-open")
            if settings.hotkeyTaken {
                Label("Another app has this key", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange).font(.callout)
            }
        }
        Section("In the panel") {
            ForEach(PanelKeys.allCases.filter { $0 != .open }) { k in
                LabeledContent(k.shown.does) { KeyCap(text: k.shown.key) }.setting("key-\(k.rawValue)")
            }
        }
        Section("In Sensors") {
            ForEach(PanelKeys.inSensors, id: \.key) { k in LabeledContent(k.does) { KeyCap(text: k.key) } }
        }
        .setting("key-sensors")
    }

    @ViewBuilder private var generalPage: some View {
        Section("Look") {
            LabeledContent("Appearance", "circle.lefthalf.filled") { SettingsKit.LookPicker($settings.appearance) }
                .setting("appearance")
            LabeledContent("Size", "textformat.size") { SettingsKit.SizePicker($settings.uiSize) }
                .setting("size")
        }
        Section {
            Toggle("Open at login", "power", isOn: $settings.launchAtLogin).setting("login")
            // Said only when macOS disagrees with the switch.
            if settings.launchAtLogin, settings.launchAtLoginStatus != "enabled", settings.launchAtLoginStatus != "—" {
                Label(settings.launchAtLoginStatus, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange).font(.callout)
            }
            Toggle("Show in Dock and app switcher", "dock.rectangle", isOn: $showsInSwitcher).setting("switcher")
                .onChange(of: showsInSwitcher) { _ in DockPresence.apply() }
                .help("While this window is open")
        }
        Section {
            if !settings.keptLeftovers.isEmpty {
                ForEach(settings.keptLeftovers.sorted(), id: \.self) { k in
                    let names = k.split(separator: "|", maxSplits: 1).map(String.init)
                    LabeledContent("\(names.first ?? k) hidden in left behind", "eye.slash") { Button("List it again") { settings.keptLeftovers.remove(k) } }
                        .help(names.count > 1 ? names[1] : "")
                }
            }
            Button("Reset every setting", role: .destructive) { confirmReset = true }
                .setting("reset")
                .confirmationDialog("Reset every setting?", isPresented: $confirmReset) {
                    Button("Reset", role: .destructive) { settings.resetToDefaults() }
                }
        }
    }

    /// A choice between figures, as tabs.
    private func figures<V: Hashable>(_ all: [V], _ name: @escaping (V) -> String, _ value: Binding<V>) -> some View {
        TintTabs(tabs: all.map { .init(id: $0, label: name($0), hint: name($0)) }, selection: value, inWindow: true)
    }

    private var cpuNow: Double? {
        if case .ok(let c) = store.snapshot.cpu { return c.overall }
        return nil
    }
    private var memNow: Double? {
        if case .ok(let m) = store.snapshot.memory, m.totalBytes > 0 { return Double(m.usedBytes) / Double(m.totalBytes) }
        return nil
    }

    private func stepper(_ title: String, _ symbol: String, _ shown: String, _ value: Binding<Int>, _ range: ClosedRange<Int>) -> some View {
        LabeledContent(title, symbol) {
            HStack(spacing: 6.pt) {
                Text(shown).monospacedDigit().foregroundStyle(.secondary)
                Stepper(title, value: value, in: range).labelsHidden()
            }
        }
    }

    private func valueSlider(_ title: String, _ symbol: String, _ shown: String, _ value: Binding<Double>,
                             _ range: ClosedRange<Double>, _ step: Double) -> some View {
        LabeledContent(title, symbol) {
            HStack {
                Slider(value: value, in: range, step: step).labelsHidden().frame(width: 180.pt)
                Text(shown).monospacedDigit().foregroundStyle(.secondary).frame(width: 46.pt, alignment: .trailing)
            }
        }
    }

    /// Alert cooldown surfaced in whole minutes; stored as seconds.
    private var cooldownMinutes: Binding<Int> {
        Binding(
            get: { Int(settings.alertConfig.calm / 60) },
            set: { settings.alertConfig.cooldownSeconds = Double($0) * 60 }
        )
    }

    private func formatSeconds(_ v: Double) -> String {
        if v == floor(v) { return "\(Int(v)) s" }
        return String(format: "%.1f s", v)
    }

    /// Toggle for a single bar cell. The store's `setBarCell` refuses to
    /// remove the last enabled cell — the menu-bar glyph must always show
    /// something.
    private func cellBinding(_ cell: BarCell) -> Binding<Bool> {
        Binding(
            get: { settings.barCells.contains(cell) },
            set: { settings.setBarCell(cell, enabled: $0) }
        )
    }
}

/// The pages of the settings window, in sidebar order.
enum SettingsPage: String, CaseIterable, Identifiable {
    case menubar, panel, mac, history, alerts, safeguard, speed, keyboard, general, docs, about

    /// The safeguard has a page only on a Mac that runs one.
    static var shown: [SettingsPage] { allCases.filter { $0 != .safeguard || Safeguard.exists } }

    var id: String { rawValue }

    /// The page remembered from last time, or the first when this Mac no longer has it.
    static func known(_ id: String, in pages: [SettingsPage] = shown) -> SettingsPage { pages.first { $0.rawValue == id } ?? .menubar }

    /// Makes Settings open here, with no search left over to pull it elsewhere.
    @MainActor func choose() {
        SettingsView.search.clear()
        UserDefaults.standard.set(rawValue, forKey: "settings.page")
    }

    /// All that is said about a page, one row each.
    private var spec: (title: String, symbol: String, tint: Color) {
        switch self {
        case .menubar:   return ("Menu bar", "menubar.rectangle", .blue)
        case .mac:       return ("This Mac", "laptopcomputer", .cyan)
        case .panel:     return ("Panel", "rectangle.split.1x2", .indigo)
        case .history:   return ("History", "chart.bar.xaxis", .orange)
        case .alerts:    return ("Alerts", "bell.badge", .red)
        case .safeguard: return ("Safeguard", "shield.lefthalf.filled", .green)
        case .speed:     return ("Speed", "speedometer", .teal)
        case .keyboard:  return ("Keyboard", "keyboard", .gray)
        case .general:   return ("General", "gearshape", .gray)
        case .docs:      return ("Docs", "book", .brown)
        case .about:     return ("About", "info", .purple)
        }
    }
    var title: String { spec.title }
    var kit: SettingsKit.Page { .init(rawValue, spec.title, spec.symbol, spec.tint) }
}

/// One thing the settings search can find. Its row carries the same id.
typealias SettingItem = SettingsKit.Setting

extension SettingItem {
    init(id: String, title: String, page: SettingsPage, words: String) { self.init(id, title, page: page.rawValue, words: words) }

    static let all: [SettingItem] = BarCell.allCases.map {
        .init(id: "cell-\($0.rawValue)", title: "\($0.displayName) in the menu bar", page: .menubar, words: "reading order")
    } + [
        .init(id: "your-apps", title: "What your apps cost", page: .speed, words: "cost cpu memory widget heavy battery"),
        .init(id: "units", title: "Units", page: .menubar, words: "throughput bytes bits per second rate"),
        .init(id: "compact", title: "Compact", page: .menubar, words: "small tight glyph"),
        .init(id: "adapt", title: "Fewer readings on a notched display", page: .menubar, words: "narrow laptop cramped"),
        .init(id: "narrow", title: "Kept on a notched display", page: .menubar, words: "narrow laptop cramped cells"),
        .init(id: "arrows", title: "Brighter arrows for faster traffic", page: .menubar, words: "activity network disk"),
        .init(id: "appearance", title: "Appearance", page: .general, words: "dark light system theme"),
        .init(id: "size", title: "Size", page: .general, words: "text larger smaller zoom scale"),
        .init(id: "sparklines", title: "Graphs", page: .panel, words: "sparklines traces"),
        .init(id: "percore", title: "Cores", page: .panel, words: "one bar per core strip cpu"),
        .init(id: "graph-look", title: "Graph look", page: .panel, words: "style area columns dots contour neon flair"),
        .init(id: "bar-look", title: "Bar look", page: .panel, words: "style solid segments glow peaks flair"),
        .init(id: "core-look", title: "Core look", page: .panel, words: "style bars columns tiles equalizer flair"),
        .init(id: "glow", title: "Glow while the Mac is busy", page: .panel, words: "style light colour flair verdict"),
        .init(id: "history", title: "Graph length", page: .panel, words: "history window seconds"),
        .init(id: "proc-count", title: "Rows", page: .panel, words: "process list count number"),
        .init(id: "proc-sort", title: "Sorted by", page: .panel, words: "process list order cpu memory"),
        .init(id: "group", title: "List shows", page: .panel, words: "group tree helpers chrome add up by app project repository"),
        .init(id: "pids", title: "Process numbers", page: .panel, words: "pid id column"),
        .init(id: "coverage", title: "Count of rows left out", page: .panel, words: "coverage top of"),
        .init(id: "cpu-gate", title: "Busy above", page: .panel, words: "colour severity threshold orange queue"),
        .init(id: "core-critical", title: "A core is full above", page: .panel, words: "colour severity threshold red"),
        .init(id: "record", title: "Keep a history", page: .history, words: "day record minutes disk"),
        .init(id: "alerts-on", title: "Notify me when the Mac stays busy", page: .alerts, words: "notification alert high load"),
        .init(id: "cpu-alert", title: "CPU above", page: .alerts, words: "threshold notification"),
        .init(id: "mem-alert", title: "Memory above", page: .alerts, words: "threshold notification ram"),
        .init(id: "sustain", title: "For at least", page: .alerts, words: "sustained samples"),
        .init(id: "quiet", title: "Again once calm for", page: .alerts, words: "cooldown minutes quiet repeat"),
        .init(id: "app-limits", title: "Tell me when it passes", page: .alerts, words: "app project memory limit notice gigabytes"),
        .init(id: "safeguard-state", title: "Pause the safeguard", page: .safeguard, words: "zrecover watching resume stop kill"),
        .init(id: "safeguard-profile", title: "Profile", page: .safeguard, words: "zrecover engineering creative"),
        .init(id: "safeguard-rules", title: "Rules for some apps", page: .safeguard, words: "zrecover servers chrome browser models steam"),
        .init(id: "safeguard-kept", title: "Never stopped", page: .safeguard, words: "zrecover protect protected list"),
        .init(id: "idle-cadence", title: "Menu bar updates every", page: .speed, words: "idle cadence interval cost"),
        .init(id: "open-cadence", title: "Open panel updates every", page: .speed, words: "cadence interval refresh"),
        .init(id: "login", title: "Open at login", page: .general, words: "launch startup start"),
        .init(id: "switcher", title: "Show in Dock and app switcher", page: .general, words: "alt tab cmd tab dock icon"),
        .init(id: "key-sensors", title: "Keys in Sensors", page: .keyboard, words: "arrows zoom part sensor return escape"),
        .init(id: "updates", title: "Check for updates", page: .about, words: "version new download release"),
        .init(id: "notes", title: "What's new", page: .about, words: "changelog release notes version"),
        .init(id: "places", title: "Where files are kept", page: .about, words: "path folder finder history location"),
        .init(id: "reset", title: "Reset every setting", page: .general, words: "restore factory defaults"),
    ] + SafeguardPage.findable + PanelKeys.allCases.map {
        .init(id: "key-\($0.rawValue)", title: $0.shown.does, page: .keyboard, words: "shortcut key \($0.shown.key)")
    } + GuideTopic.all.flatMap(\.found)
}
