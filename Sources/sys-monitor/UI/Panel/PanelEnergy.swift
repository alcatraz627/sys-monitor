import SwiftUI

/// The battery and the watts.
extension PanelRootView {
    /// Energy row: battery state on the left (laptops; from the public
    /// power-sources API), IOReport package watts on the right (when the
    /// private framework resolved). Either half is independently optional
    /// — the row shows if battery is present OR power is available.
    var energyRow: some View {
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
    var batteryElement: some View {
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

    static func batteryGlyph(_ b: BatterySample) -> String {
        if b.charging || (b.onAC && !b.charged) { return "battery.100.bolt" }
        switch b.percent {
        case ..<13:  return "battery.0"
        case ..<38:  return "battery.25"
        case ..<63:  return "battery.50"
        case ..<88:  return "battery.75"
        default:     return "battery.100"
        }
    }

    static func batteryTint(_ b: BatterySample) -> Color {
        if b.charging || b.charged { return .green }
        return b.severity == .normal ? .secondary : DesignTokens.severityColor(b.severity)
    }

    static func batteryHelp(_ b: BatterySample) -> String {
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

    func powerCell(_ label: String, _ watts: Double) -> some View {
        HStack(spacing: 3.pt) {
            Text(label).foregroundStyle(.tertiary)
            Text(String(format: "%.2f W", watts)).foregroundStyle(.secondary)
        }
        .font(DesignTokens.numericFont(size: 11))
        .explain(PanelHints.power)
    }
}
