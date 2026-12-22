import AppKit
import SwiftUI

/// Detail row shown beneath an expanded process. Path is supplied by the
/// parent list (which caches it shared with the row's icon), so this view
/// holds no per-process state of its own.
struct ExpandedRow: View {
    @EnvironmentObject var settings: SettingsStore
    let process: ProcSample
    let path: String?
    let all: [ProcSample]
    @ObservedObject var ports: PortModel
    @ObservedObject private var paused = PauseModel.shared
    private var pid: Int32 { process.pid }
    /// What the safeguard would do with it, asked once when the row opens.
    @State private var verdict: String?
    /// Nil when it must not be paused.
    @State private var canPause = false

    /// Which signal the user is one click away from sending; nil when no
    /// confirm is pending. Two-step inline confirm instead of a modal —
    /// a modal on a nonactivating panel is awkward, and the morphing
    /// button keeps the destructive action under the same cursor.
    @State private var confirmingSignal: Int32?
    /// One-line outcome of the last signal attempt ("asked to quit",
    /// "no permission — command copied", …).
    @State private var killFeedback: String?

    /// One-shot process biography (owner, threads, uptime, parent),
    /// fetched when the row expands — never on the sampling tick.
    @State private var details: ProcessIntrospection.Details?

    /// Indent aligns the row's content with the parent's name column —
    /// 10pt chevron + the standard inter-cell gap.
    private var leadingIndent: CGFloat { 10 + DesignTokens.Space.s }

    var body: some View {
        VStack(alignment: .leading, spacing: 4.pt) {
            if process.members > 1 { membersList }
            // A project has no one program, so it has no path to show.
            if process.canSignal || killFeedback != nil {
            // Kill feedback temporarily replaces the path line rather
            // than appending below it: the path is the least useful info
            // in the seconds after a kill attempt, and swapping in place
            // keeps the row height stable (no layout jump under the
            // cursor). Reverts automatically; a successful kill usually
            // removes the whole row first anyway.
            HStack(spacing: 4.pt) {
                if let feedback = killFeedback {
                    Image(systemName: "info.circle")
                        .font(.system(size: 10.pt))
                        .foregroundStyle(.secondary)
                    Text(feedback)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .font(DesignTokens.numericFont(size: 10))
                        .foregroundStyle(.secondary)
                        .explain(feedback)
                } else {
                    Image(systemName: "folder")
                        .font(.system(size: 10.pt))
                        .foregroundStyle(.tertiary)
                    pathText
                }
            }
            }
            HStack(spacing: 6.pt) {
                // Pin/unpin: keep this process at the top of the list
                // regardless of its rank ("watch this one").
                let pinned = settings.pinnedPids.contains(pid)
                iconButton(pinned ? "pin.fill" : "pin",
                           tint: pinned ? .accentColor : .secondary,
                           help: pinned ? PanelHints.unpinRow : PanelHints.pinRow) {
                    settings.togglePin(pid)
                }
                // Icon-only, semantically tinted — the colour and glyph
                // carry the meaning, the footer status line carries the
                // words on hover (same idiom as the rest of the panel).
                // Focus only for `.regular` apps. A bare `!= nil` check is
                // NOT enough: NSRunningApplication is non-nil for faceless
                // `.accessory`/`.prohibited` agents too, and `.activate` on
                // a non-activatable agent can block the main thread — the
                // FB-1 freeze (UniversalControl). Same `.regular` gate the
                // kill path uses for `terminate()`.
                if NSRunningApplication(processIdentifier: pid)?.activationPolicy == .regular {
                    iconButton("arrow.up.forward.app", tint: .accentColor,
                               help: PanelHints.bringToFront) {
                        NSRunningApplication(processIdentifier: pid)?
                            .activate(options: [.activateAllWindows])
                    }
                }
                // Two-step kill: first click arms (glyph fills + reddens),
                // second within 3 s sends. EPERM falls back to copying the
                // shell command. Fixed frames so arming never shifts a
                // neighbour under the cursor.
                if process.canSignal {
                killIconButton(sig: SIGTERM, armed: "stop.circle", fired: "stop.circle.fill",
                               tint: .orange, help: PanelHints.terminate,
                               confirmHelp: PanelHints.terminateArmed)
                killIconButton(sig: SIGKILL, armed: "bolt.circle", fired: "bolt.circle.fill",
                               tint: .red, help: PanelHints.forceQuit,
                               confirmHelp: PanelHints.forceQuitArmed)
                }
                if paused.isPaused(process) {
                    iconButton("play.fill", tint: .green, help: PanelHints.resume) { paused.resume(process) }
                } else if canPause {
                    ConfirmAction("pause.fill", .orange, PanelHints.pause, armed: PanelHints.pauseArmed) {
                        if !paused.pause(process, in: all) {
                            killFeedback = "could not be paused"
                            scheduleFeedbackRevert()
                        }
                    }
                }
                LimitButton(process: process)
                if let p = path, process.canSignal {
                    iconButton("doc.on.doc", tint: .secondary, help: PanelHints.copyPath) {
                        let pb = NSPasteboard.general
                        pb.clearContents(); pb.setString(p, forType: .string)
                    }
                    iconButton("magnifyingglass", tint: .secondary, help: PanelHints.reveal) {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)])
                    }
                }
                Spacer()
            }
            // Detail lines, each anchored by a leading glyph so the eye
            // chunks them by kind (gestalt: a consistent leading edge of
            // similar marks reads as a scannable column). Distinct gray
            // levels separate the three kinds without adding colour noise.
            if case let held = ports.ports(of: process), !held.isEmpty {
                detailLine("network", Ports.says(held), tint: .secondary)
            }
            if process.canSignal, let v = verdict { detailLine("shield", v, tint: .secondary) }
            if process.canSignal, let d = details {
                detailLine("person", identityLine(d), tint: .secondary)
                if let activity = activityLine(d) {
                    detailLine("gauge.medium", activity, tint: .secondary)
                }
            }
        }
        .padding(.leading, leadingIndent)
        .padding(.vertical, 6.pt)
        .padding(.trailing, DesignTokens.Space.s)
        .task(id: pid) {
            details = ProcessIntrospection.details(for: pid)
            canPause = Pauser.plan(for: process, in: all) != nil
            guard process.members == 1, Safeguard.tool != nil, !process.isRestricted else { return }
            let id = pid
            verdict = await Task.detached(priority: .utility) {
                (try? Safeguard.run(["explain", String(id), "--json"]).get()).flatMap(Safeguard.verdict)
            }.value
        }
    }

    /// What the row adds up, largest first.
    private var membersList: some View {
        let ids = Set(process.memberPids)
        let mine = all.filter { ids.contains($0.pid) }.sorted { ($0.memBytes, $1.pid) > ($1.memBytes, $0.pid) }
        return VStack(spacing: 1.pt) {
            ForEach(mine.prefix(7), id: \.pid) { m in
                HStack(spacing: 5.pt) {
                    Text(m.title).lineLimit(1).truncationMode(.middle).layoutPriority(1)
                    if let d = m.identity?.detail { RowDetail(text: Text(d)) }
                    Spacer(minLength: 2.pt)
                    Text(String(format: "%.1f%%", m.cpu * 100)).foregroundStyle(.secondary).frame(width: 46.pt, alignment: .trailing)
                    Text(formatBytes(Double(m.memBytes))).foregroundStyle(.secondary).frame(width: 50.pt, alignment: .trailing)
                }
                .explain([m.title, m.identity?.detail, "pid \(m.pid)"].compactMap { $0 }.joined(separator: ", "))
            }
            if mine.count > 7 {
                Text("and \(mine.count - 7) smaller").foregroundStyle(.tertiary).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .font(DesignTokens.numericFont(size: 10))
        .padding(.bottom, 2.pt)
    }

    /// One info line: a dim leading glyph + text. The glyph gives the
    /// line a recognisable "kind" marker at a fixed left edge.
    private func detailLine(_ icon: String, _ text: String, tint: Color) -> some View {
        HStack(spacing: 5.pt) {
            Image(systemName: icon)
                .font(.system(size: 9.pt))
                .foregroundStyle(.tertiary)
                .frame(width: 11.pt)
            Text(text)
                .lineLimit(1)
                .truncationMode(.middle)
                .font(DesignTokens.numericFont(size: 10))
                .foregroundStyle(tint)
        }
        // The line truncates, so the hint holds all of it.
        .explain(text)
    }

    /// Square icon action button: tinted glyph, faint same-tint chip,
    /// words deferred to the hover status line. No persistent text.
    private func iconButton(_ icon: String, tint: Color, help: String,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12.pt, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 22.pt, height: 20.pt)
                .background(RoundedRectangle(cornerRadius: 4.pt).fill(tint.opacity(0.12)))
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(help)
        .explain(help)
    }

    /// Kill variant with the two-step arm/fire interaction folded into
    /// the glyph: idle shows the outline icon, armed shows the filled
    /// icon on a stronger chip. Same fixed frame in both states.
    private func killIconButton(sig: Int32, armed: String, fired: String,
                                tint: Color, help: String, confirmHelp: String) -> some View {
        let confirming = confirmingSignal == sig
        return Button(action: {
            if confirming { confirmingSignal = nil; performKill(sig) }
            else {
                confirmingSignal = sig; killFeedback = nil
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    if confirmingSignal == sig { confirmingSignal = nil }
                }
            }
        }) {
            Image(systemName: confirming ? fired : armed)
                .font(.system(size: 12.pt, weight: confirming ? .bold : .medium))
                .foregroundStyle(confirming ? .white : tint)
                .frame(width: 22.pt, height: 20.pt)
                .background(RoundedRectangle(cornerRadius: 4.pt)
                    .fill(confirming ? tint.opacity(0.85) : tint.opacity(0.12)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(confirming ? confirmHelp : help)
        .explain(confirming ? confirmHelp : help)
    }

    /// Path rendered as two segments: directory (head-truncated) + basename
    /// (always visible). Lets the user see the binary name at the right
    /// even when the folder context elides.
    @ViewBuilder
    private var pathText: some View {
        let font = DesignTokens.numericFont(size: 10)
        if let path {
            let url = URL(fileURLWithPath: path)
            let basename = url.lastPathComponent
            let dirname = url.deletingLastPathComponent().path
            HStack(spacing: 0) {
                Text(dirname + "/")
                    .lineLimit(1)
                    .truncationMode(.head)
                    .font(font)
                    .foregroundStyle(.tertiary)
                Text(basename)
                    .font(font)
                    .foregroundStyle(.secondary)
            }
            .textSelection(.enabled)
            // The directory truncates from the left, so the hint holds all of it.
            .explain(path)
        } else {
            Text("(path unavailable: process may have exited or read denied)")
                .lineLimit(1)
                .font(font)
                .foregroundStyle(.secondary)
        }
    }

    /// The kill path never does blocking IPC on the main thread —
    /// `kill(2)` is a plain syscall, and `NSRunningApplication.terminate()`
    /// is used ONLY for `.regular` apps (the polite quit-AppleEvent path);
    /// faceless system agents get the raw signal. That restriction is the
    /// FB-1 lesson: AppKit process IPC against non-activatable agents can
    /// hang the main thread, and a frozen widget is worse than a blunt
    /// signal.
    private func performKill(_ sig: Int32) {
        // Pid-reuse guard: if the executable path changed since this row
        // was expanded, the pid was recycled — never signal a stranger.
        // Only enforceable when BOTH paths resolve; a process whose path
        // was unreadable at expand time gets no protection beyond the 3 s
        // confirm window (pids ascend, so reuse inside it is negligible).
        if let cached = path,
           let current = ProcessNamer.programPath(of: pid),
           current != cached {
            killFeedback = "process changed, nothing sent"
            scheduleFeedbackRevert()
            return
        }
        if sig == SIGTERM,
           let app = NSRunningApplication(processIdentifier: pid),
           app.activationPolicy == .regular {
            _ = app.terminate()
            if paused.isPaused(process) { paused.resume(process) }
            killFeedback = "asked to quit"
            scheduleFeedbackRevert()
            return
        }
        let frozen = paused.isPaused(process)
        // A paused process cannot act on being asked, so it is let go as well.
        defer { if frozen { paused.resume(process) } }
        if kill(pid, sig) == 0 {
            killFeedback = sig == SIGKILL ? "killed" : "terminated"
        } else if errno == EPERM {
            let cmd = "kill \(sig == SIGKILL ? "-9" : "-TERM") \(pid)"
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(cmd, forType: .string)
            killFeedback = "no permission, `\(cmd)` copied for sudo"
        } else {
            killFeedback = "already gone"
        }
        scheduleFeedbackRevert()
    }

    /// "alcatraz · 14 threads · up 2h 13m · parent launchd (1)" —
    /// whatever fields resolved; missing ones are simply omitted.
    private func identityLine(_ d: ProcessIntrospection.Details) -> String {
        var parts: [String] = ["pid \(pid)"]
        // What the system calls it, for looking it up elsewhere.
        if !process.name.isEmpty, process.name != process.title { parts.append(process.name) }
        if let u = d.userName { parts.append(u) }
        if let t = d.threadCount { parts.append("\(t) thread\(t == 1 ? "" : "s")") }
        if let s = d.startDate { parts.append("up \(Self.uptimeText(since: s))") }
        if let pp = d.parentPid {
            parts.append("parent \(d.parentName.map { "\($0) (\(pp))" } ?? "pid \(pp)")")
        }
        return parts.joined(separator: " · ")
    }

    /// "cpu 37m total · disk ↓1.2 GB ↑300 MB" — lifetime burn rates that
    /// tell a runaway from a long-lived steady worker. Nil when rusage
    /// was denied (other-user processes).
    private func activityLine(_ d: ProcessIntrospection.Details) -> String? {
        var parts: [String] = []
        if let c = d.cpuTime, c >= 1 {
            parts.append("cpu \(Self.cpuTimeText(c)) total")
        }
        if let r = d.diskBytesRead, let w = d.diskBytesWritten, r + w > 0 {
            parts.append("disk ↓\(formatBytes(Double(r))) ↑\(formatBytes(Double(w)))")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private static func cpuTimeText(_ secs: TimeInterval) -> String {
        let s = Int(secs)
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m \(s % 60)s" }
        return "\(s / 3600)h \((s % 3600) / 60)m"
    }

    private static func uptimeText(since start: Date) -> String {
        let secs = max(0, Int(Date().timeIntervalSince(start)))
        if secs < 60 { return "\(secs)s" }
        if secs < 3600 { return "\(secs / 60)m" }
        if secs < 86_400 { return "\(secs / 3600)h \((secs % 3600) / 60)m" }
        return "\(secs / 86_400)d \((secs % 86_400) / 3600)h"
    }

    /// The feedback line borrows the path line's slot — give the slot
    /// back after a few seconds.
    private func scheduleFeedbackRevert() {
        let shown = killFeedback
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if killFeedback == shown { killFeedback = nil }
        }
    }

}

/// "Tell me when it passes 12 GB", for the app or project a row belongs to.
struct LimitButton: View {
    @EnvironmentObject var settings: SettingsStore
    let process: ProcSample

    private var key: (name: String, project: Bool) {
        if process.identity?.symbol == "folder.fill", let p = process.identity?.project { return (p, true) }
        return (process.owner, false)
    }
    private var at: Int? { settings.appLimits.firstIndex { $0.name == key.name && $0.project == key.project } }

    var body: some View {
        if let at {
            HStack(spacing: 3.pt) {
                IconAction("bell.fill", .accentColor, PanelHints.tellMeOff) { settings.appLimits.remove(at: at) }
                step("minus", -1, at)
                Text(Safeguard.formatGB(settings.appLimits[at].gb)).font(DesignTokens.numericFont(size: 10)).frame(minWidth: 34.pt)
                step("plus", 1, at)
            }
            .explain("Tell me when \(key.name) passes \(Safeguard.formatGB(settings.appLimits[at].gb))")
        } else {
            IconAction("bell", .secondary, PanelHints.tellMe) {
                // A quarter above what it uses now, so it does not go off at once.
                let gb = max(1, (Double(process.memBytes) / 1_073_741_824 * 1.25).rounded(.up))
                settings.appLimits.append(AppLimit(name: key.name, project: key.project, gb: gb))
            }
        }
    }

    private func step(_ symbol: String, _ by: Double, _ at: Int) -> some View {
        Button { settings.appLimits[at].gb = min(max(settings.appLimits[at].gb + by, 1), 512) } label: {
            Image(systemName: symbol).font(.system(size: 9.pt, weight: .bold)).foregroundStyle(.secondary)
                .frame(width: 15.pt, height: 18.pt).contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(by > 0 ? "Higher limit" : "Lower limit")
    }
}
