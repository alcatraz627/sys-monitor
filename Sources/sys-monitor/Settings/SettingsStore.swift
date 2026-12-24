import ClaudeMacKit
import Foundation
import Combine

// User-tunable settings, persisted to UserDefaults and observed by every
// reader site (the coordinator's cadences, the glyph's bar style, the
// panel's process count and default sort, the SMAppService login item).
//
// Each setter writes through to defaults so a relaunch picks up the same
// values; @Published lets observers (AppDelegate + the SwiftUI panel)
// react live without a save/apply step.

/// What the panel's list shows: each process, what they add up to by app or by
/// project, or what the safeguard is watching.
public enum ListView: String, CaseIterable, Sendable {
    case processes, apps, projects, safeguard, mine, sensors
    /// All that is said about a list, one row each.
    private var spec: (name: String, symbol: String, hint: String, hasRows: Bool) {
        switch self {
        case .processes: return ("Processes", "list.bullet", PanelHints.listProcesses, true)
        case .apps:      return ("Apps", "square.grid.2x2", PanelHints.groupByApp, true)
        case .projects:  return ("Projects", "folder", PanelHints.groupByProject, true)
        case .safeguard: return ("Safeguard", "shield.lefthalf.filled", PanelHints.safeguard, false)
        case .mine:      return ("Mine", "person.fill", PanelHints.mine, false)
        case .sensors:   return ("Sensors", "thermometer.medium", PanelHints.sensors, false)
        }
    }
    public var displayName: String { spec.name }
    var symbol: String { spec.symbol }
    var hint: String { spec.hint }
    /// It lists processes, so it can be sorted, searched and stepped through.
    var hasRows: Bool { spec.hasRows }
    /// The ones on this Mac: the safeguard and its switch only where zrecover has them,
    /// and the sensors until the Mac says it has none.
    @MainActor static var shown: [ListView] {
        allCases.filter {
            switch $0 {
            case .safeguard: return Safeguard.exists
            case .mine:      return MineModel.shared.state != nil
            case .sensors:   return !SensorModel.shared.isAbsent
            default:         return true
            }
        }
    }
}

@MainActor
public final class SettingsStore: ObservableObject {

    /// Which resource cells appear in the menu-bar glyph, and in what
    /// left-to-right order. The list holds exactly the *enabled* cells in
    /// the user's chosen order; a cell absent from the list is off. At
    /// least one must remain on (the settings UI refuses to remove the
    /// last). Persisted as an array of `BarCell` raw strings.
    public static let defaultBarCells: [BarCell] = [.cpu, .mem]

    /// What the glyph shows on a menu bar with little room. A notched 14"
    /// gives status items 664 pt in total, and the four-cell standard glyph
    /// is 411 pt of that, so one app takes 62% of the strip and macOS drops
    /// somebody with no overflow indicator. These two at compact density are
    /// 110 pt.
    public static let defaultNarrowBarCells: [BarCell] = [.cpu, .mem]

    /// A metric section the user can expand for detail. Raw values are the
    /// persisted identity, so renaming a case silently forgets that section's
    /// state; add cases, do not rename them.
    public enum PanelSection: String, CaseIterable, Sendable {
        case day, cpu, mem, net, disk, storage, energy, leftovers
    }

    public enum ProcSort: String, CaseIterable, Sendable {
        case cpu, mem, disk, net, pwr
        public var displayName: String {
            switch self {
            case .cpu:  return "CPU"
            case .mem:  return "Memory"
            case .disk: return "Disk I/O"
            case .net:  return "Network I/O"
            case .pwr:  return "Power"
            }
        }

        public var symbol: String {
            switch self {
            case .cpu:  return "cpu"
            case .mem:  return "memorychip"
            case .disk: return "internaldrive"
            case .net:  return "network"
            case .pwr:  return "bolt"
            }
        }

        /// The segment label. Short because the picker is 156 pt wide, not the
        /// panel's 360: five segments is about 31 pt each.
        public var segmentLabel: String {
            switch self {
            case .cpu:  return "CPU"
            case .mem:  return "MEM"
            case .disk: return "DISK"
            case .net:  return "NET"
            case .pwr:  return "PWR"
            }
        }
    }

    // Cadence choices the user is allowed to pick. Constrained because
    // wider freedom doesn't add value and creates pathological corners
    // (e.g. sub-100ms ticks that swamp the budget).
    public static let idleCadenceChoices: [Double] = [1, 2, 5]
    public static let openCadenceChoices: [Double] = [0.5, 1, 2]

    private let defaults: UserDefaults
    private static let kIdle  = "idleCadenceSeconds"
    private static let kOpen  = "openCadenceSeconds"
    private static let kCells = "barCells"
    private static let kCount = "processCount"
    private static let kSort  = "defaultSort"
    private static let kLogin = "launchAtLogin"
    private static let kArrowActivity = "arrowActivityIndicator"
    private static let kPanelHeight = "panelHeight"
    private static let kPanelPinned = "panelPinned"
    private static let kThroughputUnit = "throughputUnit"
    fileprivate nonisolated static let kCpuWarn  = "sevCpuWarn"
    private static let kCpuCrit  = "sevCpuCritical"
    private static let kPinnedPids = "pinnedPids"
    private static let kExpanded   = "expandedSections"
    private static let kSensorOpen = "sensorSections"
    private static let kHistoryWindow = "historyWindowSeconds"
    private static let kSize       = "uiSize"
    private static let kKept       = "keptLeftovers"
    private static let kCompactGlyph = "compactGlyph"
    private static let kGroupProcs = "groupProcesses"
    private static let kListView   = "listView"
    private static let kLimits     = "appLimits"
    private static let kGraphLook  = "graphLook"
    private static let kBarLook    = "barLook"
    private static let kCoreLook   = "coreLook"
    private static let kGlow       = "verdictGlow"
    private static let kAdaptToDisplay = "adaptGlyphToDisplay"
    private static let kNarrowCells = "narrowBarCells"
    private static let kPerCore    = "showPerCoreStrip"
    private static let kSparklines = "showSparklines"
    private static let kCoverage   = "showCoverageRow"
    private static let kShowPids   = "showPids"
    private static let kAppearance = "appearance"
    private static let kHistory    = "recordHistory"
    private static let kHotkey     = "panelHotkey"
    private static let kAlertsOn   = "alertsEnabled"
    private static let kAlertCpu   = "alertCpuThreshold"
    private static let kAlertMem   = "alertMemThreshold"
    private static let kAlertTicks = "alertSustainTicks"
    private static let kAlertCool  = "alertCooldownSeconds"

    @Published public var idleCadenceSeconds: Double {
        didSet {
            defaults.set(idleCadenceSeconds, forKey: Self.kIdle)
            enforceOrdering()
        }
    }
    @Published public var openCadenceSeconds: Double {
        didSet {
            defaults.set(openCadenceSeconds, forKey: Self.kOpen)
            enforceOrdering()
        }
    }
    @Published public var barCells: [BarCell] {
        didSet { defaults.set(barCells.map(\.rawValue), forKey: Self.kCells) }
    }
    @Published public var processCount: Int {
        didSet { defaults.set(processCount, forKey: Self.kCount) }
    }
    @Published public var defaultSort: ProcSort {
        didSet { defaults.set(defaultSort.rawValue, forKey: Self.kSort) }
    }
    @Published public var launchAtLogin: Bool {
        didSet { defaults.set(launchAtLogin, forKey: Self.kLogin) }
    }
    @Published public var arrowActivityIndicator: Bool {
        didSet { defaults.set(arrowActivityIndicator, forKey: Self.kArrowActivity) }
    }

    /// Panel height in points, set by dragging the panel's bottom edge
    /// (not exposed in the settings UI — the resize itself is the
    /// control). Nil until then, and again after a double click there: the
    /// panel is as tall as its list. The panel keeps it to what fits.
    @Published public var panelHeight: Double? {
        didSet { defaults.set(panelHeight, forKey: Self.kPanelHeight) }
    }
    static let usualPanelHeight = 480.0

    /// Whether the panel pin is engaged. A pin the user set survives
    /// close, reopen, and relaunch — it un-sets only when the user
    /// unpins. (Its first version reset on close, which made the
    /// feature need re-arming on every open.)
    @Published public var panelPinned: Bool {
        didSet { defaults.set(panelPinned, forKey: Self.kPanelPinned) }
    }

    /// Whether throughput reads as bytes/s (default — matches Activity
    /// Monitor and disk benchmarks) or bits/s (matches NIC / ISP quoting).
    /// Applies to both the glyph cells and the panel's NET/DISK rows.
    @Published public var throughputUnit: ThroughputUnit {
        didSet { defaults.set(throughputUnit.rawValue, forKey: Self.kThroughputUnit) }
    }

    /// CPU levels at which colour starts, in the glyph and the panel.
    @Published public var severityThresholds: SeverityThresholds {
        didSet {
            defaults.set(severityThresholds.cpuWarn,     forKey: Self.kCpuWarn)
            defaults.set(severityThresholds.cpuCritical, forKey: Self.kCpuCrit)
        }
    }

    /// How many seconds of history the sparklines retain (60…300). Pushed
    /// to the coordinator's ring buffers; widening keeps existing points.
    @Published public var historyWindowSeconds: Double {
        didSet { defaults.set(historyWindowSeconds, forKey: Self.kHistoryWindow) }
    }

    /// How large the panel and Settings are drawn.
    @Published public var uiSize: UISize {
        // Before the change is published, so no view is redrawn at the old size.
        willSet { UISize.current = newValue.factor }
        didSet { defaults.set(uiSize.rawValue, forKey: Self.kSize) }
    }

    /// What someone chose to keep in "left behind", by name and project.
    @Published public var keptLeftovers: Set<String> {
        didSet { defaults.set(keptLeftovers.sorted(), forKey: Self.kKept) }
    }

    /// What the panel's list shows. A flat list understates an app: Chrome is
    /// 3804 MB across 42 processes whose largest single row reads 489 MB. It
    /// is still the default, and the right view when hunting one runaway.
    @Published public var listView: ListView {
        didSet { defaults.set(listView.rawValue, forKey: Self.kListView) }
    }

    /// How the graphs, the bars and the cores are drawn.
    @Published public var graphLook: GraphLook { didSet { defaults.set(graphLook.rawValue, forKey: Self.kGraphLook) } }
    @Published public var barLook: BarLook { didSet { defaults.set(barLook.rawValue, forKey: Self.kBarLook) } }
    @Published public var coreLook: CoreLook { didSet { defaults.set(coreLook.rawValue, forKey: Self.kCoreLook) } }
    var looks: Looks { Looks(graph: graphLook, bar: barLook, cores: coreLook) }

    /// Light at the top of the panel while the Mac is busy or overloaded.
    @Published public var verdictGlow: Bool { didSet { defaults.set(verdictGlow, forKey: Self.kGlow) } }

    /// Apps and projects to be told about, by memory.
    @Published public var appLimits: [AppLimit] {
        didSet { defaults.set(try? JSONEncoder().encode(appLimits), forKey: Self.kLimits) }
    }

    /// Use the narrow profile when the glyph is on a cramped menu bar. On
    /// by default: the same glyph that reads well on a 3440 pt external
    /// display is the one that gets silently dropped on a notched laptop.
    @Published public var adaptGlyphToDisplay: Bool {
        didSet { defaults.set(adaptGlyphToDisplay, forKey: Self.kAdaptToDisplay) }
    }

    /// The cell list used on a cramped menu bar. Rendered at compact
    /// density regardless of `compactGlyph`, which governs the roomy case.
    @Published public var narrowBarCells: [BarCell] {
        didSet { defaults.set(narrowBarCells.map(\.rawValue), forKey: Self.kNarrowCells) }
    }

    /// Compact menu-bar glyph — every bar dimension shrinks for a smaller
    /// footprint. Default off (the shipped standard density). Governs the
    /// roomy case only; a cramped menu bar always renders compact.
    @Published public var compactGlyph: Bool {
        didSet { defaults.set(compactGlyph, forKey: Self.kCompactGlyph) }
    }

    @Published public var showPerCoreStrip: Bool {
        didSet { defaults.set(showPerCoreStrip, forKey: Self.kPerCore) }
    }
    @Published public var showSparklines: Bool {
        didSet { defaults.set(showSparklines, forKey: Self.kSparklines) }
    }
    @Published public var showCoverageRow: Bool {
        didSet { defaults.set(showCoverageRow, forKey: Self.kCoverage) }
    }

    /// The process number column. Off, the room goes to what the process is.
    @Published public var showPids: Bool {
        didSet { defaults.set(showPids, forKey: Self.kShowPids) }
    }

    /// Light, dark, or whatever the Mac is set to.
    public typealias Appearance = SettingsKit.Look
    @Published public var appearance: Appearance {
        didSet { defaults.set(appearance.rawValue, forKey: Self.kAppearance) }
    }

    /// The key that opens the panel from any app.
    @Published public var hotkey: PanelHotkey {
        didSet { defaults.set(hotkey.rawValue, forKey: Self.kHotkey) }
    }
    /// True when another app already holds that key. Not stored.
    @Published public var hotkeyTaken = false

    /// Whether a line a minute is kept on disk for the day view.
    @Published public var recordHistory: Bool {
        didSet { defaults.set(recordHistory, forKey: Self.kHistory) }
    }

    /// Processes the user pinned to the top of the list ("watch this one"),
    /// by pid. Pinned rows sort above everything else and are never cut by
    /// the row-count cap. A pinned pid that exits just stops appearing.
    /// Persisted as a sorted Int array.
    /// Which metric sections are showing their detail view. Collapsed is the
    /// default and the state the panel ships in, so an empty set is correct
    /// rather than uninitialised.
    /// The sections open over the Sensors tab, which starts with none: the Mac needs the
    /// room, and what they say it shows as well.
    @Published public var sensorSections: Set<PanelSection> {
        didSet {
            guard sensorSections != oldValue else { return }
            defaults.set(sensorSections.map(\.rawValue).sorted(), forKey: Self.kSensorOpen)
        }
    }
    /// Those open now, for the tab that is shown.
    public var openSections: Set<PanelSection> { listView == .sensors ? sensorSections : expandedSections }
    public func openSection(_ s: PanelSection) { if listView == .sensors { sensorSections.insert(s) } else { expandedSections.insert(s) } }

    @Published public var expandedSections: Set<PanelSection> {
        didSet {
            defaults.set(expandedSections.map(\.rawValue).sorted(), forKey: Self.kExpanded)
        }
    }

    @Published public var pinnedPids: Set<Int32> {
        didSet { defaults.set(pinnedPids.sorted().map(Int.init), forKey: Self.kPinnedPids) }
    }

    /// When/how the monitor notifies about sustained high CPU or memory —
    /// the only feature that's useful while the panel is closed. Ships OFF.
    @Published public var alertConfig: AlertConfig {
        didSet {
            defaults.set(alertConfig.enabled,         forKey: Self.kAlertsOn)
            defaults.set(alertConfig.cpuThreshold,    forKey: Self.kAlertCpu)
            defaults.set(alertConfig.memThreshold,    forKey: Self.kAlertMem)
            defaults.set(alertConfig.sustainTicks,    forKey: Self.kAlertTicks)
            defaults.set(alertConfig.cooldownSeconds, forKey: Self.kAlertCool)
        }
    }

    /// Read-only status of the actual login-item registration, refreshed
    /// after a register/unregister call. The setting (above) is the user's
    /// *intent*; this is what `SMAppService` actually believes.
    @Published public private(set) var launchAtLoginStatus: String = "—"

    private var suspendOrdering = false

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        // Load with sensible defaults if first run.
        self.idleCadenceSeconds = defaults.object(forKey: Self.kIdle) as? Double ?? 2.0
        self.openCadenceSeconds = defaults.object(forKey: Self.kOpen) as? Double ?? 1.0
        // Load the ordered cell list. New format is [String] of raw values;
        // an older build stored an OptionSet Int — migrate it into the
        // legacy fixed order (CPU>MEM>NET>DISK) on first read. Absent or
        // empty → default [.cpu, .mem].
        if let rawArr = defaults.object(forKey: Self.kCells) as? [String] {
            let decoded = rawArr.compactMap(BarCell.init(rawValue:))
            self.barCells = decoded.isEmpty ? Self.defaultBarCells : decoded
        } else if let rawInt = defaults.object(forKey: Self.kCells) as? Int, rawInt != 0 {
            var migrated: [BarCell] = []
            if rawInt & (1 << 0) != 0 { migrated.append(.cpu) }
            if rawInt & (1 << 1) != 0 { migrated.append(.mem) }
            if rawInt & (1 << 2) != 0 { migrated.append(.net) }
            if rawInt & (1 << 3) != 0 { migrated.append(.disk) }
            self.barCells = migrated.isEmpty ? Self.defaultBarCells : migrated
        } else {
            self.barCells = Self.defaultBarCells
        }
        self.processCount = (defaults.object(forKey: Self.kCount) as? Int) ?? 10
        self.defaultSort = ProcSort(rawValue: defaults.string(forKey: Self.kSort) ?? "")
            ?? .cpu
        self.launchAtLogin = defaults.bool(forKey: Self.kLogin)
        // Default ON — the brightness step is free (no perf cost) and
        // makes the NET / DISK arrows feel "live."
        self.arrowActivityIndicator = (defaults.object(forKey: Self.kArrowActivity) as? Bool) ?? true
        self.panelHeight = (defaults.object(forKey: Self.kPanelHeight) as? Double).map { max($0, 320) }
        self.panelPinned = defaults.bool(forKey: Self.kPanelPinned)
        self.throughputUnit = ThroughputUnit(rawValue: defaults.string(forKey: Self.kThroughputUnit) ?? "")
            ?? .bytesPerSec
        let d = SeverityThresholds.defaults
        func thr(_ key: String, _ fallback: Double) -> Double {
            (defaults.object(forKey: key) as? Double) ?? fallback
        }
        self.severityThresholds = SeverityThresholds(
            cpuWarn:     thr(Self.kCpuWarn, d.cpuWarn),
            cpuCritical: thr(Self.kCpuCrit, d.cpuCritical))
        let storedWindow = (defaults.object(forKey: Self.kHistoryWindow) as? Double) ?? 60
        self.historyWindowSeconds = min(max(storedWindow, 60), 300)
        let size = UISize(rawValue: defaults.string(forKey: Self.kSize) ?? "") ?? .medium
        self.uiSize = size
        UISize.current = size.factor
        self.keptLeftovers = Set((defaults.object(forKey: Self.kKept) as? [String]) ?? [])
        self.compactGlyph = (defaults.object(forKey: Self.kCompactGlyph) as? Bool) ?? false
        // Before 1.4 this was a switch between processes and apps.
        self.listView = ListView(rawValue: defaults.string(forKey: Self.kListView) ?? "")
            ?? (defaults.bool(forKey: Self.kGroupProcs) ? .apps : .processes)
        self.graphLook = GraphLook(rawValue: defaults.string(forKey: Self.kGraphLook) ?? "") ?? .area
        self.barLook = BarLook(rawValue: defaults.string(forKey: Self.kBarLook) ?? "") ?? .solid
        self.coreLook = CoreLook(rawValue: defaults.string(forKey: Self.kCoreLook) ?? "") ?? .bars
        self.verdictGlow = defaults.bool(forKey: Self.kGlow)
        self.appLimits = defaults.data(forKey: Self.kLimits)
            .flatMap { try? JSONDecoder().decode([AppLimit].self, from: $0) } ?? []
        self.adaptGlyphToDisplay = (defaults.object(forKey: Self.kAdaptToDisplay) as? Bool) ?? true
        if let raw = defaults.object(forKey: Self.kNarrowCells) as? [String] {
            let decoded = raw.compactMap(BarCell.init(rawValue:))
            self.narrowBarCells = decoded.isEmpty ? Self.defaultNarrowBarCells : decoded
        } else {
            self.narrowBarCells = Self.defaultNarrowBarCells
        }
        self.showPerCoreStrip = (defaults.object(forKey: Self.kPerCore) as? Bool) ?? true
        self.showSparklines   = (defaults.object(forKey: Self.kSparklines) as? Bool) ?? true
        self.showCoverageRow  = (defaults.object(forKey: Self.kCoverage) as? Bool) ?? true
        self.showPids = defaults.bool(forKey: Self.kShowPids)
        self.appearance = Appearance(rawValue: defaults.string(forKey: Self.kAppearance) ?? "") ?? .system
        self.hotkey = PanelHotkey(rawValue: defaults.string(forKey: Self.kHotkey) ?? "") ?? .optionCommandM
        self.recordHistory = (defaults.object(forKey: Self.kHistory) as? Bool) ?? true
        let storedPins = (defaults.object(forKey: Self.kPinnedPids) as? [Int]) ?? []
        self.pinnedPids = Set(storedPins.map(Int32.init))
        // An unknown raw value is dropped rather than defaulted, so a section
        // removed in a later build cannot resurrect itself as a phantom.
        let storedExpanded = (defaults.object(forKey: Self.kExpanded) as? [String]) ?? []
        self.sensorSections = Set((defaults.stringArray(forKey: Self.kSensorOpen) ?? []).compactMap(PanelSection.init(rawValue:)))
        self.expandedSections = Set(storedExpanded.compactMap(PanelSection.init(rawValue:)))
        let ad = AlertConfig.defaults
        self.alertConfig = AlertConfig(
            enabled:         (defaults.object(forKey: Self.kAlertsOn) as? Bool) ?? ad.enabled,
            cpuThreshold:    (defaults.object(forKey: Self.kAlertCpu) as? Double) ?? ad.cpuThreshold,
            memThreshold:    (defaults.object(forKey: Self.kAlertMem) as? Double) ?? ad.memThreshold,
            sustainTicks:    (defaults.object(forKey: Self.kAlertTicks) as? Int) ?? ad.sustainTicks,
            cooldownSeconds: (defaults.object(forKey: Self.kAlertCool) as? Double) ?? ad.cooldownSeconds)
    }

    /// idle cadence must be >= open cadence (idle is the always-on budget
    /// tier and should never sample MORE often than the on-demand tier).
    /// If the user picks an invalid combination we lift the smaller one to
    /// match — visible feedback is a brief glyph "—" while the timer
    /// re-baselines.
    private func enforceOrdering() {
        guard !suspendOrdering else { return }
        if idleCadenceSeconds < openCadenceSeconds {
            suspendOrdering = true
            // Lift idle up to match open. Picking the strictly smaller of
            // the two changes felt arbitrary; user intent is "I want more
            // detail," so we honor the bound by raising idle.
            idleCadenceSeconds = openCadenceSeconds
            suspendOrdering = false
        }
    }

    /// Called by AppDelegate after `SMAppService.mainApp.register()` /
    /// `.unregister()` returns, so the UI can show the actual status
    /// the system believes (not just what we asked for).
    public func setLaunchAtLoginStatus(_ status: String) {
        launchAtLoginStatus = status
    }

    /// Turn a bar cell on or off. Enabling appends it at the end (the user
    /// reorders afterward); disabling removes it, but never the last one —
    /// the glyph must always show something.
    public func setBarCell(_ cell: BarCell, enabled: Bool) {
        if enabled {
            if !barCells.contains(cell) { barCells.append(cell) }
        } else if barCells.count > 1 {
            barCells.removeAll { $0 == cell }
        }
    }

    /// The same for the readings kept on a notched display, which follow the
    /// order of the full list.
    public func setNarrowCell(_ cell: BarCell, enabled: Bool) {
        let next = barCells.filter { $0 == cell ? enabled : narrowBarCells.contains($0) }
        if !next.isEmpty { narrowBarCells = next }
    }

    /// Restore the user-tunable preferences to their shipped defaults. Each
    /// assignment writes through via its didSet. Deliberately leaves system
    /// / window state alone: launch-at-login (a real OS registration),
    /// panel height and pin (per-window prefs the user set by direct
    /// manipulation, not in this form).
    public func resetToDefaults() {
        idleCadenceSeconds = 2.0
        openCadenceSeconds = 1.0
        barCells = Self.defaultBarCells
        processCount = 10
        defaultSort = .cpu
        arrowActivityIndicator = true
        throughputUnit = .bytesPerSec
        severityThresholds = .defaults
        alertConfig = .defaults
        pinnedPids = []
        expandedSections = []
        sensorSections = []
        historyWindowSeconds = 60
        uiSize = .medium
        keptLeftovers = []
        compactGlyph = false
        listView = .processes
        appLimits = []
        graphLook = .area
        barLook = .solid
        coreLook = .bars
        verdictGlow = false
        adaptGlyphToDisplay = true
        narrowBarCells = Self.defaultNarrowBarCells
        showPerCoreStrip = true
        showSparklines = true
        showCoverageRow = true
        showPids = false
        appearance = .system
        recordHistory = true
        hotkey = .optionCommandM
    }

    /// Pin or unpin a process by pid (the row's "watch" toggle).
    public func togglePin(_ pid: Int32) {
        if pinnedPids.contains(pid) { pinnedPids.remove(pid) }
        else { pinnedPids.insert(pid) }
    }

    public func toggleSection(_ s: PanelSection) {
        if listView == .sensors { sensorSections.formSymmetricDifference([s]) } else { expandedSections.formSymmetricDifference([s]) }
    }

    /// Nudge a cell one slot toward the front (`up`) or back of the bar.
    /// No-op at the ends. Adjacent swap keeps the index math unambiguous.
    public func moveBarCell(_ cell: BarCell, up: Bool) {
        guard let i = barCells.firstIndex(of: cell) else { return }
        let j = up ? i - 1 : i + 1
        guard barCells.indices.contains(j) else { return }
        barCells.swapAt(i, j)
    }
}

extension SettingsStore {
    /// The list beside the one shown, going round at the ends.
    func stepListView(_ by: Int) {
        let all = ListView.shown, at = all.firstIndex(of: listView) ?? 0
        listView = all[(at + by + all.count) % all.count]
    }

    /// One size up or down, stopping at the largest and the smallest.
    func stepSize(_ by: Int) {
        uiSize = uiSize.moved(by)
    }
}

extension SettingsStore {
    /// "Busy above" as it was last set, for a run that has no settings open.
    nonisolated static var savedBusyGate: Double {
        UserDefaults.standard.object(forKey: kCpuWarn) as? Double ?? SeverityThresholds.defaults.cpuWarn
    }
}
