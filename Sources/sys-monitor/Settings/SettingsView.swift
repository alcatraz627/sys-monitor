import ClaudeMacKit
import SwiftUI

/// The settings window: a sidebar of pages, like macOS System Settings, with
/// the selected page's controls beside it. Every control is read by exactly
/// one place in the app (cadences by the coordinator, bar style by the glyph,
/// count and sort by the panel, launch-at-login by SMAppService).
struct SettingsView: View {
    @EnvironmentObject var settings: SettingsStore

    @EnvironmentObject var store: MetricsStore
    @AppStorage("settings.page") private var page: SettingsPage = .menubar
    /// The last search stays until it is cleared, across closing the window.
    @AppStorage("settings.search") private var query = ""
    @State private var matchIndex = 0
    @State private var confirmReset = false
    @FocusState private var searchFocused: Bool
    @AppStorage(DockPresence.switcherKey) private var showsInSwitcher = DockPresence.switcherDefault

    private var matches: [SettingItem] { SettingItem.matching(query) }
    /// The control the search is on, highlighted and scrolled to.
    private var currentID: String? {
        guard !matches.isEmpty else { return nil }
        return matches[min(matchIndex, matches.count - 1)].id
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                Text(page.title)
                    .font(.system(size: 17.pt, weight: .semibold))
                    .padding(.horizontal, 20.pt)
                    .padding(.top, 40.pt)   // below the title bar, which keeps the app icon and title
                    .padding(.bottom, 2.pt)
                ZStack(alignment: .topLeading) {
                if page == .about {
                    AboutPage(currentID: currentID).transition(Motion.swap)
                } else if page == .docs {
                    DocsPage(currentID: currentID).transition(Motion.swap)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        if PagePreview.exists(for: page) {
                            PagePreview(page: page)
                                .padding(.horizontal, 20.pt)
                                .padding(.top, 8.pt)
                        }
                        form
                    }
                    .id(page)
                    .transition(Motion.swap)
                }
                }
                .animation(Motion.fast, value: page)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(minWidth: 730.pt, minHeight: 500.pt)
        .ignoresSafeArea(.container, edges: .top)
        .background(shortcuts)
        // Every measurement changes with the size, so the views are made again.
        .id(settings.uiSize)
        // A search kept from last time opens on the page it points at.
        .onAppear { if let first = matches.first { page = first.page } }
    }

    private var form: some View {
        ScrollViewReader { proxy in
            Form { pageContent }
                .formStyle(.grouped)
                .scrollContentBackground(.hidden)
                .font(.system(size: 13.pt))
                .controlSize(settings.uiSize == .small ? .small : settings.uiSize == .large ? .large : .regular)
                .onChange(of: currentID) { id in
                    guard let id else { return }
                    withAnimation(Motion.slow) { proxy.scrollTo(id, anchor: .center) }
                }
        }
    }

    /// Cmd-F finds, Cmd-G and Shift-Cmd-G step through what it found.
    private var shortcuts: some View {
        Group {
            Button("") { searchFocused = true }.keyboardShortcut("f")
            Button("") { step(1) }.keyboardShortcut("g")
            Button("") { step(-1) }.keyboardShortcut("g", modifiers: [.command, .shift])
            Button("") { searchFocused = true }.keyboardShortcut("k")
            Button("") { query = ""; page = .keyboard }.keyboardShortcut("/")
            Button("") { settings.stepSize(1) }.keyboardShortcut("=")
            Button("") { settings.stepSize(-1) }.keyboardShortcut("-")
            Button("") { settings.uiSize = .medium }.keyboardShortcut("0")
            Button("") { turn(-1) }.keyboardShortcut("[")
            Button("") { turn(1) }.keyboardShortcut("]")
            // There is a key for each of the first nine.
            ForEach(Array(SettingsPage.shown.prefix(9).enumerated()), id: \.element) { i, p in
                Button("") { query = ""; page = p }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)")))
            }
        }
        .opacity(0).allowsHitTesting(false).accessibilityHidden(true)
    }

    private func turn(_ by: Int) {
        let all = SettingsPage.shown, at = all.firstIndex(of: page) ?? 0
        query = ""
        page = all[(at + by + all.count) % all.count]
    }

    private func step(_ delta: Int) {
        guard !matches.isEmpty else { return }
        matchIndex = (matchIndex + delta + matches.count) % matches.count
        page = matches[matchIndex].page
    }

    /// The list of pages, on the system's translucent sidebar material.
    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2.pt) {
            header
            searchField.padding(.bottom, 6.pt)
            if !query.isEmpty {
                results
            } else {
            ForEach(SettingsPage.shown) { p in
                SidebarRow(page: p, on: page == p) { page = p }
            }
            }
            Spacer()
            foot
        }
        .padding(.horizontal, 10.pt)
        .padding(.top, 40.pt)   // clears the window buttons in the see-through title bar
        .frame(width: 200.pt)
        .frame(maxHeight: .infinity)
        .background(VisualEffect(material: .sidebar).ignoresSafeArea())
    }

    private var header: some View {
        LiveHeader(snapshot: store.snapshot).padding(.bottom, 8.pt)
    }

    /// Size and appearance, within reach from every page.
    private var foot: some View {
        HStack(spacing: 6.pt) {
            appearanceTabs
            Spacer(minLength: 0)
            SizePicker(size: $settings.uiSize)
        }
        .padding(.bottom, 12.pt)
    }

    private var appearanceTabs: some View {
        TintTabs(tabs: SettingsStore.Appearance.allCases.map {
            .init(id: $0, symbol: $0.symbol, hint: "\($0.displayName) appearance")
        }, selection: $settings.appearance, inWindow: true)
    }

    private var searchField: some View {
        HStack(spacing: 6.pt) {
            Image(systemName: "magnifyingglass").font(.system(size: 11.pt)).foregroundStyle(.secondary)
            TextField("Search  ⌘F", text: $query)
                .textFieldStyle(.plain).font(.system(size: 12.pt))
                .focused($searchFocused)
                // Esc clears the search, and pressed again leaves it.
                .onExitCommand { if query.isEmpty { searchFocused = false } else { query = "" } }
                // Return steps forward, Shift-Return back.
                .onSubmit { step(NSApp.currentEvent?.modifierFlags.contains(.shift) == true ? -1 : 1) }
                .onChange(of: query) { _ in
                    matchIndex = 0
                    if let first = matches.first { page = first.page }
                }
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain).help("Clear the search")
                    .accessibilityLabel("Clear the search")
            }
        }
        .padding(.horizontal, 8.pt).padding(.vertical, 5.pt)
        .background(RoundedRectangle(cornerRadius: 7.pt, style: .continuous).fill(Color.primary.opacity(0.07)))
    }

    /// What the search found, each with the page it lives on. The current one
    /// is highlighted; Return or Cmd-G moves on, Shift-Cmd-G goes back.
    private var results: some View {
        VStack(alignment: .leading, spacing: 2.pt) {
            HStack {
                Text(matches.isEmpty ? "No matches" : "\(min(matchIndex, matches.count - 1) + 1) of \(matches.count)")
                    .font(.system(size: 10.5.pt)).foregroundStyle(.secondary)
                Spacer()
                Button { step(-1) } label: { Image(systemName: "chevron.up") }
                    .buttonStyle(.borderless).disabled(matches.isEmpty)
                    .help(matches.isEmpty ? "No matches to step through" : "Previous match (Shift-Cmd-G)")
                    .accessibilityLabel("Previous match")
                Button { step(1) } label: { Image(systemName: "chevron.down") }
                    .buttonStyle(.borderless).disabled(matches.isEmpty)
                    .help(matches.isEmpty ? "No matches to step through" : "Next match (Cmd-G)")
                    .accessibilityLabel("Next match")
            }
            .padding(.horizontal, 6.pt).padding(.bottom, 2.pt)
            ScrollView {
                VStack(alignment: .leading, spacing: 2.pt) {
                    ForEach(Array(matches.enumerated()), id: \.element.id) { i, m in
                        Button { matchIndex = i; page = m.page } label: {
                            HStack(spacing: 8.pt) {
                                Image(systemName: m.page.symbol).font(.system(size: 12.pt, weight: .medium))
                                    .foregroundStyle(Color.accentColor).frame(width: 18.pt, height: 18.pt)
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(m.title).font(.system(size: 12.pt))
                                    Text(m.page.title).font(.system(size: 10.pt)).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 6.pt).padding(.vertical, 4.pt)
                            .background(RoundedRectangle(cornerRadius: 6.pt, style: .continuous)
                                .fill(i == matchIndex ? Color.accentColor.opacity(0.25) : Color.clear))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    @ViewBuilder private var pageContent: some View {
        switch page {
        case .menubar:  menuBarPage
        case .panel:    panelPage
        case .history:  HistoryPage(currentID: currentID)
        case .alerts:   alertsPage
        case .safeguard: SafeguardPage(currentID: currentID)
        case .speed:    speedPage
        case .keyboard: keyboardPage
        case .general:  generalPage
        case .docs, .about: EmptyView()
        }
    }

    // MARK: - Pages

    @ViewBuilder private var menuBarPage: some View {
        Section("Shown, left to right") {
            // The ones in use, in their order, then the rest.
            ForEach(settings.barCells + BarCell.allCases.filter { !settings.barCells.contains($0) }, id: \.self) { cell in
                cellRow(cell).found("cell-\(cell.rawValue)", currentID)
            }
        }
        .animation(Motion.slow, value: settings.barCells)
        Section("Style") {
            LabeledContent("Units", "ruler") {
                figures(ThroughputUnit.allCases, \.displayName, $settings.throughputUnit)
            }
            .found("units", currentID)
            Toggle("Compact", "rectangle.compress.vertical", isOn: $settings.compactGlyph).found("compact", currentID)
            Toggle("Fewer readings on a notched display", "laptopcomputer", isOn: $settings.adaptGlyphToDisplay)
                .found("adapt", currentID)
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
                .found("narrow", currentID)
            }
            Toggle("Brighter arrows for faster traffic", "arrow.up.arrow.down", isOn: $settings.arrowActivityIndicator)
                .found("arrows", currentID)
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
            Toggle("Graphs", "chart.xyaxis.line", isOn: $settings.showSparklines).found("sparklines", currentID)
            if settings.showSparklines {
                LookPicker(looks: GraphLook.allCases, name: \.displayName, selection: $settings.graphLook) { l in
                    GraphView(buffer: LookSample.buffer, height: 30, tint: DesignTokens.cpuTint, fixed: l)
                }
                .found("graph-look", currentID)
            }
            LabeledContent("Bars", "chart.bar.fill") { EmptyView() }
            LookPicker(looks: BarLook.allCases, name: \.displayName, selection: $settings.barLook) { l in
                BarLayers(values: [0.74, 0.42, 0.9], colors: [DesignTokens.cpuTint, DesignTokens.memTint, DesignTokens.diskTint].map { NSColor($0) },
                          gap: 4, track: NSColor.secondaryLabelColor.withAlphaComponent(0.18), look: l)
            }
            .found("bar-look", currentID)
            Toggle("Cores", "cpu", isOn: $settings.showPerCoreStrip).found("percore", currentID)
            if settings.showPerCoreStrip {
                LookPicker(looks: CoreLook.allCases, name: \.displayName, selection: $settings.coreLook) { l in
                    let plan = CorePlan(look: l, count: LookSample.cores.count)
                    plan.drawing(LookSample.cores, settings.barLook) { _ in NSColor(DesignTokens.cpuTint) }.frame(height: plan.height)
                }
                .found("core-look", currentID)
            }
            Toggle("Glow while the Mac is busy", "light.max", isOn: $settings.verdictGlow).found("glow", currentID)
            valueSlider("Graph length", "clock", "\(Int(settings.historyWindowSeconds)) s",
                        $settings.historyWindowSeconds, 60...300, 30).found("history", currentID)
        }
        Section("Processes") {
            stepper("Rows", "list.number", "\(settings.processCount)", $settings.processCount, 5...25)
            .found("proc-count", currentID)
            Picker("Sorted by", "arrow.up.arrow.down.circle", selection: $settings.defaultSort) {
                ForEach(SettingsStore.ProcSort.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
            .found("proc-sort", currentID)
            LabeledContent("List shows", "square.stack") {
                TintTabs(tabs: [ListView.processes, .apps, .projects].map {
                    .init(id: $0, label: $0.displayName, symbol: $0.symbol, hint: $0 == .processes ? "Every process on its own" : "Added up by \($0 == .apps ? "app" : "project")")
                }, selection: $settings.listView, inWindow: true)
            }
            .found("group", currentID)
            Toggle("Process numbers", "number", isOn: $settings.showPids).found("pids", currentID)
            Toggle("Count of rows left out", "ellipsis", isOn: $settings.showCoverageRow).found("coverage", currentID)
        }
        Section("When CPU changes colour") {
            LevelSlider(title: "Busy above", symbol: "flame", value: $settings.severityThresholds.cpuWarn, now: cpuNow, tint: .orange)
                .help("Above this, colour follows how much work is waiting")
                .found("cpu-gate", currentID)
            LevelSlider(title: "A core is full above", symbol: "exclamationmark.triangle", value: $settings.severityThresholds.cpuCritical, now: cpuNow, tint: .red)
                .found("core-critical", currentID)
        }
    }

    @ViewBuilder private var alertsPage: some View {
        Section {
            Toggle("Notify me when the Mac stays busy", "bell", isOn: $settings.alertConfig.enabled).found("alerts-on", currentID)
        }
        // Always here, greyed out while alerts are off, so a search can land on them.
        Group {
            Section {
                LevelSlider(title: "CPU above", symbol: "cpu", value: $settings.alertConfig.cpuThreshold, now: cpuNow, tint: .orange)
                    .found("cpu-alert", currentID)
                LevelSlider(title: "Memory above", symbol: "memorychip", value: $settings.alertConfig.memThreshold, now: memNow, tint: .orange)
                    .found("mem-alert", currentID)
                stepper("For at least", "timer", sustained, $settings.alertConfig.sustainTicks, 2...30)
                    .found("sustain", currentID)
                stepper("Then quiet for", "moon.zzz", "\(Int(settings.alertConfig.cooldownSeconds / 60)) min", cooldownMinutes, 1...60)
                    .found("quiet", currentID)
            }
        }
        .disabled(!settings.alertConfig.enabled)
        LimitList().found("app-limits", currentID)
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
            .found("idle-cadence", currentID)
            LabeledContent("Open panel updates every", "rectangle.split.1x2") {
                figures(SettingsStore.openCadenceChoices, formatSeconds, $settings.openCadenceSeconds)
            }
            .found("open-cadence", currentID)
        }
        Section { OwnCost() }
    }

    @ViewBuilder private var keyboardPage: some View {
        Section {
            Picker(PanelKeys.open.shown.does, "keyboard", selection: $settings.hotkey) {
                ForEach(PanelHotkey.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .found("key-open", currentID)
            if settings.hotkeyTaken {
                Label("Another app has this key", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange).font(.callout)
            }
        }
        Section("In the panel") {
            ForEach(PanelKeys.allCases.filter { $0 != .open }) { k in
                LabeledContent(k.shown.does) { KeyCap(text: k.shown.key) }.found("key-\(k.rawValue)", currentID)
            }
        }
    }

    @ViewBuilder private var generalPage: some View {
        Section("Look") {
            LabeledContent("Appearance", "circle.lefthalf.filled") { appearanceTabs }
                .found("appearance", currentID)
            LabeledContent("Size", "textformat.size") { SizePicker(size: $settings.uiSize) }
                .found("size", currentID)
        }
        Section {
            Toggle("Open at login", "power", isOn: $settings.launchAtLogin).found("login", currentID)
            // Said only when macOS disagrees with the switch.
            if settings.launchAtLogin, settings.launchAtLoginStatus != "enabled", settings.launchAtLoginStatus != "—" {
                Label(settings.launchAtLoginStatus, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange).font(.callout)
            }
            Toggle("Show in Dock and app switcher", "dock.rectangle", isOn: $showsInSwitcher).found("switcher", currentID)
                .onChange(of: showsInSwitcher) { _ in DockPresence.apply() }
                .help("While this window is open")
        }
        Section {
            if !settings.keptLeftovers.isEmpty {
                LabeledContent("Kept in left behind", "eye.slash", value: "\(settings.keptLeftovers.count)")
                Button("List them again") { settings.keptLeftovers = [] }
            }
            Button("Reset every setting", role: .destructive) { confirmReset = true }
                .found("reset", currentID)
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
            get: { Int(settings.alertConfig.cooldownSeconds / 60) },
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

/// One page in the sidebar: a coloured tile and a name, as in System Settings.
private struct SidebarRow: View {
    let page: SettingsPage
    let on: Bool
    let open: () -> Void
    @State private var over = false

    var body: some View {
        Button(action: open) {
            HStack(spacing: 8.pt) {
                Image(systemName: page.symbol)
                    .font(.system(size: 11.pt, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 21.pt, height: 21.pt)
                    .background(RoundedRectangle(cornerRadius: 5.5.pt, style: .continuous)
                        .fill(page.tint.gradient)
                        .shadow(color: .black.opacity(0.18), radius: 0.75, y: 0.5))
                    .scaleEffect(over && !on ? 1.06 : 1)
                Text(page.title).font(.system(size: 13.pt))
                    .foregroundStyle(on ? Color.white : Color.primary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 7.pt)
            .padding(.vertical, 4.pt)
            .background(RoundedRectangle(cornerRadius: 7.pt, style: .continuous)
                .fill(on ? Color.accentColor : Color.primary.opacity(over ? 0.07 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { over = $0 }
        .animation(Motion.fast, value: over)
        .accessibilityLabel(page.title)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Three letters, each as large as the size it sets.
private struct SizePicker: View {
    @Binding var size: UISize
    @State private var over: UISize?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 1.pt) {
            ForEach(UISize.allCases, id: \.self) { s in
                Button { size = s } label: {
                    Text("A")
                        .font(.system(size: (s == .small ? 10 : s == .medium ? 13 : 16).pt, weight: size == s ? .bold : .medium))
                        .foregroundStyle(size == s ? Color.accentColor : over == s ? Color.primary : Color.secondary)
                        .frame(width: 20.pt, height: 22.pt)
                        .background(RoundedRectangle(cornerRadius: 5.pt, style: .continuous)
                            .fill(Color.accentColor.opacity(size == s ? 0.16 : 0)))
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .onHover { over = $0 ? s : nil }
                .help("\(s.displayName) size")
                .accessibilityLabel("\(s.displayName) size")
                .accessibilityAddTraits(size == s ? .isSelected : [])
            }
        }
    }
}

extension SettingsStore.Appearance {
    var symbol: String { self == .system ? "circle.lefthalf.filled" : self == .light ? "sun.max" : "moon" }
}

/// The pages of the settings window, in sidebar order.
enum SettingsPage: String, CaseIterable, Identifiable {
    case menubar, panel, history, alerts, safeguard, speed, keyboard, general, docs, about

    /// The safeguard has a page only on a Mac that runs one.
    static var shown: [SettingsPage] { allCases.filter { $0 != .safeguard || Safeguard.exists } }

    var id: String { rawValue }

    /// Makes Settings open here, with no search left over to pull it elsewhere.
    func choose() {
        UserDefaults.standard.set("", forKey: "settings.search")
        UserDefaults.standard.set(rawValue, forKey: "settings.page")
    }

    var title: String {
        switch self {
        case .menubar:  return "Menu bar"
        case .panel:    return "Panel"
        case .history:  return "History"
        case .alerts:   return "Alerts"
        case .safeguard: return "Safeguard"
        case .speed:    return "Speed"
        case .keyboard: return "Keyboard"
        case .general:  return "General"
        case .docs:     return "Docs"
        case .about:    return "About"
        }
    }

    var symbol: String {
        switch self {
        case .menubar:  return "menubar.rectangle"
        case .panel:    return "rectangle.split.1x2"
        case .history:  return "chart.bar.xaxis"
        case .alerts:   return "bell.badge"
        case .safeguard: return "shield.lefthalf.filled"
        case .speed:    return "speedometer"
        case .keyboard: return "keyboard"
        case .general:  return "gearshape"
        case .docs:     return "book"
        case .about:    return "info"
        }
    }

    /// The colour of its tile in the sidebar.
    var tint: Color {
        switch self {
        case .menubar:  return .blue
        case .panel:    return .indigo
        case .history:  return .orange
        case .alerts:   return .red
        case .safeguard: return .green
        case .speed:    return .teal
        case .keyboard: return .gray
        case .general:  return .gray
        case .docs:     return .brown
        case .about:    return .purple
        }
    }
}

/// One thing the settings search can find: a page or a single setting.
struct SettingItem: Identifiable {
    let id: String
    let title: String
    let page: SettingsPage
    let words: String

    static let all: [SettingItem] = BarCell.allCases.map {
        .init(id: "cell-\($0.rawValue)", title: "\($0.displayName) in the menu bar", page: .menubar, words: "reading order")
    } + [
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
        .init(id: "quiet", title: "Then quiet for", page: .alerts, words: "cooldown minutes"),
        .init(id: "app-limits", title: "Tell me when it passes", page: .alerts, words: "app project memory limit notice gigabytes"),
        .init(id: "safeguard-state", title: "Pause the safeguard", page: .safeguard, words: "zrecover watching resume stop kill"),
        .init(id: "safeguard-profile", title: "Profile", page: .safeguard, words: "zrecover engineering creative"),
        .init(id: "safeguard-warn_proc_gb", title: "Warn above", page: .safeguard, words: "zrecover memory process gigabytes"),
        .init(id: "safeguard-kill_proc_gb", title: "Stop above", page: .safeguard, words: "zrecover memory process kill gigabytes cap"),
        .init(id: "safeguard-cpu_demote_cores", title: "Slow above", page: .safeguard, words: "zrecover cpu cores priority"),
        .init(id: "safeguard-swap_warn_gb", title: "Memory is short above", page: .safeguard, words: "zrecover swap pressure"),
        .init(id: "safeguard-freeze_load_ratio", title: "Overloaded above", page: .safeguard, words: "zrecover freeze load"),
        .init(id: "safeguard-rules", title: "Rules for some apps", page: .safeguard, words: "zrecover servers chrome browser models steam"),
        .init(id: "safeguard-kept", title: "Never stopped", page: .safeguard, words: "zrecover protect protected list"),
        .init(id: "idle-cadence", title: "Menu bar updates every", page: .speed, words: "idle cadence interval cost"),
        .init(id: "open-cadence", title: "Open panel updates every", page: .speed, words: "cadence interval refresh"),
        .init(id: "login", title: "Open at login", page: .general, words: "launch startup start"),
        .init(id: "switcher", title: "Show in Dock and app switcher", page: .general, words: "alt tab cmd tab dock icon"),
        .init(id: "updates", title: "Check for updates", page: .about, words: "version new download release"),
        .init(id: "notes", title: "What's new", page: .about, words: "changelog release notes version"),
        .init(id: "places", title: "Where files are kept", page: .about, words: "path folder finder history location"),
        .init(id: "reset", title: "Reset every setting", page: .general, words: "restore factory defaults"),
    ] + PanelKeys.allCases.map {
        .init(id: "key-\($0.rawValue)", title: $0.shown.does, page: .keyboard, words: "shortcut key \($0.shown.key)")
    } + GuideTopic.all.flatMap(\.found)

    /// Pages match by their names too, so "alerts" finds the page as well as its settings.
    static func matching(_ query: String) -> [SettingItem] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return [] }
        let pages = SettingsPage.shown
            .filter { $0.title.lowercased().contains(q) }
            .map { SettingItem(id: "page-" + $0.rawValue, title: $0.title + " page", page: $0, words: "") }
        let items = all.filter { SettingsPage.shown.contains($0.page) && ($0.title + " " + $0.words + " " + $0.page.title).lowercased().contains(q) }
        return pages + items
    }
}

/// Highlights the setting the search is on, and gives it an id to scroll to.
private struct Found: ViewModifier {
    let id: String
    let current: String?

    func body(content: Content) -> some View {
        content
            .id(id)
            .background(RoundedRectangle(cornerRadius: 6.pt, style: .continuous)
                .fill(current == id ? Color.accentColor.opacity(0.22) : Color.clear)
                .padding(-5.pt))
    }
}

extension View {
    func found(_ id: String, _ current: String?) -> some View { modifier(Found(id: id, current: current)) }
}
