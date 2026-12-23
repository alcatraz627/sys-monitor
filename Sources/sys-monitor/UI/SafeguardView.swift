import AppKit
import SwiftUI

/// The panel's Safeguard list: what zrecover is about to stop, what is close to
/// a limit, what it has slowed, and what it did over the past day. A row opens
/// to say why, and offers the room that would have kept it running.
struct SafeguardView: View {
    @ObservedObject var model: SafeguardModel
    let onShowSettings: () -> Void
    @State private var opened: String?

    /// Opens this row, for a render.
    static var previewOpen: String?

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Space.xs) {
            stateLine
            ScrollView {
                VStack(alignment: .leading, spacing: 8.pt) {
                    if !model.pending.isEmpty { soon }
                    if let held = model.status?.held.prefix(4), !held.isEmpty { closest(Array(held)) }
                    if !model.slowed.isEmpty {
                        group("Slowed now") { ForEach(model.slowed) { row($0, now: true) } }
                    }
                    if let g = model.status?.grants, !g.isEmpty { given(g) }
                    if model.status != nil || !model.events.isEmpty { past }
                }
                .padding(.trailing, 10.pt)
                .animation(Motion.slow, value: opened)
                .animation(Motion.slow, value: model.events)
            }
            .frame(minHeight: 164.pt, maxHeight: .infinity)
        }
        .onAppear { opened = Self.previewOpen; model.ask() }
    }

    // MARK: - State

    private var stateLine: some View {
        HStack(spacing: 6.pt) {
            Image(systemName: stateSymbol).font(.system(size: 12.pt, weight: .medium)).foregroundStyle(stateTint)
            Text(stateText).font(.system(size: 12.pt, weight: .semibold))
            if model.busy || model.status == nil && model.problem == nil { ProgressView().controlSize(.mini).frame(width: 12.pt, height: 12.pt) }
            if let p = model.problem {
                Text(p.says).font(.system(size: 11.pt, weight: .medium)).foregroundStyle(.orange)
                    .explain(p.raw).transition(.opacity)
            }
            Spacer(minLength: 0)
            if model.status?.state == .off {
                TextAction("Start", "play.fill") { model.tell([["daemon", "start"]]) }.disabled(model.busy)
            } else if case .paused = model.status?.state {
                IconAction("play.fill", .green, "Start watching again") { model.tell([["resume"]]) }
            } else if model.status?.state == .watching {
                ConfirmAction("pause.fill", .orange, "Stop watching for an hour", armed: "Press again to stop watching for an hour") {
                    model.tell([["pause", "--for", "1h"]])
                }
            }
            IconAction("slider.horizontal.3", .secondary, "Limits and rules", onShowSettings)
        }
        .frame(height: 22.pt)
    }

    private var stateText: String {
        switch model.status?.state {
        case .watching:             return model.status?.short == true ? "Watching, memory is short" : "Watching"
        case .paused(let until?):   return "Paused until \(DayDetail.clock(until, days: false))"
        case .paused(nil):          return "Paused"
        case .off:                  return "Not running"
        case nil:                   return "Safeguard"
        }
    }
    private var stateSymbol: String {
        switch model.status?.state {
        case .paused: return "pause.circle"
        case .off:    return "exclamationmark.shield"
        default:      return "shield.lefthalf.filled"
        }
    }
    private var stateTint: Color {
        switch model.status?.state {
        case .watching: return model.status?.short == true ? .orange : .green
        case .paused:   return .orange
        case .off:      return .red
        case nil:       return .secondary
        }
    }

    // MARK: - Groups

    private func group<C: View>(_ title: String, @ViewBuilder _ rows: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 1.pt) {
            Text(title.uppercased()).font(DesignTokens.numericFont(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                .padding(.bottom, 1.pt)
            rows()
        }
    }

    private var soon: some View {
        group("About to stop") {
            ForEach(model.pending, id: \.event.id) { p in
                VStack(alignment: .leading, spacing: 4.pt) {
                    HStack(spacing: 6.pt) {
                        Image(systemName: "timer").foregroundStyle(.red).font(.system(size: 11.pt, weight: .semibold))
                        Text(p.event.name).lineLimit(1).font(.system(size: 12.pt, weight: .semibold))
                        Spacer(minLength: 0)
                        // Counts by itself, so nothing is asked in between.
                        TimelineView(.periodic(from: .now, by: 1)) { t in
                            let left = Safeguard.due(p.event) - Int(t.date.timeIntervalSince1970)
                            Text(left > 0 ? "\(left) s" : "now")
                                .font(DesignTokens.numericFont(size: 12, weight: .semibold)).foregroundStyle(.red)
                        }
                    }
                    Text(Safeguard.why(p.event)).font(.system(size: 11.pt)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6.pt) {
                        TextAction("Keep it for 2 hours", "shield") {
                            model.tell([["allow", "--pid", "\(p.event.pid)", "--class", "slow-only", "--for", "2h"]])
                        }
                        .explain("It may still be slowed, and is not stopped")
                    }
                }
                .padding(8.pt)
                .background(RoundedRectangle(cornerRadius: 6.pt).fill(Color.red.opacity(0.10)))
                .overlay(RoundedRectangle(cornerRadius: 6.pt).strokeBorder(Color.red.opacity(0.35), lineWidth: 0.5))
            }
        }
        .transition(Motion.arrive)
    }

    private func closest(_ held: [Safeguard.Held]) -> some View {
        group("Closest to a limit") {
            ForEach(held) { h in
                let room = Safeguard.roomFor(h.limit, most: model.policy?.number("grant_max_gb") ?? 48)
                HeldRow(held: h, room: room) {
                    model.tell([["allow", "--pid", "\(h.pid)", "--gb", String(room), "--for", "2h"]])
                }
            }
        }
    }

    private func given(_ grants: [Safeguard.Grant]) -> some View {
        group("Room given") {
            ForEach(grants) { g in
                HStack(spacing: 6.pt) {
                    Text(g.who).lineLimit(1).truncationMode(.middle)
                    Text(g.what).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Text("until \(DayDetail.clock(g.until, days: false))").foregroundStyle(.secondary)
                    IconAction("xmark", .secondary, "Take the room back") { model.tell([["revoke", g.id]]) }
                }
                .font(DesignTokens.numericFont(size: 11)).frame(height: 20.pt)
            }
        }
    }

    @ViewBuilder private var past: some View {
        let shown = model.events.filter { ![.restored, .calledOff, .countdown].contains($0.kind) && !model.slowed.contains($0) }
        group("Past day") {
            if shown.isEmpty {
                Text("Nothing slowed or stopped")
                    .font(DesignTokens.numericFont(size: 11)).foregroundStyle(.tertiary)
            }
            ForEach(shown.prefix(30)) { row($0) }
        }
    }

    // MARK: - One event

    private func row(_ e: Safeguard.Event, now: Bool = false) -> some View {
        // The same event can stand under "Slowed now" and "Past day".
        let id = (now ? "now-" : "") + e.id
        let open = opened == id
        return VStack(alignment: .leading, spacing: 0) {
            EventLine(event: e, word: Safeguard.says(e), open: open)
                .onTapGesture { opened = open ? nil : id }
            if open {
                EventDetail(event: e) { args in model.tell([args]) }.transition(Motion.arrive)
            }
        }
        .background(RoundedRectangle(cornerRadius: 6.pt).fill(Color.primary.opacity(open ? 0.05 : 0)))
    }
}

private struct EventLine: View {
    let event: Safeguard.Event
    let word: String
    let open: Bool
    @State private var over = false

    var body: some View {
        HStack(spacing: 6.pt) {
            SectionCaret(expanded: open)
            Image(systemName: symbol).font(.system(size: 10.pt, weight: .medium)).foregroundStyle(tint).frame(width: 13.pt)
            Text(event.name).lineLimit(1).truncationMode(.middle).layoutPriority(1)
            Text(word.lowercased()).foregroundStyle(.secondary).fixedSize()
            Spacer(minLength: 2.pt)
            Text(event.cores.map { String(format: "%.1f cores", $0) } ?? SizeText.gb(event.gb)).foregroundStyle(.secondary).fixedSize()
            Text(DayDetail.clock(event.at, days: false)).foregroundStyle(.secondary).fixedSize().frame(minWidth: 40.pt, alignment: .trailing)
        }
        .font(DesignTokens.numericFont(size: 11))
        .padding(.horizontal, 3.pt)
        .frame(height: 20.pt)
        .background(RoundedRectangle(cornerRadius: 4.pt).fill(Color.primary.opacity(over && !open ? 0.07 : 0)))
        .contentShape(Rectangle())
        .onHover { over = $0 }
        .explain(Safeguard.why(event))
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        guard event.ok else { return "exclamationmark.triangle.fill" }
        switch event.kind {
        case .stopped: return "stop.circle.fill"
        case .slowed:  return "tortoise.fill"
        case .warned:  return "exclamationmark.triangle.fill"
        default:       return "circle"
        }
    }
    private var tint: Color { !event.ok ? .orange : event.kind == .stopped ? .red : event.kind == .slowed ? .orange : .yellow }
}

private struct EventDetail: View {
    let event: Safeguard.Event
    let give: ([String]) -> Void
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5.pt) {
            Text(Safeguard.why(event)).font(.system(size: 11.pt)).fixedSize(horizontal: false, vertical: true)
            if let d = event.detail { line("mappin", d) }
            if !event.burners.isEmpty {
                line("flame", "Busiest then: " + event.burners.prefix(3).map { "\($0.name) \(String(format: "%.1f", $0.cores))" }.joined(separator: ", "))
            }
            if !event.ok { line("exclamationmark.triangle", "It did not work, the process was left") }
            if let r = Safeguard.remedy(event) {
                HStack(spacing: 6.pt) {
                    TextAction(Safeguard.offer(r), "shield") { give(r) }
                        .explain("Applies to \(event.program), running now or started later")
                    IconAction(copied ? "checkmark" : "doc.on.doc", .secondary, "Copy the command") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(Safeguard.shellLine(r), forType: .string)
                        copied = true
                    }
                }
                .padding(.top, 1.pt)
            }
        }
        .padding(.leading, 34.pt).padding(.trailing, 8.pt).padding(.bottom, 7.pt).padding(.top, 2.pt)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func line(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5.pt) {
            Image(systemName: symbol).font(.system(size: 9.pt)).foregroundStyle(.tertiary).frame(width: 11.pt)
            Text(text).font(DesignTokens.numericFont(size: 10)).foregroundStyle(.secondary).lineLimit(2)
        }
    }
}

/// A process against its limit: the bar is the share of the limit it has used.
struct HeldRow: View {
    let held: Safeguard.Held
    /// The limit the button would give, in gigabytes. No more than it has now is no offer.
    var room = 0
    /// Nil where there is no button for more room.
    var give: (() -> Void)?
    @State private var over = false

    var body: some View {
        let tint: Color = held.share >= 0.9 ? .red : held.near ? .orange : DesignTokens.memTint
        HStack(spacing: 6.pt) {
            Text(held.name).lineLimit(1).truncationMode(.middle).layoutPriority(1)
            if let d = held.detail { RowDetail(text: Text(d)) }
            Spacer(minLength: 2.pt)
            Text(SizeText.of(held.gb, held.limit)).fixedSize()
                .foregroundStyle(held.near ? .primary : .secondary)
            if let give {
                // Its place is kept, so the figures stand in one line and do not move under the pointer.
                IconAction("plus", .secondary, "Allow \(room) GB for 2 hours", give)
                    .opacity(Double(room) > held.limit && (held.near || over) ? 1 : 0)
                    .disabled(Double(room) <= held.limit)
            }
        }
        .font(DesignTokens.numericFont(size: 11))
        .padding(.horizontal, 5.pt)
        .frame(height: 21.pt)
        .background {
            BarLayers(values: [min(held.share, 1)], colors: [NSColor(tint).withAlphaComponent(over ? 0.34 : 0.2)], radius: 4.pt,
                      track: NSColor.secondaryLabelColor.withAlphaComponent(0.07))
        }
        .contentShape(Rectangle())
        .onHover { over = $0 }
        .explain("Stopped above \(SizeText.limit(held.limit)), now at \(Int((held.share * 100).rounded()))%")
    }
}
