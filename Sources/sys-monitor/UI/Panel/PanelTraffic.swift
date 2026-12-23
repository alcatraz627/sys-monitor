import SwiftUI

/// Network and disk, side by side.
extension PanelRootView {
    var netDiskRow: some View {
        // .top, not the default centre: expanding one cell would otherwise
        // re-centre the other and slide its header down the screen.
        HStack(alignment: .top, spacing: DesignTokens.Space.m) {
            ThroughputCell(label: "NET", metric: store.snapshot.net,
                           activity: settings.arrowActivityIndicator,
                           history: store.snapshot.netHistory,
                           section: .net,
                           topConsumers: Self.topConsumers(store.snapshot.processes,
                                                           by: { $0.netBps }),
                           emptyNote: Self.emptyConsumers(store.snapshot.processes,
                                                          available: store.snapshot.perProcessNetAvailable,
                                                          measured: { $0.netMeasured }))
            // Hide the disk cell entirely when the sampler is permanently
            // unavailable — better than showing empty values forever,
            // which reads as "broken" rather than "doesn't apply on this Mac."
            if !diskUnavailable {
                ThroughputCell(label: "DISK", metric: store.snapshot.disk,
                               activity: settings.arrowActivityIndicator,
                               history: store.snapshot.diskHistory,
                               section: .disk,
                               topConsumers: Self.topConsumers(store.snapshot.processes,
                                                               by: { $0.diskBps }),
                               emptyNote: Self.emptyConsumers(store.snapshot.processes))
            }
        }
    }

    /// Per-interface NET split — shown only when ≥2 interfaces carry traffic
    /// (with one, the aggregate already tells the whole story).
    @ViewBuilder
    var netInterfaceBreakdown: some View {
        let now = store.snapshot.perInterfaceNet
        let ifaces = panelState.networks.map { n in now.first { $0.name == n } ?? InterfaceThroughput(name: n, inPerSec: 0, outPerSec: 0) }
        Color.clear.frame(height: 0).onAppear { note(now.map(\.name)) }.onChange(of: now.map(\.name)) { note($0) }
        if ifaces.count >= 2 {
            VStack(alignment: .leading, spacing: 1.pt) {
                ForEach(ifaces, id: \.name) { i in
                    HStack(spacing: 6.pt) {
                        Text(InterfaceNames.shown(i.name))
                            .font(DesignTokens.numericFont(size: 9, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .frame(width: 76.pt, alignment: .leading)
                        Text("↓\(formatBps(i.inPerSec, unit: settings.throughputUnit).trimmingCharacters(in: .whitespaces))")
                            .font(DesignTokens.numericFont(size: 9))
                            .foregroundStyle(.secondary)
                        Text("↑\(formatBps(i.outPerSec, unit: settings.throughputUnit).trimmingCharacters(in: .whitespaces))")
                            .font(DesignTokens.numericFont(size: 9))
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                }
            }
            .padding(.top, 1.pt)
            .explain(PanelHints.interfaces)
        }
    }

    /// Keeps the order they were first seen in. An empty answer is a reading not in yet.
    private func note(_ names: [String]) {
        let had = panelState.networks, next = had.filter(names.contains) + names.filter { !had.contains($0) }
        if !names.isEmpty, next != had { panelState.networks = next }
    }

    /// Busiest processes for one per-process rate, name and value, biggest
    /// first. Zero-rate processes are dropped rather than listed at 0, which
    /// would fill the expansion with everything idle on the machine.
    static func topConsumers(_ procs: Metric<[ProcSample]>,
                             by value: (ProcSample) -> Double,
                             limit: Int = 4) -> [(name: String, value: Double)] {
        guard case .ok(let list) = procs else { return [] }
        return list.filter { value($0) > 0 }
            .sorted { value($0) > value($1) }
            .prefix(limit)
            .map { (name: $0.title, value: value($0)) }
    }

    /// What an empty "who is using it" list says. An idle Mac, one still taking
    /// its first reading and one that cannot be read are three different things.
    static func emptyConsumers(_ procs: Metric<[ProcSample]>, available: Bool = true,
                               measured: (ProcSample) -> Bool = { _ in true }) -> String {
        guard available else { return "not available" }
        switch procs {
        case .measuring:    return "measuring"
        case .unavailable:  return "not available"
        case .ok(let list): return list.allSatisfy(measured) ? "no traffic" : "measuring"
        }
    }

    var diskUnavailable: Bool {
        if case .unavailable = store.snapshot.disk { return true }
        return false
    }
}

struct ThroughputCell: View {
    @EnvironmentObject var settings: SettingsStore
    let label: String
    let metric: Metric<Throughput>
    let activity: Bool
    let history: RingBuffer
    /// The section this cell owns, so NET and DISK expand independently. They
    /// share a row but not a question: one is about which process is talking,
    /// the other about which is reading.
    let section: SettingsStore.PanelSection
    /// Top consumers of this cell's metric, already ranked by the caller.
    let topConsumers: [(name: String, value: Double)]
    /// Shown in place of the list when it is empty.
    let emptyNote: String

    private var expanded: Bool { settings.expandedSections.contains(section) }

    var body: some View {
        VStack(alignment: .leading, spacing: 3.pt) {
            SectionHeader(expanded: expanded,
                          onTap: { settings.toggleSection(section) }) {
                SectionName(label, (section == .net ? SettingsStore.ProcSort.net : .disk).symbol,
                            section == .net ? DesignTokens.netTint : DesignTokens.diskTint)
                Spacer(minLength: 0)
            }
            .explain(PanelHints.throughputHeader(open: expanded))
            HStack(spacing: DesignTokens.Space.s) {
                HStack(spacing: 2.pt) {
                    Text("↓")
                        .font(.system(size: 11.pt, weight: .semibold))
                        .foregroundStyle(arrowColor(base: .systemGreen, bps: inBps))
                    Text(inText)
                        .font(DesignTokens.numericFont(size: 11))
                }
                HStack(spacing: 2.pt) {
                    Text("↑")
                        .font(.system(size: 11.pt, weight: .semibold))
                        .foregroundStyle(arrowColor(base: .systemRed, bps: outBps))
                    Text(outText)
                        .font(DesignTokens.numericFont(size: 11))
                }
            }
            .explain(figuresHint)
            // Log-scaled activity sparkline (history is shape; the numbers
            // above carry the live colour). Fixed 0…1 — the buffer already
            // holds the log-normalized fraction.
            if settings.showSparklines {
                GraphView(buffer: history, height: 16, scaleMode: .fixed(0...1),
                          tint: label == "NET" ? DesignTokens.netTint : DesignTokens.diskTint,
                          readout: { Self.rate(at: $0, unit: settings.throughputUnit) })
                    .explain(PanelHints.activityGraph(window: Int(settings.historyWindowSeconds)))
                    .accessibilityLabel(PanelHints.activityGraph(window: Int(settings.historyWindowSeconds)))
            }
            if expanded {
                VStack(alignment: .leading, spacing: 1.pt) {
                    if topConsumers.isEmpty {
                        Text(emptyNote)
                            .font(DesignTokens.numericFont(size: 9))
                            .foregroundStyle(.tertiary)
                    }
                    ForEach(Array(topConsumers.enumerated()), id: \.offset) { _, c in
                        HStack(spacing: 4.pt) {
                            Text(c.name).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 2.pt)
                            Text(formatBps(c.value, unit: settings.throughputUnit))
                                .foregroundStyle(.secondary)
                        }
                        .font(DesignTokens.numericFont(size: 9))
                    }
                }
                .padding(.top, 1.pt)
                .padding(.bottom, DesignTokens.Space.s)
                .transition(Motion.arrive)
                .explain(PanelHints.consumers)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The graph keeps the rate on a log scale; this turns a height back into it.
    static func rate(at height: Double, unit: ThroughputUnit) -> String {
        let bps = SamplingCoordinator.throughput(at: height)
        if bps < 1000 { return "quiet" }
        let text = formatBps(bps, unit: unit).trimmingCharacters(in: .whitespaces)
        return height >= 1 ? "over \(text)" : text
    }

    private var figuresHint: String {
        if case .ok = metric { return label == "NET" ? PanelHints.netFigures : PanelHints.diskFigures }
        return PanelHints.measuring
    }

    private var inBps: Double {
        if case .ok(let t) = metric { return max(0, t.inPerSec) }
        return -1
    }
    private var outBps: Double {
        if case .ok(let t) = metric { return max(0, t.outPerSec) }
        return -1
    }
    private var inText: String  { formatBps(inBps, unit: settings.throughputUnit) }
    private var outText: String { formatBps(outBps, unit: settings.throughputUnit) }

    /// Same brightness + saturation treatment the menu-bar widget uses,
    /// implemented in NSColor (macOS 13 compatible — SwiftUI's
    /// `Color.mix` requires 15+).
    private func arrowColor(base: NSColor, bps: Double) -> Color {
        guard activity else { return Color(nsColor: base) }
        let frac: CGFloat
        if bps < 100 { frac = 0 }
        else {
            let maxLog = log10(10.0 * 1_048_576.0)
            let bpsLog = log10(max(bps, 100))
            frac = max(0, min(1, CGFloat(bpsLog / maxLog)))
        }
        let alpha = 0.30 + 0.70 * frac
        let satBuckets: [CGFloat] = [0.10, 0.40, 0.70, 1.00]
        let bucket = min(3, Int(frac * 4))
        let sScale = satBuckets[bucket]

        let sRGB = base.usingColorSpace(.sRGB) ?? base
        var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, a: CGFloat = 0
        sRGB.getHue(&h, saturation: &s, brightness: &v, alpha: &a)
        let final = NSColor(hue: h, saturation: s * sScale, brightness: v, alpha: alpha)
        return Color(nsColor: final)
    }
}
