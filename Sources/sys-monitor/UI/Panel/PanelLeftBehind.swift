import SwiftUI

/// What closed sessions left running.
extension PanelRootView {
    var leftBehind: [Leftover] {
        leftovers.found.filter { !settings.keptLeftovers.contains($0.key) }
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
}

/// One process a closed session left, with the two things to do about it.
struct LeftoverRow: View {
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
