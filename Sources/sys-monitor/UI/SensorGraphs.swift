import Combine
import SwiftUI

/// The graphs under the Mac, each made of the same readings. They are drawn again for
/// a new reading or another choice, and for nothing else the panel does.
struct SensorGraphs: View, Equatable {
    struct Key: Equatable {
        let at: TimeInterval?
        let minute: UInt32?
        let count: Int
        let span: SensorSpan
        let spot: SensorSpot
        let place: Int?
        let cost: String
        let isDark: Bool
        let size: CGFloat
    }
    let model: SensorModel, day: [SensorMinute], now: Int, cost: String, key: Key
    let hold: (Double) -> Void
    let pick: (SensorSpot) -> Void
    @Environment(\.graphCursor) private var cursor
    /// The cost has a time of its own, so a moment pointed at there is not one of the Mac's.
    @StateObject private var hour = GraphCursor()
    static func == (a: Self, b: Self) -> Bool { a.key == b.key }

    var body: some View {
        let s = SensorSeries(model: model, day: day, now: now, span: key.span)
        // Lazy, so that a graph out of sight is not drawn.
        LazyVStack(alignment: .leading, spacing: 9.pt) {
            selected(s.breaks)
            HeatLanes(parts: s.parts, rows: s.heat, joined: s.joined, reach: s.reach, span: key.span, pick: pick)
            StackGraph(title: "Cores at work", data: s.cores, word: { String(format: "%.1f", $0) }, sum: { _ in "of \(Int(s.cores.whole ?? 0))" }, hint: PanelHints.sensorCores, pick: pick)
            if s.power.bands.contains(where: { $0.values.contains { $0 != nil } }) {
                StackGraph(title: "Power", data: s.power, word: SensorsView.watts, hint: PanelHints.sensorPower, pick: pick)
            }
            StackGraph(title: "Sensors by warmth", data: s.warmth, height: 36.pt, word: { "\(Int($0.rounded()))%" }, hint: PanelHints.sensorBands)
            StackGraph(title: key.span == .day ? "Background · 24 h" : "Background · 1 h", data: s.cost, height: 28.pt, word: { String(format: "%.1f ms", $0) }, sum: { _ in cost }, hint: PanelHints.sensorCost)
                .environment(\.graphCursor, key.span == .day ? cursor : hour)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 4.pt)
    }

    /// The picked part on its own.
    private func selected(_ breaks: [Double]) -> some View {
        let spot = key.spot, isDay = key.span == .day, line = model.line(spot, key.place, day: day, now: now)
        let (least, tint, word): (Double, Color, (Double) -> String) = {
            switch spot {
            case .part, .cooling:          return (6, .orange, { SensorsView.degrees($0) })
            case .fan:                     return (600, .secondary, { "\(Int(($0 / 10).rounded()) * 10)" })
            case .neural:                  return (8, SensorFacts.RGBTint.squeezed.color, SensorsView.watts)
            case .power, .socket:          return (8, DesignTokens.powerTint, SensorsView.watts)
            case .memory:                  return (0.1, DesignTokens.memTint, { "\(Int(($0 * 100).rounded()))%" })
            default:                       return (0.1, DesignTokens.cpuTint, { "\(Int(($0 * 100).rounded()))%" })
            }
        }()
        // A fan that has not turned is flat on the floor of its own full range, not of a made-up one.
        let scale: GraphView.ScaleMode = {
            if case .fan(let i) = spot, let f = model.now?.fans, f.indices.contains(i), line.points.allSatisfy({ $0.value < 1 }) { return .fixed(0...max(f[i].most, 1)) }
            return .auto(minSpan: least)
        }()
        let empty = isDay && key.place != nil ? "Part averages only" : spot.hasLine ? "No history yet" : "No time series"
        return VStack(spacing: 2.pt) {
            GeometryReader { g in
                GraphView(buffer: line, height: 46, scaleMode: scale, showRangeLabels: line.count > 1, tint: tint, readout: word, rangeLabel: word, end: isDay ? Double(now) : model.past.last?.at, reach: isDay ? 195 : SensorModel.wideReach,
                      breaks: breaks, exact: isDay ? model.exact(spot, day: day) : nil, highs: isDay ? model.highs(spot, day: day) : [])
                .contentShape(Rectangle())
                .onTapGesture { p in
                    let fraction = min(max(p.x / max(g.size.width, 1), 0), 1)
                    hold((1 - fraction) * key.span.seconds)
                }
                .accessibilityAction(named: "Hold reading") { hold(cursor?.ago ?? 0) }
                .explain(PanelHints.sensorMoment)
                .overlay { if line.count < 1 { Text(empty).font(.system(size: 10.pt)).foregroundStyle(.secondary).allowsHitTesting(false) } }
            }.frame(height: 46.pt)
            HStack(spacing: 5.pt) {
                Text(isDay ? "24 h ago" : "10 min ago")
                Spacer(minLength: 0)
                if case .part = spot {
                    Text("Cool")
                    LinearGradient(colors: [0, 0.25, 0.5, 0.75, 1].map(SensorsView.color), startPoint: .leading, endPoint: .trailing).frame(width: 56.pt, height: 4.pt).clipShape(Capsule())
                    Text("Hot")
                    Spacer(minLength: 0)
                }
                Text("Now")
            }
            .font(.system(size: 9.pt)).foregroundStyle(.secondary)
        }
    }
}

/// The readings of one span as the graphs want them.
@MainActor struct SensorSeries {
    let parts: [SensorReading.Part]
    let heat: [(ago: Double, heat: [Double?], fans: Double?)]
    let cores: StackData, cost: StackData
    private(set) var power: StackData
    private(set) var warmth: StackData
    /// For each reading, whether the line goes on to it from the one before, and how far from it a moment may be.
    let joined: [Bool], reach: [Double]
    /// When a line starts again, on the clock of its graph.
    let breaks: [Double]

    /// The readings of a span in order, and the time now, on the same clock.
    private static func rows(_ model: SensorModel, _ day: [SensorMinute], _ now: Int, _ span: SensorSpan) -> (rows: [SensorRow], last: Double) {
        let end = model.past.last?.at ?? 0, most = model.now?.fans.map(\.most) ?? []
        if span == .day { return (day.map { SensorRow($0, at: Double($0.at), most: most) }, Double(now)) }
        let early = SensorModel.between(day, fine: model.past.map(\.at), end: end, now: now).map { SensorRow($0.0, at: $0.1, most: most) }
        var rows = early.isEmpty ? model.rows : (early + model.rows).sorted { $0.at < $1.at }
        // With the minutes to fill in between, a wait no longer than theirs is still no gap.
        if !day.isEmpty { for i in rows.indices { rows[i].pace = max(rows[i].pace, 60) } }
        return (rows, end)
    }
    private static func breaks(_ rows: [SensorRow], _ joined: [Bool], _ span: SensorSpan) -> [Double] {
        let column = Double(SensorModel.column)
        return rows.indices.filter { $0 > 0 && !joined[$0] }.map { span == .day ? (rows[$0].at / column).rounded(.down) * column + column / 2 : rows[$0].at }
    }
    static func breaks(model: SensorModel, day: [SensorMinute], now: Int, span: SensorSpan) -> [Double] {
        let r = rows(model, day, now, span).rows
        return breaks(r, SensorRow.joined(r), span)
    }

    init(model: SensorModel, day: [SensorMinute], now: Int, span: SensorSpan) {
        let isDay = span == .day, (rows, last) = Self.rows(model, day, now, span)
        let joined = SensorRow.joined(rows), reach = rows.map { isDay ? $0.pace / 2 + 45 : SensorModel.wideReach }
        (self.joined, self.reach, breaks) = (joined, reach, Self.breaks(rows, joined, span))
        let ago = rows.map { max(last - $0.at, 0) }, order = SensorReading.Part.allCases, has = order.indices.filter { model.now?.heat[order[$0]] != nil }
        func stack(_ bands: [StackData.Band], lines: [StackData.Band] = [], whole: Double? = nil) -> StackData { .init(ago: ago, bands: bands, lines: lines, whole: whole, span: span, joined: joined, reach: reach) }
        func tint(_ t: SensorFacts.RGBTint) -> Color { t.color }
        parts = has.map { order[$0] }
        heat = zip(ago, rows).map { a, r in (a, has.map { r.heat[$0] }, r.fans) }

        let names = CoreCluster.fits(model.now?.levels.cores ?? []) ? CoreCluster.kinds.map(\.name) : [], all = Double(max(model.now?.levels.cores.count ?? 0, 1))
        cores = stack(names.count > 1 ? [.init(name: names[0], tint: tint(.cpu), values: rows.map(\.fast), spot: .part(.cpu)), .init(name: names[1], tint: tint(.even), values: rows.map(\.even), spot: .part(.cpu))]
                                      : [.init(name: "In use", tint: tint(.cpu), values: rows.map(\.even), spot: .part(.cpu))], whole: all)
        let charger: [StackData.Band] = rows.contains { $0.input != nil } ? [.init(name: "Charger", tint: .primary, values: rows.map(\.input))] : []
        if isDay {
            power = stack([.init(name: "Whole Mac", tint: DesignTokens.powerTint, values: rows.map(\.draw), spot: .power)], lines: charger)
        } else {
            // Only where both are known and fit in the whole is it said where the watts go.
            let split = rows.map { r -> (gpu: Double, neural: Double, rest: Double)? in
                guard let all = r.draw, let g = r.graphics, let n = r.neural, g + n <= all else { return nil }
                return (g, n, all - g - n)
            }
            let whole = rows.indices.map { split[$0] == nil ? rows[$0].draw : nil }
            power = stack([.init(name: "GPU", tint: tint(.graphics), values: split.map { $0?.gpu }, spot: .part(.gpu)), .init(name: "Neural", tint: tint(.squeezed), values: split.map { $0?.neural }, spot: .neural),
                           .init(name: "Rest", tint: DesignTokens.powerTint, values: split.map { $0?.rest }, spot: .power)]
                          + (whole.contains { $0 != nil } ? [.init(name: "Whole Mac", tint: DesignTokens.powerTint.opacity(0.75), values: whole, spot: .power)] : []), lines: charger)
        }
        power.hasTotals = power.bands.count > 3
        let bands: [(String, Color)] = [("Cool", SensorsView.color(0.05)), ("Warm", SensorsView.color(0.5)), ("Hot", SensorsView.color(1)), ("Asleep", .secondary)]
        warmth = stack(bands.enumerated().map { k, n in .init(name: n.0, tint: n.1, values: rows.map { $0.bands?[k] }) }, whole: 100)
        warmth.loud = rows.map { $0.bands?[2] ?? 0 }

        // What it cost is known only by the minute, so the short span shows the last hour of it.
        let hour = isDay ? 86_400.0 : 3_600
        let recent = day.suffix(isDay ? day.count : 80)
        let some = zip(recent, recent.dropFirst()).map { m, next in (ago: max(Double(now - m.at), 0), cost: next.number == m.number + 1 && !next.isFirst ? next.cost : nil, pace: Double(m.pace), isFirst: m.isFirst) }.filter { $0.ago <= hour }
        // A minute carries what the one before it cost, so each is put back where it was spent.
        cost = .init(ago: some.map { $0.ago / hour * span.seconds }, bands: [.init(name: "CPU", tint: .cyan, values: some.map(\.cost))],
                     lines: [.init(name: "Limit", tint: .red.opacity(0.7), values: some.map { _ in SensorKeeper.limit })], whole: SensorKeeper.limit * 1.25, span: span,
                     joined: some.indices.map { i in i > 0 && !some[i].isFirst && some[i - 1].ago - some[i].ago <= 1.25 * max(some[i].pace, some[i - 1].pace) }, reach: some.map { ($0.pace / 2 + 45) / hour * span.seconds })
    }
}

/// A stack over time, ready to draw: what adds up, what is drawn as a line over it,
/// and how many seconds ago each reading was.
struct StackData {
    struct Band { var name: String, tint: Color, values: [Double?]; var spot: SensorSpot? }
    var ago: [Double]
    var bands: [Band]
    var lines: [Band] = []
    /// The height of the plot. Nil takes the largest sum, with a little room.
    var whole: Double?
    var span: SensorSpan
    /// For each reading, whether the line goes on to it from the one before.
    var joined: [Bool]
    /// How many seconds from each reading a moment may be and still be it.
    var reach: [Double]
    /// What makes a reading worth keeping when a column has several. Nil takes the largest sum.
    var loud: [Double]?
    /// A change in attribution ends the coloured area, but total power and charger input continue.
    var hasTotals = false

    var top: Double {
        if let whole { return whole }
        let sums = ago.indices.map { i in bands.reduce(0) { $0 + ($1.values[i] ?? 0) } }, over = lines.flatMap { $0.values.compactMap { $0 } }
        return max((sums + over).max() ?? 1, 1) * 1.08
    }
    /// The readings that are drawn: one a column, the one with most in it, so that a spike is not lost
    /// and the bands of a column are always of one moment.
    func columns(_ count: Int) -> [Int] {
        guard ago.count > count, count > 1 else { return Array(ago.indices) }
        var best: [Int: (i: Int, sum: Double)] = [:]
        for i in ago.indices {
            let c = Int((1 - ago[i] / span.seconds) * Double(count)), sum = loud?[i] ?? bands.reduce(0) { $0 + ($1.values[i] ?? 0) } + (lines.first?.values[i] ?? 0) * 1e-3
            if sum >= best[c]?.sum ?? -1 { best[c] = (i, sum) }
        }
        return best.values.map(\.i).sorted()
    }
    /// The places of readings that follow one another without a gap, and have a figure in some band.
    func runs(_ all: [Int], split: Bool = true) -> [[Int]] {
        // Counted over every reading: two columns side by side can be further apart than a gap.
        var holes = 0
        let before = ago.indices.map { i -> Int in
            guard bands.contains(where: { $0.values[i] != nil }) else {
                holes += 1
                return -1
            }
            // A total without attribution has its own run. Interpolating across the change
            // would draw a fall to zero in each component and a phantom rebound.
            if !joined[i] || i == 0 || split && hasTotals && bands.contains(where: { ($0.values[i] == nil) != ($0.values[i - 1] == nil) }) { holes += 1 }
            return holes
        }
        return all.reduce(into: []) { r, i in
            guard before[i] >= 0 else { return }
            if let last = r.last?.last, before[last] == before[i] { r[r.count - 1].append(i) } else { r.append([i]) }
        }
    }
    /// The reading nearest to a moment, if there is one near it.
    func nearest(_ seconds: Double) -> Int? {
        ago.indices.min { abs(ago[$0] - seconds) < abs(ago[$1] - seconds) }.flatMap { abs(ago[$0] - seconds) <= reach[$0] ? $0 : nil }
    }
    /// The band at a height of the plot, 0 at its foot, in one reading.
    func band(at height: Double, _ i: Int) -> Int? {
        var sum = 0.0
        let at = height * top
        for (k, b) in bands.enumerated() { guard let v = b.values[i], v > 0 else { continue }; sum += v; if at <= sum { return k } }
        return nil
    }
}

/// One stacked graph with its heading. The bands glow at their edges; the one pointed
/// at is lit and the rest step back, and a press on it picks what it is about.
struct StackGraph: View {
    let title: String, data: StackData
    var height: CGFloat = 46.pt
    let word: (Double) -> String
    /// What the whole of it is, said at the end of the heading.
    var sum: ((Int) -> String)?
    let hint: String
    var pick: (SensorSpot) -> Void = { _ in }
    @Environment(\.graphCursor) private var cursor
    @Environment(\.colorScheme) private var scheme
    @State private var id = UUID()
    @State private var lit: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 3.pt) {
            StackHead(title: title, data: data, lit: lit, word: word, sum: sum, cursor: cursor)
            plot.frame(height: height)
                .background(RoundedRectangle(cornerRadius: 4.pt).fill(Color.secondary.opacity(0.06)))
                .clipShape(RoundedRectangle(cornerRadius: 4.pt))
                .overlay { if let cursor { MomentLine(cursor: cursor, span: data.span.seconds) } }
                .overlay { pointer }
                .explain(hint)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(data.ago.indices.last.map { i in data.bands.compactMap { band in band.values[i].map { band.name + " " + word($0) } }.joined(separator: ", ") } ?? "No reading yet")
    }

    private var plot: some View {
        Canvas { c, size in
            let columns = data.columns(Int(size.width / 1.5)), runs = data.runs(columns), top = max(data.top, 0.001)
            let x = { (i: Int) in (1 - data.ago[i] / data.span.seconds) * size.width }, y = { (v: Double) in size.height - min(v / top, 1) * (size.height - 1.5) }
            for run in runs {
                var floor = run.map { _ in 0.0 }
                for (k, b) in data.bands.enumerated() where b.values[run[0]] != nil {
                    let ceiling = zip(floor, run).map { $0 + (b.values[$1] ?? 0) }, faint = lit == nil || lit == k ? 1.0 : 0.4
                    defer { floor = ceiling }
                    if run.count == 1 {
                        c.fill(Path(roundedRect: CGRect(x: x(run[0]) - 1, y: y(ceiling[0]), width: 2.pt, height: max(y(floor[0]) - y(ceiling[0]), 0)), cornerRadius: 1.pt), with: .color(b.tint.opacity(faint)))
                        continue
                    }
                    let edge = Path { p in p.addLines(zip(run, ceiling).map { CGPoint(x: x($0), y: y($1)) }) }
                    var area = edge
                    for (i, v) in zip(run, floor).reversed() { area.addLine(to: CGPoint(x: x(i), y: y(v))) }
                    area.closeSubpath()
                    c.fill(area, with: .linearGradient(Gradient(colors: [b.tint.opacity(0.50 * faint), b.tint.opacity(0.18 * faint)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                    glow(c, edge, b.tint, faint)
                }
            }
            for run in data.hasTotals ? data.runs(columns, split: false) : runs {
                if data.hasTotals {
                    let outline = Path { p in
                        for (index, i) in run.enumerated() {
                            let total = data.bands.reduce(0.0) { $0 + ($1.values[i] ?? 0) }
                            let q = CGPoint(x: x(i), y: y(total))
                            if index == 0 { p.move(to: q) } else { p.addLine(to: q) }
                        }
                    }
                    c.stroke(outline, with: .color(DesignTokens.powerTint), lineWidth: 1.pt)
                }
                for l in data.lines {
                    let p = Path { p in
                        var isOn = false
                        for i in run { guard let v = l.values[i] else { isOn = false; continue }; let q = CGPoint(x: x(i), y: y(v)); if isOn { p.addLine(to: q) } else { p.move(to: q) }; isOn = true }
                    }
                    c.stroke(p, with: .color(l.tint), style: StrokeStyle(lineWidth: 1.3, lineCap: .round, dash: [3, 2.5]))
                }
            }
            if runs.isEmpty {
                c.draw(Text(data.span == .day ? "No minute readings" : "Reading").font(.system(size: 10.pt)).foregroundColor(.secondary), at: CGPoint(x: size.width / 2, y: size.height / 2))
            }
        }
    }
    /// Wide faint strokes under a thin bright one: a blur would cost far more.
    private func glow(_ c: GraphicsContext, _ p: Path, _ tint: Color, _ k: Double) {
        let s = { (w: Double) in StrokeStyle(lineWidth: w, lineCap: .round, lineJoin: .round) }, dark = scheme == .dark
        c.stroke(p, with: .color(tint.opacity((dark ? 0.14 : 0.07) * k)), style: s(6))
        c.stroke(p, with: .color(tint.opacity((dark ? 0.28 : 0.14) * k)), style: s(3))
        c.stroke(p, with: .color(tint.opacity(k)), style: s(1.2))
    }

    private var pointer: some View {
        GeometryReader { g in
            Color.clear.contentShape(Rectangle())
                .onContinuousHover { phase in
                    guard case .active(let p) = phase else { cursor?.leave(id); if lit != nil { lit = nil }; return }
                    let ago = (1 - min(max(p.x / max(g.size.width, 1), 0), 1)) * data.span.seconds
                    cursor?.point(at: ago, from: id)
                    let now = data.nearest(ago).flatMap { data.band(at: 1 - p.y / max(g.size.height, 1), $0) }
                    if now != lit { lit = now }
                }
                .onTapGesture { p in
                    let ago = (1 - p.x / max(g.size.width, 1)) * data.span.seconds
                    if let i = data.nearest(ago), let k = data.band(at: 1 - p.y / max(g.size.height, 1), i), let s = data.bands[k].spot { pick(s) }
                }
        }
        .onDisappear { cursor?.leave(id) }
    }
}

/// The name of a graph and its figures, of now or of the moment pointed at. A view
/// of its own, so that moving the pointer redraws these words and no graph.
private struct StackHead: View {
    let title: String, data: StackData, lit: Int?
    let word: (Double) -> String
    let sum: ((Int) -> String)?
    let cursor: GraphCursor?
    @State private var ago: Double?

    /// One text run for the legend, so each mark and figure does not need a separate layout.
    private func legend(_ i: Int?) -> Text {
        let all = data.bands + data.lines
        guard let i else { return Text("Not read").foregroundColor(.secondary) }
        var label = Text(""), any = false
        for (k, b) in all.enumerated() {
            guard let v = b.values[i] else { continue }
            let alpha = lit == nil || lit == k ? 1.0 : 0.45
            let dot = k < data.bands.count ? "■ " : "━ "
            label = label + Text((any ? "  " : "") + dot).foregroundColor(b.tint.opacity(alpha))
                + Text(b.name + " ").foregroundColor(.secondary.opacity(alpha))
                + Text(word(v)).foregroundColor(.primary.opacity(alpha))
            any = true
        }
        return any ? label : Text("No reading").foregroundColor(.secondary)
    }

    var body: some View {
        let i = ago.map { data.nearest($0) } ?? data.ago.indices.last
        HStack(spacing: 6.pt) {
            Text(title).font(.system(size: 10.pt, weight: .semibold)).layoutPriority(2)
            legend(i)
            Spacer(minLength: 0)
            if let sum, let i { Text(sum(i)).fontWeight(.semibold) }
        }
        .font(DesignTokens.numericFont(size: 9)).lineLimit(1).minimumScaleFactor(0.82).frame(height: 13.pt)
        .onReceive(cursor?.$ago.eraseToAnyPublisher() ?? .init(Just(nil))) { ago = $0.flatMap { $0 <= data.span.seconds ? $0 : nil } }
    }
}

/// The moment pointed at, in every graph at once.
struct MomentLine: View {
    @ObservedObject var cursor: GraphCursor
    let span: Double
    var body: some View {
        GeometryReader { g in
            if let ago = cursor.ago, ago <= span {
                Rectangle().fill(Color.primary.opacity(0.5)).frame(width: 1.pt, height: g.size.height).offset(x: (1 - ago / span) * g.size.width)
            }
        }
        .allowsHitTesting(false)
    }
}

/// Heat part by part: a lane each, in the colour of its own warmth, with the fans as a
/// line over them, so that what warmed first and what cooled it is seen at once.
struct HeatLanes: View {
    let parts: [SensorReading.Part]
    /// For each reading, oldest first: seconds ago, each part's degrees, and the fans' share of full speed.
    let rows: [(ago: Double, heat: [Double?], fans: Double?)]
    let joined: [Bool], reach: [Double]
    let span: SensorSpan
    let pick: (SensorSpot) -> Void
    @Environment(\.graphCursor) private var cursor
    @State private var id = UUID()
    @State private var lane: Int?
    @State private var ago: Double?

    private static let across = 172
    private typealias Row = (ago: Double, heat: [Double?], fans: Double?)
    /// The reading of a moment, or the newest.
    private func row(_ ago: Double?) -> Row? {
        guard let ago else { return rows.last }
        guard let near = rows.indices.min(by: { abs(rows[$0].ago - ago) < abs(rows[$1].ago - ago) }), abs(rows[near].ago - ago) <= reach[near] else { return nil }
        return rows[near]
    }
    private func warmest(_ r: Row) -> Int? {
        var best: (Int, Double)?
        for (k, v) in r.heat.enumerated() {
            // By its degrees, which are what stands beside the word.
            if let v, v > best?.1 ?? -1 { best = (k, v) }
        }
        return best?.0
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 3.pt) {
            HStack(spacing: 6.pt) {
                Text("Heat by part").font(.system(size: 10.pt, weight: .semibold))
                let near = row(ago), shown = lane ?? near.flatMap(warmest)
                if let shown, parts.indices.contains(shown) {
                    let v = near?.heat[shown]
                    Circle().fill(v.map { SensorsView.color(parts[shown].warmth($0)) } ?? .secondary).frame(width: 6.pt, height: 6.pt)
                    Text(SensorSpot.part(parts[shown]).name + (lane == nil ? ", warmest" : "")).foregroundStyle(.secondary)
                    Text(SensorsView.degrees(v))
                }
                Spacer(minLength: 0)
                if let f = near?.fans {
                    Rectangle().fill(Color.primary).frame(width: 8.pt, height: 1.5.pt)
                    Text("Fans").foregroundStyle(.secondary)
                    Text("\(Int((f * 100).rounded()))%")
                }
            }
            .font(DesignTokens.numericFont(size: 9)).lineLimit(1).frame(height: 13.pt)
            Canvas { c, size in paint(c, size) }
            .overlay { if rows.isEmpty { Text(span == .day ? "No minute readings" : "Reading").font(.system(size: 10.pt)).foregroundStyle(.secondary) } }
            .frame(height: (CGFloat(parts.count) * 5).pt)
            .background(RoundedRectangle(cornerRadius: 4.pt).fill(Color.secondary.opacity(0.06)))
            .clipShape(RoundedRectangle(cornerRadius: 4.pt))
            .overlay { if let cursor { MomentLine(cursor: cursor, span: span.seconds) } }
            .overlay {
                GeometryReader { g in
                    let at = { (p: CGPoint) in min(max(Int(p.y / max(g.size.height, 1) * Double(parts.count)), 0), max(parts.count - 1, 0)) }
                    Color.clear.contentShape(Rectangle())
                        .onContinuousHover { phase in
                            guard case .active(let p) = phase else { cursor?.leave(id); lane = nil; return }
                            cursor?.point(at: (1 - min(max(p.x / max(g.size.width, 1), 0), 1)) * span.seconds, from: id)
                            if lane != at(p) { lane = at(p) }
                        }
                        .onTapGesture { p in if parts.indices.contains(at(p)) { pick(.part(parts[at(p)])) } }
                }
            }
            .explain(PanelHints.sensorLanes)
        }
        .onReceive(cursor?.$ago.eraseToAnyPublisher() ?? .init(Just(nil))) { ago = $0.flatMap { $0 <= span.seconds ? $0 : nil } }
        .onDisappear { cursor?.leave(id) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Heat by part")
        .accessibilityValue(rows.last.map { r in zip(parts, r.heat).map { "\(SensorSpot.part($0).name) \(SensorsView.degrees($1))" }.joined(separator: ", ") } ?? "")
    }

    private func paint(_ c: GraphicsContext, _ size: CGSize) {
        guard !parts.isEmpty else { return }
        let high = size.height / Double(parts.count)
        if let i = picture() { c.draw(Image(decorative: i, scale: 1).interpolation(.none), in: CGRect(origin: .zero, size: size)) }
        for k in 1..<max(parts.count, 2) { c.fill(Path(CGRect(x: 0, y: Double(k) * high - 0.4, width: size.width, height: 0.8)), with: .color(Color(nsColor: .windowBackgroundColor).opacity(0.75))) }
        if let lane { c.stroke(Path(roundedRect: CGRect(x: 0.5, y: Double(lane) * high + 0.5, width: size.width - 1, height: high - 1), cornerRadius: 1), with: .color(.primary), lineWidth: 1) }
        // One place every two points, the middle of what fell there, or a day of fans going on and off is a black bar.
        var line = Path(), isOn = false, wide: (at: Int, sum: Double, count: Double)?
        func put() {
            guard let w = wide else { return }
            let p = CGPoint(x: Double(w.at) * 2 + 1, y: size.height - 1.5 - w.sum / w.count * (size.height - 3))
            if isOn { line.addLine(to: p) } else { line.move(to: p) }
            (isOn, wide) = (true, nil)
        }
        for (n, r) in rows.enumerated() {
            guard let f = r.fans else { put(); isOn = false; continue }
            if !joined[n] { put(); isOn = false }
            let at = min(Int((1 - r.ago / span.seconds) * size.width / 2), max(Int(size.width / 2) - 1, 0))
            if let w = wide, w.at == at { wide = (at, w.sum + f, w.count + 1) } else { put(); wide = (at, f, 1) }
        }
        put()
        c.stroke(line, with: .color(Color(nsColor: .windowBackgroundColor).opacity(0.8)), style: StrokeStyle(lineWidth: 2.6, lineJoin: .round))
        c.stroke(line, with: .color(.primary.opacity(0.9)), style: StrokeStyle(lineWidth: 1, lineJoin: .round))
    }

    /// One dot for each part and column, stretched to fit. A picture is far cheaper than two thousand rectangles.
    private func picture() -> CGImage? {
        let w = Self.across, h = parts.count
        guard h > 0 else { return nil }
        var px = [UInt8](repeating: 0, count: w * h * 4)
        var peak = [Double](repeating: -.infinity, count: w * h)
        for (n, r) in rows.enumerated() {
            let from = min(Int((1 - r.ago / span.seconds) * Double(w)), w - 1), next = n + 1 < rows.count ? rows[n + 1].ago : r.ago
            let to = n + 1 < rows.count && joined[n + 1] ? Int((1 - next / span.seconds) * Double(w)) : from
            guard from < w, to >= 0 else { continue }
            for (k, v) in r.heat.enumerated() {
                guard let v else { continue }
                let c = MacModel.heat(parts[k].warmth(v), dark: true) * 235
                for x in max(from, 0)...min(max(to, from), w - 1) {
                    let o = (k * w + x) * 4
                    // The warmest of a column stands for it.
                    guard v > peak[o / 4] else { continue }
                    peak[o / 4] = v
                    (px[o], px[o + 1], px[o + 2], px[o + 3]) = (UInt8(c.x), UInt8(c.y), UInt8(c.z), 255)
                }
            }
        }
        return px.withUnsafeMutableBytes { CGContext(data: $0.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage() }
    }
}
