import SwiftUI

/// How the panel's graphs and bars are drawn. A look changes the drawing and
/// never the reading: every one shows the same values on the same scale.
///
/// To add one: a case here, its drawing in `GraphLook.draw` or `BarLayersView`,
/// and nothing else. Settings, the previews and the renders list the cases.
struct Looks: Equatable {
    var graph = GraphLook.area
    var bar = BarLook.solid
    var cores = CoreLook.bars

    /// The look of the wash behind a row of text: plain, or lit at its tip.
    var wash: BarLook { bar == .glow ? .glow : .solid }
}

/// Light from the top edge in trouble's colour, for as long as there is any. A
/// calm Mac has none.
struct VerdictGlow: View {
    let level: Verdict.Level
    var body: some View {
        let on = level == .busy || level == .overloaded
        LinearGradient(colors: [VerdictRow.color(level).opacity(on ? 0.34 : 0), .clear], startPoint: .top, endPoint: .bottom)
            .frame(height: 110.pt)
            .animation(Motion.slow, value: level)
            .allowsHitTesting(false)
    }
}

private struct LooksKey: EnvironmentKey { static let defaultValue = Looks() }
extension EnvironmentValues {
    var looks: Looks {
        get { self[LooksKey.self] }
        set { self[LooksKey.self] = newValue }
    }
}

/// How a trace is drawn.
public enum GraphLook: String, CaseIterable, Sendable {
    case area, columns, dots, contour, neon
    public var displayName: String {
        switch self {
        case .area: return "Area"
        case .columns: return "Columns"
        case .dots: return "Dots"
        case .contour: return "Contour"
        case .neon: return "Neon"
        }
    }
}

/// How a bar that measures something is filled. The wash behind a row of text
/// is kept plain, or it would fight the words.
public enum BarLook: String, CaseIterable, Sendable {
    case solid, segments, glow, peaks
    public var displayName: String {
        switch self {
        case .solid: return "Solid"
        case .segments: return "Segments"
        case .glow: return "Glow"
        case .peaks: return "Peaks"
        }
    }
}

/// How the cores are laid out.
public enum CoreLook: String, CaseIterable, Sendable {
    case bars, columns, tiles
    public var displayName: String {
        switch self {
        case .bars: return "Bars"
        case .columns: return "Columns"
        case .tiles: return "Tiles"
        }
    }
}

/// A trace ready to draw: where it is in time and how high, 0 to 1.
struct Trace {
    var points: [(at: Double, height: Double)]
    /// The time at the right edge, and how much time the width holds.
    var end: Double
    var window: Double
    /// Longer than this between two readings, and the line stops and starts again.
    var gap: Double?
    /// Or it starts again at each of these times, where what is due when is known better than one gap can say.
    var breaks: [Double] = []

    /// The readings in runs, a run for each time without a gap.
    var runs: [[(at: Double, height: Double)]] {
        guard gap != nil || !breaks.isEmpty else { return [points] }
        return points.reduce(into: []) { r, p in
            if let last = r.last?.last, p.at - last.at <= gap ?? .infinity, !breaks.contains(where: { $0 > last.at && $0 <= p.at }) { r[r.count - 1].append(p) } else { r.append([p]) }
        }
    }

    /// The highest reading in each of `count` equal parts of the window, oldest
    /// first, nil where there was none. The parts are cut from the clock and
    /// not from the edge, so a column keeps its height as it moves left.
    func columns(_ count: Int) -> [Double?] {
        guard count > 0, window > 0 else { return [] }
        let each = window / Double(count), newest = Int((end / each).rounded(.down))
        var out = [Double?](repeating: nil, count: count)
        for p in points {
            let i = count - 1 - (newest - Int((p.at / each).rounded(.down)))
            if out.indices.contains(i) { out[i] = max(out[i] ?? 0, p.height) }
        }
        // Readings can come further apart than the columns do. A short hole
        // takes the reading before it; a long one is time nothing was read.
        let reach = Int((6 / each).rounded(.up))
        var last: (i: Int, v: Double)?
        for i in out.indices {
            if let v = out[i] { last = (i, v) } else if let l = last, i - l.i <= reach { out[i] = l.v }
        }
        return out
    }
}

extension GraphLook {
    func draw(_ t: Trace, in ctx: inout GraphicsContext, size: CGSize, tint: Color) {
        switch self {
        case .area, .contour, .neon: line(t, &ctx, size, tint)
        case .columns: columns(t, &ctx, size, tint)
        case .dots: dots(t, &ctx, size, tint)
        }
    }

    private func line(_ t: Trace, _ ctx: inout GraphicsContext, _ size: CGSize, _ tint: Color) {
        guard t.points.count >= 2, let last = t.points.last else { return }
        let runs = t.runs
        func x(_ at: Double) -> Double { (at - (t.end - t.window)) / max(t.window, 0.001) * size.width }
        // Inset by a point, so the stroke is not cut at the top or the foot.
        func y(_ h: Double) -> Double { (size.height - 2) * (1 - h) + 1 }
        func path(_ scale: Double) -> Path {
            Path { p in
                for run in runs {
                    for (i, q) in run.enumerated() {
                        let c = CGPoint(x: x(q.at), y: y(q.height * scale))
                        if i == 0 { p.move(to: c) } else { p.addLine(to: c) }
                    }
                }
            }
        }
        func stroke(_ p: Path, _ width: Double, _ opacity: Double) {
            ctx.stroke(p, with: .color(tint.opacity(opacity)), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
        }
        let top = path(1)
        if self != .neon {
            let area = Path { p in
                for run in runs where run.count > 1 {
                    p.move(to: CGPoint(x: x(run[0].at), y: size.height))
                    for q in run { p.addLine(to: CGPoint(x: x(q.at), y: y(q.height))) }
                    p.addLine(to: CGPoint(x: x(run[run.count - 1].at), y: size.height))
                    p.closeSubpath()
                }
            }
            ctx.fill(area, with: .linearGradient(Gradient(colors: [tint.opacity(self == .contour ? 0.16 : 0.34), tint.opacity(0.03)]),
                                                 startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
        }
        if self == .contour {
            // Lines at even steps under the trace, as a map draws a hill.
            for (step, opacity) in [(0.25, 0.22), (0.5, 0.36), (0.75, 0.52)] { stroke(path(step), 0.75, opacity) }
        }
        if self == .neon {
            // Wide faint strokes under a thin one: a blur would cost far more.
            stroke(top, 7, 0.12); stroke(top, 4, 0.22)
            ctx.stroke(top, with: .color(.white.opacity(0.55)), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
        }
        stroke(top, 1.4, 0.95)
        let c = CGPoint(x: x(last.at) - 2.5, y: min(max(y(last.height), 3), size.height - 3))
        for (r, opacity) in [(self == .neon ? 5.5 : 4, 0.25), (2, 1.0)] {
            ctx.fill(Path(ellipseIn: CGRect(origin: c, size: .zero).insetBy(dx: -r.pt, dy: -r.pt)), with: .color(tint.opacity(opacity)))
        }
    }

    /// Slim rounded bars, brighter towards now.
    private func columns(_ t: Trace, _ ctx: inout GraphicsContext, _ size: CGSize, _ tint: Color) {
        let pitch = 5.0.pt, count = max(Int(size.width / pitch), 1), each = size.width / Double(count)
        for (i, h) in t.columns(count).enumerated() {
            guard let h else { continue }
            let tall = max(size.height * h, 1.5), age = Double(i + 1) / Double(count)
            ctx.fill(Path(roundedRect: CGRect(x: Double(i) * each + 0.75, y: size.height - tall, width: each - 1.5, height: tall),
                          cornerRadius: (each - 1.5) / 2),
                     with: .color(tint.opacity(i == count - 1 ? 1 : 0.22 + 0.58 * age * age)))
        }
    }

    /// A board of small lamps, lit up to the reading.
    private func dots(_ t: Trace, _ ctx: inout GraphicsContext, _ size: CGSize, _ tint: Color) {
        let pitch = 4.0.pt, across = max(Int(size.width / pitch), 1), up = max(Int(size.height / pitch), 1)
        let dx = size.width / Double(across), dy = size.height / Double(up), r = min(dx, dy) * 0.34
        var lit = Path(), top = Path(), off = Path()
        for (i, h) in t.columns(across).enumerated() {
            let n = h.map { max(Int((Double(up) * $0).rounded()), 1) } ?? 0
            for j in 0..<up {
                let dot = CGRect(x: (Double(i) + 0.5) * dx - r, y: size.height - (Double(j) + 0.5) * dy - r, width: r * 2, height: r * 2)
                if j == n - 1 { top.addEllipse(in: dot) } else if j < n { lit.addEllipse(in: dot) } else { off.addEllipse(in: dot) }
            }
        }
        ctx.fill(off, with: .color(.secondary.opacity(0.16)))
        ctx.fill(lit, with: .color(tint.opacity(0.5)))
        ctx.fill(top, with: .color(tint))
    }
}

// MARK: - Cores

/// The cores as one drawing: how many to a row, how tall, and in what colour.
/// Eighteen bars that each laid themselves out on every reading were a good
/// part of what the open panel cost.
struct CorePlan {
    let look: CoreLook
    let count: Int

    var rows: Int { look != .bars || count <= 9 ? 1 : count <= 18 ? 2 : 3 }
    var perRow: Int { max(Int((Double(count) / Double(rows)).rounded(.up)), 1) }
    var gap: Double { 2 }
    var height: CGFloat {
        switch look {
        case .bars: return CGFloat(rows * 8 + (rows - 1) * 2).pt
        case .columns: return CGFloat(26).pt
        case .tiles: return CGFloat(16).pt
        }
    }

    func slot(_ i: Int, in size: CGSize) -> CGRect {
        let w = (size.width - gap * Double(perRow - 1)) / Double(perRow), h = (size.height - gap * Double(rows - 1)) / Double(rows)
        return CGRect(x: Double(i % perRow) * (w + gap), y: Double(i / perRow) * (h + gap), width: w, height: h)
    }

    func index(at p: CGPoint, in size: CGSize) -> Int? {
        let s = slot(0, in: size)
        let i = min(max(Int(p.y / (s.height + gap)), 0), rows - 1) * perRow + min(max(Int(p.x / (s.width + gap)), 0), perRow - 1)
        return (0..<count).contains(i) ? i : nil
    }

    func drawing(_ loads: [Double], _ bar: BarLook, _ color: (Double) -> NSColor) -> BarLayers {
        let track = NSColor.secondaryLabelColor.withAlphaComponent(0.18)
        switch look {
        case .bars, .columns:
            return BarLayers(values: loads, colors: loads.map(color), perRow: perRow, gap: gap, track: track, look: bar, vertical: look == .columns)
        case .tiles:
            // The whole tile is lit and its strength is the reading, so there
            // is no length for a bar look to change.
            return BarLayers(values: loads.map { _ in 1 }, colors: loads.map { color($0).withAlphaComponent(DesignTokens.cpuHeatOpacity($0)) },
                             perRow: perRow, gap: gap, radius: 3, track: nil, look: .solid)
        }
    }
}

// MARK: - Choosing one

/// One kind of look as a row of small live drawings, chosen by looking.
struct LookPicker<Look: Hashable, Picture: View>: View {
    let looks: [Look]
    let name: (Look) -> String
    @Binding var selection: Look
    @ViewBuilder let picture: (Look) -> Picture
    @State private var over: Look?

    var body: some View {
        HStack(spacing: 8.pt) {
            ForEach(looks, id: \.self) { l in
                let on = l == selection
                Button { selection = l } label: {
                    VStack(spacing: 4.pt) {
                        picture(l)
                            .frame(maxWidth: .infinity).frame(height: 30.pt)
                            .padding(6.pt)
                            .background(RoundedRectangle(cornerRadius: 7.pt, style: .continuous).fill(Color.primary.opacity(over == l ? 0.09 : 0.05)))
                            .overlay(RoundedRectangle(cornerRadius: 7.pt, style: .continuous)
                                .strokeBorder(on ? Color.accentColor : Color.primary.opacity(0.10), lineWidth: on ? 1.75 : 0.5))
                        Text(name(l)).font(.system(size: 11.pt, weight: on ? .semibold : .regular))
                            .foregroundStyle(on ? Color.primary : Color.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .onHover { over = $0 ? l : nil }
                .accessibilityLabel(name(l))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .animation(Motion.fast, value: over)
    }
}

/// Example readings for the pictures: a quiet start, a climb and a spike.
enum LookSample {
    static let buffer: RingBuffer = {
        var b = RingBuffer(windowSeconds: 60)
        for t in 0...60 {
            let x = Double(t)
            let spike = x > 38 && x < 46 ? 0.42 : 0
            b.append(HistoryPoint(timestamp: x, value: min(0.98, 0.28 + 0.13 * sin(x / 5) + 0.09 * sin(x / 1.7) + x / 260 + spike)))
        }
        return b
    }()
    static let cores: [Double] = [0.82, 0.64, 0.95, 0.38, 0.55, 0.21, 0.12, 0.46, 0.30, 0.08, 0.17, 0.05]
}
