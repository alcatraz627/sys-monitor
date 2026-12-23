import AppKit
import ClaudeMacKit
import SwiftUI

/// What a Settings page controls, shown above its controls and staying put
/// while they scroll, so a switch is judged by what it does. Pages whose
/// controls change nothing visible have none.
struct PagePreview: View {
    let page: SettingsPage
    @EnvironmentObject var store: MetricsStore

    static func exists(for page: SettingsPage) -> Bool {
        [.menubar, .panel, .alerts, .speed].contains(page)
    }

    var body: some View {
        Group {
            switch page {
            case .menubar: MenuBarPreview(snapshot: store.snapshot)
            case .panel:   PanelPreview(snapshot: store.snapshot)
            case .alerts:  AlertPreview()
            case .speed:   SpeedPreview()
            default:       EmptyView()
            }
        }
        .padding(10.pt)
        .modifier(SettingsKit.Surface())
    }
}

/// The panel in miniature: the graph and cores are this Mac's own, the rows
/// are examples.
struct PanelPreview: View {
    @EnvironmentObject var settings: SettingsStore
    let snapshot: MetricsSnapshot

    private struct Row: Identifiable { let id: Int; let name: String; let value: String; let share: Double }

    private var rows: [Row] {
        let names: [String]
        switch settings.listView {
        case .apps:     names = ["Google Chrome", "Android emulator", "Xcode", "server.js", "Spotlight"]
        case .projects: names = ["web-shop", "Google Chrome", "sys-monitor", "field-notes", "Music"]
        default:        names = ["Chrome tab", "server.js", "Swift compiler", "Chrome tab", "WindowServer"]
        }
        let shares = [1, 0.72, 0.5, 0.33, 0.2]
        return zip(names, shares).enumerated().map { i, r in
            Row(id: i, name: r.0, value: Self.value(settings.defaultSort, r.1), share: r.1)
        }
    }

    private static func value(_ sort: SettingsStore.ProcSort, _ share: Double) -> String {
        switch sort {
        case .cpu:  return "\(Int(share * 160))%"
        case .mem:  return SizeText.gb(share * 2.4)
        case .disk: return String(format: "%.0f MB/s", share * 48)
        case .net:  return String(format: "%.1f MB/s", share * 3.8)
        case .pwr:  return String(format: "%.1f W", share * 6.2)
        }
    }

    var body: some View {
        let load = snapshot.cpuLoad ?? 0
        let warn = settings.severityThresholds.cpuWarn, full = settings.severityThresholds.cpuCritical
        HStack(alignment: .top, spacing: 14.pt) {
            VStack(alignment: .leading, spacing: 5.pt) {
                HStack {
                    Text("CPU").foregroundStyle(.secondary)
                    Spacer()
                    Text(snapshot.cpuLoad.map { "\(Int(($0 * 100).rounded()))%" } ?? "\u{2013}")
                }
                .font(DesignTokens.numericFont(size: 10, weight: .semibold))
                if settings.showSparklines {
                    GraphView(buffer: window, height: 24, tint: DesignTokens.cpuTint)
                        .overlay(alignment: .bottomLeading) {
                            Text("\(Int(settings.historyWindowSeconds)) s")
                                .font(DesignTokens.numericFont(size: 8)).foregroundStyle(.secondary).padding(2.pt)
                        }
                        .transition(.opacity)
                }
                if settings.showPerCoreStrip {
                    let plan = CorePlan(look: settings.coreLook, count: cores.count)
                    // Warm colours only once the Mac is busy, as in the panel.
                    plan.drawing(cores, settings.barLook) { load < warn ? NSColor(DesignTokens.cpuTint) : DesignTokens.loadNSColor($0, warn: warn, critical: full) }
                        .frame(height: plan.height)
                        .transition(.opacity)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity)
            VStack(alignment: .leading, spacing: 2.pt) {
                ForEach(rows) { r in
                    HStack(spacing: 6.pt) {
                        Text(r.name).lineLimit(1)
                        Spacer(minLength: 2.pt)
                        Text(r.value)
                        if settings.showPids { Text("\(4120 + r.id * 37)").foregroundStyle(.tertiary) }
                    }
                    .font(DesignTokens.numericFont(size: 9))
                    .padding(.horizontal, 4.pt)
                    .frame(height: 14.pt)
                    .background {
                        BarLayers(values: [r.share], colors: [NSColor(ProcessList.tint(settings.defaultSort)).withAlphaComponent(0.2)], radius: 3, look: settings.looks.wash)
                    }
                }
                Text("Examples, \(settings.processCount) rows in the panel")
                    .font(DesignTokens.numericFont(size: 9)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
        }
        .frame(height: 92.pt)
        .environment(\.looks, settings.looks)
        .animation(Motion.slow, value: settings.showSparklines)
        .animation(Motion.slow, value: settings.showPerCoreStrip)
        .accessibilityElement()
        .accessibilityLabel("Preview of the panel")
    }

    private var cores: [Double] {
        if case .ok(let c) = snapshot.cpu, !c.perCore.isEmpty { return c.perCore }
        return [Double](repeating: 0, count: ProcessInfo.processInfo.processorCount)
    }

    /// The history as the chosen length would show it.
    private var window: RingBuffer {
        var b = snapshot.cpuHistory
        b.setWindow(settings.historyWindowSeconds, now: b.points.last?.timestamp ?? 0)
        return b
    }
}

/// The notice as it would look, and how often these limits would have sent one
/// over the past day.
struct AlertPreview: View {
    @EnvironmentObject var settings: SettingsStore
    @StateObject private var history = HistoryModel()

    var body: some View {
        let c = settings.alertConfig, n = Self.count(history.minutes, c)
        let notice = AlertEvent.high(.cpu, c.cpuThreshold).behind([AppUse(name: history.summary.users.first?.name ?? "node", cores: 1, bytes: 0, processes: 1)])
        HStack(alignment: .center, spacing: 14.pt) {
            HStack(spacing: 9.pt) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 30.pt, height: 30.pt)
                VStack(alignment: .leading, spacing: 1.pt) {
                    Text(notice.title).font(.system(size: 12.pt, weight: .semibold)).lineLimit(1)
                    Text(notice.body).font(.system(size: 11.pt))
                }
                Spacer(minLength: 0)
            }
            .padding(10.pt)
            .frame(width: 210.pt)
            .background(RoundedRectangle(cornerRadius: 12.pt, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 12.pt, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
            .shadow(color: .black.opacity(0.18), radius: 5.pt, y: 2)
            VStack(alignment: .leading, spacing: 4.pt) {
                DayChart(minutes: history.minutes, from: history.from, to: history.to)
                    .overlay {
                        GeometryReader { g in
                            line(c.cpuThreshold, DesignTokens.cpuTint, g.size)
                            line(c.memThreshold, DesignTokens.memTint, g.size)
                        }
                    }
                Text(history.minutes.isEmpty ? "No history yet" : n == 0 ? "No notices in the past day" : n == 1 ? "At most 1 notice in the past day" : "At most \(n) notices in the past day")
                    .font(.system(size: 11.pt, weight: .medium)).foregroundStyle(.secondary)
            }
        }
        .frame(height: 74.pt)
        .opacity(c.enabled ? 1 : 0.4)
        .animation(Motion.fast, value: c.enabled)
        .onAppear { history.load() }
        .accessibilityElement()
        .accessibilityLabel("Preview of a notice, \(n) in the past day")
    }

    private func line(_ v: Double, _ tint: Color, _ size: CGSize) -> some View {
        Path { p in
            let y = size.height - 1 - v * (size.height - 3)
            p.move(to: CGPoint(x: 0, y: y))
            p.addLine(to: CGPoint(x: size.width, y: y))
        }
        .stroke(tint, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        .animation(Motion.fast, value: v)
    }

    /// Notices these limits would have sent. The history keeps a minute at a
    /// time, which is longer than any hold that can be set.
    static func count(_ minutes: [HistoryMinute], _ c: AlertConfig) -> Int {
        func times(_ high: (HistoryMinute) -> Bool) -> Int {
            var n = 0, last = Int.min / 2
            for m in minutes where high(m) {
                if Double(m.t - last) >= c.calm { n += 1 }
                last = m.t
            }
            return n
        }
        // A CPU notice needs work waiting as well as the figure. How short of
        // memory the Mac was is not in the history, so that part is a ceiling.
        return times { $0.cpu >= c.cpuThreshold && $0.queue >= 1 } + times { $0.mem >= c.memThreshold }
    }
}

/// Ten seconds of readings at the chosen speeds, crossed by a marker in real
/// time.
struct SpeedPreview: View {
    @EnvironmentObject var settings: SettingsStore

    var body: some View {
        VStack(spacing: 8.pt) {
            track("Menu bar", settings.idleCadenceSeconds, DesignTokens.cpuTint)
            track("Open panel", settings.openCadenceSeconds, DesignTokens.memTint)
            HStack {
                Text("0 s"); Spacer(); Text("10 s")
            }
            .font(DesignTokens.numericFont(size: 9)).foregroundStyle(.tertiary)
            .padding(.leading, 84.pt)
        }
        .accessibilityElement()
        .accessibilityLabel("Readings in ten seconds")
    }

    private func track(_ name: String, _ every: Double, _ tint: Color) -> some View {
        HStack(spacing: 10.pt) {
            Text(name).font(.system(size: 11.pt)).foregroundStyle(.secondary).frame(width: 74.pt, alignment: .trailing)
            GeometryReader { g in
                let n = Int(10 / every)
                Capsule().fill(Color.primary.opacity(0.07)).frame(height: 4.pt).frame(maxHeight: .infinity)
                ForEach(0...n, id: \.self) { i in
                    Circle().fill(tint).frame(width: 7.pt, height: 7.pt)
                        .position(x: Double(i) * every / 10 * g.size.width, y: g.size.height / 2)
                }
                Sweep(tint: NSColor(tint))
            }
            .frame(height: 16.pt)
            .animation(Motion.slow, value: every)
        }
    }
}

/// A light that crosses its space once every ten seconds, moved by the window
/// server.
private struct Sweep: NSViewRepresentable {
    let tint: NSColor
    func makeNSView(context: Context) -> SweepView { SweepView() }
    func updateNSView(_ v: SweepView, context: Context) { v.tint = tint }
}

private final class SweepView: NSView {
    var tint = NSColor.controlAccentColor { didSet { mark.backgroundColor = tint.withAlphaComponent(0.8).cgColor } }
    private let mark = CALayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(mark)
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        mark.removeAllAnimations()
        mark.isHidden = Motion.reduced
        mark.frame = CGRect(x: 0, y: 0, width: 2.pt, height: bounds.height)
        guard !Motion.reduced else { return }
        let a = CABasicAnimation(keyPath: "position.x")
        a.fromValue = 0
        a.toValue = bounds.width
        a.duration = Motion.sweepTime
        a.repeatCount = .infinity
        a.isRemovedOnCompletion = false
        mark.add(a, forKey: "sweep")
    }
}
