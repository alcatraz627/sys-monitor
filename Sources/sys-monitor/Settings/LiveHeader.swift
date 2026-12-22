import AppKit
import SwiftUI

/// The app's own icon, alive: its four bars are this Mac's cores and its line
/// is the last minute of CPU. Drawn after `assets/icon.svg`.
struct LiveIcon: View {
    let snapshot: MetricsSnapshot
    let side: CGFloat

    private static let low = Color(red: 0.24, green: 0.86, blue: 0.52)
    private static let mid = Color(red: 0.91, green: 0.77, blue: 0.28)
    private static let high = Color(red: 0.94, green: 0.42, blue: 0.35)
    private static let line = Color(red: 0.29, green: 0.66, blue: 1.0)

    /// The cores in four groups, each at the load of its busiest.
    static func bars(_ cores: [Double]) -> [Double] {
        guard !cores.isEmpty else { return [0.6, 0.87, 0.4, 0.7] }
        return (0..<4).map { i in
            let from = i * cores.count / 4, to = max((i + 1) * cores.count / 4, from + 1)
            return cores[min(from, cores.count - 1)..<min(to, cores.count)].max() ?? 0
        }
    }

    var body: some View {
        let u = side / 1024
        var cores: [Double] = []
        if case .ok(let c) = snapshot.cpu { cores = c.perCore }
        let values = Self.bars(cores)
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 185 * u * 1.24, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.16, green: 0.19, blue: 0.25), Color(red: 0.07, green: 0.08, blue: 0.11)],
                                     startPoint: .top, endPoint: .bottom))
                .overlay(RoundedRectangle(cornerRadius: 185 * u * 1.24, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75))
            ForEach(0..<4, id: \.self) { i in
                bar(values[i], u).offset(x: (170 + Double(i) * 125) * u, y: 190 * u)
            }
            trace(u)
            pill(Self.low, Double(snapshot.battery?.percent ?? 72) / 100, u).offset(x: 690 * u, y: 190 * u)
            pill(Self.line, memory, u).offset(x: 690 * u, y: 305 * u)
        }
        .frame(width: side, height: side)
        .animation(Motion.slow, value: values)
        .accessibilityHidden(true)
    }

    private var memory: Double {
        if case .ok(let m) = snapshot.memory, m.totalBytes > 0 { return Double(m.usedBytes) / Double(m.totalBytes) }
        return 0.5
    }

    private func bar(_ v: Double, _ u: CGFloat) -> some View {
        let w = 90 * u, h = 375 * u, r = 18 * u
        let tall = max(h * min(max(v, 0), 1), w * 0.4)
        return RoundedRectangle(cornerRadius: r).fill(Color.white.opacity(0.07))
            .frame(width: w, height: h)
            .overlay(alignment: .bottom) {
                // The colours belong to the track and start above a short bar,
                // so a bar's top says how high it is.
                RoundedRectangle(cornerRadius: min(r, tall / 2))
                    .fill(LinearGradient(colors: [Self.high, Self.mid, Self.low],
                                         startPoint: UnitPoint(x: 0.5, y: 1 - h / tall), endPoint: .bottom))
                    .frame(width: w, height: tall)
            }
    }

    private func trace(_ u: CGFloat) -> some View {
        Canvas { ctx, size in
            let p = snapshot.cpuHistory.points.suffix(40).map(\.value)
            let v = p.count > 2 ? p : [0.35, 0.45, 0.28, 0.65, 0.5, 0.8, 0.7, 1, 0.9]
            let low = v.min() ?? 0, span = max((v.max() ?? 1) - low, 0.05)
            let path = Path { path in
                for (i, y) in v.enumerated() {
                    let at = CGPoint(x: Double(i) / Double(v.count - 1) * size.width,
                                     y: size.height * (0.9 - 0.75 * (y - low) / span))
                    if i == 0 { path.move(to: at) } else { path.addLine(to: at) }
                }
            }
            var area = path
            area.addLine(to: CGPoint(x: size.width, y: size.height))
            area.addLine(to: CGPoint(x: 0, y: size.height))
            area.closeSubpath()
            ctx.fill(area, with: .linearGradient(Gradient(colors: [Self.line.opacity(0.5), Self.line.opacity(0)]),
                                                 startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            ctx.stroke(path, with: .color(Self.line), style: StrokeStyle(lineWidth: max(22 * u, 1), lineCap: .round, lineJoin: .round))
        }
        .frame(width: 700 * u, height: 240 * u)
        .offset(x: 165 * u, y: 610 * u)
    }

    private func pill(_ c: Color, _ v: Double, _ u: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 20 * u).fill(c.opacity(0.18))
            .overlay(alignment: .leading) {
                Capsule().fill(c).frame(width: 125 * u * v, height: 22 * u).padding(.leading, 25 * u)
            }
            .frame(width: 175 * u, height: 80 * u)
    }
}

/// Two slow waves in the icon's blues, one as high as the CPU load and one as
/// high as the memory in use. The window server moves them, so they cost the app nothing between
/// readings, and they hold still with Reduce Motion on.
struct LoadWaves: NSViewRepresentable {
    var cpu: Double
    var memory: Double

    func makeNSView(context: Context) -> LoadWavesView { LoadWavesView() }
    func updateNSView(_ v: LoadWavesView, context: Context) { v.show(cpu: cpu, memory: memory) }
}

final class LoadWavesView: NSView {
    private let waves = [CAShapeLayer(), CAShapeLayer()]
    private var levels = [0.3, 0.5]
    private var watch: NSObjectProtocol?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        waves.forEach { layer?.addSublayer($0) }
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    deinit { if let watch { NotificationCenter.default.removeObserver(watch) } }

    override var isFlipped: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(cpu: Double, memory: Double) {
        levels = [cpu, memory]
        rise(animated: true)
    }

    private func color(_ i: Int) -> NSColor { i == 0 ? .systemBlue : .systemTeal }
    private func height(_ i: Int) -> CGFloat { bounds.height * (0.18 + 0.62 * min(max(levels[i], 0), 1)) }

    /// Two wavelengths wide, so sliding by one ends where it began.
    private func shape(_ i: Int, height h: CGFloat) -> CGPath {
        let w = max(bounds.width, 1) * (i == 0 ? 1 : 1.35), path = CGMutablePath()
        path.move(to: .zero)
        for x in stride(from: 0, through: w * 2, by: 3) {
            let turn = x / w * 2 * .pi
            path.addLine(to: CGPoint(x: x, y: h * (0.72 + 0.20 * sin(turn + CGFloat(i) * 2) + 0.08 * sin(turn * 3))))
        }
        path.addLine(to: CGPoint(x: w * 2, y: 0))
        path.closeSubpath()
        return path
    }

    override func layout() {
        super.layout()
        rise(animated: false)
        drift()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        rise(animated: false)
    }

    private func rise(animated: Bool) {
        guard bounds.width > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            for (i, wave) in waves.enumerated() {
                let next = shape(i, height: height(i))
                if animated, !Motion.reduced, let from = wave.presentation()?.path ?? wave.path {
                    let a = CABasicAnimation(keyPath: "path")
                    a.fromValue = from
                    a.toValue = next
                    a.duration = Motion.slowTime * 3
                    wave.add(a, forKey: "rise")
                }
                wave.path = next
                wave.fillColor = color(i).withAlphaComponent(i == 0 ? 0.26 : 0.18).cgColor
            }
        }
        CATransaction.commit()
    }

    private func drift() {
        for (i, wave) in waves.enumerated() {
            wave.removeAnimation(forKey: "drift")
            guard !Motion.reduced else { continue }
            let a = CABasicAnimation(keyPath: "transform.translation.x")
            a.fromValue = 0
            a.toValue = -bounds.width * (i == 0 ? 1 : 1.35)
            a.duration = Motion.driftTime * (i == 0 ? 1 : 1.7)
            a.repeatCount = .infinity
            a.isRemovedOnCompletion = false
            wave.add(a, forKey: "drift")
        }
    }

    /// Nothing moves behind another window, or in one that is closed.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let watch { NotificationCenter.default.removeObserver(watch) }
        watch = nil
        guard let window else { return }
        watch = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification,
                                                       object: window, queue: .main) { [weak self] _ in
            guard let self else { return }
            if self.window?.occlusionState.contains(.visible) == true { self.drift() }
            else { self.waves.forEach { $0.removeAnimation(forKey: "drift") } }
        }
    }

    /// Layers do not appear in a render made without a screen, so one draws them.
    override func draw(_ dirty: NSRect) {
        guard let ctx = NSGraphicsContext.current, !ctx.isDrawingToScreen else { return }
        for i in waves.indices {
            ctx.cgContext.addPath(shape(i, height: height(i)))
            ctx.cgContext.setFillColor(color(i).withAlphaComponent(i == 0 ? 0.26 : 0.18).cgColor)
            ctx.cgContext.fillPath()
        }
    }
}

/// The card at the top of the Settings sidebar: the live icon, the name and
/// the version, over the waves.
struct LiveHeader: View {
    let snapshot: MetricsSnapshot

    var body: some View {
        HStack(spacing: 10.pt) {
            LiveIcon(snapshot: snapshot, side: 38.pt)
            VStack(alignment: .leading, spacing: 1.pt) {
                Text("sys-monitor").font(.system(size: 13.pt, weight: .semibold))
                Text("Settings \u{00B7} v\(AppFacts.version)")
                    .font(.system(size: 10.5.pt)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(10.pt)
        .background(LoadWaves(cpu: snapshot.cpuLoad ?? 0.3, memory: snapshot.memoryLoad ?? 0.5))
        .background(Color.primary.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 10.pt, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10.pt, style: .continuous).strokeBorder(Color.primary.opacity(0.09)))
    }
}

extension MetricsSnapshot {
    /// CPU in use, 0 to 1, or nil before the first reading.
    var cpuLoad: Double? { if case .ok(let c) = cpu { return c.overall }; return nil }
    /// Memory in use, 0 to 1, or nil before the first reading.
    var memoryLoad: Double? {
        if case .ok(let m) = memory, m.totalBytes > 0 { return Double(m.usedBytes) / Double(m.totalBytes) }
        return nil
    }
}
