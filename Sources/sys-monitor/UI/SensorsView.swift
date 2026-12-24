import Combine
import simd
import SwiftUI

/// The Sensors tab: the Mac in 3D with its case turned to glass, and the graphs of
/// what it is doing. Drag to turn it, scroll or pinch to go close, point at a part
/// for its card and press it to stay with it. Point at a graph, and the Mac is drawn
/// as it was at that moment.
struct SensorsView: View {
    @ObservedObject var model: SensorModel
    var levels = SensorReading.Levels()
    /// The panel can be seen. Nothing is read or drawn while it is covered.
    var isSeen = true
    /// Rests on this part, this close, or at a moment gone by, for a render.
    static var previewSpot: SensorSpot?
    static var previewTile: Int?
    static var previewClose = false
    static var previewAgo: Double?
    static var previewSpan: SensorSpan?
    static var previewNear = false
    static var previewFlat = false

    @ObservedObject private var stage = MacStage.shared
    @ObservedObject private var day = SensorDay.shared
    @Environment(\.graphCursor) private var cursor
    @Environment(\.colorScheme) private var scheme
    @State private var id = UUID()
    @State private var over: Pick?
    @State private var corner: SensorCard.Corner?
    @State private var cardHeight: CGFloat = 80
    /// The moment pointed at in a graph: when it was read, or that nothing was.
    @State private var then: Moment = .now
    private enum Moment: Equatable { case now, at(TimeInterval), minute(UInt32), unread }
    private struct Pick: Equatable { var spot: SensorSpot, place: Int? }

    private var pinned: SensorSpot { model.spots.contains(model.pinned) ? model.pinned : model.spots.first ?? model.pinned }
    private var spot: SensorSpot { over?.spot ?? pinned }
    private var place: Int? { over == nil ? model.pinnedTile : over?.place }
    private var span: SensorSpan { model.span }

    static let drawingHeight: CGFloat = 327, leastHeight: CGFloat = 136, stripHeight: CGFloat = 24

    var body: some View {
        GeometryReader { g in page(g.size.height) }
            .frame(minHeight: 200.pt, idealHeight: (Self.drawingHeight + Self.stripHeight + 160).pt, maxHeight: .infinity)
            .onAppear {
                model.levels = levels
                if isSeen || SensorModel.fixture != nil { model.start(for: id); day.open() }
                stage.ask = asked
                stage.isInstant = SensorModel.fixture != nil && !MacStage.isStaged
                guard let s = Self.previewSpot else { return }
                model.pick(s, tile: Self.previewTile, close: Self.previewClose)
                if let r = Self.previewSpan { model.span = r }
                // Once the drawing knows its size.
                if Self.previewNear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { asked(.near) } }
                if let ago = Self.previewAgo { cursor?.point(at: ago, from: UUID()) }
            }
            .onDisappear { model.stop(for: id); if !model.isReading { day.close() } }
            .onChange(of: isSeen) { if $0 { model.start(for: id); day.open() } else { model.stop(for: id) } }
            .onChange(of: levels) { model.levels = $0 }
            .onReceive(cursor?.$ago.eraseToAnyPublisher() ?? .init(Just(nil))) { find($0) }
            .onChange(of: model.now) { _ in find(cursor?.ago) }
            // The keyboard has moved on, and the pointer has not. It counts again once it moves.
            .onChange(of: model.keyed) { _ in over = nil }
            .onChange(of: over) { model.pointed = $0?.spot }
    }

    /// Only a different reading redraws the Mac, not each step of the pointer.
    private func find(_ ago: Double?) {
        let next: Moment = {
            guard let ago, ago <= span.seconds else { return .now }
            if span == .fine { return model.moment(ago: ago).map(Moment.at) ?? .unread }
            let at = nowish - Int(ago)
            return day.minutes.min { abs($0.at - at) < abs($1.at - at) }.flatMap { abs($0.at - at) <= $0.pace / 2 + 45 ? .minute($0.number) : nil } ?? .unread
        }()
        if next != then { then = next }
    }
    private var nowish: Int { SensorDay.fixture == nil ? Int(Date().timeIntervalSince1970) : day.minutes.last?.at ?? 0 }

    private func reading(_ now: SensorReading) -> SensorReading {
        switch then {
        case .now:           return now
        case .at(let t):     return model.reading(at: t) ?? now.unread
        case .minute(let n): return day.minutes.first { $0.number == n }.map(now.then) ?? now.unread
        case .unread:        return now.unread
        }
    }

    @ViewBuilder private func page(_ room: CGFloat) -> some View {
        if let now = model.now {
            let r = reading(now)
            if room >= 210.pt {
                let high = min(max(room - (Self.stripHeight + 78 + 12).pt, Self.leastHeight.pt), Self.drawingHeight.pt)
                VStack(spacing: 5.pt) {
                    drawing(r).frame(height: high)
                    strip(r)
                    ScrollView(showsIndicators: false) { graphs(r) }
                }
            } else {
                // Too little room for both: the words stay, and the Mac scrolls with its graphs.
                VStack(spacing: 5.pt) {
                    strip(r)
                    ScrollView(showsIndicators: false) { VStack(spacing: 6.pt) { drawing(r, inScroll: true).frame(height: 170.pt); graphs(r) } }
                }
            }
        } else {
            Text(model.isAbsent ? "No sensors on this Mac" : model.isSilent ? "The sensors do not answer" : "Reading")
                .font(.system(size: 11.pt)).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 120.pt)
        }
    }

    // MARK: - The Mac

    private func drawing(_ r: SensorReading, inScroll: Bool = false) -> some View {
        let mac = MacModel(r, isDark: scheme == .dark), lit = MacModel.number(spot), isFlat = stage.hasFailed || Self.previewFlat
        return GeometryReader { g in
            ZStack {
                RoundedRectangle(cornerRadius: 8.pt).fill(RadialGradient(colors: [Color.primary.opacity(0.07), Color.primary.opacity(0.02)], center: .center, startRadius: 0, endRadius: g.size.width * 0.6))
                if isFlat { flat(r) } else {
                    scene(mac, r, g.size, lit: (lit.part, place.map(Float.init) ?? lit.place), inScroll: inScroll)
                        .opacity(stage.isReady ? (then == .unread ? 0.55 : 1) : 0).animation(Motion.fast, value: stage.isReady)
                    let part = shown(spot, place, mac, g.size), hasCard = over != nil || model.isClose
                    let card = hasCard ? part.map { p in SensorCard.corner(for: p, card: CGSize(width: SensorCard.width.pt, height: cardHeight), room: g.size, was: corner, inset: 6.pt) } : nil
                    let frame = card?.frame(CGSize(width: SensorCard.width.pt, height: cardHeight), in: g.size, inset: 6.pt)
                    MacLabels(model: mac, reading: r, camera: stage.settled, zoom: stage.zoom, spot: spot, taken: frame.map { [$0] } ?? [])
                        .opacity(stage.isMoving ? 0 : 1).animation(Motion.fast, value: stage.isMoving)
                    if let frame, let part, !stage.isMoving {
                        leader(from: part, to: frame)
                        SensorCard(facts: .init(spot, place, r), line: model.line(spot, place), tint: tint(r))
                            .background(GeometryReader { c in Color.clear.preference(key: CardHeight.self, value: c.size.height) })
                            .frame(width: frame.width, height: frame.height, alignment: .top)
                            .position(x: frame.midX, y: frame.midY)
                            .transition(.opacity)
                    }
                    corners
                }
                if let age { past(age).position(x: g.size.width / 2, y: 13.pt) }
            }
            .onPreferenceChange(CardHeight.self) { if $0 > 1, abs($0 - cardHeight) > 0.5 { cardHeight = $0 } }
            .onChange(of: spot) { _ in corner = nil }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8.pt))
        .explain(inScroll ? PanelHints.sensorDragOnly : PanelHints.sensorDrag)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("The Mac's sensors")
        .accessibilityChildren {
            ForEach(model.spots, id: \.self) { s in
                Button { choose(s, nil, mac) } label: { Text(Self.name(s, in: r)) }.accessibilityValue(SensorFacts.figure(s, nil, r))
            }
        }
    }

    @ViewBuilder private func scene(_ mac: MacModel, _ r: SensorReading, _ size: CGSize, lit: (part: Float, place: Float), inScroll: Bool) -> some View {
        if SensorModel.fixture != nil, !MacStage.isStaged {
            // A picture for a file, where a live layer would come out empty.
            MacStill(mac: mac, stage: stage, size: size, isDark: scheme == .dark, lit: lit, isFocused: model.isClose)
        } else {
            MacSceneView(model: mac, stage: stage, isDark: scheme == .dark, isSeen: isSeen, lit: lit, isFocused: model.isClose, isLive: then == .now, fans: r.fans.map(\.share), scrollZooms: !inScroll,
                         onHover: { found, _ in let next = found.map { Pick(spot: $0.spot, place: $0.place) }; if next != over { over = next } },
                         onPick: { found, clicks in
                             if let f = found { choose(f.spot, f.place, mac) } else if clicks == 2 { stage.goHome() } else { model.isClose = false; model.pinnedTile = nil }
                         })
        }
    }

    /// Stays with a part. From close up it also comes to the middle; from afar the Mac stands still.
    private func choose(_ s: SensorSpot, _ place: Int?, _ mac: MacModel) {
        model.pick(s, tile: place, close: true)
        if stage.zoom > 1.35, let p = middle(s, place, mac) { stage.look(at: p) }
    }
    private func middle(_ s: SensorSpot, _ place: Int?, _ mac: MacModel) -> SIMD3<Float>? {
        let all = mac.things.filter { $0.spot == s && (place == nil || $0.place == place) }, some = all.isEmpty ? mac.things.filter { $0.spot == s } : all
        guard !some.isEmpty else { return nil }
        return some.map { MacModel.anchor($0, lid: MacStage.lid) }.reduce(.zero, +) / Float(some.count)
    }
    /// Where a part is in the picture, as a box round its corners.
    private func shown(_ s: SensorSpot, _ place: Int?, _ mac: MacModel, _ size: CGSize) -> CGRect? {
        let all = mac.things.filter { $0.spot == s && (place == nil || $0.place == place) }, some = all.isEmpty ? mac.things.filter { $0.spot == s } : all
        let up = MacRenderer.lid(MacStage.lid)
        // One of several pieces stands for them all: a box round every battery cell would be the whole Mac.
        guard let t = s == .part(.battery) || s == .memory ? some.first : some.max(by: { $0.size.x * $0.size.z < $1.size.x * $1.size.z }) else { return nil }
        var box = CGRect.null
        for i in 0..<8 {
            let k = SIMD3<Float>(i & 1 == 0 ? -0.5 : 0.5, i & 2 == 0 ? -0.5 : 0.5, i & 4 == 0 ? -0.5 : 0.5), p = t.middle + t.size * k
            guard let q = stage.settled.point(t.isOnLid ? (up * SIMD4(p, 1)).xyz : p, in: size) else { continue }
            box = box.union(CGRect(origin: q, size: .zero))
        }
        return box.isNull ? nil : box
    }
    private func leader(from part: CGRect, to card: CGRect) -> some View {
        Canvas { c, size in
            let room = CGRect(origin: .zero, size: size).insetBy(dx: 4, dy: 4), start = CGPoint(x: min(max(part.midX, room.minX), room.maxX), y: min(max(part.midY, room.minY), room.maxY))
            let end = CGPoint(x: card.midX < start.x ? card.maxX : card.minX, y: min(max(start.y, card.minY + 14), card.maxY - 14))
            guard !card.contains(start) else { return }
            var p = Path(); p.move(to: start); p.addLine(to: CGPoint(x: end.x + (card.midX < start.x ? 12 : -12), y: end.y)); p.addLine(to: end)
            c.stroke(p, with: .color(Color(nsColor: .windowBackgroundColor).opacity(0.7)), lineWidth: 3)
            c.stroke(p, with: .color(.primary.opacity(0.85)), lineWidth: 1)
            c.fill(Path(ellipseIn: CGRect(origin: start, size: .zero).insetBy(dx: -3, dy: -3)), with: .color(Color(nsColor: .windowBackgroundColor)))
            c.stroke(Path(ellipseIn: CGRect(origin: start, size: .zero).insetBy(dx: -3, dy: -3)), with: .color(.primary), lineWidth: 1.2)
        }
        .allowsHitTesting(false)
    }

    /// The flat drawing, for a Mac whose graphics cannot draw the other.
    private func flat(_ r: SensorReading) -> some View {
        let plan = MacPlan(r)
        return MacDrawing(reading: r, plan: plan, spot: spot, tile: place, focus: nil, camera: plan.whole)
            .aspectRatio(MacPlan.width / plan.tall, contentMode: .fit)
            .overlay {
                GeometryReader { geo in
                    let at = { (p: CGPoint) in plan.spot(at: CGPoint(x: p.x / geo.size.width * MacPlan.width, y: p.y / geo.size.width * MacPlan.width + plan.whole.y)) }
                    Color.clear.contentShape(Rectangle())
                        .onContinuousHover { if case .active(let p) = $0 { over = at(p).map { Pick(spot: $0.spot, place: $0.tile) } } else { over = nil } }
                        .onTapGesture { p in if let f = at(p) { model.pick(f.spot, tile: f.tile) } }
                }
            }
    }

    /// Nearer, farther and home, in the corner of the drawing.
    private var corners: some View {
        HStack(spacing: 2.pt) {
            IconAction("minus.magnifyingglass", .secondary, PanelHints.sensorOut, quiet: true) { stage.step(1 / 1.5, about: nil) }
            IconAction("plus.magnifyingglass", .secondary, PanelHints.sensorIn, quiet: true) { near(1.5) }
            if !stage.isHome { IconAction("arrow.counterclockwise", .secondary, PanelHints.sensorHome, quiet: true) { stage.goHome() } }
        }
        .padding(2.pt)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: corner == .bottomRight || corner == nil && false ? .bottomLeading : .bottomTrailing)
    }
    private func asked(_ what: MacStage.Ask) {
        switch what {
        case .nearer:  near(1.4)
        case .farther: stage.step(1 / 1.4, about: nil)
        case .back:    model.isClose = false; stage.goHome()
        case .near:
            if let p = over { model.pick(p.spot, tile: p.place, close: true) } else { model.isClose = pinned != .power }
            model.keyed += 1
            guard let now = model.now else { return }
            let mac = MacModel(now, isDark: true), all = mac.things.filter { $0.spot == pinned }
            guard let p = middle(pinned, model.pinnedTile, mac), let t = all.max(by: { $0.size.x < $1.size.x }) else { return }
            stage.approach(p, size: max(t.size.x, t.size.z, 14))
        }
    }
    private func near(_ k: Float) { stage.step(k, about: model.now.flatMap { middle(pinned, model.pinnedTile, MacModel($0, isDark: true)) }) }

    private func past(_ age: String) -> some View {
        Label(age, systemImage: "clock.arrow.circlepath").font(DesignTokens.numericFont(size: 10, weight: .semibold))
            .padding(.horizontal, 6.pt).frame(height: 18.pt)
            .background(Capsule().fill(Color(nsColor: .windowBackgroundColor).opacity(0.85))).overlay(Capsule().stroke(Color.primary.opacity(0.25), lineWidth: 0.5))
            .allowsHitTesting(false)
    }

    // MARK: - What it says

    /// A laptop's two fans sit on either side, as they are drawn. Any others are numbered.
    static func name(_ s: SensorSpot, in r: SensorReading) -> String {
        if case .fan(let i) = s, r.fans.count == 2, r.heat[.display] != nil { return i == 0 ? "Left fan" : "Right fan" }
        return s.name
    }
    /// How long ago the moment pointed at was.
    private var age: String? {
        switch then {
        case .at(let t):     return model.past.last.flatMap { $0.at > t ? GraphCursor.age($0.at - t) : nil }
        case .minute(let n): return day.minutes.first { $0.number == n }.map { Self.clock($0.at) }
        case .unread:        return "Not read"
        // Opened again, it shows the last reading until the next one is in.
        case .now:           return model.past.last.flatMap { SensorModel.fixture == nil && monoSeconds() - $0.at > SensorModel.gap ? GraphCursor.age(monoSeconds() - $0.at) : nil }
        }
    }
    private static let hours: DateFormatter = { let f = DateFormatter(); f.timeStyle = .short; f.dateStyle = .none; return f }()
    static func clock(_ at: Int) -> String { hours.string(from: Date(timeIntervalSince1970: TimeInterval(at))) }

    private func tint(_ r: SensorReading) -> Color {
        switch spot {
        case .part(let p):              return SensorModel.value(spot, place, in: r).map { Self.color(Self.warmth(p, $0)) } ?? .secondary
        case .cooling:                  return SensorModel.value(spot, nil, in: r).map { Self.color(Self.warmth(.cpu, $0)) } ?? .secondary
        case .core(let i):              return (CoreCluster.all.first { $0.cores.contains(i) }?.name == CoreCluster.all.first?.name ? SensorFacts.RGBTint.cpu : .even).color
        case .memory:                   return DesignTokens.memTint
        case .power, .socket(.magsafe): return DesignTokens.powerTint
        case .neural:                   return SensorFacts.RGBTint.squeezed.color
        default:                        return .primary
        }
    }

    private func strip(_ r: SensorReading) -> some View {
        let v = then == .unread ? nil : SensorModel.value(spot, place, in: r)
        return HStack(spacing: 6.pt) {
            Circle().fill(v == nil ? Color.secondary.opacity(0.4) : tint(r)).frame(width: 8.pt, height: 8.pt)
            Text(Self.name(spot, in: r) + (place.map { n in spot == .part(.ssd) ? " \(n + 1)" : ", \(n + 1)" } ?? "")).font(.system(size: 12.pt, weight: .semibold)).lineLimit(1)
            Text(then == .unread ? "Not read" : SensorFacts.figure(spot, place, r)).font(DesignTokens.numericFont(size: 13, weight: .bold)).lineLimit(1).fixedSize()
            if then == .now, let t = trend(r) {
                Image(systemName: t > 0 ? "arrow.up.right" : "arrow.down.right").font(.system(size: 9.pt, weight: .bold)).foregroundStyle(.secondary)
                    .explain("\(t > 0 ? "Up" : "Down") \(Int((Self.isFahrenheit ? abs(t) * 1.8 : abs(t)).rounded()))\u{00B0} in the last minute")
            }
            if over == nil, model.isClose || model.pinnedTile != nil { IconAction("xmark.circle.fill", .secondary, PanelHints.sensorBack, quiet: true) { model.isClose = false; model.pinnedTile = nil } }
            Spacer(minLength: 0)
            if model.now?.draw != nil {
                HStack(spacing: 4.pt) {
                    Image(systemName: "bolt.fill").font(.system(size: 9.pt)).foregroundStyle(spot == .power ? AnyShapeStyle(DesignTokens.powerTint) : AnyShapeStyle(.secondary))
                    Text(r.draw.map(Self.watts) ?? "\u{2013}").font(DesignTokens.numericFont(size: 11, weight: .semibold))
                }
                .padding(.horizontal, 7.pt).frame(height: 20.pt)
                .background(RoundedRectangle(cornerRadius: 5.pt).fill(Color.primary.opacity(spot == .power ? 0.12 : 0.06)))
                .contentShape(Rectangle())
                .onTapGesture { model.pick(.power) }
                .explain(PanelHints.sensorWatts).accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
            }
            HStack(spacing: 0) {
                ForEach(SensorSpan.allCases, id: \.self) { s in
                    Button { model.span = s; find(nil) } label: {
                        Text(s.rawValue).font(DesignTokens.numericFont(size: 10, weight: s == span ? .semibold : .regular)).foregroundStyle(s == span ? .primary : .secondary)
                            .padding(.horizontal, 6.pt).frame(height: 20.pt).background(RoundedRectangle(cornerRadius: 5.pt).fill(Color.primary.opacity(s == span ? 0.12 : 0)))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle()).explain(s == .fine ? PanelHints.sensorFine : PanelHints.sensorDay)
                }
            }
            .fixedSize()
        }
        .frame(height: Self.stripHeight.pt)
    }

    /// How far the figure moved in the last minute, when it is worth an arrow.
    private func trend(_ r: SensorReading) -> Double? {
        guard case .part = spot, let a = SensorModel.value(spot, place, in: r),
              let b = model.moment(ago: 60).flatMap(model.reading(at:)).flatMap({ SensorModel.value(spot, place, in: $0) }), abs(a - b) >= 1.5 else { return nil }
        return a - b
    }

    // MARK: - The graphs

    private func graphs(_ r: SensorReading) -> some View {
        let s = SensorSeries(model: model, day: day.minutes, now: nowish, span: span)
        return VStack(alignment: .leading, spacing: 9.pt) {
            selected
            HeatLanes(parts: s.parts, rows: s.heat, span: span, gap: s.gap) { pick($0) }
            StackGraph(title: "Cores at work", data: s.cores, word: { String(format: "%.1f", $0) }, sum: { i in "of \(Int(s.cores.whole ?? 0))" }, hint: PanelHints.sensorCores, pick: pick)
            if s.power.bands.contains(where: { $0.values.contains { $0 != nil } }) {
                StackGraph(title: "Power", data: s.power, word: Self.watts, hint: PanelHints.sensorPower, pick: pick)
            }
            StackGraph(title: "Sensors by warmth", data: s.warmth, height: 36.pt, word: { "\(Int($0.rounded()))%" }, hint: PanelHints.sensorBands)
            StackGraph(title: "Background reading", data: s.cost, height: 28.pt, word: { String(format: "%.1f ms", $0) }, sum: { _ in costWord }, hint: PanelHints.sensorCost)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 4.pt)
    }
    private func pick(_ s: SensorSpot) { model.pick(s); over = nil }
    private var costWord: String {
        switch day.reason {
        case .battery?:  return "Slower on battery"
        case .lowPower?: return "Off in Low Power Mode"
        case .cost?:     return "Slowed to save CPU"
        case .unsaved?:  return "Not saved"
        case .off?:      return "History is off"
        default:         return day.share.map { String(format: "%.3f%% of a core", $0 * 100) } ?? ""
        }
    }

    @ViewBuilder private var selected: some View {
        let line = model.line(spot, place, day: span == .day ? day.minutes : nil, now: nowish)
        let (least, tint, word): (Double, Color, (Double) -> String) = {
            switch spot {
            case .part, .cooling:                    return (6, .orange, { Self.degrees($0) })
            case .fan:                               return (600, .secondary, { "\(Int(($0 / 10).rounded()) * 10)" })
            case .power, .neural, .socket:           return (8, DesignTokens.powerTint, Self.watts)
            default:                                 return (0.1, DesignTokens.cpuTint, { "\(Int(($0 * 100).rounded()))%" })
            }
        }()
        // A fan that has not turned is flat on the floor of its own full range, not of a made-up one.
        let scale: GraphView.ScaleMode = {
            if case .fan(let i) = spot, let f = model.now?.fans, f.indices.contains(i), line.points.allSatisfy({ $0.value < 1 }) { return .fixed(0...max(f[i].most, 1)) }
            return .auto(minSpan: least)
        }()
        let isDay = span == .day
        VStack(spacing: 2.pt) {
            GraphView(buffer: line, height: 46, scaleMode: scale, showRangeLabels: line.count > 1, tint: tint, readout: word, rangeLabel: word, gap: isDay ? max(SensorSeries.gap(day.minutes), 600) : SensorModel.gap,
                      end: isDay ? Double(nowish) : model.past.last?.at, reach: isDay ? 320 : 6)
                .explain(PanelHints.sensorMoment)
                .overlay { if line.count < 2 { Text(isDay && place != nil ? "Kept for the whole part only" : spot.hasLine ? "No history yet" : "Nothing measured over time").font(.system(size: 10.pt)).foregroundStyle(.secondary).allowsHitTesting(false) } }
            HStack(spacing: 5.pt) {
                Text(isDay ? "24 h ago" : "10 min ago")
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

    static func warmth(_ p: SensorReading.Part, _ degrees: Double) -> Double { p.warmth(degrees) }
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

private struct CardHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// The 3D Mac as a still picture, where a live layer would come out empty.
private struct MacStill: View {
    let mac: MacModel, stage: MacStage, size: CGSize, isDark: Bool, lit: (part: Float, place: Float), isFocused: Bool
    private static let renderer = MacRenderer()
    var body: some View {
        if let i = picture() { Image(decorative: i, scale: 2).resizable().onAppear { stage.isReady = true } }
    }
    private func picture() -> CGImage? {
        stage.fit(size, isLaptop: mac.isLaptop)
        let m = MacMoment(camera: stage.pose, lid: MacStage.lid, seconds: 2, turns: [0.4, 0.9], pulse: 0.3, part: lit.part, place: lit.place, dim: isFocused ? 0.55 : 0, shell: stage.shell, isDark: isDark)
        return Self.renderer?.picture(mac.shapes, m, width: Int(size.width * 2), height: Int(size.height * 2))
    }
}

/// The readings of one span as the graphs want them.
@MainActor struct SensorSeries {
    var parts: [SensorReading.Part] = []
    var heat: [(ago: Double, heat: [Double?], fans: Double?)] = []
    var cores: StackData, power: StackData, warmth: StackData, cost: StackData
    let gap: Double

    /// A missed minute is not joined over. While it reads every five, those are.
    nonisolated static func gap(_ day: [SensorMinute]) -> Double { day.suffix(300).contains { $0.pace > 60 } ? 390 : 130 }

    init(model: SensorModel, day: [SensorMinute], now: Int, span: SensorSpan) {
        let gap = span == .fine ? SensorModel.gap : Self.gap(day), has = model.now?.heat ?? [:]
        let fine = model.past, end = fine.last?.at ?? 0, all = SensorReading.Part.allCases, dayAgo = day.map { max(Double(now - $0.at), 0) }
        let parts = all.filter { has[$0] != nil }
        var heat: [(ago: Double, heat: [Double?], fans: Double?)] = [], cores: StackData, power: StackData, warmth: StackData
        let known = CoreCluster.all.map(\.name), hasKinds = Set(known).count > 1, count = model.now?.levels.cores.count ?? 0
        let fast = SensorFacts.RGBTint.cpu.color, even = SensorFacts.RGBTint.even.color, green = SensorFacts.RGBTint.graphics.color, violet = SensorFacts.RGBTint.squeezed.color
        func stack(_ ago: [Double], _ bands: [StackData.Band], lines: [StackData.Band] = [], whole: Double? = nil) -> StackData { .init(ago: ago, bands: bands, lines: lines, whole: whole, span: span, gap: gap) }
        let names = hasKinds ? [known.first!, known.last!] : ["In use"]
        func coreBands(_ v: [(fast: Double?, even: Double?)]) -> [StackData.Band] {
            hasKinds ? [.init(name: names[0], tint: fast, values: v.map(\.fast), spot: .part(.cpu)), .init(name: names[1], tint: even, values: v.map(\.even), spot: .part(.cpu))]
                     : [.init(name: names[0], tint: fast, values: v.map(\.even), spot: .part(.cpu))]
        }
        func share(_ b: [[Double]]) -> [StackData.Band] {
            [("Cool", SensorsView.color(0.05)), ("Warm", SensorsView.color(0.5)), ("Hot", SensorsView.color(1)), ("Asleep", Color.secondary)].enumerated().map { k, n in
                .init(name: n.0, tint: n.1, values: b.map { row in let sum = row.reduce(0, +); return sum > 0 ? row[k] / sum * 100 : nil }) }
        }
        if span == .fine {
            let ago = fine.map { end - $0.at }, r = fine.map(\.reading), p = parts
            heat = fine.map { f in (end - f.at, p.map { f.reading.heat[$0]?.average }, f.reading.fans.isEmpty ? nil : f.reading.fans.map(\.share).reduce(0, +) / Double(f.reading.fans.count)) }
            cores = stack(ago, coreBands(r.map { $0.levels.cores.isEmpty ? (nil, nil) : CoreCluster.split($0.levels.cores) }), whole: Double(max(count, 1)))
            let g = r.map(\.levels.graphicsWatts), n = r.map(\.levels.neural)
            power = stack(ago, [.init(name: "GPU", tint: green, values: r.indices.map { r[$0].draw == nil ? nil : min(g[$0] ?? 0, r[$0].draw!) }, spot: .part(.gpu)),
                                .init(name: "Neural", tint: violet, values: r.indices.map { r[$0].draw == nil ? nil : n[$0] ?? 0 }, spot: .neural),
                                .init(name: "Rest", tint: DesignTokens.powerTint, values: r.indices.map { i in r[i].draw.map { max($0 - (g[i] ?? 0) - (n[i] ?? 0), 0) } }, spot: .power)],
                          lines: r.contains { $0.input != nil } ? [.init(name: "Charger", tint: .primary, values: r.map(\.input))] : [])
            warmth = stack(ago, share(r.map { x in var b = [0.0, 0, 0, 0]; for (p, h) in x.heat { for v in h.spots { b[v > 0 ? p.band(v) : 3] += 1 } }; return b }), whole: 100)
        } else {
            let p = parts, most = model.now?.fans.map(\.most) ?? []
            heat = zip(dayAgo, day).map { ago, m in
                let f = zip(m.fans, most).compactMap { v, top in v.map { min($0 / max(top, 1), 1) } }
                return (ago, p.map { m[$0] }, f.isEmpty ? nil : f.reduce(0, +) / Double(f.count))
            }
            cores = stack(dayAgo, coreBands(day.map { ($0.fast, $0.even) }), whole: Double(max(count, 1)))
            power = stack(dayAgo, [.init(name: "Whole Mac", tint: DesignTokens.powerTint, values: day.map(\.draw), spot: .power)], lines: day.contains { $0.input != nil } ? [.init(name: "Charger", tint: .primary, values: day.map(\.input))] : [])
            warmth = stack(dayAgo, share(day.map { $0.bands.map(Double.init) }), whole: 100)
        }
        // What it cost is known only by the minute, so the short span shows the last hour of it.
        let hour = span == .day ? 86_400.0 : 3_600, some = zip(dayAgo, day).filter { $0.0 <= hour }
        let cost = StackData(ago: some.map { $0.0 / hour * span.seconds }, bands: [.init(name: span == .day ? "A minute" : "A minute, last hour", tint: .cyan, values: some.map(\.1.cost))],
                     lines: [.init(name: "Limit", tint: .red.opacity(0.7), values: some.map { _ in SensorKeeper.limit })], whole: SensorKeeper.limit * 1.25, span: span, gap: gap / hour * span.seconds)
        (self.gap, self.parts, self.heat) = (gap, parts, heat)
        (self.cores, self.power, self.warmth, self.cost) = (cores, power, warmth, cost)
    }
}
