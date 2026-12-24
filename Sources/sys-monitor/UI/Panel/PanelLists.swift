import SwiftUI

/// The lists: which one, the find box, the order, and what fills them.
extension PanelRootView {
    /// The rest of what is known about the parts the Sensors tab draws.
    private var sensorLevels: SensorReading.Levels { .init(store.snapshot, unit: settings.throughputUnit) }

    var processSection: some View {
        let list = rowMaker.answer(rowRequest, from: store.snapshot.processes)
        return VStack(alignment: .leading, spacing: DesignTokens.Space.xs) {
            TintTabs(tabs: viewTabs, selection: Binding(get: { view }, set: { settings.listView = $0 }), fills: true, stacked: true)
            // One gives way to the other in the same place.
            ZStack(alignment: .top) {
                switch view {
                case .safeguard: SafeguardView(model: safeguard) { (onShowSafeguard ?? onShowSettings)() }.transition(Motion.swap)
                case .mine:      MineView(model: mine, known: mine.jobs(from: store.snapshot.processes, generation: store.snapshot.processGeneration)).transition(Motion.swap)
                case .sensors:
                    let levels = sensorLevels
                    SensorsView(model: sensors, isSeen: panelState.seen, size: UISize.current)
                        .equatable()
                        .onAppear { sensors.levels = levels }
                        .onChange(of: levels) { sensors.levels = $0 }
                        .transition(Motion.swap)
                default:         rowsBelow(list).transition(Motion.swap)
                }
            }
            .animation(Motion.slow, value: view)
            .animation(Motion.slow, value: findShown)
        }
        // The marker sits at the foot of the section, over the empty end of the
        // coverage line, so it never covers a row and the filter box in the
        // header keeps its width.
        .overlay(alignment: .bottomTrailing) {
            if slowRefresh, view.hasRows {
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
            letGo()
            // What was found then holds still, so Return opens the row that
            // was lit when it was pressed.
            guard !panelState.search.isEmpty else { panelState.shownSearch = ""; return }
            DispatchQueue.main.async {
                let found = rowMaker.answer(rowRequest, from: store.snapshot.processes).rows.map(\.pid)
                keyFrozenPids = found.isEmpty ? nil : found
                panelState.selected = found.first
                panelState.shownSearch = panelState.search
                keyPresses += 1
            }
        }
        // Rows hold still under the arrow keys too, until five seconds after
        // the last press. Otherwise the next row down is a different one.
        .onReceive(panelState.keys) { _ in
            if keyFrozenPids == nil, !list.rows.isEmpty { keyFrozenPids = list.rows.map(\.pid) }
            keyPresses += 1
        }
        .task(id: keyPresses) {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            if !Task.isCancelled { keyFrozenPids = nil }
        }
        // Esc may have come first.
        .onChange(of: panelState.findRequests) { _ in if panelState.finding { openFind() } }
        .onChange(of: sortBy) { _ in letGo() }
        .onChange(of: view) { _ in letGo() }
    }

    /// Ranks the rows afresh.
    private func letGo() { hoverFrozenPids = nil; keyFrozenPids = nil }

    /// The find box when it is open, the order, the rows, and how many there are.
    private func rowsBelow(_ list: ProcessRows.Answer) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Space.xs) {
            if findShown { searchField.transition(Motion.arrive) }
            // Each tab carries its own metric's level, so the row is a small
            // reading of the Mac as well as a way to sort.
            HStack(spacing: DesignTokens.Space.xs) {
            TintTabs(tabs: availableSorts.map { s in
                .init(id: s, label: s.segmentLabel, symbol: s.symbol, tint: ProcessList.tint(s),
                      level: level(of: s), hint: sortHint(s))
            }, selection: Binding(get: { sortBy }, set: { setSortBy($0) }), fills: true)
                IconAction("magnifyingglass", findShown ? .accentColor : .secondary, findShown ? PanelHints.closeFind : PanelHints.openFind) {
                    if findShown { panelState.endFind() } else { openFind() }
                }
            }
            ProcessList(metric: store.snapshot.processes, list: list, sortBy: sortBy,
                        expandedPids: $expandedPids, triedLookup: $triedLookup,
                        pidPath: $pidPath, pidIcon: $pidIcon, ports: ports)
                .onHover { over in
                    // The panel often opens under the pointer, before there is
                    // an order to hold. Holding an empty one would keep the
                    // list empty for as long as the pointer stays.
                    let pids = over ? list.rows.map(\.pid) : []
                    hoverFrozenPids = pids.isEmpty ? nil : pids
                }
            coverageRow(list)
        }
    }

    var findShown: Bool { panelState.findShown }

    /// Shows the find box and puts the keyboard in it, from any list.
    func openFind() {
        if !view.hasRows { settings.listView = .processes }
        panelState.finding = true
        // It has to be there before it can take the keyboard.
        DispatchQueue.main.async { searching = true }
    }

    var viewTabs: [TintTab<ListView>] {
        let tint = ProcessList.tint(sortBy)
        var tabs: [TintTab<ListView>] = ListView.allCases.filter(\.hasRows).map {
            .init(id: $0, label: $0.displayName, symbol: $0.symbol, tint: tint, hint: $0.hint)
        }
        if Safeguard.exists {
            // It lights up by itself only when something is about to be stopped.
            let soon = safeguard.pending.first
            tabs.append(.init(id: .safeguard, label: "Safeguard", symbol: soon == nil ? ListView.safeguard.symbol : "exclamationmark.shield.fill",
                              tint: soon == nil ? .green : .red, alarm: soon != nil,
                              hint: soon.map { "\($0.event.name) is about to be stopped" } ?? PanelHints.safeguard))
        }
        if let m = mine.state {
            // Its colour stays while it is on, and its foot runs down with the time left.
            let left = m.until.map { end in Double(max(end - mine.now, 0)) / Double(max(end - (m.from ?? mine.now), 1)) }
            tabs.append(.init(id: .mine, label: "Mine", symbol: m.on ? "person.fill.checkmark" : ListView.mine.symbol, tint: MineView.tint,
                              level: m.on ? left ?? 1 : nil, alarm: m.on, hint: PanelHints.mine))
        }
        if ListView.shown.contains(.sensors) {
            tabs.append(.init(id: .sensors, label: "Sensors", symbol: ListView.sensors.symbol, tint: .orange, hint: PanelHints.sensors))
        }
        return tabs
    }

    var searchField: some View {
        HStack(spacing: 4.pt) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 10.pt))
                .foregroundStyle(.tertiary)
            TextField("Name, :port or >5:cpu", text: $panelState.search)
                .textFieldStyle(.plain)
                .font(DesignTokens.numericFont(size: 11))
                .focused($searching)
                // Left empty, it goes away again.
                .onChange(of: searching) { on in if !on, panelState.search.isEmpty { panelState.finding = false } }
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

    var rowRequest: ProcessRows.Request {
        .init(generation: store.snapshot.processGeneration, sort: sortBy, search: panelState.search,
              view: view, ports: ports.byPid, pins: settings.pinnedPids, limit: settings.processCount,
              held: hoverFrozenPids ?? keyFrozenPids)
    }

    /// A dim line saying the list is a slice: the first N of M that match.
    @ViewBuilder
    func coverageRow(_ list: ProcessRows.Answer) -> some View {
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
            .foregroundStyle(.secondary)
            .padding(.top, 2.pt)
            .overlay(alignment: .top) {
                Rectangle().fill(Color.secondary.opacity(0.15)).frame(height: 0.5)
            }
            .explain(PanelHints.coverage)
        }
    }

    var processesMeasuring: Bool {
        if case .measuring = store.snapshot.processes { return true }
        return false
    }

    /// Drop per-pid UI caches whose process is no longer present. Without
    /// this, a panel left open across many process churns would keep
    /// retained NSImages and Strings for every pid it ever saw.
    func prunePerPidState(livePids: Set<Int32>) {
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

    var availableSorts: [SettingsStore.ProcSort] {
        Self.pickerSorts(perProcessNet: store.snapshot.perProcessNetAvailable)
    }

    /// Which sorts the segmented control offers. NET appears only when the
    /// per-process monitor is available, so this is 4 or 5 entries.
    static func pickerSorts(perProcessNet: Bool) -> [SettingsStore.ProcSort] {
        SettingsStore.ProcSort.allCases.filter { s in
            s != .net || perProcessNet
        }
    }

    /// How high a metric is now, 0 to 1, on the scale its own graph uses.
    func level(of s: ProcSort) -> Double? {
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
    func sortHint(_ s: ProcSort) -> String {
        guard case .ok(let all) = store.snapshot.processes,
              let top = all.max(by: { ProcessRows.value($0, s) < ProcessRows.value($1, s) }),
              ProcessRows.value(top, s) > 0 else { return PanelHints.sortPicker }
        return "Sort by \(s.displayName.lowercased().replacingOccurrences(of: "cpu", with: "CPU")): \(top.title) is first"
    }

    /// Watts for the process column. Most processes sit well under a watt,
    /// so a single "0.0 W" for everything would rank rows the reader cannot
    /// tell apart; milliwatts below 1 W keeps the column discriminating.
    static func formatWatts(_ w: Double) -> String {
        if w < 1 { return String(format: "%.0fmW", w * 1000) }
        return String(format: "%.2fW", w)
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

extension SensorReading.Levels {
    /// What the rest of the app already knows of the Mac just now.
    init(_ s: MetricsSnapshot, unit: ThroughputUnit) {
        let bare = { (v: Double) in formatBps(v, unit: unit).trimmingCharacters(in: .whitespaces) }
        self.init(charge: s.battery?.percent, isPluggedIn: s.battery?.onAC)
        if case .ok(let m) = s.memory, m.totalBytes > 0 { memory = Double(m.usedBytes) / Double(m.totalBytes) }
        if let d = s.diskSpace, d.totalBytes > 0 { (storage, free) = (1 - Double(d.freeBytes) / Double(d.totalBytes), formatDisk(d.freeBytes)) }
        if case .ok(let t) = s.disk { (read, written) = (bare(t.inPerSec), bare(t.outPerSec)); (diskIn, diskOut) = (t.inPerSec, t.outPerSec) }
        nets = Dictionary(s.perInterfaceNet.map { ($0.name, $0.inPerSec + $0.outPerSec) }, uniquingKeysWith: +)
        if case .ok(let c) = s.cpu { cores = c.perCore }
        if case .ok(let m) = s.memory { pools = .init(app: Double(m.pools.appBytes), wired: Double(m.pools.wiredBytes), squeezed: Double(m.pools.compressedBytes), all: Double(max(m.totalBytes, 1))) }
        if case .ok(let p) = s.power { (neural, graphicsWatts) = (p.aneWatts, p.gpuWatts) }
    }
}
