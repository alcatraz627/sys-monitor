import Combine
import SwiftUI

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
    /// Readings further apart than this many seconds are not joined.
    var gap: Double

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
            let c = Int((1 - ago[i] / span.seconds) * Double(count)), sum = bands.reduce(0) { $0 + ($1.values[i] ?? 0) } + (lines.first?.values[i] ?? 0) * 1e-3
            if sum >= best[c]?.sum ?? -1 { best[c] = (i, sum) }
        }
        return best.values.map(\.i).sorted()
    }
    /// The places of readings that follow one another without a gap, and have a figure in every band.
    func runs(_ all: [Int]) -> [[Int]] {
        all.reduce(into: []) { r, i in
            guard bands.allSatisfy({ $0.values[i] != nil }) else { return r.append([]) }
            if let last = r.last?.last, ago[last] - ago[i] <= gap { r[r.count - 1].append(i) } else { r.append([i]) }
        }.filter { !$0.isEmpty }
    }
    /// The reading nearest to a moment, if there is one near it.
    func nearest(_ seconds: Double) -> Int? {
        ago.indices.min { abs(ago[$0] - seconds) < abs(ago[$1] - seconds) }.flatMap { abs(ago[$0] - seconds) <= max(gap / 2, 3) ? $0 : nil }
    }
    /// The band at a height of the plot, 0 at its foot, in one reading.
    func band(at height: Double, _ i: Int) -> Int? {
        var sum = 0.0
        for (k, b) in bands.enumerated() { sum += b.values[i] ?? 0; if height * top <= sum { return k } }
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
        .accessibilityValue(data.ago.indices.last.map { i in data.bands.map { "\($0.name) \(word($0.values[i] ?? 0))" }.joined(separator: ", ") } ?? "No reading yet")
    }

    private var plot: some View {
        Canvas { c, size in
            let runs = data.runs(data.columns(Int(size.width / 1.5))), top = max(data.top, 0.001)
            let x = { (i: Int) in (1 - data.ago[i] / data.span.seconds) * size.width }, y = { (v: Double) in size.height - min(v / top, 1) * (size.height - 1.5) }
            for run in runs {
                var floor = run.map { _ in 0.0 }
                for (k, b) in data.bands.enumerated() {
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
                for l in data.lines {
                    let p = Path { p in
                        var isOn = false
                        for i in run { guard let v = l.values[i] else { isOn = false; continue }; let q = CGPoint(x: x(i), y: y(v)); if isOn { p.addLine(to: q) } else { p.move(to: q) }; isOn = true }
                    }
                    c.stroke(p, with: .color(l.tint), style: StrokeStyle(lineWidth: 1.3, lineCap: .round, dash: [3, 2.5]))
                }
            }
            if runs.isEmpty {
                c.draw(Text(data.span == .day ? "The day fills in, a minute at a time" : "Reading").font(.system(size: 10.pt)).foregroundColor(.secondary), at: CGPoint(x: size.width / 2, y: size.height / 2))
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

    var body: some View {
        let i = ago.map { data.nearest($0) } ?? data.ago.indices.last
        HStack(spacing: 7.pt) {
            Text(title).font(.system(size: 10.pt, weight: .semibold)).layoutPriority(2)
            ForEach(Array((data.bands + data.lines).enumerated()), id: \.offset) { k, b in
                HStack(spacing: 3.pt) {
                    RoundedRectangle(cornerRadius: 1.5.pt).fill(b.tint).frame(width: 6.pt, height: k < data.bands.count ? 6.pt : 1.5.pt)
                    Text(b.name).foregroundStyle(.secondary)
                    Text(i.flatMap { b.values[$0] }.map(word) ?? "\u{2013}")
                }
                .opacity(lit == nil || lit == k ? 1 : 0.45)
            }
            Spacer(minLength: 0)
            if let sum, let i { Text(sum(i)).fontWeight(.semibold) }
        }
        .font(DesignTokens.numericFont(size: 9)).lineLimit(1).minimumScaleFactor(0.8).frame(height: 13.pt)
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
    let span: SensorSpan, gap: Double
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
        guard let near = rows.min(by: { abs($0.ago - ago) < abs($1.ago - ago) }), abs(near.ago - ago) <= max(gap / 2, 3) else { return nil }
        return near
    }
    private func warmest(_ r: Row) -> Int? {
        var best: (Int, Double)?
        for (k, v) in r.heat.enumerated() { if let v, parts[k].warmth(v) > best?.1 ?? -1 { best = (k, parts[k].warmth(v)) } }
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
        var line = Path(), last: Double?
        for r in rows {
            guard let f = r.fans else { last = nil; continue }
            let p = CGPoint(x: (1 - r.ago / span.seconds) * size.width, y: size.height - 1.5 - f * (size.height - 3))
            if let l = last, l - r.ago <= gap { line.addLine(to: p) } else { line.move(to: p) }
            last = r.ago
        }
        c.stroke(line, with: .color(Color(nsColor: .windowBackgroundColor).opacity(0.8)), style: StrokeStyle(lineWidth: 2.6, lineJoin: .round))
        c.stroke(line, with: .color(.primary.opacity(0.9)), style: StrokeStyle(lineWidth: 1, lineJoin: .round))
    }

    /// One dot for each part and column, stretched to fit. A picture is far cheaper than two thousand rectangles.
    private func picture() -> CGImage? {
        let w = Self.across, h = parts.count
        guard h > 0 else { return nil }
        var px = [UInt8](repeating: 0, count: w * h * 4)
        for (n, r) in rows.enumerated() {
            let from = Int((1 - r.ago / span.seconds) * Double(w)), next = n + 1 < rows.count ? rows[n + 1].ago : r.ago
            let to = r.ago - next <= gap ? Int((1 - next / span.seconds) * Double(w)) : from
            guard from < w, to >= 0 else { continue }
            for (k, v) in r.heat.enumerated() {
                guard let v else { continue }
                let c = MacModel.heat(parts[k].warmth(v), dark: true) * 235
                for x in max(from, 0)...min(max(to, from), w - 1) {
                    let o = (k * w + x) * 4
                    // The warmest of a column stands for it.
                    if px[o + 3] != 0, from == x, n > 0, let was = rows[n - 1].heat[k], was > v { continue }
                    (px[o], px[o + 1], px[o + 2], px[o + 3]) = (UInt8(c.x), UInt8(c.y), UInt8(c.z), 255)
                }
            }
        }
        return px.withUnsafeMutableBytes { CGContext(data: $0.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage() }
    }
}
