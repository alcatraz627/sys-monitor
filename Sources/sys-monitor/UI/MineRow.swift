import SwiftUI

/// The Mine switch, over the lists: off, on for an hour, or on until it is
/// turned off, with the time left beside its name.
struct MineRow: View {
    @ObservedObject var model: MineModel

    var body: some View {
        if let m = model.state {
            HStack(spacing: 6.pt) {
                Image(systemName: m.on ? "person.fill.checkmark" : "person.fill")
                    .font(.system(size: 11.pt, weight: .semibold)).foregroundStyle(m.on ? Color.teal : .secondary).frame(width: 18.pt)
                Text("Mine").font(.system(size: 11.pt, weight: .semibold)).fixedSize()
                detail(m).font(DesignTokens.numericFont(size: 10)).lineLimit(1)
                Spacer(minLength: 4.pt)
                TintTabs(tabs: [.init(id: Mine.Choice.off, label: "Off", tint: .secondary, hint: PanelHints.mineOff),
                                .init(id: .hour, label: "1 hour", tint: .teal, hint: PanelHints.mineHour),
                                .init(id: .on, label: "On", tint: .teal, hint: PanelHints.mineOn)],
                         selection: Binding(get: { m.choice }, set: { model.choose($0) }))
                    .disabled(model.busy)
            }
            .explain(PanelHints.mine)
            .animation(Motion.slow, value: m)
            .transition(Motion.arrive)
        }
    }

    @ViewBuilder private func detail(_ m: Mine) -> some View {
        if let p = model.problem {
            Text(p).foregroundStyle(.orange)
        } else {
            // A long name gives way, never the figure after it.
            HStack(spacing: 0) {
                Text(m.says(now: model.now)).truncationMode(.tail)
                if m.on, m.slowed > 0 { Text(" \u{00B7} \(m.slowed) slowed").fixedSize().layoutPriority(1) }
            }
            .foregroundStyle(.secondary)
        }
    }
}

extension Mine {
    /// How it stands, in a few words. Nothing when it is off with nothing set for later.
    func says(now: Int) -> String {
        guard on else { return booked.map { "From \(DayDetail.clock($0.from, days: false))" } ?? "" }
        let left = until.map { max($0 - now, 0) }.map { $0 >= 60 ? "\(DayDetail.duration(Double($0))) left" : "Ending" }
        return [startedBy, left].compactMap { $0 }.joined(separator: " \u{00B7} ")
    }
}
