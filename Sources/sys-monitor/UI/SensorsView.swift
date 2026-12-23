import Combine
import SwiftUI

/// The Sensors tab: the Mac with its keyboard off, every sensor in the colour of its
/// own warmth. Point at a part for its last ten minutes. Press it to go close, where
/// each square shows its own figure and can be followed. Point at the graph and the
/// whole Mac is drawn as it was at that moment.
struct SensorsView: View {
    @ObservedObject var model: SensorModel
    var levels = SensorReading.Levels()
    /// The panel can be seen. Nothing is read while it is covered.
    var isSeen = true
    /// Too little room for the whole of it.
    var scrolls = false
    /// Rests on this part, close to it, or at a moment gone by, for a render.
    static var previewSpot: SensorSpot?
    static var previewTile: Int?
    static var previewClose = false
    static var previewAgo: Double?

    @Environment(\.graphCursor) private var cursor
    @State private var id = UUID()
    @State private var over: SensorSpot?
    @State private var overTile: Int?
    /// The bars beside the chip have no sensor, and still have a name.
    @State private var overMemory = false
    /// Where the pointer is on the drawing, and where it last pressed.
    @State private var pointer: CGPoint?
    @State private var pressed: CGPoint?
    /// The drawing is on its way to or from a close-up, and is not yet what the pointer is over.
    @State private var isMoving = false
    /// The moment pointed at in a graph: when it was read, or that nothing was.
    @State private var then: Moment = .now
    private enum Moment: Equatable { case now, at(TimeInterval), unread }
    private static let ageWidth: CGFloat = 74

    private var spot: SensorSpot { over ?? pinned }
    private var tile: Int? { over == nil ? model.pinnedTile : overTile }
    /// What was picked, or the first thing this Mac has.
    private var pinned: SensorSpot { model.spots.contains(model.pinned) ? model.pinned : model.spots.first ?? model.pinned }

    var body: some View {
        Group {
            page
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .onAppear {
            model.levels = levels
            if isSeen || SensorModel.fixture != nil { model.start(for: id) }
            guard let s = Self.previewSpot else { return }
            model.pick(s, tile: Self.previewTile, close: Self.previewClose)
            if let ago = Self.previewAgo { cursor?.point(at: ago, from: UUID()) }
        }
        .onDisappear { model.stop(for: id) }
        .onChange(of: isSeen) { $0 ? model.start(for: id) : model.stop(for: id) }
        .onChange(of: levels) { model.levels = $0 }
        .onReceive(cursor?.$ago.eraseToAnyPublisher() ?? .init(Just(nil))) { find($0) }
        .onChange(of: model.now) { _ in find(cursor?.ago) }
        // The keyboard has moved on, and the pointer has not. It counts again once it moves.
        .onChange(of: model.keyed) { _ in (over, overTile, pointer) = (nil, nil, nil) }
        .onChange(of: over) { model.pointed = $0 }
    }

    /// Only a different reading redraws the Mac, not each step of the pointer.
    private func find(_ ago: Double?) {
        let next: Moment = ago.map { model.moment(ago: $0).map(Moment.at) ?? .unread } ?? .now
        if next != then { then = next }
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: 6.pt) {
            if let now = model.now {
                let r = { () -> SensorReading in
                    switch then {
                    case .now:       return now
                    case .at(let t): return model.reading(at: t) ?? now.unread
                    case .unread:    return now.unread
                    }
                }()
                if scrolls {
                    // What the reading says stays in view, and the Mac scrolls under it.
                    caption(r)
                    ScrollView { VStack(spacing: 6.pt) { drawing(r).opacity(then == .unread ? 0.6 : 1); graph } }
                } else {
                    drawing(r).opacity(then == .unread ? 0.6 : 1)
                    caption(r)
                    graph
                }
            } else {
                Text(model.isAbsent ? "No sensors on this Mac" : model.isSilent ? "The sensors do not answer" : "Reading")
                    .font(.system(size: 11.pt)).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 120.pt)
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: - The Mac

    private func drawing(_ r: SensorReading) -> some View {
        let plan = MacPlan(r), camera = model.isClose ? plan.camera(on: pinned, model.pinnedTile) : plan.whole
        return MacDrawing(reading: r, plan: plan, spot: spot, tile: tile, focus: model.isClose ? plan.focus(pinned, model.pinnedTile) : nil, camera: camera)
            .animation(Motion.slow, value: camera)
            .aspectRatio(MacPlan.width / plan.tall, contentMode: .fit)
            // On the hinge, where no figure is, so a picture of the past is not taken for now.
            .overlay { if case .at = then, let age, !model.isClose { GeometryReader { g in past(age).position(x: g.size.width / 2, y: g.size.height * 0.208) } } }
            // On the drawing itself, which is narrower than the panel on a short screen.
            .overlay {
                GeometryReader { geo in
                    let u = geo.size.width / MacPlan.width * camera.zoom
                    let inside = { (p: CGPoint) in CGPoint(x: p.x / u + camera.x, y: p.y / u + camera.y) }
                    let look = { (p: CGPoint?) in
                        // Close up only the piece that is lit answers.
                        let lit = model.isClose ? plan.focus(pinned, model.pinnedTile)?.insetBy(dx: -1, dy: -1) : nil
                        let onMemory = !model.isClose && p.map(inside).map { q in plan.memory.contains { $0.insetBy(dx: -1, dy: -1).contains(q) } } ?? false
                        if overMemory != onMemory { overMemory = onMemory }
                        let found = p.map(inside).flatMap { q in lit?.contains(q) == false ? nil : plan.spot(at: q) }.flatMap { !model.isClose || $0.spot == pinned ? $0 : nil }
                        if over != found?.spot { over = found?.spot }
                        if overTile != found?.tile { overTile = found?.tile }
                    }
                    Color.clear.contentShape(Rectangle())
                        .onContinuousHover { phase in
                            if case .active(let p) = phase { pointer = p } else { pointer = nil }
                            if !isMoving { look(pointer) }
                        }
                        .onTapGesture { p in if !isMoving { press(p, plan.spot(at: inside(p))) } }
                        .gesture(MagnificationGesture().onEnded { by in
                            if by < 0.9 { model.isClose = false } else if by > 1.1, !model.isClose, let over { model.pick(over, tile: MacPlan.picksPlace(over) ? overTile : nil, close: true) }
                        })
                        .onChange(of: camera) { _ in isMoving = true; (over, overTile) = (nil, nil) }
                        // Counted from the last change, so a second one starts it again.
                        .task(id: camera) {
                            guard isMoving else { return }
                            try? await Task.sleep(nanoseconds: UInt64((Motion.slowTime + 0.05) * 1e9))
                            guard !Task.isCancelled else { return }
                            isMoving = false
                            look(pointer)
                        }
                }
            }
            .frame(minHeight: (plan.tall * 0.85).pt, idealHeight: plan.tall.pt, maxHeight: plan.tall.pt)
            .frame(maxWidth: .infinity)
            .explain(overMemory ? "Memory" + (r.levels.memory.map { ", \(Int(($0 * 100).rounded()))% in use" } ?? "") : !model.isClose ? PanelHints.sensorBoard : hasSensors(pinned) ? PanelHints.sensorSquare : PanelHints.sensorWhole)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("The Mac's sensors")
            .accessibilityChildren {
                ForEach(model.spots, id: \.self) { s in
                    Button { model.pick(s, close: s.hasCloseUp) } label: { Text(Self.name(s, in: r)) }.accessibilityValue(says(s, nil, r))
                }
            }
    }

    private func past(_ age: String) -> some View {
        Label(age, systemImage: "clock.arrow.circlepath").font(DesignTokens.numericFont(size: 10, weight: .semibold))
            .padding(.horizontal, 6.pt).frame(height: 18.pt)
            .background(Capsule().fill(Color(nsColor: .windowBackgroundColor).opacity(0.85))).overlay(Capsule().stroke(Color.primary.opacity(0.25), lineWidth: 0.5))
            .allowsHitTesting(false)
    }

    private func press(_ p: CGPoint, _ found: (spot: SensorSpot, tile: Int?)?) {
        let isAgain = pressed.map { hypot($0.x - p.x, $0.y - p.y) < 4 } ?? false
        pressed = p
        guard model.isClose else {
            if let found { model.pick(found.spot, tile: MacPlan.picksPlace(found.spot) ? found.tile : nil, close: true) }
            return
        }
        // Close up, a square is followed. Pressing it again, the same place again, or anything else steps back,
        // and what was followed stays followed.
        if !isAgain, let found, found.spot == pinned, let t = found.tile, t != model.pinnedTile { model.pinnedTile = t } else {
            model.isClose = false
            pressed = nil
        }
    }

    // MARK: - What it says

    private func hasSensors(_ s: SensorSpot) -> Bool {
        if case .part(let p) = s { return (model.now?.heat[p]?.spots.count ?? 0) > 1 }
        return false
    }
    /// The two storage chips are things of their own, so they are told apart by name.
    private func title(_ r: SensorReading) -> String {
        if spot == .part(.ssd), let tile, hasSensors(spot) { return "Storage \(tile + 1)" }
        return Self.name(spot, in: r)
    }
    /// A laptop's two fans sit on either side, as they are drawn. Any others are numbered.
    static func name(_ s: SensorSpot, in r: SensorReading) -> String {
        if case .fan(let i) = s, r.fans.count == 2, r.heat[.display] != nil { return i == 0 ? "Left fan" : "Right fan" }
        return s.name
    }
    /// How long ago a fan that is still last turned, when that was seen.
    private func lastTurned(_ i: Int) -> String? {
        guard then == .now, let end = model.past.last?.at,
              let at = model.past.last(where: { $0.reading.fans.indices.contains(i) && $0.reading.fans[i].isTurning })?.at, end > at else { return nil }
        return "ran " + GraphCursor.age(end - at)
    }
    /// How long ago the moment pointed at was.
    private var age: String? {
        guard let last = model.past.last?.at else { return nil }
        switch then {
        case .at(let t): return last > t ? GraphCursor.age(last - t) : nil
        case .unread:    return nil
        // Opened again, it shows the last reading until the next one is in.
        case .now:       return SensorModel.fixture == nil && monoSeconds() - last > SensorModel.gap ? GraphCursor.age(monoSeconds() - last) : nil
        }
    }

    private func caption(_ r: SensorReading) -> some View {
        let v = then == .unread ? nil : SensorModel.value(spot, tile, in: r)
        return VStack(alignment: .leading, spacing: 1.pt) {
            HStack(spacing: 6.pt) {
                Circle().fill(dot(v) ?? Color.secondary.opacity(0.3)).frame(width: 8.pt, height: 8.pt).opacity(dot(v) == nil && v != nil ? 0 : 1)
                Text(title(r)).font(.system(size: 12.pt, weight: .semibold))
                Text(then == .unread ? "No reading" : says(spot, tile, r)).font(DesignTokens.numericFont(size: 13, weight: .bold))
                if then == .now, let t = trend(r) {
                    Image(systemName: t > 0 ? "arrow.up.right" : "arrow.down.right").font(.system(size: 9.pt, weight: .bold)).foregroundStyle(.secondary)
                        .explain("\(t > 0 ? "Up" : "Down") \(Int((Self.isFahrenheit ? abs(t) * 1.8 : abs(t)).rounded()))\u{00B0} in the last minute")
                }
                if let age { Text(age).font(DesignTokens.numericFont(size: 10)).foregroundStyle(.secondary).fixedSize().frame(minWidth: Self.ageWidth.pt, alignment: .leading) }
                if over == nil, model.pinnedTile != nil, then == .now { IconAction("xmark.circle.fill", .secondary, PanelHints.sensorAll, quiet: true) { model.pinnedTile = nil } }
                Spacer(minLength: 0)
                if pinned.hasCloseUp {
                    IconAction(model.isClose ? "arrow.down.right.and.arrow.up.left" : "plus.magnifyingglass", .secondary, model.isClose ? PanelHints.sensorBack : PanelHints.sensorClose) {
                        model.isClose.toggle()
                    }
                }
                if model.now?.draw != nil {
                    HStack(spacing: 4.pt) {
                        Image(systemName: "bolt.fill").font(.system(size: 9.pt)).foregroundStyle(spot == .power ? AnyShapeStyle(DesignTokens.powerTint) : AnyShapeStyle(.secondary))
                        if spot != .power { Text(r.draw.map(Self.watts) ?? "\u{2013}").font(DesignTokens.numericFont(size: 11, weight: .semibold)) }
                    }
                    .padding(.horizontal, 7.pt).frame(height: 20.pt)
                    .background(RoundedRectangle(cornerRadius: 5.pt).fill(Color.primary.opacity(spot == .power ? 0.12 : 0.06)))
                    .contentShape(Rectangle())
                    .onTapGesture { model.pick(.power) }
                    .explain(PanelHints.sensorWatts).accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
                }
            }
            .frame(height: 22.pt)
            Text(then == .unread ? " " : more(r)).font(DesignTokens.numericFont(size: 10)).foregroundStyle(.secondary).lineLimit(1).padding(.leading, 14.pt)
        }
    }

    private func says(_ s: SensorSpot, _ tile: Int?, _ r: SensorReading) -> String {
        guard let v = SensorModel.value(s, tile, in: r) else { return "Asleep" }
        switch s {
        case .part:  return Self.degrees(v) + (Self.isFahrenheit ? "F" : "C")
        case .fan:   return v < 1 ? "Off" : "\(Int((v / 10).rounded()) * 10) rpm"
        case .power: return Self.watts(v)
        default:     return "\(Int((v * 100).rounded()))%"
        }
    }

    /// The second line: where the figure stands among the others, or what else is known.
    private func more(_ r: SensorReading) -> String {
        var parts: [String] = []
        switch spot {
        case .part(let p):
            let h = r.heat[p], n = h?.spots.count ?? 0
            if let tile, n > 1 { parts.append("Sensor \(tile + 1) of \(n)") }
            if p == .battery, tile == nil { parts.append(n > 1 ? "Average of \(n)" : "1 sensor") }
            if p != .battery, n > 1, let low = h?.coolest, let high = h?.hottest {
                parts.append(tile == nil ? "Average of \(n), \(Self.degrees(low)) to \(Self.degrees(high))" : "hottest \(Self.degrees(high))")
            }
            if p == .battery, let b = r.pack { parts.append("Pack: \(b.cycles) cycles, \(b.health)% health, " + String(format: "%.1f V", b.volts)) }
            if p == .ssd {
                let l = r.levels, known = [("Read ", l.read, ""), ("write ", l.written, ""), ("", l.free, " free")].filter { !$0.1.isEmpty }.map { $0.0 + $0.1 + $0.2 }
                if !known.isEmpty { parts = [known.joined(separator: ", ")] }
            }
            if p == .charger { parts.append(source(r)) }
            if tile == nil, [.cpu, .gpu, .fabric].contains(p) { parts.append(MacDrawing.chipName) }
        case .fan(let i):
            guard r.fans.indices.contains(i) else { break }
            parts.append(r.fans[i].isTurning ? "\(Int((r.fans[i].share * 100).rounded()))% of its full \(Int(r.fans[i].most)) rpm" : "Full speed is \(Int(r.fans[i].most)) rpm")
            if !r.fans[i].isTurning, let t = lastTurned(i) { parts.append(t) }
        case .power: parts.append(source(r))
        default: break
        }
        return parts.isEmpty ? " " : parts.joined(separator: "  \u{00B7}  ")
    }
    private func source(_ r: SensorReading) -> String {
        if let w = r.input { return "\(Self.watts(w)) from the charger" }
        return r.levels.isPluggedIn.map { $0 ? "Plugged in" : "On battery" } ?? " "
    }

    private func dot(_ v: Double?) -> Color? {
        guard case .part(let p) = spot, let v else { return nil }
        return Self.color(Self.warmth(p, v))
    }
    /// How far the figure moved in the last minute, when it is worth an arrow.
    private func trend(_ r: SensorReading) -> Double? {
        guard case .part = spot, let a = SensorModel.value(spot, tile, in: r),
              let b = model.moment(ago: 60).flatMap(model.reading(at:)).flatMap({ SensorModel.value(spot, tile, in: $0) }), abs(a - b) >= 1.5 else { return nil }
        return a - b
    }

    // MARK: - Ten minutes

    private var graph: some View {
        let line = model.line(spot, tile)
        let (least, tint, word): (Double, Color, (Double) -> String) = {
            switch spot {
            case .part:  return (6, .orange, { Self.degrees($0) })
            case .fan:   return (600, .secondary, { "\(Int(($0 / 10).rounded()) * 10)" })
            case .power: return (8, DesignTokens.powerTint, Self.watts)
            default:     return (0.1, .secondary, { "\(Int(($0 * 100).rounded()))%" })
            }
        }()
        // A fan that has not turned is flat on the floor of its own full range, not of a made-up one.
        var scale = GraphView.ScaleMode.auto(minSpan: least)
        if case .fan(let i) = spot, let f = model.now?.fans, f.indices.contains(i), line.points.allSatisfy({ $0.value < 1 }) { scale = .fixed(0...max(f[i].most, 1)) }
        return VStack(spacing: 2.pt) {
            GraphView(buffer: line, height: 46, scaleMode: scale, showRangeLabels: line.count > 1, tint: tint, readout: word, rangeLabel: word, gap: SensorModel.gap, end: model.past.last?.at)
                .explain(PanelHints.sensorMoment)
                .overlay { if line.count < 2 { Text("No history yet").font(.system(size: 10.pt)).foregroundStyle(.secondary).allowsHitTesting(false) } }
            HStack(spacing: 5.pt) {
                Text("10 min ago")
                Spacer(minLength: 0)
                if case .part = spot {
                    Text("Cool")
                    LinearGradient(colors: [0, 0.25, 0.5, 0.75, 1].map(Self.color), startPoint: .leading, endPoint: .trailing).frame(width: 56.pt, height: 4.pt).clipShape(Capsule())
                    Text("Hot")
                    Spacer(minLength: 0)
                }
                Text("Now")
            }
            .font(.system(size: 9.pt)).foregroundStyle(.secondary)
        }
    }

    // MARK: - Colour and words

    /// What is cool and what is hot for each part. A battery at 45 is as far gone as a chip at 100.
    private static let range: [SensorReading.Part: ClosedRange<Double>] = [
        .cpu: 35...104, .gpu: 35...104, .fabric: 35...104, .power: 35...110, .board: 32...95, .charger: 28...85, .display: 22...50, .ssd: 28...75, .wifi: 32...85, .battery: 20...46, .airLeft: 28...75, .airRight: 28...75, .shell: 20...45]

    static func warmth(_ p: SensorReading.Part, _ degrees: Double) -> Double {
        let r = range[p] ?? 30...100
        return min(max((degrees - r.lowerBound) / (r.upperBound - r.lowerBound), 0), 1)
    }
    /// Blue when cool, through teal and gold, to red.
    static func color(_ share: Double) -> Color {
        let stops: [(Double, Double, Double)] = [(0.36, 0.60, 0.95), (0.20, 0.72, 0.72), (0.93, 0.74, 0.22), (0.96, 0.52, 0.18), (0.93, 0.26, 0.24)]
        let x = min(max(share, 0), 1) * Double(stops.count - 1), i = min(Int(x), stops.count - 2), f = x - Double(i), a = stops[i], b = stops[i + 1]
        return Color(red: a.0 + (b.0 - a.0) * f, green: a.1 + (b.1 - a.1) * f, blue: a.2 + (b.2 - a.2) * f)
    }

    static var isFahrenheit: Bool { Locale.current.measurementSystem == .us }
    /// A dash for a sensor that is asleep.
    static func degrees(_ c: Double?, fahrenheit: Bool = isFahrenheit) -> String {
        c.map { "\(Int((fahrenheit ? $0 * 9 / 5 + 32 : $0).rounded()))\u{00B0}" } ?? "\u{2013}"
    }
    static func watts(_ w: Double) -> String { w < 10 ? String(format: "%.1f W", w) : "\(Int(w.rounded())) W" }
}
