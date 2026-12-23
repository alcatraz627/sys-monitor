import SwiftUI

/// The Sensors tab: the Mac seen from above with its lid off, each part in the
/// colour of its own warmth. Point at a part for its last ten minutes; press to
/// stay on it.
struct SensorsView: View {
    @ObservedObject var model: SensorModel
    /// Rests on this part, for a render.
    static var previewSpot: Spot?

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
        static let names: [SensorReading.Part: String] = [.cpu: "CPU", .gpu: "Graphics", .ssd: "Storage", .wifi: "Wi-Fi", .battery: "Battery",
                                                         .airLeft: "Air, left", .airRight: "Air, right", .shell: "Case"]
    }
    @State private var pinned: Spot = .part(.cpu)
    @State private var over: Spot?
    private var spot: Spot { over ?? pinned }

    var body: some View {
        VStack(alignment: .leading, spacing: 7.pt) {
            if let r = model.now {
                board(r)
                reading(r)
                graph
            } else {
                Text(model.isAbsent ? "No sensors on this Mac" : "Reading").font(.system(size: 11.pt)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120.pt)
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 250.pt, maxHeight: .infinity, alignment: .top)
        .onAppear { if let s = Self.previewSpot { pinned = s }; model.start() }
        .onDisappear { model.stop() }
    }

    // MARK: - The Mac from above

    private func board(_ r: SensorReading) -> some View {
        let hasBattery = r.heat[.battery] != nil
        return GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack {
                RoundedRectangle(cornerRadius: 12.pt).fill(Color.primary.opacity(0.045))
                RoundedRectangle(cornerRadius: 12.pt).strokeBorder(tint(.shell, r).opacity(r.heat[.shell] == nil ? 0.25 : 0.55), lineWidth: 1)
                vent(.airLeft, r).position(x: w * 0.15, y: 7.pt)
                vent(.airRight, r).position(x: w * 0.85, y: 7.pt)
                // Only what this Mac has, so one with a single fan or none still sits in the middle.
                HStack(spacing: 5.pt) {
                    if let f = r.fans.first { fan(f, r.fans.count > 1 ? "Left fan" : "Fan") }
                    if r.heat[.ssd] != nil { small(.ssd, r) }
                    if r.heat[.cpu] != nil { chip(.cpu, r) }
                    if r.heat[.gpu] != nil { chip(.gpu, r) }
                    if r.heat[.wifi] != nil { small(.wifi, r) }
                    if r.fans.count > 1 { fan(r.fans[1], "Right fan") }
                }
                .position(x: w * 0.5, y: hasBattery ? h * 0.36 : h * 0.5)
                if hasBattery { battery(r).position(x: w * 0.5, y: h * 0.80) }
            }
        }
        .frame(height: hasBattery ? 158.pt : 104.pt)
    }

    private func chip(_ p: SensorReading.Part, _ r: SensorReading) -> some View {
        let c = tint(p, r)
        return VStack(spacing: 0) {
            Text(Spot.part(p).name).font(.system(size: 9.pt, weight: .semibold)).foregroundStyle(.secondary)
            Text(Self.degrees(r.heat[p]?.average)).font(DesignTokens.numericFont(size: 16, weight: .bold))
        }
        .frame(width: 50.pt, height: 58.pt)
        .background(RoundedRectangle(cornerRadius: 7.pt).fill(RadialGradient(colors: [c.opacity(0.62), c.opacity(0.22)], center: .center, startRadius: 2, endRadius: 40.pt)))
        .modifier(Pointed(at: .part(p), spot: spot, tint: c, radius: 7.pt, over: $over, pinned: $pinned, exists: r.heat[p] != nil))
        .shadow(color: c.opacity(0.35), radius: 7.pt)
    }

    private func small(_ p: SensorReading.Part, _ r: SensorReading) -> some View {
        let c = tint(p, r)
        return VStack(spacing: 1.pt) {
            Image(systemName: p == .ssd ? "internaldrive" : "wifi").font(.system(size: 9.pt, weight: .semibold)).foregroundStyle(.secondary)
            Text(Self.degrees(r.heat[p]?.average)).font(DesignTokens.numericFont(size: 10, weight: .semibold))
        }
        .frame(width: 29.pt, height: 36.pt)
        .background(RoundedRectangle(cornerRadius: 5.pt).fill(c.opacity(0.30)))
        .modifier(Pointed(at: .part(p), spot: spot, tint: c, radius: 5.pt, over: $over, pinned: $pinned, exists: r.heat[p] != nil))
    }

    private func battery(_ r: SensorReading) -> some View {
        let c = tint(.battery, r)
        return HStack(spacing: 3.pt) {
            ForEach(0..<6, id: \.self) { _ in RoundedRectangle(cornerRadius: 3.pt).fill(c.opacity(0.26)) }
        }
        .overlay {
            HStack(spacing: 4.pt) {
                Image(systemName: "battery.100percent").font(.system(size: 10.pt)).foregroundStyle(.secondary)
                Text(Self.degrees(r.heat[.battery]?.average)).font(DesignTokens.numericFont(size: 11, weight: .semibold))
            }
        }
        .frame(width: 306.pt, height: 40.pt)
        .modifier(Pointed(at: .part(.battery), spot: spot, tint: c, radius: 4.pt, over: $over, pinned: $pinned, exists: r.heat[.battery] != nil))
    }

    private func vent(_ p: SensorReading.Part, _ r: SensorReading) -> some View {
        let c = tint(p, r)
        return HStack(spacing: 2.pt) { ForEach(0..<11, id: \.self) { _ in Capsule().fill(c.opacity(0.85)).frame(width: 3.5.pt, height: 5.pt) } }
            .padding(3.pt)
            .modifier(Pointed(at: .part(p), spot: spot, tint: c, radius: 4.pt, over: $over, pinned: $pinned, exists: r.heat[p] != nil))
    }

    private func fan(_ f: SensorReading.Fan, _ name: String) -> some View {
        let c = Self.color(f.share)
        return ZStack {
            Blades().fill(Color.primary.opacity(0.10)).padding(6.pt)
            Circle().stroke(Color.primary.opacity(spot == .fans ? 0.30 : 0.10), lineWidth: 3.5.pt)
            Circle().trim(from: 0, to: f.rpm < 1 ? 0 : max(f.share, 0.02)).stroke(c, style: .init(lineWidth: 3.5.pt, lineCap: .round)).rotationEffect(.degrees(-90))
            Text(f.rpm < 1 ? "Off" : "\(Int((f.rpm / 10).rounded()) * 10)").font(DesignTokens.numericFont(size: 11, weight: .bold))
        }
        .frame(width: 60.pt, height: 60.pt)
        .modifier(Pointed(at: .fans, spot: spot, tint: c, radius: 30.pt, over: $over, pinned: $pinned, exists: true, isOutlined: false))
        .accessibilityLabel("\(name), \(Int(f.rpm)) turns a minute")
    }

    // MARK: - What is pointed at

    private func reading(_ r: SensorReading) -> some View {
        HStack(spacing: 6.pt) {
            Text(spot.name).font(.system(size: 12.pt, weight: .semibold))
            Text(figure(r)).font(DesignTokens.numericFont(size: 12, weight: .semibold)).foregroundStyle(spotTint(r))
            Text(more(r)).font(DesignTokens.numericFont(size: 10)).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 0)
            if let w = r.draw {
                HStack(spacing: 4.pt) {
                    Image(systemName: "bolt.fill").font(.system(size: 9.pt)).foregroundStyle(DesignTokens.powerTint)
                    Text(Self.watts(w)).font(DesignTokens.numericFont(size: 11, weight: .semibold))
                }
                .padding(.horizontal, 7.pt).frame(height: 20.pt)
                .background(RoundedRectangle(cornerRadius: 5.pt).fill(Color.primary.opacity(0.06)))
                .modifier(Pointed(at: .power, spot: spot, tint: DesignTokens.powerTint, radius: 5.pt, over: $over, pinned: $pinned, exists: true))
            }
        }
        .frame(height: 22.pt)
    }

    private func figure(_ r: SensorReading) -> String {
        switch spot {
        case .part(let p): return Self.degrees(r.heat[p]?.average)
        case .fans:        return r.fans.map { "\(Int($0.share * 100))%" }.joined(separator: " and ")
        case .power:       return r.draw.map(Self.watts) ?? ""
        }
    }
    private func more(_ r: SensorReading) -> String {
        switch spot {
        case .part(let p): return r.heat[p].map { $0.count > 1 && $0.hottest - $0.average >= 1 ? "hottest spot \(Self.degrees($0.hottest))" : "" } ?? ""
        case .fans:        return "of full speed"
        case .power:       return r.input.map { "\(Self.watts($0)) from the charger" } ?? (r.heat[.battery] == nil ? "" : "on battery")
        }
    }

    @ViewBuilder private var graph: some View {
        switch spot {
        case .part(let p):
            if let b = model.past[p] { GraphView(buffer: b, height: 58.pt, scaleMode: .auto(minSpan: 6), showRangeLabels: false, tint: spotTint(model.now), readout: { Self.degrees($0) }) }
        case .fans:
            GraphView(buffer: model.pastFan, height: 58.pt, scaleMode: .auto(minSpan: 600), tint: spotTint(model.now), readout: { "\(Int($0)) rpm" })
        case .power:
            GraphView(buffer: model.pastDraw, height: 58.pt, scaleMode: .auto(minSpan: 8), tint: DesignTokens.powerTint, readout: Self.watts)
        }
    }

    // MARK: - Colour and words

    /// What is cool and what is hot for each part. A battery at 45 is as far gone as a chip at 100.
    private static let range: [SensorReading.Part: ClosedRange<Double>] = [
        .cpu: 35...104, .gpu: 35...104, .ssd: 28...75, .wifi: 32...85, .battery: 20...46, .airLeft: 28...75, .airRight: 28...75, .shell: 20...45]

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

/// A part of the picture that answers the pointer: lit under it, ringed when it is the one shown.
private struct Pointed: ViewModifier {
    let at: SensorsView.Spot, spot: SensorsView.Spot, tint: Color, radius: CGFloat
    @Binding var over: SensorsView.Spot?
    @Binding var pinned: SensorsView.Spot
    let exists: Bool
    /// A round part shows it in its own ring.
    var isOutlined = true
    func body(content: Content) -> some View {
        content
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(tint.opacity(!isOutlined ? 0 : spot == at ? 1 : 0.35), lineWidth: spot == at ? 1.5 : 0.75))
            .contentShape(Rectangle())
            .onHover { inside in if inside { over = at } else if over == at { over = nil } }
            .onTapGesture { pinned = at }
            .explain(at.name + PanelHints.sensorSpot)
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
            .opacity(exists ? 1 : 0).allowsHitTesting(exists)
    }
}

/// A fan's blades. Drawn, not turning: a wheel that turns all day would warm the Mac it reports on.
private struct Blades: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let c = CGPoint(x: r.midX, y: r.midY), out = r.width / 2, inner = out * 0.52
        for i in 0..<9 {
            let a = Double(i) / 9 * 2 * .pi, at = { (radius: CGFloat, turn: Double) in CGPoint(x: c.x + radius * cos(a + turn), y: c.y + radius * sin(a + turn)) }
            p.move(to: at(inner, 0))
            p.addQuadCurve(to: at(out, 0.42), control: at(out * 0.82, 0.02))
            p.addLine(to: at(out, 0.62))
            p.addQuadCurve(to: at(inner, 0.26), control: at(out * 0.80, 0.28))
            p.closeSubpath()
        }
        return p
    }
}
