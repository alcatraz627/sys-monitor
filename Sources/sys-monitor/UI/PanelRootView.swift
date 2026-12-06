import SwiftUI
import AppKit

/// The panel's tooltip surface. macOS never shows a real tooltip in this
/// non-activating panel, so each hoverable element publishes a one-line hint
/// here and the line at the foot of the panel says it.
///
/// Hovers nest (a whole header, then the value inside it), so the surface keeps
/// a stack: the innermost element wins, and leaving it hands the line back to
/// the one around it instead of going blank.
@MainActor
final class HoverHelp: ObservableObject {
    @Published private(set) var text: String?
    private var active: [(id: UUID, text: String)] = []

    func enter(_ id: UUID, _ text: String) {
        active.removeAll { $0.id == id }
        active.append((id, text))
        publish()
    }

    func leave(_ id: UUID) {
        active.removeAll { $0.id == id }
        publish()
    }

    private func publish() {
        let next = active.last?.text
        if next != text { text = next }
    }
}

private struct HoverHelpKey: EnvironmentKey {
    static let defaultValue: HoverHelp? = nil
}

extension EnvironmentValues {
    /// A plain environment value, not an observed object: only the hint line
    /// redraws when the text changes, not every element that can say something.
    fileprivate var hoverHelp: HoverHelp? {
        get { self[HoverHelpKey.self] }
        set { self[HoverHelpKey.self] = newValue }
    }
}

private struct HoverHelpModifier: ViewModifier {
    @Environment(\.hoverHelp) private var help
    @State private var id = UUID()
    @State private var hovering = false
    let text: String

    func body(content: Content) -> some View {
        content
            .onHover { inside in
                hovering = inside
                if inside { help?.enter(id, text) } else { help?.leave(id) }
            }
            .onChange(of: text) { next in
                if hovering { help?.enter(id, next) }
            }
            // A row that goes away under the pointer never sends the exit.
            .onDisappear {
                if hovering { hovering = false; help?.leave(id) }
            }
    }
}

extension View {
    /// Say `text` in the panel's hint line while the pointer is over this view.
    /// The panel form of a tooltip: never `.help()`, which never appears here.
    func explain(_ text: String) -> some View {
        modifier(HoverHelpModifier(text: text))
    }
}

/// The one-line hint at the foot of the panel. Observes the hint surface
/// itself, so a hover change redraws this line and not the whole panel.
private struct HintLine: View {
    @ObservedObject var help: HoverHelp
    let resting: String

    var body: some View {
        Text(help.text ?? resting)
            .lineLimit(1)
            .truncationMode(.middle)
            .font(DesignTokens.numericFont(size: 10))
            .foregroundStyle(help.text == nil ? Color.secondary.opacity(0.6) : Color.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 13)
            .accessibilityHidden(true)
    }
}

/// Every phrase the hint line says that is fixed text. One short phrase each,
/// sentence case, no final stop, short enough for the line (`maxLength`);
/// `--self-test` holds them to that.
enum PanelHints {
    /// What fits the line at 10 pt monospaced in the 344 pt of panel content,
    /// read off the render: 54 characters end 20 px short of the right edge.
    static let maxLength = 54

    static func cpuHeader(open: Bool) -> String { open ? "Hide per-core history" : "Show per-core history" }
    static let cpuValue = "Overall CPU load across all cores"
    static let cpuQueueing = "Orange or red: processes are queueing for a core"
    static func cpuGraph(window: Int) -> String { "CPU, last \(window) s, scale 0 to 100%" }
    static let coreStrip = "Load on each core"
    static let heatmap = "Load per core over time, grouped by core type"
    static let pin = "Pin the panel open"
    static let unpin = "Unpin (outside clicks close the panel again)"

    static func memHeader(open: Bool) -> String { open ? "Hide memory breakdown" : "Show memory breakdown" }
    static let memValue = "Memory in use, as Activity Monitor counts it"
    static let memReclaiming = "Orange or red: the Mac is reclaiming memory"
    static func memGraph(window: Int) -> String { "Memory, last \(window) s, scaled to the range shown" }
    static let memPools = "Memory split: app, wired, compressed, cached, free"
    static let swap = "Swap in use; steady growth means RAM is short"
    static let reclaim = "Memory the Mac is reclaiming from compression and swap"
    static let pressure = "Memory pressure: normal, warn or critical"
    static let measuring = "Still measuring, needs two samples"

    static func throughputHeader(open: Bool) -> String {
        open ? "Hide the processes behind this rate" : "Show the processes behind this rate"
    }
    static let netFigures = "Network traffic: received \u{2193} and sent \u{2191} per second"
    static let diskFigures = "Disk traffic: read \u{2193} and written \u{2191} per second"
    static func activityGraph(window: Int) -> String { "Activity, last \(window) s, log scale" }
    static let consumers = "Processes behind this rate, busiest first"
    static let interfaces = "Throughput per interface, active ones only"

    static let power = "Power draw of CPU, GPU and Neural Engine"
    static let powerWaiting = "Power reading not ready"

    static let sortPicker = "Sort the list by this metric"
    static let filterField = "Filter by name, pid, or a limit such as >5:cpu"
    static let clearFilter = "Clear the filter"
    static let coverage = "Top rows of the current sort"
    static let cpuColumn = "CPU use as a share of one core"
    static let diskColumn = "Disk read and write per second"
    static let netColumn = "Network traffic per second"
    static let powerColumn = "Power draw in watts"
    static let memColumn = "Memory in use"
    static let pidColumn = "Process ID"
    static let restrictedColumn = "macOS hides this process's disk, network and power"
    static let netPending = "Network use is still being measured"
    static func groupBadge(_ n: Int) -> String { "\(n) processes grouped under this app" }

    static let pinRow = "Pin this process to the top"
    static let unpinRow = "Unpin this process"
    static let bringToFront = "Bring this app to the front"
    static let terminate = "Ask to quit (SIGTERM)"
    static let terminateArmed = "Press again to send SIGTERM"
    static let forceQuit = "Force quit now (SIGKILL)"
    static let forceQuitArmed = "Press again to send SIGKILL"
    static let copyPath = "Copy the path"
    static let reveal = "Reveal in Finder"

    static let selfCost = "sys-monitor's own CPU and memory use"
    static let openSettings = "Open Settings"
    static let copySnapshot = "Copy a text snapshot of all readings"
    static let openActivityMonitor = "Open Activity Monitor"
    static let quit = "Quit sys-monitor"
    static let grip = "Drag to change the panel height"
    static func load(cores: Int) -> String { "Load over 1, 5 and 15 minutes (\(cores) cores), and uptime" }
    static func storage(used: String, total: String) -> String { "\(used) used of \(total) on the boot volume" }

    /// Every fixed phrase, for the self-test that holds them to the shape.
    static func all() -> [String] {
        [cpuHeader(open: true), cpuHeader(open: false), cpuValue, cpuQueueing,
         cpuGraph(window: 300), coreStrip, heatmap, pin, unpin,
         memHeader(open: true), memHeader(open: false), memValue, memReclaiming,
         memGraph(window: 300), memPools, swap, reclaim, pressure, measuring,
         throughputHeader(open: true), throughputHeader(open: false),
         netFigures, diskFigures, activityGraph(window: 300), consumers, interfaces,
         power, powerWaiting, sortPicker, filterField, clearFilter, coverage,
         cpuColumn, diskColumn, netColumn, powerColumn, memColumn, pidColumn,
         restrictedColumn, netPending, groupBadge(99), pinRow, unpinRow, bringToFront,
         terminate, terminateArmed, forceQuit, forceQuitArmed, copyPath, reveal,
         selfCost, openSettings, copySnapshot, openActivityMonitor, quit, grip,
         load(cores: 24), storage(used: "994.00 GB", total: "994.00 GB")]
    }
}

/// The dropdown panel's SwiftUI root: CPU + per-core strip, memory + swap,
/// network/disk throughput, and a sortable process list. Reads everything
/// from the shared `MetricsStore` — no sampling here, just rendering.
struct PanelRootView: View {
    @EnvironmentObject var store: MetricsStore
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var panelState: PanelState
    /// While the user is hovering over the process list, we freeze the
    /// displayed *ordering* to whatever it was when the hover began. This
    /// stops rows from re-sorting out from under a click or scroll — but
    /// only the order freezes: each row's CPU/MEM values keep updating
    /// from the live snapshot, so a spike that starts mid-hover is still
    /// visible. When the hover ends, we drop back to the live ranking.
    @State private var hoverFrozenPids: [Int32]?

    /// Text the user has typed into the process search box. Filters the
    /// list by case-insensitive name containment.
    @State private var searchText: String = ""

    /// Pids of process rows the user has clicked to expand for detail
    /// (executable path + copy-kill buttons).
    @State private var expandedPids: Set<Int32> = []

    /// Per-pid exponential-moving-average of CPU usage, used for *ranking*
    /// only. Display still shows the raw current %. This is the "rank
    /// hysteresis" mechanism — a process needs to climb the EMA for a few
    /// ticks before it bubbles up past a neighbor, so the bottom of the
    /// list stops slot-machining.
    @State private var smoothedCpu: [Int32: Double] = [:]
    @State private var smoothedGeneration: UInt64 = 0

    /// Per-pid lookup caches hoisted to the panel root so they survive
    /// the panel close → reopen cycle (NSPanel has isReleasedWhenClosed
    /// = false) and so a single prune call can keep them bounded.
    @State private var triedLookup: Set<Int32> = []
    @State private var pidPath: [Int32: String] = [:]
    @State private var pidIcon: [Int32: NSImage] = [:]
    /// Resolved human display name per pid (localizedName → meaningful
    /// path segment → proc_name). Filled in the same once-per-pid task
    /// as the path/icon lookups.
    @State private var pidDisplayName: [Int32: String] = [:]

    let onShowSettings: () -> Void
    /// Live height drag from the grip. AppKit's own resize edge is a couple of
    /// points and an AppKit grip laid over the hosting view never receives a
    /// mouse, because NSHostingView owns hit-testing for its whole area. So the
    /// grab target is a SwiftUI view and the window work happens in the caller.
    var onResizeDrag: ((CGFloat) -> Void)? = nil
    var onResizeEnd: (() -> Void)? = nil

    private var sortBy: SettingsStore.ProcSort { settings.defaultSort }
    private func setSortBy(_ s: SettingsStore.ProcSort) { settings.defaultSort = s }

    typealias ProcSort = SettingsStore.ProcSort

    /// How long the first process reading may take before skeleton rows show.
    /// A variable only so the render probe can ask for them at once.
    static var skeletonDelayNanos: UInt64 = 1_000_000_000

    /// Opens with this said in the hint line, for the render probe, which has
    /// no pointer to hover with.
    var previewHint: String? = nil

    /// Held, not observed: the root must not redraw on every hover change.
    /// Only `HintLine` listens to it.
    @State private var hoverHelp = HoverHelp()
    @StateObject private var diskUsage = DiskUsageScanner()
    @State private var gripHover = false
    /// True once a process reading has been pending for over half a second.
    @State private var slowRefresh = false

    var body: some View {
        // The WINDOW is authoritative for size; the content divides by the zoom
        // and scales back up to fill it. Measuring the content instead left
        // naturalHeight at 0, so the height frame fell to nil and the panel
        // reported its unscaled height at every zoom: --probe-zoom-grid showed
        // width tracking 0.5 to 2.0 exactly while height sat at 499 throughout.
        //
        // minWidth/minHeight exist because a bare GeometryReader reports a zero
        // ideal and NSHostingController then shrinks the window to nothing.
        // Zoom is OFF. It was built on scaleEffect, which is a layer transform
        // and does not change the size a view reports, so it could not be both
        // proportional across steps and able to grow the window on expand. It
        // also dropped the corner radius, blurred text on Retina, and forced a
        // late resize. Re-enable only via metric scaling: docs/15-zoom.md.
        panelBody()
        .background(
            // Vibrant material so the dropdown has the standard menu-bar
            // feel even though we own the window chrome.
            VisualEffectBackground()
                .clipShape(RoundedRectangle(cornerRadius: 10))
        )
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder
    private func panelBody() -> some View {
        VStack(alignment: .leading, spacing: 0) {
            cpuSection
            divider
            memorySection
            divider
            netDiskRow
            netInterfaceBreakdown
            if store.snapshot.diskSpace != nil {
                divider
                storageRow
            }
            if store.snapshot.battery != nil || store.snapshot.powerAvailable {
                divider
                energyRow
            }
            divider
            processSection
            divider
            // The hint line is the panel's tooltip surface and always shows.
            // "Coverage row" once hid it by sharing its switch, which turned
            // off every hint in the panel.
            HintLine(help: hoverHelp, resting: restingHint)
            loadLine
            footer
            resizeGrip
        }
        .environment(\.hoverHelp, hoverHelp)
        .onAppear { if let h = previewHint { hoverHelp.enter(UUID(), h) } }
        .padding(DesignTokens.Space.s)
        // Opening or closing a section moves everything below it, so the move
        // is animated for the eye to follow.
        .animation(panelMotion, value: settings.expandedSections)
        // The panel at its natural 360 pt. `body` owns sizing and zoom, because
        // scaling a finished layout carries every raw literal here (a 5 pt heat
        // row, a 3 pt capsule) by construction, and proportions cannot drift.
    }

    // MARK: - Sections

    private var cpuSection: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Space.xs) {
            SectionHeader(expanded: settings.expandedSections.contains(.cpu),
                          onTap: { settings.toggleSection(.cpu) }) {
                Text("CPU").font(DesignTokens.numericFont(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Button(action: { panelState.isPinned.toggle() }) {
                    Image(systemName: panelState.isPinned ? "pin.fill" : "pin")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(panelState.isPinned ? Color.accentColor : Color.secondary)
                        .rotationEffect(.degrees(45))
                        .frame(width: 22, height: 18)
                        .background(RoundedRectangle(cornerRadius: 4)
                            .fill(Color.accentColor.opacity(panelState.isPinned ? 0.15 : 0)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(panelState.isPinned ? "Unpin the panel" : "Pin the panel open")
                .explain(panelState.isPinned ? PanelHints.unpin : PanelHints.pin)
                Spacer()
                // The header value is where "now" gets its color — the
                // sparkline trace stays neutral (history is shape).
                // Default text color while normal; orange/red at the
                // same thresholds the bars use.
                Text(cpuValueText)
                    .rollsOnChange(cpuValueText)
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
                GraphView(buffer: store.snapshot.cpuHistory)
                    .explain(PanelHints.cpuGraph(window: Int(settings.historyWindowSeconds)))
                    .accessibilityLabel(PanelHints.cpuGraph(window: Int(settings.historyWindowSeconds)))
            }
            if settings.showPerCoreStrip {
                CoreStrip(loads: cpuPerCore)
            }
            if settings.expandedSections.contains(.cpu) {
                CoreHeatmap(histories: store.snapshot.perCoreHistory,
                            clusters: Self.clusters)
                    // An expansion pushes its own divider a screenful away, so
                    // without this the detail reads as the next section's.
                    .padding(.bottom, DesignTokens.Space.s)
                    .transition(.opacity)
            }
        }
    }

    private var memorySection: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Space.xs) {
            SectionHeader(expanded: settings.expandedSections.contains(.mem),
                          onTap: { settings.toggleSection(.mem) }) {
                Text("MEM").font(DesignTokens.numericFont(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(memValueText)
                    .rollsOnChange(memValueText)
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
                          showRangeLabels: true)
                    .explain(PanelHints.memGraph(window: Int(settings.historyWindowSeconds)))
                    .accessibilityLabel(PanelHints.memGraph(window: Int(settings.historyWindowSeconds)))
            }
            if settings.expandedSections.contains(.mem) {
                memoryPoolsView
                    .padding(.bottom, DesignTokens.Space.s)
                    .transition(.opacity)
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
                HStack(spacing: 4) {
                    Text("pressure").foregroundStyle(.secondary)
                    Text(pressureText).foregroundStyle(pressureColor)
                }
                .explain(PanelHints.pressure)
            }
            .font(DesignTokens.numericFont(size: 10))
            .foregroundStyle(.secondary)
        }
    }

    /// Names who is behind a metric, directly under its header, so a high
    /// reading answers "what is doing this" without a trip to the list.
    /// Clicking it sorts the process list by that metric.
    ///
    /// The line keeps its height when there is nothing to name, so the panel
    /// does not shift as the first process reading arrives.
    private func culpritLine(_ entries: [String], sort: ProcSort, label: String) -> some View {
        Button(action: { setSortBy(sort) }) {
            Text(entries.isEmpty ? " " : entries.joined(separator: "  ·  "))
                .lineLimit(1)
                .truncationMode(.tail)
                .font(DesignTokens.numericFont(size: 10))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 12)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(entries.isEmpty)
        // The line truncates, so the hint holds all of it.
        .explain(entries.isEmpty ? "Nothing to name yet"
                                 : "Sort by \(label): " + entries.joined(separator: " \u{00B7} "))
        .accessibilityLabel(entries.isEmpty ? "No busy processes yet"
                                            : "Sort the list by \(label), " + entries.joined(separator: ", "))
    }

    /// The two busiest processes, skipping anything under 5% of a core so a
    /// quiet machine names nobody.
    private var cpuCulprits: [String] {
        guard case .ok(let list) = store.snapshot.processes else { return [] }
        return list.filter { $0.cpu >= 0.05 }
            .sorted { $0.cpu > $1.cpu }
            .prefix(2)
            .map { "\(pidDisplayName[$0.pid] ?? $0.name) \(Int(($0.cpu * 100).rounded()))%" }
    }

    /// The two heaviest apps by memory. Counted as whole process trees,
    /// because a browser's memory is spread over dozens of helpers and no
    /// single one of them looks large.
    private var memCulprits: [String] {
        guard case .ok(let list) = store.snapshot.processes else { return [] }
        return ProcGroup.group(list)
            .sorted { $0.memBytes > $1.memBytes }
            .prefix(2)
            .map { "\(pidDisplayName[$0.root.pid] ?? $0.name) \(formatBytes(Double($0.memBytes)))" }
    }

    /// Pressure text takes the severity color from the enum: normal stays
    /// secondary text, warn is orange, critical is red. The categorical
    /// signal otherwise gets read as neutral the same as "swap 0.00 GB".
    private var pressureColor: Color {
        if case .ok(let s) = store.snapshot.memory {
            switch s.pressure {
            case .normal:   return .secondary
            case .warn:     return .orange
            case .critical: return .red
            }
        }
        return .secondary
    }

    /// Per-interface NET split — shown only when ≥2 interfaces carry traffic
    /// (with one, the aggregate already tells the whole story).
    @ViewBuilder
    private var netInterfaceBreakdown: some View {
        let ifaces = store.snapshot.perInterfaceNet
        if ifaces.count >= 2 {
            VStack(alignment: .leading, spacing: 1) {
                ForEach(ifaces, id: \.name) { i in
                    HStack(spacing: 6) {
                        Text(i.name)
                            .font(DesignTokens.numericFont(size: 9, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 52, alignment: .leading)
                        Text("↓\(formatBps(i.inPerSec, unit: settings.throughputUnit).trimmingCharacters(in: .whitespaces))")
                            .font(DesignTokens.numericFont(size: 9))
                            .foregroundStyle(.tertiary)
                        Text("↑\(formatBps(i.outPerSec, unit: settings.throughputUnit).trimmingCharacters(in: .whitespaces))")
                            .font(DesignTokens.numericFont(size: 9))
                            .foregroundStyle(.tertiary)
                        Spacer()
                    }
                }
            }
            .padding(.top, 1)
            .explain(PanelHints.interfaces)
        }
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
            .map { (name: $0.name, value: value($0)) }
    }

    private var netDiskRow: some View {
        // .top, not the default centre: expanding one cell would otherwise
        // re-centre the other and slide its header down the screen.
        HStack(alignment: .top, spacing: DesignTokens.Space.m) {
            ThroughputCell(label: "NET", metric: store.snapshot.net,
                           activity: settings.arrowActivityIndicator,
                           history: store.snapshot.netHistory,
                           section: .net,
                           topConsumers: Self.topConsumers(store.snapshot.processes,
                                                           by: { $0.netBps }),
                           consumersPending: netPending)
            // Hide the disk cell entirely when the sampler is permanently
            // unavailable — better than showing empty values forever,
            // which reads as "broken" rather than "doesn't apply on this Mac."
            if !diskUnavailable {
                ThroughputCell(label: "DISK", metric: store.snapshot.disk,
                               activity: settings.arrowActivityIndicator,
                               history: store.snapshot.diskHistory,
                               section: .disk,
                               topConsumers: Self.topConsumers(store.snapshot.processes,
                                                               by: { $0.diskBps }))
            }
        }
    }

    /// True while the per-process network monitor has no baseline, so an empty
    /// "who is using it" list means "not measured yet" and not "no traffic".
    private var netPending: Bool {
        guard case .ok(let list) = store.snapshot.processes else { return false }
        return list.contains { !$0.netMeasured }
    }

    private var diskUnavailable: Bool {
        if case .unavailable = store.snapshot.disk { return true }
        return false
    }

    /// Energy row: battery state on the left (laptops; from the public
    /// power-sources API), IOReport package watts on the right (when the
    /// private framework resolved). Either half is independently optional
    /// — the row shows if battery is present OR power is available.
    private var energyRow: some View {
        HStack(spacing: DesignTokens.Space.s) {
            batteryElement
            Spacer()
            if store.snapshot.powerAvailable {
                if case .ok(let p) = store.snapshot.power {
                    powerCell("cpu", p.cpuWatts, .orange)
                    powerCell("gpu", p.gpuWatts, .teal)
                    if p.aneWatts >= 0.01 { powerCell("ane", p.aneWatts, .purple) }
                } else {
                    Text("—").foregroundStyle(.tertiary)
                        .font(DesignTokens.numericFont(size: 11))
                        .explain(PanelHints.powerWaiting)
                }
            }
        }
    }

    @ViewBuilder
    private var batteryElement: some View {
        if let b = store.snapshot.battery {
            HStack(spacing: 4) {
                Image(systemName: Self.batteryGlyph(b))
                    .font(.system(size: 12))
                    .foregroundStyle(Self.batteryTint(b))
                Text("\(b.percent)%")
                    .font(DesignTokens.numericFont(size: 11))
                    .foregroundStyle(Self.batteryTint(b))
            }
            .explain(Self.batteryHelp(b))
        } else {
            Text("POWER")
                .font(DesignTokens.numericFont(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .explain(PanelHints.power)
        }
    }

    private static func batteryGlyph(_ b: BatterySample) -> String {
        if b.charging || (b.onAC && !b.charged) { return "battery.100.bolt" }
        switch b.percent {
        case ..<13:  return "battery.0"
        case ..<38:  return "battery.25"
        case ..<63:  return "battery.50"
        case ..<88:  return "battery.75"
        default:     return "battery.100"
        }
    }

    private static func batteryTint(_ b: BatterySample) -> Color {
        if b.charging || b.charged { return .green }
        if !b.onAC && b.percent <= 15 { return .red }     // low and draining
        if !b.onAC && b.percent <= 30 { return .orange }
        return .secondary
    }

    private static func batteryHelp(_ b: BatterySample) -> String {
        let state = b.charged ? "charged"
            : b.charging ? "charging"
            : b.onAC ? "on AC, not charging"
            : "on battery"
        var s = "Battery \(b.percent)%, \(state)"
        if let m = b.minutesRemaining {
            let t = String(format: "%d:%02d", m / 60, m % 60)
            s += b.charging ? ", \(t) to full" : ", \(t) remaining"
        }
        return s
    }

    private func powerCell(_ label: String, _ watts: Double, _ tint: Color) -> some View {
        HStack(spacing: 3) {
            Text(label).foregroundStyle(.tertiary)
            Text(String(format: "%.2fW", watts)).foregroundStyle(tint)
        }
        .font(DesignTokens.numericFont(size: 11))
        .explain(PanelHints.power)
    }

    /// A dim pinned row stating, honestly, that the list is a slice — the
    /// top N of M processes we could attribute, with the rest (and the
    /// kernel + other-user processes that are invisible without root) not
    /// shown. This is the truthful "don't pretend the visible list is
    /// everything" signal. (A literal unaccounted-CPU number was tried and
    /// dropped: reconciling host-wide CPU against summed per-process
    /// user+system time leaves ~2 cores of kernel/system time unattributed
    /// on a quiet machine, which renders as a misleading "kernel 200%"
    /// next to a 1%-busy list.)
    @ViewBuilder
    private var unaccountedRow: some View {
        if settings.showCoverageRow, let (shown, total) = coverageCounts, total > shown {
            HStack(spacing: DesignTokens.Space.s) {
                Image(systemName: "ellipsis")
                    .font(.system(size: 9))
                    .foregroundStyle(.quaternary)
                    .frame(width: 10)
                Text(searchText.isEmpty
                     ? "top \(shown) of \(total) visible"
                     : "\(shown) of \(total) matching")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(DesignTokens.numericFont(size: 10))
            .foregroundStyle(.tertiary)
            .padding(.top, 2)
            .overlay(alignment: .top) {
                Rectangle().fill(Color.secondary.opacity(0.15)).frame(height: 0.5)
            }
            .explain(PanelHints.coverage)
        }
    }

    /// (shown, total): how many rows are displayed vs how many processes
    /// matched the current filter. nil until the first process tick.
    private var coverageCounts: (Int, Int)? {
        guard case .ok = store.snapshot.processes else { return nil }
        let total = filteredProcesses.count
        return (min(displayedProcesses.count, total), total)
    }

    private var processSection: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Space.xs) {
            HStack(spacing: DesignTokens.Space.s) {
                Text("PROCESSES")
                    .font(DesignTokens.numericFont(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    // Never the element that gives way. Left flexible it wraps
                    // to "PROCESSE / S" once a fifth segment tightens the row;
                    // the filter box is the one thing here that shrinks
                    // gracefully, so it does the absorbing.
                    .fixedSize()
                Spacer()
                searchField
                Picker("", selection: Binding(
                    get: { sortBy },
                    set: { setSortBy($0) }
                )) {
                    ForEach(availableSorts, id: \.self) { s in
                        Text(s.segmentLabel).tag(s)
                    }
                }
                .pickerStyle(.segmented)
                .controlSize(.mini)
                // A fixed frame wider than the space left does not shrink the
                // control, it draws past the panel edge, which is how five
                // segments clipped at 187, 170, 153 and 140 pt alike. Below
                // five the shipped frame is kept exactly; at five the control
                // takes its intrinsic width and the flexible filter box gives
                // up the difference.
                .modifier(PickerWidth(segments: availableSorts.count))
                .explain(PanelHints.sortPicker)
                .accessibilityLabel("Sort the list by")
            }
            ProcessList(
                metric: store.snapshot.processes,
                ranked: displayedProcesses,
                treeSize: treeSizeByRootPid,
                sortBy: sortBy,
                expandedPids: $expandedPids,
                triedLookup: $triedLookup,
                pidPath: $pidPath,
                pidIcon: $pidIcon,
                pidDisplayName: $pidDisplayName
            )
            .onHover { hovering in
                if hovering {
                    // Never freeze an EMPTY order. The panel opens under
                    // the cursor, so hover usually begins while processes
                    // are still measuring — freezing [] would pin the
                    // list empty for the whole hover. Stay live until
                    // there's a real order to freeze; the cost is one
                    // unfrozen reorder under the cursor when data lands.
                    let pids = rankedProcesses.map(\.pid)
                    hoverFrozenPids = pids.isEmpty ? nil : pids
                } else {
                    hoverFrozenPids = nil
                }
            }
            unaccountedRow
        }
        // The marker sits at the foot of the section, over the empty end of the
        // coverage line, so it never covers a row and the filter box in the
        // header keeps its width.
        .overlay(alignment: .bottomTrailing) {
            if slowRefresh {
                HStack(spacing: 4) {
                    ProgressView().controlSize(.mini).frame(width: 12, height: 12)
                    Text("Reading")
                        .font(DesignTokens.numericFont(size: 10))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Capsule().fill(Color.primary.opacity(0.10)))
                .padding(.trailing, 4)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Reading processes")
                .explain("Reading processes again")
            }
        }
        // A refresh keeps the rows; only a wait past half a second earns a
        // marker, so a normal reopen shows nothing extra.
        .task(id: processesMeasuring) {
            guard processesMeasuring else { slowRefresh = false; return }
            try? await Task.sleep(nanoseconds: 500_000_000)
            if !Task.isCancelled { slowRefresh = true }
        }
        .onChange(of: store.snapshot.generation) { gen in
            updateSmoothedCpu(generation: gen)
        }
        .onChange(of: searchText) { _ in
            // Filter changes should be reflected immediately even if the
            // pointer is over the list — otherwise the user types into the
            // search box and nothing happens until they move away.
            hoverFrozenPids = nil
        }
    }

    private var processesMeasuring: Bool {
        if case .measuring = store.snapshot.processes { return true }
        return false
    }

    private var searchField: some View {
        HStack(spacing: 4) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
            // "find" rather than "filter": the box is the element that gives
            // way when a fifth sort segment tightens the row, and six
            // characters clipped to "filte". The magnifying glass beside it
            // already says what the box is for.
            TextField("find", text: $searchText)
                .textFieldStyle(.plain)
                .font(DesignTokens.numericFont(size: 11))
                .frame(maxWidth: 80)
                .explain(PanelHints.filterField)
                .accessibilityLabel("Filter processes")
            if !searchText.isEmpty {
                Button(action: { searchText = "" }) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(PanelHints.clearFilter)
                .explain(PanelHints.clearFilter)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(
            RoundedRectangle(cornerRadius: 4)
                .fill(Color.secondary.opacity(0.12))
        )
    }

    /// Rebuild the per-pid EMA from the current snapshot and drop any
    /// long-tail state for pids no longer alive. New pids seed at 0 so a
    /// startup CPU spike doesn't anchor the EMA above the process's true
    /// steady-state load.
    private func updateSmoothedCpu(generation: UInt64) {
        guard generation != smoothedGeneration else { return }
        smoothedGeneration = generation
        guard case .ok(let procs) = store.snapshot.processes else { return }
        let alpha: Double = 0.4
        var next: [Int32: Double] = [:]
        next.reserveCapacity(procs.count)
        for p in procs {
            let prev = smoothedCpu[p.pid] ?? 0
            next[p.pid] = alpha * p.cpu + (1 - alpha) * prev
        }
        smoothedCpu = next
        prunePerPidState(livePids: Set(procs.map { $0.pid }))
    }

    /// Drop per-pid UI caches whose process is no longer present. Without
    /// this, a panel left open across many process churns would keep
    /// retained NSImages and Strings for every pid it ever saw.
    private func prunePerPidState(livePids: Set<Int32>) {
        if !expandedPids.isSubset(of: livePids) {
            expandedPids.formIntersection(livePids)
        }
        if !triedLookup.isSubset(of: livePids) {
            triedLookup.formIntersection(livePids)
        }
        // A pin is to a process, and a pid is only its number while it lives.
        // Left stored, a dead pin would attach to whatever process the system
        // next gives that number to, including after a restart.
        if !settings.pinnedPids.isSubset(of: livePids) {
            settings.pinnedPids.formIntersection(livePids)
        }
        pidPath.keys
            .filter { !livePids.contains($0) }
            .forEach { pidPath.removeValue(forKey: $0) }
        pidIcon.keys
            .filter { !livePids.contains($0) }
            .forEach { pidIcon.removeValue(forKey: $0) }
        pidDisplayName.keys
            .filter { !livePids.contains($0) }
            .forEach { pidDisplayName.removeValue(forKey: $0) }
    }

    /// What the process list actually shows: live ranking when not hovered;
    /// while hovered, the pid order from hover-begin filled with FRESH
    /// samples from the current snapshot. Pids that have exited simply
    /// drop out (no reshuffle); pids that appeared after hover-begin —
    /// or were below the display cap when it began — stay out until the
    /// hover ends.
    private var displayedProcesses: [ProcSample] {
        // Empty-frozen guard mirrors the capture-side rule in onHover —
        // an empty order must never mask live data.
        guard let frozen = hoverFrozenPids, !frozen.isEmpty else { return rankedProcesses }
        guard case .ok(let all) = store.snapshot.processes else { return [] }
        // Resolve against the same collapsed rows the list is showing. Using
        // the raw table here would swap a tree's total for its root's own
        // usage the moment the cursor entered the list.
        let procs = collapsedIntoTrees(all)
        var byPid: [Int32: ProcSample] = [:]
        byPid.reserveCapacity(procs.count)
        for p in procs { byPid[p.pid] = p }
        return frozen.compactMap { byPid[$0] }
    }

    /// What the hint line says when the pointer is over nothing: how live the
    /// panel is, which is the one thing worth knowing at a glance.
    private var restingHint: String {
        let v = settings.openCadenceSeconds
        let every = v == v.rounded() ? "\(Int(v)) s" : String(format: "%.1f s", v)
        return "Live, updating every \(every)"
    }

    /// Boot-volume capacity (distinct from the DISK throughput row above,
    /// which is read/write *rate*). The bar fills and colours with how full
    /// the disk is, so a nearly-full disk reads red.
    @ViewBuilder
    private var storageRow: some View {
        if let d = store.snapshot.diskSpace {
            let used = d.totalBytes >= d.freeBytes ? d.totalBytes - d.freeBytes : 0
            let frac = d.totalBytes > 0 ? Double(used) / Double(d.totalBytes) : 0
            let expanded = settings.expandedSections.contains(.storage)
            VStack(alignment: .leading, spacing: DesignTokens.Space.xs) {
                SectionHeader(expanded: expanded,
                              onTap: { settings.toggleSection(.storage) }) {
                    Text("STORAGE")
                        .font(DesignTokens.numericFont(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    UsageBar(load: frac, height: 6)
                    Spacer()
                    Text("\(formatBytes(Double(d.freeBytes))) free")
                        .font(DesignTokens.numericFont(size: 10))
                        .foregroundStyle(.secondary)
                }
                .frame(height: 16)
                .explain(PanelHints.storage(used: formatBytes(Double(used)),
                                            total: formatBytes(Double(d.totalBytes))))
                if expanded {
                    storageUsage
                        .padding(.bottom, DesignTokens.Space.s)
                        .transition(.opacity)
                }
            }
            // Measuring starts when the section is open and the panel is
            // showing it, and stops if the section is closed part-way.
            .onAppear { if expanded { diskUsage.scanIfStale() } }
            .onChange(of: expanded) { open in
                if open { diskUsage.scanIfStale() } else { diskUsage.cancel() }
            }
        }
    }

    /// The largest folders in the home directory, biggest first. Clicking one
    /// shows it in Finder. Nothing here deletes anything.
    ///
    /// A first scan draws grey bars over the rows it has not found yet, so the
    /// section is its final height from the start. A re-scan keeps the list
    /// already shown, dimmed, until the new one replaces it whole.
    private var storageUsage: some View {
        VStack(alignment: .leading, spacing: 1) {
            let rows = Array(diskUsage.entries.prefix(6))
            ForEach(rows) { e in
                Button(action: {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: e.path)])
                }) {
                    HStack(spacing: 4) {
                        Text("~/\(e.name)").lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 2)
                        Text(formatBytes(Double(e.bytes))).foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .explain("Show \(e.path) in Finder")
            }
            .opacity(diskUsage.refreshingOldList ? 0.55 : 1)
            if diskUsage.scanning && !diskUsage.refreshingOldList {
                ForEach(0..<max(0, 6 - rows.count), id: \.self) { i in
                    HStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 3).fill(Color.primary.opacity(0.10))
                            .frame(width: CGFloat(60 + (i * 29) % 70), height: 8)
                        Spacer(minLength: 2)
                        RoundedRectangle(cornerRadius: 3).fill(Color.primary.opacity(0.10))
                            .frame(width: 44, height: 8)
                    }
                    .frame(height: 13)
                    .accessibilityHidden(true)
                }
            }
            HStack(alignment: .top, spacing: 5) {
                if diskUsage.scanning {
                    ProgressView().controlSize(.mini)
                        .frame(width: 12, height: 12)
                        .accessibilityLabel("Reading folders")
                }
                // Past ten seconds the wait is named, so nobody wonders whether
                // it has stopped. A full home folder took 2 minutes here.
                VStack(alignment: .leading, spacing: 1) {
                    Text(storageScanStatus)
                    if let detail = storageScanDetail { Text(detail) }
                }
                .lineLimit(1)
                .truncationMode(.middle)
            }
            .foregroundStyle(.tertiary)
            .padding(.top, 1)
        }
        .font(DesignTokens.numericFont(size: 10))
        .animation(panelMotion, value: diskUsage.entries)
    }

    private var storageScanDetail: String? {
        DiskUsageScanner.statusDetail(scanning: diskUsage.scanning, slow: diskUsage.slow,
                                      hasEntries: !diskUsage.entries.isEmpty,
                                      complete: diskUsage.complete)
    }

    private var storageScanStatus: String {
        DiskUsageScanner.statusText(scanning: diskUsage.scanning, folder: diskUsage.currentFolder,
                                    done: diskUsage.done, total: diskUsage.total,
                                    hasEntries: !diskUsage.entries.isEmpty,
                                    complete: diskUsage.complete)
    }

    /// htop-style load + uptime footer line. Load is threads, not a
    /// percentage; near the core count means saturated.
    @ViewBuilder
    private var loadLine: some View {
        if let l = store.snapshot.loadAverage {
            Text(String(format: "load %.2f %.2f %.2f · up %@",
                        l.one, l.five, l.fifteen, Self.uptimeShort(l.uptimeSeconds)))
                .font(DesignTokens.numericFont(size: 10))
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .explain(PanelHints.load(cores: ProcessInfo.processInfo.activeProcessorCount))
        }
    }

    /// Seconds → a compact "3d 4h" / "5h 12m" / "8m" uptime string.
    private static func uptimeShort(_ seconds: TimeInterval) -> String {
        let s = Int(seconds)
        let d = s / 86_400, h = (s % 86_400) / 3_600, m = (s % 3_600) / 60
        if d > 0 { return "\(d)d \(h)h" }
        if h > 0 { return "\(h)h \(m)m" }
        return "\(m)m"
    }

    private var footer: some View {
        HStack(spacing: DesignTokens.Space.s) {
            footerButton("gearshape", help: PanelHints.openSettings) { onShowSettings() }
            footerButton("doc.on.doc", help: PanelHints.copySnapshot) {
                copyStatsSnapshot()
            }
            footerButton("waveform.path.ecg", help: PanelHints.openActivityMonitor) {
                openActivityMonitor()
            }
            Spacer()
            selfCostReadout
            Spacer()
            footerButton("power", tint: .red, help: PanelHints.quit) { NSApp.terminate(nil) }
        }
    }

    /// The height-drag target. 12 pt tall, three times AppKit's own resize
    /// edge, with a visible bar so it reads as a control rather than as an
    /// invisible strip a person has to discover.
    private var resizeGrip: some View {
        ZStack {
            Color.primary.opacity(gripHover ? 0.06 : 0.001)
            Capsule()
                .fill(Color.primary.opacity(gripHover ? 0.45 : 0.22))
                .frame(width: 34, height: 3)
        }
        .frame(height: 12)
        .contentShape(Rectangle())
        .onHover { h in
            gripHover = h
            if h { NSCursor.resizeUpDown.push() } else { NSCursor.pop() }
        }
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { v in onResizeDrag?(v.translation.height) }
                .onEnded { _ in onResizeEnd?() }
        )
        .explain(PanelHints.grip)
        .accessibilityLabel(PanelHints.grip)
    }

    /// Launch Activity Monitor, resolved by bundle id with a path fallback.
    /// Both lookups are non-blocking and `openApplication` is async with an
    /// error-ignoring completion handler, so a missing/failed launch is a
    /// silent no-op — never a hang or a crash.
    private func openActivityMonitor() {
        let config = NSWorkspace.OpenConfiguration()
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor") {
            NSWorkspace.shared.openApplication(at: url, configuration: config) { _, _ in }
            return
        }
        // Fallback to the known location (Catalina+); skip if absent.
        let path = "/System/Applications/Utilities/Activity Monitor.app"
        guard FileManager.default.fileExists(atPath: path) else { return }
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: config) { _, _ in }
    }

    /// Copy every current reading to the pasteboard as plain text — for
    /// pasting into a bug report or a note. Uses the formatted (human)
    /// values, the same ones on screen, at the current throughput unit.
    private func copyStatsSnapshot() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(buildStatsText(), forType: .string)
    }

    private func buildStatsText() -> String {
        let s = store.snapshot
        let unit = settings.throughputUnit
        var lines = ["sys-monitor snapshot"]
        if case .ok(let c) = s.cpu { lines.append("CPU      \(Int((c.overall * 100).rounded()))%") }
        if case .ok(let m) = s.memory, m.totalBytes > 0 {
            let pct = Int((Double(m.usedBytes) / Double(m.totalBytes) * 100).rounded())
            lines.append("MEM      \(pct)%  (\(formatBytes(Double(m.usedBytes))) / \(formatBytes(Double(m.totalBytes))))")
        }
        if case .ok(let n) = s.net {
            lines.append("NET      ↓\(formatBps(n.inPerSec, unit: unit).trimmingCharacters(in: .whitespaces)) ↑\(formatBps(n.outPerSec, unit: unit).trimmingCharacters(in: .whitespaces))")
        }
        if case .ok(let dk) = s.disk {
            lines.append("DISK     ↓\(formatBps(dk.inPerSec, unit: unit).trimmingCharacters(in: .whitespaces)) ↑\(formatBps(dk.outPerSec, unit: unit).trimmingCharacters(in: .whitespaces))")
        }
        if let d = s.diskSpace {
            lines.append("STORAGE  \(formatBytes(Double(d.freeBytes))) free of \(formatBytes(Double(d.totalBytes)))")
        }
        if case .ok(let p) = s.power {
            lines.append(String(format: "POWER    cpu %.2fW gpu %.2fW ane %.2fW", p.cpuWatts, p.gpuWatts, p.aneWatts))
        }
        if let b = s.battery {
            let state = b.charging ? " charging" : (b.onAC ? " on AC" : "")
            lines.append("BATTERY  \(b.percent)%\(state)")
        }
        if let l = s.loadAverage {
            lines.append(String(format: "LOAD     %.2f %.2f %.2f  up %@",
                                l.one, l.five, l.fifteen, Self.uptimeShort(l.uptimeSeconds)))
        }
        if case .ok(let procs) = s.processes {
            let top = procs.sorted { $0.cpu > $1.cpu }.prefix(5)
            if !top.isEmpty {
                lines.append("Top processes (CPU):")
                for p in top {
                    let name = p.name.count > 22
                        ? String(p.name.prefix(21)) + "…"
                        : p.name.padding(toLength: 22, withPad: " ", startingAt: 0)
                    lines.append("  \(name) \(String(format: "%5.1f%%", p.cpu * 100))  \(formatBytes(Double(p.memBytes)))")
                }
            }
        }
        return lines.joined(separator: "\n")
    }

    /// The monitor's own footprint — how much CPU/memory sys-monitor itself
    /// is spending to watch everything else. It's the budget canary: a
    /// glanceable monitor that becomes a top consumer has failed its one
    /// promise, so its own cost should be visible, not hidden in Activity
    /// Monitor. Tints when the cost crosses into "something's wrong"
    /// territory (we should sit well under 1%).
    ///
    /// Memory here is the physical footprint (what Activity Monitor's "Memory"
    /// column shows), not RSS — RSS counts shared framework pages and would
    /// over-report the canary's true cost ~2.5× (e.g. 146 MB RSS vs ~59 MB
    /// footprint). The process list still shows RSS, which is the only memory
    /// metric readable for every PID sudoless; our own PID can always read
    /// footprint, so the one number that's about *our* discipline is honest.
    @ViewBuilder
    private var selfCostReadout: some View {
        if let s = selfSample {
            let pct = s.cpu * 100
            let mem = currentProcessFootprintBytes()
            let memBytes = mem > 0 ? Double(mem) : Double(s.memBytes)
            Text(String(format: "self %.1f%% · %@", pct, formatBytes(memBytes)))
                .font(DesignTokens.numericFont(size: 10))
                .foregroundStyle(pct >= 3 ? DesignTokens.loadColor(pct >= 8 ? 1.0 : 0.7)
                                          : Color.secondary.opacity(0.7))
                .explain(PanelHints.selfCost)
        }
    }

    /// Our own process's sample, pulled from the full (un-truncated) process
    /// snapshot. Nil until the first open-tier process tick lands.
    private var selfSample: ProcSample? {
        guard case .ok(let procs) = store.snapshot.processes else { return nil }
        let me = ProcessInfo.processInfo.processIdentifier
        return procs.first { $0.pid == me }
    }

    private func footerButton(_ icon: String, tint: Color = .secondary,
                              help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 26, height: 22)
                .background(RoundedRectangle(cornerRadius: 5).fill(tint.opacity(0.10)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(help)
        .explain(help)
    }

    private var divider: some View {
        Rectangle().fill(Color.secondary.opacity(0.25))
            .frame(height: 0.5)
            .padding(.vertical, DesignTokens.Space.xs)
    }

    // MARK: - Derived values

    private var cpuLoad: Double {
        if case .ok(let s) = store.snapshot.cpu { return s.overall }
        return 0
    }

    /// What the CPU figure is, or why it is coloured.
    private var cpuValueHint: String {
        if case .ok = store.snapshot.cpu {
            return cpuSeverity == .normal ? PanelHints.cpuValue : PanelHints.cpuQueueing
        }
        return PanelHints.measuring
    }

    private var memValueHint: String {
        if case .ok = store.snapshot.memory {
            return memSeverity == .normal ? PanelHints.memValue : PanelHints.memReclaiming
        }
        return PanelHints.measuring
    }

    private var cpuValueText: String {
        switch store.snapshot.cpu {
        case .ok(let s):              return String(format: "%.0f%%", s.overall * 100)
        case .measuring, .unavailable: return "—"
        }
    }

    private var cpuPerCore: [Double] {
        if case .ok(let s) = store.snapshot.cpu { return s.perCore }
        return []
    }

    private var memLoad: Double {
        if case .ok(let s) = store.snapshot.memory, s.totalBytes > 0 {
            return Double(s.usedBytes) / Double(s.totalBytes)
        }
        return 0
    }

    private var availableSorts: [SettingsStore.ProcSort] {
        Self.pickerSorts(perProcessNet: store.snapshot.perProcessNetAvailable)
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

    /// Which sorts the segmented control offers. NET appears only when the
    /// per-process monitor is available, so this is 4 or 5 entries.
    static func pickerSorts(perProcessNet: Bool) -> [SettingsStore.ProcSort] {
        SettingsStore.ProcSort.allCases.filter { s in
            s != .net || perProcessNet
        }
    }

    private var memReclaimText: String {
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

    /// Watts for the process column. Most processes sit well under a watt,
    /// so a single "0.0 W" for everything would rank rows the reader cannot
    /// tell apart; milliwatts below 1 W keeps the column discriminating.
    static func formatWatts(_ w: Double) -> String {
        if w < 1 { return String(format: "%.0fmW", w * 1000) }
        return String(format: "%.2fW", w)
    }

    /// Picker width from the number of segments, which is what the original
    /// availability ternary encoded: 3 segments 124 pt, 4 segments 156 pt.
    static func pickerWidth(segments: Int) -> CGFloat {
        CGFloat(max(1, segments)) * 32 + 28
    }

    @ViewBuilder
    private var memoryPoolsView: some View {
        if case .ok(let s) = store.snapshot.memory {
            MemoryPoolsView(pools: s.pools, format: formatBytes)
        }
    }

    /// What colours the CPU row. Utilisation still fills the bar and prints
    /// the number; it stopped deciding the colour on 2026-09-06, because a
    /// machine at 94% doing what it was asked read as alarming.
    private var cpuSeverity: MetricSeverity {
        RateMath.cpuSeverity(utilisation: cpuLoad,
                             runQueuePerCore: store.snapshot.runQueuePerCore,
                             gate: settings.severityThresholds.cpuWarn)
    }

    /// What colours the MEM row. Percent used still fills the bar and prints
    /// the number; it stopped deciding the colour on 2026-09-06, because 71%
    /// while thrashing read calm and 90% with no reclaim read alarming.
    private var memSeverity: MetricSeverity {
        if case .ok(let s) = store.snapshot.memory { return s.severity }
        return .normal
    }

    private var memValueText: String {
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

    private var swapText: String {
        if case .ok(let s) = store.snapshot.memory {
            let gb = Double(s.swapUsedBytes) / 1_073_741_824
            return String(format: "%.2f GB", gb)
        }
        return "—"
    }

    private var pressureText: String {
        if case .ok(let s) = store.snapshot.memory {
            switch s.pressure {
            case .normal:   return "normal"
            case .warn:     return "warn"
            case .critical: return "critical"
            }
        }
        return "—"
    }

    /// The current snapshot's processes after the search filter, before
    /// sort/truncation. Shared by the ranked list and the coverage count.
    /// Three filter shapes, dispatched on the needle itself:
    ///   >N / <N, optional :cpu/:mem/:disk/:net — threshold filters
    ///   digits  pid contains those digits
    ///   text    case-insensitive name match (kernel + resolved name)
    /// One row per process tree, carrying the root's identity and the tree's
    /// summed usage. Collapsing here, before filtering and sorting, means
    /// every total is computed over the WHOLE tree rather than over whichever
    /// members survived a search, and sort, pin and the row cap keep working
    /// on rows without knowing they stand for more than one process.
    private func collapsedIntoTrees(_ procs: [ProcSample]) -> [ProcSample] {
        Self.collapseTrees(procs, enabled: settings.groupProcesses)
    }

    /// Static so a guard can exercise the row-building itself. Testing
    /// `ProcGroup`'s aggregates instead proves nothing about this: the watts
    /// bug lived here, in the rebuild, while every aggregate was correct, and
    /// a guard aimed at the helper stayed green through it.
    static func collapseTrees(_ procs: [ProcSample], enabled: Bool) -> [ProcSample] {
        guard enabled else { return procs }
        return ProcGroup.group(procs).map { g in
            ProcSample(pid: g.root.pid, ppid: g.root.ppid,
                       name: g.name, cpu: g.cpu, memBytes: g.memBytes,
                       diskBps: g.diskBps, netBps: g.netBps, watts: g.watts,
                       netMeasured: g.netMeasured)
        }
    }

    /// How many processes each displayed row stands for, keyed by the root
    /// pid. Absent or 1 means the row is a single process.
    private var treeSizeByRootPid: [Int32: Int] {
        guard settings.groupProcesses,
              case .ok(let procs) = store.snapshot.processes else { return [:] }
        var out: [Int32: Int] = [:]
        for g in ProcGroup.group(procs) where g.count > 1 { out[g.root.pid] = g.count }
        return out
    }

    private var filteredProcesses: [ProcSample] {
        guard case .ok(let all) = store.snapshot.processes else { return [] }
        let procs = collapsedIntoTrees(all)
        let raw = searchText.trimmingCharacters(in: .whitespaces)
        if raw.isEmpty { return procs }
        if let threshold = ProcessList.thresholdFilter(raw) {
            return procs.filter(threshold)
        }
        if raw.allSatisfy({ $0.isNumber }) {
            return procs.filter { String($0.pid).contains(raw) }
        }
        let needle = raw.lowercased()
        return procs.filter { p in
            if p.name.lowercased().contains(needle) { return true }
            if let resolved = pidDisplayName[p.pid] {
                return resolved.lowercased().contains(needle)
            }
            return false
        }
    }

    private var rankedProcesses: [ProcSample] {
        let filtered = filteredProcesses
        // Sort uses the EMA-smoothed CPU value for ranking so transient
        // 1-tick spikes don't toss processes around. Stable secondary
        // tiebreaks on the OTHER metric, then PID, keep order
        // deterministic between equally-loaded processes.
        let sorted: [ProcSample]
        switch sortBy {
        case .cpu:
            sorted = filtered.sorted { a, b in
                let av = smoothedCpu[a.pid] ?? a.cpu
                let bv = smoothedCpu[b.pid] ?? b.cpu
                if av           != bv           { return av           > bv }
                if a.memBytes   != b.memBytes   { return a.memBytes   > b.memBytes }
                return a.pid < b.pid
            }
        case .mem:
            sorted = filtered.sorted { a, b in
                if a.memBytes != b.memBytes { return a.memBytes > b.memBytes }
                if a.cpu      != b.cpu      { return a.cpu      > b.cpu }
                return a.pid < b.pid
            }
        case .disk:
            // Raw rate, no EMA: disk traffic is bursty by nature and the
            // user sorting by disk is hunting the burst.
            sorted = filtered.sorted { a, b in
                if a.diskBps != b.diskBps { return a.diskBps > b.diskBps }
                if a.cpu     != b.cpu     { return a.cpu     > b.cpu }
                return a.pid < b.pid
            }
        case .pwr:
            // Watts is already an interval average, so no smoothing here
            // either. Denied pids report 0 and rank last, same as disk.
            sorted = filtered.sorted { a, b in
                if a.watts != b.watts { return a.watts > b.watts }
                if a.cpu   != b.cpu   { return a.cpu   > b.cpu }
                return a.pid < b.pid
            }
        case .net:
            // Same bursty-burst logic as disk — you sort by network to
            // catch the thing hammering the connection right now.
            sorted = filtered.sorted { a, b in
                if a.netBps != b.netBps { return a.netBps > b.netBps }
                if a.cpu    != b.cpu    { return a.cpu    > b.cpu }
                return a.pid < b.pid
            }
        }
        // Pinned processes float to the top in their metric order and are
        // never cut by the row cap; the rest fill the remaining slots.
        let pins = settings.pinnedPids
        guard !pins.isEmpty else { return Array(sorted.prefix(settings.processCount)) }
        let pinned = sorted.filter { pins.contains($0.pid) }
        let rest   = sorted.filter { !pins.contains($0.pid) }
        let restSlots = max(0, settings.processCount - pinned.count)
        return pinned + rest.prefix(restSlots)
    }
}

// MARK: - Reusable cells

private struct UsageBar: View {
    let load: Double
    let height: CGFloat
    var warn: Double = 0.60
    var critical: Double = 0.85

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Color.secondary.opacity(0.18))
                RoundedRectangle(cornerRadius: 1.5)
                    // No minimum fill width: an idle core must read as
                    // EMPTY, not as a pebble indistinguishable from a few
                    // percent of load. The tighter radius keeps small
                    // fills bar-shaped instead of blob-shaped.
                    .fill(DesignTokens.loadColor(load, warn: warn, critical: critical))
                    .frame(width: geo.size.width * CGFloat(min(max(load, 0), 1)))
                    // GPU-side interpolation on width — cheap, smooths the
                    // 1Hz tick edges into a continuous-looking bar.
                    .animation(.easeInOut(duration: 0.35), value: load)
            }
        }
        .frame(height: height)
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
private struct CoreHeatmap: View {
    let histories: [RingBuffer]
    let clusters: [(name: String, cores: Int)]

    /// Rows grouped by cluster, so the break lands where the hardware says.
    /// A trailing group catches any core the topology did not account for,
    /// because losing a row silently is worse than an unlabelled one.
    private var groups: [(name: String, rows: [RingBuffer])] {
        var out: [(String, [RingBuffer])] = []
        var i = 0
        for c in clusters where i < histories.count {
            let end = min(i + c.cores, histories.count)
            out.append((c.name, Array(histories[i..<end])))
            i = end
        }
        if i < histories.count { out.append(("other", Array(histories[i...]))) }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            // With no histories `groups` is empty and this VStack drew nothing,
            // so opening the section looked identical to leaving it closed.
            if histories.isEmpty {
                Text("measuring")
                    .font(DesignTokens.numericFont(size: 9))
                    .foregroundStyle(.tertiary)
            }
            ForEach(Array(groups.enumerated()), id: \.offset) { _, g in
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(g.name.lowercased()) · \(g.rows.count)")
                        .font(DesignTokens.numericFont(size: 9))
                        .foregroundStyle(.tertiary)
                    VStack(spacing: 0) {
                        ForEach(Array(g.rows.enumerated()), id: \.offset) { _, h in
                            CoreHeatRow(history: h)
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
private struct CoreHeatRow: View {
    let history: RingBuffer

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
        .frame(height: 5)
    }
}

/// Shipped frame below five segments, intrinsic width at five.
private struct PickerWidth: ViewModifier {
    let segments: Int

    func body(content: Content) -> some View {
        if segments >= 5 {
            content.fixedSize()
        } else {
            content.frame(width: PanelRootView.pickerWidth(segments: segments))
        }
    }
}

extension View {
    /// Roll a changing figure from its old value to the new one, so a tick
    /// reads as the number moving rather than being replaced.
    func rollsOnChange(_ value: String) -> some View {
        contentTransition(.numericText())
            .animation(.easeOut(duration: 0.25), value: value)
    }
}

/// How long a section takes to open or close, and a row to change place.
/// Short enough to stay out of the way; long enough for the eye to follow
/// what moved.
let panelMotion = Animation.easeInOut(duration: 0.22)

private struct SectionCaret: View {
    let expanded: Bool

    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 9, weight: .medium))
            .foregroundStyle(.tertiary)
            .rotationEffect(.degrees(expanded ? 90 : 0))
            .animation(panelMotion, value: expanded)
            .frame(width: 10)
    }
}

/// A metric section's header row: one hover shade, one hit target, one caret
/// position for all four sections.
///
/// The caret trails. Leading it was tried and reverted: nothing else in the
/// panel is indented, so a leading caret pushed CPU, MEM, NET and DISK right
/// of STORAGE, PROCESSES and every sparkline, giving the panel two left edges.
private struct SectionHeader<Content: View>: View {
    let expanded: Bool
    let onTap: () -> Void
    @ViewBuilder var content: Content

    @State private var hovering = false

    var body: some View {
        HStack(spacing: DesignTokens.Space.s) {
            content
            SectionCaret(expanded: expanded)
        }
        .background(
            RoundedRectangle(cornerRadius: 4)
                .fill(Color.primary.opacity(hovering ? 0.07 : 0))
                .padding(.horizontal, -4)
                .padding(.vertical, -3)
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: onTap)
        .animation(.easeOut(duration: 0.12), value: hovering)
    }
}

/// Where the machine's memory actually is, one bar plus the numbers.
///
/// Apple Silicon has one physical pool, so these are competing claims on the
/// same unified memory rather than separate banks. Stacking hides everything
/// but the first band from comparison against a flat baseline, which is why
/// app memory sits leftmost and every band prints its own figure.
private struct MemoryPoolsView: View {
    let pools: MemoryPools
    let format: (Double) -> String

    private var bands: [(String, UInt64, Double)] {
        [("app",        pools.appBytes,          1.00),
         ("wired",      pools.wiredBytes,        0.75),
         ("compressed", pools.compressedBytes,   0.50),
         ("cached",     pools.cachedFilesBytes,  0.28),
         ("free",       pools.freeBytes,         0.12)]
    }

    private var total: Double {
        let t = bands.reduce(0.0) { $0 + Double($1.1) }
        return t > 0 ? t : 1
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            GeometryReader { geo in
                HStack(spacing: 1) {
                    ForEach(bands, id: \.0) { name, bytes, opacity in
                        Rectangle()
                            .fill(Color.teal.opacity(opacity))
                            .frame(width: max(0, geo.size.width * Double(bytes) / total))
                            .animation(.easeInOut(duration: 0.35), value: bytes)
                            .accessibilityLabel(name)
                    }
                }
            }
            .frame(height: 8)
            .clipShape(RoundedRectangle(cornerRadius: 2))

            // Two columns so five bands do not run the panel tall. Numbers
            // rather than area comparison, per the stacking caveat above.
            let cols = [GridItem(.flexible(), alignment: .leading),
                        GridItem(.flexible(), alignment: .leading)]
            LazyVGrid(columns: cols, alignment: .leading, spacing: 2) {
                ForEach(bands, id: \.0) { name, bytes, opacity in
                    HStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 1)
                            .fill(Color.teal.opacity(opacity))
                            .frame(width: 6, height: 6)
                        Text(name).foregroundStyle(.secondary)
                        Text(format(Double(bytes)))
                    }
                }
            }
            .font(DesignTokens.numericFont(size: 10))
        }
        .padding(.top, 1)
        .explain(PanelHints.memPools)
    }
}

private struct CoreStrip: View {
    @EnvironmentObject var settings: SettingsStore
    let loads: [Double]

    var body: some View {
        // While the open-tier baseline is still being established, the
        // coordinator publishes an empty `perCore` array. Show a row of
        // dim placeholder bars sized to the system's actual core count
        // so the strip occupies its real footprint immediately — no
        // layout shift when real data lands ~1 s later.
        if loads.isEmpty {
            let placeholderCount = ProcessInfo.processInfo.activeProcessorCount
            return AnyView(stripLayout(loads: Array(repeating: 0.0, count: placeholderCount),
                                       placeholder: true))
        }
        return AnyView(stripLayout(loads: loads, placeholder: false))
    }

    private func stripLayout(loads: [Double], placeholder: Bool) -> some View {
        // Balanced rows instead of a hardcoded 9-per-row: a 10-core Mac
        // gets 5+5, not 9+1, and core counts beyond 27 still lay out
        // (3 rows of however many fit) instead of being silently cut.
        let rowCount = loads.count <= 9 ? 1 : (loads.count <= 18 ? 2 : 3)
        let perRow = Int((Double(loads.count) / Double(rowCount)).rounded(.up))
        let display = loads
        let rows: [[Double]] = stride(from: 0, to: display.count, by: perRow).map {
            Array(display[$0..<min($0 + perRow, display.count)])
        }
        return VStack(spacing: 2) {
            ForEach(0..<rows.count, id: \.self) { i in
                HStack(spacing: 2) {
                    ForEach(0..<rows[i].count, id: \.self) { j in
                        UsageBar(load: rows[i][j], height: 8,
                                 warn: settings.severityThresholds.cpuWarn,
                                 critical: settings.severityThresholds.cpuCritical)
                            .opacity(placeholder ? 0.35 : 1)
                    }
                }
            }
        }
        .explain(PanelHints.coreStrip)
    }
}

private struct ThroughputCell: View {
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
    /// True while the per-process rates have no baseline, so an empty list is
    /// "not measured yet" rather than "no traffic".
    var consumersPending = false

    private var expanded: Bool { settings.expandedSections.contains(section) }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            SectionHeader(expanded: expanded,
                          onTap: { settings.toggleSection(section) }) {
                Text(label)
                    .font(DesignTokens.numericFont(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .explain(PanelHints.throughputHeader(open: expanded))
            HStack(spacing: DesignTokens.Space.s) {
                HStack(spacing: 2) {
                    Text("↓")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(arrowColor(base: .systemGreen, bps: inBps))
                    Text(inText).rollsOnChange(inText)
                        .font(DesignTokens.numericFont(size: 11))
                }
                HStack(spacing: 2) {
                    Text("↑")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(arrowColor(base: .systemRed, bps: outBps))
                    Text(outText).rollsOnChange(outText)
                        .font(DesignTokens.numericFont(size: 11))
                }
            }
            .explain(figuresHint)
            // Log-scaled activity sparkline (history is shape; the numbers
            // above carry the live colour). Fixed 0…1 — the buffer already
            // holds the log-normalized fraction.
            if settings.showSparklines {
                GraphView(buffer: history, height: 16, scaleMode: .fixed(0...1))
                    .explain(PanelHints.activityGraph(window: Int(settings.historyWindowSeconds)))
                    .accessibilityLabel(PanelHints.activityGraph(window: Int(settings.historyWindowSeconds)))
            }
            if expanded {
                VStack(alignment: .leading, spacing: 1) {
                    if topConsumers.isEmpty {
                        Text(consumersPending ? "measuring" : "no traffic")
                            .font(DesignTokens.numericFont(size: 9))
                            .foregroundStyle(.tertiary)
                    }
                    ForEach(Array(topConsumers.enumerated()), id: \.offset) { _, c in
                        HStack(spacing: 4) {
                            Text(c.name).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 2)
                            Text(formatBps(c.value, unit: settings.throughputUnit))
                                .foregroundStyle(.secondary)
                        }
                        .font(DesignTokens.numericFont(size: 9))
                    }
                }
                .padding(.top, 1)
                .padding(.bottom, DesignTokens.Space.s)
                .transition(.opacity)
                .explain(PanelHints.consumers)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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

/// The process list before its first reading: rows at the real height and the
/// real column positions, with a bar where each value will go.
///
/// A first reading takes about half a second, and a wait that short gets
/// nothing, so the rows fade in only if it runs past a second (a loaded Mac,
/// a wake from sleep). They pulse unless the Mac asks for reduced motion.
private struct ProcessSkeleton: View {
    @State private var shown = false
    @State private var dim = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 1) {
            ForEach(0..<10, id: \.self) { i in
                HStack(spacing: DesignTokens.Space.s) {
                    bar(width: 10)
                    bar(width: 14)
                    bar(width: CGFloat(70 + (i * 37) % 60))
                    Spacer(minLength: 0)
                    bar(width: 44)
                    bar(width: 52)
                    bar(width: 40)
                }
                .padding(.vertical, 2)
                .frame(height: 20)
            }
        }
        .padding(.trailing, 10)
        .frame(maxWidth: .infinity, minHeight: 200, alignment: .top)
        .opacity(shown ? (dim ? 0.45 : 1) : 0)
        .task {
            try? await Task.sleep(nanoseconds: PanelRootView.skeletonDelayNanos)
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.2)) { shown = true }
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { dim = true }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Reading processes")
    }

    private func bar(width: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 3)
            .fill(Color.primary.opacity(0.12))
            .frame(width: width, height: 8)
    }
}

private struct ProcessList: View {
    @EnvironmentObject var settings: SettingsStore
    let metric: Metric<[ProcSample]>
    let ranked: [ProcSample]
    /// Processes per row, keyed by root pid, when rows stand for trees.
    /// Empty in flat mode.
    var treeSize: [Int32: Int] = [:]
    let sortBy: PanelRootView.ProcSort
    @Binding var expandedPids: Set<Int32>
    @Binding var triedLookup: Set<Int32>
    @Binding var pidPath: [Int32: String]
    @Binding var pidIcon: [Int32: NSImage]
    @Binding var pidDisplayName: [Int32: String]
    /// The last list that had rows, shown dimmed while a fresh one is measured.
    @State private var lastRanked: [ProcSample] = []

    var body: some View {
        ScrollView {
            switch metric {
            case .measuring:
                // Reopening the panel re-baselines the process rates, which
                // takes about half a second. The last list stays, dimmed and
                // still usable, until the fresh one lands. With no list yet,
                // the height is held empty and rows are drawn only if the wait
                // outlasts a second.
                if lastRanked.isEmpty {
                    ProcessSkeleton()
                } else {
                    listView(lastRanked).padding(.trailing, 10)
                        .opacity(0.55)
                }
            case .unavailable:
                unavailableView
            case .ok:
                // Trailing gutter keeps the overlay scrollbar off the PID
                // column — an occluded pid is a mis-typed kill target.
                listView(ranked).padding(.trailing, 10)
            }
        }
        .onAppear { if !ranked.isEmpty { lastRanked = ranked } }
        .onChange(of: ranked) { rows in
            if !rows.isEmpty { lastRanked = rows }
        }
        // Flexible: the process list absorbs whatever height the user
        // drags the panel to (the fixed sections above it don't flex).
        .frame(minHeight: 140, maxHeight: .infinity)
    }

    private var unavailableView: some View {
        VStack {
            Spacer()
            Text("Process list unavailable")
                .font(DesignTokens.numericFont(size: 11))
                .foregroundStyle(.secondary)
            Spacer()
        }
        .frame(maxWidth: .infinity, minHeight: 200)
    }

    private func listView(_ rows: [ProcSample]) -> some View {
        LazyVStack(spacing: 1) {
            ForEach(rows, id: \.pid) { p in
                let expanded = expandedPids.contains(p.pid)
                VStack(spacing: 0) {
                    rowView(for: p)
                    if expanded {
                        ExpandedRow(pid: p.pid, path: pidPath[p.pid])
                            .transition(.opacity)
                    }
                }
                // Selected row + its detail panel read as ONE region: a
                // single rounded card tinted above the list, with a hair
                // outline. No internal divider — common region alone does
                // the grouping, which keeps the noise down.
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.primary.opacity(expanded ? 0.05 : 0))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(Color.primary.opacity(expanded ? 0.10 : 0), lineWidth: 0.5)
                )
            }
        }
        // A row that changes rank slides to its new place instead of
        // vanishing from one line and appearing on another.
        .animation(panelMotion, value: rows.map { $0.pid })
        .animation(panelMotion, value: expandedPids)
    }

    private func rowView(for p: ProcSample) -> some View {
        HStack(spacing: DesignTokens.Space.s) {
            // Disclosure caret rotates when expanded. The whole row is the
            // tap target — a tiny caret is too small a hit area.
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.tertiary)
                .rotationEffect(.degrees(expandedPids.contains(p.pid) ? 90 : 0))
                .frame(width: 10)
            // App icon if available; reserved width either way so rows
            // stay column-aligned. Deliberately blank for non-.app
            // processes — a sea of generic terminal icons would just
            // create visual noise.
            Group {
                if let icon = pidIcon[p.pid] {
                    Image(nsImage: icon).resizable().interpolation(.high)
                }
            }
            .frame(width: 14, height: 14)
            Text(displayName(for: p))
                .lineLimit(1)
                .truncationMode(.tail)
            // How many processes this row stands for. Without it a grouped
            // row is indistinguishable from a single process reporting a
            // surprising number.
            if let n = treeSize[p.pid], n > 1 {
                Text("\(n)")
                    .font(DesignTokens.numericFont(size: 9))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(Color.primary.opacity(0.10)))
                    .explain(PanelHints.groupBadge(n))
            }
            Spacer(minLength: 0)
            // Third column tracks the sort: %CPU normally, or the I/O
            // rate when ranked by disk/network — there's no width for a
            // fourth column at 360 pt, and the value you sorted by is the
            // one you want to read.
            // Row figures change in place. Rolling them was tried and cost a
            // blurred redraw of forty numbers per sweep; the four header
            // figures roll, and rows move only when their rank changes.
            Text(thirdColumnText(p))
                .frame(width: 60, alignment: .trailing)
                .foregroundStyle(sortBy != .mem ? .primary : .secondary)
                .explain(thirdColumnHint(p))
            Text(formatBytes(Double(p.memBytes)))
                .frame(width: 64, alignment: .trailing)
                .foregroundStyle(sortBy == .mem ? .primary : .secondary)
                .explain(PanelHints.memColumn)
            Text(String(p.pid))
                .frame(width: 52, alignment: .trailing)
                .foregroundStyle(.tertiary)
                .explain(PanelHints.pidColumn)
        }
        .font(DesignTokens.numericFont(size: 11))
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onTapGesture {
            if expandedPids.contains(p.pid) {
                expandedPids.remove(p.pid)
            } else {
                expandedPids.insert(p.pid)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(processRowLabel(for: p))
        .accessibilityHint("Double tap to expand")
        .explain(pidPath[p.pid] ?? displayName(for: p))
        .task(id: p.pid) {
            // Look up path + icon + display name once per pid. All cheap
            // (proc_pidpath is one syscall; NSWorkspace caches icons
            // internally), but we still avoid repeating them on every
            // render by stamping `triedLookup`.
            if !triedLookup.contains(p.pid) {
                triedLookup.insert(p.pid)
                let path = ProcessIntrospection.executablePath(for: p.pid)
                if let path {
                    pidPath[p.pid] = path
                    if let icon = ProcessIntrospection.appIcon(for: path) {
                        pidIcon[p.pid] = icon
                    }
                }
                pidDisplayName[p.pid] = Self.resolveDisplayName(
                    pid: p.pid, procName: p.name, path: path
                )
            }
        }
    }

    /// Third-column value text — whatever metric the list is sorted by.
    private func thirdColumnText(_ p: ProcSample) -> String {
        // A system process read through ps has no disk, network or power
        // reading. A dash says "not measured"; 0 would say "idle".
        if p.isRestricted, sortBy == .disk || sortBy == .net || sortBy == .pwr {
            return "—"
        }
        // Before the network monitor has a baseline every process reads zero,
        // which would say "idle" when it means "not measured yet".
        if sortBy == .net, !p.netMeasured { return "—" }
        switch sortBy {
        case .disk: return formatBps(p.diskBps, unit: settings.throughputUnit)
        case .net:  return formatBps(p.netBps, unit: settings.throughputUnit)
        case .pwr:  return PanelRootView.formatWatts(p.watts)
        default:    return String(format: "%.1f%%", p.cpu * 100)
        }
    }

    /// What the third column is, or why it shows a dash.
    private func thirdColumnHint(_ p: ProcSample) -> String {
        if p.isRestricted, sortBy == .disk || sortBy == .net || sortBy == .pwr {
            return PanelHints.restrictedColumn
        }
        if sortBy == .net, !p.netMeasured { return PanelHints.netPending }
        switch sortBy {
        case .disk: return PanelHints.diskColumn
        case .net:  return PanelHints.netColumn
        case .pwr:  return PanelHints.powerColumn
        default:    return PanelHints.cpuColumn
        }
    }

    /// Parse ">5", "<3:mem", ">2:disk", ">1:net", ">1:CPU" into a
    /// predicate, or nil when the needle isn't threshold-shaped. Units:
    /// cpu in percent, mem in MB resident, disk/net in MB/s.
    /// Case-insensitive metric names.
    static func thresholdFilter(_ raw: String) -> ((ProcSample) -> Bool)? {
        guard let op = raw.first, op == ">" || op == "<" else { return nil }
        let body = raw.dropFirst()
        let parts = body.split(separator: ":", maxSplits: 1)
        guard let first = parts.first,
              let value = Double(first.replacingOccurrences(of: "%", with: ""))
        else { return nil }
        let metric = parts.count > 1 ? parts[1].lowercased() : "cpu"
        switch metric {
        case "cpu":
            return { op == ">" ? $0.cpu * 100 >= value : $0.cpu * 100 <= value }
        case "mem":
            let bytes = value * 1_048_576
            return { op == ">" ? Double($0.memBytes) >= bytes : Double($0.memBytes) <= bytes }
        case "disk":
            let bps = value * 1_048_576
            return { op == ">" ? $0.diskBps >= bps : $0.diskBps <= bps }
        case "net":
            let bps = value * 1_048_576
            return { op == ">" ? $0.netBps >= bps : $0.netBps <= bps }
        case "pwr":
            return { op == ">" ? $0.watts >= value : $0.watts <= value }
        default:
            return nil
        }
    }

    /// Resolved name from the per-pid cache, else the kernel's
    /// `proc_name` (clipped at ~32 bytes). The cache fills lazily after
    /// a row's first render, so a name can sharpen one tick after
    /// appearing — acceptable.
    private func displayName(for p: ProcSample) -> String {
        if let resolved = pidDisplayName[p.pid] { return resolved }
        return p.name.isEmpty ? "[pid \(p.pid)]" : p.name
    }

    /// Best human name for a process, in preference order: the app's
    /// localized name (covers every NSRunningApplication, including
    /// helpers), then the executable basename — UNLESS that basename is
    /// a bare version string ("2.1.162"), the artifact of binaries that
    /// live inside versioned framework directories, in which case walk
    /// up the path past structural segments to the first meaningful one.
    /// `proc_name` is the floor when there's no path at all.
    static func resolveDisplayName(pid: Int32, procName: String, path: String?) -> String {
        if let app = NSRunningApplication(processIdentifier: pid),
           let localized = app.localizedName, !localized.isEmpty {
            return localized
        }
        let fallback = procName.isEmpty ? "[pid \(pid)]" : procName
        guard let path else { return fallback }
        let base = (path as NSString).lastPathComponent
        if !base.isEmpty && !isVersionLike(base) { return base }

        // Lowercased set + lowercased lookup: directory conventions vary
        // ("Versions" in frameworks, "versions" in nvm/asdf trees).
        let structural: Set<String> = [
            "macos", "contents", "versions", "frameworks", "helpers",
            "resources", "current", "a", "bin", "sbin", "libexec", "usr",
            "lib", "install", "installs", "dist", "build", "release",
        ]
        for component in path.split(separator: "/").reversed().dropFirst() {
            let s = String(component)
            if structural.contains(s.lowercased()) || isVersionLike(s) { continue }
            return s
                .replacingOccurrences(of: ".app", with: "")
                .replacingOccurrences(of: ".framework", with: "")
                .replacingOccurrences(of: ".xpc", with: "")
        }
        return fallback
    }

    /// "2.1.162", "14", "1.0", "v22.1.0" — digits and dots, optional
    /// leading "v".
    private static func isVersionLike(_ s: String) -> Bool {
        var body = Substring(s)
        if body.first == "v" || body.first == "V" { body = body.dropFirst() }
        return !body.isEmpty && body.allSatisfy { $0.isNumber || $0 == "." }
    }

    private func processRowLabel(for p: ProcSample) -> String {
        let name = displayName(for: p)
        let cpu  = String(format: "%.1f", p.cpu * 100)
        let mem  = formatBytes(Double(p.memBytes))
        return "\(name), \(cpu) percent CPU, \(mem), PID \(p.pid)"
    }
}

/// Detail row shown beneath an expanded process. Path is supplied by the
/// parent list (which caches it shared with the row's icon), so this view
/// holds no per-process state of its own.
private struct ExpandedRow: View {
    @EnvironmentObject var settings: SettingsStore
    let pid: Int32
    let path: String?

    /// Which signal the user is one click away from sending; nil when no
    /// confirm is pending. Two-step inline confirm instead of a modal —
    /// a modal on a nonactivating panel is awkward, and the morphing
    /// button keeps the destructive action under the same cursor.
    @State private var confirmingSignal: Int32?
    /// One-line outcome of the last signal attempt ("asked to quit",
    /// "no permission — command copied", …).
    @State private var killFeedback: String?

    /// One-shot process biography (owner, threads, uptime, parent),
    /// fetched when the row expands — never on the sampling tick.
    @State private var details: ProcessIntrospection.Details?

    /// Indent aligns the row's content with the parent's name column —
    /// 10pt chevron + the standard inter-cell gap.
    private var leadingIndent: CGFloat { 10 + DesignTokens.Space.s }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // Kill feedback temporarily replaces the path line rather
            // than appending below it: the path is the least useful info
            // in the seconds after a kill attempt, and swapping in place
            // keeps the row height stable (no layout jump under the
            // cursor). Reverts automatically; a successful kill usually
            // removes the whole row first anyway.
            HStack(spacing: 4) {
                if let feedback = killFeedback {
                    Image(systemName: "info.circle")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    Text(feedback)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .font(DesignTokens.numericFont(size: 10))
                        .foregroundStyle(.secondary)
                        .explain(feedback)
                } else {
                    Image(systemName: "folder")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                    pathText
                }
            }
            HStack(spacing: 6) {
                // Pin/unpin: keep this process at the top of the list
                // regardless of its rank ("watch this one").
                let pinned = settings.pinnedPids.contains(pid)
                iconButton(pinned ? "pin.fill" : "pin",
                           tint: pinned ? .accentColor : .secondary,
                           help: pinned ? PanelHints.unpinRow : PanelHints.pinRow) {
                    settings.togglePin(pid)
                }
                // Icon-only, semantically tinted — the colour and glyph
                // carry the meaning, the footer status line carries the
                // words on hover (same idiom as the rest of the panel).
                // Focus only for `.regular` apps. A bare `!= nil` check is
                // NOT enough: NSRunningApplication is non-nil for faceless
                // `.accessory`/`.prohibited` agents too, and `.activate` on
                // a non-activatable agent can block the main thread — the
                // FB-1 freeze (UniversalControl). Same `.regular` gate the
                // kill path uses for `terminate()`.
                if NSRunningApplication(processIdentifier: pid)?.activationPolicy == .regular {
                    iconButton("arrow.up.forward.app", tint: .accentColor,
                               help: PanelHints.bringToFront) {
                        NSRunningApplication(processIdentifier: pid)?
                            .activate(options: [.activateAllWindows])
                    }
                }
                // Two-step kill: first click arms (glyph fills + reddens),
                // second within 3 s sends. EPERM falls back to copying the
                // shell command. Fixed frames so arming never shifts a
                // neighbour under the cursor.
                killIconButton(sig: SIGTERM, armed: "stop.circle", fired: "stop.circle.fill",
                               tint: .orange, help: PanelHints.terminate,
                               confirmHelp: PanelHints.terminateArmed)
                killIconButton(sig: SIGKILL, armed: "bolt.circle", fired: "bolt.circle.fill",
                               tint: .red, help: PanelHints.forceQuit,
                               confirmHelp: PanelHints.forceQuitArmed)
                if let p = path {
                    iconButton("doc.on.doc", tint: .secondary, help: PanelHints.copyPath) {
                        let pb = NSPasteboard.general
                        pb.clearContents(); pb.setString(p, forType: .string)
                    }
                    iconButton("magnifyingglass", tint: .secondary, help: PanelHints.reveal) {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)])
                    }
                }
                Spacer()
            }
            // Detail lines, each anchored by a leading glyph so the eye
            // chunks them by kind (gestalt: a consistent leading edge of
            // similar marks reads as a scannable column). Distinct gray
            // levels separate the three kinds without adding colour noise.
            if let d = details {
                detailLine("person", identityLine(d), tint: .secondary)
                if let activity = activityLine(d) {
                    detailLine("gauge.medium", activity, tint: .secondary)
                }
            }
        }
        .padding(.leading, leadingIndent)
        .padding(.vertical, 6)
        .padding(.trailing, DesignTokens.Space.s)
        .task(id: pid) {
            details = ProcessIntrospection.details(for: pid)
        }
    }

    /// One info line: a dim leading glyph + text. The glyph gives the
    /// line a recognisable "kind" marker at a fixed left edge.
    private func detailLine(_ icon: String, _ text: String, tint: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
                .frame(width: 11)
            Text(text)
                .lineLimit(1)
                .truncationMode(.middle)
                .font(DesignTokens.numericFont(size: 10))
                .foregroundStyle(tint)
        }
        // The line truncates, so the hint holds all of it.
        .explain(text)
    }

    /// Square icon action button: tinted glyph, faint same-tint chip,
    /// words deferred to the hover status line. No persistent text.
    private func iconButton(_ icon: String, tint: Color, help: String,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 22, height: 20)
                .background(RoundedRectangle(cornerRadius: 4).fill(tint.opacity(0.12)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(help)
        .explain(help)
    }

    /// Kill variant with the two-step arm/fire interaction folded into
    /// the glyph: idle shows the outline icon, armed shows the filled
    /// icon on a stronger chip. Same fixed frame in both states.
    private func killIconButton(sig: Int32, armed: String, fired: String,
                                tint: Color, help: String, confirmHelp: String) -> some View {
        let confirming = confirmingSignal == sig
        return Button(action: {
            if confirming { confirmingSignal = nil; performKill(sig) }
            else {
                confirmingSignal = sig; killFeedback = nil
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    if confirmingSignal == sig { confirmingSignal = nil }
                }
            }
        }) {
            Image(systemName: confirming ? fired : armed)
                .font(.system(size: 12, weight: confirming ? .bold : .medium))
                .foregroundStyle(confirming ? .white : tint)
                .frame(width: 22, height: 20)
                .background(RoundedRectangle(cornerRadius: 4)
                    .fill(confirming ? tint.opacity(0.85) : tint.opacity(0.12)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(confirming ? confirmHelp : help)
        .explain(confirming ? confirmHelp : help)
    }

    /// Path rendered as two segments: directory (head-truncated) + basename
    /// (always visible). Lets the user see the binary name at the right
    /// even when the folder context elides.
    @ViewBuilder
    private var pathText: some View {
        let font = DesignTokens.numericFont(size: 10)
        if let path {
            let url = URL(fileURLWithPath: path)
            let basename = url.lastPathComponent
            let dirname = url.deletingLastPathComponent().path
            HStack(spacing: 0) {
                Text(dirname + "/")
                    .lineLimit(1)
                    .truncationMode(.head)
                    .font(font)
                    .foregroundStyle(.tertiary)
                Text(basename)
                    .font(font)
                    .foregroundStyle(.secondary)
            }
            .textSelection(.enabled)
            // The directory truncates from the left, so the hint holds all of it.
            .explain(path)
        } else {
            Text("(path unavailable: process may have exited or read denied)")
                .lineLimit(1)
                .font(font)
                .foregroundStyle(.secondary)
        }
    }

    /// The kill path never does blocking IPC on the main thread —
    /// `kill(2)` is a plain syscall, and `NSRunningApplication.terminate()`
    /// is used ONLY for `.regular` apps (the polite quit-AppleEvent path);
    /// faceless system agents get the raw signal. That restriction is the
    /// FB-1 lesson: AppKit process IPC against non-activatable agents can
    /// hang the main thread, and a frozen widget is worse than a blunt
    /// signal.
    private func performKill(_ sig: Int32) {
        // Pid-reuse guard: if the executable path changed since this row
        // was expanded, the pid was recycled — never signal a stranger.
        // Only enforceable when BOTH paths resolve; a process whose path
        // was unreadable at expand time gets no protection beyond the 3 s
        // confirm window (pids ascend, so reuse inside it is negligible).
        if let cached = path,
           let current = ProcessIntrospection.executablePath(for: pid),
           current != cached {
            killFeedback = "process changed, nothing sent"
            scheduleFeedbackRevert()
            return
        }
        if sig == SIGTERM,
           let app = NSRunningApplication(processIdentifier: pid),
           app.activationPolicy == .regular {
            _ = app.terminate()
            killFeedback = "asked to quit"
            scheduleFeedbackRevert()
            return
        }
        if kill(pid, sig) == 0 {
            killFeedback = sig == SIGKILL ? "killed" : "terminated"
        } else if errno == EPERM {
            let cmd = "kill \(sig == SIGKILL ? "-9" : "-TERM") \(pid)"
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(cmd, forType: .string)
            killFeedback = "no permission, `\(cmd)` copied for sudo"
        } else {
            killFeedback = "already gone"
        }
        scheduleFeedbackRevert()
    }

    /// "alcatraz · 14 threads · up 2h 13m · parent launchd (1)" —
    /// whatever fields resolved; missing ones are simply omitted.
    private func identityLine(_ d: ProcessIntrospection.Details) -> String {
        var parts: [String] = []
        if let u = d.userName { parts.append(u) }
        if let t = d.threadCount { parts.append("\(t) thread\(t == 1 ? "" : "s")") }
        if let s = d.startDate { parts.append("up \(Self.uptimeText(since: s))") }
        if let pp = d.parentPid {
            parts.append("parent \(d.parentName.map { "\($0) (\(pp))" } ?? "pid \(pp)")")
        }
        return parts.joined(separator: " · ")
    }

    /// "cpu 37m total · disk ↓1.2 GB ↑300 MB" — lifetime burn rates that
    /// tell a runaway from a long-lived steady worker. Nil when rusage
    /// was denied (other-user processes).
    private func activityLine(_ d: ProcessIntrospection.Details) -> String? {
        var parts: [String] = []
        if let c = d.cpuTime, c >= 1 {
            parts.append("cpu \(Self.cpuTimeText(c)) total")
        }
        if let r = d.diskBytesRead, let w = d.diskBytesWritten, r + w > 0 {
            parts.append("disk ↓\(formatBytes(Double(r))) ↑\(formatBytes(Double(w)))")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private static func cpuTimeText(_ secs: TimeInterval) -> String {
        let s = Int(secs)
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m \(s % 60)s" }
        return "\(s / 3600)h \((s % 3600) / 60)m"
    }

    private static func uptimeText(since start: Date) -> String {
        let secs = max(0, Int(Date().timeIntervalSince(start)))
        if secs < 60 { return "\(secs)s" }
        if secs < 3600 { return "\(secs / 60)m" }
        if secs < 86_400 { return "\(secs / 3600)h \((secs % 3600) / 60)m" }
        return "\(secs / 86_400)d \((secs % 86_400) / 3600)h"
    }

    /// The feedback line borrows the path line's slot — give the slot
    /// back after a few seconds.
    private func scheduleFeedbackRevert() {
        let shown = killFeedback
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if killFeedback == shown { killFeedback = nil }
        }
    }

}

// MARK: - Process metrics

/// This process's physical memory footprint in bytes — the number Activity
/// Monitor shows in its "Memory" column (`ri_phys_footprint`), not resident
/// size. Always readable for our own PID (no privilege needed). Returns 0 if
/// the syscall fails, so callers can fall back to RSS. Internal so the
/// self-test can exercise it.
func currentProcessFootprintBytes() -> UInt64 {
    var usage = rusage_info_current()
    let ok = withUnsafeMutablePointer(to: &usage) { ptr -> Bool in
        ptr.withMemoryRebound(to: (rusage_info_t?).self, capacity: 1) { reb in
            proc_pid_rusage(getpid(), RUSAGE_INFO_CURRENT, reb) == 0
        }
    }
    return ok ? usage.ri_phys_footprint : 0
}

// MARK: - Formatting helpers

// Width-stable throughput text: the glyph's 5-char value grammar plus
// "/s", so panel numbers stop jittering sideways every tick. The one
// divergence: the glyph renders zero as blank (its arrow opacity speaks
// for it); the panel has no second channel, so zero shows explicitly.
private func formatBps(_ bps: Double, unit: ThroughputUnit) -> String {
    if bps < 0  { return "—" }
    if bps < 50 { return "  0K\(unit.letter)/s" }
    return GlyphRenderer.formatBps(bps, unit: unit) + "/s"
}

private func formatBytes(_ bytes: Double) -> String {
    if bytes >= 1_073_741_824 { return String(format: "%.2f GB", bytes / 1_073_741_824) }
    if bytes >= 1_048_576     { return String(format: "%.0f MB", bytes / 1_048_576) }
    if bytes >= 1_024         { return String(format: "%.0f KB", bytes / 1_024) }
    return String(format: "%.0f B", bytes)
}

// MARK: - Vibrant background

private struct VisualEffectBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .menu
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
