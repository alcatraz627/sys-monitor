import SwiftUI

/// A compact sparkline over a `RingBuffer`, in the look chosen in Settings. Drawn via
/// SwiftUI `Canvas` rather than Swift Charts because we want a tight,
/// per-tick redraw without the framework overhead — a ~60-point Path is
/// microseconds of work per update and adds essentially nothing to RSS.
///
/// The trace wears its metric's own colour and never the severity colour: a
/// trace tinted by the current value would repaint a spike from 30 s ago as
/// calm because now is calm. "Now" is the dot at its end and the header value.
struct GraphView: View {

    /// How the graph maps values to vertical space.
    enum ScaleMode {
        /// Fixed range — what every graph used to do. Best when the data's
        /// dynamic range is naturally well-known (e.g. CPU 0..1).
        case fixed(ClosedRange<Double>)
        /// Auto-zoom to the observed min/max within the window, padded.
        /// `minSpan` keeps the graph from amplifying microscopic noise
        /// (e.g. a steady-state system at 50% memory shouldn't draw a
        /// roller-coaster trace from 0.502 → 0.504). Best when the
        /// signal sits in a narrow band that fixed-range would flatten.
        case auto(minSpan: Double)
    }

    let buffer: RingBuffer
    let height: CGFloat
    let scaleMode: ScaleMode
    /// Show the resolved min/max as tiny corner labels. Auto-scaled
    /// graphs need this: auto-zoom renders a 2% wobble with the same
    /// full-frame shape a fixed graph uses for 0–100%, and with a
    /// neutral trace, shape is the only history channel — the labels
    /// are what keep the two graphs from teaching contradictory
    /// readings.
    let showRangeLabels: Bool
    let tint: Color
    /// How a stored value is said when a moment is pointed at. Nil leaves the
    /// graph without a pointer.
    let readout: ((Double) -> String)?
    @Environment(\.graphCursor) private var cursor
    @Environment(\.looks) private var looks
    /// How the ends of the scale are written.
    let rangeLabel: (Double) -> String
    /// Readings further apart than this are not joined.
    let gap: Double?
    /// When now is. Nil for the newest reading, which is the same unless what is drawn has stopped answering.
    let end: Double?
    /// How far from a reading a moment pointed at may be.
    let reach: Double
    /// Drawn this way whatever the setting, for the pictures that offer it.
    var fixed: GraphLook?
    /// Times at which the line starts again.
    let breaks: [Double]
    /// Every reading there is, for the figure at the pointer, where the line shows fewer.
    let exact: RingBuffer?
    /// A second, fainter line over the first: the highest of each part of it.
    let highs: [HistoryPoint]
    private var look: GraphLook { fixed ?? looks.graph }

    init(
        buffer: RingBuffer,
        height: CGFloat = 26,
        scaleMode: ScaleMode = .fixed(0...1),
        showRangeLabels: Bool = false,
        tint: Color = .secondary,
        readout: ((Double) -> String)? = nil,
        rangeLabel: @escaping (Double) -> String = { String(format: "%.0f%%", $0 * 100) },
        gap: Double? = nil,
        end: Double? = nil,
        reach: Double = 6,
        fixed: GraphLook? = nil,
        breaks: [Double] = [],
        exact: RingBuffer? = nil,
        highs: [HistoryPoint] = []
    ) {
        (self.breaks, self.exact, self.highs) = (breaks, exact, highs)
        self.reach = reach
        (self.rangeLabel, self.gap, self.end) = (rangeLabel, gap, end)
        self.fixed = fixed
        self.readout = readout
        self.tint = tint
        self.buffer = buffer
        self.height = height
        self.scaleMode = scaleMode
        self.showRangeLabels = showRangeLabels
    }

    var body: some View {
        Canvas { ctx, size in
            let pts = buffer.points
            guard !pts.isEmpty else { return }

            // X maps to the full window even if the buffer hasn't filled
            // yet — that's why a freshly-started graph "grows in from the
            // right" rather than spanning the whole width with a tiny
            // wavy line in the middle.
            let windowEnd = end ?? pts.last!.timestamp
            let span = max(buffer.windowSeconds, 0.001)
            let valueRange = self.resolvedRange(points: pts)
            let valSpan = max(valueRange.upperBound - valueRange.lowerBound, 0.001)

            let trace = Trace(points: pts.map { p in
                let v = min(max(p.value, valueRange.lowerBound), valueRange.upperBound)
                return (p.timestamp, (v - valueRange.lowerBound) / valSpan)
            }, end: windowEnd, window: span, gap: gap, breaks: breaks)
            if !highs.isEmpty {
                let over = Trace(points: highs.map { ($0.timestamp, (min(max($0.value, valueRange.lowerBound), valueRange.upperBound) - valueRange.lowerBound) / valSpan) }, end: windowEnd, window: span, gap: gap, breaks: breaks)
                let p = Path { p in for run in over.runs { p.addLines(run.map { CGPoint(x: ($0.at - (windowEnd - span)) / span * size.width, y: (size.height - 2) * (1 - $0.height) + 1) }) } }
                ctx.stroke(p, with: .color(tint.opacity(0.45)), style: StrokeStyle(lineWidth: 0.8, lineJoin: .round))
            }
            if pts.count > 1 { look.draw(trace, in: &ctx, size: size, tint: tint) } else {
                let q = trace.points[0], c = CGPoint(x: min((q.at - (windowEnd - span)) / span * size.width, size.width - 3), y: (size.height - 2) * (1 - q.height) + 1)
                ctx.fill(Path(ellipseIn: CGRect(origin: c, size: .zero).insetBy(dx: -2.5, dy: -2.5)), with: .color(tint))
            }

            // Says why there is no line, where there is room to.
            if gap != nil || !breaks.isEmpty {
                for (a, b) in zip(pts, pts.dropFirst()) where b.timestamp - a.timestamp > gap ?? .infinity || breaks.contains(where: { $0 > a.timestamp && $0 <= b.timestamp }) {
                    let x = { (t: Double) in (t - (windowEnd - span)) / span * size.width }, from = max(x(a.timestamp), 0), to = x(b.timestamp)
                    let t = ctx.resolve(Text("Not read").font(.system(size: 9.pt)).foregroundColor(.secondary))
                    if to - from > t.measure(in: size).width + 6.pt { ctx.draw(t, at: CGPoint(x: (from + to) / 2, y: size.height / 2)) }
                }
            }

            if showRangeLabels {
                for (value, y) in [(valueRange.upperBound, 1.0), (valueRange.lowerBound, size.height - 1)] {
                    let t = ctx.resolve(Text(rangeLabel(value)).font(.system(size: 8.pt, weight: .medium, design: .monospaced)).foregroundColor(.secondary))
                    let s = t.measure(in: size), top = y < 2 ? y : y - s.height
                    // On a ground of its own, so the trace does not run through the figure.
                    ctx.fill(Path(roundedRect: CGRect(x: 1.pt, y: top, width: s.width + 4.pt, height: s.height), cornerRadius: 2.pt), with: .color(Color(nsColor: .windowBackgroundColor).opacity(0.72)))
                    ctx.draw(t, at: CGPoint(x: 3.pt, y: top), anchor: .topLeading)
                }
            }
        }
        .frame(height: height.pt)
        .background(
            RoundedRectangle(cornerRadius: 3.pt)
                .fill(Color.secondary.opacity(0.06))
        )
        .clipShape(RoundedRectangle(cornerRadius: 3.pt))
        .overlay {
            if let cursor, let readout {
                GraphMark(cursor: cursor, buffer: exact ?? buffer, end: end, range: resolvedRange(points: buffer.points),
                          tint: tint, readout: readout, reach: reach)
            }
        }
    }

    /// Decide the y-axis range based on the scale mode. For `.auto`, snap
    /// to the min/max of the visible window with a 10% pad — but never
    /// less than `minSpan` so a flat trace doesn't become a noise plot.
    private func resolvedRange(points: [HistoryPoint]) -> ClosedRange<Double> {
        switch scaleMode {
        case .fixed(let r):
            return r
        case .auto(let minSpan):
            let values = points.map { $0.value } + highs.map(\.value)
            guard let lo = values.min(), let hi = values.max() else { return 0...1 }
            // Guard against minSpan = 0 callers — a true flat trace
            // would otherwise divide by zero downstream.
            let span = max(hi - lo, max(minSpan, 0.001))
            let center = (lo + hi) / 2
            let pad = span * 0.1
            let low  = max(0, center - span / 2 - pad)
            let top = center + span / 2 + pad
            // A share stops at the whole. Degrees and watts do not.
            let high = hi <= 1 && minSpan <= 1 ? min(1, top) : top
            return low...high
        }
    }
}
