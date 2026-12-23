import SwiftUI

/// The Sensors tab: the Mac with its keyboard off, every sensor in its place and
/// in the colour of its own warmth. Point at a part for its last ten minutes, or
/// at one square for that sensor. Press a part to go close to it. Point at the
/// graph and the whole Mac is drawn as it was at that moment.
struct SensorsView: View {
    @ObservedObject var model: SensorModel
    var life = MacDrawing.Life()
    /// Rests on this part, close to it, or at a moment gone by, for a render.
    static var previewSpot: Spot?
    static var previewClose = false
    static var previewAgo: Double?
    @Environment(\.graphCursor) private var cursor

    /// What can be pointed at.
    enum Spot: Hashable {
        case part(SensorReading.Part), fans, power
        var name: String {
            switch self {
            case .part(let p): return Self.names[p] ?? ""
            case .fans:  return "Fans"
            case .power: return "Whole Mac"
            }
        }
        static let names: [SensorReading.Part: String] = [.cpu: "CPU", .gpu: "Graphics", .fabric: "Rest of the chip", .power: "Power chip", .board: "Board",
                                                         .charger: "Charging", .ssd: "Storage", .wifi: "Wi-Fi", .battery: "Battery", .display: "Display",
                                                         .airLeft: "Air, left", .airRight: "Air, right", .shell: "Case"]
    }
    @State private var pinned: Spot = .part(.cpu)
    @State private var over: Spot?
    /// The one sensor under the pointer, on a part that has many.
    @State private var tile: Int?
    @State private var under: CGRect?
    private var spot: Spot { over ?? pinned }

    var body: some View {
        Group {
            if let cursor { Moment(cursor: cursor) { page(ago: $0) } } else { page(ago: Self.previewAgo) }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .onAppear {
            model.start()
            guard let s = Self.previewSpot else { return }
            pinned = s
            if Self.previewClose, let r = model.now { model.focus = MacPlan(r).areas.first { $0.spot == s }?.rect }
        }
        .onDisappear { model.stop() }
    }

    /// Redraws the tab, and nothing else in the panel, as the pointer moves over a graph.
    private struct Moment<Page: View>: View {
        @ObservedObject var cursor: GraphCursor
        @ViewBuilder let page: (Double?) -> Page
        var body: some View { page(cursor.ago ?? SensorsView.previewAgo) }
    }

    private func page(ago: Double?) -> some View {
        let then = ago.flatMap { model.reading(ago: $0) }
        return VStack(alignment: .leading, spacing: 7.pt) {
            if let r = then ?? model.now {
                drawing(r)
                reading(r, ago: then == nil ? nil : ago)
                graph
            } else {
                Text(model.isAbsent ? "No sensors on this Mac" : "Reading").font(.system(size: 11.pt)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120.pt)
            }
            Spacer(minLength: 0)
        }
    }

    private func drawing(_ r: SensorReading) -> some View {
        let plan = MacPlan(r), camera = plan.camera(on: model.focus)
        return MacDrawing(reading: r, plan: plan, spot: spot, tile: tile, life: life, camera: camera)
            .animation(Motion.slow, value: camera)
            // Whole at the panel's width, and never so small that its figures cannot be read.
            .aspectRatio(MacPlan.width / plan.height, contentMode: .fit)
            .frame(minHeight: (plan.height * 0.85).pt, idealHeight: plan.height.pt, maxHeight: plan.height.pt)
            .frame(maxWidth: .infinity)
            .overlay {
                GeometryReader { geo in
                    let u = geo.size.width / MacPlan.width * camera.zoom
                    let inside = { (p: CGPoint) in CGPoint(x: p.x / u + camera.x, y: p.y / u + camera.y) }
                    Color.clear.contentShape(Rectangle())
                        .onContinuousHover { phase in
                            var found: (spot: Spot, tile: Int?)?
                            if case .active(let p) = phase { found = plan.spot(at: inside(p)); under = plan.area(at: inside(p)) } else { under = nil }
                            if over != found?.spot { over = found?.spot }
                            if tile != found?.tile { tile = found?.tile }
                        }
                        .onTapGesture { p in
                            // Again on the same part, or on nothing, steps back.
                            guard let s = plan.spot(at: inside(p))?.spot, let a = plan.area(at: inside(p)), model.focus != a else { model.focus = nil; return }
                            pinned = s
                            model.focus = a
                        }
                        .gesture(MagnificationGesture().onEnded { by in if by > 1.1, let under { model.focus = under } else if by < 0.9 { model.focus = nil } })
                }
            }
            .overlay(alignment: .topTrailing) {
                if camera.zoom > 1 {
                    IconAction("arrow.down.right.and.arrow.up.left", .secondary, PanelHints.sensorBack) { model.focus = nil }
                        .background(RoundedRectangle(cornerRadius: 5.pt).fill(Color(nsColor: .windowBackgroundColor).opacity(0.9))).padding(5.pt).transition(Motion.arrive)
                }
            }
            .explain(PanelHints.sensorBoard)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Sensors")
            .accessibilityValue(SensorReading.Part.allCases.compactMap { p in r.heat[p].map { "\(Spot.part(p).name) \(Self.degrees($0.average))" } }.joined(separator: ", "))
    }

    // MARK: - What is pointed at

    private func reading(_ r: SensorReading, ago: Double?) -> some View {
        HStack(spacing: 6.pt) {
            Text(spot.name).font(.system(size: 12.pt, weight: .semibold))
            Text(figure(r)).font(DesignTokens.numericFont(size: 12, weight: .semibold)).foregroundStyle(spotTint(r))
            if ago == nil, let t = trend(r) {
                Image(systemName: t > 0 ? "arrow.up.right" : "arrow.down.right").font(.system(size: 9.pt, weight: .bold)).foregroundStyle(t > 0 ? Color.orange : .teal)
                    .explain("\(t > 0 ? "Up" : "Down") \(Int(abs(t).rounded())) in the last minute")
            }
            Text((ago.map { Self.ago($0) + ", " } ?? "") + more(r)).font(DesignTokens.numericFont(size: 10)).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 0)
            if let w = r.draw {
                HStack(spacing: 4.pt) {
                    Image(systemName: "bolt.fill").font(.system(size: 9.pt)).foregroundStyle(DesignTokens.powerTint)
                    Text(Self.watts(w)).font(DesignTokens.numericFont(size: 11, weight: .semibold))
                }
                .padding(.horizontal, 7.pt).frame(height: 20.pt)
                .background(RoundedRectangle(cornerRadius: 5.pt).fill(Color.primary.opacity(0.06)))
                .overlay(RoundedRectangle(cornerRadius: 5.pt).strokeBorder(DesignTokens.powerTint.opacity(spot == .power ? 1 : 0.35), lineWidth: spot == .power ? 1.5 : 0.75))
                .contentShape(Rectangle())
                .onHover { inside in if inside { over = .power } else if over == .power { over = nil } }
                .onTapGesture { pinned = .power }
                .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
            }
        }
        .frame(height: 22.pt)
    }

    private func figure(_ r: SensorReading) -> String {
        switch spot {
        case .part(let p): return Self.degrees(one(r, p) ?? r.heat[p]?.average)
        case .fans:        return r.fans.map { "\(Int($0.share * 100))%" }.joined(separator: " and ")
        case .power:       return r.draw.map(Self.watts) ?? ""
        }
    }
    /// How far a part's warmth moved in the last minute, when it is worth an arrow.
    private func trend(_ r: SensorReading) -> Double? {
        guard case .part(let p) = spot, let a = r.heat[p]?.average, let b = model.reading(ago: 60)?.heat[p]?.average, abs(a - b) >= 1.5 else { return nil }
        return a - b
    }
    static func ago(_ s: Double) -> String { s < 60 ? "\(Int(s)) s ago" : "\(Int(s) / 60)m \(Int(s) % 60)s ago" }
    /// The reading of the one sensor under the pointer.
    private func one(_ r: SensorReading, _ p: SensorReading.Part) -> Double? {
        guard over == .part(p), let tile, let h = r.heat[p], h.spots.indices.contains(tile), h.spots[tile] > 0 else { return nil }
        return h.spots[tile]
    }
    private func more(_ r: SensorReading) -> String {
        switch spot {
        case .part(let p):
            guard let h = r.heat[p], h.count > 1 else { return "" }
            if let tile, one(r, p) != nil { return "sensor \(tile + 1) of \(h.spots.count)" }
            return "\(Self.degrees(h.coolest)) to \(Self.degrees(h.hottest)), \(h.count) sensors"
        case .fans:        return "of full speed"
        case .power:       return r.input.map { "\(Self.watts($0)) from the charger" } ?? (r.heat[.battery] == nil ? "" : "on battery")
        }
    }

    @ViewBuilder private var graph: some View {
        switch spot {
        case .part(let p):
            let one = over == spot ? tile : nil
            let line = model.line { r in one.flatMap { i in r.heat[p].flatMap { $0.spots.indices.contains(i) && $0.spots[i] > 0 ? $0.spots[i] : nil } } ?? r.heat[p]?.average }
            GraphView(buffer: line, height: 50, scaleMode: .auto(minSpan: 6), tint: spotTint(model.now), readout: { Self.degrees($0) })
        case .fans:
            let line = model.line { r in r.fans.isEmpty ? nil : r.fans.map(\.rpm).reduce(0, +) / Double(r.fans.count) }
            GraphView(buffer: line, height: 50, scaleMode: .auto(minSpan: 600), tint: spotTint(model.now), readout: { "\(Int($0)) rpm" })
        case .power:
            GraphView(buffer: model.line(\.draw), height: 50, scaleMode: .auto(minSpan: 8), tint: DesignTokens.powerTint, readout: Self.watts)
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
    private func tint(_ p: SensorReading.Part, _ r: SensorReading) -> Color {
        r.heat[p].map { Self.color(Self.warmth(p, $0.average)) } ?? .secondary
    }
    private func spotTint(_ r: SensorReading?) -> Color {
        switch spot {
        case .part(let p): return r.map { tint(p, $0) } ?? .secondary
        case .fans:        return Self.color(r?.fans.map(\.share).max() ?? 0)
        case .power:       return DesignTokens.powerTint
        }
    }

    static func degrees(_ c: Double?, fahrenheit: Bool = Locale.current.measurementSystem == .us) -> String {
        c.map { "\(Int((fahrenheit ? $0 * 9 / 5 + 32 : $0).rounded()))\u{00B0}" } ?? ""
    }
    static func watts(_ w: Double) -> String { w < 10 ? String(format: "%.1f W", w) : "\(Int(w.rounded())) W" }
}
