import SwiftUI

/// How the Mac is and what is paused: the top of the panel.
extension PanelRootView {
    /// Says what is paused for as long as anything is.
    @ViewBuilder var pausedStrip: some View {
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
    var daySection: some View {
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

    var verdict: Verdict {
        var load: Double?
        if case .ok(let c) = store.snapshot.cpu { load = c.overall }
        return Verdict.make(cpu: cpuSeverity, memory: memSeverity, utilisation: load,
                            users: store.snapshot.apps, heat: store.snapshot.heat, memoryIsRead: { if case .ok = store.snapshot.memory { return true }; return false }())
    }

    var pinButton: some View {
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
}
