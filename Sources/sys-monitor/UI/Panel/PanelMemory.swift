import SwiftUI

/// The memory section: who, the graph, the pools and what the kernel says.
extension PanelRootView {
    var memorySection: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Space.xs) {
            SectionHeader(expanded: settings.expandedSections.contains(.mem),
                          onTap: { settings.toggleSection(.mem) }) {
                SectionName("MEM", ProcSort.mem.symbol, DesignTokens.memTint)
                Spacer()
                Text(memValueText)
                    .font(DesignTokens.numericFont(size: 12, weight: .medium))
                    .foregroundStyle(memSeverity == .normal
                        ? Color.primary
                        : DesignTokens.severityColor(memSeverity))
                    .explain(memValueHint)
            }
            .explain(PanelHints.memHeader(open: settings.expandedSections.contains(.mem)))
            culpritLine(memCulprits, sort: .mem, label: "memory")
            // Auto-scale because memory sits in a narrow band; minSpan
            // keeps the trace from amplifying single-percent jitter.
            // Range labels because auto-scale renders a 2% wobble with
            // the same shape CPU uses for 0–100%.
            if settings.showSparklines {
                GraphView(buffer: store.snapshot.memHistory,
                          scaleMode: .auto(minSpan: 0.05),
                          showRangeLabels: true, tint: DesignTokens.memTint, readout: memReadout)
                    .explain(PanelHints.memGraph(window: Int(settings.historyWindowSeconds)))
                    .accessibilityLabel(PanelHints.memGraph(window: Int(settings.historyWindowSeconds)))
            }
            if settings.expandedSections.contains(.mem) {
                memoryPoolsView
                    .padding(.bottom, DesignTokens.Space.s)
                    .transition(Motion.arrive)
            }
            HStack(spacing: DesignTokens.Space.m) {
                Text("swap \(swapText)")
                    .explain(PanelHints.swap)
                // Text only, no dot and no second bar: the colour on the value
                // above is the only visual signifier memory gets. This says
                // WHY that colour fired, which the percentage cannot.
                Text(memReclaimText)
                    .explain(PanelHints.reclaim)
                Spacer()
                HStack(spacing: 4.pt) {
                    Text("pressure").foregroundStyle(.secondary)
                    Text(pressureText).foregroundStyle(pressureColor)
                }
                .explain(PanelHints.pressure)
            }
            .font(DesignTokens.numericFont(size: 10))
            .foregroundStyle(.secondary)
        }
    }

    /// The two apps holding the most memory. A browser's is spread over dozens
    /// of helpers and no single one of them looks large.
    var memCulprits: [String] {
        store.snapshot.apps.sorted { $0.bytes > $1.bytes }.prefix(2)
            .map { "\($0.name) \(formatBytes(Double($0.bytes)))" }
    }

    /// Pressure text takes the severity color from the enum: normal stays
    /// secondary text, warn is orange, critical is red. The categorical
    /// signal otherwise gets read as neutral the same as "swap 0.00 GB".
    var pressureColor: Color {
        if case .ok(let s) = store.snapshot.memory {
            switch s.pressure {
            case .normal:   return .secondary
            case .warn:     return .orange
            case .critical: return .red
            }
        }
        return .secondary
    }

    var memValueHint: String {
        if case .ok = store.snapshot.memory {
            return memSeverity == .normal ? PanelHints.memValue : PanelHints.memReclaiming
        }
        return PanelHints.measuring
    }

    var memLoad: Double {
        if case .ok(let s) = store.snapshot.memory, s.totalBytes > 0 {
            return Double(s.usedBytes) / Double(s.totalBytes)
        }
        return 0
    }

    func memReadout(_ fraction: Double) -> String {
        guard case .ok(let m) = store.snapshot.memory else { return "\(Int((fraction * 100).rounded()))%" }
        return "\(Int((fraction * 100).rounded()))%  " + formatBytes(fraction * Double(m.totalBytes))
    }

    var memReclaimText: String {
        guard case .ok(let s) = store.snapshot.memory else { return "" }
        return Self.reclaimPhrase(s.reclaim)
    }

    /// What the machine is doing to find memory, in words.
    ///
    /// The calm phrase is deliberate rather than an empty string. Blank reads
    /// as "not measured", and this line is the only place that says why the
    /// MEM colour did or did not fire.
    static func reclaimPhrase(_ r: ReclaimRate?,
                              pageSize: Double = Double(vm_kernel_page_size)) -> String {
        guard let r else { return "settling" }
        if r.stallPagesPerSec <= 0 { return "no reclaim" }
        let mbPerSec = r.stallPagesPerSec * pageSize / 1_048_576
        if mbPerSec < 0.1 { return "reclaiming a trickle" }
        return String(format: "reclaiming %.1f MB/s", mbPerSec)
    }

    @ViewBuilder
    var memoryPoolsView: some View {
        if case .ok(let s) = store.snapshot.memory {
            MemoryPoolsView(pools: s.pools, format: formatBytes)
        }
    }

    /// What colours the MEM row. Percent used still fills the bar and prints
    /// the number; it stopped deciding the colour on 2026-09-06, because 71%
    /// while thrashing read calm and 90% with no reclaim read alarming.
    var memSeverity: MetricSeverity {
        if case .ok(let s) = store.snapshot.memory { return s.severity }
        return .normal
    }

    var memValueText: String {
        switch store.snapshot.memory {
        case .ok(let s):
            let usedGB  = Double(s.usedBytes) / 1_073_741_824
            let totalGB = Double(s.totalBytes) / 1_073_741_824
            // Leading % matches CPU's unit and gives the severity color
            // ramp (keyed on the fraction) a visible numeric anchor.
            let pct = s.totalBytes > 0
                ? Double(s.usedBytes) / Double(s.totalBytes) * 100 : 0
            return String(format: "%.0f%% · %.1f / %.0f GB", pct, usedGB, totalGB)
        case .measuring, .unavailable: return "—"
        }
    }

    var swapText: String {
        if case .ok(let s) = store.snapshot.memory {
            let gb = Double(s.swapUsedBytes) / 1_073_741_824
            return String(format: "%.2f GB", gb)
        }
        return "—"
    }

    var pressureText: String {
        if case .ok(let s) = store.snapshot.memory {
            switch s.pressure {
            case .normal:   return "normal"
            case .warn:     return "warn"
            case .critical: return "critical"
            }
        }
        return "—"
    }
}

/// Where the machine's memory actually is, one bar plus the numbers.
///
/// Apple Silicon has one physical pool, so these are competing claims on the
/// same unified memory rather than separate banks. Stacking hides everything
/// but the first band from comparison against a flat baseline, which is why
/// app memory sits leftmost and every band prints its own figure.
struct MemoryPoolsView: View {
    let pools: MemoryPools
    let format: (Double) -> String
    @State private var lit: String?

    private var bands: [(String, UInt64, Double)] {
        [("app",        pools.appBytes,          1.00),
         ("wired",      pools.wiredBytes,        0.75),
         ("compressed", pools.compressedBytes,   0.50),
         ("cached",     pools.cachedFilesBytes,  0.28),
         ("free",       pools.freeBytes,         0.12)]
    }

    /// The memory fitted, not the sum of the bands. What no band accounts for
    /// shows as a gap at the end rather than widening the others.
    private var total: Double {
        max(Double(ProcessInfo.processInfo.physicalMemory), bands.reduce(0.0) { $0 + Double($1.1) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5.pt) {
            GeometryReader { geo in
                HStack(spacing: 1.pt) {
                    ForEach(bands, id: \.0) { name, bytes, opacity in
                        Rectangle()
                            .fill(Color.teal.opacity(opacity))
                            .opacity(lit == nil || lit == name ? 1 : 0.3)
                            .frame(width: max(0, geo.size.width * Double(bytes) / total))
                            .animation(Motion.slow, value: bytes)
                            .contentShape(Rectangle())
                            .onHover { point(name, $0) }
                            .explain(PanelHints.band(name))
                            .accessibilityLabel(name)
                    }
                }
            }
            .frame(height: 10.pt)
            .clipShape(RoundedRectangle(cornerRadius: 3.pt))

            // Two columns so five bands do not run the panel tall. Numbers
            // rather than area comparison, per the stacking caveat above.
            let cols = [GridItem(.flexible(), alignment: .leading),
                        GridItem(.flexible(), alignment: .leading)]
            LazyVGrid(columns: cols, alignment: .leading, spacing: 2.pt) {
                ForEach(bands, id: \.0) { name, bytes, opacity in
                    HStack(spacing: 4.pt) {
                        RoundedRectangle(cornerRadius: 1.pt)
                            .fill(Color.teal.opacity(opacity))
                            .frame(width: 6.pt, height: 6.pt)
                        Text(name).foregroundStyle(lit == name ? .primary : .secondary)
                        Text(format(Double(bytes)))
                        if lit == name {
                            Text("\(Int((Double(bytes) / total * 100).rounded()))%").foregroundStyle(Color.teal)
                        }
                    }
                    .opacity(lit == nil || lit == name ? 1 : 0.5)
                    .contentShape(Rectangle())
                    .onHover { point(name, $0) }
                    .explain(PanelHints.band(name))
                }
            }
            .font(DesignTokens.numericFont(size: 10))
        }
        .padding(.top, 1.pt)
        .animation(Motion.fast, value: lit)
        .explain(PanelHints.memPools)
    }

    private func point(_ name: String, _ inside: Bool) {
        if inside { lit = name } else if lit == name { lit = nil }
    }
}
