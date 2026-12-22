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
                    .font(.title2.weight(.semibold))
                    .padding(.horizontal, 20)
                    .padding(.top, 40)   // below the title bar, which keeps the app icon and title
                    .padding(.bottom, 2)
                ScrollViewReader { proxy in
                    Form {
                        pageContent
                    }
                    .formStyle(.grouped)
                    .id(page)
                    .transition(.opacity)
                    .animation(Motion.fast, value: page)
                    .onChange(of: currentID) { id in
                        guard let id else { return }
                        withAnimation(Motion.slow) { proxy.scrollTo(id, anchor: .center) }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(minWidth: 680, minHeight: 500)
        .ignoresSafeArea(.container, edges: .top)
        .background(shortcuts)
        // A search kept from last time opens on the page it points at.
        .onAppear { if let first = matches.first { page = first.page } }
    }

    /// Cmd-F finds, Cmd-G and Shift-Cmd-G step through what it found.
    private var shortcuts: some View {
        Group {
            Button("") { searchFocused = true }.keyboardShortcut("f")
            Button("") { step(1) }.keyboardShortcut("g")
            Button("") { step(-1) }.keyboardShortcut("g", modifiers: [.command, .shift])
            ForEach(Array(SettingsPage.allCases.enumerated()), id: \.element) { i, p in
                Button("") { query = ""; page = p }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)")))
            }
        }
        .opacity(0).allowsHitTesting(false).accessibilityHidden(true)
    }

    private func step(_ delta: Int) {
        guard !matches.isEmpty else { return }
        matchIndex = (matchIndex + delta + matches.count) % matches.count
        page = matches[matchIndex].page
    }

    /// The list of pages, on the system's translucent sidebar material.
    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            header
            searchField.padding(.bottom, 6)
            if !query.isEmpty {
                results
            } else {
            ForEach(SettingsPage.allCases) { p in
                Button { page = p } label: {
                    HStack(spacing: 9) {
                        Image(systemName: p.symbol)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(page == p ? Color.white : Color.accentColor)
                            .frame(width: 22, height: 22)
                        Text(p.title)
                            .font(.system(size: 13))
                            .foregroundStyle(page == p ? Color.white : Color.primary)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(page == p ? Color.accentColor : Color.clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(p.title)
            }
            }
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.top, 40)   // clears the window buttons in the see-through title bar
        .frame(width: 200)
        .frame(maxHeight: .infinity)
        .background(VisualEffect(material: .sidebar).ignoresSafeArea())
    }

    /// Who this window belongs to: the app icon, name and version, so the
    /// sidebar does not open on a bare list.
    private var header: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text("sys-monitor").font(.system(size: 13, weight: .semibold))
                Text("Settings · v\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")")
                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
        .padding(.bottom, 8)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(.secondary)
            TextField("Search  ⌘F", text: $query)
                .textFieldStyle(.plain).font(.system(size: 12))
                .focused($searchFocused)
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
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.07)))
    }

    /// What the search found, each with the page it lives on. The current one
    /// is highlighted; Return or Cmd-G moves on, Shift-Cmd-G goes back.
    private var results: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(matches.isEmpty ? "No matches" : "\(min(matchIndex, matches.count - 1) + 1) of \(matches.count)")
                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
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
            .padding(.horizontal, 6).padding(.bottom, 2)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(matches.enumerated()), id: \.element.id) { i, m in
                        Button { matchIndex = i; page = m.page } label: {
                            HStack(spacing: 8) {
                                Image(systemName: m.page.symbol).font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(Color.accentColor).frame(width: 18, height: 18)
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(m.title).font(.system(size: 12))
                                    Text(m.page.title).font(.system(size: 10)).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 6).padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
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
        case .speed:    speedPage
        case .keyboard: keyboardPage
        case .general:  generalPage
        }
    }

    // MARK: - Pages

    @ViewBuilder private var menuBarPage: some View {
        Section { MenuBarPreview(snapshot: store.snapshot) }
        Section("Shown, left to right") {
            // The ones in use, in their order, then the rest.
            ForEach(settings.barCells + BarCell.allCases.filter { !settings.barCells.contains($0) }, id: \.self) { cell in
                cellRow(cell).found("cell-\(cell.rawValue)", currentID)
            }
        }
        .animation(Motion.slow, value: settings.barCells)
        Section("Style") {
            Picker("Units", selection: $settings.throughputUnit) {
                ForEach(ThroughputUnit.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
            .pickerStyle(.segmented)
            .found("units", currentID)
            Toggle("Compact", isOn: $settings.compactGlyph).found("compact", currentID)
            Toggle("Fewer readings on a notched display", isOn: $settings.adaptGlyphToDisplay)
                .found("adapt", currentID)
            if settings.adaptGlyphToDisplay {
                LabeledContent("Kept there") {
                    HStack(spacing: 4) {
                        ForEach(settings.barCells, id: \.self) { c in
                            Toggle(isOn: Binding(get: { settings.narrowBarCells.contains(c) },
                                                 set: { settings.setNarrowCell(c, enabled: $0) })) {
                                Image(systemName: c.symbol).frame(width: 18)
                            }
                            .toggleStyle(.button)
                            .help(c.displayName).accessibilityLabel(c.displayName)
                        }
                    }
                }
                .found("narrow", currentID)
            }
            Toggle("Brighter arrows for faster traffic", isOn: $settings.arrowActivityIndicator)
                .found("arrows", currentID)
        }
    }

    private func cellRow(_ cell: BarCell) -> some View {
        let at = settings.barCells.firstIndex(of: cell)
        let last = settings.barCells.count - 1
        return HStack(spacing: 10) {
            Image(systemName: cell.symbol).foregroundStyle(cell.tint).frame(width: 18)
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
            Picker("Appearance", selection: $settings.appearance) {
                ForEach(SettingsStore.Appearance.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
            .pickerStyle(.segmented)
            .found("appearance", currentID)
            Toggle("Graphs", isOn: $settings.showSparklines).found("sparklines", currentID)
            Toggle("One bar per core", isOn: $settings.showPerCoreStrip).found("percore", currentID)
            valueSlider("Graph length", "\(Int(settings.historyWindowSeconds)) s",
                        $settings.historyWindowSeconds, 60...300, 30).found("history", currentID)
        }
        Section("Processes") {
            stepper("Rows", "\(settings.processCount)", $settings.processCount, 5...25)
            .found("proc-count", currentID)
            Picker("Sorted by", selection: $settings.defaultSort) {
                ForEach(SettingsStore.ProcSort.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
            .found("proc-sort", currentID)
            Toggle("Add up by app", isOn: $settings.groupProcesses).found("group", currentID)
            Toggle("Process numbers", isOn: $settings.showPids).found("pids", currentID)
            Toggle("Count of rows left out", isOn: $settings.showCoverageRow).found("coverage", currentID)
        }
        Section("When CPU changes colour") {
            LevelSlider(title: "Busy above", value: $settings.severityThresholds.cpuWarn, now: cpuNow, tint: .orange)
                .help("Above this, colour follows how much work is waiting")
                .found("cpu-gate", currentID)
            LevelSlider(title: "A core is full above", value: $settings.severityThresholds.cpuCritical, now: cpuNow, tint: .red)
                .found("core-critical", currentID)
        }
    }

    @ViewBuilder private var alertsPage: some View {
        Section {
            Toggle("Notify me when the Mac stays busy", isOn: $settings.alertConfig.enabled).found("alerts-on", currentID)
        }
        // Always here, greyed out while alerts are off, so a search can land on them.
        Group {
            Section {
                LevelSlider(title: "CPU above", value: $settings.alertConfig.cpuThreshold, now: cpuNow, tint: .orange)
                    .found("cpu-alert", currentID)
                LevelSlider(title: "Memory above", value: $settings.alertConfig.memThreshold, now: memNow, tint: .orange)
                    .found("mem-alert", currentID)
                stepper("For at least", sustained, $settings.alertConfig.sustainTicks, 2...30)
                    .found("sustain", currentID)
                stepper("Then quiet for", "\(Int(settings.alertConfig.cooldownSeconds / 60)) min", cooldownMinutes, 1...60)
                    .found("quiet", currentID)
            }
        }
        .disabled(!settings.alertConfig.enabled)
    }

    /// The hold is counted in readings; said here as the time they take.
    private var sustained: String {
        formatSeconds(Double(settings.alertConfig.sustainTicks) * settings.idleCadenceSeconds)
    }

    @ViewBuilder private var speedPage: some View {
        Section {
            Picker("Menu bar updates every", selection: $settings.idleCadenceSeconds) {
                ForEach(SettingsStore.idleCadenceChoices, id: \.self) { Text(formatSeconds($0)).tag($0) }
            }
            .pickerStyle(.segmented)
            .found("idle-cadence", currentID)
            Picker("Open panel updates every", selection: $settings.openCadenceSeconds) {
                ForEach(SettingsStore.openCadenceChoices, id: \.self) { Text(formatSeconds($0)).tag($0) }
            }
            .pickerStyle(.segmented)
            .found("open-cadence", currentID)
        }
        Section { OwnCost() }
    }

    @ViewBuilder private var keyboardPage: some View {
        Section {
            Picker(PanelKeys.open.shown.does, selection: $settings.hotkey) {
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
        Section {
            Toggle("Open at login", isOn: $settings.launchAtLogin).found("login", currentID)
            // Said only when macOS disagrees with the switch.
            if settings.launchAtLogin, settings.launchAtLoginStatus != "enabled", settings.launchAtLoginStatus != "—" {
                Label(settings.launchAtLoginStatus, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange).font(.callout)
            }
            Toggle("Show in Dock and app switcher", isOn: $showsInSwitcher).found("switcher", currentID)
                .onChange(of: showsInSwitcher) { _ in DockPresence.apply() }
                .help("While this window is open")
        }
        Section {
            LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")
            Link("See releases on GitHub", destination: URL(string: "https://github.com/alcatraz627/sys-monitor/releases")!)
                .found("releases", currentID)
            Button("Reset every setting", role: .destructive) { confirmReset = true }
                .found("reset", currentID)
                .confirmationDialog("Reset every setting?", isPresented: $confirmReset) {
                    Button("Reset", role: .destructive) { settings.resetToDefaults() }
                }
        }
    }

    private var cpuNow: Double? {
        if case .ok(let c) = store.snapshot.cpu { return c.overall }
        return nil
    }
    private var memNow: Double? {
        if case .ok(let m) = store.snapshot.memory, m.totalBytes > 0 { return Double(m.usedBytes) / Double(m.totalBytes) }
        return nil
    }

    private func stepper(_ title: String, _ shown: String, _ value: Binding<Int>, _ range: ClosedRange<Int>) -> some View {
        LabeledContent(title) {
            HStack(spacing: 6) {
                Text(shown).monospacedDigit().foregroundStyle(.secondary)
                Stepper(title, value: value, in: range).labelsHidden()
            }
        }
    }

    private func valueSlider(_ title: String, _ shown: String, _ value: Binding<Double>,
                             _ range: ClosedRange<Double>, _ step: Double) -> some View {
        LabeledContent(title) {
            HStack {
                Slider(value: value, in: range, step: step).labelsHidden().frame(width: 180)
                Text(shown).monospacedDigit().foregroundStyle(.secondary).frame(width: 46, alignment: .trailing)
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

/// The pages of the settings window, in sidebar order.
enum SettingsPage: String, CaseIterable, Identifiable {
    case menubar, panel, history, alerts, speed, keyboard, general

    var id: String { rawValue }

    var title: String {
        switch self {
        case .menubar:  return "Menu bar"
        case .panel:    return "Panel"
        case .history:  return "History"
        case .alerts:   return "Alerts"
        case .speed:    return "Speed"
        case .keyboard: return "Keyboard"
        case .general:  return "General"
        }
    }

    var symbol: String {
        switch self {
        case .menubar:  return "menubar.rectangle"
        case .panel:    return "rectangle.split.1x2"
        case .history:  return "chart.bar.xaxis"
        case .alerts:   return "bell.badge"
        case .speed:    return "speedometer"
        case .keyboard: return "keyboard"
        case .general:  return "gearshape"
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
        .init(id: "appearance", title: "Appearance", page: .panel, words: "dark light system theme"),
        .init(id: "sparklines", title: "Graphs", page: .panel, words: "sparklines traces"),
        .init(id: "percore", title: "One bar per core", page: .panel, words: "cores strip cpu"),
        .init(id: "history", title: "Graph length", page: .panel, words: "history window seconds"),
        .init(id: "proc-count", title: "Rows", page: .panel, words: "process list count number"),
        .init(id: "proc-sort", title: "Sorted by", page: .panel, words: "process list order cpu memory"),
        .init(id: "group", title: "Add up by app", page: .panel, words: "group tree helpers chrome"),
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
        .init(id: "idle-cadence", title: "Menu bar updates every", page: .speed, words: "idle cadence interval cost"),
        .init(id: "open-cadence", title: "Open panel updates every", page: .speed, words: "cadence interval refresh"),
        .init(id: "login", title: "Open at login", page: .general, words: "launch startup start"),
        .init(id: "switcher", title: "Show in Dock and app switcher", page: .general, words: "alt tab cmd tab dock icon"),
        .init(id: "releases", title: "See releases on GitHub", page: .general, words: "update version new download"),
        .init(id: "reset", title: "Reset every setting", page: .general, words: "restore factory defaults"),
    ] + PanelKeys.allCases.map {
        .init(id: "key-\($0.rawValue)", title: $0.shown.does, page: .keyboard, words: "shortcut key \($0.shown.key)")
    }

    /// Pages match by their names too, so "alerts" finds the page as well as its settings.
    static func matching(_ query: String) -> [SettingItem] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return [] }
        let pages = SettingsPage.allCases
            .filter { $0.title.lowercased().contains(q) }
            .map { SettingItem(id: "page-" + $0.rawValue, title: $0.title + " page", page: $0, words: "") }
        let items = all.filter { ($0.title + " " + $0.words + " " + $0.page.title).lowercased().contains(q) }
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
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(current == id ? Color.accentColor.opacity(0.22) : Color.clear)
                .padding(-5))
    }
}

extension View {
    func found(_ id: String, _ current: String?) -> some View { modifier(Found(id: id, current: current)) }
}
