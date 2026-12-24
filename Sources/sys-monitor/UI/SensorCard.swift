import simd
import SwiftUI

/// What is known about one part at one moment, in the words of the card.
struct SensorFacts: Equatable {
    struct Bar: Equatable { var name: String, share: Double, word: String, tint: RGBTint }
    enum RGBTint: Equatable { case cpu, even, graphics, memory, wired, squeezed, disk, power, battery, plain
        var color: Color {
            switch self {
            case .cpu:      return DesignTokens.cpuTint
            case .even:     return Color(red: 1.0, green: 0.50, blue: 0.30)
            case .graphics: return Color(red: 0.16, green: 0.76, blue: 0.62)
            case .memory:   return DesignTokens.memTint
            case .wired:    return Color(red: 0.36, green: 0.58, blue: 1.0)
            case .squeezed: return Color(red: 0.64, green: 0.48, blue: 1.0)
            case .disk:     return DesignTokens.diskTint
            case .power:    return DesignTokens.powerTint
            case .battery:  return Color(red: 0.92, green: 0.70, blue: 0.24)
            case .plain:    return .secondary
            }
        }
    }
    var title: String
    var figure: String
    var bars: [Bar] = []
    var lines: [String] = []

    private static func percent(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }
    /// Memory in the same gigabytes as the Memory section above it.
    private static func gb(_ v: Double) -> String { SizeText.gb(v / 1_073_741_824) }

    static func figure(_ s: SensorSpot, _ place: Int?, _ r: SensorReading) -> String {
        let l = r.levels.links, v = SensorModel.value(s, place, in: r)
        // A minute that was kept has no word on what was plugged in or how busy a core was.
        if r.isKept, v == nil {
            switch s {
            case .media, .headphones: return ""
            case .fan: break
            default: return "Not kept"
            }
        }
        switch s {
        case .part(let p):   return v.map { SensorsView.degrees($0) + (SensorsView.isFahrenheit ? "F" : "C") } ?? (r.isKept ? "Not kept" : r.heat[p]?.silent(place) == true ? "No answer" : "Asleep")
        case .fan:           return v.map { $0 < 1 ? "Off" : "\(Int(($0 / 10).rounded()) * 10) rpm" } ?? "No answer"
        case .power, .neural: return v.map(SensorsView.watts) ?? "\u{2013}"
        case .core, .memory: return v.map(percent) ?? "\u{2013}"
        case .cooling:       return v.map { SensorsView.degrees($0) } ?? "\u{2013}"
        case .bluetooth:     return l.inputs.map { $0.isEmpty ? "Nothing connected" : "\($0.count) connected" } ?? "\u{2013}"
        case .socket(.magsafe) where l.ports[.magsafe]?.isConnected == true: return r.input.map(SensorsView.watts) ?? "Connected"
        case .socket(let k): return l.ports[k].map { $0.isConnected ? "Connected" : "Empty" } ?? "Not known"
        case .thunderbolt:   return "\(l.ports.values.filter { $0.carries.contains("Thunderbolt") }.count) in use"
        case .displayEngine: return l.screens.map { $0 == 1 ? "1 screen" : "\($0) screens" } ?? "\u{2013}"
        case .light:         return l.light.map { "\(Int($0.rounded())) lux" } ?? "\u{2013}"
        case .lid:           return l.lid.map { $0 > 3 ? "Open \(Int($0))\u{00B0}" : "Closed" } ?? "\u{2013}"
        case .media, .headphones: return ""
        }
    }
    /// What a room with this much light is like.
    static func room(_ lux: Double) -> String { lux < 5 ? "Dark" : lux < 80 ? "Dim" : lux < 1_000 ? "Lit room" : lux < 10_000 ? "Bright" : "Daylight" }

    init(_ s: SensorSpot, _ place: Int?, _ r: SensorReading) {
        let l = r.levels, k = l.links, h: SensorReading.Heat? = { if case .part(let p) = s { return r.heat[p] }; return nil }()
        title = SensorsView.name(s, in: r)
        figure = Self.figure(s, place, r)
        let m5Pro = MacDrawing.chipName == "Apple M5 Pro"
        let count = h?.spots.count ?? 0
        if let place, count > 1 { title += s == .part(.ssd) ? " \(place + 1)" : ", sensor \(place + 1) of \(count)" }
        /// Where the figure stands among the others of its part.
        var among: String? {
            guard let h, count > 1, let low = h.coolest, let high = h.hottest else { return nil }
            return place == nil ? "\(count) sensors, \(SensorsView.degrees(low)) to \(SensorsView.degrees(high))" : "Part is \(SensorsView.degrees(h.average)), hottest \(SensorsView.degrees(high))"
        }
        switch s {
        case .part(.cpu):
            for g in CoreCluster.kinds where CoreCluster.fits(l.cores) {
                let use = g.cores.reduce(0) { $0 + l.cores[$1] } / Double(max(g.cores.count, 1))
                bars.append(.init(name: g.name, share: use, word: Self.percent(use), tint: g.name == CoreCluster.kinds.first?.name ? .cpu : .even))
            }
            lines = [among, MacDrawing.chipName + " · Illustrated layout"].compactMap { $0 }
        case .core(let i):
            if CoreCluster.fits(l.cores), let g = CoreCluster.all.first(where: { $0.cores.contains(i) }) {
                let all = g.cores.compactMap { l.cores.indices.contains($0) ? l.cores[$0] : nil }, mean = all.reduce(0, +) / Double(max(all.count, 1))
                lines = ["Its cluster of \(g.cores.count) is at \(Self.percent(mean))"]
            }
            if let c = r.heat[.cpu]?.average { lines.append("CPU is at \(SensorsView.degrees(c))") }
        case .part(.gpu):
            if let g = l.graphics {
                bars = [.init(name: "In use", share: g.whole, word: Self.percent(g.whole), tint: .graphics)]
                if let d = g.drawing { bars.append(.init(name: "Shading", share: d, word: Self.percent(d), tint: .squeezed)) }
                if let t = g.tiling { bars.append(.init(name: "Tiling", share: t, word: Self.percent(t), tint: .wired)) }
            }
            lines = [among].compactMap { $0 }
            if m5Pro && l.cores.count == 18 { lines.append("20 cores · Shared load") }
        case .memory:
            if let p = l.pools {
                bars = [("Apps", p.app, RGBTint.memory), ("System", p.wired, .wired), ("Squeezed", p.squeezed, .squeezed)].map { .init(name: $0.0, share: $0.1 / p.all, word: Self.gb($0.1), tint: $0.2) }
                lines = [SizeText.of((p.app + p.wired + p.squeezed) / 1_073_741_824, p.all / 1_073_741_824)]
            }
            if m5Pro { lines.append("LPDDR5X · 307 GB/s rated") }
        case .part(.ssd):
            if let u = l.storage { bars = [.init(name: "Full", share: u, word: l.free.isEmpty ? Self.percent(u) : l.free + " free", tint: .disk)] }
            lines = [l.read.isEmpty ? nil : "Read \(l.read), write \(l.written)", among].compactMap { $0 }
        case .part(.battery):
            if let c = l.charge { bars = [.init(name: "Charge", share: Double(c) / 100, word: "\(c)%", tint: .battery)] }
            if place != nil, let a = among { lines.append(a) }
            if let a = k.batteryAmps { lines.append(abs(a) < 0.02 ? "Resting" : String(format: a > 0 ? "Charging at %.1f A" : "Giving %.1f A", abs(a))) }
            if let b = r.pack { lines.append("\(b.cycles) cycles, \(b.health)% health, " + String(format: "%.1f V", b.volts)) }
        case .part(.charger), .socket(.magsafe):
            if let w = r.input, let c = k.charger { bars = [.init(name: "Input", share: w / Double(max(c.watts, 1)), word: SensorsView.watts(w), tint: .power)] }
            if let v = k.volts, let a = k.amps { lines.append(String(format: "%.1f V, %.1f A", v, a)) }
            if let c = k.charger { lines.append("\(c.watts) W charger") } else if let on = l.isPluggedIn { lines.append(on ? "Plugged in" : "No charger") }
        case .part(.wifi):
            if let w = k.wifi, w.isOn {
                if let g = w.signal { bars = [.init(name: "Signal", share: min(max(Double(g + 95) / 60, 0), 1), word: "\(g) dBm", tint: .squeezed)] }
                lines = [[w.rate.map { "\($0) Mb/s" }, w.band.isEmpty ? nil : w.band].compactMap { $0 }.joined(separator: ", "), [w.channel.map { "Channel \($0)" }, w.width.map { "\($0) MHz wide" }].compactMap { $0 }.joined(separator: ", ")].filter { !$0.isEmpty }
            } else if k.wifi != nil { lines = ["Turned off"] }
        case .bluetooth:
            lines = r.isKept ? [] : Array((k.inputs ?? []).prefix(3)) + ["Keyboards, mice and pads only"]
        case .socket(let port):
            let p = k.ports[port]
            if let c = p?.carries, !c.isEmpty { lines.append(c.joined(separator: ", ")) }
            // Which device is on which socket is not known when more than one is in use.
            let busy = k.ports.filter { $0.key != .magsafe && $0.key != .hdmi && $0.key != .card && $0.value.isConnected }
            if p?.isConnected == true, busy.count == 1, busy[port] != nil { lines += k.devices.prefix(3).map { $0.speed.isEmpty ? $0.name : "\($0.name), \($0.speed)" } }
        case .fan(let i):
            guard r.fans.indices.contains(i) else { break }
            let f = r.fans[i]
            if f.rpm != nil { bars = [.init(name: "Speed", share: f.share, word: Self.percent(f.share), tint: .plain)] }
            lines = ["Full speed \(Int(f.most)) rpm"]
            if let a = r.heat[i == 0 ? .airLeft : .airRight]?.average { lines.append("Air at \(SensorsView.degrees(a))") }
        case .power:
            if let d = r.draw, d > 0 { bars = [("Graphics", l.graphicsWatts, RGBTint.graphics), ("Neural", l.neural, .squeezed)].compactMap { n in n.1.map { .init(name: n.0, share: $0 / d, word: SensorsView.watts($0), tint: n.2) } } }
            lines = [r.input.map { "\(SensorsView.watts($0)) from the charger" } ?? (l.isPluggedIn == false ? "On battery" : nil)].compactMap { $0 }
        case .cooling:
            lines = [("CPU", SensorReading.Part.cpu), ("graphics", .gpu), ("air", .airLeft)].compactMap { n in r.heat[n.1]?.average.map { "\(n.0) \(SensorsView.degrees($0))" } }
            lines = lines.isEmpty ? [] : [lines.joined(separator: ", ")]
        case .neural:        lines = m5Pro ? ["16 cores"] : []
        case .media:         lines = m5Pro ? ["ProRes · AV1 decode"] : ["No reading"]
        case .displayEngine: lines = []
        case .thunderbolt:   lines = m5Pro ? ["4 controllers · 3 USB-C ports"] : []
        case .headphones:    lines = ["Connection unknown"]
        case .light, .lid:
            if s == .light { lines = k.light.map { [Self.room($0)] } ?? [] }
            if let g = k.glow, k.lid ?? 90 > 3 { bars = [.init(name: "Screen", share: g.share, word: "\(Int(g.nits.rounded())) nits", tint: .wired)] }
        case .part:          lines = [among ?? (count == 1 ? "1 sensor" : nil)].compactMap { $0 }
        }
    }
}

/// The card about a part: in a corner of the drawing, away from the part, with a line to it.
struct SensorCard: View {
    let facts: SensorFacts, line: RingBuffer, tint: Color
    var breaks: [Double] = []
    /// Only the name and the figure, where the whole card would cover its part.
    var isShort = false
    static let width: CGFloat = 178, shortHeight: CGFloat = 32
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 4.pt) {
            HStack(alignment: .firstTextBaseline, spacing: 6.pt) {
                Text(facts.title).font(.system(size: 11.pt, weight: .semibold)).lineLimit(isShort ? 1 : 2).minimumScaleFactor(0.8).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Text(facts.figure).font(DesignTokens.numericFont(size: 13, weight: .bold)).foregroundStyle(tint).fixedSize()
            }
            if !isShort, let first = line.points.first, let last = line.points.last, last.timestamp - first.timestamp > line.windowSeconds * 0.04 {
                Canvas { c, size in
                    let p = line.points, low = p.map(\.value).min() ?? 0, high = max(p.map(\.value).max() ?? 1, low + 1e-6)
                    (scheme == .dark ? GraphLook.neon : .area).draw(Trace(points: p.map { ($0.timestamp, ($0.value - low) / (high - low) * 0.8 + 0.1) }, end: p.last!.timestamp, window: line.windowSeconds, breaks: breaks), in: &c, size: size, tint: tint)
                }
                .frame(height: 18.pt)
            }
            if !isShort { ForEach(Array(facts.bars.enumerated()), id: \.offset) { _, b in
                HStack(spacing: 5.pt) {
                    Text(b.name).foregroundStyle(.secondary).frame(width: 62.pt, alignment: .leading)
                    GeometryReader { g in
                        Capsule().fill(Color.secondary.opacity(0.2)).overlay(alignment: .leading) { Capsule().fill(b.tint.color).frame(width: max(g.size.width * min(max(b.share, 0), 1), 2)) }
                    }
                    .frame(height: 4.pt)
                    Text(b.word).fixedSize()
                }
                .font(DesignTokens.numericFont(size: 9))
            }
            ForEach(Array(facts.lines.enumerated()), id: \.offset) { Text($0.element).font(DesignTokens.numericFont(size: 9)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) } }
        }
        .padding(8.pt)
        .frame(width: Self.width.pt, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8.pt, style: .continuous).fill(Color(nsColor: .windowBackgroundColor).opacity(0.93)))
        .overlay(RoundedRectangle(cornerRadius: 8.pt, style: .continuous).strokeBorder(tint.opacity(0.7), lineWidth: 0.75))
        .shadow(color: .black.opacity(0.25), radius: 5, y: 2)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
    }

    enum Corner: CaseIterable { case topLeft, topRight, bottomLeft, bottomRight
        func frame(_ card: CGSize, in room: CGSize, inset: CGFloat) -> CGRect {
            CGRect(x: self == .topLeft || self == .bottomLeft ? inset : room.width - card.width - inset, y: self == .topLeft || self == .topRight ? inset : room.height - card.height - inset, width: card.width, height: card.height)
        }
    }
    /// Where the card stands, and whether only its first line has room to. A part in the way of every
    /// corner is not covered for the sake of a longer card.
    static func stand(for part: CGRect, card: CGSize, room: CGSize, was: Corner?, inset: CGFloat) -> (corner: Corner, frame: CGRect, isShort: Bool) {
        let c = corner(for: part, card: card, room: room, was: was, inset: inset), f = c.frame(card, in: room, inset: inset)
        guard covered(part, by: f) > most else { return (c, f, false) }
        let small = CGSize(width: card.width, height: shortHeight.pt), k = corner(for: part, card: small, room: room, was: nil, inset: inset)
        return (k, k.frame(small, in: room, inset: inset), true)
    }
    /// The share of a part a card may stand on.
    private static let most = 0.12
    private static func covered(_ part: CGRect, by card: CGRect) -> Double {
        let hit = part.intersection(card), all = max(part.width * part.height, 1)
        return hit.isNull ? 0 : hit.width * hit.height / all
    }
    /// The corner the card stands in: where it was, unless the part has come under it, else the one
    /// that covers least of the part, and of those the farthest away.
    static func corner(for part: CGRect, card: CGSize, room: CGSize, was: Corner?, inset: CGFloat) -> Corner {
        let near = part.insetBy(dx: -6, dy: -6)
        if let was, covered(near, by: was.frame(card, in: room, inset: inset)) < most / 2 { return was }
        let worth = { (c: Corner) -> Double in let f = c.frame(card, in: room, inset: inset); return hypot(f.midX - part.midX, f.midY - part.midY) - covered(near, by: f) * 10_000 }
        return Corner.allCases.max { worth($0) < worth($1) } ?? .topRight
    }
}

/// Names and figures on the Mac itself, more of them the closer the eye is. None at rest.
struct MacLabels: View {
    let model: MacModel, reading: SensorReading, camera: MacCamera, lid: Float, zoom: Float
    let spot: SensorSpot
    /// The card says the picked part's name, so it is not said twice.
    var hasCard = false
    /// Where the card is, which no label may be under.
    let taken: [CGRect]

    private struct Label { var text: Text, at: CGPoint, isLit: Bool }
    var body: some View {
        Canvas { c, size in
            var used = taken
            // Names are few. Close up, every core that has room says its load.
            let limit = zoom < 2.4 ? 6 : zoom < 3 ? 12 : 60
            for l in labels(size) {
                if used.count - taken.count >= limit { break }
                let t = c.resolve(l.text), s = t.measure(in: size), r = CGRect(x: l.at.x - s.width / 2 - 4, y: l.at.y - s.height / 2 - 1.5, width: s.width + 8, height: s.height + 3)
                guard CGRect(origin: .zero, size: size).insetBy(dx: 3, dy: 3).contains(r), !used.contains(where: { $0.insetBy(dx: -4, dy: -3).intersects(r) }) else { continue }
                used.append(r)
                c.fill(Path(roundedRect: r, cornerRadius: 4.pt), with: .color(Color(nsColor: .windowBackgroundColor).opacity(l.isLit ? 0.95 : 0.78)))
                if l.isLit { c.stroke(Path(roundedRect: r.insetBy(dx: 0.4, dy: 0.4), cornerRadius: 4.pt), with: .color(.primary.opacity(0.7)), lineWidth: 0.8) }
                c.draw(t, at: l.at)
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    private func isSocket(_ spot: SensorSpot) -> Bool {
        if case .socket = spot { return true }
        return false
    }

    private func labels(_ size: CGSize) -> [Label] {
        guard zoom >= 1.35 else { return [] }
        var out: [Label] = []
        let names: [SensorSpot] = [spot, .part(.cpu), .part(.gpu), .memory, .part(.ssd), .part(.power), .part(.battery), .part(.wifi)]
            + (zoom < 2.2 ? [] : [.neural, .media, .displayEngine, .thunderbolt, .part(.board), .part(.charger), .bluetooth, .lid, .light, .fan(0), .fan(1)] + MacLinks.Socket.allCases.map(SensorSpot.socket))
        var seen = Set<SensorSpot>()
        for s in names where seen.insert(s).inserted {
            if case .core = s { continue }
            if hasCard, s == spot || (zoom > 3 && !isSocket(s)) { continue }
            // A part of many pieces is named on the piece nearest the middle of the picture.
            let places = model.things.filter { $0.spot == s && $0.place.map { $0 < 0 } ?? true || $0.spot == s && [.part(.battery), .part(.ssd)].contains(s) }
                .compactMap { t -> CGPoint? in
                    var p = MacModel.anchor(t, lid: lid)
                    if !t.isOnLid { p.z += t.size.z * 0.36 }
                    return camera.point(p, in: size)
                }
            guard let p = places.min(by: { hypot($0.x - size.width / 2, $0.y - size.height / 2) < hypot($1.x - size.width / 2, $1.y - size.height / 2) }) else { continue }
            let figure = zoom >= 2.2 || s == spot ? SensorFacts.figure(s, nil, reading) : ""
            out.append(.init(text: Text(SensorsView.name(s, in: reading)).font(.system(size: 9.pt, weight: .semibold)) + Text(figure.isEmpty ? "" : "  " + figure).font(DesignTokens.numericFont(size: 9, weight: .bold)), at: p, isLit: s == spot))
        }
        // Closest of all, each core and each sensor says its own.
        if zoom >= 3 {
            for t in model.things {
                let p = MacModel.anchor(t, lid: lid), wide = CGFloat(t.size.x) * camera.scale(at: p, in: size)
                if case .core(let i) = t.spot, wide > 20, reading.levels.cores.indices.contains(i), let q = camera.point(p, in: size) {
                    out.append(.init(text: Text("\(Int((reading.levels.cores[i] * 100).rounded()))%").font(DesignTokens.numericFont(size: 8, weight: .semibold)), at: q, isLit: t.spot == spot))
                } else if case .part(let part) = t.spot, let n = t.place, wide > 20, let v = reading.heat[part]?.one(n), part != .battery, part != .ssd, let q = camera.point(p, in: size) {
                    out.append(.init(text: Text(SensorsView.degrees(v)).font(DesignTokens.numericFont(size: 8, weight: .semibold)), at: q, isLit: false))
                }
            }
        }
        return out
    }
}
