import AppKit
import SwiftUI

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
                // An opened row is shown whole, once it has its height.
                .onChange(of: expandedPids) { [old = expandedPids] now in
                    guard let opened = now.subtracting(old).first else { return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + Motion.slowTime) {
                        withAnimation(Motion.fast) { proxy.scrollTo(opened) }
                    }
                }
                // A search starts on its best match, and gives back the row
                // that was selected before it.
                .onChange(of: panelState.search) { [old = panelState.search] new in
                    if old.isEmpty { beforeSearch = panelState.selected }
                    panelState.selected = new.isEmpty ? beforeSearch : list.rows.first?.pid
                    // From the top, or from the row it goes back to.
                    DispatchQueue.main.async {
                        if let to = panelState.selected ?? list.rows.first?.pid { proxy.scrollTo(to) }
                    }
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
                    if panelState.seen { ProcessSkeleton() } else { Color.clear.frame(minHeight: 200.pt) }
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
                // What is still opening stays inside its card.
                .clipShape(RoundedRectangle(cornerRadius: 6.pt))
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
            // A long name leaves room for the project it belongs to.
            ProcessRows.text(p.title, panelState.search)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: p.members <= 1 && p.title.count >= 18 && p.identity?.detail != nil ? 118.pt : nil, alignment: .leading)
                .layoutPriority(1)
            if let detail = p.identity?.detail {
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
                let chip = Text(":\(String(port))")
                    .font(DesignTokens.numericFont(size: 9)).foregroundStyle(DesignTokens.netTint)
                    .padding(.horizontal, 4.pt).padding(.vertical, 1.pt)
                    .background(Capsule().fill(DesignTokens.netTint.opacity(0.13)))
                    .fixedSize()
                    .explain(Ports.says(ports.ports(of: p)))
                // An app or project goes by its name, so there the port gives way.
                if p.members > 1 { Readable(least: .infinity) { chip }.clipped() } else { chip }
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

/// The process list before its first reading: rows at the real height and the
/// real column positions, with a bar where each value will go.
///
/// A first reading takes about half a second, and a wait that short gets
/// nothing, so the rows fade in only if it runs past a second (a loaded Mac,
/// a wake from sleep). They pulse unless the Mac asks for reduced motion.
struct ProcessSkeleton: View {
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
