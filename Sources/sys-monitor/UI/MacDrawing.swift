import AppKit
import SwiftUI

/// Where everything goes in the drawing of the open Mac, in a space 344 wide.
/// The drawing and the pointer both read it, so what is lit is what is under the pointer.
struct MacPlan {
    struct Area { var spot: SensorsView.Spot; var rect: CGRect }
    static let width: CGFloat = 344
    /// A Mac with a screen and a battery of its own. The others are drawn as a board in a case.
    let isLaptop: Bool
    let height: CGFloat
    let base: CGRect
    var areas: [Area] = []
    /// One square a sensor, for the parts that have many.
    var tiles: [SensorReading.Part: [CGRect]] = [:]
    var fans: [CGPoint] = []
    static let fanRadius: CGFloat = 34

    let lid = CGRect(x: 0, y: 0, width: 344, height: 64)
    let chip: CGRect, memory: [CGRect], storage: [CGRect]
    /// Left, middle, right: two cells each.
    var cells: [CGRect] = []
    var trackpad = CGRect.zero
    var pipe: CGFloat { base.minY + 21 }

    init(_ r: SensorReading) {
        isLaptop = r.heat[.battery] != nil
        let top: CGFloat = isLaptop ? 74 : 0
        base = CGRect(x: 1, y: top, width: 342, height: isLaptop ? 252 : 132)
        height = base.maxY + 1
        let y = { (v: CGFloat) in top + v }

        if r.fans.count == 1 { fans = [CGPoint(x: 53, y: y(56))] }
        if r.fans.count > 1 { fans = [CGPoint(x: 53, y: y(56)), CGPoint(x: 291, y: y(56))] }
        chip = CGRect(x: 95, y: y(30), width: 154, height: 68)
        memory = [0, 1].flatMap { i in [0, 1].map { j in CGRect(x: [99, 231][i], y: y(34 + CGFloat(j) * 31), width: 14, height: 28) } }
        storage = [CGRect(x: 97, y: y(102), width: 73, height: 24), CGRect(x: 174, y: y(102), width: 73, height: 24)]
        let die = CGRect(x: 117, y: y(33), width: 110, height: 59)
        let half = (die.width - 4) / 2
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
        let row = y(101), tall: CGFloat = 26
        let charger = CGRect(x: 12, y: row, width: 26, height: tall), power = CGRect(x: 42, y: row, width: 50, height: tall)
        let board = CGRect(x: 252, y: row, width: 50, height: tall), radio = CGRect(x: 306, y: row, width: 26, height: tall)
        let under = { (b: CGRect) in CGRect(x: b.minX + 2, y: b.minY + 12, width: b.width - 4, height: b.height - 14) }
        grid(.power, under(power), 8)
        grid(.board, under(board), 11)

        func add(_ p: SensorReading.Part, _ rect: CGRect) { if r.heat[p] != nil { areas.append(.init(spot: .part(p), rect: rect)) } }
        add(.cpu, cpu); add(.gpu, gpu); add(.fabric, fabric)
        add(.charger, charger); add(.power, power); add(.board, board); add(.wifi, radio)
        add(.ssd, storage[0].union(storage[1]))
        add(.airLeft, CGRect(x: 14, y: y(4), width: 104, height: 11)); add(.airRight, CGRect(x: 226, y: y(4), width: 104, height: 11))
        for f in fans { areas.append(.init(spot: .fans, rect: CGRect(x: f.x - 38, y: f.y - 36, width: 76, height: 78))) }
        if isLaptop {
            add(.display, lid)
            let b = y(133)
            cells = [CGRect(x: 25, y: b, width: 39, height: 108), CGRect(x: 67, y: b, width: 39, height: 108),
                     CGRect(x: 111, y: b, width: 59.5, height: 46), CGRect(x: 173.5, y: b, width: 59.5, height: 46),
                     CGRect(x: 238, y: b, width: 39, height: 108), CGRect(x: 280, y: b, width: 39, height: 108)]
            trackpad = CGRect(x: 112, y: y(184), width: 120, height: 62)
            add(.battery, cells[0].union(cells[1])); add(.battery, cells[2].union(cells[3])); add(.battery, cells[4].union(cells[5]))
            add(.shell, trackpad)
        }
    }

    /// As many squares as sensors, filling the box row by row.
    static func grid(_ n: Int, in box: CGRect, columns: Int) -> [CGRect] {
        let columns = min(columns, n), rows = (n + columns - 1) / columns, gap: CGFloat = 0.8
        let h = (box.height - gap * CGFloat(rows - 1)) / CGFloat(rows)
        return (0..<n).map { i in
            // A last row that is not full is stretched, so the part has no hole in it.
            let line = i / columns, across = line == rows - 1 ? n - line * columns : columns
            let w = (box.width - gap * CGFloat(across - 1)) / CGFloat(across)
            return CGRect(x: box.minX + CGFloat(i % columns) * (w + gap), y: box.minY + CGFloat(line) * (h + gap), width: w, height: h)
        }
    }

    /// The display's three rows of five.
    func pane(at p: CGPoint) -> Int? {
        guard lid.contains(p) else { return nil }
        return min(Int(p.y / lid.height * 3), 2) * 5 + min(Int(p.x / lid.width * 5), 4)
    }

    /// How close to go to see this piece well, and where to stand. Nothing for one that already fills the width.
    func camera(on focus: CGRect?) -> Camera {
        guard let f = focus else { return Camera() }
        let k = min(3.1, Self.width / (f.width + 26), height / (f.height + 26))
        guard k > 1.35 else { return Camera() }
        let w = Self.width / k, h = height / k
        return Camera(x: min(max(f.midX - w / 2, 0), Self.width - w), y: min(max(f.midY - h / 2, 0), height - h), zoom: k)
    }
    struct Camera: Equatable { var x: CGFloat = 0, y: CGFloat = 0, zoom: CGFloat = 1 }

    func area(at p: CGPoint) -> CGRect? { nearest(p)?.rect }
    /// The part under the pointer, or the one it only just missed.
    private func nearest(_ p: CGPoint) -> Area? {
        areas.first { $0.rect.contains(p) } ?? areas.filter { $0.rect.insetBy(dx: -5, dy: -5).contains(p) }.min { away($0.rect, p) < away($1.rect, p) }
    }
    private func away(_ r: CGRect, _ p: CGPoint) -> CGFloat { max(r.minX - p.x, p.x - r.maxX, 0) + max(r.minY - p.y, p.y - r.maxY, 0) }

    func spot(at p: CGPoint) -> (spot: SensorsView.Spot, tile: Int?)? {
        guard let a = nearest(p) else { return nil }
        guard case .part(let part) = a.spot else { return (a.spot, nil) }
        switch part {
        case .display: return (a.spot, pane(at: p))
        case .battery: return (a.spot, p.x < 109 ? 0 : p.x < 236 ? 1 : 2)
        case .ssd:     return (a.spot, p.x < 172 ? 0 : 1)
        case .shell:   return (a.spot, p.x < 172 ? 0 : 1)
        default:       return (a.spot, tiles[part]?.firstIndex { $0.insetBy(dx: -0.5, dy: -0.5).contains(p) })
        }
    }
}

/// The Mac with its lid open and its keyboard off, each sensor in the colour of
/// its own warmth. Drawn once a reading; only the fan blades move, and the
/// window server moves those.
struct MacDrawing: View, Animatable {
    /// What else is known about the parts, drawn on them: levels at any distance, words close up.
    struct Life: Equatable {
        var charge: Int?
        var memory: Double?, storage: Double?
        var storageSize = ""
        var disk = ["", ""], net = ["", ""]
        static let chip: String = {
            var size = 0
            sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
            var name = [CChar](repeating: 0, count: max(size, 1))
            sysctlbyname("machdep.cpu.brand_string", &name, &size, nil, 0)
            return String(cString: name)
        }()
    }
    let reading: SensorReading
    let plan: MacPlan
    let spot: SensorsView.Spot
    let tile: Int?
    let life: Life
    var camera: MacPlan.Camera
    var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get { .init(camera.zoom, .init(camera.x, camera.y)) }
        set { camera = .init(x: newValue.second.first, y: newValue.second.second, zoom: newValue.first) }
    }
    /// 0 from afar, 1 close enough to read the small print.
    private var near: Double { min(max((camera.zoom - 1.35) / 0.5, 0), 1) }
    private func stand(_ c: inout GraphicsContext, _ width: CGFloat) {
        c.scaleBy(x: width / MacPlan.width * camera.zoom, y: width / MacPlan.width * camera.zoom)
        c.translateBy(x: -camera.x, y: -camera.y)
    }
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Canvas { c, size in
            var c = c
            stand(&c, size.width)
            if plan.isLaptop { screen(c) }
            shell(c)
            if plan.isLaptop { battery(c); front(c) }
            board(c)
            pipes(c)
            vents(c)
            for (i, f) in plan.fans.enumerated() { fan(c, f, reading.fans[i]) }
            chip(c)
            row(c)
            if near > 0 { closeUp(c) }
            light(c)
        }
        .overlay {
            GeometryReader { geo in
                let u = geo.size.width / MacPlan.width * camera.zoom
                ForEach(Array(plan.fans.enumerated()), id: \.offset) { i, f in
                    FanBlades(share: reading.fans[i].share, isOn: reading.fans[i].rpm > 1, mirrored: i == 1)
                        .frame(width: 54 * u, height: 54 * u).position(x: (f.x - camera.x) * u, y: (f.y - camera.y) * u)
                }
            }
            .allowsHitTesting(false)
        }
        // The hubs' figures stand over the turning blades.
        .overlay {
            Canvas { c, size in
                stand(&c, size.width)
                for (i, f) in plan.fans.enumerated() {
                    let rpm = reading.fans[i].rpm
                    c.fill(Path(ellipseIn: CGRect(x: f.x - 15, y: f.y - 15, width: 30, height: 30)), with: .color(metal))
                    c.stroke(Path(ellipseIn: CGRect(x: f.x - 15, y: f.y - 15, width: 30, height: 30)), with: .color(ink(0.22)), lineWidth: 0.6)
                    say(c, rpm < 1 ? "Off" : "\(Int((rpm / 10).rounded()) * 10)", at: CGPoint(x: f.x, y: f.y - (rpm < 1 ? 0 : 3)), size: 9.5, weight: .bold)
                    if rpm >= 1 { say(c, "rpm", at: CGPoint(x: f.x, y: f.y + 6.5), size: 6.5, faint: true) }
                }
            }
            .allowsHitTesting(false)
        }
        .clipped()
    }

    // MARK: - Close up

    /// The figures there is no room for from afar.
    private func closeUp(_ c: GraphicsContext) {
        var c = c
        c.opacity = near
        for (p, tiles) in plan.tiles {
            guard let spots = reading.heat[p]?.spots else { continue }
            for (r, t) in zip(tiles, spots) where t > 0 && tiles[0].width * camera.zoom > 11 {
                let says = SensorsView.degrees(t).dropLast(), size = min(min(r.width, tiles[0].width) * (says.count > 2 ? 0.45 : 0.56), r.height * 0.72)
                let text = Text(says).font(.system(size: size, weight: .bold, design: .rounded).monospacedDigit())
                c.draw(text.foregroundColor(.black.opacity(0.78)), at: CGPoint(x: r.midX, y: r.midY))
            }
        }
        say(c, Life.chip, at: CGPoint(x: plan.chip.midX, y: plan.chip.maxY - 2.3), size: 3, faint: true)
        if let m = life.memory {
            for r in plan.memory {
                c.draw(Text("\(Int(m * 100))%").font(.system(size: 4.6, weight: .bold, design: .rounded)).foregroundColor(.white), at: CGPoint(x: r.midX, y: r.midY - 1))
                c.draw(Text("memory").font(.system(size: 2.7, weight: .medium, design: .rounded)).foregroundColor(.white.opacity(0.75)), at: CGPoint(x: r.midX, y: r.midY + 3.6))
            }
        }
        if reading.heat[.ssd] != nil {
            for (i, r) in plan.storage.enumerated() {
                say(c, (i == 0 ? "Read " : "Write ") + life.disk[i].trimmingCharacters(in: .whitespaces), at: CGPoint(x: r.minX + 6, y: r.minY + 5), size: 4, anchor: .leading)
                say(c, i == 0 ? life.storageSize : "", at: CGPoint(x: r.minX + 6, y: r.maxY - 5.6), size: 3.4, faint: true, anchor: .leading)
            }
        }
        for a in plan.areas {
            let r = a.rect
            switch a.spot {
            case .part(.wifi):
                say(c, "\u{2193}" + life.net[0].trimmingCharacters(in: .whitespaces), at: CGPoint(x: r.minX + 1.2, y: r.maxY - 2), size: 2.5, faint: true, anchor: .leading)
                say(c, "\u{2191}" + life.net[1].trimmingCharacters(in: .whitespaces), at: CGPoint(x: r.maxX - 1.2, y: r.maxY - 2), size: 2.5, faint: true, anchor: .trailing)
            case .part(.charger):
                say(c, reading.input.map { SensorsView.watts($0) + " in" } ?? "Unplugged", at: CGPoint(x: r.midX, y: r.maxY - 2), size: 3, faint: true)
            default: break
            }
        }
        if let b = reading.pack {
            for i in [0, 2] {
                let r = plan.cells[i * 2].union(plan.cells[i * 2 + 1])
                // Under the plate, one to a cell, so no word crosses the gap.
                for (k, (figure, word)) in [("\(b.cycles)", "cycles"), ("\(b.health)%", "health"), (String(format: "%.1f", b.volts), "volts")].enumerated() where k < 2 || i == 0 {
                    let cell = plan.cells[i * 2 + k % 2], y = r.midY + 24 + CGFloat(k / 2) * 18
                    say(c, figure, at: CGPoint(x: cell.midX, y: y), size: 7.5, weight: .bold)
                    say(c, word, at: CGPoint(x: cell.midX, y: y + 6.5), size: 4.4, faint: true)
                }
            }
        }
        for (i, f) in plan.fans.enumerated() {
            let fan = reading.fans[i], say = { (t: String, x: CGFloat, y: CGFloat, s: CGFloat) in self.say(c, t, at: CGPoint(x: f.x + x, y: f.y + y), size: s) }
            say("\(Int(fan.share * 100))%", 0, 31, 5)
            say("\(Int(fan.least))", -16, 33.4, 3.4)
            say("\(Int(fan.most))", 16, 33.4, 3.4)
        }
        if plan.isLaptop, plan.fans.count == 2 {
            for (y, name) in [(CGFloat(33.5), "MagSafe"), (52.5, "USB-C"), (66.5, "USB-C"), (80, "Audio")] { say(c, name, at: CGPoint(x: 10.3, y: plan.base.minY + y), size: 2.7, faint: true, anchor: .leading) }
            for (y, name) in [(CGFloat(32.5), "HDMI"), (50.5, "USB-C"), (71, "SD")] { say(c, name, at: CGPoint(x: 338.5, y: plan.base.minY + y), size: 2.7, faint: true, anchor: .trailing) }
        }
    }

    // MARK: - Paint

    private func ink(_ a: Double) -> Color { Color.primary.opacity(a) }
    private var metal: Color { scheme == .dark ? Color(white: 0.17) : Color(white: 0.90) }
    private var pcb: Color { scheme == .dark ? Color(red: 0.10, green: 0.17, blue: 0.17) : Color(red: 0.74, green: 0.81, blue: 0.80) }
    private func warm(_ p: SensorReading.Part, _ degrees: Double) -> Color { SensorsView.color(SensorsView.warmth(p, degrees)) }
    private func warm(_ p: SensorReading.Part) -> Color? { reading.heat[p].map { warm(p, $0.average) } }
    private func box(_ r: CGRect, _ radius: CGFloat) -> Path { Path(roundedRect: r, cornerRadius: radius, style: .continuous) }

    private func say(_ c: GraphicsContext, _ text: String, at p: CGPoint, size: CGFloat, weight: Font.Weight = .semibold, faint: Bool = false, anchor: UnitPoint = .center) {
        c.draw(Text(text).font(.system(size: size, weight: weight, design: .rounded).monospacedDigit()).foregroundColor(faint ? ink(0.62) : ink(0.95)), at: p, anchor: anchor)
    }
    private func degrees(_ p: SensorReading.Part) -> String { SensorsView.degrees(reading.heat[p]?.average) }

    // MARK: - The screen

    /// Seen past the hinge, so its far edge is the narrower one.
    private func screen(_ c: GraphicsContext) {
        let l = plan.lid
        func at(_ x: CGFloat, _ y: CGFloat, inset: CGFloat = 0) -> CGPoint {
            let lean = (1 - y) * 17 + inset
            return CGPoint(x: l.minX + lean + x * (l.width - lean * 2), y: l.minY + inset * 0.7 + y * (l.height - inset * 1.4))
        }
        func pane(_ x0: CGFloat, _ x1: CGFloat, _ y0: CGFloat, _ y1: CGFloat, _ inset: CGFloat) -> Path {
            Path { p in p.addLines([at(x0, y0, inset: inset), at(x1, y0, inset: inset), at(x1, y1, inset: inset), at(x0, y1, inset: inset)]); p.closeSubpath() }
        }
        c.fill(pane(0, 1, 0, 1, 0), with: .color(scheme == .dark ? Color(white: 0.09) : Color(white: 0.24)))
        c.stroke(pane(0, 1, 0, 1, 0), with: .color(ink(0.30)), style: .init(lineWidth: 1, lineJoin: .round))
        guard let h = reading.heat[.display] else { return }
        // The fifteen readings, blended from one to the next.
        // Laid on in one coat, so no seam shows where two pieces meet.
        let across = 72, down = 18, isGrid = h.spots.count == 15
        var coat = c
        coat.opacity = 0.62
        coat.drawLayer { coat in
        for j in 0..<down {
            for i in 0..<across {
                let fx = Double(i) + 0.5, fy = Double(j) + 0.5
                let gx = min(max(fx / Double(across) * 5 - 0.5, 0), 4), gy = min(max(fy / Double(down) * 3 - 0.5, 0), 2)
                let x0 = min(Int(gx), 3), y0 = min(Int(gy), 1), tx = gx - Double(x0), ty = gy - Double(y0)
                let v = { (x: Int, y: Int) in isGrid && h.spots[y * 5 + x] > 0 ? h.spots[y * 5 + x] : h.average }
                let t = (v(x0, y0) * (1 - tx) + v(x0 + 1, y0) * tx) * (1 - ty) + (v(x0, y0 + 1) * (1 - tx) + v(x0 + 1, y0 + 1) * tx) * ty
                let e: CGFloat = 0.002
                coat.fill(pane(CGFloat(i) / CGFloat(across) - e, CGFloat(i + 1) / CGFloat(across) + e, CGFloat(j) / CGFloat(down) - e, CGFloat(j + 1) / CGFloat(down) + e, 4), with: .color(warm(.display, t)))
            }
        }
        }
        if isGrid {
            for i in 1..<5 { c.stroke(Path { $0.move(to: at(CGFloat(i) / 5, 0, inset: 4)); $0.addLine(to: at(CGFloat(i) / 5, 1, inset: 4)) }, with: .color(.white.opacity(0.13)), lineWidth: 0.5) }
            for j in 1..<3 { c.stroke(Path { $0.move(to: at(0, CGFloat(j) / 3, inset: 4)); $0.addLine(to: at(1, CGFloat(j) / 3, inset: 4)) }, with: .color(.white.opacity(0.13)), lineWidth: 0.5) }
            for (i, t) in h.spots.enumerated() where t > 0 {
                let p = at((CGFloat(i % 5) + 0.5) / 5, (CGFloat(i / 5) + 0.5) / 3, inset: 4)
                c.draw(Text(SensorsView.degrees(t)).font(.system(size: 8.5, weight: .semibold, design: .rounded).monospacedDigit()).foregroundColor(.white.opacity(0.92)), at: p)
            }
        }
        // The camera's notch.
        c.fill(box(CGRect(x: 160, y: 2, width: 24, height: 5), 1.8), with: .color(Color(white: 0.05)))
        c.fill(Path(ellipseIn: CGRect(x: 170.8, y: 3.2, width: 2.4, height: 2.4)), with: .color(.green.opacity(0.35)))
    }

    // MARK: - The case

    private func shell(_ c: GraphicsContext) {
        let b = plan.base
        if plan.isLaptop {
            c.fill(box(CGRect(x: 30, y: 65, width: 284, height: 9), 3), with: .linearGradient(Gradient(colors: [ink(0.30), ink(0.08), ink(0.22)]), startPoint: CGPoint(x: 0, y: 65), endPoint: CGPoint(x: 0, y: 74)))
        }
        c.fill(box(b, 15), with: .color(ink(0.10)))
        c.stroke(box(b.insetBy(dx: 0.5, dy: 0.5), 14.5), with: .color(ink(0.34)), lineWidth: 1)
        c.fill(box(b.insetBy(dx: 5, dy: 3), 12), with: .color(metal.opacity(0.85)))
        c.stroke(box(b.insetBy(dx: 5, dy: 3), 12), with: .color(ink(0.10)), lineWidth: 0.6)
        if let s = reading.heat[.shell] {
            // The palm rests, from the sensors under them.
            for (i, x) in [CGFloat(60), 284].enumerated() where i < s.spots.count {
                let p = CGPoint(x: x, y: b.maxY - 4)
                c.drawLayer { l in
                    l.clip(to: box(b, 15))
                    l.fill(Path(CGRect(x: x - 80, y: b.maxY - 84, width: 160, height: 84)), with: .radialGradient(Gradient(colors: [warm(.shell, s.spots[i]).opacity(0.40), warm(.shell, s.spots[i]).opacity(0)]), center: p, startRadius: 0, endRadius: 78))
                }
            }
        }
        for p in [CGPoint(x: 14, y: b.minY + 20), .init(x: 330, y: b.minY + 20), .init(x: 95, y: b.minY + 100), .init(x: 249, y: b.minY + 100), .init(x: 15, y: b.maxY - 11), .init(x: 329, y: b.maxY - 11)] { screw(c, p) }
        // The sockets, on the Mac this drawing is of.
        guard plan.isLaptop, plan.fans.count == 2 else { return }
        let lit = (reading.input ?? 0) > 1
        for (y, h, on) in [(CGFloat(26), CGFloat(15), true), (48, 9, false), (62, 9, false), (78, 4, false)] { socket(c, CGRect(x: b.minX - 0.5, y: b.minY + y, width: 4.5, height: h), lit: on && lit) }
        for (y, h) in [(CGFloat(26), CGFloat(13)), (46, 9), (62, 18)] { socket(c, CGRect(x: b.maxX - 4, y: b.minY + y, width: 4.5, height: h), lit: false) }
    }

    private func socket(_ c: GraphicsContext, _ r: CGRect, lit: Bool) {
        if lit { c.fill(Path(ellipseIn: r.insetBy(dx: -7, dy: -7)), with: .radialGradient(Gradient(colors: [Color.green.opacity(0.55), Color.green.opacity(0)]), center: CGPoint(x: r.midX, y: r.midY), startRadius: 1, endRadius: 14)) }
        c.fill(box(r, 1.6), with: .color(lit ? .green : scheme == .dark ? Color(white: 0.04) : Color(white: 0.45)))
        c.stroke(box(r, 1.6), with: .color(ink(0.35)), lineWidth: 0.5)
    }

    private func screw(_ c: GraphicsContext, _ p: CGPoint) {
        c.fill(Path(ellipseIn: CGRect(x: p.x - 2.2, y: p.y - 2.2, width: 4.4, height: 4.4)), with: .color(ink(0.20)))
        c.stroke(Path { $0.move(to: CGPoint(x: p.x - 1.2, y: p.y - 1.2)); $0.addLine(to: CGPoint(x: p.x + 1.2, y: p.y + 1.2)); $0.move(to: CGPoint(x: p.x + 1.2, y: p.y - 1.2)); $0.addLine(to: CGPoint(x: p.x - 1.2, y: p.y + 1.2)) }, with: .color(ink(0.45)), lineWidth: 0.6)
    }

    // MARK: - Air

    private func vents(_ c: GraphicsContext) {
        for (i, part) in [SensorReading.Part.airLeft, .airRight].enumerated() {
            guard let tint = warm(part) else { continue }
            let x: CGFloat = i == 0 ? 16 : 228, y = plan.base.minY + 5
            for k in 0..<25 { c.fill(box(CGRect(x: x + CGFloat(k) * 4, y: y, width: 2.4, height: 9), 1), with: .linearGradient(Gradient(colors: [tint, tint.opacity(0.45)]), startPoint: CGPoint(x: 0, y: y), endPoint: CGPoint(x: 0, y: y + 9))) }
            // Air on its way out, longer the faster the fan.
            guard plan.isLaptop, i < reading.fans.count, reading.fans[i].rpm > 1 else { continue }
            // They stop at the display's lowest figures.
            let far = 9 + 11 * CGFloat(reading.fans[i].share)
            for k in 0..<9 {
                let sx = x + 6 + CGFloat(k) * 11, sway: CGFloat = k % 2 == 0 ? 3 : -3
                let p = Path { $0.move(to: CGPoint(x: sx, y: y)); $0.addCurve(to: CGPoint(x: sx + sway * 0.6, y: y - far), control1: CGPoint(x: sx + sway, y: y - far * 0.35), control2: CGPoint(x: sx - sway, y: y - far * 0.7)) }
                c.stroke(p, with: .linearGradient(Gradient(colors: [tint.opacity(0.85), tint.opacity(0)]), startPoint: CGPoint(x: 0, y: y), endPoint: CGPoint(x: 0, y: y - far)), style: .init(lineWidth: 1.3, lineCap: .round))
            }
        }
    }

    private func fan(_ c: GraphicsContext, _ p: CGPoint, _ f: SensorReading.Fan) {
        let r = MacPlan.fanRadius, tint = SensorsView.color(f.share)
        // The housing, open towards the vents.
        let house = Path { q in
            q.addArc(center: p, radius: r + 2, startAngle: .degrees(-28), endAngle: .degrees(208), clockwise: false)
            q.addLine(to: CGPoint(x: p.x - r + 1, y: plan.base.minY + 27)); q.addLine(to: CGPoint(x: p.x + r - 1, y: plan.base.minY + 27)); q.closeSubpath()
        }
        c.fill(house, with: .color(scheme == .dark ? Color(white: 0.11) : Color(white: 0.80)))
        c.stroke(house, with: .color(ink(0.26)), lineWidth: 0.8)
        c.fill(Path(ellipseIn: CGRect(x: p.x - 29, y: p.y - 29, width: 58, height: 58)), with: .color(scheme == .dark ? Color(white: 0.06) : Color(white: 0.70)))
        // How fast, of what it can do.
        let ring = { (from: Double, to: Double) in Path { $0.addArc(center: p, radius: 31, startAngle: .degrees(from), endAngle: .degrees(to), clockwise: false) } }
        c.stroke(ring(135, 405), with: .color(ink(0.14)), style: .init(lineWidth: 3, lineCap: .round))
        if f.rpm > 1 { c.stroke(ring(135, 135 + 270 * max(f.share, 0.02)), with: .color(tint), style: .init(lineWidth: 3, lineCap: .round)) }
    }

    /// Two copper pipes over the chip, in the warmth they carry from it to each vent.
    private func pipes(_ c: GraphicsContext) {
        guard !plan.fans.isEmpty else { return }
        let y = plan.pipe, end: CGFloat = plan.fans.count > 1 ? 326 : 246
        let hot = warm(.cpu) ?? .orange, copper = Color(red: 0.80, green: 0.50, blue: 0.32)
        for k in 0..<2 {
            let r = CGRect(x: 18, y: y - 4 + CGFloat(k) * 5, width: end - 18, height: 4)
            c.fill(box(r, 2), with: .color(copper.opacity(0.85)))
            c.fill(box(r, 2), with: .linearGradient(Gradient(colors: [(warm(.airLeft) ?? hot).opacity(0.55), hot.opacity(0.95), (warm(.airRight) ?? hot).opacity(0.55)]), startPoint: CGPoint(x: 18, y: 0), endPoint: CGPoint(x: 326, y: 0)))
            c.fill(box(CGRect(x: r.minX + 2, y: r.minY + 0.7, width: r.width - 4, height: 0.9), 0.4), with: .color(.white.opacity(0.35)))
        }
    }

    // MARK: - The board

    private func board(_ c: GraphicsContext) {
        let t = plan.base.minY
        let edge = Path { p in
            p.addLines([CGPoint(x: 91, y: t + 27), CGPoint(x: 253, y: t + 27), CGPoint(x: 253, y: t + 92), CGPoint(x: 262, y: t + 99), CGPoint(x: 334, y: t + 99), CGPoint(x: 334, y: t + 129),
                        CGPoint(x: 10, y: t + 129), CGPoint(x: 10, y: t + 99), CGPoint(x: 82, y: t + 99), CGPoint(x: 91, y: t + 92)]); p.closeSubpath()
        }
        c.fill(edge, with: .color(pcb))
        c.stroke(edge, with: .color(ink(0.22)), style: .init(lineWidth: 0.7, lineJoin: .round))
        // The path the power takes, brighter the more of it there is.
        let flow = min((reading.draw ?? 0) / 90, 1)
        let track = Path { p in
            p.move(to: CGPoint(x: 5, y: t + 33)); p.addLine(to: CGPoint(x: 9, y: t + 33)); p.addLine(to: CGPoint(x: 9, y: t + 114)); p.addLine(to: CGPoint(x: 42, y: t + 114))
            p.move(to: CGPoint(x: 67, y: t + 101)); p.addLine(to: CGPoint(x: 67, y: t + 97)); p.addLine(to: CGPoint(x: 95, y: t + 97))
        }
        if (reading.input ?? 0) > 1 { c.stroke(track, with: .color(DesignTokens.powerTint.opacity(0.30 + 0.6 * flow)), style: .init(lineWidth: 1.2, lineJoin: .round)) }
        // Small parts between the big ones, the same ones every time.
        var seed: UInt64 = 7
        func roll(_ n: CGFloat) -> CGFloat { seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; return CGFloat(seed >> 40) / CGFloat(1 << 24) * n }
        for i in 0..<120 {
            let p = i % 3 == 0 ? CGPoint(x: 92 + roll(158), y: t + 98 + roll(3)) : CGPoint(x: 12 + roll(318), y: t + 100 + roll(27))
            let long = i % 2 == 0
            c.fill(Path(CGRect(x: p.x, y: p.y, width: long ? 2.4 : 1.2, height: long ? 1.2 : 2.2)), with: .color(i % 5 == 0 ? Color(red: 0.82, green: 0.66, blue: 0.36).opacity(0.55) : ink(0.17)))
        }
    }

    private func squares(_ c: GraphicsContext, _ p: SensorReading.Part) {
        guard let h = reading.heat[p], let tiles = plan.tiles[p] else { return }
        for (r, t) in zip(tiles, h.spots) { c.fill(box(r, 1), with: .color(t > 0 ? warm(p, t) : ink(0.10))) }
        // A ring round the warmest one, on the part being looked at.
        if spot == .part(p), h.count > 4, let i = h.spots.firstIndex(of: h.hottest) { c.stroke(box(tiles[i].insetBy(dx: -0.4, dy: -0.4), 1.2), with: .color(.white), lineWidth: 1) }
    }

    private func chip(_ c: GraphicsContext) {
        let k = plan.chip
        c.drawLayer { l in
            l.addFilter(.shadow(color: (warm(.cpu) ?? .black).opacity(0.60), radius: 7))
            l.fill(box(k, 5), with: .color(scheme == .dark ? Color(white: 0.13) : Color(white: 0.86)))
        }
        c.stroke(box(k, 5), with: .color(ink(0.32)), lineWidth: 0.8)
        for m in plan.memory {
            c.fill(box(m, 1.8), with: .color(scheme == .dark ? Color(white: 0.05) : Color(white: 0.36)))
            c.stroke(box(m, 1.8), with: .color(ink(0.25)), lineWidth: 0.5)
            if let level = life.memory {
                c.drawLayer { l in
                    l.clip(to: box(m, 1.8))
                    l.fill(Path(CGRect(x: m.minX, y: m.maxY - m.height * level, width: m.width, height: m.height * level)), with: .color(DesignTokens.memTint.opacity(0.50)))
                }
            }
            for i in 0..<3 { c.fill(Path(CGRect(x: m.minX + 3, y: m.minY + 6 + CGFloat(i) * 6, width: m.width - 6, height: 0.8)), with: .color(.white.opacity(0.22))) }
        }
        for p in [SensorReading.Part.cpu, .gpu, .fabric] { squares(c, p) }
        for (p, name) in [(SensorReading.Part.cpu, "CPU"), (.gpu, "GPU")] {
            guard let a = plan.areas.first(where: { $0.spot == .part(p) })?.rect else { continue }
            say(c, name, at: CGPoint(x: a.minX, y: a.minY + 6.5), size: 8.5, faint: true, anchor: .leading)
            say(c, degrees(p), at: CGPoint(x: a.maxX, y: a.minY + 6), size: 13, weight: .bold, anchor: .trailing)
        }
    }

    private func row(_ c: GraphicsContext) {
        func part(_ r: CGRect, _ tint: Color?, _ strength: Double = 0.30) {
            c.fill(box(r, 3), with: .color(scheme == .dark ? Color(white: 0.09) : Color(white: 0.88)))
            if let tint { c.fill(box(r, 3), with: .color(tint.opacity(strength))) }
            c.stroke(box(r, 3), with: .color(tint?.opacity(0.7) ?? ink(0.25)), lineWidth: 0.6)
        }
        for a in plan.areas {
            guard case .part(let p) = a.spot else { continue }
            let r = a.rect
            switch p {
            case .power, .board:
                part(r, nil)
                squares(c, p)
                say(c, p == .power ? "Power" : "Board", at: CGPoint(x: r.minX + 3, y: r.minY + 6.5), size: 7.5, faint: true, anchor: .leading)
                say(c, degrees(p), at: CGPoint(x: r.maxX - 2, y: r.minY + 6.5), size: 9, weight: .bold, anchor: .trailing)
            case .charger, .wifi:
                part(r, warm(p), 0.5)
                c.draw(Text(Image(systemName: p == .charger ? "bolt.fill" : "wifi")).font(.system(size: 8, weight: .semibold)).foregroundColor(ink(0.7)), at: CGPoint(x: r.midX, y: r.minY + 8))
                say(c, degrees(p), at: CGPoint(x: r.midX, y: r.maxY - 7), size: 9.5, weight: .bold)
            default: break
            }
        }
        guard let h = reading.heat[.ssd] else { return }
        for (i, r) in plan.storage.enumerated() {
            let t = i < h.spots.count && h.spots[i] > 0 ? h.spots[i] : h.average
            part(r, warm(.ssd, t), 0.42)
            for k in 0..<7 { for y in [r.minY - 1, r.maxY - 0.4] { c.fill(Path(CGRect(x: r.minX + 5 + CGFloat(k) * 10, y: y, width: 3, height: 1.4)), with: .color(Color(red: 0.82, green: 0.66, blue: 0.36).opacity(0.7))) } }
            if let used = life.storage {
                // One bar over both: what is taken of the whole.
                let part = min(max(used * 2 - Double(i), 0), 1), track = CGRect(x: r.minX + 4, y: r.maxY - 3.2, width: r.width - 8, height: 1.6)
                c.fill(box(track, 0.8), with: .color(ink(0.18)))
                c.fill(box(CGRect(x: track.minX, y: track.minY, width: track.width * part, height: track.height), 0.8), with: .color(ink(0.62)))
            }
            say(c, "SSD", at: CGPoint(x: r.minX + 6, y: r.midY), size: 8, faint: true, anchor: .leading)
            say(c, SensorsView.degrees(t), at: CGPoint(x: r.maxX - 6, y: r.midY), size: 10.5, weight: .bold, anchor: .trailing)
        }
    }

    // MARK: - The front half

    private func battery(_ c: GraphicsContext) {
        guard let h = reading.heat[.battery] else { return }
        let full = CGFloat(life.charge ?? 100) / 100
        for (i, r) in plan.cells.enumerated() {
            let t = i / 2 < h.spots.count && h.spots[i / 2] > 0 ? h.spots[i / 2] : h.average, tint = warm(.battery, t)
            c.fill(box(r, 4), with: .color(scheme == .dark ? Color(white: 0.08) : Color(white: 0.82)))
            c.drawLayer { l in
                l.clip(to: box(r, 4))
                let level = CGRect(x: r.minX, y: r.maxY - r.height * full, width: r.width, height: r.height * full)
                l.fill(Path(level), with: .linearGradient(Gradient(colors: [tint.opacity(0.62), tint.opacity(0.30)]), startPoint: CGPoint(x: 0, y: level.minY), endPoint: CGPoint(x: 0, y: level.maxY)))
                if full < 0.99 { l.fill(Path(CGRect(x: r.minX, y: level.minY, width: r.width, height: 1)), with: .color(tint)) }
                // The foil's sheen.
                l.fill(Path { $0.addLines([CGPoint(x: r.minX, y: r.minY + 16), CGPoint(x: r.minX + 16, y: r.minY), CGPoint(x: r.minX + 25, y: r.minY), CGPoint(x: r.minX, y: r.minY + 25)]) }, with: .color(.white.opacity(0.07)))
            }
            c.stroke(box(r, 4), with: .color(tint.opacity(0.75)), lineWidth: 0.7)
        }
        for i in 0..<3 {
            let r = plan.cells[i * 2].union(plan.cells[i * 2 + 1])
            // A pull tab, and the ribbon that joins the pair.
            c.fill(box(CGRect(x: r.midX - 5, y: r.minY - 2.5, width: 10, height: 5), 1.5), with: .color(Color(red: 0.82, green: 0.66, blue: 0.36).opacity(0.75)))
            let t = i < h.spots.count && h.spots[i] > 0 ? h.spots[i] : h.average, y = i == 1 && life.charge != nil ? r.midY - 5 : r.midY
            // The board that joins the pair, which carries the figure.
            let two = i == 1 && life.charge != nil, wide: CGFloat = two ? 62 : 38, tall: CGFloat = two ? 30 : 20
            let plate = CGRect(x: r.midX - wide / 2, y: r.midY - tall / 2, width: wide, height: tall)
            c.fill(box(plate, 4), with: .color(scheme == .dark ? Color(white: 0.12) : Color(white: 0.93)))
            c.stroke(box(plate, 4), with: .color(warm(.battery, t).opacity(0.8)), lineWidth: 0.6)
            say(c, SensorsView.degrees(t), at: CGPoint(x: r.midX, y: y), size: 13, weight: .bold)
            if i == 1, let charge = life.charge { say(c, "\(charge)% charged", at: CGPoint(x: r.midX, y: y + 12), size: 7.5, faint: true) }
        }
    }

    private func front(_ c: GraphicsContext) {
        // Speaker grilles down both sides.
        let b = plan.base
        for x in [CGFloat(10.5), 323.5] {
            for i in 0..<30 { for k in 0..<3 { c.fill(Path(ellipseIn: CGRect(x: x + CGFloat(k) * 3.4, y: b.minY + 135 + CGFloat(i) * 3.4, width: 1.5, height: 1.5)), with: .color(ink(0.30))) } }
        }
        let t = plan.trackpad
        c.fill(box(t, 5), with: .color(scheme == .dark ? Color(white: 0.20) : Color(white: 0.94)))
        if let s = reading.heat[.shell] {
            let ends = [s.spots.first ?? s.average, s.spots.last ?? s.average].map { warm(.shell, $0).opacity(0.38) }
            c.fill(box(t, 5), with: .linearGradient(Gradient(colors: ends), startPoint: CGPoint(x: t.minX, y: 0), endPoint: CGPoint(x: t.maxX, y: 0)))
            say(c, "Case", at: CGPoint(x: t.midX, y: t.midY - 9), size: 8, faint: true)
            for (i, x) in [t.midX - 26, t.midX + 26].enumerated() where i < s.spots.count { say(c, SensorsView.degrees(s.spots[i]), at: CGPoint(x: x, y: t.midY + 4), size: 11, weight: .bold) }
        }
        c.stroke(box(t, 5), with: .color(ink(0.28)), lineWidth: 0.7)
    }

    // MARK: - What is pointed at

    private func light(_ c: GraphicsContext) {
        for a in plan.areas where a.spot == spot {
            let thin = 1 / camera.zoom
            let round: CGFloat = { if case .part(.display) = a.spot { return 3 }; return a.spot == .fans ? 14 : 4 }()
            c.stroke(box(a.rect.insetBy(dx: -1.5, dy: -1.5), round), with: .color(ink(0.95)), lineWidth: 1.3 * thin)
        }
        if case .part(let p) = spot, let tile, let r = plan.tiles[p].flatMap({ $0.indices.contains(tile) ? $0[tile] : nil }) {
            c.stroke(box(r.insetBy(dx: -1.2, dy: -1.2), 2), with: .color(ink(1)), lineWidth: 1.6)
        }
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
        let p = CGMutablePath(), c = CGPoint(x: r.midX, y: r.midY), out = r.width / 2, inner = out * 0.55, n = 17
        for i in 0..<n {
            let a = Double(i) / Double(n) * 2 * .pi, way = mirrored ? -1.0 : 1.0
            let at = { (radius: CGFloat, turn: Double) in CGPoint(x: c.x + radius * cos(a + turn * way), y: c.y + radius * sin(a + turn * way)) }
            p.move(to: at(inner, 0))
            p.addQuadCurve(to: at(out, 0.30), control: at(out * 0.8, 0.02))
            p.addLine(to: at(out, 0.42))
            p.addQuadCurve(to: at(inner, 0.17), control: at(out * 0.78, 0.17))
            p.closeSubpath()
        }
        return p
    }
    private var tint: NSColor { .labelColor.withAlphaComponent(0.42) }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        blades.frame = bounds
        blades.path = shape(in: bounds)
        effectiveAppearance.performAsCurrentDrawingAppearance { blades.fillColor = tint.cgColor }
        CATransaction.commit()
        turn()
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
