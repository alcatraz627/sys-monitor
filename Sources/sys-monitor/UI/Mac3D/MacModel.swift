import Foundation
import simd

/// The Mac as it is drawn: every part, where it is, and what it shows of a reading.
///
/// Sizes are those of a 14-inch MacBook Pro, in millimetres. The case, the ports'
/// sides and the number of each kind of core are known. How the parts lie inside,
/// and how large the chip is, is drawn to be read: it is an illustration, and the
/// chip is larger than life. No sensor is said to be on a certain core or cell,
/// so the sensors of a chip stand in a row of their own along its edge.
///
/// Places are given as in the spec: from the back left corner, x to the right,
/// y towards the person, z up.
struct MacModel {
    /// Something that can be pointed at: where it is, and whether it is on the lid.
    struct Thing {
        var spot: SensorSpot, place: Int?
        var middle: SIMD3<Float>, size: SIMD3<Float>
        var isOnLid = false
        /// The display has a sensor for each of its fifteen places.
        var hasGrid = false
        /// The piece of it that is worth seeing, when something else takes up its middle. A line to it ends there.
        var face: (middle: SIMD3<Float>, size: SIMD3<Float>)?
    }
    static let width: Float = 312.6, depth: Float = 221.2, base: Float = 11.5
    private(set) var shapes = MacShapes()
    private(set) var things: [Thing] = []
    let isLaptop: Bool
    /// How far the lid was open then, in degrees.
    let lid: Double?
    /// Something is moving along a wire, or a radio is on.
    var flows: Bool { shapes.tubes.contains { $0.b.w > 0.02 } || shapes.light.contains { $0.size.w == 4 && $0.more.z > 0 } }

    typealias RGB = SIMD3<Float>
    private let isDark: Bool

    /// The number a part has for the graphics chip. A core and a sensor are places of their part.
    static func number(_ s: SensorSpot) -> (part: Float, place: Float) {
        switch s {
        case .part(let p):   return (Float(SensorReading.Part.allCases.firstIndex(of: p)! + 1), -1)
        case .core(let i):   return (1, Float(1_000 + i))
        case .fan(let i):    return (Float(20 + i), -1)
        case .power:         return (0, -1)
        case .memory:        return (30, -1)
        case .neural:        return (31, -1)
        case .media:         return (32, -1)
        case .displayEngine: return (33, -1)
        case .thunderbolt:   return (34, -1)
        case .cooling:       return (35, -1)
        case .bluetooth:     return (36, -1)
        case .headphones:    return (37, -1)
        case .light:         return (38, -1)
        case .lid:           return (39, -1)
        case .socket(let k): return (Float(40 + MacLinks.Socket.allCases.firstIndex(of: k)!), -1)
        }
    }

    // MARK: Colour

    static func heat(_ t: Double, dark: Bool) -> RGB {
        let s: [RGB] = dark ? [[0.30, 0.58, 0.98], [0.13, 0.76, 0.76], [1.00, 0.78, 0.26], [1.00, 0.52, 0.16], [1.00, 0.25, 0.25]]
                            : [[0.16, 0.42, 0.78], [0.03, 0.52, 0.54], [0.78, 0.56, 0.06], [0.82, 0.36, 0.06], [0.80, 0.16, 0.16]]
        let x = Float(min(max(t, 0), 1)) * 4, i = min(Int(x), 3)
        return s[i] + (s[i + 1] - s[i]) * (x - Float(i))
    }
    private func pick(_ dark: RGB, _ light: RGB) -> RGB { isDark ? dark : light }
    private var asleep: RGB { pick([0.30, 0.34, 0.40], [0.66, 0.69, 0.74]) }
    private func warm(_ p: SensorReading.Part, _ v: Double?) -> RGB { v.map { Self.heat(SensorsView.warmth(p, $0), dark: isDark) } ?? asleep }

    // MARK: Building

    private static func place(_ x: Float, _ y: Float, _ z: Float) -> RGB { [x - width / 2, z, y - depth / 2] }

    private enum Layer { case solid, small, light, glass, lid }
    /// A slab from its back left bottom corner and its width, depth and height.
    @discardableResult
    private mutating func slab(_ layer: Layer, _ x: Float, _ y: Float, _ z: Float, _ w: Float, _ d: Float, _ h: Float, _ c: RGB, _ a: Float = 1, r: Float = 0.6, kind: Float = 0,
                               value: Float = 0, glow: Float = 0, turn: Float = 0, edge: Float = 0.5, spot: SensorSpot? = nil, tile: Int? = nil, fades: Bool = false, isPicked: Bool = true) -> RGB {
        let onLid = layer == .lid
        // On the lid y is up from the hinge and z out of the display.
        let m: RGB = onLid ? [x + w / 2 - Self.width / 2, z + h / 2, -(y + d / 2)] : Self.place(x + w / 2, y + d / 2, z + h / 2)
        let n = spot.map(Self.number) ?? (part: 0, place: -1)
        let s = MacSlab(at: SIMD4(m, r), size: [w, h, d, kind], color: SIMD4(c, a), more: [value, glow, turn, edge], tag: [n.part, tile.map(Float.init) ?? n.place, onLid ? 1 : 0, fades ? 1 : 0])
        switch layer {
        case .solid: shapes.solid.append(s)
        case .small: shapes.small.append(s)
        case .light: shapes.light.append(s)
        case .glass: shapes.glass.append(s)
        case .lid:   shapes.lid.append(s)
        }
        if let spot, isPicked { things.append(.init(spot: spot, place: tile, middle: m, size: [w, h, d], isOnLid: onLid)) }
        return m
    }
    /// A tube through four places. `live` is how brightly it beats, 0 for not at all, and `back` sends the beats the other way.
    private mutating func tube(_ p: [RGB], _ r: Float, _ c: RGB, _ a: Float = 1, live: Double = 0, gap: Float = 22, back: Bool = false, fades: Bool = false, spot: SensorSpot? = nil) {
        let q = p.map { Self.place($0.x, $0.y, $0.z) }, n = spot.map { Self.number($0).part } ?? 0
        shapes.tubes.append(.init(a: SIMD4(q[0], r), b: SIMD4(q[1], Float(min(max(live, 0), 1))), c: SIMD4(q[2], Float(shapes.tubes.count % 7) * 0.37), d: SIMD4(q[3], gap),
                                  color: SIMD4(c, a), tag: [n, back ? -1 : 1, fades ? 1 : 0, 0]))
    }
    /// Wires side by side, all by the same road.
    private mutating func bus(_ n: Int, _ step: RGB, _ p: [RGB], _ c: RGB, live: Double = 0, back: Bool = false, r: Float = 0.24, spot: SensorSpot? = nil) {
        for i in 0..<n { let k = step * Float(i); tube(p.map { $0 + k }, r, c, isDark ? 0.85 : 0.9, live: live, back: back, spot: spot) }
    }
    /// Sensors in the order the Mac lists them, in rows.
    private mutating func beads(_ p: SensorReading.Part, _ r: SensorReading, _ x: Float, _ y: Float, _ z: Float, _ w: Float, _ d: Float, columns: Int, high: Float = 0.7) {
        guard let all = r.heat[p]?.spots, !all.isEmpty else { return }
        let columns = min(columns, all.count), rows = (all.count + columns - 1) / columns, u = w / Float(columns), v = d / Float(rows)
        let hottest = all.max() ?? 0
        for (i, t) in all.enumerated() {
            let isHottest = t > 0 && t == hottest && all.count > 3
            slab(.small, x + Float(i % columns) * u + 0.25, y + Float(i / columns) * v + 0.25, z, u - 0.5, v - 0.5, isHottest ? high * 2.2 : high, warm(p, t > 0 ? t : nil), t > 0 ? 1 : 0.5,
                 r: min(u, v) * 0.18, kind: 8, value: isHottest ? 2 : t > 0 ? 1 : t < 0 || r.isKept || r.isUnread ? -1 : 0, glow: t > 0 ? (isHottest ? 0.9 : 0.4) : 0, edge: isHottest ? 0.8 : 0.12, spot: .part(p), tile: i)
        }
    }
    /// Light on the board round something warm.
    private mutating func halo(_ x: Float, _ y: Float, _ z: Float, _ w: Float, _ d: Float, _ c: RGB, _ a: Double) {
        guard a > 0.02 else { return }
        slab(.light, x, y, z, w, d, 0.05, c, Float(min(a, 1)) * (isDark ? 0.55 : 0.34), r: min(w, d) / 2, kind: 3, edge: 0)
    }

    init(_ r: SensorReading, isDark: Bool) {
        self.isDark = isDark
        (isLaptop, lid) = (r.isLaptop, r.levels.links.lid)
        board(r)
        chip(r)
        row(r)
        cooling(r)
        if isLaptop { battery(r); lid(r); ports(r.levels.links, input: r.input); radios(r) }
        shell()
    }

    /// The model of a reading, kept until the reading is another: the page asks for it more often than it changes.
    @MainActor static func of(_ r: SensorReading, isDark: Bool) -> MacModel {
        if let k = kept, k.isDark == isDark, k.reading == r { return k.model }
        let m = MacModel(r, isDark: isDark)
        kept = (r, isDark, m)
        return m
    }
    @MainActor private static var kept: (reading: SensorReading, isDark: Bool, model: MacModel)?
    @MainActor static func forget() { kept = nil }

    // MARK: The parts

    private mutating func board(_ r: SensorReading) {
        let green = pick([0.05, 0.17, 0.17], [0.66, 0.82, 0.79])
        slab(.solid, 17.5, 12, 1.4, 277.6, 96, 1.2, green, 0.92, r: 4, edge: 0.35)
        // Small parts nobody would miss, so that the board is not a bare sheet.
        let part = pick([0.13, 0.28, 0.28], [0.50, 0.68, 0.66]), tin = pick([0.42, 0.50, 0.54], [0.52, 0.60, 0.64])
        for i in 0..<18 { slab(.small, 88 + Float(i) * 7.6, 84.2, 2.6, i % 3 == 0 ? 4.2 : 2.2, 1.1, 0.9, i % 3 == 0 ? part : tin, r: 0.2, edge: 0.1) }
        for i in 0..<10 { for x: Float in [84, 226.8] { slab(.small, x, 20 + Float(i) * 6, 2.6, 1.6, i % 4 == 0 ? 3.4 : 1.8, 0.9, i % 4 == 0 ? tin : part, r: 0.2, edge: 0.1) } }
    }

    private mutating func chip(_ r: SensorReading) {
        let l = r.levels, x0: Float = 86, y0: Float = 15
        let base = pick([0.09, 0.10, 0.14], [0.80, 0.83, 0.88]), die = pick([0.15, 0.16, 0.23], [0.70, 0.73, 0.81]), gold = pick([0.86, 0.66, 0.30], [0.62, 0.43, 0.10])
        slab(.solid, x0, y0, 2.6, 140.6, 69, 1.4, base, r: 2.5, edge: 0.6)
        for i in 0..<24 { for y: Float in [0.8, 67] { slab(.small, x0 + 3 + Float(i) * 5.7, y0 + y, 4, 3.2, 1.2, 0.2, gold, r: 0.2, edge: 0) } }
        let cpu = r.heat[.cpu]?.average, gpu = r.heat[.gpu]?.average
        if r.heat[.cpu] != nil || !l.cores.isEmpty { slab(.solid, x0 + 18, y0 + 4, 4, 50, 60, 1.4, die, r: 1, edge: 0.6, spot: .part(.cpu)); things[things.count - 1].face = (Self.place(x0 + 43, y0 + 22, 7), [46, 3, 33]) }
        slab(.solid, x0 + 72, y0 + 4, 4, 50, 60, 1.4, die, r: 1, edge: 0.6, spot: .part(.gpu))
        things[things.count - 1].face = (Self.place(x0 + 97, y0 + 21, 7), [46, 3, 30])
        halo(x0 - 6, y0 - 10, 5.6, 98, 88, warm(.cpu, cpu), cpu.map { SensorsView.warmth(.cpu, $0) } ?? 0)
        halo(x0 + 48, y0 - 10, 5.6, 98, 88, warm(.gpu, gpu), gpu.map { SensorsView.warmth(.gpu, $0) } ?? 0)

        // Each core stands as tall as it is busy.
        let top: Float = 5.4
        func core(_ i: Int, _ x: Float, _ y: Float, _ w: Float, _ d: Float, _ c: RGB) {
            let use = l.cores.indices.contains(i) ? l.cores[i] : nil, u = Float(use ?? 0)
            slab(.solid, x0 + x, y0 + y, top, w, d, 0.6 + u * 6, use == nil ? asleep : c * (0.42 + 0.58 * u), r: 0.7, kind: 6, value: u, glow: u * 0.9, turn: w / 3, edge: 0.45, spot: .core(i), isPicked: true)
            shapes.solid[shapes.solid.count - 1].tag = [1, Float(1_000 + i), 0, 0]
        }
        let kinds = CoreCluster.all, fast = pick([1.00, 0.76, 0.26], [0.74, 0.50, 0.04]), even = pick([1.00, 0.50, 0.30], [0.76, 0.28, 0.12])
        let known = CoreCluster.fits(l.cores) ? kinds : [CoreCluster(name: "", cores: Array(l.cores.indices))]
        if known.count == 3, known[0].cores.count <= 6 {
            for (n, i) in known[0].cores.enumerated() { core(i, 20 + Float(n) * 7.72, 6, 7.1, 13, fast) }
            for (k, group) in known.dropFirst().enumerated() { for (n, i) in group.cores.enumerated() { core(i, 20 + Float(k) * 23.6 + Float(n % 3) * 7.5, 21 + Float(n / 3) * 8.8, 6.9, 8.2, even) } }
        } else {
            // Any other chip: the cores in rows, the fast ones first.
            let all = known.flatMap { g in g.cores.map { ($0, g.name == known.first?.name) } }, columns = max(min(all.count, 6), 1), rows = max((all.count + columns - 1) / columns, 1)
            let w = 46 / Float(columns), d = 32 / Float(rows)
            for (n, c) in all.enumerated() { core(c.0, 20 + Float(n % columns) * w, 6 + Float(n / columns) * d, w - 0.7, d - 0.7, c.1 ? fast : even) }
        }
        let violet = pick([0.62, 0.46, 1.00], [0.38, 0.22, 0.76]), blue = pick([0.34, 0.62, 1.00], [0.10, 0.36, 0.76]), n = l.neural.map { min($0 / 4, 1) } ?? 0
        for i in 0..<16 { slab(.small, x0 + 20 + Float(i % 8) * 3.5, y0 + 40 + Float(i / 8) * 6.1, top, 3.1, 5.6, 0.7 + Float(n) * 3, violet * Float(0.45 + 0.55 * n), r: 0.5, glow: Float(n), edge: 0.35, spot: .neural, isPicked: false) }
        things.append(.init(spot: .neural, place: nil, middle: Self.place(x0 + 34, y0 + 46, top + 0.5), size: [28, 1.4, 12]))
        for i in 0..<4 { slab(.solid, x0 + 50 + Float(i % 2) * 8.2, y0 + 40 + Float(i / 2) * 6.1, top, 7.6, 5.6, 0.7, blue * 0.62, r: 1.6, glow: 0.1, edge: 0.45, spot: .thunderbolt, isPicked: false) }
        things.append(.init(spot: .thunderbolt, place: nil, middle: Self.place(x0 + 58, y0 + 46, top + 0.5), size: [16, 1.4, 12]))
        beads(.cpu, r, x0 + 20, y0 + 53.6, top, 46, 9.2, columns: 21)

        // The graphics cores have one figure between them, so they rise together.
        let g = l.graphics?.whole, gu = Float(g ?? 0), cyan = pick([0.20, 0.86, 0.72], [0.03, 0.50, 0.42])
        for i in 0..<20 {
            let x = x0 + 74 + Float(i % 5) * 9.25, y = y0 + 6 + Float(i / 5) * 7.6
            slab(.solid, x, y, top, 8.7, 7, 0.6 + gu * 4, g == nil ? asleep : cyan * (0.40 + 0.60 * gu), r: 0.7, kind: 7, value: gu, glow: gu * 0.8, turn: 2.2, edge: 0.4, spot: .part(.gpu), isPicked: false)
            slab(.small, x + 5.4, y + 1, top + 0.6 + gu * 4, 2.3, 2.3, 0.35, violet * 0.8, r: 0.3, glow: 0.2, edge: 0.3, spot: .part(.gpu), isPicked: false)
        }
        let teal = pick([0.16, 0.80, 0.80], [0.02, 0.48, 0.50]), pink = pick([1.00, 0.44, 0.66], [0.74, 0.16, 0.40]), plum = pick([0.86, 0.46, 0.96], [0.54, 0.16, 0.66])
        for i in 0..<4 { slab(.solid, x0 + 74 + Float(i) * 11.6, y0 + 37.4, top, 11, 5, 0.7, teal * 0.55, r: 0.4, kind: 5, turn: 0.9, edge: 0.4, spot: .memory, isPicked: false) }
        slab(.solid, x0 + 74, y0 + 43.8, top, 22.5, 8, 0.7, pink * 0.6, r: 0.6, kind: 5, turn: 3.7, edge: 0.45, spot: .displayEngine)
        slab(.solid, x0 + 97.5, y0 + 43.8, top, 22.5, 8, 0.7, plum * 0.6, r: 0.6, kind: 5, turn: 1.6, edge: 0.45, spot: .media)
        beads(.gpu, r, x0 + 74, y0 + 53.6, top, 46, 9.2, columns: 21)

        // Between the two halves: the wires that join them, and the sensors of the rest of the chip.
        let busy = max(l.cores.isEmpty ? 0 : l.cores.reduce(0, +) / Double(l.cores.count), g ?? 0)
        for i in 0..<9 { let y = y0 + 9 + Float(i) * 4.9; tube([[x0 + 66.5, y, 5.9], [x0 + 69, y, 7.4], [x0 + 71, y, 7.4], [x0 + 73.5, y, 5.9]], 0.32, gold, live: busy, gap: 9, back: i % 2 == 1, spot: .part(.fabric)) }
        beads(.fabric, r, x0 + 68.4, y0 + 52, 4.2, 3.2, 12, columns: 2)
        things.append(.init(spot: .part(.fabric), place: nil, middle: Self.place(x0 + 70, y0 + 29, 6), size: [3.4, 3, 44]))

        // Memory: twelve rows to a chip, as many lit as are in use, in the colours of who holds them.
        let ends: [Double] = l.pools.map { p in [p.wired, p.wired + p.app, p.wired + p.app + p.squeezed].map { $0 / p.all } } ?? [0, l.memory ?? 0]
        let bare = pick([0.16, 0.24, 0.27], [0.58, 0.70, 0.72])
        let who = [pick([0.36, 0.58, 1.00], [0.12, 0.34, 0.76]), teal, violet]
        let banks: [(Float, Float)] = [(1.5, 5), (1.5, 35), (124.1, 5), (124.1, 35)]
        for (k, spot) in banks.enumerated() {
            slab(.solid, x0 + spot.0, y0 + spot.1, 4, 15, 28, 1.6, pick([0.07, 0.15, 0.18], [0.70, 0.84, 0.86]), r: 1, edge: 0.6, spot: .memory)
            for i in 0..<12 {
                let at = (Double(i) + 0.5) / 12, owner = ends.firstIndex { at < $0 }
                let c: RGB = owner.map { who[$0] } ?? bare, y = y0 + spot.1 + 25.8 - Float(i) * 2.2
                slab(.small, x0 + spot.0 + 1.2, y, 5.6, 12.6, 1.6, 0.5, c, r: 0.3, glow: owner == nil ? 0 : 0.35, edge: 0, spot: .memory, isPicked: false)
            }
            // To the four memory channels: straight across from the near chips, round the front from the far ones.
            if k > 1 { bus(5, [0, 1.1, 0], [[x0 + 119.6, y0 + 38, 5.9], [x0 + 122, y0 + 38, 6.6], [x0 + 122, y0 + spot.1 + 6, 6.6], [x0 + 124.6, y0 + spot.1 + 6, 5.4]], teal, spot: .memory) }
            else { bus(3, [0, 0.8, 0], [[x0 + 16, y0 + spot.1 + 24, 4.6], [x0 + 18, y0 + 66, 4.3], [x0 + 60, y0 + 65, 4.3], [x0 + 72, y0 + 64.6, 4.3]], teal, spot: .memory) }
        }
    }

    /// Along the front of the board: charging, power, storage, the rest of the board and the radio.
    private mutating func row(_ r: SensorReading) {
        let l = r.levels, y: Float = 86, dark = pick([0.10, 0.13, 0.17], [0.76, 0.80, 0.84])
        let pink = pick([1.00, 0.42, 0.62], [0.76, 0.14, 0.38]), blue = pick([0.42, 0.68, 0.98], [0.12, 0.38, 0.72]), violet = pick([0.68, 0.50, 1.00], [0.42, 0.24, 0.78])
        let rate = { (v: Double?) -> Double in guard let v, v > 1_000 else { return 0 }; return min(log10(v / 1_000) / 5 + 0.15, 1) }
        let watts = (r.draw ?? 0) / 60, input = (r.input ?? 0) / 90
        if r.heat[.charger] != nil {
            slab(.solid, 20, y, 2.6, 27, 20, 1.4, dark, r: 1.2, spot: .part(.charger))
            for i in 0..<2 { slab(.solid, 22 + Float(i) * 12, y + 3, 4, 10.6, 10.6, 3.4, pick([0.30, 0.32, 0.36], [0.60, 0.63, 0.67]), r: 5.3, edge: 0.6, spot: .part(.charger), isPicked: false) }
            beads(.charger, r, 24, y + 15.4, 4, 19, 3, columns: 1)
            halo(8, y - 14, 4.4, 50, 48, warm(.charger, r.heat[.charger]?.average), r.heat[.charger]?.average.map { SensorsView.warmth(.charger, $0) } ?? 0)
        }
        slab(.solid, 49, y, 2.6, 35, 20, 1.4, dark, r: 1.2, spot: .part(.power))
        beads(.power, r, 50.5, y + 1.6, 4, 32, 16.8, columns: 8, high: 1.6)
        halo(40, y - 12, 4.4, 54, 44, warm(.power, r.heat[.power]?.average), r.heat[.power]?.average.map { SensorsView.warmth(.power, $0) } ?? 0)

        // Two chips of storage, filled as far as the disk is.
        let discs = r.heat[.ssd]?.spots ?? [], fast = max(rate(l.diskIn), rate(l.diskOut))
        for i in 0..<2 {
            let x = 87 + Float(i) * 44, t = discs.indices.contains(i) ? discs[i] : discs.first, warmth = warm(.ssd, t.flatMap { $0 > 0 ? $0 : nil })
            slab(.solid, x, y, 2.6, 42, 20, 1.6, pick([0.10, 0.17, 0.25], [0.72, 0.80, 0.90]), r: 1.4, edge: 0.6, spot: .part(.ssd), tile: discs.count > 1 ? i : nil)
            let full = Float(l.storage ?? 0), lit = min(max(full * 2 - Float(i), 0), 1)
            for k in 0..<10 { slab(.small, x + 2 + Float(k) * 3.4, y + 2.4, 4.2, 2.8, 11, 0.5, Float(k) / 10 < lit ? blue * Float(0.65 + 0.35 * fast) : pick([0.15, 0.22, 0.30], [0.60, 0.68, 0.78]), r: 0.3, glow: Float(k) / 10 < lit ? Float(0.2 + fast * 0.8) : 0, edge: 0, spot: .part(.ssd), isPicked: false) }
            if t != nil { slab(.small, x + 2, y + 15.6, 4.2, 38, 2, 0.6, warmth, r: 0.5, glow: 0.4, edge: 0.1, spot: .part(.ssd), isPicked: false) }
        }
        slab(.solid, 175, y, 2.6, 78, 20, 1.4, dark, r: 1.2, spot: .part(.board))
        beads(.board, r, 176.5, y + 1.6, 4, 75, 16.8, columns: 11, high: 1.2)

        // What joins them, each beating with what it carries.
        bus(4, [1.1, 0, 0], [[118, y0(66), 3], [118, 82, 3.2], [104, 82, 3.2], [104, y + 1, 3]], blue, live: rate(l.diskIn), back: true, spot: .part(.ssd))
        bus(4, [1.1, 0, 0], [[134, y0(66), 3], [134, 82, 3.2], [150, 82, 3.2], [150, y + 1, 3]], blue, live: rate(l.diskOut), spot: .part(.ssd))
        bus(5, [1.2, 0, 0], [[70, y + 1, 3], [70, 76, 3.2], [80, 74, 3.2], [87.4, 70, 3.2]], pink, live: watts, spot: .part(.power))
        if r.heat[.charger] != nil { bus(4, [0, 1.3, 0], [[46, y + 8, 3.4], [47.4, y + 8, 4.6], [48.4, y + 8, 4.6], [50, y + 8, 3.4]], pink, live: input, r: 0.35, spot: .part(.charger)) }
        bus(5, [1.2, 0, 0], [[200, y0(66), 3], [200, 82, 3.2], [212, 82, 3.2], [212, y + 1, 3]], violet * 0.8, live: watts * 0.5, spot: .part(.board))
    }
    private func y0(_ v: Float) -> Float { 15 + v }

    private mutating func cooling(_ r: SensorReading) {
        let copper = pick([0.86, 0.48, 0.26], [0.66, 0.34, 0.14]), steel = pick([0.62, 0.72, 0.84], [0.36, 0.46, 0.58])
        let places: [Float] = r.fans.count == 1 ? [51] : [51, 261.6]
        for (i, f) in r.fans.prefix(2).enumerated() {
            slab(.solid, places[i] - 34, 16, 2.6, 68, 67, 1.6, pick([0.09, 0.12, 0.15], [0.78, 0.82, 0.86]), r: 26, edge: 0.4, spot: .fan(i), isPicked: false)
            slab(.solid, places[i] - 31, 18, 4.4, 62, 62, 5, steel, r: 31, kind: 1, value: Float(f.share), turn: Float(i), edge: 0.8, spot: .fan(i))
        }
        guard !r.fans.isEmpty else { return }
        for (i, air) in [SensorReading.Part.airLeft, .airRight].enumerated() where i < r.fans.count {
            let c = r.heat[air]?.average != nil ? warm(air, r.heat[air]?.average) : copper, x: Float = i == 0 ? 21 : 231.6
            for k in 0..<20 { slab(.small, x + Float(k) * 3, 4, 2.8, 1.1, 10, 7, c * 0.85, r: 0.2, glow: 0.15, edge: 0.2, spot: r.heat[air] == nil ? nil : .part(air), isPicked: false) }
            if r.heat[air] != nil { things.append(.init(spot: .part(air), place: nil, middle: Self.place(x + 29, 9, 6), size: [60, 7, 10])) }
        }
        // The pipes run behind the chip, so that they hide none of it, with a foot on each half.
        let hot = (r.heat[.cpu]?.average).map { SensorsView.warmth(.cpu, $0) } ?? 0
        for k: Float in [0, 4.6] { tube([[24, 6 + k, 10.6], [110, 6 + k, 11], [200, 6 + k, 11], [r.fans.count > 1 ? 288 : 224, 6 + k, 10.6]], 2, copper * (0.7 + 0.3 * Float(hot)), spot: .cooling) }
        for x: Float in [129, 183] { slab(.solid, x - 13, 7, 7, 26, 13, 2, copper, r: 2, edge: 0.6, spot: .cooling, isPicked: false) }
        things.append(.init(spot: .cooling, place: nil, middle: Self.place(156, 9, 10.6), size: [140, 5, 11]))
    }

    private mutating func battery(_ r: SensorReading) {
        let foil = pick([0.15, 0.21, 0.29], [0.53, 0.61, 0.70]), charge = Float(r.levels.charge ?? 0) / 100
        // Gold while it is well, red when there is little left.
        let c = charge <= 0.2 && r.levels.charge != nil ? pick([1, 0.36, 0.32], [0.78, 0.16, 0.14]) : pick([0.92, 0.70, 0.24], [0.70, 0.48, 0.06])
        let cells: [(Float, Float, Float)] = [(21, 35, 102), (58, 35, 102), (95, 60, 33), (157.6, 60, 33), (219.6, 35, 102), (256.6, 35, 102)], t = r.heat[.battery]?.spots ?? []
        for (i, k) in cells.enumerated() {
            let sensor = t.count == 3 ? i / 2 : nil
            slab(.solid, k.0, 112, 1.5, k.1, k.2, 5.6, foil, r: 3, edge: 0.55, spot: .part(.battery), tile: sensor)
            // The narrow gold gauge is the pack charge, shared by all six illustrated cells.
            slab(.solid, k.0 + 1.2, 113.2, 7.1, k.1 - 2.4, k.2 - 2.4, 0.7, c, r: 2.4, kind: 10, value: r.levels.charge == nil ? -1 : charge, edge: 0.48, spot: .part(.battery), tile: sensor, isPicked: false)
        }
        let contacts: [Float] = [49, 149, 247]
        for (i, x) in contacts.enumerated() where t.indices.contains(i) {
            let v: Double? = t[i] > 0 ? t[i] : nil
            slab(.small, x, 113.5, 8, 14, 3, 0.8, warm(.battery, v), r: 0.8, glow: v == nil ? 0 : 0.5, edge: 0.4, spot: .part(.battery), tile: i, isPicked: false)
            halo(x - 24, 98, 8.4, 62, 34, warm(.battery, v), v.map { SensorsView.warmth(.battery, $0) * 0.8 } ?? 0)
        }
        let flow = r.levels.links.batteryAmps ?? 0
        for (a, b) in [(Float(66), Float(38)), (66, 125), (66, 187), (66, 270)] { tube([[a, 105, 3.4], [a, 110, 9], [b, 107.6, 9], [b, 113, 8]], 0.55, c, live: min(abs(flow) / 3, 1), gap: 34, back: flow < 0, spot: .part(.battery)) }
        // The trackpad, and the case under the hands.
        let shell = r.heat[.shell]
        slab(.glass, 95, 148, 9.4, 122.6, 66, 1, shell?.average.map { Self.heat(SensorsView.warmth(.shell, $0), dark: isDark) } ?? asleep, 1.5, r: 5, kind: 9, edge: 0.75, spot: shell == nil ? nil : .part(.shell))
        // Recess beneath the glass trackpad, with the controller flex entering from the hinge side.
        slab(.solid, 96, 149, 2, 120.6, 64, 1, foil, r: 5, kind: 12, edge: 0.55)
        for x: Float in [14, 298.6] {
            for y: Float in [11, 103, 211] {
                slab(.solid, x - 2, y - 2, 9, 4, 4, 0.7, foil * 1.5, r: 2, kind: 13)
            }
        }
        let plate = pick([0.20, 0.25, 0.31], [0.70, 0.75, 0.81])
        for x: Float in [4, 294.6] { slab(.solid, x, 112, 2, 14, 94, 5, plate, 0.9, r: 4, edge: 0.4); for i in 0..<14 { slab(.small, x + 4, 116 + Float(i) * 6.3, 7, 6, 2.6, 0.3, plate * (isDark ? 1.8 : 0.7), r: 0.6, edge: 0) } }
    }

    private mutating func lid(_ r: SensorReading) {
        let ink = pick([0.62, 0.80, 1.00], [0.28, 0.40, 0.54]), h = r.heat[.display], links = r.levels.links
        slab(.lid, 0, 0, 0, Self.width, Self.depth, 4, ink, r: 10, kind: 9, edge: 0.8)
        slab(.lid, 5.1, 17.6, 4.05, 302.4, 196.4, 0.2, h == nil ? asleep : pick([0.30, 0.42, 0.56], [0.62, 0.70, 0.80]), r: 5, kind: 2, value: h?.spots.count == 15 && !r.isKept ? Float(h?.spots.firstIndex(of: h?.hottest ?? -999) ?? -1) : -1, spot: .part(.display))
        things[things.count - 1].hasGrid = h?.spots.count == 15 && !r.isKept && !r.isUnread
        slab(.lid, 143.3, 206.6, 4.4, 26, 7.4, 0.5, pick([0.05, 0.06, 0.08], [0.20, 0.22, 0.26]), 1, r: 3, kind: 0, edge: 0.5, spot: links.light == nil ? nil : .light)
        // The eye for the room's light, beside the camera. Brighter, and with a wider ring, the lighter the room.
        if let lux = links.light {
            let level = Float(min(log10(max(lux, 0) + 1) / 4, 1)), wide = 16 + 34 * level, gold = pick([1.00, 0.86, 0.52], [0.86, 0.58, 0.06])
            slab(.lid, 163.8 - wide / 2, 210.3 - wide / 2, 5, wide, wide, 0.05, gold, (0.25 + 0.75 * level) * (isDark ? 0.9 : 0.7), r: wide / 2, kind: 3, edge: 0)
            slab(.lid, 162, 208.5, 5, 3.6, 3.6, 0.4, gold * (0.35 + 0.65 * level), r: 1.8, glow: level, edge: 0.4, spot: .light, isPicked: false)
        }
        slab(.lid, 46, 5, 1, 220.6, 8, 1.6, pick([0.10, 0.28, 0.28], [0.60, 0.76, 0.74]), 0.8, r: 1, edge: 0.4, spot: links.lid == nil ? nil : .lid)
        for x: Float in [64, 242] { slab(.lid, x, 0, 2, 7, 18, 0.5, pick([0.86, 0.60, 0.26], [0.62, 0.40, 0.10]), 0.9, r: 0.5, edge: 0.3) }
        if h?.spots.count == 15, h!.spots.contains(where: { $0 > 0 }) { shapes.display = h!.spots.map { $0 > 0 ? Float(SensorsView.warmth(.display, $0)) : -1 } }
        else if let a = h?.average { shapes.display = .init(repeating: Float(SensorsView.warmth(.display, a)), count: 15) }
        // From the chip, under the hinge and up to the glass. How much goes over them is not known, so they are lit and still.
        let pink = pick([1.00, 0.44, 0.66], [0.74, 0.16, 0.40])
        bus(3, [1.2, 0, 0], [[172, 18, 4.4], [172, 8, 4], [66, 9, 3.4], [66, 1, 10]], pink, spot: .displayEngine)
        bus(3, [1.2, 0, 0], [[196, 18, 4.4], [196, 8, 4], [244, 9, 3.4], [244, 1, 10]], pink, spot: .displayEngine)
    }

    private static let sockets: [(kind: MacLinks.Socket?, isLeft: Bool, y: Float, w: Float, h: Float)] = [
        (.magsafe, true, 24, 17, 3.3), (.usbLeftBack, true, 45, 9, 3.4), (.usbLeftFront, true, 61, 9, 3.4), (nil, true, 82, 5, 5),
        (.hdmi, false, 25, 15, 4.5), (.usbRight, false, 48, 9, 3.4), (.card, false, 75, 26, 2.4)]
    static func tint(_ carried: String, dark: Bool) -> RGB {
        switch carried {
        case "Thunderbolt": return dark ? [1.00, 0.86, 0.30] : [0.70, 0.50, 0.00]
        case "DisplayPort": return dark ? [0.80, 0.52, 1.00] : [0.48, 0.20, 0.76]
        case "USB 3":       return dark ? [0.36, 0.66, 1.00] : [0.08, 0.36, 0.78]
        case "USB 2":       return dark ? [0.40, 0.92, 0.84] : [0.02, 0.50, 0.46]
        default:            return dark ? [1.00, 0.70, 0.28] : [0.72, 0.42, 0.02]
        }
    }

    /// Power is measured. What a screen or a USB device is sent is not, so those wires are lit and still.
    private mutating func ports(_ l: MacLinks, input: Double?) {
        let supply = min(max(input ?? 0, 0) / 90, 1)
        let metal = pick([0.36, 0.42, 0.50], [0.60, 0.65, 0.71]), plug = pick([0.80, 0.85, 0.92], [0.42, 0.47, 0.54]), jacket = pick([0.34, 0.37, 0.42], [0.34, 0.37, 0.42])
        for s in Self.sockets {
            let spot = s.kind.map(SensorSpot.socket) ?? .headphones, port = s.kind.flatMap { l.ports[$0] }, on = port?.isConnected == true
            slab(.solid, s.isLeft ? 1.4 : Self.width - 13.4, s.y - s.w / 2, 5.8 - s.h / 2, 12, s.w, s.h, on ? metal * 1.25 : metal * 0.8, 0.95, r: 1.2, kind: 11, value: on ? 1 : 0, turn: s.isLeft ? -1 : 1, edge: on ? 0.8 : 0.4, spot: spot)
            // The wires from the socket to the board.
            var carried = port?.carries ?? []
            if s.kind == .magsafe, on { carried = ["Power"] }
            let edge: Float = s.isLeft ? 13.4 : Self.width - 13.4, inner: Float = s.isLeft ? 19 : Self.width - 19
            bus(3, [0, 1, 0], [[edge, s.y - 1, 5], [(edge + inner) / 2, s.y - 1, 5], [(edge + inner) / 2, s.y - 1, 3], [inner, s.y - 1, 3]], carried.first.map { Self.tint($0, dark: isDark) } ?? metal, live: on && carried.contains("Power") ? supply : 0, spot: spot)
            // And on over the board: power to where it is turned into charge, the rest round the fans to the chip.
            if s.kind != nil, s.kind != .card {
                let c = on ? carried.first.map { Self.tint($0, dark: isDark) } ?? metal : metal * 0.7, side: Float = s.isLeft ? 1 : -1, lane = Float(shapes.tubes.count % 5) * 0.9
                let away = inner - side * (1.2 + lane * 0.5), front = 84.9 - lane * 0.5
                if s.kind == .magsafe { bus(3, [0.8, 0.6, 0], [[inner, s.y, 3], [away - 1, s.y + 6, 3], [away - 1, 90, 3.2], [23, 92, 4]], c, live: on ? supply : 0, r: 0.3, spot: spot) } else {
                    bus(2, [0.8 * side, -0.7, 0], [[inner, s.y, 3], [away, s.y + 4, 3], [away, front, 3], [s.isLeft ? 96 + lane * 2 : 216 - lane * 2, front, 3]], c, spot: spot)
                    bus(2, [0.8, 0, 0], [[s.isLeft ? 96 + lane * 2 : 216 - lane * 2, front, 3], [s.isLeft ? 97 + lane * 2 : 215 - lane * 2, front - 0.4, 3], [s.isLeft ? 98 + lane * 2 : 214 - lane * 2, front - 1.2, 3.2], [s.isLeft ? 98 + lane * 2 : 214 - lane * 2, 80, 4.4]], c, spot: spot)
                }
            }
            guard on else { continue }
            let out: Float = s.isLeft ? -1 : 1, wall: Float = s.isLeft ? 0 : Self.width, long: Float = s.kind == .card ? 9 : 13
            slab(.solid, s.isLeft ? wall - long - 0.5 : wall + 0.5, s.y - s.w / 2 - 1, 5.8 - s.h / 2 - 0.8, long, s.w + 2, s.h + 1.6, plug, r: 1.6, edge: 0.8, spot: spot)
            let stripe = carried.first.map { Self.tint($0, dark: isDark) } ?? metal
            let collar = wall + out * (long - 2)
            slab(.solid, collar - 0.9, s.y - s.w / 2 - 0.7, 5.8 + s.h / 2 + 0.8, 1.8, s.w + 1.4, 0.14, stripe, r: 0.3, edge: 0.15, spot: spot, isPicked: false)
            guard s.kind != .card else { continue }
            for k in 0..<4 {
                let x = wall + out * (long + 1.1 + Float(k) * 1.45)
                slab(.solid, x - 0.58, s.y - 3.2, 3, 1.16, 6.4, 5.6, jacket, r: 0.4, edge: 0.25, spot: spot, isPicked: false)
            }
            // One jacket, and in it a wire for each thing it carries.
            let from = wall + out * long, road = { (dy: Float, dz: Float) -> [RGB] in
                [[from, s.y + dy, 5.8 + dz], [from + out * 12, s.y + dy, 5.8 + dz], [from + out * 16, s.y + 6 + dy, 2 + dz], [from + out * 30, s.y + 16 + dy, 1.6 + dz]] }
            tube(road(0, 0), 2.3, jacket, 0.95, fades: true, spot: spot)
            for (i, w) in (carried.isEmpty ? ["Plug"] : carried).enumerated() { tube(road((Float(i) - Float(max(carried.count, 1) - 1) / 2) * 1.5, 2.1), 0.75, Self.tint(w, dark: isDark), live: w == "Power" ? supply : 0, gap: 16, back: true, fades: true, spot: spot) }
        }
    }

    private mutating func radios(_ r: SensorReading) {
        let l = r.levels.links, violet = pick([0.70, 0.52, 1.00], [0.42, 0.24, 0.78]), blue = pick([0.30, 0.60, 1.00], [0.06, 0.34, 0.80])
        slab(.solid, 255, 86, 2.6, 36, 20, 1.4, pick([0.13, 0.13, 0.20], [0.78, 0.78, 0.86]), r: 1.2, spot: .part(.wifi))
        slab(.solid, 258, 88.5, 4, 15, 15, 1.8, violet * 0.55, r: 1, kind: 5, glow: 0.2, turn: 3, edge: 0.6, spot: .part(.wifi), isPicked: false)
        beads(.wifi, r, 258, 104, 4, 15, 1.6, columns: 1)
        slab(.solid, 276, 88.5, 4, 12, 15, 1.4, blue * 0.5, r: 1, glow: 0.2, edge: 0.6, spot: .bluetooth)
        // Traffic makes the waves travel. With none they stand.
        let traffic = r.levels.wifiTraffic ?? 0, moves = l.wifi?.isOn == true && traffic > 10_000 ? min(log10(traffic / 10_000) / 4 + 0.3, 1) : 0
        // Two aerials in the hinge. The better the signal, the stronger the waves.
        let on = l.wifi?.isOn == true, signal = l.wifi?.signal.map { min(max(Double($0 + 90) / 45, 0.15), 1) } ?? 0
        slab(.solid, 226, 0.5, 10.4, 60, 3, 1.2, on ? violet * 0.8 : asleep, r: 0.6, glow: on ? 0.4 : 0, edge: 0.5, spot: .part(.wifi), isPicked: false)
        bus(2, [1.2, 0, 0], [[270, 88, 5], [296, 84, 4], [298, 20, 4], [284, 3, 11]], violet, live: moves, spot: .part(.wifi))
        if on { slab(.light, 206, -48, 12.4, 100, 100, 0.05, violet, isDark ? 0.9 : 0.7, r: 50, kind: 4, value: Float(signal), turn: moves > 0 ? 1 : 0, edge: 0) }
        let inputs = l.inputs ?? []
        if !inputs.isEmpty { slab(.light, 258, 72, 7, 48, 48, 0.05, blue, isDark ? 0.9 : 0.7, r: 24, kind: 4, value: 0.9, edge: 0) }
        for i in inputs.prefix(4).indices { slab(.solid, 277.2 + Float(i % 2) * 5, 90 + Float(i / 2) * 6, 5.4, 4, 4, 1.4, blue, r: 2, glow: 0.8, edge: 0.6, spot: .bluetooth, isPicked: false) }
    }

    private mutating func shell() {
        let ink = pick([0.56, 0.76, 1.00], [0.26, 0.38, 0.52])
        slab(.glass, 0, 0, 0, Self.width, isLaptop ? Self.depth : 112, Self.base, ink, r: isLaptop ? 11 : 16, kind: 9, edge: 0.8)
        guard isLaptop else { return }
        for q in 0..<5 { for c in 0..<14 { slab(.glass, 19 + Float(c) * 19.7, 22 + Float(q) * 17.6, 11.4, 17.4, 15.4, 0.3, ink, 0.8, r: 2.2, kind: 9, edge: 0.22, fades: true) } }
        for k in [(19.0, 56.0), (78, 115), (196, 36), (235, 57)] as [(Float, Float)] { slab(.glass, k.0, 110, 11.4, k.1, 15.4, 0.3, ink, 0.8, r: 2.2, kind: 9, edge: 0.22, fades: true) }
    }

    // MARK: Finding

    /// The corners of all there is to see, cables and open lid included, to fit it in a frame.
    static func corners(isLaptop: Bool, lid: Float) -> [RGB] {
        guard isLaptop else { return [0, width].flatMap { x in [0, 112].flatMap { y in [0, base].map { place(x, y, $0) } } } }
        let up = MacRenderer.lid(lid), top = [-width / 2, width / 2].map { x -> RGB in let p = up * SIMD4(x, 2, -depth, 1); return [p.x, p.y, p.z] }
        return [-38, width + 38].map { place($0, 50, 4) } + [0, width].flatMap { x in [0, depth].map { place(x, $0, 0) } } + top
    }

    /// Where a thing's top is, with the lid open this far.
    static func anchor(_ t: Thing, lid: Float) -> RGB {
        guard t.isOnLid else { return t.middle + [0, t.size.y / 2, 0] }
        let p = MacRenderer.lid(lid) * SIMD4(t.middle + [0, t.size.y / 2, 0], 1)
        return [p.x, p.y, p.z]
    }
}
