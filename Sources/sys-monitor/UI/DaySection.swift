import SwiftUI

/// The stored history as the panel reads it. It loads when the panel opens and
/// again once a minute while it stays open; closed, it does nothing.
@MainActor
final class HistoryModel: ObservableObject {
    enum Range: Double, CaseIterable, Identifiable {
        case hours6 = 6, day = 24, week = 168
        var id: Double { rawValue }
        var label: String { self == .hours6 ? "6 h" : self == .day ? "24 h" : "7 d" }
    }

    @Published private(set) var minutes: [HistoryMinute] = []
    @Published private(set) var summary = HistorySummary()
    @Published private(set) var stops: [ZrecoverLog.Stop] = []
    @Published private(set) var from = Date().addingTimeInterval(-86_400)
    @Published private(set) var to = Date()
    @Published private(set) var loaded = false
    @Published var range: Range = .day { didSet { if range != oldValue { load() } } }

    /// Set by a render, which must not read this Mac's own history.
    static var fixture: (minutes: [HistoryMinute], stops: [ZrecoverLog.Stop])?

    private var request = 0

    func load(now: Date = Date()) {
        request += 1
        let mine = request, start = now.addingTimeInterval(-range.rawValue * 3600)
        if let f = Self.fixture { show(f.minutes, f.stops, start, now); return }
        Task.detached(priority: .userInitiated) {
            let all = HistoryStore().load(since: start, now: now)
            let stops = ZrecoverLog.stops(since: start)
            await MainActor.run { if self.request == mine { self.show(all, stops, start, now) } }
        }
    }

    private func show(_ all: [HistoryMinute], _ stops: [ZrecoverLog.Stop], _ start: Date, _ now: Date) {
        minutes = all
        summary = HistorySummary(all)
        self.stops = stops
        from = start
        to = now
        loaded = true
    }

    /// The minute nearest a point along the chart, or nil over a gap.
    func minute(at fraction: Double) -> HistoryMinute? {
        let span = to.timeIntervalSince(from)
        let t = from.timeIntervalSince1970 + span * min(max(fraction, 0), 1)
        guard let near = minutes.min(by: { abs(Double($0.t) - t) < abs(Double($1.t) - t) }) else { return nil }
        return abs(Double(near.t) - t) <= max(150, span / 160) ? near : nil
    }
}

/// The panel's first line: one word for how the Mac is, and the day behind it.
struct VerdictRow: View {
    let verdict: Verdict
    let heat: Heat
    @ObservedObject var history: HistoryModel
    let expanded: Bool

    var body: some View {
        HStack(spacing: DesignTokens.Space.s) {
            Circle().fill(tint)
                .frame(width: 8, height: 8)
                .overlay(Ring(tint: tint, level: verdict.level))
            Text(verdict.headline)
                .font(.system(size: 13, weight: .semibold))
                .contentTransition(.opacity)
                .animation(Motion.slow, value: verdict.headline)
                .fixedSize()
            if heat >= .slowed {
                Image(systemName: "thermometer.high")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(heat == .severe ? Color.red : Color.orange)
                    .explain("macOS is slowing the Mac to cool it")
                    .accessibilityLabel("The Mac is \(heat.word)")
                    .transition(.opacity)
            }
            if expanded { Spacer(minLength: 0) } else {
                DayRibbon(history: history).frame(height: 12)
            }
        }
        .frame(height: 18)
    }

    private var tint: Color { Self.color(verdict.level) }

    static func color(_ level: Verdict.Level) -> Color {
        switch level {
        case .calm:       return .green
        case .busy:       return .orange
        case .overloaded: return .red
        case .waiting:    return .secondary
        }
    }

    /// One ring that swells and fades when the level changes, then is gone.
    private struct Ring: View {
        let tint: Color
        let level: Verdict.Level
        @State private var out = true
        var body: some View {
            Circle().strokeBorder(tint, lineWidth: 1.5)
                .scaleEffect(out ? 2.4 : 1)
                .opacity(out ? 0 : 0.8)
                .onChange(of: level) { _ in
                    guard !Motion.reduced else { return }
                    out = false
                    withAnimation(.timingCurve(0.2, 0, 0, 1, duration: 0.7)) { out = true }
                }
        }
    }
}

/// The day as a strip of light: brighter where the Mac worked harder, red
/// where work was queueing, empty where it was asleep.
struct DayRibbon: View {
    @ObservedObject var history: HistoryModel
    private static let slots = 72

    var body: some View {
        Canvas { ctx, size in
            let gap = 1.0, w = (size.width - gap * Double(Self.slots - 1)) / Double(Self.slots)
            for (i, s) in Self.fold(history.minutes, from: history.from, to: history.to, slots: Self.slots).enumerated() {
                let h = s.map { max(2, size.height * (0.2 + 0.8 * $0.cpu)) } ?? 1.5
                let rect = CGRect(x: Double(i) * (w + gap), y: size.height - h, width: w, height: h)
                let color = s.map { $0.queue >= 1.5 ? Color.red.opacity(0.85) : DesignTokens.cpuTint.opacity(0.35 + 0.6 * $0.cpu) }
                    ?? Color.secondary.opacity(0.25)
                ctx.fill(Path(roundedRect: rect, cornerRadius: min(w, 2) / 2), with: .color(color))
            }
        }
        .accessibilityHidden(true)
    }

    /// The busiest minute of each slot, or nil where nothing was recorded.
    static func fold(_ all: [HistoryMinute], from: Date, to: Date, slots: Int) -> [HistoryMinute?] {
        var out = [HistoryMinute?](repeating: nil, count: slots)
        let start = from.timeIntervalSince1970, span = max(to.timeIntervalSince(from), 1)
        for m in all {
            let i = Int((Double(m.t) - start) / span * Double(slots))
            guard out.indices.contains(i) else { continue }
            if m.cpu > (out[i]?.cpu ?? -1) { out[i] = m }
        }
        return out
    }
}

/// The history opened up: the chart to point at, and who used the time.
struct DayDetail: View {
    @ObservedObject var history: HistoryModel
    @State private var pointer: Double?
    @State private var lit: String?

    /// The part of the chart a render shows as pointed at.
    static var previewPointer: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: DesignTokens.Space.s) {
                Text(readout)
                    .font(DesignTokens.numericFont(size: 10))
                    .foregroundStyle(pointer == nil ? Color.secondary : Color.primary)
                    .lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                RangePicker(range: $history.range)
            }
            chart
            if history.summary.users.isEmpty {
                Text(history.loaded ? "The first minutes are being recorded" : " ")
                    .font(DesignTokens.numericFont(size: 10)).foregroundStyle(.tertiary)
            } else {
                users
            }
            if let last = history.stops.last { stopped(last) }
        }
        .padding(.top, 2)
        .onAppear { pointer = Self.previewPointer }
    }

    private var pointed: HistoryMinute? { pointer.flatMap(history.minute(at:)) }

    /// What the line above the chart says: the minute under the pointer, or
    /// the stretch worth knowing about.
    private var readout: String {
        if pointer != nil {
            guard let m = pointed else { return "Asleep or not recorded" }
            let who = m.who.prefix(2).map(\.n).joined(separator: ", ")
            return "\(Self.clock(m.t, days: history.range == .week)) \u{00B7} CPU \(Int((m.cpu * 100).rounded()))%"
                + (who.isEmpty ? "" : " \u{00B7} \(who)")
        }
        if let b = history.summary.longestBusy {
            return "Busiest \(Self.clock(b.from, days: history.range == .week)) to \(Self.clock(b.to, days: false))"
                + (b.who.map { " \u{00B7} \($0)" } ?? "")
        }
        return history.minutes.isEmpty ? "" : "CPU \(Int((history.summary.averageCPU * 100).rounded()))% on average"
    }

    private var chart: some View {
        GeometryReader { geo in
            DayChart(minutes: history.minutes, from: history.from, to: history.to,
                     stops: history.stops, highlight: lit)
                .overlay(alignment: .topLeading) {
                    if let x = pointer {
                        Rectangle().fill(Color.primary.opacity(0.55))
                            .frame(width: 1)
                            .offset(x: x * geo.size.width)
                            .allowsHitTesting(false)
                    }
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let p): pointer = min(max(p.x / max(geo.size.width, 1), 0), 1)
                    case .ended:         pointer = nil
                    }
                }
        }
        .frame(height: 54)
        .accessibilityElement()
        .accessibilityLabel("CPU and memory over the last \(history.range.label)")
        .accessibilityValue(readout)
    }

    private var users: some View {
        let top = Array(history.summary.users.prefix(5)), most = max(top.first?.seconds ?? 1, 1)
        return VStack(spacing: 1) {
            ForEach(top) { u in
                HStack(spacing: DesignTokens.Space.s) {
                    Text(u.name).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 4)
                    Text(Self.duration(u.seconds)).foregroundStyle(.secondary)
                }
                .font(DesignTokens.numericFont(size: 10))
                .padding(.horizontal, 4)
                .frame(height: 16)
                .background(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(DesignTokens.cpuTint.opacity(lit == u.name ? 0.30 : 0.14))
                        .scaleEffect(x: u.seconds / most, anchor: .leading)
                }
                .contentShape(Rectangle())
                .onHover { over in withAnimation(Motion.fast) { if over { lit = u.name } else if lit == u.name { lit = nil } } }
                .explain("\(u.name): \(Self.duration(u.seconds)) of CPU, up to \(Self.megabytes(u.peakMB))")
            }
        }
        .padding(.horizontal, -4)
    }

    /// The last thing zrecover stopped, and how many there were.
    private func stopped(_ last: ZrecoverLog.Stop) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "stop.circle").foregroundStyle(.red).font(.system(size: 9))
            Text("\(last.name) stopped \(Self.clock(last.at, days: history.range == .week))")
                .lineLimit(1).truncationMode(.middle)
            if history.stops.count > 1 { Text("+\(history.stops.count - 1)").foregroundStyle(.tertiary) }
        }
        .font(DesignTokens.numericFont(size: 10))
        .foregroundStyle(.secondary)
        .explain("zrecover stopped it: \(last.why)")
    }

    static func clock(_ t: Int, days: Bool) -> String {
        let d = Date(timeIntervalSince1970: TimeInterval(t))
        return days ? d.formatted(.dateTime.weekday(.abbreviated).hour().minute())
                    : d.formatted(.dateTime.hour().minute())
    }

    /// CPU time as a person says it: "3h 12m", "4m", "20s".
    static func duration(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        if s >= 3600 { return "\(s / 3600)h \(s % 3600 / 60)m" }
        return s >= 60 ? "\(s / 60)m" : "\(s)s"
    }

    static func megabytes(_ mb: Int) -> String {
        mb >= 1024 ? String(format: "%.1f GB", Double(mb) / 1024) : "\(mb) MB"
    }
}

private struct RangePicker: View {
    @Binding var range: HistoryModel.Range
    var body: some View {
        HStack(spacing: 1) {
            ForEach(HistoryModel.Range.allCases) { r in
                Button { range = r } label: {
                    Text(r.label)
                        .font(DesignTokens.numericFont(size: 9, weight: r == range ? .semibold : .medium))
                        .foregroundStyle(r == range ? Color.primary : Color.secondary)
                        .padding(.horizontal, 5).frame(height: 15)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(r == range ? 0.14 : 0)))
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel("Show the last \(r.label)")
                .accessibilityAddTraits(r == range ? .isSelected : [])
            }
        }
        .fixedSize()
        .animation(Motion.fast, value: range)
    }
}

/// CPU as a filled shape, memory as a line, and a mark where zrecover stopped
/// something. With an app picked out, its share of the CPU is drawn bright.
struct DayChart: View {
    let minutes: [HistoryMinute]
    let from: Date
    let to: Date
    var stops: [ZrecoverLog.Stop] = []
    var highlight: String?

    var body: some View {
        Canvas { ctx, size in
            let start = from.timeIntervalSince1970, span = max(to.timeIntervalSince(from), 1)
            func x(_ t: Int) -> Double { (Double(t) - start) / span * size.width }
            let floor = size.height - 1

            // Midnight, or every six hours on a shorter view.
            for t in Self.marks(from: from, to: to) {
                ctx.fill(Path(CGRect(x: x(t), y: 0, width: 0.5, height: size.height)),
                         with: .color(.secondary.opacity(0.25)))
            }

            let slots = max(1, Int(size.width / 2))
            let folded = DayRibbon.fold(minutes, from: from, to: to, slots: slots)
            var runs: [[(Double, HistoryMinute)]] = [[]]
            for (i, m) in folded.enumerated() {
                if let m { runs[runs.count - 1].append((Double(i) * size.width / Double(slots), m)) }
                // One empty slot is a late reading; more is the Mac asleep.
                else if i > 0, folded[i - 1] == nil, !(runs.last?.isEmpty ?? true) { runs.append([]) }
            }
            func shape(_ value: (HistoryMinute) -> Double, _ run: [(Double, HistoryMinute)], close: Bool) -> Path {
                Path { p in
                    guard let first = run.first, let last = run.last else { return }
                    func y(_ m: HistoryMinute) -> Double { floor - min(max(value(m), 0), 1) * (floor - 2) }
                    p.move(to: CGPoint(x: first.0, y: close ? floor : y(first.1)))
                    for (px, m) in run { p.addLine(to: CGPoint(x: px, y: y(m))) }
                    if close { p.addLine(to: CGPoint(x: last.0 + 2, y: floor)); p.closeSubpath() }
                }
            }
            let cores = Double(ProcessInfo.processInfo.activeProcessorCount)
            for run in runs where !run.isEmpty {
                let dim = highlight == nil ? 1.0 : 0.35
                ctx.fill(shape(\.cpu, run, close: true), with: .linearGradient(
                    Gradient(colors: [DesignTokens.cpuTint.opacity(0.75 * dim), DesignTokens.cpuTint.opacity(0.12 * dim)]),
                    startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                ctx.stroke(shape(\.cpu, run, close: false), with: .color(DesignTokens.cpuTint.opacity(0.9 * dim)), lineWidth: 1)
                ctx.stroke(shape(\.mem, run, close: false), with: .color(DesignTokens.memTint.opacity(0.7 * dim)), lineWidth: 1)
                if let highlight {
                    ctx.fill(shape({ m in
                        (m.who.first { $0.n == highlight }?.c ?? 0) / Double(max(m.span, 1)) / cores
                    }, run, close: true), with: .color(DesignTokens.cpuTint.opacity(0.95)))
                }
            }
            for s in stops {
                let at = x(s.at)
                ctx.fill(Path { p in
                    p.move(to: CGPoint(x: at, y: 0)); p.addLine(to: CGPoint(x: at - 3, y: -0 + 5))
                    p.addLine(to: CGPoint(x: at + 3, y: 5)); p.closeSubpath()
                }, with: .color(.red))
            }
        }
        .background(RoundedRectangle(cornerRadius: 4).fill(Color.secondary.opacity(0.06)))
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }

    static func marks(from: Date, to: Date) -> [Int] {
        let cal = Calendar.current, hours = to.timeIntervalSince(from) > 86_400 * 2 ? 24 : 6
        var out: [Int] = [], t = cal.startOfDay(for: from)
        while t < to {
            if t > from { out.append(Int(t.timeIntervalSince1970)) }
            guard let next = cal.date(byAdding: .hour, value: hours, to: t) else { break }
            t = next
        }
        return out
    }
}
