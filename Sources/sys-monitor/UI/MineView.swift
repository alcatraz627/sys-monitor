import SwiftUI

/// The Mine tab: whether the Mac is claimed, until when, and what is booked
/// around it. Two buttons and a stretch of the next hours to drag the end along.
struct MineView: View {
    @ObservedObject var model: MineModel
    /// What agents run now, which is what the switch is about. Nil until it is known.
    var known: [AgentJob]?
    private var jobs: [AgentJob] { known ?? [] }
    @State private var choosing = false
    @State private var typed = ""
    @FocusState private var typing: Bool
    /// Opens with the time chooser showing, for a render.
    static var previewChoosing = false

    static let tint = Color.teal
    private static let steps: [(name: String, minutes: Int)] = [("5 m", 5), ("15 m", 15), ("30 m", 30), ("45 m", 45), ("1 h", 60), ("2 h", 120), ("6 h", 360)]

    var body: some View {
        let m = model.state ?? Mine()
        VStack(alignment: .leading, spacing: 8.pt) {
            HStack(spacing: 6.pt) {
                PillButton(title: model.working ? m.on ? "Starting" : "Stopping" : m.on ? "On" : "Off", symbol: "power", lit: m.on, hint: m.on ? PanelHints.mineOff : PanelHints.mineOn) { model.turn(on: !m.on) }
                PillButton(title: choosing ? "Until" : model.until.map { "Until \(DayDetail.clock($0, days: false))" } ?? "No end", symbol: "clock",
                           lit: choosing, trailing: "chevron.down", hint: PanelHints.mineUntil) { open(!choosing) }
                Spacer(minLength: 0)
                Text(choosing ? "" : m.says(until: model.until, now: model.now)).font(DesignTokens.numericFont(size: 11, weight: .semibold))
                    .foregroundStyle(m.on ? Color.primary : .secondary).lineLimit(1)
            }
            if choosing { chooser.transition(Motion.arrive) }
            HoursAhead(model: model, on: m.on)
            // The chooser takes room, and a short screen has little, so what is under the strip scrolls.
            ScrollView { VStack(alignment: .leading, spacing: 8.pt) { facts(m); work(m) }.frame(maxWidth: .infinity, alignment: .leading) }
        }
        .frame(minHeight: 188.pt, maxHeight: .infinity, alignment: .top)
        .animation(Motion.slow, value: choosing)
        .animation(Motion.slow, value: m)
        .onAppear { if Self.previewChoosing { open(true) } }
        .onChange(of: model.until) { t in if !typing { show(t) } }
    }

    // MARK: - The end

    private func open(_ on: Bool) { choosing = on; show(model.until); if on { DispatchQueue.main.async { typing = true } } }
    private func show(_ t: Int?) { typed = t.map(Self.clock) ?? "" }
    /// The next key typed replaces the time a button just put there.
    private func selectTime() {
        DispatchQueue.main.async { if typing { NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil) } }
    }
    private static func clock(_ t: Int) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: TimeInterval(t)))
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }
    private var isGood: Bool { typed.isEmpty || Mine.time(typed: typed) != nil }

    /// Drawn in the panel itself: a window of its own would close the panel under it.
    private var chooser: some View {
        VStack(alignment: .leading, spacing: 6.pt) {
            HStack(spacing: 6.pt) {
                TextField("23:30", text: $typed)
                    .textFieldStyle(.plain).font(DesignTokens.numericFont(size: 15, weight: .semibold)).focused($typing)
                    .foregroundStyle(isGood ? Color.primary : .red)
                    .frame(width: 74.pt).padding(.horizontal, 8.pt).frame(height: 26.pt)
                    .background(RoundedRectangle(cornerRadius: 6.pt).fill(Color.primary.opacity(0.08)))
                    .overlay(RoundedRectangle(cornerRadius: 6.pt).strokeBorder(isGood ? Self.tint.opacity(typing ? 0.7 : 0) : .red.opacity(0.7), lineWidth: 1))
                    .onSubmit { if typed.isEmpty { model.end(at: nil) } else if let t = Mine.time(typed: typed) { model.end(at: t) } else { return }; choosing = false }
                    .explain(PanelHints.mineTyped).accessibilityLabel("Ends at")
                Text(isGood ? typed.isEmpty ? "" : Mine.time(typed: typed).map { "in \(DayDetail.duration(Double($0 - model.now)))" } ?? "" : "Not a time")
                    .font(DesignTokens.numericFont(size: 10)).foregroundStyle(isGood ? Color.secondary : .red)
                Spacer(minLength: 0)
                TextAction("No end", "infinity") { model.end(at: nil); show(nil) }.explain(PanelHints.mineNoEnd)
            }
            stepRow("Later", 1)
            stepRow("Sooner", -1)
        }
        .padding(8.pt)
        .background(RoundedRectangle(cornerRadius: 8.pt).fill(Color.primary.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 8.pt).strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5))
    }

    private func stepRow(_ word: String, _ sign: Int) -> some View {
        HStack(spacing: 3.pt) {
            Text(word).font(.system(size: 10.pt, weight: .medium)).foregroundStyle(.secondary).frame(width: 42.pt, alignment: .leading)
            ForEach(Self.steps, id: \.minutes) { s in
                StepButton(title: s.name) {
                    // From what is in the box, when that is a time.
                    let t = Mine.moved(Mine.time(typed: typed) ?? model.until, by: sign * s.minutes, now: Int(Date().timeIntervalSince1970))
                    model.end(at: t); show(t); selectTime()
                }
                // Sooner than now is no end at all.
                .disabled(sign < 0 && (model.until ?? 0) - s.minutes * 60 < model.now + 60)
                .explain("\(sign > 0 ? "Later" : "Sooner") by \(DayDetail.duration(Double(s.minutes * 60)))")
            }
        }
    }

    // MARK: - What it does

    private func facts(_ m: Mine) -> some View {
        VStack(alignment: .leading, spacing: 3.pt) {
            if let p = model.problem { fact("exclamationmark.triangle", p, .orange) }
            if let g = m.startedBy { fact("gamecontroller.fill", "On for \(g)", .secondary) }
            if let b = m.booked { fact("calendar", "Booked from \(DayDetail.clock(b.from, days: false))" + (b.until.map { " to \(DayDetail.clock($0, days: false))" } ?? ""), .secondary) }
            ForEach(model.turns.prefix(4)) { t in
                fact(t.held ? "cursorarrow" : "cursorarrow.rays", "\(t.who) \(t.held ? "has the screen until \(DayDetail.clock(t.until, days: false))" : "booked \(DayDetail.clock(t.from, days: false)) to \(DayDetail.clock(t.until, days: false))")", HoursAhead.agentTint)
            }
            if model.waiting > 0 { fact("hourglass", "\(model.waiting) waiting for the screen", .secondary) }
        }
    }

    private static let rows = 7
    private func work(_ m: Mine) -> some View {
        let most = max(jobs.first?.cores ?? 0, 0.5), sum = jobs.reduce(0) { $0 + $1.cores }
        return VStack(alignment: .leading, spacing: 2.pt) {
            HStack(spacing: 6.pt) {
                Text("Agents' jobs").font(.system(size: 11.pt, weight: .semibold))
                if m.on { Label("\(m.slowed) slowed", systemImage: "tortoise.fill").font(.system(size: 10.pt, weight: .medium)).foregroundStyle(m.slowed > 0 ? Self.tint : .secondary) }
                Spacer(minLength: 0)
                Text(known == nil ? "Reading" : jobs.isEmpty ? "None" : Self.cores(sum)).font(DesignTokens.numericFont(size: 11, weight: .semibold)).foregroundStyle(jobs.isEmpty ? .secondary : .primary)
            }
            .padding(.top, 4.pt).padding(.bottom, 2.pt)
            .explain(PanelHints.mineJobs)
            ForEach(jobs.prefix(Self.rows)) { j in
                HStack(spacing: 6.pt) {
                    Image(systemName: j.isSlow ? "tortoise.fill" : j.symbol).font(.system(size: 10.pt, weight: .medium)).foregroundStyle(j.isSlow ? Self.tint : .secondary).frame(width: 16.pt)
                    Text(j.title).font(DesignTokens.numericFont(size: 12, weight: .medium)).lineLimit(1).layoutPriority(1)
                    if let d = j.detail { Text(d).font(DesignTokens.numericFont(size: 10)).foregroundStyle(.secondary).lineLimit(1) }
                    Spacer(minLength: 4.pt)
                    Text(Self.cores(j.cores)).font(DesignTokens.numericFont(size: 11)).foregroundStyle(.secondary).fixedSize()
                }
                .padding(.horizontal, 4.pt).frame(height: 21.pt)
                .background(alignment: .leading) {
                    GeometryReader { g in RoundedRectangle(cornerRadius: 4.pt).fill(Self.tint.opacity(j.isSlow ? 0.10 : 0.20)).frame(width: max(g.size.width * min(j.cores / most, 1), 3.pt)) }
                }
                .explain(j.isSlow ? PanelHints.mineSlow : PanelHints.mineJobs)
            }
            if jobs.count > Self.rows { Text("\(jobs.count - Self.rows) more").font(.system(size: 10.pt)).foregroundStyle(.secondary).padding(.leading, 26.pt) }
        }
    }
    private static func cores(_ c: Double) -> String { String(format: c < 10 ? "%.1f" : "%.0f", c) + (c < 0.95 || c >= 1.05 ? " cores" : " core") }

    private func fact(_ symbol: String, _ text: String, _ tint: Color) -> some View {
        HStack(spacing: 6.pt) {
            Image(systemName: symbol).font(.system(size: 10.pt, weight: .medium)).foregroundStyle(tint).frame(width: 14.pt)
            Text(text).font(.system(size: 11.pt)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
        }
        .frame(height: 16.pt)
    }
}

/// The next hours as one strip: the claimed stretch, whose end can be dragged,
/// and the turns agents have booked with the screen.
struct HoursAhead: View {
    @ObservedObject var model: MineModel
    let on: Bool
    @State private var pointed: CGFloat?
    static let agentTint = Color.orange
    private static let hairline: CGFloat = 1

    var body: some View {
        let now = model.now, span = Self.span(until: model.until, turns: model.turns, now: now)
        GeometryReader { geo in
            let w = geo.size.width, x = { (t: Int) in min(max(CGFloat(t - now) / CGFloat(span), 0), 1) * w }
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 5.pt).fill(Color.primary.opacity(0.06)).frame(height: 30.pt)
                ForEach(Self.hours(now: now, span: span), id: \.self) { t in
                    Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 0.5, height: 30.pt).offset(x: x(t))
                    Text(DayDetail.clock(t, days: false)).font(DesignTokens.numericFont(size: 10)).foregroundStyle(.secondary).fixedSize()
                        .frame(width: 40.pt).offset(x: min(max(x(t) - 20.pt, 0), w - 40.pt), y: 33.pt)
                }
                claim(from: 0, to: model.until.map(x) ?? w, open: model.until == nil, width: w)
                if let b = model.state?.booked {
                    RoundedRectangle(cornerRadius: 4.pt).strokeBorder(MineView.tint.opacity(0.7), style: .init(lineWidth: 1, dash: [3, 2]))
                        .frame(width: max((b.until.map(x) ?? w) - x(b.from), 3.pt), height: 30.pt).offset(x: x(b.from))
                }
                ForEach(model.turns) { t in
                    RoundedRectangle(cornerRadius: 2.pt).fill(Self.agentTint.opacity(t.held ? 0.9 : 0.55))
                        .frame(width: max(x(t.until) - x(t.from), 3.pt), height: 6.pt).offset(x: x(t.from), y: 22.pt)
                }
                if let p = pointed {
                    Rectangle().fill(Color.primary.opacity(0.5)).frame(width: Self.hairline, height: 30.pt).offset(x: p)
                    Text(DayDetail.clock(Self.time(p / w, span: span, now: now), days: false)).font(DesignTokens.numericFont(size: 10, weight: .semibold))
                        .padding(.horizontal, 4.pt).background(Capsule().fill(Color(nsColor: .windowBackgroundColor)))
                        .fixedSize().frame(width: 48.pt).offset(x: min(max(p - 24.pt, 0), w - 48.pt), y: 4.pt)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { pointed = min(max($0.location.x, 0), w) }
                .onEnded { g in
                    pointed = nil
                    model.end(at: Self.time(min(max(g.location.x / w, 0), 1), span: span, now: now))
                })
            .onContinuousHover { if case .active(let p) = $0 { pointed = min(max(p.x, 0), w) } else { pointed = nil } }
        }
        .frame(height: 46.pt)
        .explain(PanelHints.mineStrip)
        .accessibilityElement(children: .ignore).accessibilityLabel("The next hours")
    }

    private func claim(from a: CGFloat, to b: CGFloat, open: Bool, width: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 5.pt)
            .fill(LinearGradient(colors: [MineView.tint.opacity(on ? 0.55 : 0.14), MineView.tint.opacity(open ? 0.03 : on ? 0.32 : 0.14)], startPoint: .leading, endPoint: .trailing))
            .overlay(alignment: .trailing) { if !open { Capsule().fill(MineView.tint.opacity(on ? 1 : 0.6)).frame(width: 3.pt, height: 18.pt).padding(.trailing, 2.pt) } }
            .frame(width: max(b - a, 6.pt), height: 30.pt).offset(x: a)
            .opacity(on || !open ? 1 : 0)
    }

    /// Six hours, or as far as what is on it needs, in whole hours.
    static func span(until: Int?, turns: [AgentTurn], now: Int) -> Int {
        let far = max(until ?? 0, turns.map(\.until).max() ?? 0) - now
        return min(max((far + 3_599) / 3_600 + (far > 5 * 3_600 ? 1 : 0), 6), 25) * 3_600
    }
    /// Where the hour lines go. Fewer once there would be too many to read.
    static func hours(now: Int, span: Int) -> [Int] {
        let zone = TimeZone.current.secondsFromGMT(), step = span > 14 * 3_600 ? 4 * 3_600 : span > 7 * 3_600 ? 2 * 3_600 : 3_600
        let first = ((now + zone) / step + 1) * step - zone
        return Array(stride(from: first, to: now + span, by: step))
    }
    /// The time at a point, to the nearest five minutes and never in the past.
    static func time(_ share: CGFloat, span: Int, now: Int) -> Int {
        max((now + Int(share * CGFloat(span)) + 150) / 300 * 300, now + 60)
    }
}

/// A button that shows a state: lit while what it names is so.
private struct PillButton: View {
    let title: String, symbol: String, lit: Bool
    var trailing: String?
    let hint: String, run: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: run) {
            HStack(spacing: 5.pt) {
                Image(systemName: symbol).font(.system(size: 11.pt, weight: .semibold)).foregroundStyle(lit ? MineView.tint : .secondary)
                Text(title).font(.system(size: 12.pt, weight: .semibold)).foregroundStyle(lit ? Color.primary : .secondary)
                if let trailing { Image(systemName: trailing).font(.system(size: 8.pt, weight: .bold)).foregroundStyle(.tertiary) }
            }
            .fixedSize().padding(.horizontal, 10.pt).frame(height: 26.pt)
            .background(RoundedRectangle(cornerRadius: 7.pt).fill(lit ? MineView.tint.opacity(over ? 0.36 : 0.26) : Color.primary.opacity(over ? 0.12 : 0.07)))
            .overlay(RoundedRectangle(cornerRadius: 7.pt).strokeBorder(lit ? MineView.tint.opacity(0.6) : Color.primary.opacity(0.10), lineWidth: 0.75))
        }
        .buttonStyle(PressStyle()).onHover { over = $0 }.explain(hint).accessibilityLabel(title + ", " + hint)
    }
}

private struct StepButton: View {
    let title: String, run: () -> Void
    @State private var over = false
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        Button(action: run) {
            Text(title).font(DesignTokens.numericFont(size: 10)).foregroundStyle(enabled ? Color.primary : Color.secondary.opacity(0.5))
                .frame(maxWidth: .infinity).frame(height: 20.pt)
                .background(RoundedRectangle(cornerRadius: 5.pt).fill(Color.primary.opacity(!enabled ? 0.03 : over ? 0.16 : 0.08)))
        }
        .buttonStyle(PressStyle()).onHover { over = $0 }
    }
}

extension Mine {
    /// What is left, in a few words. Nothing when there is nothing to count.
    func says(until: Int?, now: Int) -> String {
        guard let until else { return "" }
        let left = max(until - now, 0)
        return left < 60 ? on ? "Ending" : "" : "\(DayDetail.duration(Double(left)))\(on ? " left" : "")"
    }
}
