import SwiftUI
import AppKit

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
    /// How tall the sections are when nothing holds them back.
    @State private var sectionsHeight: CGFloat = .infinity
    @State var hoverFrozenPids: [Int32]?

    /// Pids of process rows the user has clicked to expand for detail
    /// (executable path + copy-kill buttons).
    @State var expandedPids: Set<Int32> = []

    /// Filters and ranks the list once per reading.
    @State var rowMaker = ProcessRows()

    /// Per-pid lookup caches hoisted to the panel root so they survive
    /// the panel close → reopen cycle (NSPanel has isReleasedWhenClosed
    /// = false) and so a single prune call can keep them bounded.
    @State var triedLookup: Set<Int32> = []

    @State var pidPath: [Int32: String] = [:]
    @State var pidIcon: [Int32: NSImage] = [:]
    @ObservedObject var history = HistoryModel()
    let onShowSettings: () -> Void

    var sortBy: SettingsStore.ProcSort { settings.defaultSort }
    func setSortBy(_ s: SettingsStore.ProcSort) { settings.defaultSort = s }
    typealias ProcSort = SettingsStore.ProcSort

    /// The panel's one width, at the size in use.
    static var width: CGFloat { 360.pt }

    /// The moment pointed at, shared by the graphs. Held, not observed.
    @State var cursor = GraphCursor()

    @StateObject var leftovers = LeftoverModel()
    @StateObject var ports = PortModel()
    @ObservedObject var safeguard = SafeguardModel.shared
    @ObservedObject var paused = PauseModel.shared
    @ObservedObject var mine = MineModel.shared
    /// Held, not observed: only its own tab redraws.
    let sensors = SensorModel.shared
    @State var diagnosis = DiagnosisState.idle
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
    @State var hoverHelp = HoverHelp()

    @StateObject var diskUsage = DiskUsageScanner()
    @State var gripHover = false
    @State var storageLit = false
    @FocusState var searching: Bool
    /// The order kept while the arrow keys are in use, as the pointer keeps it.
    @State var keyFrozenPids: [Int32]?
    @State var keyPresses = 0
    @Environment(\.colorScheme) var scheme

    /// True once a process reading has been pending for over half a second.
    @State var slowRefresh = false

    var body: some View {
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
        .modifier(FirstClickCounts())
    }

    @ViewBuilder
    func panelBody() -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if panelState.tight {
                // Not every section fits this screen, so they scroll and the
                // list keeps its place under them. What they leave goes to the list.
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) { sections }
                        .background(GeometryReader { g in Color.clear.preference(key: SectionsHeight.self, value: g.size.height) })
                }
                .onPreferenceChange(SectionsHeight.self) { sectionsHeight = $0 }
                .frame(maxHeight: sectionsHeight)
                .layoutPriority(1)
                divider
                // The drawing in Sensors is of no use cut short, so what is above scrolls sooner.
                processSection.frame(minHeight: view == .sensors && !sensorsScroll ? 425.pt : 270.pt)
            } else {
                sections
                divider
                processSection
            }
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
        .onChange(of: panelState.seen) { if !$0 { leftovers.panelClosed() } }
        .padding(DesignTokens.Space.s)
        // Opening or closing a section moves everything below it, so the move
        // is animated for the eye to follow.
        .animation(Motion.slow, value: settings.expandedSections)
        // Every measurement changes with the size, so the views are made again.
        .id(settings.uiSize)
    }

    @ViewBuilder
    private var sections: some View {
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
    }

    /// The slower questions, each asked at its own pace.
    func look() {
        let all = store.snapshot.processes
        leftovers.look(at: all)
        ports.look(at: all)
        paused.check()
        safeguard.peek()
        mine.look()
        if view == .safeguard { safeguard.ask() }
    }

    /// The tab shown. One this Mac does not have gives way to the processes.
    var view: ListView {
        ListView.shown.contains(settings.listView) ? settings.listView : .processes
    }

    /// Names who is behind a metric, directly under its header, so a high
    /// reading answers "what is doing this" without a trip to the list.
    /// Clicking it sorts the process list by that metric.
    ///
    /// The line keeps its height when there is nothing to name, so the panel
    /// does not shift as the first process reading arrives.
    func culpritLine(_ entries: [String], sort: ProcSort, label: String) -> some View {
        Button(action: {
            setSortBy(sort)
            // A tab without rows has nothing to sort, and the names are apps.
            if !view.hasRows { settings.listView = .apps }
        }) {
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

    /// What the hint line says when the pointer is over nothing: how live the
    /// panel is, which is the one thing worth knowing at a glance.
    var restingHint: String {
        if view == .sensors { return "Live, sensors every \(SensorModel.pause) s" }
        let v = settings.openCadenceSeconds
        let every = v == v.rounded() ? "\(Int(v)) s" : String(format: "%.1f s", v)
        return "Live, updating every \(every)"
    }

    /// A short screen with large text has no room for the whole drawing, so it scrolls.
    var sensorsScroll: Bool { panelState.tight && UISize.current > 1.05 }

    var divider: some View {
        Rectangle().fill(Color.secondary.opacity(0.25))
            .frame(height: 0.5)
            .padding(.vertical, DesignTokens.Space.xs)
    }
}

private struct SectionsHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
