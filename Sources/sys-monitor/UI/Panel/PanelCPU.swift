import SwiftUI

/// The CPU section: who, the graph, a bar for each core and the map of them.
extension PanelRootView {
    var cpuSection: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Space.xs) {
            SectionHeader(expanded: settings.expandedSections.contains(.cpu),
                          onTap: { settings.toggleSection(.cpu) }) {
                SectionName("CPU", ProcSort.cpu.symbol, DesignTokens.cpuTint)
                Spacer()
                // The header value is where "now" gets its color — the
                // sparkline trace stays neutral (history is shape).
                // Default text color while normal; orange/red at the
                // same thresholds the bars use.
                Text(cpuValueText)
                    .font(DesignTokens.numericFont(size: 12, weight: .medium))
                    .foregroundStyle(cpuSeverity == .normal
                        ? Color.primary
                        : DesignTokens.severityColor(cpuSeverity))
                    .explain(cpuValueHint)
            }
            .explain(PanelHints.cpuHeader(open: settings.expandedSections.contains(.cpu)))
            culpritLine(cpuCulprits, sort: .cpu, label: "CPU")
            // Sparkline carries "now + recent"; the per-core strip carries
            // distribution. The overall bar was a third encoding of "now"
            // and ate vertical real estate for no extra signal.
            if settings.showSparklines {
                GraphView(buffer: store.snapshot.cpuHistory, tint: DesignTokens.cpuTint,
                          readout: { "\(Int(($0 * 100).rounded()))%" })
                    .explain(PanelHints.cpuGraph(window: Int(settings.historyWindowSeconds)))
                    .accessibilityLabel(PanelHints.cpuGraph(window: Int(settings.historyWindowSeconds)))
            }
            if settings.showPerCoreStrip {
                CoreStrip(loads: cpuPerCore, calm: cpuSeverity == .normal, clusters: Self.clusters)
            }
            if settings.expandedSections.contains(.cpu) {
                CoreHeatmap(histories: store.snapshot.perCoreHistory,
                            clusters: Self.clusters)
                    // An expansion pushes its own divider a screenful away, so
                    // without this the detail reads as the next section's.
                    .padding(.bottom, DesignTokens.Space.s)
                    .transition(Motion.arrive)
            }
        }
    }

    /// The two busiest apps, helpers and scripts included, skipping anything
    /// under 5% of a core so a quiet Mac names nobody.
    var cpuCulprits: [String] {
        store.snapshot.apps.filter { $0.cores >= 0.05 }.prefix(2)
            .map { "\($0.name) \(Int(($0.cores * 100).rounded()))%" }
    }

    var cpuLoad: Double {
        if case .ok(let s) = store.snapshot.cpu { return s.overall }
        return 0
    }

    /// What the CPU figure is, or why it is coloured.
    var cpuValueHint: String {
        if case .ok = store.snapshot.cpu {
            return cpuSeverity == .normal ? PanelHints.cpuValue : PanelHints.cpuQueueing
        }
        return PanelHints.measuring
    }

    var cpuValueText: String {
        switch store.snapshot.cpu {
        case .ok(let s):              return String(format: "%.0f%%", s.overall * 100)
        case .measuring, .unavailable: return "—"
        }
    }

    var cpuPerCore: [Double] {
        if case .ok(let s) = store.snapshot.cpu { return s.perCore }
        return []
    }

    /// The machine's performance clusters, name and core count, from
    /// `hw.perflevelN.*`. Read once: the topology cannot change at runtime.
    ///
    /// The names come from the hardware rather than a constant, because they
    /// are not the P and E everyone assumes. This machine reports "Super" with
    /// 6 and "Performance" with 12, which a hardcoded label would have got
    /// backwards as well as wrong.
    static let clusters: [(name: String, cores: Int)] = {
        func sysctlInt(_ name: String) -> Int? {
            var value: Int = 0
            var size = MemoryLayout<Int>.size
            guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
            return value
        }
        func sysctlString(_ name: String) -> String? {
            var size = 0
            guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
            var buf = [CChar](repeating: 0, count: size)
            guard sysctlbyname(name, &buf, &size, nil, 0) == 0 else { return nil }
            return String(cString: buf)
        }
        guard let levels = sysctlInt("hw.nperflevels"), levels > 0 else { return [] }
        var out: [(String, Int)] = []
        for i in 0..<levels {
            guard let n = sysctlInt("hw.perflevel\(i).logicalcpu"), n > 0 else { continue }
            out.append((sysctlString("hw.perflevel\(i).name") ?? "cluster \(i)", n))
        }
        return out
    }()

    /// What colours the CPU row. Utilisation still fills the bar and prints
    /// the number; it stopped deciding the colour on 2026-09-06, because a
    /// machine at 94% doing what it was asked read as alarming.
    var cpuSeverity: MetricSeverity {
        RateMath.cpuSeverity(utilisation: cpuLoad,
                             runQueuePerCore: store.snapshot.runQueuePerCore,
                             gate: settings.severityThresholds.cpuWarn)
    }
}

/// Every core at a glance, in the layout chosen in Settings.
struct CoreStrip: View {
    @EnvironmentObject var settings: SettingsStore
    @Environment(\.looks) private var looks
    let loads: [Double]
    /// A full core on a Mac that is keeping up is the Mac doing its job, so
    /// the strip takes trouble's colours only when the CPU figure does.
    let calm: Bool
    let clusters: [(name: String, cores: Int)]
    @State private var pointed: Int?

    var body: some View {
        // Before the first reading, empty bars hold the strip's real size.
        let count = loads.isEmpty ? ProcessInfo.processInfo.activeProcessorCount : loads.count
        let values = loads.isEmpty ? Array(repeating: 0.0, count: count) : loads
        let plan = CorePlan(look: looks.cores, count: count)
        let warn = settings.severityThresholds.cpuWarn, critical = settings.severityThresholds.cpuCritical
        plan.drawing(values, looks.bar) { calm ? NSColor(DesignTokens.cpuTint) : DesignTokens.loadNSColor($0, warn: warn, critical: critical) }
        .overlay {
            GeometryReader { geo in
                ZStack(alignment: .topLeading) {
                    Color.clear
                    if let i = pointed, case let s = plan.slot(i, in: geo.size) {
                        RoundedRectangle(cornerRadius: 2.5.pt)
                            .strokeBorder(Color.primary.opacity(0.85), lineWidth: 1)
                            .frame(width: s.width + 2, height: s.height + 2)
                            .offset(x: s.minX - 1, y: s.minY - 1)
                    }
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    guard case .active(let p) = phase else { pointed = nil; return }
                    pointed = plan.index(at: p, in: geo.size)
                }
            }
        }
        .frame(height: plan.height)
        .explain(pointed.map { PanelHints.core($0, kind: kind(of: $0), load: values[min($0, values.count - 1)]) }
                 ?? PanelHints.coreStrip)
    }

    /// Which kind of core this is, as the hardware names it.
    private func kind(of core: Int) -> String? {
        var end = 0
        for c in clusters {
            end += c.cores
            if core < end { return c.name }
        }
        return nil
    }
}

/// The disclosure caret on a metric section header. Same idiom as the process
/// rows: the whole header is the tap target, because a 10 pt caret is not one.
/// Which core, over the window. The collapsed sparkline is aggregate shape
/// over time and the strip is distribution now; neither shows a cluster parked
/// while another saturates, which is the thing an aggregate hides.
///
/// One row per core, gapless, with a break between clusters. Cluster sizes
/// come from `hw.perflevel*` rather than a constant, because a hardcoded split
/// is wrong on every Mac but this one.
struct CoreHeatmap: View {
    let histories: [RingBuffer]
    let clusters: [(name: String, cores: Int)]

    /// Rows grouped by cluster, so the break lands where the hardware says.
    /// A trailing group catches any core the topology did not account for,
    /// because losing a row silently is worse than an unlabelled one.
    private var groups: [(name: String, first: Int, rows: [RingBuffer])] {
        var out: [(String, Int, [RingBuffer])] = []
        var i = 0
        for c in clusters where i < histories.count {
            let end = min(i + c.cores, histories.count)
            out.append((c.name, i, Array(histories[i..<end])))
            i = end
        }
        if i < histories.count { out.append(("other", i, Array(histories[i...]))) }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5.pt) {
            // With no histories `groups` is empty and this VStack drew nothing,
            // so opening the section looked identical to leaving it closed.
            if histories.isEmpty {
                Text("measuring")
                    .font(DesignTokens.numericFont(size: 9))
                    .foregroundStyle(.tertiary)
            }
            ForEach(Array(groups.enumerated()), id: \.offset) { _, g in
                VStack(alignment: .leading, spacing: 2.pt) {
                    Text("\(g.name.lowercased()) · \(g.rows.count)")
                        .font(DesignTokens.numericFont(size: 9))
                        .foregroundStyle(.tertiary)
                    VStack(spacing: 0) {
                        ForEach(Array(g.rows.enumerated()), id: \.offset) { n, h in
                            CoreHeatRow(history: h, index: g.first + n)
                        }
                    }
                }
            }
        }
        .explain(PanelHints.heatmap)
    }
}

/// One core's history as a row of cells. Opacity within the CPU identity hue,
/// never a second metric's colour.
struct CoreHeatRow: View {
    let history: RingBuffer
    let index: Int
    @State private var pointed: Double?
    @Environment(\.graphCursor) private var cursor
    @State private var id = UUID()

    /// One `Canvas`, following `GraphView`'s precedent, because a Rectangle per
    /// point per core rebuilt every tick is 1080 views a second at the default
    /// window and 5400 at the maximum.
    ///
    /// Cells are placed by timestamp, not by index. The two tiers sample at
    /// different cadences, so an idle point covers five seconds where an open
    /// point covers one, and equal widths would draw a dishonest time axis.
    var body: some View {
        Canvas { ctx, size in
            let pts = history.points
            guard let first = pts.first, let last = pts.last else {
                ctx.fill(Path(CGRect(origin: .zero, size: size)),
                         with: .color(Color.primary.opacity(0.04)))
                return
            }
            let span = max(last.timestamp - first.timestamp, 0.001)
            let step = span / Double(max(pts.count - 1, 1))
            for (i, p) in pts.enumerated() {
                let nextT = i + 1 < pts.count ? pts[i + 1].timestamp : last.timestamp + step
                // Whole-point boundaries. The heat colours are opacity over one
                // hue, so fractional edges antialias into seams and overlapping
                // them compounds into stripes. Rounded edges abut exactly.
                let x = ((p.timestamp - first.timestamp) / span * Double(size.width)).rounded()
                let nextX = ((nextT - first.timestamp) / span * Double(size.width)).rounded()
                let w = max(nextX - x, 1)
                ctx.fill(Path(CGRect(x: x, y: 0, width: w, height: Double(size.height))),
                         with: .color(DesignTokens.cpuHeat(p.value)))
            }
        }
        .frame(height: 5.pt)
        .overlay(Rectangle().strokeBorder(Color.primary.opacity(pointed == nil ? 0 : 0.7), lineWidth: 1))
        .overlay {
            GeometryReader { geo in
                Color.clear.contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let p):
                            let ago = Self.ago(p.x / max(geo.size.width, 1), in: history.points)
                            pointed = ago
                            cursor?.point(at: ago, from: id)
                        case .ended:
                            pointed = nil
                            cursor?.leave(id)
                        }
                    }
            }
        }
        .explain(says)
    }

    /// How long before the newest reading a place along the row is. The row is
    /// as wide as what has been read, which at first is less than the window.
    static func ago(_ share: Double, in points: [HistoryPoint]) -> Double {
        guard let a = points.first, let b = points.last else { return 0 }
        return (1 - min(max(share, 0), 1)) * (b.timestamp - a.timestamp)
    }

    private var says: String {
        guard let ago = pointed, let r = GraphCursor.reading(in: history.points, ago: ago) else { return PanelHints.heatmap }
        return PanelHints.core(index, kind: nil, load: r.value) + ", \(Int(ago.rounded())) s ago"
    }
}
