import Combine
import simd
import SwiftUI

/// The Sensors tab: the Mac in 3D with its case turned to glass, and the graphs of
/// what it is doing. Drag to turn it, scroll or pinch to go close, point at a part
/// for its card and press it to stay with it. Point at a graph, and the Mac is drawn
/// as it was at that moment.
struct SensorsView: View, Equatable {
    @ObservedObject var model: SensorModel
    /// Where this one is seen from. The panel's keys turn the shared one.
    @ObservedObject var stage = MacStage.shared
    /// The panel can be seen. Nothing is read or drawn while it is covered.
    var isSeen = true
    let size: CGFloat
    /// The most the drawing takes, in points before the text size.
    var tallest = Self.drawingHeight
    // The parent forwards counters for the next reading. Only the reading itself changes this page.
    static func == (a: Self, b: Self) -> Bool {
        a.model === b.model && a.isSeen == b.isSeen && a.size == b.size
    }
    /// Rests on this part, this close, or at a moment gone by, for a render.
    static var previewSpot: SensorSpot?
    static var previewTile: Int?
    static var previewClose = false
    static var previewAgo: Double?
    static var previewSpan: SensorSpan?
    static var previewNear = false
    static var previewCharts = false
    static var previewFlat = false
    @State private var charts = false

    @ObservedObject private var day = SensorDay.shared
    @Environment(\.graphCursor) private var cursor
    @Environment(\.colorScheme) private var scheme
    @State private var id = UUID()
    @State private var over: Pick?
    @State private var corner: SensorCard.Corner?
    @State private var cardHeight: CGFloat = 80
    /// The moment pointed at in a graph: when it was read, or that nothing was.
    @State private var then: Moment = .now
    /// Time on the selected graph’s own clock, fixed across new samples.
    @State private var heldTime: TimeInterval?
    private enum Moment: Equatable { case now, at(TimeInterval), minute(UInt32), unread }
    private struct Pick: Equatable { var spot: SensorSpot, place: Int?; var piece: SIMD3<Float>? }
    /// Which piece of the picked part was pressed, for one that has several.
    @State private var pressed: SIMD3<Float>?

    private var pinned: SensorSpot { model.spots.contains(model.pinned) ? model.pinned : model.spots.first ?? model.pinned }
    private var spot: SensorSpot { over?.spot ?? pinned }
    private var place: Int? { over == nil ? model.pinnedTile : over?.place }
    private var span: SensorSpan { model.span }

    static let drawingHeight: CGFloat = 327, leastHeight: CGFloat = 136, stripHeight: CGFloat = 24

    var body: some View {
        GeometryReader { g in page(g.size.height) }
            .frame(minHeight: 200.pt, idealHeight: (Self.drawingHeight + Self.stripHeight + 160).pt, maxHeight: .infinity)
            .onAppear {
                if isSeen || SensorModel.fixture != nil { model.start(for: id); day.open() }
                stage.ask = asked
                stage.isInstant = SensorModel.fixture != nil && !MacStage.isStaged
                if stage.isInstant { stage.tilt(model.now?.levels.links.lid ?? Double(MacStage.usual) * 180 / .pi) }
                guard let s = Self.previewSpot else { return }
                charts = Self.previewCharts
                model.pick(s, tile: Self.previewTile, close: Self.previewClose)
                if let r = Self.previewSpan { model.span = r }
                // Once the drawing knows its size.
                if Self.previewNear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { asked(.near) } }
                if let ago = Self.previewAgo { cursor?.point(at: ago, from: UUID()) }
            }
            .onDisappear { heldTime = nil; cursor?.leave(id); stage.isLookingBack = false; model.stop(for: id); if !model.isReading { day.close() } }
            .onChange(of: isSeen) { if $0 { model.start(for: id); day.open() } else { model.stop(for: id) } }
            .onReceive(cursor?.$ago.eraseToAnyPublisher() ?? .init(Just(nil))) { ago in
                if ago == nil, heldTime != nil {
                    // The departing graph relinquishes the shared cursor before the tab reclaims it.
                    DispatchQueue.main.async { if cursor?.owner == nil { restoreTime() } }
                } else { find(ago) }
            }
            .onChange(of: model.now) { _ in
                if heldTime != nil, cursor?.owner == id { restoreTime() }
                else { find(cursor?.ago) }
            }
            // The keyboard has moved on, and the pointer has not. It counts again once it moves.
            .onChange(of: model.keyed) { _ in (over, pressed) = (nil, nil) }
            .onChange(of: over) { model.pointed = $0?.spot }
    }

    /// Only a different reading redraws the Mac, not each step of the pointer.
    private func find(_ ago: Double?) {
        let next: Moment = {
            guard let ago, ago <= span.seconds else { return .now }
            switch model.found(ago: ago, day: day.minutes, now: nowish) {
            case .fine(let t)?:   return .at(t)
            case .minute(let m)?: return .minute(m.number)
            case nil:             return .unread
            }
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
            if charts {
                VStack(spacing: 5.pt) {
                    strip(r)
                    HStack {
                        Text("Temperatures").font(.system(size: 10.pt, weight: .semibold))
                        Spacer(minLength: 0)
                        if let age { past(age) }
                    }.frame(height: 18.pt)
                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 8.pt) {
                            temperatures(r)
                            graphs(r)
                        }
                    }
                }
            } else if room >= 210.pt {
                let high = min(max(room - (Self.stripHeight + 78 + 12).pt, Self.leastHeight.pt), tallest.pt)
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
        let mac = MacModel.of(r, isDark: scheme == .dark), lit = MacModel.number(spot), isFlat = stage.hasFailed || Self.previewFlat
        return GeometryReader { g in
            ZStack {
                RoundedRectangle(cornerRadius: 8.pt).fill(RadialGradient(colors: scheme == .dark ? [Color(red: 0.15, green: 0.24, blue: 0.32), Color(red: 0.042, green: 0.075, blue: 0.12)] : [Color.white, Color(red: 0.79, green: 0.85, blue: 0.90)], center: .center, startRadius: 0, endRadius: g.size.width * 0.6))
                if isFlat { flat(r) } else {
                    scene(mac, r, g.size, lit: (lit.part, place.map(Float.init) ?? lit.place), inScroll: inScroll)
                        .opacity(stage.isReady ? (then == .unread ? 0.55 : 1) : 0).animation(Motion.fast, value: stage.isReady)
                    let hasCard = over != nil || model.isClose
                    let look = hasCard && !stage.isMoving ? shown(spot, place, mac, g.size) : nil, part = look?.box
                    let stand = hasCard ? part.map { SensorCard.stand(for: $0, card: CGSize(width: SensorCard.width.pt, height: cardHeight), room: g.size, was: corner, inset: 6.pt) } : nil
                    let card = stand?.corner, frame = stand?.frame
                    let road = frame.flatMap { f in look.map { road(from: $0.end, to: f, in: g.size) } } ?? []
                    if !stage.isMoving && !road.isEmpty { leader(road) }
                    if stage.zoom >= 1.35 && !stage.isMoving {
                        MacLabels(model: mac, reading: r, camera: stage.settled, lid: stage.lid, zoom: stage.zoom, spot: spot, hasCard: frame != nil,
                              taken: (frame.map { [$0] } ?? []) + [CGRect(x: card == .bottomRight ? 0 : g.size.width - 90.pt, y: g.size.height - 28.pt, width: 90.pt, height: 28.pt)] + beside(road))
                    }
                    if let frame, !stage.isMoving {
                        let line = model.line(spot, place, day: day.minutes, now: nowish)
                        SensorCard(facts: .init(spot, place, r), line: line, tint: tint(r), breaks: breaks, isShort: stand?.isShort == true)
                            .background(GeometryReader { c in Color.clear.preference(key: CardHeight.self, value: stand?.isShort == true ? 0 : c.size.height) })
                            .frame(width: frame.width, height: frame.height, alignment: .top)
                            .position(x: frame.midX, y: frame.midY)
                            .transition(.opacity)
                    }
                    corners(isLeft: card == .bottomRight)
                        .onChange(of: card) { corner = $0 }
                }
                if let age { past(age).position(x: cardClockX(in: g.size.width), y: 13.pt) }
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

    private func cardClockX(in width: CGFloat) -> CGFloat {
        switch corner {
        case .topLeft: return width - 63.pt
        case .topRight: return 63.pt
        default: return width / 2
        }
    }

    @ViewBuilder private func scene(_ mac: MacModel, _ r: SensorReading, _ size: CGSize, lit: (part: Float, place: Float), inScroll: Bool) -> some View {
        if SensorModel.fixture != nil, !MacStage.isStaged {
            // A picture for a file, where a live layer would come out empty.
            MacStill(mac: mac, stage: stage, seenFrom: stage.settled, size: size, isDark: scheme == .dark, lit: lit, isFocused: model.isClose)
        } else {
            MacSceneView(model: mac, stage: stage, isDark: scheme == .dark, isSeen: isSeen, lit: lit, isFocused: model.isClose, isLive: then == .now, fans: r.fans.map(\.share), scrollZooms: !inScroll,
                         onHover: { found, _ in let next = found.map { Pick(spot: $0.spot, place: $0.place, piece: $0.piece) }; if next != over { over = next } },
                         onPick: { found, clicks in
                             if let f = found { choose(f.spot, f.place, mac, f.piece) } else if clicks == 2 { stage.goHome() } else { model.letGo() }
                         })
        }
    }

    /// Stays with a part. From close up it also comes to the middle; from afar the Mac stands still.
    private func choose(_ s: SensorSpot, _ place: Int?, _ mac: MacModel, _ at: SIMD3<Float>? = nil) {
        let isSame = model.isClose && model.pinned == s && model.pinnedTile == place && pressed == at
        model.pick(s, tile: place, close: true)
        pressed = at
        // Pressed again it is already there.
        guard !isSame else { return }
        if stage.zoom > 1.35, let p = middle(s, place, mac) { stage.look(at: p) }
    }
    private func middle(_ s: SensorSpot, _ place: Int?, _ mac: MacModel) -> SIMD3<Float>? {
        piece(s, place, mac).map { MacModel.anchor($0, lid: stage.lid) }
    }
    /// The piece that stands for a part: its largest, and of several as large, such as
    /// the battery's cells, the one nearest to what is being looked at.
    private func piece(_ s: SensorSpot, _ place: Int?, _ mac: MacModel) -> MacModel.Thing? {
        let mine = mac.things.filter { $0.spot == s }, one = mine.filter { place != nil && $0.place == place }, all = one.isEmpty ? mine : one
        let large = all.map { $0.size.x * $0.size.z }.max() ?? 0, met = over?.spot == s ? over?.piece : over == nil ? pressed : nil, target = met ?? stage.settled.target
        // The very piece the pointer met, when it is one of these.
        if let hit = all.first(where: { $0.middle == met }) { return hit }
        return all.filter { $0.size.x * $0.size.z > large * 0.5 }.min { distance(MacModel.anchor($0, lid: stage.lid), target) < distance(MacModel.anchor($1, lid: stage.lid), target) }
    }
    /// Where a part is in the picture, as a box round its corners, and where a line to it ends.
    private func shown(_ s: SensorSpot, _ place: Int?, _ mac: MacModel, _ size: CGSize) -> (box: CGRect, end: CGPoint)? {
        let up = MacRenderer.lid(stage.lid)
        guard var t = piece(s, place, mac) else { return nil }
        if let f = t.face, place == nil { (t.middle, t.size) = f }
        if s == .part(.display), t.hasGrid, let place {
            t.middle += t.size * SIMD3((Float(place % 5) + 0.5) / 5 - 0.5, 0, (Float(place / 5) + 0.5) / 3 - 0.5)
            t.size *= SIMD3(0.2, 1, 1 / 3)
        }
        var box = CGRect.null
        for i in 0..<8 {
            let k = SIMD3<Float>(i & 1 == 0 ? -0.5 : 0.5, i & 2 == 0 ? -0.5 : 0.5, i & 4 == 0 ? -0.5 : 0.5), p = t.middle + t.size * k
            guard let q = stage.settled.point(t.isOnLid ? (up * SIMD4(p, 1)).xyz : p, in: size) else { continue }
            box = box.union(CGRect(origin: q, size: .zero))
        }
        let top = t.middle + SIMD3(0, t.size.y / 2, 0), end = stage.settled.point(t.isOnLid ? (up * SIMD4(top, 1)).xyz : top, in: size)
        return box.isNull ? nil : (box, end ?? CGPoint(x: box.midX, y: box.midY))
    }
    /// The turns of the line from a part to its card. None when the card stands on its end.
    private func road(from part: CGPoint, to card: CGRect, in size: CGSize) -> [CGPoint] {
        let room = CGRect(origin: .zero, size: size).insetBy(dx: 4, dy: 4), start = CGPoint(x: min(max(part.x, room.minX), room.maxX), y: min(max(part.y, room.minY), room.maxY))
        guard !card.contains(start) else { return [] }
        let isLeft = card.midX < start.x, end = CGPoint(x: isLeft ? card.maxX : card.minX, y: min(max(start.y, card.minY + 14), card.maxY - 14))
        return [start, CGPoint(x: end.x + (isLeft ? 12 : -12), y: end.y), end]
    }
    /// Small squares along the line, which no name may stand on.
    private func beside(_ road: [CGPoint]) -> [CGRect] {
        zip(road, road.dropFirst()).flatMap { a, b in (0...12).map { i in CGRect(x: a.x + (b.x - a.x) * Double(i) / 12 - 3, y: a.y + (b.y - a.y) * Double(i) / 12 - 3, width: 6.pt, height: 6.pt) } }
    }
    private func leader(_ road: [CGPoint]) -> some View {
        Canvas { c, _ in
            guard let start = road.first else { return }
            let p = Path { $0.addLines(road) }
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
    private func corners(isLeft: Bool) -> some View {
        HStack(spacing: 2.pt) {
            if !isLeft { home }
            IconAction("minus.magnifyingglass", .secondary, PanelHints.sensorOut, quiet: true) { stage.step(1 / 1.5, about: nil) }
            IconAction("plus.magnifyingglass", .secondary, PanelHints.sensorIn, quiet: true) { near(1.5) }
            if isLeft { home }
        }
        .padding(2.pt)
        .background(Capsule().fill(Color(nsColor: .windowBackgroundColor).opacity(0.86)))
        .padding(4.pt)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isLeft ? .bottomLeading : .bottomTrailing)
    }
    /// On the open side of the other two, so that they stay under the pointer when it goes.
    @ViewBuilder private var home: some View {
        if !stage.isHome { IconAction("arrow.counterclockwise", .secondary, PanelHints.sensorHome, quiet: true) { stage.goHome() } }
    }
    private func asked(_ what: MacStage.Ask) {
        switch what {
        case .nearer:  near(1.4)
        case .farther: stage.step(1 / 1.4, about: nil)
        case .back:    model.letGo(); stage.goHome()
        case .earlier: look(back: 1)
        case .later:   look(back: -1)
        case .now:     heldTime = nil; stage.isLookingBack = false; cursor?.leave(id); find(nil)
        case .near:
            if charts { charts = false }
            if let p = over { model.pick(p.spot, tile: p.place, close: true) } else { model.isClose = pinned != .power }
            model.keyed += 1
            guard let now = model.now else { return }
            guard let t = piece(pinned, model.pinnedTile, MacModel.of(now, isDark: scheme == .dark)) else { return }
            stage.approach(MacModel.anchor(t, lid: stage.lid), size: model.pinnedTile != nil && t.size.x < 5 ? 4 : max(t.size.x, t.size.z, 14))
        }
    }
    /// A sixtieth of the graph back or forward, for a hand on the keys. Past the newest it is now again.
    private func look(back steps: Double) {
        let next = (cursor?.ago ?? 0) + steps * span.seconds / 60
        guard next > 0.5 else { return asked(.now) }
        heldTime = historyEnd - min(next, span.seconds)
        restoreTime()
    }
    private var historyEnd: TimeInterval { span == .fine ? model.past.last?.at ?? 0 : Double(nowish) }
    private func restoreTime() {
        guard let heldTime else { return }
        let ago = max(0, historyEnd - heldTime)
        guard ago <= span.seconds else { return asked(.now) }
        stage.isLookingBack = true
        cursor?.point(at: ago, from: id)
        find(ago)
    }
    private func holdTime(_ ago: Double) {
        if heldTime != nil { asked(.now); return }
        heldTime = historyEnd - ago
        restoreTime()
    }
    /// When the lines start again, so that the card's own line has the same holes as the graphs.
    private var breaks: [Double] { SensorSeries.breaks(model: model, day: day.minutes, now: nowish, span: span) }
    private func near(_ k: Float) { stage.step(k, about: model.now.flatMap { middle(pinned, model.pinnedTile, MacModel.of($0, isDark: scheme == .dark)) }) }

    private func past(_ age: String) -> some View {
        Button { asked(.now) } label: {
            Label(age, systemImage: heldTime == nil ? "clock.arrow.circlepath" : "pin.fill").font(DesignTokens.numericFont(size: 10, weight: .semibold))
            .padding(.horizontal, 6.pt).frame(height: 18.pt)
            .background(Capsule().fill(Color(nsColor: .windowBackgroundColor).opacity(0.85))).overlay(Capsule().stroke(Color.primary.opacity(0.25), lineWidth: 0.5))
        }
        .buttonStyle(PressStyle()).allowsHitTesting(heldTime != nil)
        .accessibilityLabel(heldTime == nil ? age : "\(age), return to live")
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
        case .at(let t):     return model.past.last.flatMap { $0.at > t || heldTime != nil ? GraphCursor.age($0.at - t) : nil }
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
        case .core(let i):              return (CoreCluster.kinds.first?.cores.contains(i) == true ? SensorFacts.RGBTint.cpu : .even).color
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
            let name = Self.name(spot, in: r) + (place.map { " \($0 + 1)" } ?? "")
            let value = then == .unread ? "Not read" : SensorFacts.figure(spot, place, r)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 5.pt) {
                    Text(name).font(.system(size: 12.pt, weight: .semibold))
                    Text(value).font(DesignTokens.numericFont(size: 13, weight: .bold))
                }.fixedSize()
                VStack(alignment: .leading, spacing: 0) {
                    Text(name).font(.system(size: 10.pt, weight: .semibold))
                    if !value.isEmpty { Text(value).font(DesignTokens.numericFont(size: 10, weight: .bold)) }
                }
            }
            if then == .now, let t = trend(r) {
                Image(systemName: t > 0 ? "arrow.up.right" : "arrow.down.right").font(.system(size: 9.pt, weight: .bold)).foregroundStyle(.secondary)
                    .explain("\(t > 0 ? "Up" : "Down") \(Int((Self.isFahrenheit ? abs(t) * 1.8 : abs(t)).rounded()))\u{00B0} in the last minute")
            }
            if over == nil, model.isClose || model.pinnedTile != nil { IconAction("xmark.circle.fill", .secondary, PanelHints.sensorBack, quiet: true) { model.letGo() } }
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
                    Button { asked(.now); model.span = s } label: {
                        Text(s.rawValue).font(DesignTokens.numericFont(size: 10, weight: s == span ? .semibold : .regular)).foregroundStyle(s == span ? .primary : .secondary)
                            .padding(.horizontal, 6.pt).frame(height: 20.pt).background(RoundedRectangle(cornerRadius: 5.pt).fill(Color.primary.opacity(s == span ? 0.12 : 0)))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle()).explain(s == .fine ? PanelHints.sensorFine : PanelHints.sensorDay)
                }
            }
            .fixedSize()
            IconAction(charts ? "laptopcomputer" : "chart.xyaxis.line", .primary, charts ? PanelHints.sensorMachine : PanelHints.sensorCharts) {
                over = nil
                withAnimation(Motion.fast) { charts.toggle() }
            }
        }
        .frame(minHeight: Self.stripHeight.pt)
    }

    /// How far the figure moved in the last minute, when it is worth an arrow.
    private func trend(_ r: SensorReading) -> Double? {
        guard case .part = spot, let a = SensorModel.value(spot, place, in: r),
              let b = model.moment(ago: 60).flatMap(model.reading(at:)).flatMap({ SensorModel.value(spot, place, in: $0) }), abs(a - b) >= 1.5 else { return nil }
        return a - b
    }

    // In the full graph view all parts have a named target, including those too small
    // to hit on the machine. The figures come from the same replay sample as the strip.
    private func temperatures(_ r: SensorReading) -> some View {
        let parts = SensorReading.Part.allCases.filter { r.heat[$0] != nil }
        return LazyVGrid(columns: [.init(.flexible()), .init(.flexible())], spacing: 2.pt) {
            ForEach(parts, id: \.self) { p in
                let v = r.heat[p]?.average, selected = spot == .part(p)
                let hue = v.map { Self.color(p.warmth($0)) } ?? .secondary
                Button {
                    model.pick(.part(p))
                    pressed = nil
                } label: {
                    HStack(spacing: 4.pt) {
                        Circle().fill(hue).frame(width: 6.pt, height: 6.pt)
                        Text(SensorSpot.part(p).name).lineLimit(1).fixedSize()
                        Spacer(minLength: 0)
                        Text(Self.degrees(v)).font(DesignTokens.numericFont(size: 10, weight: .semibold))
                    }
                    .font(.system(size: 10.pt, weight: .medium))
                    .padding(.horizontal, 6.pt).frame(height: 18.pt)
                    .background {
                        GeometryReader { g in
                            if let v {
                                Rectangle().fill(hue.opacity(selected ? 0.29 : 0.12))
                                    .frame(width: p.warmth(v) * g.size.width)
                            }
                        }.clipShape(RoundedRectangle(cornerRadius: 4.pt))
                    }
                    .overlay(RoundedRectangle(cornerRadius: 4.pt).strokeBorder(hue.opacity(selected ? 0.84 : 0), lineWidth: 1.pt))
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    // MARK: - The graphs

    private func graphs(_ r: SensorReading) -> some View {
        SensorGraphs(model: model, day: day.minutes, now: nowish, cost: costWord,
                     key: .init(at: model.past.last?.at, minute: day.minutes.last?.number, count: day.minutes.count, span: span, spot: spot, place: place, cost: costWord, isDark: scheme == .dark, size: UISize.current), hold: holdTime) { s in model.pick(s); over = nil }
            .equatable()
    }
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
    let mac: MacModel, stage: MacStage
    /// A new one of these is what draws it again.
    let seenFrom: MacCamera
    let size: CGSize, isDark: Bool, lit: (part: Float, place: Float), isFocused: Bool
    private static let renderer = MacRenderer()
    var body: some View {
        if let i = picture() { Image(decorative: i, scale: 2).resizable().onAppear { stage.isReady = true } }
    }
    private func picture() -> CGImage? {
        stage.fit(size, isLaptop: mac.isLaptop)
        let m = MacMoment(camera: stage.pose, lid: stage.lid, seconds: 2, turns: [0.4, 0.9], pulse: 0.3, part: lit.part, place: lit.place, dim: isFocused ? 0.55 : 0, shell: stage.shell, isDark: isDark)
        return Self.renderer?.picture(mac.shapes, m, width: Int(size.width * 2), height: Int(size.height * 2))
    }
}
