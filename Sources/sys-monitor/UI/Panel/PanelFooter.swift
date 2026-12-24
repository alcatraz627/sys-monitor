import SwiftUI

/// The hint line's neighbours: load, buttons, own cost and the grip.
extension PanelRootView {
    /// What this Mac carries, and what of it is this app: htop-style load and
    /// uptime at one end, our own cost at the other. Load is threads, not a
    /// percentage; near the core count means saturated.
    var loadLine: some View {
        HStack(spacing: DesignTokens.Space.s) {
            if let l = store.snapshot.loadAverage {
                Text("load \([l.one, l.five, l.fifteen].map(Self.loadShort).joined(separator: " ")) · up \(Self.uptimeShort(l.uptimeSeconds))")
                    .font(DesignTokens.numericFont(size: 10))
                    .foregroundStyle(Color.secondary.opacity(0.85))
                    .lineLimit(1)
                    .explain(PanelHints.load(cores: ProcessInfo.processInfo.activeProcessorCount))
            }
            Spacer(minLength: 0)
            selfCostReadout.fixedSize()
        }
    }

    /// Two decimals say nothing once the figure has two digits before them.
    static func loadShort(_ load: Double) -> String { String(format: load < 9.995 ? "%.2f" : load < 99.95 ? "%.1f" : "%.0f", load) }

    /// Seconds → a compact "3d 4h" / "5h 12m" / "8m" uptime string.
    static func uptimeShort(_ seconds: TimeInterval) -> String {
        let s = Int(seconds)
        let d = s / 86_400, h = (s % 86_400) / 3_600, m = (s % 3_600) / 60
        if d > 0 { return "\(d)d \(h)h" }
        if h > 0 { return "\(h)h \(m)m" }
        return "\(m)m"
    }

    var footer: some View {
        HStack(spacing: 4.pt) {
            FootAction("gearshape", PanelHints.openSettings, .turn, [.blue, .indigo]) { onShowSettings() }
            // The colours its heat is drawn in, cool to hot.
            FootAction(SettingsPage.mac.kit.symbol, PanelHints.openMac, .tilt, [.cyan, .yellow, .orange, .red]) { (onShowMac ?? onShowSettings)() }
            FootAction(diagnosis.symbol, diagnosis.says, .lift, [.purple, .pink], tint: diagnosis == .copied ? .green : nil) { copyDiagnosis() }
                .disabled(diagnosis == .reading)
            FootAction("waveform.path.ecg", PanelHints.openActivityMonitor, .beat, [.green, .mint]) { openActivityMonitor() }
            Spacer(minLength: 0)
            FootAction("power", PanelHints.quit, .ring, [.red, .orange]) { NSApp.terminate(nil) }
        }
        // The first icon stands under the first letter of the lines above it.
        .padding(.horizontal, -5.pt)
    }

    /// The mark that says the panel's foot can be dragged. The window's edge
    /// takes the press (`DropPanel.edge`), here and in the room under it.
    var resizeGrip: some View {
        ZStack {
            Color.primary.opacity(gripHover ? 0.06 : 0.001)
            Capsule()
                .fill(Color.primary.opacity(gripHover ? 0.45 : 0.22))
                .frame(width: 34.pt, height: 3.pt)
        }
        .frame(height: 12.pt)
        .contentShape(Rectangle())
        .onHover { gripHover = $0 }
        .explain(PanelHints.grip)
        .accessibilityLabel(PanelHints.grip)
    }

    /// Launch Activity Monitor, resolved by bundle id with a path fallback.
    /// Both lookups are non-blocking and `openApplication` is async with an
    /// error-ignoring completion handler, so a missing/failed launch is a
    /// silent no-op — never a hang or a crash.
    func openActivityMonitor() {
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
    func copyDiagnosis() {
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

    enum DiagnosisState {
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
    var selfCostReadout: some View {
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
    var selfSample: ProcSample? {
        guard case .ok(let procs) = store.snapshot.processes else { return nil }
        let me = ProcessInfo.processInfo.processIdentifier
        return procs.first { $0.pid == me }
    }
}

/// One thing to press at the panel's foot: a plain icon that comes alive under
/// the pointer, in its own colours and with a movement of its own.
struct FootAction: View {
    /// A gear turns, the Mac tilts as the 3D one does, a sheet lifts off, a
    /// heartbeat runs through, and a ring leaves the power sign.
    enum Flair { case turn, tilt, lift, beat, ring }

    /// The button drawn as if the pointer were on it, for the render probe, which has none.
    final class Pose: ObservableObject { @MainActor static let shared = Pose(); @Published var symbol: String? }

    let symbol: String, hint: String, flair: Flair, hues: [Color], tint: Color?, run: () -> Void
    @State private var over = false
    @ObservedObject private var pose = Pose.shared
    init(_ symbol: String, _ hint: String, _ flair: Flair, _ hues: [Color], tint: Color? = nil, _ run: @escaping () -> Void) {
        self.symbol = symbol; self.hint = hint; self.flair = flair; self.hues = hues; self.tint = tint; self.run = run
    }

    private var on: Bool { over || pose.symbol == symbol }
    private var glow: LinearGradient { LinearGradient(colors: hues, startPoint: .leading, endPoint: .trailing) }
    private var icon: some View { Image(systemName: symbol).font(.system(size: 13.pt, weight: .medium)) }

    var body: some View {
        Button(action: run) {
            face
                .frame(width: 27.pt, height: 23.pt)
                .background(
                    RoundedRectangle(cornerRadius: 7.pt).fill(glow).opacity(on ? 0.18 : 0)
                        .overlay(RoundedRectangle(cornerRadius: 7.pt).strokeBorder(glow, lineWidth: 0.75).opacity(on ? 0.55 : 0))
                        .scaleEffect(on ? 1 : 0.72)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .onHover { over = $0 }
        .animation(Motion.flourish, value: on)
        .accessibilityLabel(hint)
        .explain(hint)
    }

    /// Plain and coloured lie over each other, so one fades into the other.
    private var face: some View {
        ZStack {
            icon.foregroundStyle(tint ?? .secondary).opacity(on && tint == nil ? (flair == .beat ? 0.35 : 0) : 1)
            if tint == nil {
                icon.foregroundStyle(glow)
                    .mask(alignment: .leading) {
                        // The heartbeat is drawn from left to right; the others are there at once.
                        Rectangle().scaleEffect(x: on || flair != .beat ? 1 : 0, anchor: .leading)
                            .animation(on ? Motion.pulse : nil, value: on)
                    }
                    .opacity(on ? 1 : 0)
                    .shadow(color: (hues.last ?? .clear).opacity(on ? 0.7 : 0), radius: 5.pt)
            }
            if flair == .ring {
                Circle().stroke(glow, lineWidth: 1).frame(width: 15.pt, height: 15.pt)
                    .scaleEffect(on ? 1.75 : 0.8).opacity(on ? 0 : 0.9).opacity(on ? 1 : 0)
                    .animation(on ? Motion.ripple : nil, value: on)
            }
        }
        .rotationEffect(.degrees(!on ? 0 : flair == .turn ? 60 : flair == .lift ? -7 : 0))
        .rotation3DEffect(.degrees(on && flair == .tilt ? -32 : 0), axis: (x: 0.35, y: 1, z: 0), perspective: 0.7)
        .offset(y: on && flair == .lift ? -1.5.pt : 0)
        .scaleEffect(on ? 1.14 : 1)
    }
}
