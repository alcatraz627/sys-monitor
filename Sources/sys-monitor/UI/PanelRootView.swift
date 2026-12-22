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
        // New words for an element already pointed at keep its place, so an
        // outer one that updates does not cover the inner one.
        if let i = active.firstIndex(where: { $0.id == id }) { active[i].text = text }
        else { active.append((id, text)) }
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
            .frame(height: 13.pt)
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

    /// Why the word at the top is what it is.
    static func verdict(_ headline: String) -> String {
        switch headline {
        case "Calm":            return "Nothing is waiting for the CPU or for memory"
        case "Working":         return "Working hard and keeping up"
        case "Busy":            return "Work is starting to queue for the CPU"
        case "Overloaded":      return "Far more work is waiting than the cores can take"
        case "Short on memory": return "macOS is moving memory around to make room"
        case "Slowed by heat":  return "macOS is slowing the Mac to cool it"
        default:                return "Reading the Mac for the first time"
        }
    }
    static let headlines = ["Calm", "Working", "Busy", "Overloaded", "Short on memory", "Slowed by heat", "Reading"]

    static func core(_ i: Int, kind: String?, load: Double) -> String {
        "Core \(i + 1)" + (kind.map { ", \($0)" } ?? "") + ": \(Int((load * 100).rounded()))%"
    }

    /// What one band of the memory bar is, for someone who has not met the word.
    static func band(_ name: String) -> String {
        switch name {
        case "app":        return "App: what open apps are using themselves"
        case "wired":      return "Wired: held by macOS, cannot be moved"
        case "compressed": return "Compressed: squeezed to make room"
        case "cached":     return "Cached: recent files, given up when room is needed"
        default:           return "Free: not used for anything yet"
        }
    }

    static func leftHeader(open: Bool) -> String {
        open ? "Hide what closed sessions left running" : "Show what closed sessions left running"
    }
    static let keepLeftover = "Keep it, and stop listing it here"
    static let quitLeftover = "Ask it to quit, with everything it started"
    static let quitLeftoverArmed = "Press again to ask it to quit"

    static func cpuHeader(open: Bool) -> String { open ? "Hide per-core history" : "Show per-core history" }
    static let cpuValue = "Overall CPU load across all cores"
    static let cpuQueueing = "Orange or red: processes are queueing for a core"
    static func cpuGraph(window: Int) -> String { "CPU, last \(window) s, scale 0 to 100%" }
    static let coreStrip = "Load on each core"
    static let heatmap = "Load per core over time, grouped by core type"
    static func dayHeader(open: Bool) -> String { open ? "Hide the day" : "Show the day and who used it" }
    static let groupByApp = "Add up by app"
    static let groupByProject = "Add up by project, whatever tool runs in it"
    static let safeguard = "What the safeguard is watching, and what it stopped"
    static let pause = "Pause it: no CPU, but it keeps its memory"
    static let pauseArmed = "Press again to pause it and what it started"
    static let resume = "Resume it"
    static let resumeAll = "Resume everything that is paused"
    static let tellMe = "Tell me when it passes a memory limit"
    static let tellMeOff = "Stop telling me about it"
    static let portColumn = "The port it listens on"
    static let listProcesses = "List every process"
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
    static let interfaces = "Each connection; VPN traffic is inside the others"

    static let power = "Power draw of CPU, GPU and Neural Engine"
    static let measureAgain = "Measure the folders again"
    static let powerWaiting = "Power reading not ready"
    static let powerApps = "What the processes drew; this Mac gives no CPU total"

    static let sortPicker = "Sort the list by this metric"
    static let filterField = "A name, a port like :3000, or a limit like >5:cpu"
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
    static func groupBadge(_ n: Int) -> String { "\(n) processes added up in this row" }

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
    static let copySnapshot = "Copy a diagnosis: what is wrong, and what is behind it"
    static let openActivityMonitor = "Open Activity Monitor"
    static let quit = "Quit sys-monitor"
    static let grip = "Drag to change the panel height"
    static func load(cores: Int) -> String { "Load over 1, 5 and 15 minutes (\(cores) cores), and uptime" }
    static func storage(used: String, total: String) -> String { "\(used) used of \(total) on the boot volume" }

    /// Every fixed phrase, for the self-test that holds them to the shape.
    static func all() -> [String] {
        [dayHeader(open: true), dayHeader(open: false), groupByApp, listProcesses, groupByProject, safeguard,
         pause, pauseArmed, resume, resumeAll, tellMe, tellMeOff, portColumn,
         cpuHeader(open: true), cpuHeader(open: false), cpuValue, cpuQueueing,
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
         load(cores: 24), storage(used: "994.00 GB", total: "994.00 GB"),
         leftHeader(open: true), leftHeader(open: false), keepLeftover, quitLeftover, quitLeftoverArmed,
         core(23, kind: "Performance", load: 1)]
            + headlines.map(verdict) + ["app", "wired", "compressed", "cached", "free"].map(band)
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

    /// Pids of process rows the user has clicked to expand for detail
    /// (executable path + copy-kill buttons).
    @State private var expandedPids: Set<Int32> = []

    /// Filters and ranks the list once per reading.
    @State private var rowMaker = ProcessRows()

    /// Per-pid lookup caches hoisted to the panel root so they survive
    /// the panel close → reopen cycle (NSPanel has isReleasedWhenClosed
    /// = false) and so a single prune call can keep them bounded.
    @State private var triedLookup: Set<Int32> = []
    @State private var pidPath: [Int32: String] = [:]
    @State private var pidIcon: [Int32: NSImage] = [:]
    @ObservedObject var history = HistoryModel()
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

    /// The panel's one width, at the size in use.
    static var width: CGFloat { 360.pt }

    /// The moment pointed at, shared by the graphs. Held, not observed.
    @State private var cursor = GraphCursor()
    @StateObject private var leftovers = LeftoverModel()
    @StateObject private var ports = PortModel()
    @ObservedObject private var safeguard = SafeguardModel.shared
    @ObservedObject private var paused = PauseModel.shared
    @State private var diagnosis = DiagnosisState.idle
    var onShowSafeguard: (() -> Void)? = nil
    /// Rest the graphs' pointer here, for the render probe.
    var previewCursor: Double? = nil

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
    @State private var storageLit = false
    @FocusState private var searching: Bool
    @Environment(\.colorScheme) private var scheme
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
            // The wash over it keeps small dim text readable when what shows
            // through is a dark terminal or a bright page.
            VisualEffectBackground()
                .overlay(Color(nsColor: .windowBackgroundColor).opacity(scheme == .light ? 0.55 : 0.30))
                .overlay(alignment: .top) { if settings.verdictGlow { VerdictGlow(level: verdict.level) } }
                .clipShape(RoundedRectangle(cornerRadius: 10.pt))
        )
        .clipShape(RoundedRectangle(cornerRadius: 10.pt))
    }

    @ViewBuilder
    private func panelBody() -> some View {
        VStack(alignment: .leading, spacing: 0) {
            daySection
            pausedStrip
            divider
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
            leftoverSection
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
        .environment(\.graphCursor, cursor)
        .environment(\.looks, settings.looks)
        .onAppear {
            if let h = previewHint { hoverHelp.enter(UUID(), h) }
            if let c = previewCursor { cursor.point(at: c, from: UUID()) }
            look()
        }
        .onChange(of: store.snapshot.processGeneration) { _ in look() }
        .onChange(of: view) { v in if v == .safeguard { safeguard.ask() } }
        .padding(DesignTokens.Space.s)
        // Opening or closing a section moves everything below it, so the move
        // is animated for the eye to follow.
        .animation(Motion.slow, value: settings.expandedSections)
        // Every measurement changes with the size, so the views are made again.
        .id(settings.uiSize)
    }

    /// The slower questions, each asked at its own pace.
    private func look() {
        let all = store.snapshot.processes
        leftovers.look(at: all)
        ports.look(at: all)
        paused.check()
        safeguard.peek()
        if view == .safeguard { safeguard.ask() }
    }

    /// What the list shows. A Mac without the safeguard has no list for it.
    private var view: ListView {
        settings.listView == .safeguard && !Safeguard.exists ? .processes : settings.listView
    }

    // MARK: - Sections

    /// Says what is paused for as long as anything is.
    @ViewBuilder private var pausedStrip: some View {
        if !paused.items.isEmpty {
            HStack(spacing: 6.pt) {
                Image(systemName: "pause.circle.fill").font(.system(size: 12.pt)).foregroundStyle(.orange)
                Text(paused.items.count == 1 ? "\(paused.items[0].title) is paused" : "\(paused.items.count) paused")
                    .font(.system(size: 11.pt, weight: .medium)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                TextAction(paused.items.count == 1 ? "Resume" : "Resume all", "play.fill") { paused.resumeAll() }
                    .explain(PanelHints.resumeAll)
            }
            .padding(.horizontal, 7.pt).padding(.vertical, 4.pt)
            .background(RoundedRectangle(cornerRadius: 6.pt).fill(Color.orange.opacity(0.13)))
            .padding(.top, 4.pt)
            .transition(Motion.arrive)
        }
    }

    /// How the Mac is, in a word, with the day behind it.
    private var daySection: some View {
        let expanded = settings.expandedSections.contains(.day)
        return VStack(alignment: .leading, spacing: DesignTokens.Space.xs) {
            HStack(spacing: DesignTokens.Space.xs) {
                SectionHeader(expanded: expanded, onTap: { settings.toggleSection(.day) }) {
                    VerdictRow(verdict: verdict, heat: store.snapshot.heat, history: history, expanded: expanded)
                }
                .explain(PanelHints.dayHeader(open: expanded))
                .accessibilityElement(children: .combine)
                .accessibilityLabel("The Mac is \(verdict.headline)")
                pinButton
            }
            if expanded {
                DayDetail(history: history, byProject: view == .projects)
                    .padding(.bottom, DesignTokens.Space.s)
                    .transition(Motion.arrive)
            }
        }
        .animation(Motion.slow, value: store.snapshot.heat)
    }

    private var verdict: Verdict {
        var load: Double?
        if case .ok(let c) = store.snapshot.cpu { load = c.overall }
        return Verdict.make(cpu: cpuSeverity, memory: memSeverity, utilisation: load,
                            users: store.snapshot.apps, heat: store.snapshot.heat)
    }

    private var pinButton: some View {
        Button(action: { panelState.isPinned.toggle() }) {
            Image(systemName: panelState.isPinned ? "pin.fill" : "pin")
                .font(.system(size: 11.pt, weight: .medium))
                .foregroundStyle(panelState.isPinned ? Color.accentColor : Color.secondary)
                .rotationEffect(.degrees(45))
                .frame(width: 22.pt, height: 20.pt)
                .background(RoundedRectangle(cornerRadius: 4.pt)
                    .fill(Color.accentColor.opacity(panelState.isPinned ? 0.15 : 0)))
        }
        .buttonStyle(.plain)
        // First in the panel, so it would open wearing a focus ring.
        .focusable(false)
        .accessibilityLabel(panelState.isPinned ? "Unpin the panel" : "Pin the panel open")
        .explain(panelState.isPinned ? PanelHints.unpin : PanelHints.pin)
    }

    private var cpuSection: some View {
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

    private var memorySection: some View {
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
                .frame(height: 12.pt)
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

    /// The two busiest apps, helpers and scripts included, skipping anything
    /// under 5% of a core so a quiet Mac names nobody.
    private var cpuCulprits: [String] {
        store.snapshot.apps.filter { $0.cores >= 0.05 }.prefix(2)
            .map { "\($0.name) \(Int(($0.cores * 100).rounded()))%" }
    }

    /// The two apps holding the most memory. A browser's is spread over dozens
    /// of helpers and no single one of them looks large.
    private var memCulprits: [String] {
        store.snapshot.apps.sorted { $0.bytes > $1.bytes }.prefix(2)
            .map { "\($0.name) \(formatBytes(Double($0.bytes)))" }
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
                    if let w = p.cpuWatts { powerCell("cpu", w) }
                    else if let w = p.appWatts {
                        powerCell("apps", w).explain(PanelHints.powerApps)
                    }
                    powerCell("gpu", p.gpuWatts)
                    if p.aneWatts >= 0.01 { powerCell("ane", p.aneWatts) }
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
            HStack(spacing: 4.pt) {
                Image(systemName: Self.batteryGlyph(b))
                    .font(.system(size: 12.pt))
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
        return b.severity == .normal ? .secondary : DesignTokens.severityColor(b.severity)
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

    private func powerCell(_ label: String, _ watts: Double) -> some View {
        HStack(spacing: 3.pt) {
            Text(label).foregroundStyle(.tertiary)
            Text(String(format: "%.2f W", watts)).foregroundStyle(.secondary)
        }
        .font(DesignTokens.numericFont(size: 11))
        .explain(PanelHints.power)
    }

    /// A dim line saying the list is a slice: the first N of M that match.
    @ViewBuilder
    private func coverageRow(_ list: ProcessRows.Answer) -> some View {
        if settings.showCoverageRow, case let (shown, total) = (list.rows.count, list.matching), total > shown {
            HStack(spacing: DesignTokens.Space.s) {
                Image(systemName: "ellipsis")
                    .font(.system(size: 9.pt))
                    .foregroundStyle(.quaternary)
                    .frame(width: 10.pt)
                Text(panelState.search.isEmpty
                     ? "top \(shown) of \(total) visible"
                     : "\(shown) of \(total) matching")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(DesignTokens.numericFont(size: 10))
            .foregroundStyle(.tertiary)
            .padding(.top, 2.pt)
            .overlay(alignment: .top) {
                Rectangle().fill(Color.secondary.opacity(0.15)).frame(height: 0.5)
            }
            .explain(PanelHints.coverage)
        }
    }

    private var rowRequest: ProcessRows.Request {
        .init(generation: store.snapshot.processGeneration, sort: sortBy, search: panelState.search,
              view: view, ports: ports.byPid, pins: settings.pinnedPids, limit: settings.processCount,
              held: hoverFrozenPids)
    }

    private var processSection: some View {
        let list = rowMaker.answer(rowRequest, from: store.snapshot.processes)
        return VStack(alignment: .leading, spacing: DesignTokens.Space.xs) {
            TintTabs(tabs: viewTabs, selection: Binding(get: { view }, set: { settings.listView = $0 }), fills: true)
            // One gives way to the other in the same place.
            ZStack(alignment: .top) {
            if view == .safeguard {
                SafeguardView(model: safeguard) { (onShowSafeguard ?? onShowSettings)() }
                    .transition(Motion.swap)
            } else {
            VStack(alignment: .leading, spacing: DesignTokens.Space.xs) {
            searchField
            // Each tab carries its own metric's level, so the row is a small
            // reading of the Mac as well as a way to sort.
            TintTabs(tabs: availableSorts.map { s in
                .init(id: s, label: s.segmentLabel, symbol: s.symbol, tint: ProcessList.tint(s),
                      level: level(of: s), hint: sortHint(s))
            }, selection: Binding(get: { sortBy }, set: { setSortBy($0) }), fills: true)
            ProcessList(
                metric: store.snapshot.processes,
                list: list,
                sortBy: sortBy,
                expandedPids: $expandedPids,
                triedLookup: $triedLookup,
                pidPath: $pidPath,
                pidIcon: $pidIcon,
                ports: ports
            )
            .onHover { hovering in
                if hovering {
                    // Never freeze an EMPTY order. The panel opens under
                    // the cursor, so hover usually begins while processes
                    // are still measuring — freezing [] would pin the
                    // list empty for the whole hover. Stay live until
                    // there's a real order to freeze; the cost is one
                    // unfrozen reorder under the cursor when data lands.
                    let pids = list.rows.map(\.pid)
                    hoverFrozenPids = pids.isEmpty ? nil : pids
                } else {
                    hoverFrozenPids = nil
                }
            }
            coverageRow(list)
            }
            .transition(Motion.swap)
            }
            }
            .animation(Motion.slow, value: view == .safeguard)
        }
        // The marker sits at the foot of the section, over the empty end of the
        // coverage line, so it never covers a row and the filter box in the
        // header keeps its width.
        .overlay(alignment: .bottomTrailing) {
            if slowRefresh, view != .safeguard {
                HStack(spacing: 4.pt) {
                    ProgressView().controlSize(.mini).frame(width: 12.pt, height: 12.pt)
                    Text("Reading")
                        .font(DesignTokens.numericFont(size: 10))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 6.pt)
                .padding(.vertical, 2.pt)
                .background(Capsule().fill(Color.primary.opacity(0.10)))
                .padding(.trailing, 4.pt)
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
        .onChange(of: store.snapshot.processGeneration) { _ in
            if case .ok(let all) = store.snapshot.processes { prunePerPidState(livePids: Set(all.map(\.pid))) }
        }
        .onChange(of: panelState.search) { _ in
            // Filter changes should be reflected immediately even if the
            // pointer is over the list — otherwise the user types into the
            // search box and nothing happens until they move away.
            hoverFrozenPids = nil
        }
        .onChange(of: sortBy) { _ in hoverFrozenPids = nil }
        .onChange(of: view) { _ in hoverFrozenPids = nil }
    }

    private var viewTabs: [TintTab<ListView>] {
        let tint = ProcessList.tint(sortBy)
        var tabs: [TintTab<ListView>] = [
            .init(id: .processes, label: "Processes", symbol: ListView.processes.symbol, tint: tint, hint: PanelHints.listProcesses),
            .init(id: .apps, label: "Apps", symbol: ListView.apps.symbol, tint: tint, hint: PanelHints.groupByApp),
            .init(id: .projects, label: "Projects", symbol: ListView.projects.symbol, tint: tint, hint: PanelHints.groupByProject),
        ]
        if Safeguard.exists {
            // It lights up by itself only when something is about to be stopped.
            let soon = safeguard.pending.first
            tabs.append(.init(id: .safeguard, label: "Safeguard", symbol: soon == nil ? "shield.lefthalf.filled" : "exclamationmark.shield.fill",
                              tint: soon == nil ? .green : .red, alarm: soon != nil,
                              hint: soon.map { "\($0.event.name) is about to be stopped" } ?? PanelHints.safeguard))
        }
        return tabs
    }

    private var processesMeasuring: Bool {
        if case .measuring = store.snapshot.processes { return true }
        return false
    }

    private var searchField: some View {
        HStack(spacing: 4.pt) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 10.pt))
                .foregroundStyle(.tertiary)
            TextField("Name, :port or >5:cpu", text: $panelState.search)
                .textFieldStyle(.plain)
                .font(DesignTokens.numericFont(size: 11))
                .focused($searching)
                .onChange(of: panelState.findRequests) { _ in searching = true }
                .explain(PanelHints.filterField)
                .accessibilityLabel("Filter processes")
            if !panelState.search.isEmpty {
                Button(action: { panelState.search = "" }) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 10.pt))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(PanelHints.clearFilter)
                .explain(PanelHints.clearFilter)
            }
        }
        .padding(.horizontal, 7.pt)
        .frame(height: 22.pt)
        .background(RoundedRectangle(cornerRadius: 7.pt, style: .continuous).fill(Color.primary.opacity(0.07)))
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
    }

    /// What the hint line says when the pointer is over nothing: how live the
    /// panel is, which is the one thing worth knowing at a glance.
    private var restingHint: String {
        let v = settings.openCadenceSeconds
        let every = v == v.rounded() ? "\(Int(v)) s" : String(format: "%.1f s", v)
        return "Live, updating every \(every)"
    }

    private var leftBehind: [Leftover] {
        leftovers.found.filter { !settings.keptLeftovers.contains($0.key) }
    }

    /// What closed sessions left running. Absent when there is nothing.
    @ViewBuilder
    private var leftoverSection: some View {
        let list = leftBehind
        if !list.isEmpty {
            let expanded = settings.expandedSections.contains(.leftovers)
            VStack(alignment: .leading, spacing: DesignTokens.Space.xs) {
                divider
                SectionHeader(expanded: expanded, onTap: { settings.toggleSection(.leftovers) }) {
                    SectionName("LEFT BEHIND", "moon.zzz", .secondary)
                    Spacer()
                    Text("\(list.count) \u{00B7} \(formatBytes(Double(list.reduce(0) { $0 &+ $1.bytes })))")
                        .font(DesignTokens.numericFont(size: 11))
                }
                .frame(height: 16.pt)
                .explain(PanelHints.leftHeader(open: expanded))
                if expanded {
                    VStack(spacing: 1.pt) {
                        ForEach(list.prefix(6)) { l in
                            LeftoverRow(item: l, leaving: leftovers.leaving.contains(l.pid),
                                        keep: { settings.keptLeftovers.insert(l.key) },
                                        quit: { leftovers.quit(l) })
                        }
                        if list.count > 6 {
                            Text("\(list.count - 6) smaller")
                                .font(DesignTokens.numericFont(size: 10)).foregroundStyle(.tertiary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .transition(Motion.arrive)
                }
            }
            .transition(Motion.arrive)
            .animation(Motion.slow, value: list.map(\.pid))
        }
    }

    /// Boot-volume capacity (distinct from the DISK throughput row above,
    /// which is read/write *rate*). The bar fills and colours with how full
    /// the disk is, so a nearly-full disk reads red.
    @ViewBuilder
    private var storageRow: some View {
        if let d = store.snapshot.diskSpace {
            let used = d.totalBytes >= d.freeBytes ? d.totalBytes - d.freeBytes : 0
            let frac = d.totalBytes > 0 ? Double(used) / Double(d.totalBytes) : 0
            let room = d.severity
            let expanded = settings.expandedSections.contains(.storage)
            VStack(alignment: .leading, spacing: DesignTokens.Space.xs) {
                SectionHeader(expanded: expanded,
                              onTap: { settings.toggleSection(.storage) }) {
                    SectionName("STORAGE", "cylinder.split.1x2", DesignTokens.diskTint)
                    UsageBar(load: frac, height: storageLit ? 9 : 6, color: room == .normal ? DesignTokens.diskTint : DesignTokens.severityColor(room))
                    Spacer()
                    Text(storageLit ? "\(Int((frac * 100).rounded()))% used" : "\(formatDisk(d.freeBytes)) free")
                        .font(DesignTokens.numericFont(size: 10))
                        .foregroundStyle(room == .normal ? Color.secondary : DesignTokens.severityColor(room))
                }
                .frame(height: 16.pt)
                .onHover { storageLit = $0 }
                .animation(Motion.fast, value: storageLit)
                .explain(PanelHints.storage(used: formatDisk(used),
                                            total: formatDisk(d.totalBytes)))
                if expanded {
                    storageUsage
                        .padding(.bottom, DesignTokens.Space.s)
                        .transition(Motion.arrive)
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
        VStack(alignment: .leading, spacing: 1.pt) {
            let rows = Array(diskUsage.entries.prefix(6))
            ForEach(rows) { e in
                Button(action: {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: e.path)])
                }) {
                    HStack(spacing: 4.pt) {
                        Text("~/\(e.name)").lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 2.pt)
                        Text(formatDisk(e.bytes)).foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .explain("Show \(e.path) in Finder")
            }
            .opacity(diskUsage.refreshingOldList ? 0.55 : 1)
            if diskUsage.scanning && !diskUsage.refreshingOldList {
                ForEach(0..<max(0, 6 - rows.count), id: \.self) { i in
                    HStack(spacing: 4.pt) {
                        RoundedRectangle(cornerRadius: 3.pt).fill(Color.primary.opacity(0.10))
                            .frame(width: (60 + (i * 29) % 70).pt, height: 8.pt)
                        Spacer(minLength: 2.pt)
                        RoundedRectangle(cornerRadius: 3.pt).fill(Color.primary.opacity(0.10))
                            .frame(width: 44.pt, height: 8.pt)
                    }
                    .frame(height: 13.pt)
                    .accessibilityHidden(true)
                }
            }
            HStack(alignment: .top, spacing: 5.pt) {
                if diskUsage.scanning {
                    ProgressView().controlSize(.mini)
                        .frame(width: 12.pt, height: 12.pt)
                        .accessibilityLabel("Reading folders")
                }
                // Past ten seconds the wait is named, so nobody wonders whether
                // it has stopped. A full home folder took 2 minutes here.
                VStack(alignment: .leading, spacing: 1.pt) {
                    Text(storageScanStatus)
                    if let detail = storageScanDetail { Text(detail) }
                }
                .lineLimit(1)
                .truncationMode(.middle)
                if !diskUsage.scanning, let at = diskUsage.finishedAt {
                    Spacer(minLength: 4.pt)
                    Button(action: { diskUsage.scanIfStale(maxAge: 0) }) {
                        HStack(spacing: 3.pt) {
                            Text(at.timeIntervalSinceNow > -60 ? "now" : at.formatted(.relative(presentation: .numeric, unitsStyle: .narrow)))
                            Image(systemName: "arrow.clockwise")
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .explain(PanelHints.measureAgain)
                    .accessibilityLabel(PanelHints.measureAgain)
                }
            }
            .foregroundStyle(.tertiary)
            .padding(.top, 1.pt)
        }
        .font(DesignTokens.numericFont(size: 10))
        .animation(Motion.slow, value: diskUsage.entries)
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
            footerButton(diagnosis.symbol, tint: diagnosis == .copied ? .green : .secondary, help: diagnosis.says) {
                copyDiagnosis()
            }
            .disabled(diagnosis == .reading)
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
                .frame(width: 34.pt, height: 3.pt)
        }
        .frame(height: 12.pt)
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

    /// Copy what is wrong with the Mac and what is behind it, as text for a bug
    /// report, a colleague or an agent. The same text `--diagnose` prints.
    private func copyDiagnosis() {
        diagnosis = .reading
        Task { @MainActor in
            let text = await Task.detached(priority: .userInitiated) { Diagnosis.make()?.markdown }.value
            if let text {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
            diagnosis = text == nil ? .idle : .copied
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            diagnosis = .idle
        }
    }

    private enum DiagnosisState {
        case idle, reading, copied
        var symbol: String { self == .idle ? "doc.on.doc" : self == .reading ? "ellipsis" : "checkmark" }
        var says: String { self == .idle ? PanelHints.copySnapshot : self == .reading ? "Reading the Mac" : "Copied" }
    }

    /// The monitor's own footprint — how much CPU/memory sys-monitor itself
    /// is spending to watch everything else. It's the budget canary: a
    /// glanceable monitor that becomes a top consumer has failed its one
    /// promise, so its own cost should be visible, not hidden in Activity
    /// Monitor. Tints when the cost passes what an open panel should take
    /// (docs/11-perf-audit.md), counted in one core as the list counts it.
    ///
    /// Memory here is the physical footprint (what Activity Monitor's "Memory"
    /// column shows), not RSS — RSS counts shared framework pages and would
    /// over-report the canary's true cost ~2.5× (e.g. 146 MB RSS vs ~59 MB
    /// footprint). The process list shows the same quantity.
    @ViewBuilder
    private var selfCostReadout: some View {
        if let s = selfSample {
            let pct = s.cpu * 100
            let mem = currentProcessFootprintBytes()
            let memBytes = mem > 0 ? Double(mem) : Double(s.memBytes)
            Text(String(format: "self %.1f%% · %@", pct, formatBytes(memBytes)))
                .font(DesignTokens.numericFont(size: 10))
                .foregroundStyle(pct >= 25 ? DesignTokens.loadColor(pct >= 50 ? 1.0 : 0.7)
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
                .font(.system(size: 13.pt, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 26.pt, height: 22.pt)
                .background(RoundedRectangle(cornerRadius: 5.pt).fill(tint.opacity(0.10)))
        }
        .buttonStyle(PressStyle())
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

    private func memReadout(_ fraction: Double) -> String {
        guard case .ok(let m) = store.snapshot.memory else { return "\(Int((fraction * 100).rounded()))%" }
        return "\(Int((fraction * 100).rounded()))%  " + formatBytes(fraction * Double(m.totalBytes))
    }

    /// How high a metric is now, 0 to 1, on the scale its own graph uses.
    private func level(of s: ProcSort) -> Double? {
        switch s {
        case .cpu:  return cpuLoad
        case .mem:  return memLoad
        case .disk: return store.snapshot.diskHistory.points.last?.value ?? 0
        case .net:  return store.snapshot.netHistory.points.last?.value ?? 0
        // Power has no top to measure against, so it draws no line.
        case .pwr:  return nil
        }
    }

    /// Says who is first by a metric before you sort by it.
    private func sortHint(_ s: ProcSort) -> String {
        guard case .ok(let all) = store.snapshot.processes,
              let top = all.max(by: { ProcessRows.value($0, s) < ProcessRows.value($1, s) }),
              ProcessRows.value(top, s) > 0 else { return PanelHints.sortPicker }
        return "Sort by \(s.displayName.lowercased().replacingOccurrences(of: "cpu", with: "CPU")): \(top.title) is first"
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

    /// Static so a guard can exercise the row-building itself. Testing
    /// `ProcGroup`'s aggregates instead proves nothing about this: the watts
    /// bug lived here, in the rebuild, while every aggregate was correct, and
    /// a guard aimed at the helper stayed green through it.
    static func addUp(_ procs: [ProcSample], by view: ListView) -> [ProcSample] {
        guard view == .apps || view == .projects else { return procs }
        return (view == .projects ? ProcGroup.byProject(procs) : ProcGroup.byOwner(procs)).map { g in
            var row = ProcSample(pid: g.root.pid, ppid: g.root.ppid,
                       name: g.name, cpu: g.cpu, memBytes: g.memBytes,
                       diskBps: g.diskBps, netBps: g.netBps, watts: g.watts,
                       netMeasured: g.netMeasured)
            row.members = g.count
            row.canSignal = g.singleRoot
            row.memberPids = g.members.map(\.pid)
            // The row is the app or project, so it says that name.
            if view == .projects, let project = g.root.identity?.project {
                var apps: [String: UInt64] = [:]
                for m in g.members where m.owner != "Shells" { apps[m.owner, default: 0] += m.memBytes }
                let most = apps.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(2).map(\.key)
                row.identity = ProcessIdentity(project, detail: most.isEmpty ? nil : most.joined(separator: ", "),
                                               symbol: "folder.fill")
                row.identity?.project = project
            } else if let id = g.root.identity {
                // Its largest process shows best what kind of thing it is.
                let most = g.members.max { $0.memBytes < $1.memBytes }?.identity?.symbol
                row.identity = ProcessIdentity(id.owner, detail: g.count == 1 ? id.detail : nil, symbol: most ?? id.symbol)
            }
            row.isRestricted = g.members.allSatisfy(\.isRestricted)
            return row
        }
    }

}

/// One process a closed session left, with the two things to do about it.
private struct LeftoverRow: View {
    let item: Leftover
    let leaving: Bool
    let keep: () -> Void
    let quit: () -> Void
    @State private var over = false
    @State private var armed = false

    var body: some View {
        HStack(spacing: 6.pt) {
            Image(systemName: item.symbol).font(.system(size: 10.pt)).foregroundStyle(.tertiary).frame(width: 14.pt)
            Text(item.title).lineLimit(1).truncationMode(.middle).layoutPriority(1)
            if let d = item.detail { RowDetail(text: Text(d)) }
            Spacer(minLength: 2.pt)
            if leaving {
                Text("Quitting").foregroundStyle(.secondary)
            } else {
                Text(Self.age(item.started)).foregroundStyle(.tertiary).fixedSize().layoutPriority(2)
                Text(formatBytes(Double(item.bytes))).frame(width: 50.pt, alignment: .trailing)
                action("eye.slash", .secondary, PanelHints.keepLeftover, keep)
                action(armed ? "xmark.circle.fill" : "xmark.circle", armed ? .red : .orange,
                       armed ? PanelHints.quitLeftoverArmed : PanelHints.quitLeftover) {
                    guard armed else {
                        armed = true
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 3_000_000_000)
                            armed = false
                        }
                        return
                    }
                    armed = false
                    quit()
                }
            }
        }
        .font(DesignTokens.numericFont(size: 11))
        .frame(height: 20.pt)
        .padding(.horizontal, 4.pt)
        .background(RoundedRectangle(cornerRadius: 4.pt).fill(Color.primary.opacity(over ? 0.07 : 0)))
        .padding(.horizontal, -4.pt)
        .contentShape(Rectangle())
        .onHover { over = $0 }
        .explain("\(item.title): no session, idle, \(item.members.count == 1 ? "1 process" : "\(item.members.count) processes")")
    }

    private func action(_ symbol: String, _ tint: Color, _ hint: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: symbol).font(.system(size: 11.pt, weight: .medium)).foregroundStyle(tint)
                .frame(width: 22.pt, height: 20.pt).contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .explain(hint)
        .accessibilityLabel(hint)
    }

    static func age(_ start: Date, now: Date = Date()) -> String {
        let m = Int(now.timeIntervalSince(start) / 60)
        return m >= 1440 ? "\(m / 1440)d" : m >= 60 ? "\(m / 60)h" : "\(m)m"
    }
}

// MARK: - Reusable cells

private struct UsageBar: View {
    @Environment(\.looks) private var looks
    let load: Double
    let height: CGFloat
    let color: Color

    var body: some View {
        // No minimum width: an empty bar must read as empty.
        BarLayers(values: [load], colors: [NSColor(color)],
                  track: NSColor.secondaryLabelColor.withAlphaComponent(0.18), look: looks.bar)
        .frame(height: height.pt)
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
private struct CoreHeatRow: View {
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
                            let ago = (1 - min(max(p.x / max(geo.size.width, 1), 0), 1)) * history.windowSeconds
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

    private var says: String {
        guard let ago = pointed, let r = GraphCursor.reading(in: history.points, ago: ago) else { return PanelHints.heatmap }
        return PanelHints.core(index, kind: nil, load: r.value) + ", \(Int(ago.rounded())) s ago"
    }
}

private struct SectionCaret: View {
    let expanded: Bool

    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 9.pt, weight: .medium))
            .foregroundStyle(.tertiary)
            .rotationEffect(.degrees(expanded ? 90 : 0))
            .animation(Motion.slow, value: expanded)
            .frame(width: 10.pt)
    }
}

/// The quiet words after a row's name: whole, or cut where they can still be
/// read, or left out.
struct RowDetail: View {
    let text: Text
    var body: some View {
        ViewThatFits(in: .horizontal) {
            text
            text.frame(minWidth: 40.pt, idealWidth: 40.pt, maxWidth: .infinity, alignment: .leading)
            Color.clear.frame(width: 0, height: 0)
        }
        .font(DesignTokens.numericFont(size: 9))
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .truncationMode(.tail)
    }
}

/// What a section is called, with its metric's icon in its metric's colour, the
/// same pair the tabs below use.
private struct SectionName: View {
    let name: String, symbol: String, tint: Color
    init(_ name: String, _ symbol: String, _ tint: Color) { self.name = name; self.symbol = symbol; self.tint = tint }

    var body: some View {
        HStack(spacing: 5.pt) {
            Image(systemName: symbol).font(.system(size: 10.pt, weight: .semibold)).foregroundStyle(tint).frame(width: 14.pt)
            Text(name).font(DesignTokens.numericFont(size: 11, weight: .semibold)).foregroundStyle(.secondary)
        }
        .fixedSize()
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
            RoundedRectangle(cornerRadius: 4.pt)
                .fill(Color.primary.opacity(hovering ? 0.07 : 0))
                .padding(.horizontal, -4.pt)
                .padding(.vertical, -3.pt)
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: onTap)
        .animation(Motion.fast, value: hovering)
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

/// Every core at a glance, in the layout chosen in Settings.
private struct CoreStrip: View {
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

/// The process list before its first reading: rows at the real height and the
/// real column positions, with a bar where each value will go.
///
/// A first reading takes about half a second, and a wait that short gets
/// nothing, so the rows fade in only if it runs past a second (a loaded Mac,
/// a wake from sleep). They pulse unless the Mac asks for reduced motion.
private struct ProcessSkeleton: View {
    @State private var shown = false
    @State private var dim = false

    var body: some View {
        VStack(spacing: 1.pt) {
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
                .padding(.vertical, 2.pt)
                .frame(height: 20.pt)
            }
        }
        .padding(.trailing, 10.pt)
        .frame(maxWidth: .infinity, minHeight: 200.pt, alignment: .top)
        .opacity(shown ? (dim ? 0.45 : 1) : 0)
        .task {
            try? await Task.sleep(nanoseconds: PanelRootView.skeletonDelayNanos)
            guard !Task.isCancelled else { return }
            withAnimation(Motion.slow) { shown = true }
            withAnimation(Motion.breathe) { dim = !Motion.reduced }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Reading processes")
    }

    private func bar(width: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 3.pt)
            .fill(Color.primary.opacity(0.12))
            .frame(width: width.pt, height: 8.pt)
    }
}

struct ProcessList: View {
    /// Opens this row, for a render.
    static var previewOpen: Int32?
    @EnvironmentObject var settings: SettingsStore
    let metric: Metric<[ProcSample]>
    let list: ProcessRows.Answer
    let sortBy: PanelRootView.ProcSort
    @Binding var expandedPids: Set<Int32>
    @Binding var triedLookup: Set<Int32>
    @Binding var pidPath: [Int32: String]
    @Binding var pidIcon: [Int32: NSImage]
    @ObservedObject var ports: PortModel
    @ObservedObject private var paused = PauseModel.shared
    /// The last list that had rows, shown dimmed while a fresh one is measured.
    @State private var lastRanked: [ProcSample] = []
    @State private var hovered: Int32?
    @State private var beforeSearch: Int32?
    @EnvironmentObject var panelState: PanelState

    var body: some View {
        ScrollViewReader { proxy in
            scroller
                .onReceive(panelState.keys) { key in
                    act(on: key)
                    if let id = panelState.selected { withAnimation(Motion.fast) { proxy.scrollTo(id) } }
                }
                // A search starts on its best match, and gives back the row
                // that was selected before it.
                .onChange(of: panelState.search) { [old = panelState.search] new in
                    if old.isEmpty { beforeSearch = panelState.selected }
                    panelState.selected = new.isEmpty ? beforeSearch : list.rows.first?.pid
                }
                .onChange(of: list.rows.map(\.pid)) { pids in
                    guard !panelState.search.isEmpty else { return }
                    if panelState.selected.map({ !pids.contains($0) }) ?? true { panelState.selected = pids.first }
                }
        }
    }

    /// Up and down move the ring, Return opens the row, ⌘C copies it.
    private func act(on key: PanelKeys) {
        let rows = list.rows
        guard !rows.isEmpty else { return }
        let at = panelState.selected.flatMap { id in rows.firstIndex { $0.pid == id } }
        switch key {
        case .down: panelState.selected = rows[min((at ?? -1) + 1, rows.count - 1)].pid
        case .up:   panelState.selected = rows[max((at ?? rows.count) - 1, 0)].pid
        case .toggle:
            guard let at else { return }
            toggle(rows[at].pid)
        case .copy:
            guard let at else { return }
            let p = rows[at], pb = NSPasteboard.general
            pb.clearContents()
            pb.setString([p.title, p.identity?.detail, "\(String(format: "%.1f%%", p.cpu * 100)) CPU",
                          formatBytes(Double(p.memBytes)), "pid \(p.pid)", pidPath[p.pid]]
                .compactMap { $0 }.joined(separator: "  "), forType: .string)
        default: break
        }
    }

    private func toggle(_ pid: Int32) {
        if expandedPids.contains(pid) { expandedPids.remove(pid) } else { expandedPids.insert(pid) }
    }

    private var scroller: some View {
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
                    listView(lastRanked).padding(.trailing, 10.pt)
                        .opacity(0.55)
                }
            case .unavailable:
                unavailableView
            case .ok:
                // Trailing gutter keeps the overlay scrollbar off the PID
                // column — an occluded pid is a mis-typed kill target.
                listView(list.rows).padding(.trailing, 10.pt)
            }
        }
        .onAppear {
            if !list.rows.isEmpty { lastRanked = list.rows }
            if let p = Self.previewOpen { expandedPids.insert(p) }
        }
        .onChange(of: list.rows) { rows in
            if !rows.isEmpty { lastRanked = rows }
        }
        // Flexible: the process list absorbs whatever height the user
        // drags the panel to (the fixed sections above it don't flex).
        .frame(minHeight: 140.pt, maxHeight: .infinity)
    }

    private var unavailableView: some View {
        VStack {
            Spacer()
            Text("Process list unavailable")
                .font(DesignTokens.numericFont(size: 11))
                .foregroundStyle(.secondary)
            Spacer()
        }
        .frame(maxWidth: .infinity, minHeight: 200.pt)
    }

    private var everyone: [ProcSample] { if case .ok(let all) = metric { return all } else { return [] } }

    private func listView(_ rows: [ProcSample]) -> some View {
        LazyVStack(spacing: 1.pt) {
            ForEach(rows, id: \.pid) { p in
                let expanded = expandedPids.contains(p.pid)
                VStack(spacing: 0) {
                    rowView(for: p)
                    if expanded {
                        ExpandedRow(process: p, path: pidPath[p.pid], all: everyone, ports: ports)
                            .transition(Motion.arrive)
                    }
                }
                // Selected row + its detail panel read as ONE region: a
                // single rounded card tinted above the list, with a hair
                // outline. No internal divider — common region alone does
                // the grouping, which keeps the noise down.
                .background(
                    RoundedRectangle(cornerRadius: 6.pt)
                        .fill(Color.primary.opacity(expanded ? 0.05 : 0))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6.pt)
                        .strokeBorder(Color.primary.opacity(expanded ? 0.10 : 0), lineWidth: 0.5)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 5.pt)
                        .strokeBorder(Color.accentColor.opacity(panelState.selected == p.pid ? 0.9 : 0), lineWidth: 1.5)
                )
            }
        }
        // A row that changes rank slides to its new place instead of
        // vanishing from one line and appearing on another.
        .animation(Motion.slow, value: rows.map { $0.pid })
        .animation(Motion.slow, value: expandedPids)
    }

    private func rowView(for p: ProcSample) -> some View {
        let frozen = paused.isPaused(p), port = Ports.chosen(ports.ports(of: p))
        return HStack(spacing: DesignTokens.Space.s) {
            // Disclosure caret rotates when expanded. The whole row is the
            // tap target — a tiny caret is too small a hit area.
            Image(systemName: "chevron.right")
                .font(.system(size: 9.pt, weight: .medium))
                .foregroundStyle(.tertiary)
                .rotationEffect(.degrees(expandedPids.contains(p.pid) ? 90 : 0))
                .frame(width: 10.pt)
            // The app's icon, or a small mark for the kind of thing it is.
            Group {
                if let icon = pidIcon[p.pid], p.identity?.symbol != "folder.fill" {
                    Image(nsImage: icon).resizable().interpolation(.high)
                } else {
                    Image(systemName: p.identity?.symbol ?? "gearshape")
                        .font(.system(size: 10.pt)).foregroundStyle(.tertiary)
                }
            }
            .frame(width: 14.pt, height: 14.pt)
            ProcessRows.text(p.title, panelState.search)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(1)
            if let detail = p.identity?.detail, p.title.count < 24 {
                RowDetail(text: ProcessRows.text(detail, panelState.search))
            }
            // How many processes this row stands for.
            if case let n = p.members, n > 1 {
                Text("\(n)")
                    .font(DesignTokens.numericFont(size: 9))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4.pt)
                    .padding(.vertical, 1.pt)
                    .background(Capsule().fill(Color.primary.opacity(0.10)))
                    .fixedSize()
                    .explain(PanelHints.groupBadge(n))
            }
            if let port {
                Text(":\(String(port))")
                    .font(DesignTokens.numericFont(size: 9)).foregroundStyle(DesignTokens.netTint)
                    .padding(.horizontal, 4.pt).padding(.vertical, 1.pt)
                    .background(Capsule().fill(DesignTokens.netTint.opacity(0.13)))
                    .fixedSize()
                    .explain(Ports.says(ports.ports(of: p)))
            }
            Spacer(minLength: 0)
            // Third column tracks the sort: %CPU normally, or the I/O
            // rate when ranked by disk/network — there's no width for a
            // fourth column at 360 pt, and the value you sorted by is the
            // one you want to read.
            Text(frozen ? "Paused" : thirdColumnText(p))
                .frame(width: 50.pt, alignment: .trailing)
                .foregroundStyle(frozen ? Color.orange : sortBy != .mem ? .primary : .secondary)
                .explain(frozen ? "Paused here. It still holds its memory" : thirdColumnHint(p))
            Text(formatBytes(Double(p.memBytes)))
                .frame(width: 50.pt, alignment: .trailing)
                .foregroundStyle(sortBy == .mem ? .primary : .secondary)
                .explain(PanelHints.memColumn)
            if settings.showPids {
                Text(String(p.pid))
                    .frame(width: 46.pt, alignment: .trailing)
                    .foregroundStyle(.tertiary)
                    .explain(PanelHints.pidColumn)
            }
        }
        .font(DesignTokens.numericFont(size: 11))
        .padding(.vertical, 2.pt)
        // How this row compares with the top one, as a wash behind it.
        .background {
            BarLayers(values: [list.top > 0 ? ProcessRows.value(p, sortBy) / list.top : 0],
                      colors: [NSColor(Self.tint(sortBy)).withAlphaComponent(hovered == p.pid ? 0.30 : 0.15)],
                      radius: 4.pt, look: settings.looks.wash)
        }
        .onHover { over in if over { hovered = p.pid } else if hovered == p.pid { hovered = nil } }
        .contentShape(Rectangle())
        .onTapGesture {
            toggle(p.pid)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(processRowLabel(for: p))
        .accessibilityHint("Double tap to expand")
        .explain([p.title, p.identity?.detail].compactMap { $0 }.joined(separator: ", "))
        .task(id: p.pid) {
            // The path and icon, once per process.
            if !triedLookup.contains(p.pid) {
                triedLookup.insert(p.pid)
                let path = ProcessNamer.programPath(of: p.pid)
                if let path {
                    pidPath[p.pid] = path
                    if let icon = ProcessIntrospection.appIcon(for: path) {
                        pidIcon[p.pid] = icon
                    }
                }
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

    /// The colour of the metric the list is sorted by.
    static func tint(_ sort: PanelRootView.ProcSort) -> Color {
        switch sort {
        case .cpu:  return DesignTokens.cpuTint
        case .mem:  return DesignTokens.memTint
        case .disk: return DesignTokens.diskTint
        case .net:  return DesignTokens.netTint
        case .pwr:  return DesignTokens.powerTint
        }
    }

    private func processRowLabel(for p: ProcSample) -> String {
        let name = [p.title, p.identity?.detail].compactMap { $0 }.joined(separator: ", ")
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
    let process: ProcSample
    let path: String?
    let all: [ProcSample]
    @ObservedObject var ports: PortModel
    @ObservedObject private var paused = PauseModel.shared
    private var pid: Int32 { process.pid }
    /// What the safeguard would do with it, asked once when the row opens.
    @State private var verdict: String?
    /// Nil when it must not be paused.
    @State private var canPause = false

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
        VStack(alignment: .leading, spacing: 4.pt) {
            if process.members > 1 { membersList }
            // A project has no one program, so it has no path to show.
            if process.canSignal || killFeedback != nil {
            // Kill feedback temporarily replaces the path line rather
            // than appending below it: the path is the least useful info
            // in the seconds after a kill attempt, and swapping in place
            // keeps the row height stable (no layout jump under the
            // cursor). Reverts automatically; a successful kill usually
            // removes the whole row first anyway.
            HStack(spacing: 4.pt) {
                if let feedback = killFeedback {
                    Image(systemName: "info.circle")
                        .font(.system(size: 10.pt))
                        .foregroundStyle(.secondary)
                    Text(feedback)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .font(DesignTokens.numericFont(size: 10))
                        .foregroundStyle(.secondary)
                        .explain(feedback)
                } else {
                    Image(systemName: "folder")
                        .font(.system(size: 10.pt))
                        .foregroundStyle(.tertiary)
                    pathText
                }
            }
            }
            HStack(spacing: 6.pt) {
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
                if process.canSignal {
                killIconButton(sig: SIGTERM, armed: "stop.circle", fired: "stop.circle.fill",
                               tint: .orange, help: PanelHints.terminate,
                               confirmHelp: PanelHints.terminateArmed)
                killIconButton(sig: SIGKILL, armed: "bolt.circle", fired: "bolt.circle.fill",
                               tint: .red, help: PanelHints.forceQuit,
                               confirmHelp: PanelHints.forceQuitArmed)
                }
                if paused.isPaused(process) {
                    iconButton("play.fill", tint: .green, help: PanelHints.resume) { paused.resume(process) }
                } else if canPause {
                    ConfirmAction("pause.fill", .orange, PanelHints.pause, armed: PanelHints.pauseArmed) {
                        if !paused.pause(process, in: all) {
                            killFeedback = "could not be paused"
                            scheduleFeedbackRevert()
                        }
                    }
                }
                LimitButton(process: process)
                if let p = path, process.canSignal {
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
            if case let held = ports.ports(of: process), !held.isEmpty {
                detailLine("network", Ports.says(held), tint: .secondary)
            }
            if process.canSignal, let v = verdict { detailLine("shield", v, tint: .secondary) }
            if process.canSignal, let d = details {
                detailLine("person", identityLine(d), tint: .secondary)
                if let activity = activityLine(d) {
                    detailLine("gauge.medium", activity, tint: .secondary)
                }
            }
        }
        .padding(.leading, leadingIndent)
        .padding(.vertical, 6.pt)
        .padding(.trailing, DesignTokens.Space.s)
        .task(id: pid) {
            details = ProcessIntrospection.details(for: pid)
            canPause = Pauser.plan(for: process, in: all) != nil
            guard process.members == 1, Safeguard.tool != nil, !process.isRestricted else { return }
            let id = pid
            verdict = await Task.detached(priority: .utility) {
                (try? Safeguard.run(["explain", String(id), "--json"]).get()).flatMap(Safeguard.verdict)
            }.value
        }
    }

    /// What the row adds up, largest first.
    private var membersList: some View {
        let ids = Set(process.memberPids)
        let mine = all.filter { ids.contains($0.pid) }.sorted { ($0.memBytes, $1.pid) > ($1.memBytes, $0.pid) }
        return VStack(spacing: 1.pt) {
            ForEach(mine.prefix(7), id: \.pid) { m in
                HStack(spacing: 5.pt) {
                    Text(m.title).lineLimit(1).truncationMode(.middle).layoutPriority(1)
                    if let d = m.identity?.detail { RowDetail(text: Text(d)) }
                    Spacer(minLength: 2.pt)
                    Text(String(format: "%.1f%%", m.cpu * 100)).foregroundStyle(.secondary).frame(width: 46.pt, alignment: .trailing)
                    Text(formatBytes(Double(m.memBytes))).foregroundStyle(.secondary).frame(width: 50.pt, alignment: .trailing)
                }
                .explain([m.title, m.identity?.detail, "pid \(m.pid)"].compactMap { $0 }.joined(separator: ", "))
            }
            if mine.count > 7 {
                Text("and \(mine.count - 7) smaller").foregroundStyle(.tertiary).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .font(DesignTokens.numericFont(size: 10))
        .padding(.bottom, 2.pt)
    }

    /// One info line: a dim leading glyph + text. The glyph gives the
    /// line a recognisable "kind" marker at a fixed left edge.
    private func detailLine(_ icon: String, _ text: String, tint: Color) -> some View {
        HStack(spacing: 5.pt) {
            Image(systemName: icon)
                .font(.system(size: 9.pt))
                .foregroundStyle(.tertiary)
                .frame(width: 11.pt)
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
                .font(.system(size: 12.pt, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 22.pt, height: 20.pt)
                .background(RoundedRectangle(cornerRadius: 4.pt).fill(tint.opacity(0.12)))
        }
        .buttonStyle(PressStyle())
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
                .font(.system(size: 12.pt, weight: confirming ? .bold : .medium))
                .foregroundStyle(confirming ? .white : tint)
                .frame(width: 22.pt, height: 20.pt)
                .background(RoundedRectangle(cornerRadius: 4.pt)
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
           let current = ProcessNamer.programPath(of: pid),
           current != cached {
            killFeedback = "process changed, nothing sent"
            scheduleFeedbackRevert()
            return
        }
        if sig == SIGTERM,
           let app = NSRunningApplication(processIdentifier: pid),
           app.activationPolicy == .regular {
            _ = app.terminate()
            if paused.isPaused(process) { paused.resume(process) }
            killFeedback = "asked to quit"
            scheduleFeedbackRevert()
            return
        }
        let frozen = paused.isPaused(process)
        // A paused process cannot act on being asked, so it is let go as well.
        defer { if frozen { paused.resume(process) } }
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
        var parts: [String] = ["pid \(pid)"]
        // What the system calls it, for looking it up elsewhere.
        if !process.name.isEmpty, process.name != process.title { parts.append(process.name) }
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

/// "Tell me when it passes 12 GB", for the app or project a row belongs to.
private struct LimitButton: View {
    @EnvironmentObject var settings: SettingsStore
    let process: ProcSample

    private var key: (name: String, project: Bool) {
        if process.identity?.symbol == "folder.fill", let p = process.identity?.project { return (p, true) }
        return (process.owner, false)
    }
    private var at: Int? { settings.appLimits.firstIndex { $0.name == key.name && $0.project == key.project } }

    var body: some View {
        if let at {
            HStack(spacing: 3.pt) {
                IconAction("bell.fill", .accentColor, PanelHints.tellMeOff) { settings.appLimits.remove(at: at) }
                step("minus", -1, at)
                Text(Safeguard.formatGB(settings.appLimits[at].gb)).font(DesignTokens.numericFont(size: 10)).frame(minWidth: 34.pt)
                step("plus", 1, at)
            }
            .explain("Tell me when \(key.name) passes \(Safeguard.formatGB(settings.appLimits[at].gb))")
        } else {
            IconAction("bell", .secondary, PanelHints.tellMe) {
                // A quarter above what it uses now, so it does not go off at once.
                let gb = max(1, (Double(process.memBytes) / 1_073_741_824 * 1.25).rounded(.up))
                settings.appLimits.append(AppLimit(name: key.name, project: key.project, gb: gb))
            }
        }
    }

    private func step(_ symbol: String, _ by: Double, _ at: Int) -> some View {
        Button { settings.appLimits[at].gb = min(max(settings.appLimits[at].gb + by, 1), 512) } label: {
            Image(systemName: symbol).font(.system(size: 9.pt, weight: .bold)).foregroundStyle(.secondary)
                .frame(width: 15.pt, height: 18.pt).contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(by > 0 ? "Higher limit" : "Lower limit")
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

/// Disk sizes count in thousands, as Finder and the maker's label do. Memory
/// counts in 1,024s, as Activity Monitor does.
func formatDisk(_ bytes: UInt64) -> String {
    let b = Double(bytes)
    if b >= 1e12 { return String(format: "%.2f TB", b / 1e12) }
    if b >= 1e9  { return String(format: b >= 1e11 ? "%.0f GB" : "%.1f GB", b / 1e9) }
    if b >= 1e6  { return String(format: "%.0f MB", b / 1e6) }
    return String(format: "%.0f KB", b / 1e3)
}

private func formatBytes(_ bytes: Double) -> String {
    // Three figures at most, so it fits its column.
    if bytes >= 10 * 1_073_741_824 { return String(format: "%.1f GB", bytes / 1_073_741_824) }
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
