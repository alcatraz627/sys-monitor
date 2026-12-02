import SwiftUI

/// The settings window: a sidebar of pages, like macOS System Settings, with
/// the selected page's controls beside it. Every control is read by exactly
/// one place in the app (cadences by the coordinator, bar style by the glyph,
/// count and sort by the panel, launch-at-login by SMAppService).
struct SettingsView: View {
    @EnvironmentObject var settings: SettingsStore

    @State private var page: SettingsPage = .sampling

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                Text(page.title)
                    .font(.title2.weight(.semibold))
                    .padding(.horizontal, 20)
                    .padding(.top, 14)
                    .padding(.bottom, 2)
                Form {
                    pageContent
                }
                .formStyle(.grouped)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(minWidth: 680, minHeight: 500)
        .ignoresSafeArea(.container, edges: .top)
    }

    /// The list of pages, on the system's translucent sidebar material.
    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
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
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.top, 52)   // clears the window buttons in the see-through title bar
        .frame(width: 200)
        .frame(maxHeight: .infinity)
        .background(VisualEffect(material: .sidebar).ignoresSafeArea())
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
                .help("How often the bar glyph updates while the dropdown is closed. Smaller values cost more idle CPU.")
                
                Picker("Open cadence", selection: $settings.openCadenceSeconds) {
                    ForEach(SettingsStore.openCadenceChoices, id: \.self) { v in
                        Text("\(formatSeconds(v))").tag(v)
                    }
                }
                .pickerStyle(.menu)
                .help("How often everything in the open dropdown updates. Constraint: idle cadence must be ≥ open cadence.")
                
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
                Toggle("CPU",       isOn: cellBinding(.cpu))
                Toggle("Memory",    isOn: cellBinding(.mem))
                Toggle("Network",   isOn: cellBinding(.net))
                Toggle("Disk I/O",  isOn: cellBinding(.disk))
                Toggle("Battery",   isOn: cellBinding(.battery))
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
                        Button { settings.moveBarCell(cell, up: false) } label: {
                            Image(systemName: "chevron.down")
                        }
                        .buttonStyle(.borderless)
                        .disabled(idx == settings.barCells.count - 1)
                    }
                }
                
                Toggle("Activity-brightness arrows (NET / DISK)",
                       isOn: $settings.arrowActivityIndicator)
                    .help("Arrow brightness scales logarithmically with throughput — dim at idle, bright at high transfer. No animation, no extra CPU.")
                Toggle("Compact glyph", isOn: $settings.compactGlyph)
                    .help("Shrink the menu-bar glyph — smaller icons, bars, and text for a tighter footprint.")
                Toggle("Adapt to a cramped menu bar", isOn: $settings.adaptGlyphToDisplay)
                    .help("On a notched laptop the menu bar gives status items about 664 pt in total. Four cells at standard density take 423 pt of that, so macOS silently drops somebody. When this is on, the glyph switches to a narrow profile there and keeps the full one on a roomier display.")
                Toggle("Group processes by app", isOn: $settings.groupProcesses)
                    .help("Show one row per process tree instead of one per process, so a browser's helpers count toward the browser. Chrome reads about 3.8 GB across 42 processes whose largest single row is under 500 MB. Turn it off to hunt one runaway pid.")
                
                Picker("Throughput units", selection: $settings.throughputUnit) {
                    ForEach(ThroughputUnit.allCases, id: \.self) { u in
                        Text(u.displayName).tag(u)
                    }
                }
                .pickerStyle(.segmented)
                .help("How NET / DISK rates read, in the glyph and the panel. Bytes/s matches Activity Monitor and disk benchmarks; bits/s matches NIC and ISP quoting.")
            }
        case .colours:
            Section {
                Text("CPU busy gate: below this, CPU never turns orange or red whatever the run queue does. Above it, the queue decides.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                thresholdSlider("CPU busy gate", value: $settings.severityThresholds.cpuWarn)
                thresholdSlider("Per-core critical", value: $settings.severityThresholds.cpuCritical)
                Text("Memory has no threshold to set. Its colour comes from reclaim — pages faulted back out of the compressor or in from swap — because a machine can sit at 90% and be perfectly calm, or at 71% and be thrashing. Alert thresholds are separate, below.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .alerts:
            Section {
                Toggle("Notify on sustained high load", isOn: $settings.alertConfig.enabled)
                    .help("Posts a notification when CPU or memory stays above its threshold for a while — the one feature that's useful while the panel is closed.")
                if settings.alertConfig.enabled {
                    thresholdSlider("CPU alert at",    value: $settings.alertConfig.cpuThreshold)
                    thresholdSlider("Memory alert at", value: $settings.alertConfig.memThreshold)
                    Stepper(value: $settings.alertConfig.sustainTicks, in: 2...30) {
                        HStack {
                            Text("Sustained for")
                            Spacer()
                            Text("\(settings.alertConfig.sustainTicks) samples")
                                .foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                    Stepper(value: cooldownMinutes, in: 1...60) {
                        HStack {
                            Text("Quiet period after")
                            Spacer()
                            Text("\(Int(settings.alertConfig.cooldownSeconds / 60)) min")
                                .foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                }
            }
        case .panel:
            Section {
                Toggle("Sparklines", isOn: $settings.showSparklines)
                    .help("The small history traces under CPU / MEM / NET / DISK.")
                Toggle("Per-core strip", isOn: $settings.showPerCoreStrip)
                    .help("The row of one bar per CPU core under the CPU graph.")
                Toggle("Coverage row", isOn: $settings.showCoverageRow)
                    .help("The dim \"top N of M processes\" line below the list.")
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
                .help("How much history the sparklines keep. Widening fills in over time; narrowing trims immediately.")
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
                Picker("Default sort", selection: $settings.defaultSort) {
                    ForEach(SettingsStore.ProcSort.allCases, id: \.self) { s in
                        Text(s.displayName).tag(s)
                    }
                }
                .pickerStyle(.segmented)
            }
        case .general:
            Section("Startup") {
                Toggle("Launch at login", isOn: $settings.launchAtLogin)
                HStack {
                    Text("Status").foregroundStyle(.secondary)
                    Spacer()
                    Text(settings.launchAtLoginStatus)
                        .foregroundStyle(.secondary)
                        .monospaced()
                }
                .font(.caption)
            }
            Section {
                Button("Reset to defaults", role: .destructive) {
                    settings.resetToDefaults()
                }
                .help("Restore all preferences above to their shipped defaults. Leaves launch-at-login, panel size, and pin state alone.")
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
