import SwiftUI

/// What closed sessions left running.
extension PanelRootView {
    var leftBehind: [Leftover] {
        leftovers.found.filter { !settings.keptLeftovers.contains($0.key) }
    }

    /// The last one hidden, until the panel closes, with the way back.
    @ViewBuilder
    private var undoHide: some View {
        if let h = leftovers.hidden, settings.keptLeftovers.contains(h.key) {
            HStack(spacing: 6.pt) {
                Text("\(h.title) hidden").font(DesignTokens.numericFont(size: 10)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4.pt)
                TextAction("Undo", "arrow.uturn.backward") { settings.keptLeftovers.remove(h.key); leftovers.hidden = nil }
            }
            .frame(height: 20.pt)
        }
    }

    /// What closed sessions left running. Absent when there is nothing.
    @ViewBuilder
    var leftoverSection: some View {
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
                            LeftoverRow(item: l, leaving: leftovers.leaving[l.pid] != nil, stayed: leftovers.stayed.contains(l.pid),
                                        keep: { settings.keptLeftovers.insert(l.key); leftovers.hidden = l },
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
                undoHide
            }
            .transition(Motion.arrive)
            .animation(Motion.slow, value: list.map(\.pid))
        } else if leftovers.isHeld {
            VStack(alignment: .leading, spacing: DesignTokens.Space.xs) {
                divider
                HStack {
                    SectionName("LEFT BEHIND", "moon.zzz", .secondary)
                    Spacer()
                    Text(leftovers.hasLooked ? "None" : "Reading").font(DesignTokens.numericFont(size: 11)).foregroundStyle(.secondary)
                }
                .frame(height: 16.pt)
                undoHide
            }
        } else if leftovers.hidden != nil {
            VStack(alignment: .leading, spacing: DesignTokens.Space.xs) { divider; undoHide }
        }
    }
}

/// One process a closed session left, with the two things to do about it.
struct LeftoverRow: View {
    let item: Leftover
    let leaving: Bool
    /// It was asked to quit and did not.
    var stayed = false
    let keep: () -> Void
    let quit: () -> Void
    @State private var over = false

    var body: some View {
        HStack(spacing: 6.pt) {
            Image(systemName: item.symbol).font(.system(size: 10.pt)).foregroundStyle(.tertiary).frame(width: 14.pt)
            Text(item.title).lineLimit(1).truncationMode(.middle).layoutPriority(1)
            if let d = item.detail { RowDetail(text: Text(d)) }
            Spacer(minLength: 2.pt)
            if leaving {
                Text("Quitting").foregroundStyle(.secondary)
            } else {
                if stayed { Text("Did not quit").foregroundStyle(.orange).fixedSize().layoutPriority(2) }
                else { Text(Self.age(item.started)).foregroundStyle(.tertiary).fixedSize().layoutPriority(2) }
                Text(formatBytes(Double(item.bytes))).frame(width: 50.pt, alignment: .trailing)
                IconAction("eye.slash", .secondary, PanelHints.keepLeftover, quiet: true, keep)
                if stayed { ConfirmAction("bolt.circle", .red, PanelHints.forceQuit, armed: PanelHints.forceQuitArmed, quiet: true, quit) }
                else { ConfirmAction("xmark.circle", .orange, PanelHints.quitLeftover, armed: PanelHints.quitLeftoverArmed, quiet: true, quit) }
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

    static func age(_ start: Date, now: Date = Date()) -> String {
        let m = Int(now.timeIntervalSince(start) / 60)
        return m >= 1440 ? "\(m / 1440)d" : m >= 60 ? "\(m / 60)h" : "\(m)m"
    }
}
