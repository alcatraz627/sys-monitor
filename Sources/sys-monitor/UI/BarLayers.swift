import AppKit
import SwiftUI

/// Bars that slide to their new length without costing the app anything.
///
/// The slide is handed to the window server as a Core Animation change of
/// size on a coloured layer. The same slide drawn by SwiftUI redraws the panel
/// for every frame, which was most of what the open panel cost.
struct BarLayers: NSViewRepresentable {
    /// Each value is 0 to 1.
    var values: [Double]
    var colors: [NSColor]
    var perRow = 1
    var gap: CGFloat = 2
    var radius: CGFloat = 2
    /// The empty part of each bar, or nil for none.
    var track: NSColor?
    var look = BarLook.solid
    /// Bars that stand on their foot and grow up.
    var vertical = false

    func makeNSView(context: Context) -> BarLayersView { BarLayersView() }
    func updateNSView(_ v: BarLayersView, context: Context) { v.show(self) }
}

/// Where each bar goes and how much of it is filled. Kept apart from the
/// layers so that what is drawn on screen and in a picture cannot differ.
struct BarPlan {
    let bars: BarLayers
    let bounds: CGRect

    func slot(_ i: Int) -> CGRect {
        let b = bars, rows = (b.values.count + b.perRow - 1) / b.perRow
        let w = (bounds.width - b.gap * CGFloat(b.perRow - 1)) / CGFloat(b.perRow)
        let h = (bounds.height - b.gap * CGFloat(rows - 1)) / CGFloat(max(rows, 1))
        return CGRect(x: CGFloat(i % b.perRow) * (w + b.gap), y: CGFloat(i / b.perRow) * (h + b.gap),
                      width: max(w, 0), height: max(h, 0))
    }

    func filled(_ i: Int) -> CGRect {
        var r = slot(i)
        let v = min(max(bars.values[i], 0), 1), share = v < 0.005 ? 0 : CGFloat(v)
        if bars.vertical {
            r.origin.y += r.height * (1 - share)
            r.size.height *= share
        } else { r.size.width *= share }
        return r
    }

    /// The thin mark left at a value the bar reached a moment ago.
    func mark(_ i: Int, at peak: Double) -> CGRect {
        let s = slot(i), v = CGFloat(min(max(peak, 0), 1)), thick: CGFloat = 1.5
        return bars.vertical
            ? CGRect(x: s.minX, y: s.maxY - max(s.height * v, thick), width: s.width, height: thick)
            : CGRect(x: s.minX + max(s.width * v - thick, 0), y: s.minY, width: thick, height: s.height)
    }

    /// The windows a segmented bar shows through.
    var segments: CGPath {
        let p = CGMutablePath(), block = 4.0.pt, space = 1.5
        for i in bars.values.indices {
            let s = slot(i), along = bars.vertical ? s.height : s.width
            let n = max(Int((along + space) / (block + space)), 1), each = (along - space * CGFloat(n - 1)) / CGFloat(n)
            for k in 0..<n {
                let at = CGFloat(k) * (each + space)
                let r = bars.vertical ? CGRect(x: s.minX, y: s.maxY - at - each, width: s.width, height: each)
                                      : CGRect(x: s.minX + at, y: s.minY, width: each, height: s.height)
                let c = min(1, min(r.width, r.height) / 2)
                p.addRoundedRect(in: r, cornerWidth: c, cornerHeight: c)
            }
        }
        return p
    }

    func color(_ i: Int) -> NSColor { bars.colors[min(i, bars.colors.count - 1)] }

    /// Faint at the foot and lit at the tip.
    func glow(_ i: Int) -> [CGColor] {
        let c = color(i)
        return [c.withAlphaComponent(c.alphaComponent * 0.30).cgColor, c.withAlphaComponent(c.alphaComponent * 0.85).cgColor,
                (c.blended(withFraction: 0.45, of: .white) ?? c).withAlphaComponent(c.alphaComponent).cgColor]
    }
    static let glowStops: [NSNumber] = [0, 0.9, 1]
}

final class BarLayersView: NSView {
    private var bars: BarLayers?
    private var tracks: [CALayer] = []
    private var fills: [CALayer] = []
    /// Only the looks that need them have marks and gradients: every row of the
    /// list is one of these views.
    private var marks: [CALayer] = []
    /// The highest each bar has been, sinking slowly, and when that was worked out.
    private var peaks: [Double] = []
    private var peakAt = 0.0
    /// How much of the bar a peak sinks in a second.
    private static let sink = 0.06

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    /// The row or section behind the bars takes the clicks.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ next: BarLayers) {
        let first = bars == nil
        let now = CACurrentMediaTime(), sunk = (now - peakAt) * Self.sink
        peaks = next.values.indices.map { i in max(next.values[i], peaks.indices.contains(i) ? peaks[i] - sunk : 0) }
        peakAt = now
        if let was = bars, was.look != next.look {
            for l in tracks + fills + marks { l.removeFromSuperlayer() }
            tracks = []; fills = []; marks = []
        }
        bars = next
        apply(animated: !first && !Motion.reduced)
    }

    override func layout() {
        super.layout()
        apply(animated: false)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        apply(animated: false)
    }

    private func match(_ b: BarLayers, _ host: CALayer) {
        while fills.count < b.values.count {
            let t = CALayer(), f = b.look == .glow ? CAGradientLayer() : CALayer()
            f.anchorPoint = .zero
            host.addSublayer(t); host.addSublayer(f)
            tracks.append(t); fills.append(f)
            if b.look == .peaks {
                let m = CALayer()
                m.anchorPoint = .zero
                host.addSublayer(m)
                marks.append(m)
            }
        }
        while fills.count > b.values.count {
            tracks.removeLast().removeFromSuperlayer()
            fills.removeLast().removeFromSuperlayer()
            marks.popLast()?.removeFromSuperlayer()
        }
    }

    private func apply(animated: Bool) {
        guard let b = bars, let host = layer, bounds.width > 0 else { return }
        let plan = BarPlan(bars: b, bounds: bounds)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        match(b, host)
        if b.look == .segments {
            let m = host.mask as? CAShapeLayer ?? CAShapeLayer()
            m.frame = bounds
            m.path = plan.segments
            host.mask = m
        } else if host.mask != nil { host.mask = nil }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            for i in b.values.indices {
                tracks[i].frame = plan.slot(i)
                tracks[i].cornerRadius = b.radius
                tracks[i].backgroundColor = b.track?.cgColor
                let f = fills[i], to = plan.filled(i)
                let from = f.presentation()?.frame ?? f.frame
                f.position = to.origin
                f.bounds = CGRect(origin: .zero, size: to.size)
                f.cornerRadius = min(b.radius, min(to.width, to.height) / 2)
                if let g = f as? CAGradientLayer {
                    g.colors = plan.glow(i)
                    g.locations = BarPlan.glowStops
                    g.startPoint = b.vertical ? CGPoint(x: 0.5, y: 1) : CGPoint(x: 0, y: 0.5)
                    g.endPoint = b.vertical ? CGPoint(x: 0.5, y: 0) : CGPoint(x: 1, y: 0.5)
                } else {
                    f.backgroundColor = plan.color(i).cgColor
                }
                if b.look == .peaks {
                    marks[i].isHidden = peaks[i] < 0.02
                    sinkMark(i, plan, animated: animated)
                }
                guard animated else { continue }
                if b.vertical {
                    guard abs(from.height - to.height) > 0.5 else { continue }
                    slide(f, "bounds.size.height", from.height, to.height)
                    slide(f, "position.y", from.minY, to.minY)
                } else if abs(from.width - to.width) > 0.5 { slide(f, "bounds.size.width", from.width, to.width) }
            }
        }
        CATransaction.commit()
    }

    /// The mark jumps to a new peak and otherwise sinks at a steady pace until
    /// the next reading, all of it moved by the window server.
    private func sinkMark(_ i: Int, _ plan: BarPlan, animated: Bool) {
        let m = marks[i], here = plan.mark(i, at: peaks[i])
        // Far enough for the slowest update of the open panel.
        let ahead = 2.0, later = plan.mark(i, at: max(plan.bars.values[i], peaks[i] - Self.sink * ahead))
        m.backgroundColor = plan.color(i).blended(withFraction: 0.35, of: .labelColor)?.cgColor
        m.bounds = CGRect(origin: .zero, size: here.size)
        m.position = animated ? later.origin : here.origin
        guard animated else { return }
        let key = plan.bars.vertical ? "position.y" : "position.x"
        slide(m, key, plan.bars.vertical ? here.minY : here.minX, plan.bars.vertical ? later.minY : later.minX, over: ahead, even: true)
    }

    private func slide(_ l: CALayer, _ key: String, _ from: CGFloat, _ to: CGFloat, over time: Double = Motion.slowTime, even: Bool = false) {
        let a = CABasicAnimation(keyPath: key)
        a.fromValue = from
        a.toValue = to
        a.duration = time
        a.timingFunction = even ? CAMediaTimingFunction(name: .linear) : CAMediaTimingFunction(controlPoints: 0.2, 0, 0, 1)
        l.add(a, forKey: key)
    }

    /// Layers do not appear in a render made without a screen, so one draws the
    /// bars itself.
    override func draw(_ dirty: NSRect) {
        guard let b = bars, let ctx = NSGraphicsContext.current, !ctx.isDrawingToScreen else { return }
        let plan = BarPlan(bars: b, bounds: bounds), cg = ctx.cgContext
        cg.saveGState()
        defer { cg.restoreGState() }
        if b.look == .segments { cg.addPath(plan.segments); cg.clip() }
        for i in b.values.indices {
            if let t = b.track {
                t.setFill()
                NSBezierPath(roundedRect: plan.slot(i), xRadius: b.radius, yRadius: b.radius).fill()
            }
            let r = plan.filled(i)
            if r.width > 0, r.height > 0 {
                let shape = NSBezierPath(roundedRect: r, xRadius: min(b.radius, r.width / 2), yRadius: min(b.radius, r.height / 2))
                if b.look == .glow {
                    NSGradient(colors: plan.glow(i).compactMap(NSColor.init(cgColor:)), atLocations: [0, 0.9, 1], colorSpace: .sRGB)?
                        .draw(in: shape, angle: b.vertical ? -90 : 0)
                } else {
                    plan.color(i).setFill()
                    shape.fill()
                }
            }
            if b.look == .peaks, peaks.indices.contains(i), peaks[i] >= 0.02 {
                (plan.color(i).blended(withFraction: 0.35, of: .labelColor) ?? plan.color(i)).setFill()
                // A still picture has no past, so the mark stands a little ahead.
                plan.mark(i, at: min(max(peaks[i], b.values[i] + 0.14), 1)).fill()
            }
        }
    }
}
