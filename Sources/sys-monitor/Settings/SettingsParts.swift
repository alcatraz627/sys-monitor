import ClaudeMacKit
import Combine
import SwiftUI

/// The name of a setting with its icon, the icons in one column.
struct SettingLabel: View {
    let title: String, symbol: String

    init(_ title: String, _ symbol: String) {
        self.title = title
        self.symbol = symbol
        assert(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil, "no symbol \(symbol)")
    }

    var body: some View {
        HStack(spacing: 9.pt) {
            Image(systemName: symbol).font(.system(size: 12.pt, weight: .medium)).foregroundStyle(.secondary).frame(width: 18.pt)
            Text(title)
        }
    }
}

extension Toggle where Label == SettingLabel {
    init(_ title: String, _ symbol: String, isOn: Binding<Bool>) { self.init(isOn: isOn) { SettingLabel(title, symbol) } }
}
extension LabeledContent where Label == SettingLabel, Content: View {
    init(_ title: String, _ symbol: String, @ViewBuilder content: () -> Content) { self.init(content: content) { SettingLabel(title, symbol) } }
}
extension LabeledContent where Label == SettingLabel, Content == Text {
    init(_ title: String, _ symbol: String, value: String) { self.init { Text(value) } label: { SettingLabel(title, symbol) } }
}
extension Picker where Label == SettingLabel, Content: View {
    init(_ title: String, _ symbol: String, selection: Binding<SelectionValue>, @ViewBuilder content: () -> Content) {
        self.init(selection: selection, content: content) { SettingLabel(title, symbol) }
    }
}

extension BarCell {
    var symbol: String {
        switch self {
        case .cpu:     return "cpu"
        case .mem:     return "memorychip"
        case .net:     return "cellularbars"
        case .disk:    return "opticaldisc"
        case .battery: return "battery.75percent"
        }
    }

    var tint: Color {
        switch self {
        case .cpu:     return DesignTokens.cpuTint
        case .mem:     return DesignTokens.memTint
        case .net:     return DesignTokens.netTint
        case .disk:    return DesignTokens.diskTint
        case .battery: return .green
        }
    }
}

/// The menu bar item as it looks with these settings, on a dark and a light
/// bar, drawn from this Mac's own readings by the code that draws the real one.
struct MenuBarPreview: View {
    @EnvironmentObject var settings: SettingsStore
    let snapshot: MetricsSnapshot

    var body: some View {
        VStack(spacing: 6.pt) {
            bar(.dark)
            bar(.light)
        }
        .animation(Motion.slow, value: settings.barCells)
        .accessibilityElement()
        .accessibilityLabel("Preview of the menu bar item")
    }

    private func bar(_ scheme: ColorScheme) -> some View {
        let dark = scheme == .dark
        let image = glyph(dark: dark)
        // Every reading switched on is wider than this page, so it shrinks to fit.
        return Image(nsImage: image).resizable().scaledToFit()
            .frame(maxWidth: image.size.width, maxHeight: image.size.height)
            .padding(.horizontal, 8.pt)
            .frame(maxWidth: .infinity)
        .frame(height: 30.pt)
        .background(RoundedRectangle(cornerRadius: 7.pt, style: .continuous)
            .fill(dark ? Color(white: 0.13) : Color(white: 0.93)))
        .overlay(RoundedRectangle(cornerRadius: 7.pt, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.08)))
    }

    private func glyph(dark: Bool) -> NSImage {
        let r = GlyphRenderer(cells: settings.barCells, activityArrows: settings.arrowActivityIndicator,
                              throughputUnit: settings.throughputUnit, thresholds: settings.severityThresholds,
                              density: settings.compactGlyph ? .compact : .standard)
        let live = r.render(snapshot: snapshot)
        // Drawn now, under the bar's own appearance; left to draw itself later
        // it would take the window's.
        let out = NSImage(size: live.size)
        NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            out.lockFocus()
            live.draw(at: .zero, from: .zero, operation: .sourceOver, fraction: 1)
            out.unlockFocus()
        }
        return out
    }
}

/// A limit set against the live reading: the bar shows where the Mac is now,
/// so the number is chosen by looking and not by guessing.
struct LevelSlider: View {
    let title: String
    let symbol: String
    @Binding var value: Double
    let now: Double?
    let tint: Color

    var body: some View {
        LabeledContent(title, symbol) {
            VStack(spacing: 3.pt) {
                HStack {
                    Slider(value: $value, in: 0.30...0.99, step: 0.05).labelsHidden().frame(width: 180.pt)
                    Text("\(Int((value * 100).rounded()))%").monospacedDigit()
                        .foregroundStyle(.secondary).frame(width: 46.pt, alignment: .trailing)
                }
                BarLayers(values: [now.map { ($0 - 0.30) / 0.69 } ?? 0],
                          colors: [NSColor((now ?? 0) >= value ? tint : .green)],
                          radius: 1.5.pt, track: NSColor.secondaryLabelColor.withAlphaComponent(0.18))
                    .frame(width: 166.pt, height: 3.pt)
                    .padding(.trailing, 54.pt)
                    .help(now.map { "Now \(Int(($0 * 100).rounded()))%" } ?? "Not read yet")
            }
        }
    }
}

struct KeyCap: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 11.pt, weight: .medium, design: .rounded))
            .padding(.horizontal, 7.pt).padding(.vertical, 2.pt)
            .frame(minWidth: 26.pt)
            .background(RoundedRectangle(cornerRadius: 5.pt, style: .continuous).fill(Color.primary.opacity(0.08)))
            .overlay(RoundedRectangle(cornerRadius: 5.pt, style: .continuous).strokeBorder(Color.primary.opacity(0.14)))
    }
}

/// What sys-monitor itself costs, measured over the time it has been running.
struct OwnCost: View {
    @EnvironmentObject var store: MetricsStore

    var body: some View {
        LabeledContent("sys-monitor's own CPU", "cpu", value: String(format: "%.2f%%", Self.averageCPU() * 100))
        LabeledContent("sys-monitor's own memory", "memorychip",
                       value: "\(currentProcessFootprintBytes() / 1_048_576) MB")
    }

    /// CPU time used since launch over the time since launch.
    static func averageCPU() -> Double {
        let me = ProcessIntrospection.details(for: getpid())
        guard let used = me.cpuTime, let start = me.startDate else { return 0 }
        return used / max(Date().timeIntervalSince(start), 1)
    }
}

/// Every one of the owner's own apps and what it costs, dearest first: the
/// share of a core it averaged while it ran, its memory, and the day by hour.
struct YourApps: View {
    @State private var sheet = AppCost.Sheet.read()
    @StateObject private var icons = AppIcons()
    private let clock = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    var body: some View {
        Section("What your apps cost, past day") {
            let apps = (sheet?.apps ?? []).sorted { $0.day > $1.day }, most = max(apps.first?.day ?? 0, 0.0001)
            if apps.isEmpty { Text("Ready a minute after the history starts").foregroundStyle(.secondary) }
            ForEach(apps) { a in
                HStack(spacing: 10.pt) {
                    Image(nsImage: icons.found[a.id] ?? AppIcons.plain).resizable().frame(width: 18.pt, height: 18.pt)
                    Text(a.name).lineLimit(1)
                    if a.isHeavy { Label("Heavy", systemImage: "exclamationmark.triangle.fill").font(.system(size: 11.pt)).foregroundStyle(.orange) }
                    Spacer(minLength: 4.pt)
                    CostBars(cost: a, tint: a.isHeavy ? .orange : .green).frame(width: 110.pt, height: 18.pt)
                    Text(AppCost.percent(a.day)).monospacedDigit().frame(width: 48.pt, alignment: .trailing)
                    Text(a.mem > 0 ? "\(a.mem) MB" : "Closed").monospacedDigit().foregroundStyle(.secondary).frame(width: 64.pt, alignment: .trailing)
                }
                .padding(.vertical, 1.pt)
                .listRowBackground(ShareWash(share: a.day / most, tint: a.isHeavy ? .orange : .green))
                .help(a.widget > 0 ? "Its widget: \(AppCost.percent(a.widget)) of that" : "")
            }
        }
        .onReceive(clock) { _ in sheet = AppCost.Sheet.read() }
        .task(id: sheet?.apps.map(\.id)) { icons.look(for: sheet?.apps.map(\.id) ?? []) }
    }
}

/// The switch for notices. Under it, whether macOS keeps them out of sight, with the page that decides it.
struct NoticesSwitch: View {
    @Binding var isOn: Bool
    @State private var shown = AlertNotifier.Shown.banner
    /// For a render, which has no notices of its own.
    static var preview: AlertNotifier.Shown?

    var body: some View {
        Toggle("Notify me when the Mac stays busy", "bell", isOn: $isOn).setting("alerts-on")
            .onAppear(perform: ask)
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in ask() }
        if shown != .banner {
            LabeledContent(shown == .blocked ? "Blocked in macOS" : "No banners in macOS", "bell.slash") {
                Button("Notification settings") { if let u = AlertNotifier.settingsPage { NSWorkspace.shared.open(u) } }
            }
            .help(shown == .blocked ? "macOS shows none of them" : "They only reach Notification Centre")
        }
    }
    private func ask() {
        if let p = Self.preview { shown = p; return }
        AlertNotifier.shown { s in DispatchQueue.main.async { shown = s } }
    }
}

/// The icons of apps known by their bundle id. Finding one waits for macOS to say
/// where the app is and for its disk, so that is done off the main thread, once
/// an app, and a plain icon stands in until then.
@MainActor
final class AppIcons: ObservableObject {
    @Published private(set) var found: [String: NSImage] = [:]
    static let plain = NSWorkspace.shared.icon(for: .applicationBundle)
    private var asked: Set<String> = []
    private let find: @Sendable (String) -> CGImage?

    init(find: @escaping @Sendable (String) -> CGImage? = AppIcons.onDisk) { self.find = find }

    func look(for ids: [String]) {
        let new = ids.filter { asked.insert($0).inserted }
        guard !new.isEmpty else { return }
        DispatchQueue.global(qos: .userInitiated).async { [find, weak self] in
            for id in new {
                guard let icon = find(id) else { continue }
                DispatchQueue.main.async { self?.found[id] = NSImage(cgImage: icon, size: .zero) }
            }
        }
    }

    /// Drawn here, or the first draw on screen would be what reads the file.
    nonisolated static func onDisk(_ id: String) -> CGImage? {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        let pixels = 64
        var box = NSRect(x: 0, y: 0, width: pixels, height: pixels)
        return NSWorkspace.shared.icon(forFile: app.path).cgImage(forProposedRect: &box, context: nil, hints: nil)
    }
}

/// A row's background, filled as far as its share of the dearest.
private struct ShareWash: View {
    let share: Double, tint: Color
    var body: some View {
        GeometryReader { g in tint.opacity(0.10).frame(width: g.size.width * min(max(share, 0), 1)) }
    }
}

/// A day by hour. An hour the app did not run is a faint line.
private struct CostBars: View {
    let cost: AppCost, tint: Color
    var body: some View {
        let bars = cost.bars(), top = max(bars.compactMap { $0 }.max() ?? 0, 0.001)
        GeometryReader { g in
            HStack(alignment: .bottom, spacing: 1.pt) {
                ForEach(Array(bars.enumerated()), id: \.offset) { _, v in
                    RoundedRectangle(cornerRadius: 1.pt).fill(v == nil ? Color.primary.opacity(0.12) : tint.opacity(0.75))
                        .frame(height: v.map { max(2.pt, g.size.height * $0 / top) } ?? 1.pt)
                }
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .accessibilityLabel("The past day by hour")
    }
}

/// The history page: the switch, what is stored, and the week it holds.
struct HistoryPage: View {
    @EnvironmentObject var settings: SettingsStore
    @StateObject private var history = HistoryModel()
    @State private var bytes = 0
    @State private var confirmClear = false

    var body: some View {
        Section {
            Toggle("Keep a history", "record.circle", isOn: $settings.recordHistory).setting("record")
            LabeledContent("Kept", "calendar", value: "\(HistoryStore.daysKept) days, sensors 24 hours")
            LabeledContent("On disk", "internaldrive", value: bytes == 0 ? "Nothing yet" : ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))
        }
        if !history.minutes.isEmpty {
            Section("Last 7 days") {
                DayChart(minutes: history.minutes, from: history.from, to: history.to)
                    .frame(height: 90.pt)
                LabeledContent("CPU time", value: "").foregroundStyle(.secondary).help("A minute of one core is a minute, so a day can hold more than 24 hours")
                ForEach(history.summary.users.prefix(6)) { u in
                    LabeledContent(u.name, value: DayDetail.duration(u.seconds))
                }
            }
        }
        Section {
            HStack {
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([HistoryStore.defaultFolder])
            }
            Spacer()
            Button("Clear the history", role: .destructive) { confirmClear = true }
                .disabled(bytes == 0)
                .help(bytes == 0 ? "Nothing stored" : "")
                .confirmationDialog("Clear \(HistoryStore.daysKept) days of history?", isPresented: $confirmClear) {
                    Button("Clear", role: .destructive) {
                        HistoryStore().clear()
                        SensorDay.shared.clear()
                        refresh()
                    }
                }
            }
        }
        .onAppear { refresh() }
    }

    private func refresh() {
        bytes = HistoryStore().bytes() + SensorRing().bytes()
        if history.range == .week { history.load() } else { history.range = .week }
    }
}
