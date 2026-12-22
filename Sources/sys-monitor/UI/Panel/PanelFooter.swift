import SwiftUI

/// The hint line's neighbours: load, buttons, own cost and the grip.
extension PanelRootView {
    /// htop-style load + uptime footer line. Load is threads, not a
    /// percentage; near the core count means saturated.
    @ViewBuilder
    var loadLine: some View {
        if let l = store.snapshot.loadAverage {
            Text(String(format: "load %.2f %.2f %.2f · up %@",
                        l.one, l.five, l.fifteen, Self.uptimeShort(l.uptimeSeconds)))
                .font(DesignTokens.numericFont(size: 10))
                .foregroundStyle(Color.secondary.opacity(0.85))
                .frame(maxWidth: .infinity, alignment: .leading)
                .explain(PanelHints.load(cores: ProcessInfo.processInfo.activeProcessorCount))
        }
    }

    /// Seconds → a compact "3d 4h" / "5h 12m" / "8m" uptime string.
    static func uptimeShort(_ seconds: TimeInterval) -> String {
        let s = Int(seconds)
        let d = s / 86_400, h = (s % 86_400) / 3_600, m = (s % 3_600) / 60
        if d > 0 { return "\(d)d \(h)h" }
        if h > 0 { return "\(h)h \(m)m" }
        return "\(m)m"
    }

    var footer: some View {
        HStack(spacing: DesignTokens.Space.s) {
            footerButton("gearshape", help: PanelHints.openSettings) { onShowSettings() }
            footerButton(diagnosis.symbol, tint: diagnosis == .copied ? .green : .secondary, help: diagnosis.says) {
                copyDiagnosis()
            }
            .disabled(diagnosis == .reading)
            footerButton("waveform.path.ecg", help: PanelHints.openActivityMonitor) {
                openActivityMonitor()
            }
            Spacer()
            selfCostReadout
            Spacer()
            footerButton("power", tint: .red, help: PanelHints.quit) { NSApp.terminate(nil) }
        }
    }

    /// The height-drag target. 12 pt tall, three times AppKit's own resize
    /// edge, with a visible bar so it reads as a control rather than as an
    /// invisible strip a person has to discover.
    var resizeGrip: some View {
        ZStack {
            Color.primary.opacity(gripHover ? 0.06 : 0.001)
            Capsule()
                .fill(Color.primary.opacity(gripHover ? 0.45 : 0.22))
                .frame(width: 34.pt, height: 3.pt)
        }
        .frame(height: 12.pt)
        .contentShape(Rectangle())
        .onHover { h in
            gripHover = h
            if h { NSCursor.resizeUpDown.push() } else { NSCursor.pop() }
        }
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { v in onResizeDrag?(v.translation.height) }
                .onEnded { _ in onResizeEnd?() }
        )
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

    func footerButton(_ icon: String, tint: Color = .secondary,
                              help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13.pt, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 26.pt, height: 22.pt)
                .background(RoundedRectangle(cornerRadius: 5.pt).fill(tint.opacity(0.10)))
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(help)
        .explain(help)
    }
}
