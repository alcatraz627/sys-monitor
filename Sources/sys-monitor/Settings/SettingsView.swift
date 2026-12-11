import ClaudeMacKit
import SwiftUI

/// The settings window: a sidebar of pages, like macOS System Settings, with
/// the selected page's controls beside it. Every control is read by exactly
/// one place in the app (cadences by the coordinator, bar style by the glyph,
/// count and sort by the panel, launch-at-login by SMAppService).
struct SettingsView: View {
    @EnvironmentObject var settings: SettingsStore

    @State private var page: SettingsPage = .sampling
    /// The last search stays until it is cleared, across closing the window.
    @AppStorage("settings.search") private var query = ""
    @State private var matchIndex = 0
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
                    .onChange(of: currentID) { id in
                        guard let id else { return }
                        withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .center) }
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
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 22, height: 22)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(p.tint.gradient))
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
                                Image(systemName: m.page.symbol).font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.white).frame(width: 18, height: 18)
                                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(m.page.tint.gradient))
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
        case .sampling:
            Section {
                Picker("Idle cadence", selection: $settings.idleCadenceSeconds) {
                    ForEach(SettingsStore.idleCadenceChoices, id: \.self) { v in
                        Text("\(formatSeconds(v))").tag(v)
                    }
                }
                .pickerStyle(.menu)
                .help("Glyph refresh rate with the panel closed")
                .found("idle-cadence", currentID)
                
                Picker("Open cadence", selection: $settings.openCadenceSeconds) {
                    ForEach(SettingsStore.openCadenceChoices, id: \.self) { v in
                        Text("\(formatSeconds(v))").tag(v)
                    }
                }
                .pickerStyle(.menu)
                .help("Refresh rate with the panel open")
                .found("open-cadence", currentID)
                
                if settings.idleCadenceSeconds < settings.openCadenceSeconds {
                    Label("Idle cadence is being held to match open cadence",
                          systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                        .font(.caption)
                }
            }
        case .menubar:
            Section {
                Text("Enable one or more metrics, then order them. They render left-to-right in the menu bar in the order listed below.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("CPU",       isOn: cellBinding(.cpu)).found("cell-cpu", currentID)
                Toggle("Memory",    isOn: cellBinding(.mem)).found("cell-mem", currentID)
                Toggle("Network",   isOn: cellBinding(.net)).found("cell-net", currentID)
                Toggle("Disk I/O",  isOn: cellBinding(.disk)).found("cell-disk", currentID)
                Toggle("Battery",   isOn: cellBinding(.battery)).found("cell-battery", currentID)
                if settings.barCells.count == 1 {
                    Label("At least one metric must remain enabled",
                          systemImage: "info.circle")
                        .foregroundStyle(.secondary)
                        .font(.caption)
                }
                
                // Order of the enabled cells. Up/down nudges one slot; the
                // chevrons disable at the ends.
                ForEach(Array(settings.barCells.enumerated()), id: \.element) { idx, cell in
                    HStack {
                        Text("\(idx + 1).")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                        Text(cell.displayName)
                        Spacer()
                        Button { settings.moveBarCell(cell, up: true) } label: {
                            Image(systemName: "chevron.up")
                        }
                        .buttonStyle(.borderless)
                        .disabled(idx == 0)
                        .help(idx == 0 ? "Already first" : "Move \(cell.displayName) up")
                        .accessibilityLabel("Move \(cell.displayName) up")
                        Button { settings.moveBarCell(cell, up: false) } label: {
                            Image(systemName: "chevron.down")
                        }
                        .buttonStyle(.borderless)
                        .disabled(idx == settings.barCells.count - 1)
                        .help(idx == settings.barCells.count - 1 ? "Already last" : "Move \(cell.displayName) down")
                        .accessibilityLabel("Move \(cell.displayName) down")
                    }
                }
                
                Toggle("Activity-brightness arrows (NET / DISK)",
                       isOn: $settings.arrowActivityIndicator)
                    .help("Brighter arrows for faster NET and DISK traffic")
                    .found("arrows", currentID)
                Toggle("Compact glyph", isOn: $settings.compactGlyph)
                    .help("Smaller menu bar glyph")
                    .found("compact", currentID)
                Toggle("Adapt to a cramped menu bar", isOn: $settings.adaptGlyphToDisplay)
                    .help("Use fewer cells when the menu bar is cramped")
                    .found("adapt", currentID)
                Toggle("Group processes by app", isOn: $settings.groupProcesses)
                    .help("One row per app, helper processes included")
                    .found("group", currentID)
                
                Picker("Throughput units", selection: $settings.throughputUnit) {
                    ForEach(ThroughputUnit.allCases, id: \.self) { u in
                        Text(u.displayName).tag(u)
                    }
                }
                .pickerStyle(.segmented)
                .help("Show NET and DISK in bytes or bits per second")
                .found("units", currentID)
            }
        case .colours:
            Section {
                Text("CPU busy gate: below this, CPU never turns orange or red whatever the run queue does. Above it, the queue decides.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                thresholdSlider("CPU busy gate", value: $settings.severityThresholds.cpuWarn).found("cpu-gate", currentID)
                thresholdSlider("Per-core critical", value: $settings.severityThresholds.cpuCritical).found("core-critical", currentID)
                Text("Memory has no threshold to set. Its colour comes from reclaim — pages faulted back out of the compressor or in from swap — because a machine can sit at 90% and be perfectly calm, or at 71% and be thrashing. Alert thresholds are on the Alerts page.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .alerts:
            Section {
                Toggle("Notify on sustained high load", isOn: $settings.alertConfig.enabled)
                    .help("Notify when CPU or memory stays high")
                    .found("alerts-on", currentID)
                if settings.alertConfig.enabled {
                    thresholdSlider("CPU alert at",    value: $settings.alertConfig.cpuThreshold)
                        .help("Alert when CPU stays above this")
                        .found("cpu-alert", currentID)
                    thresholdSlider("Memory alert at", value: $settings.alertConfig.memThreshold)
                        .help("Alert when memory stays above this")
                        .found("mem-alert", currentID)
                    Stepper(value: $settings.alertConfig.sustainTicks, in: 2...30) {
                        HStack {
                            Text("Sustained for")
                            Spacer()
                            Text("\(settings.alertConfig.sustainTicks) samples")
                                .foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                    .help("Readings in a row above the threshold before alerting")
                    .found("sustain", currentID)
                    Stepper(value: cooldownMinutes, in: 1...60) {
                        HStack {
                            Text("Quiet period after")
                            Spacer()
                            Text("\(Int(settings.alertConfig.cooldownSeconds / 60)) min")
                                .foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                    .help("Minutes of silence after an alert")
                    .found("quiet", currentID)
                }
            }
        case .panel:
            Section {
                Toggle("Sparklines", isOn: $settings.showSparklines)
                    .help("Small history traces under each metric")
                    .found("sparklines", currentID)
                Toggle("Per-core strip", isOn: $settings.showPerCoreStrip)
                    .help("One bar per core under the CPU graph")
                    .found("percore", currentID)
                Toggle("Coverage row", isOn: $settings.showCoverageRow)
                    .help("The dim \"top N of M\" line below the list")
                    .found("coverage", currentID)
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("History window")
                        Spacer()
                        Text("\(Int(settings.historyWindowSeconds)) s")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Slider(value: $settings.historyWindowSeconds, in: 60...300, step: 30)
                }
                .help("How much history the sparklines keep")
                .found("history", currentID)
            }
        case .processes:
            Section {
                Stepper(value: $settings.processCount, in: 5...25, step: 1) {
                    HStack {
                        Text("Default count")
                        Spacer()
                        Text("\(settings.processCount)")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                .help("Rows shown in the process list")
                .found("proc-count", currentID)
                Picker("Default sort", selection: $settings.defaultSort) {
                    ForEach(SettingsStore.ProcSort.allCases, id: \.self) { s in
                        Text(s.displayName).tag(s)
                    }
                }
                .pickerStyle(.menu)
                .help("The metric the process list starts sorted by")
                .found("proc-sort", currentID)
            }
        case .general:
            Section("Startup") {
                Toggle("Launch at login", isOn: $settings.launchAtLogin).found("login", currentID)
                HStack {
                    Text("Login item").foregroundStyle(.secondary)
                    Spacer()
                    Text(settings.launchAtLoginStatus)
                        .foregroundStyle(.secondary)
                        .monospaced()
                }
                .font(.caption)
            }
            Section("Window") {
                Toggle("Show in Dock and app switcher", isOn: $showsInSwitcher).found("switcher", currentID)
                    .onChange(of: showsInSwitcher) { _ in DockPresence.apply() }
                    .help("Dock icon and app switcher entry while Settings is open")
            }
            Section {
                Button("Reset to defaults", role: .destructive) {
                    settings.resetToDefaults()
                }
                .help("Restore every setting above to its default")
                .found("reset", currentID)
                Text("Settings apply live. Cadence changes re-baseline rate metrics for one tick (the glyph briefly shows “—”).")
                    .foregroundStyle(.secondary)
                    .font(.caption)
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

    /// A labeled 0–100% slider for one severity threshold. Coarse 5% steps
    /// — finer granularity isn't meaningful for a color band.
    private func thresholdSlider(_ label: String, value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(label)
                Spacer()
                Text("\(Int((value.wrappedValue * 100).rounded()))%")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Slider(value: value, in: 0.30...0.99, step: 0.05)
        }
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
        case sampling
        case menubar
        case colours
        case alerts
        case panel
        case processes
        case general

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sampling: return "Sampling"
        case .menubar: return "Menu bar"
        case .colours: return "Colours"
        case .alerts: return "Alerts"
        case .panel: return "Panel"
        case .processes: return "Processes"
        case .general: return "General"
        }
    }

    var symbol: String {
        switch self {
        case .sampling: return "timer"
        case .menubar: return "menubar.rectangle"
        case .colours: return "paintpalette"
        case .alerts: return "bell.badge"
        case .panel: return "rectangle.split.3x1"
        case .processes: return "list.bullet.rectangle"
        case .general: return "gearshape"
        }
    }

    var tint: Color {
        switch self {
        case .sampling: return .blue
        case .menubar: return .indigo
        case .colours: return .orange
        case .alerts: return .red
        case .panel: return .teal
        case .processes: return .green
        case .general: return .gray
        }
    }
}

/// One thing the settings search can find: a page or a single setting.
struct SettingItem: Identifiable {
    let id: String
    let title: String
    let page: SettingsPage
    let words: String

    static let all: [SettingItem] = [
        .init(id: "idle-cadence", title: "Idle cadence", page: .sampling, words: "glyph update closed cpu cost interval"),
        .init(id: "open-cadence", title: "Open cadence", page: .sampling, words: "dropdown panel update interval"),
        .init(id: "cell-cpu", title: "CPU in the menu bar", page: .menubar, words: "glyph cell processor"),
        .init(id: "cell-mem", title: "Memory in the menu bar", page: .menubar, words: "glyph cell ram"),
        .init(id: "cell-net", title: "Network in the menu bar", page: .menubar, words: "glyph cell throughput"),
        .init(id: "cell-disk", title: "Disk I/O in the menu bar", page: .menubar, words: "glyph cell read write"),
        .init(id: "cell-battery", title: "Battery in the menu bar", page: .menubar, words: "glyph cell power charge"),
        .init(id: "arrows", title: "Activity-brightness arrows", page: .menubar, words: "net disk arrow brightness"),
        .init(id: "compact", title: "Compact glyph", page: .menubar, words: "small tight density"),
        .init(id: "adapt", title: "Adapt to a cramped menu bar", page: .menubar, words: "notch narrow laptop width"),
        .init(id: "group", title: "Group processes by app", page: .menubar, words: "tree helpers chrome"),
        .init(id: "units", title: "Throughput units", page: .menubar, words: "bytes bits per second rate"),
        .init(id: "cpu-gate", title: "CPU busy gate", page: .colours, words: "severity threshold orange red run queue"),
        .init(id: "core-critical", title: "Per-core critical", page: .colours, words: "severity threshold core red"),
        .init(id: "alerts-on", title: "Notify on sustained high load", page: .alerts, words: "notification alert"),
        .init(id: "cpu-alert", title: "CPU alert at", page: .alerts, words: "threshold notification"),
        .init(id: "mem-alert", title: "Memory alert at", page: .alerts, words: "threshold notification ram"),
        .init(id: "sustain", title: "Sustained for", page: .alerts, words: "samples debounce"),
        .init(id: "quiet", title: "Quiet period after", page: .alerts, words: "cooldown minutes"),
        .init(id: "sparklines", title: "Sparklines", page: .panel, words: "history traces graph"),
        .init(id: "percore", title: "Per-core strip", page: .panel, words: "cores bars cpu graph"),
        .init(id: "coverage", title: "Coverage row", page: .panel, words: "top processes line"),
        .init(id: "history", title: "History window", page: .panel, words: "seconds sparkline length"),
        .init(id: "proc-count", title: "Default count", page: .processes, words: "process list rows number"),
        .init(id: "proc-sort", title: "Default sort", page: .processes, words: "process list order cpu memory"),
        .init(id: "login", title: "Launch at login", page: .general, words: "startup start login item"),
        .init(id: "switcher", title: "Show in Dock and app switcher", page: .general, words: "alt tab cmd tab dock icon"),
        .init(id: "reset", title: "Reset to defaults", page: .general, words: "restore factory defaults"),
    ]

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

private extension View {
    func found(_ id: String, _ current: String?) -> some View { modifier(Found(id: id, current: current)) }
}
