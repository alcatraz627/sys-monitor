import AppKit
import SwiftUI

/// Bars that slide to their new length without costing the app anything.
///
/// The slide is handed to the window server as a Core Animation change of
/// width on a plain coloured layer. The same slide drawn by SwiftUI redraws
/// the panel for every frame, which was most of what the open panel cost.
struct BarLayers: NSViewRepresentable {
    /// Each value is 0 to 1.
    var values: [Double]
    var colors: [NSColor]
    var perRow = 1
    var gap: CGFloat = 2
    var radius: CGFloat = 2
    /// The empty part of each bar, or nil for none.
    var track: NSColor?

    func makeNSView(context: Context) -> BarLayersView { BarLayersView() }
    func updateNSView(_ v: BarLayersView, context: Context) { v.show(self) }
}

final class BarLayersView: NSView {
    private var bars: BarLayers?
    private var tracks: [CALayer] = []
    private var fills: [CALayer] = []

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

    private func slot(_ i: Int, _ b: BarLayers) -> CGRect {
        let rows = (b.values.count + b.perRow - 1) / b.perRow
        let w = (bounds.width - b.gap * CGFloat(b.perRow - 1)) / CGFloat(b.perRow)
        let h = (bounds.height - b.gap * CGFloat(rows - 1)) / CGFloat(max(rows, 1))
        return CGRect(x: CGFloat(i % b.perRow) * (w + b.gap), y: CGFloat(i / b.perRow) * (h + b.gap),
                      width: max(w, 0), height: max(h, 0))
    }

    private func filled(_ i: Int, _ b: BarLayers) -> CGRect {
        var r = slot(i, b)
        let v = min(max(b.values[i], 0), 1)
        r.size.width = v < 0.005 ? 0 : r.width * v
        return r
    }

    private func apply(animated: Bool) {
        guard let b = bars, let host = layer, bounds.width > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        while fills.count < b.values.count {
            let t = CALayer(), f = CALayer()
            f.anchorPoint = .zero
            host.addSublayer(t); host.addSublayer(f)
            tracks.append(t); fills.append(f)
        }
        while fills.count > b.values.count {
            tracks.removeLast().removeFromSuperlayer()
            fills.removeLast().removeFromSuperlayer()
        }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            for i in b.values.indices {
                tracks[i].frame = slot(i, b)
                tracks[i].cornerRadius = b.radius
                tracks[i].backgroundColor = b.track?.cgColor
                let f = fills[i], to = filled(i, b)
                let from = f.presentation()?.bounds.width ?? f.bounds.width
                f.position = to.origin
                f.bounds = CGRect(origin: .zero, size: to.size)
                f.cornerRadius = min(b.radius, to.width / 2)
                f.backgroundColor = b.colors[min(i, b.colors.count - 1)].cgColor
                guard animated, abs(from - to.width) > 0.5 else { continue }
                let a = CABasicAnimation(keyPath: "bounds.size.width")
                a.fromValue = from
                a.toValue = to.width
                a.duration = Motion.slowTime
                a.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0, 0, 1)
                f.add(a, forKey: "width")
            }
        }
        CATransaction.commit()
    }

    /// Layers do not appear in a render made without a screen, so one draws the
    /// bars itself.
    override func draw(_ dirty: NSRect) {
        guard let b = bars, NSGraphicsContext.current?.isDrawingToScreen == false else { return }
        for i in b.values.indices {
            if let t = b.track {
                t.setFill()
                NSBezierPath(roundedRect: slot(i, b), xRadius: b.radius, yRadius: b.radius).fill()
            }
            b.colors[min(i, b.colors.count - 1)].setFill()
            let r = filled(i, b)
            if r.width > 0 { NSBezierPath(roundedRect: r, xRadius: min(b.radius, r.width / 2), yRadius: b.radius).fill() }
        }
    }
}
