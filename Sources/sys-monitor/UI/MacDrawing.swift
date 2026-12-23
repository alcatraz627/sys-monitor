import AppKit
import SwiftUI

/// Where everything goes in the drawing of the open Mac, in a space 344 wide.
/// The drawing and the pointer both read it, so what is lit is what is under the pointer.
///
/// The parts are where they are in a MacBook Pro. Which square of a part is which
/// sensor is not known: they stand in the order the Mac lists them.
struct MacPlan: Equatable {
    struct Area: Equatable { var spot: SensorSpot; var rect: CGRect }
    static let width: CGFloat = 344
    /// A Mac with a screen and a battery of its own. The others are drawn as a board in a case.
    let isLaptop: Bool
    let height: CGFloat
    /// The room it is drawn in. A board alone gets more than it fills, so that a close-up has space.
    let tall: CGFloat
    let base: CGRect
    var areas: [Area] = []
    /// One place a sensor, for the parts that have more than one. The display has its own shape.
    var tiles: [SensorReading.Part: [CGRect]] = [:]
    var fans: [CGPoint] = []
    static let fanRadius: CGFloat = 36

    static let lid = CGRect(x: 0, y: 0, width: 344, height: 64)
    let chip: CGRect, memory: [CGRect]
    var storage: [CGRect] = []
    /// Two cells to each battery sensor.
    var cells: [CGRect] = []
    var trackpad = CGRect.zero
    /// The display has a reading for each of its fifteen places.
    let hasGrid: Bool
    /// How far the fan and the chip stand to the right, to be in the middle of a Mac with one fan.
    let shift: CGFloat
    var pipe: CGFloat { base.minY + 21 }

    init(_ r: SensorReading) {
        isLaptop = r.heat[.battery] != nil
        let top: CGFloat = isLaptop ? 74 : 0
        base = CGRect(x: 1, y: top, width: 342, height: isLaptop ? 252 : 134)
        height = base.maxY + 1
        tall = isLaptop ? height : 230
        hasGrid = r.heat[.display]?.spots.count == 15
        let y = { (v: CGFloat) in top + v }
        let dx: CGFloat = r.fans.count == 1 ? 39 : 0
        shift = dx
        if !r.fans.isEmpty { fans = [CGPoint(x: 53 + dx, y: y(60))] }
        if r.fans.count > 1 { fans.append(CGPoint(x: 291, y: y(60))) }
        chip = CGRect(x: 95 + dx, y: y(30), width: 154, height: 69)
        memory = [0, 1].flatMap { i in [0, 1].map { j in CGRect(x: [99, 231][i] + dx, y: y(34 + CGFloat(j) * 31), width: 14, height: 28) } }
        let die = CGRect(x: 117 + dx, y: y(33), width: 110, height: 60), half = (die.width - 4) / 2
        func grid(_ p: SensorReading.Part, _ box: CGRect, _ columns: Int) {
            guard let n = r.heat[p]?.spots.count, n > 0 else { return }
            tiles[p] = Self.grid(n, in: box, columns: columns)
        }
        let cpu = CGRect(x: die.minX, y: die.minY, width: half, height: die.height), gpu = CGRect(x: die.maxX - half, y: die.minY, width: half, height: die.height - 9)
        let sheet = { (b: CGRect) in CGRect(x: b.minX, y: b.minY + 14, width: b.width, height: b.height - 14) }
        grid(.cpu, sheet(cpu), 9)
        grid(.gpu, sheet(gpu), 9)
        let fabric = CGRect(x: gpu.minX, y: die.maxY - 7, width: half, height: 7)
        grid(.fabric, fabric, 12)

        // The row under the fans: charging, power, storage, the rest of the board, radio.
        let row = y(102), tall: CGFloat = 26
        let charger = CGRect(x: 12, y: row, width: 24, height: tall), power = CGRect(x: 39, y: row, width: 55.5, height: tall)
        let board = CGRect(x: 249.5, y: row, width: 55.5, height: tall), radio = CGRect(x: 308, y: row, width: 24, height: tall)
        let under = { (b: CGRect) in CGRect(x: b.minX + 2, y: b.minY + 13, width: b.width - 4, height: b.height - 15) }
        grid(.power, under(power), 8)
        grid(.board, under(board), 11)
        // As many chips as answer, side by side.
        let chips = max(r.heat[.ssd]?.spots.count ?? 0, 1), wide = (149 - CGFloat(chips - 1) * 3) / CGFloat(chips)
        storage = (0..<chips).map { CGRect(x: 97.5 + CGFloat($0) * (wide + 3), y: row, width: wide, height: tall - 5) }
        if chips > 1 { tiles[.ssd] = storage }

        func add(_ p: SensorReading.Part, _ rect: CGRect) { if r.heat[p] != nil { areas.append(.init(spot: .part(p), rect: rect)) } }
        add(.cpu, cpu); add(.gpu, gpu); add(.fabric, fabric)
        add(.charger, charger); add(.power, power); add(.board, board); add(.wifi, radio)
        add(.ssd, CGRect(x: 97.5, y: row, width: 149, height: tall))
        add(.airLeft, CGRect(x: 14, y: y(3), width: 104, height: 12)); add(.airRight, CGRect(x: 226, y: y(3), width: 104, height: 12))
        for (i, f) in fans.enumerated() { areas.append(.init(spot: .fan(i), rect: CGRect(x: f.x - Self.fanRadius, y: f.y - 30, width: Self.fanRadius * 2, height: Self.fanRadius + 30))) }
        if isLaptop {
            add(.display, Self.lid)
            let b = y(133)
            cells = [CGRect(x: 25, y: b, width: 39, height: 113), CGRect(x: 67, y: b, width: 39, height: 113),
                     CGRect(x: 111, y: b, width: 59.5, height: 46), CGRect(x: 173.5, y: b, width: 59.5, height: 46),
                     CGRect(x: 238, y: b, width: 39, height: 113), CGRect(x: 280, y: b, width: 39, height: 113)]
            // A place can be picked only when a sensor is known to answer for it.
            let pairs = (0..<3).map { cells[$0 * 2].union(cells[$0 * 2 + 1]) }
            if r.heat[.battery]?.spots.count == 3 { tiles[.battery] = pairs }
            trackpad = CGRect(x: 111, y: y(184), width: 122, height: 62)
            if r.heat[.shell]?.spots.count == 2 { tiles[.shell] = [CGRect(x: 111, y: y(184), width: 61, height: 62), CGRect(x: 172, y: y(184), width: 61, height: 62)] }
            pairs.forEach { add(.battery, $0) }
            add(.shell, trackpad)
        }
    }

    /// As many squares as sensors, all of one size. A last row that is not full stands in the middle.
    static func grid(_ n: Int, in box: CGRect, columns: Int) -> [CGRect] {
        let columns = min(columns, n), rows = (n + columns - 1) / columns, gap: CGFloat = 0.8
        let h = (box.height - gap * CGFloat(rows - 1)) / CGFloat(rows), w = (box.width - gap * CGFloat(columns - 1)) / CGFloat(columns)
        return (0..<n).map { i in
            let line = i / columns, across = line == rows - 1 ? n - line * columns : columns
            let inset = (box.width - CGFloat(across) * (w + gap) + gap) / 2
            return CGRect(x: box.minX + inset + CGFloat(i % columns) * (w + gap), y: box.minY + CGFloat(line) * (h + gap), width: w, height: h)
        }
    }

    // MARK: The display

    /// A place on the display, 0 to 1 each way, seen past the hinge: its far edge is the narrower one.
    static func onLid(_ x: CGFloat, _ y: CGFloat, inset: CGFloat = 0) -> CGPoint {
        let lean = (1 - y) * 17 + inset
        return CGPoint(x: lid.minX + lean + x * (lid.width - lean * 2), y: lid.minY + inset * 0.7 + y * (lid.height - inset * 1.4))
    }
    static func pane(_ x0: CGFloat, _ x1: CGFloat, _ y0: CGFloat, _ y1: CGFloat, inset: CGFloat) -> Path {
        Path { p in p.addLines([onLid(x0, y0, inset: inset), onLid(x1, y0, inset: inset), onLid(x1, y1, inset: inset), onLid(x0, y1, inset: inset)]); p.closeSubpath() }
    }
    static func cell(_ i: Int) -> Path { pane(CGFloat(i % 5) / 5, CGFloat(i % 5 + 1) / 5, CGFloat(i / 5) / 3, CGFloat(i / 5 + 1) / 3, inset: 4) }
    /// Which of the fifteen is there, by the same slant the display is drawn with.
    static func cell(at p: CGPoint) -> Int? {
        let y = (p.y - 2.8) / (lid.height - 5.6), lean = (1 - y) * 17 + 4, x = (p.x - lean) / (lid.width - lean * 2)
        return (0..<1).contains(x) && (0..<1).contains(y) ? Int(y * 3) * 5 + Int(x * 5) : nil
    }

    // MARK: Close up

    struct Camera: Equatable { var x: CGFloat = 0, y: CGFloat = 0, zoom: CGFloat = 1 }
    /// All of it, in the middle of the room it has.
    var whole: Camera { Camera(y: (height - tall) / 2) }
    /// How close to go to see a thing well, and where to stand.
    func camera(on spot: SensorSpot, _ tile: Int?) -> Camera {
        guard spot.hasCloseUp, let f = focus(spot, tile) else { return whole }
        let k = max(min(4.6, Self.width / (f.width + 22), tall / (f.height + 22)), 1), w = Self.width / k, h = tall / k
        return Camera(x: min(max(f.midX - w / 2, 0), Self.width - w), y: h > height ? (height - h) / 2 : min(max(f.midY - h / 2, 0), height - h), zoom: k)
    }
    /// The piece a close-up is of: one pair of battery cells, or the whole of any other part.
    func focus(_ spot: SensorSpot, _ tile: Int?) -> CGRect? {
        let all = pieces(spot, tile)
        return all.dropFirst().reduce(all.first) { $0?.union($1) }
    }
    /// The same as it is lit: a battery that answers as one has cells on both sides of the trackpad.
    func pieces(_ spot: SensorSpot, _ tile: Int?) -> [CGRect] {
        if spot == .part(.battery), let all = tiles[.battery] { return [all[min(tile ?? 1, all.count - 1)]] }
        return areas.filter { $0.spot == spot }.map(\.rect)
    }

    // MARK: The pointer

    /// The part under the pointer, or the one it only just missed, and which of its sensors.
    func spot(at p: CGPoint) -> (spot: SensorSpot, tile: Int?)? {
        let away = { (r: CGRect) in max(r.minX - p.x, p.x - r.maxX, 0) + max(r.minY - p.y, p.y - r.maxY, 0) }
        guard let a = areas.first(where: { $0.rect.contains(p) }) ?? areas.filter({ $0.rect.insetBy(dx: -4, dy: -4).contains(p) }).min(by: { away($0.rect) < away($1.rect) }) else { return nil }
        guard case .part(let part) = a.spot else { return (a.spot, nil) }
        if part == .display { return Self.cell(at: p).map { (a.spot, hasGrid ? $0 : nil) } }
        return (a.spot, tiles[part]?.firstIndex { $0.insetBy(dx: -0.5, dy: -0.5).contains(p) })
    }
    /// A part with a few large places is picked by the place. One with a sheet of small
    /// squares is picked whole from afar, and by the square close up.
    static func picksPlace(_ s: SensorSpot) -> Bool { [.part(.battery), .part(.display), .part(.shell)].contains(s) }
}

/// The Mac with its lid open and its keyboard off, each sensor in the colour of
/// its own warmth. Colour says warm and nothing else: speed and charge are drawn
/// in ink. Drawn once a reading; only the fan blades move, and the window server moves those.
struct MacDrawing: View, Animatable {
    let reading: SensorReading
    let plan: MacPlan
    let spot: SensorSpot
    let tile: Int?
    /// The piece everything else gives way to, close up.
    let focus: CGRect?
    var camera: MacPlan.Camera
    @Environment(\.colorScheme) private var scheme

    var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get { .init(camera.zoom, .init(camera.x, camera.y)) }
        set { camera = .init(x: newValue.second.first, y: newValue.second.second, zoom: newValue.first) }
    }
    static let chipName: String = {
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        var name = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("machdep.cpu.brand_string", &name, &size, nil, 0)
        return String(cString: name)
    }()

    /// 0 from afar, 1 close enough to read the small print.
    private var near: Double { focus == nil ? 0 : min(max((camera.zoom - 1) / 0.6, 0), 1) }
    private var view: CGRect { CGRect(x: camera.x, y: camera.y, width: MacPlan.width / camera.zoom, height: plan.tall / camera.zoom) }
    private func stand(_ c: inout GraphicsContext, _ width: CGFloat) {
        c.scaleBy(x: width / MacPlan.width * camera.zoom, y: width / MacPlan.width * camera.zoom)
        c.translateBy(x: -camera.x, y: -camera.y)
    }

    var body: some View {
        Canvas { c, size in
            var c = c
            stand(&c, size.width)
            if plan.isLaptop, view.intersects(MacPlan.lid) { screen(c) }
            shell(c)
            if plan.isLaptop { battery(c); front(c) }
            board(c)
            vents(c)
            for f in plan.fans { housing(c, f) }
            pipes(c)
            chip(c)
            row(c)
        }
        .overlay {
            GeometryReader { geo in
                let u = geo.size.width / MacPlan.width * camera.zoom
                ForEach(Array(plan.fans.enumerated()), id: \.offset) { i, f in
                    FanBlades(share: reading.fans[i].share, isOn: reading.fans[i].isTurning && view.intersects(CGRect(x: f.x - 27, y: f.y - 27, width: 54, height: 54)), mirrored: i == 1)
                        .frame(width: 54 * u, height: 54 * u).position(x: (f.x - camera.x) * u, y: (f.y - camera.y) * u)
                }
            }
            .allowsHitTesting(false)
        }
        // What stands over the turning blades, and what is picked.
        .overlay {
            Canvas { c, size in
                stand(&c, size.width)
                for (i, f) in plan.fans.enumerated() { hub(c, f, reading.fans[i]) }
                if near > 0 {
                    veil(c)
                    smallPrint(c)
                }
                light(c)
            }
            .allowsHitTesting(false)
        }
        .clipped()
    }

    // MARK: - Paint

    private var isDark: Bool { scheme == .dark }
    private func ink(_ a: Double) -> Color { Color.primary.opacity(a) }
    private var metal: Color { isDark ? Color(white: 0.17) : Color(white: 0.90) }
    private var well: Color { isDark ? Color(white: 0.09) : Color(white: 0.84) }
    private var pcb: Color { isDark ? Color(red: 0.10, green: 0.17, blue: 0.17) : Color(red: 0.76, green: 0.83, blue: 0.82) }
    private static let gold = Color(red: 0.82, green: 0.66, blue: 0.36)
    private func warm(_ p: SensorReading.Part, _ degrees: Double?) -> Color? { degrees.map { SensorsView.color(SensorsView.warmth(p, $0)) } }
    private func warm(_ p: SensorReading.Part) -> Color? { warm(p, reading.heat[p]?.average) }
    private func box(_ r: CGRect, _ radius: CGFloat) -> Path { Path(roundedRect: r, cornerRadius: radius, style: .continuous) }

    private func say(_ c: GraphicsContext, _ text: String, at p: CGPoint, size: CGFloat, weight: Font.Weight = .semibold, faint: Bool = false, anchor: UnitPoint = .center) {
        put(c, Text(text).font(.system(size: size, weight: weight, design: .rounded).monospacedDigit()).foregroundColor(faint ? ink(0.68) : ink(0.95)), at: p, anchor: anchor)
    }
    /// Lettering that the edge of a close-up would cut fades out as it gets there.
    private func put(_ c: GraphicsContext, _ text: Text, at p: CGPoint, anchor: UnitPoint = .center) {
        guard near > 0 else { return c.draw(text, at: p, anchor: anchor) }
        let t = c.resolve(text), s = t.measure(in: CGSize(width: 200, height: 50)), v = view
        let x = p.x - s.width * anchor.x, y = p.y - s.height * anchor.y
        let room = min(x - v.minX, v.maxX - x - s.width, y - v.minY, v.maxY - y - s.height)
        let shown = 1 - near * (1 - min(max((room - 2) / 2, 0), 1))
        guard shown > 0.01 else { return }
        var c = c
        c.opacity *= shown
        c.draw(t, at: p, anchor: anchor)
    }
    private func degrees(_ p: SensorReading.Part, _ i: Int? = nil) -> String { SensorsView.degrees(i.map { reading.heat[p]?.one($0) } ?? reading.heat[p]?.average) }

    // MARK: - The screen

    private func screen(_ c: GraphicsContext) {
        c.fill(MacPlan.pane(0, 1, 0, 1, inset: 0), with: .color(isDark ? Color(white: 0.09) : Color(white: 0.24)))
        c.stroke(MacPlan.pane(0, 1, 0, 1, inset: 0), with: .color(ink(0.30)), style: .init(lineWidth: 1, lineJoin: .round))
        guard let h = reading.heat[.display] else { return }
        let isGrid = plan.hasGrid
        if let flat = h.average {
            // Fifteen readings, blended from one to the next. Laid on in one coat, so no seam shows.
            var coat = c
            coat.opacity = 0.62
            coat.drawLayer { coat in
                let across = 60, down = 15, e: CGFloat = 0.002
                let v = { (x: Int, y: Int) in isGrid ? h.one(y * 5 + x) ?? flat : flat }
                for j in 0..<down {
                    for i in 0..<across {
                        let gx = min(max((Double(i) + 0.5) / Double(across) * 5 - 0.5, 0), 4), gy = min(max((Double(j) + 0.5) / Double(down) * 3 - 0.5, 0), 2)
                        let x0 = min(Int(gx), 3), y0 = min(Int(gy), 1), tx = gx - Double(x0), ty = gy - Double(y0)
                        let t = (v(x0, y0) * (1 - tx) + v(x0 + 1, y0) * tx) * (1 - ty) + (v(x0, y0 + 1) * (1 - tx) + v(x0 + 1, y0 + 1) * tx) * ty
                        coat.fill(MacPlan.pane(CGFloat(i) / CGFloat(across) - e, CGFloat(i + 1) / CGFloat(across) + e, CGFloat(j) / CGFloat(down) - e, CGFloat(j + 1) / CGFloat(down) + e, inset: 4), with: .color(warm(.display, t) ?? .clear))
                    }
                }
            }
        }
        func number(_ t: String, _ p: CGPoint) { put(c, Text(t).font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit()).foregroundColor(.white.opacity(0.95)), at: p) }
        if isGrid {
            for i in 0..<15 {
                c.stroke(MacPlan.cell(i), with: .color(.white.opacity(0.10)), lineWidth: 0.5)
                number(SensorsView.degrees(h.one(i)), MacPlan.onLid((CGFloat(i % 5) + 0.5) / 5, (CGFloat(i / 5) + 0.5) / 3, inset: 4))
            }
        } else { number(degrees(.display), MacPlan.onLid(0.5, 0.5)) }
        // The camera's notch.
        c.fill(box(CGRect(x: 161, y: 2, width: 22, height: 4), 1.6), with: .color(Color(white: 0.05)))
    }

    // MARK: - The case

    private func shell(_ c: GraphicsContext) {
        let b = plan.base
        if plan.isLaptop {
            c.fill(box(CGRect(x: 30, y: 65, width: 284, height: 9), 3), with: .linearGradient(Gradient(colors: [ink(0.26), ink(0.07), ink(0.20)]), startPoint: CGPoint(x: 0, y: 65), endPoint: CGPoint(x: 0, y: 74)))
        }
        c.fill(box(b, 15), with: .color(ink(0.10)))
        c.stroke(box(b.insetBy(dx: 0.5, dy: 0.5), 14.5), with: .color(ink(0.34)), lineWidth: 1)
        c.fill(box(b.insetBy(dx: 5, dy: 3), 12), with: .color(metal.opacity(0.85)))
        c.stroke(box(b.insetBy(dx: 5, dy: 3), 12), with: .color(ink(0.10)), lineWidth: 0.6)
        for x in [CGFloat(14), 330] { screw(c, CGPoint(x: x, y: b.minY + 20)) }
        if plan.isLaptop { for x in [CGFloat(15), 329] { screw(c, CGPoint(x: x, y: b.maxY - 11)) } }
        if plan.fans.isEmpty {
            // No fan: a sheet carries the heat to the case.
            c.fill(box(CGRect(x: 14, y: b.minY + 26, width: 316, height: 72), 8), with: .linearGradient(Gradient(colors: [ink(0.03), ink(0.11), ink(0.03)]), startPoint: CGPoint(x: 14, y: 0), endPoint: CGPoint(x: 330, y: 0)))
        }
        // The sockets every MacBook with two fans has.
        guard plan.isLaptop, plan.fans.count == 2 else { return }
        for (y, h) in [(CGFloat(26), CGFloat(15)), (48, 9), (62, 9), (78, 4)] { socket(c, CGRect(x: b.minX - 0.5, y: b.minY + y, width: 4, height: h)) }
        for (y, h) in [(CGFloat(26), CGFloat(13)), (46, 9), (62, 18)] { socket(c, CGRect(x: b.maxX - 3.5, y: b.minY + y, width: 4, height: h)) }
    }

    private func socket(_ c: GraphicsContext, _ r: CGRect) {
        c.fill(box(r, 1.6), with: .color(isDark ? Color(white: 0.04) : Color(white: 0.45)))
        c.stroke(box(r, 1.6), with: .color(ink(0.30)), lineWidth: 0.5)
    }
    private func screw(_ c: GraphicsContext, _ p: CGPoint) {
        c.fill(Path(ellipseIn: CGRect(x: p.x - 2, y: p.y - 2, width: 4, height: 4)), with: .color(ink(0.16)))
        c.stroke(Path(ellipseIn: CGRect(x: p.x - 1, y: p.y - 1, width: 2, height: 2)), with: .color(ink(0.20)), lineWidth: 0.4)
    }

    // MARK: - Air

    private func vents(_ c: GraphicsContext) {
        for (i, part) in [SensorReading.Part.airLeft, .airRight].enumerated() where reading.heat[part] != nil {
            let tint = warm(part) ?? ink(0.25), x: CGFloat = i == 0 ? 16 : 228, y = plan.base.minY + 5
            for k in 0..<25 { c.fill(box(CGRect(x: x + CGFloat(k) * 4, y: y, width: 2.4, height: 8), 1), with: .linearGradient(Gradient(colors: [tint, tint.opacity(0.45)]), startPoint: CGPoint(x: 0, y: y), endPoint: CGPoint(x: 0, y: y + 8))) }
            // Warm air on its way out, as far as the display's edge.
            guard plan.isLaptop, i < reading.fans.count, reading.fans[i].isTurning else { continue }
            let up = 5 + 8 * CGFloat(reading.fans[i].share)
            for k in 0..<3 {
                let sx = x + 19 + CGFloat(k) * 30.4
                let p = Path { $0.move(to: CGPoint(x: sx, y: y)); $0.addCurve(to: CGPoint(x: sx, y: y - up), control1: CGPoint(x: sx + 3, y: y - up * 0.35), control2: CGPoint(x: sx - 3, y: y - up * 0.7)) }
                c.stroke(p, with: .linearGradient(Gradient(colors: [tint.opacity(0.7), tint.opacity(0.1)]), startPoint: CGPoint(x: 0, y: y), endPoint: CGPoint(x: 0, y: y - up)), style: .init(lineWidth: 1, lineCap: .round))
            }
        }
    }

    private func housing(_ c: GraphicsContext, _ p: CGPoint) {
        // Open towards the vents.
        let r = MacPlan.fanRadius, house = Path { q in
            q.addArc(center: p, radius: r, startAngle: .degrees(-28), endAngle: .degrees(208), clockwise: false)
            q.addLine(to: CGPoint(x: p.x - r + 3, y: plan.base.minY + 26)); q.addLine(to: CGPoint(x: p.x + r - 3, y: plan.base.minY + 26)); q.closeSubpath()
        }
        c.fill(house, with: .color(isDark ? Color(white: 0.12) : Color(white: 0.80)))
        c.stroke(house, with: .color(ink(0.24)), lineWidth: 0.8)
        c.fill(Path(ellipseIn: CGRect(x: p.x - 28.5, y: p.y - 28.5, width: 57, height: 57)), with: .color(isDark ? Color(white: 0.06) : Color(white: 0.70)))
    }

    /// The hub with its speed, and the ring that says how much of full speed that is.
    private func hub(_ c: GraphicsContext, _ p: CGPoint, _ f: SensorReading.Fan) {
        let ring = { (share: Double) in Path { $0.addArc(center: p, radius: 30.5, startAngle: .degrees(135), endAngle: .degrees(135 + 270 * share), clockwise: false) } }
        c.stroke(ring(1), with: .color(ink(0.13)), style: .init(lineWidth: 2.6, lineCap: .round))
        if f.isTurning { c.stroke(ring(max(f.share, 0.02)), with: .color(ink(0.80)), style: .init(lineWidth: 2.6, lineCap: .round)) }
        let disc = Path(ellipseIn: CGRect(x: p.x - 15.5, y: p.y - 15.5, width: 31, height: 31))
        c.fill(disc, with: .color(metal))
        c.stroke(disc, with: .color(ink(0.22)), lineWidth: 0.6)
        say(c, f.rpm.map { $0 < 1 ? "Off" : "\(Int(($0 / 10).rounded()) * 10)" } ?? "\u{2013}", at: p, size: 10, weight: .bold)
    }

    /// Two copper pipes over the chip, in the warmth they carry from it to each vent.
    private func pipes(_ c: GraphicsContext) {
        guard let first = plan.fans.first, let hot = warm(.cpu) else { return }
        let from = first.x - 35, to = plan.fans.count > 1 ? 326 : plan.chip.maxX - 3, copper = Color(red: 0.80, green: 0.50, blue: 0.32)
        for k in 0..<2 {
            let r = CGRect(x: from, y: plan.pipe - 4 + CGFloat(k) * 5, width: to - from, height: 4)
            c.fill(box(r, 2), with: .color(copper.opacity(0.85)))
            c.fill(box(r, 2), with: .linearGradient(Gradient(colors: [(warm(.airLeft) ?? hot).opacity(0.55), hot.opacity(0.95), (warm(.airRight) ?? hot).opacity(0.55)]), startPoint: CGPoint(x: from, y: 0), endPoint: CGPoint(x: to, y: 0)))
            c.fill(box(CGRect(x: r.minX + 2, y: r.minY + 0.7, width: r.width - 4, height: 0.8), 0.4), with: .color(.white.opacity(0.32)))
        }
    }

    // MARK: - The board

    private func board(_ c: GraphicsContext) {
        let t = plan.base.minY, d = plan.shift
        let edge = Path { p in
            p.addLines([CGPoint(x: 91 + d, y: t + 27), CGPoint(x: 253 + d, y: t + 27), CGPoint(x: 253 + d, y: t + 95), CGPoint(x: 258 + d, y: t + 99), CGPoint(x: 335, y: t + 99), CGPoint(x: 335, y: t + 130),
                        CGPoint(x: 9, y: t + 130), CGPoint(x: 9, y: t + 99), CGPoint(x: 86 + d, y: t + 99), CGPoint(x: 91 + d, y: t + 95)]); p.closeSubpath()
        }
        c.fill(edge, with: .color(pcb))
        c.stroke(edge, with: .color(ink(0.20)), style: .init(lineWidth: 0.7, lineJoin: .round))
    }

    /// One square a sensor. A sleeping one is an empty square with a line through it.
    private func squares(_ c: GraphicsContext, _ p: SensorReading.Part) {
        guard let h = reading.heat[p], let tiles = plan.tiles[p] else { return }
        for (i, r) in tiles.enumerated() where i < h.spots.count {
            if let tint = warm(p, h.one(i)) { c.fill(box(r, 1), with: .color(tint)) } else {
                c.fill(box(r, 1), with: .color(ink(0.07)))
                if reading.isUnread { continue }
                c.stroke(Path { $0.move(to: CGPoint(x: r.minX + 1, y: r.maxY - 1)); $0.addLine(to: CGPoint(x: r.maxX - 1, y: r.minY + 1)) }, with: .color(ink(0.25)), lineWidth: 0.5)
            }
        }
    }

    private func chip(_ c: GraphicsContext) {
        let k = plan.chip
        c.drawLayer { l in
            l.addFilter(.shadow(color: (warm(.cpu) ?? .black).opacity(0.35), radius: 5))
            l.fill(box(k, 5), with: .color(isDark ? Color(white: 0.13) : Color(white: 0.87)))
        }
        c.stroke(box(k, 5), with: .color(ink(0.30)), lineWidth: 0.8)
        for m in plan.memory {
            // Filled as far as memory is in use.
            c.fill(box(m, 1.8), with: .color(isDark ? Color(white: 0.05) : Color(white: 0.72)))
            if let level = reading.levels.memory {
                c.drawLayer { l in
                    l.clip(to: box(m, 1.8))
                    l.fill(Path(CGRect(x: m.minX, y: m.maxY - m.height * level, width: m.width, height: m.height * level)), with: .color(DesignTokens.memTint.opacity(0.50)))
                }
            }
            c.stroke(box(m, 1.8), with: .color(ink(0.25)), lineWidth: 0.5)
        }
        for p in [SensorReading.Part.cpu, .gpu, .fabric] { squares(c, p) }
        for (p, name) in [(SensorReading.Part.cpu, "CPU"), (.gpu, "GPU")] {
            guard let a = plan.areas.first(where: { $0.spot == .part(p) })?.rect else { continue }
            say(c, name, at: CGPoint(x: a.minX, y: a.minY + 6.5), size: 9, faint: true, anchor: .leading)
            say(c, degrees(p), at: CGPoint(x: a.maxX, y: a.minY + 6), size: 13, weight: .bold, anchor: .trailing)
        }
    }

    private func row(_ c: GraphicsContext) {
        func part(_ r: CGRect, _ tint: Color?, _ strength: Double) {
            c.fill(box(r, 3), with: .color(well))
            if let tint { c.fill(box(r, 3), with: .color(tint.opacity(strength))) }
            c.stroke(box(r, 3), with: .color(tint?.opacity(0.65) ?? ink(0.22)), lineWidth: 0.6)
        }
        for a in plan.areas {
            guard case .part(let p) = a.spot else { continue }
            let r = a.rect
            switch p {
            case .power, .board:
                part(r, nil, 0)
                squares(c, p)
                say(c, p == .power ? "Power" : "Board", at: CGPoint(x: r.minX + 3, y: r.minY + 7), size: 9, faint: true, anchor: .leading)
                say(c, degrees(p), at: CGPoint(x: r.maxX - 2.5, y: r.minY + 7), size: 10, weight: .bold, anchor: .trailing)
            case .charger, .wifi:
                part(r, warm(p), 0.45)
                put(c, Text(Image(systemName: p == .charger ? "bolt.fill" : "wifi")).font(.system(size: 8.5, weight: .semibold)).foregroundColor(ink(0.7)), at: CGPoint(x: r.midX, y: r.minY + 8))
                say(c, degrees(p), at: CGPoint(x: r.midX, y: r.maxY - 7.5), size: 10.5, weight: .bold)
            default: break
            }
        }
        guard reading.heat[.ssd] != nil else { return }
        for (i, r) in plan.storage.enumerated() {
            part(r, warm(.ssd, reading.heat[.ssd]?.one(i)), 0.38)
            let hasName = r.width > 56
            if hasName { say(c, "SSD", at: CGPoint(x: r.minX + 6, y: r.midY), size: 8.5, faint: true, anchor: .leading) }
            say(c, degrees(.ssd, i), at: CGPoint(x: hasName ? r.maxX - 6 : r.midX, y: r.midY), size: 11, weight: .bold, anchor: hasName ? .trailing : .center)
        }
        // One bar under all of it: how full the disk is.
        if let used = reading.levels.storage, let a = plan.storage.first, let z = plan.storage.last {
            let track = CGRect(x: a.minX, y: a.maxY + 2.6, width: z.maxX - a.minX, height: 2)
            c.fill(box(track, 1), with: .color(ink(0.16)))
            c.fill(box(CGRect(x: track.minX, y: track.minY, width: track.width * used, height: 2), 1), with: .color(ink(0.60)))
        }
    }

    // MARK: - The front half

    private func battery(_ c: GraphicsContext) {
        guard plan.cells.count == 6, let h = reading.heat[.battery] else { return }
        for (i, r) in plan.cells.enumerated() {
            let tint = warm(.battery, plan.tiles[.battery] == nil ? h.average : h.one(i / 2)), isKnown = reading.levels.charge != nil
            c.fill(box(r, 4), with: .color(well))
            if let tint { c.fill(box(r, 4), with: .linearGradient(Gradient(colors: isKnown ? [tint.opacity(0.42), tint.opacity(0.24)] : [tint.opacity(0.12), tint.opacity(0.12)]), startPoint: CGPoint(x: 0, y: r.minY), endPoint: CGPoint(x: 0, y: r.maxY))) }
            // Dark above the charge that is left.
            if let charge = reading.levels.charge, charge < 100 {
                let gone = CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height * (1 - CGFloat(charge) / 100))
                c.drawLayer { l in
                    l.clip(to: box(r, 4))
                    l.fill(Path(gone), with: .color(well.opacity(0.75)))
                    l.fill(Path(CGRect(x: r.minX, y: gone.maxY - 0.5, width: r.width, height: 1)), with: .color(ink(0.45)))
                }
            }
            c.stroke(box(r, 4), with: .color(tint?.opacity(isKnown ? 0.65 : 0.3) ?? ink(0.22)), lineWidth: 0.7)
        }
        for i in 0..<3 {
            // The small board that joins a pair, which carries its figure.
            let r = plan.cells[i * 2].union(plan.cells[i * 2 + 1]), isMiddle = i == 1
            c.fill(box(CGRect(x: r.midX - 5, y: r.minY - 2.2, width: 10, height: 4.4), 1.4), with: .color(Self.gold.opacity(0.40)))
            guard isMiddle || plan.tiles[.battery] != nil else { continue }
            let plate = isMiddle ? CGRect(x: r.midX - 35, y: r.midY - 15, width: 70, height: 30) : CGRect(x: r.midX - 19, y: r.midY - 10, width: 38, height: 20)
            c.fill(box(plate, 4), with: .color(isDark ? Color(white: 0.12) : Color(white: 0.95)))
            c.stroke(box(plate, 4), with: .color(ink(0.22)), lineWidth: 0.6)
            say(c, plan.tiles[.battery] == nil ? degrees(.battery) : degrees(.battery, i), at: CGPoint(x: r.midX, y: r.midY - (isMiddle ? 5 : 0)), size: 13, weight: .bold)
            if isMiddle { say(c, reading.levels.charge.map { "\($0)% charged" } ?? "Charge \u{2013}", at: CGPoint(x: r.midX, y: r.midY + 7.5), size: 8.5, faint: true) }
        }
    }

    private func front(_ c: GraphicsContext) {
        // Speaker grilles down both sides.
        for x in [CGFloat(11), 325.5] {
            for i in 0..<28 { for k in 0..<3 { c.fill(Path(ellipseIn: CGRect(x: x + CGFloat(k) * 3.2, y: plan.base.minY + 137 + CGFloat(i) * 3.4, width: 1.4, height: 1.4)), with: .color(ink(0.17))) } }
        }
        let t = plan.trackpad
        c.fill(box(t, 5), with: .color(isDark ? Color(white: 0.20) : Color(white: 0.94)))
        if let s = reading.heat[.shell] {
            let ends = (plan.tiles[.shell] == nil ? [s.average, s.average] : [s.one(0), s.one(1)]).map { (warm(.shell, $0) ?? .clear).opacity(0.32) }
            c.fill(box(t, 5), with: .linearGradient(Gradient(colors: ends), startPoint: CGPoint(x: t.minX, y: 0), endPoint: CGPoint(x: t.maxX, y: 0)))
            say(c, "Case", at: CGPoint(x: t.midX, y: t.midY - 11), size: 8.5, faint: true)
            if plan.tiles[.shell] == nil { say(c, degrees(.shell), at: CGPoint(x: t.midX, y: t.midY + 4), size: 12, weight: .bold) }
            else { for (i, x) in [t.minX + 30.5, t.maxX - 30.5].enumerated() { say(c, degrees(.shell, i), at: CGPoint(x: x, y: t.midY + 4), size: 12, weight: .bold) } }
        }
        c.stroke(box(t, 5), with: .color(ink(0.26)), lineWidth: 0.7)
    }

    // MARK: - Close up

    private func outline(_ r: CGRect, by gap: CGFloat, _ radius: CGFloat = 3.5) -> Path {
        if case .fan(let i) = spot, plan.fans.indices.contains(i) {
            // Around its ring, and short of the pipes that pass over it.
            let p = plan.fans[i], q = MacPlan.fanRadius - 3
            return Path(ellipseIn: CGRect(x: p.x - q, y: p.y - q, width: q * 2, height: q * 2))
        }
        return box(r.insetBy(dx: -gap, dy: -gap), radius)
    }

    /// Everything but the piece looked at gives way.
    private func veil(_ c: GraphicsContext) {
        var p = Path(view.insetBy(dx: -4, dy: -4))
        for r in plan.pieces(spot, tile) { p.addPath(outline(r, by: 1.8)) }
        c.fill(p, with: .color(metal.opacity(0.74 * near)), style: FillStyle(eoFill: true))
    }

    /// Each square's own figure, on the part that is looked at.
    private func smallPrint(_ c: GraphicsContext) {
        var c = c
        c.opacity = near
        guard case .part(let p) = spot, let tiles = plan.tiles[p], let h = reading.heat[p], let one = tiles.first, one.width * camera.zoom > 11, one.width < 20 else { return }
        for (i, r) in tiles.enumerated() {
            guard let t = h.one(i) else { continue }
            let says = SensorsView.degrees(t).dropLast()
            c.draw(Text(says).font(.system(size: min(r.width * (says.count > 2 ? 0.46 : 0.58), r.height * 0.74), weight: .bold, design: .rounded).monospacedDigit()).foregroundColor(.black.opacity(0.80)), at: CGPoint(x: r.midX, y: r.midY))
        }
    }

    // MARK: - What is picked

    private func light(_ c: GraphicsContext) {
        let thin = 1 / camera.zoom
        if case .part(let p) = spot {
            // A white corner on the warmest square.
            if let tiles = plan.tiles[p], let h = reading.heat[p], tiles.count > 4, let i = h.hottest.flatMap({ h.spots.firstIndex(of: $0) }) {
                let r = tiles[i], s = min(r.width, r.height) * 0.42
                c.fill(Path { $0.addLines([CGPoint(x: r.maxX - s, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.minY + s)]) }, with: .color(.white))
            }
            if p == .display {
                c.stroke(tile.map(MacPlan.cell) ?? MacPlan.pane(0, 1, 0, 1, inset: 1), with: .color(.white.opacity(0.95)), style: .init(lineWidth: 1.2, lineJoin: .round))
                return
            }
            if let tile, let r = plan.tiles[p].flatMap({ $0.indices.contains(tile) ? $0[tile] : nil }) {
                // Inside its own edge, so it covers no neighbour.
                let small = r.width < 20, w = small ? min(1.6 * thin + 0.15, 1) : 1.3 * thin
                c.stroke(box(r.insetBy(dx: small ? w / 2 : -1, dy: small ? w / 2 : -1), small ? 0.8 : 4.5), with: .color(small ? .black.opacity(0.85) : ink(0.95)), lineWidth: w)
                if !small { return }
            }
        }
        guard near < 1 else { return }
        for r in plan.pieces(spot, tile) { c.stroke(outline(r, by: 1.5), with: .color(ink(0.95 * (1 - near))), lineWidth: 1.2) }
    }
}

/// A fan's blades, turned by the window server. They turn slower than the real
/// ones, which would be a blur, and stand still when the fan or the window does.
private struct FanBlades: NSViewRepresentable {
    let share: Double, isOn: Bool, mirrored: Bool
    func makeNSView(context: Context) -> FanBladesView { FanBladesView() }
    func updateNSView(_ v: FanBladesView, context: Context) { v.show(share: share, isOn: isOn, mirrored: mirrored) }
}

private final class FanBladesView: NSView {
    private let blades = CAShapeLayer()
    private var pace: Int?
    private var mirrored = false
    private var watch: NSObjectProtocol?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(blades)
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    deinit { if let watch { NotificationCenter.default.removeObserver(watch) } }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// A small change of speed is not worth a new turn, so there are nine.
    func show(share: Double, isOn: Bool, mirrored: Bool) {
        let next = isOn ? Int((share * 8).rounded()) : nil
        self.mirrored = mirrored
        guard next != pace else { return }
        pace = next
        turn()
    }

    private func shape(in r: CGRect) -> CGPath {
        let p = CGMutablePath(), c = CGPoint(x: r.midX, y: r.midY), out = r.width / 2, inner = out * 0.55, n = 13
        for i in 0..<n {
            let a = Double(i) / Double(n) * 2 * .pi, way = mirrored ? -1.0 : 1.0
            let at = { (radius: CGFloat, turn: Double) in CGPoint(x: c.x + radius * cos(a + turn * way), y: c.y + radius * sin(a + turn * way)) }
            p.move(to: at(inner, 0))
            p.addQuadCurve(to: at(out, 0.36), control: at(out * 0.8, 0.02))
            p.addLine(to: at(out, 0.52))
            p.addQuadCurve(to: at(inner, 0.22), control: at(out * 0.78, 0.20))
            p.closeSubpath()
        }
        return p
    }
    private var tint: NSColor { .labelColor.withAlphaComponent(0.36) }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        blades.bounds = bounds
        blades.position = CGPoint(x: bounds.midX, y: bounds.midY)
        blades.path = shape(in: bounds)
        effectiveAppearance.performAsCurrentDrawingAppearance { blades.fillColor = tint.cgColor }
        CATransaction.commit()
        if blades.animation(forKey: "turn") == nil { turn() }
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsLayout = true }

    private func turn() {
        let from = (blades.presentation()?.value(forKeyPath: "transform.rotation.z") as? Double) ?? 0
        blades.removeAnimation(forKey: "turn")
        guard let pace, !Motion.reduced, window?.occlusionState.contains(.visible) == true else { return }
        let a = CABasicAnimation(keyPath: "transform.rotation.z")
        a.fromValue = from
        a.toValue = from + (mirrored ? -2 : 2) * Double.pi
        a.duration = Motion.fanTime(pace: Double(pace) / 8)
        a.repeatCount = .infinity
        a.preferredFrameRateRange = Motion.fanRate
        blades.add(a, forKey: "turn")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let watch { NotificationCenter.default.removeObserver(watch) }
        watch = window.map { w in
            NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: w, queue: .main) { [weak self] _ in self?.turn() }
        }
        turn()
    }

    /// Layers do not appear in a render made without a screen, so one draws them.
    override func draw(_ dirty: NSRect) {
        guard let c = NSGraphicsContext.current, !c.isDrawingToScreen else { return }
        c.cgContext.addPath(shape(in: bounds))
        c.cgContext.setFillColor(tint.cgColor)
        c.cgContext.fillPath()
    }
}
