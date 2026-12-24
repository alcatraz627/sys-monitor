import AppKit
import Combine
import simd
import SwiftUI

/// Where the 3D Mac is seen from, and what the hand on it is doing.
///
/// The drawing itself follows every step of the pointer. What SwiftUI lays over
/// it, the names and the card, reads only `settled`, which changes when a
/// movement ends, so that turning the Mac never lays the panel out again.
@MainActor
final class MacStage: ObservableObject {
    /// There is one panel, so there is one.
    static let shared = MacStage()
    /// The live layer is wanted even with made-up readings, as in a rehearsal.
    static var isStaged = false
    /// Nobody draws the way there, so it is there at once: for a picture made to a file.
    var isInstant = false
    /// Where the eye came to rest. The names and the card are placed by it.
    @Published private(set) var settled = MacCamera.rest
    /// The Mac is being turned, or is on its way somewhere.
    @Published private(set) var isMoving = false
    /// Graphics are there. False until they are, and for good on a Mac without them.
    @Published var isReady = false
    @Published var hasFailed = false
    /// The eye as it is now, and where it is on its way to.
    private(set) var pose = MacCamera.rest
    private var road: (from: MacCamera, to: MacCamera, start: TimeInterval)?
    private(set) var isHeld = false
    private var size = CGSize(width: 344.pt, height: 286.pt)
    private(set) var isLaptop = true
    private var home = MacCamera.rest
    /// As far open as a lid mostly is, for a Mac that cannot say.
    nonisolated static let usual: Float = 1.885
    /// How far it is open in the picture, in radians, once it has come to rest.
    @Published private(set) var lid = MacStage.usual
    private var fitted = MacStage.usual, isTilting = false
    /// Asks the view for a picture.
    var wake: () -> Void = {}
    /// What a key asks of the page, which knows where the picked part is.
    enum Ask { case near, back, nearer, farther, earlier, later, now }
    /// A moment gone by is shown because of a key, and Esc goes back to now.
    var isLookingBack = false
    var ask: (Ask) -> Void = { _ in }
    /// As when the panel is opened: the whole Mac, from the front.
    func reset() { MacModel.forget(); (pose, settled, road, isHeld, isMoving) = (home, home, nil, false, false) }

    /// 1 for the whole Mac, and more the closer the eye is.
    var zoom: Float { home.distance / settled.distance }
    var isHome: Bool { abs(settled.distance / home.distance - 1) < 0.01 && settled == home }

    func fit(_ size: CGSize, isLaptop: Bool) {
        guard size.width > 1, size.height > 1, size != self.size || isLaptop != self.isLaptop || lid != fitted || home == .rest else { return }
        let wasHome = pose == home || home == .rest
        (self.size, self.isLaptop) = (size, isLaptop)
        frame()
        if wasHome { (pose, settled, road) = (home, home, nil) }
        wake()
    }
    private func frame() {
        home = MacCamera.rest.fitted(MacModel.corners(isLaptop: isLaptop, lid: lid), aspect: Float(size.width / size.height))
        fitted = lid
    }
    /// The lid sets off, with nil, or has come to rest. The names wait for it as they do for the eye,
    /// and the whole Mac is framed again if that is what was being looked at.
    func tilt(_ degrees: Double?) {
        guard let degrees else { isTilting = true; if !isMoving { isMoving = true }; return }
        isTilting = false
        let open = Float(degrees) * .pi / 180, wasHome = pose == home || road?.to == home
        guard open != lid else { return settle() }
        lid = open
        if size.width > 1 { frame() }
        if wasHome, !isHeld { travel(to: home) } else { wake(); settle() }
    }

    // MARK: Moving

    /// The hand took hold, and whatever was on its way stops where it is.
    func hold() { road = nil; isHeld = true; if !isMoving { isMoving = true } }
    func letGo() { isHeld = false; grip = nil; settle() }
    private func settle() {
        guard road == nil, !isHeld, !isTilting else { return }
        if settled != pose { settled = pose }
        if isMoving { isMoving = false }
    }
    private func put(_ c: MacCamera) {
        var c = c.held()
        c.distance = min(max(c.distance, nearest), home.distance * 1.15)
        pose = c
        wake()
    }

    func turn(_ dx: CGFloat, _ dy: CGFloat) {
        var c = pose
        c.yaw -= Float(dx) * 0.0078
        c.pitch += Float(dy) * 0.0056
        put(c)
    }
    func slide(_ dx: CGFloat, _ dy: CGFloat) { put(pose.slid(dx, dy, in: size)) }
    /// As close as the eye comes: a single sensor is then large enough to say its figure.
    private var nearest: Float { MacCamera.distances.lowerBound }
    /// What the fingers hold while they zoom: a place on the Mac, and where on screen it was taken.
    /// Nothing is held beside the Mac: the eye then goes straight at what it looks at.
    private var grip: (at: SIMD3<Float>?, from: CGPoint)?
    /// Nearer or farther, with what is under the pointer staying under it, on the board and on the lid alike.
    func zoom(by k: CGFloat, at p: CGPoint, on things: [MacModel.Thing] = []) {
        var c = pose
        if grip == nil || hypot(grip!.from.x - p.x, grip!.from.y - p.y) > 3 { grip = (surface(p, things) ?? c.floor(p, in: size), p) }
        let ahead = c.ahead
        if let held = grip?.at, k > 1 {
            // What is looked at moves to the depth of what is held, with the eye where it was.
            let deeper = max(dot(held - c.target, ahead), nearest - c.distance)
            c.target += ahead * deeper
            c.distance += deeper
        }
        c.distance = min(max(c.distance / Float(k), nearest), max(home.distance * 1.15, k > 1 ? pose.distance : 0))
        if let held = grip?.at, k > 1 || c.distance < home.distance {
            let way = c.ray(p, in: size), far = dot(held - c.eye, ahead) / max(dot(way, ahead), 0.01)
            if far > 0 { c.target += held - (c.eye + way * far) }
        }
        // Going back out it comes home by itself, so that the Mac is never left in a corner.
        let far = min(max((c.distance / home.distance - 0.55) / 0.45, 0), 1)
        if k < 1 { c.target += (home.target - c.target) * far * 0.35 }
        put(c)
    }
    func travel(to c: MacCamera) {
        let c = c.held()
        isHeld = false
        guard !Motion.still, !isInstant else { pose = c; road = nil; settle(); return wake() }
        road = (pose, c, monoSeconds())
        if !isMoving { isMoving = true }
        wake()
    }
    func goHome() { travel(to: home) }
    /// There at once, for the tests.
    func show(_ c: MacCamera) { (pose, settled, road) = (c, c, nil) }
    /// Close enough to a thing for it to take a good part of the picture. A single sensor is left with its neighbours.
    func approach(_ p: SIMD3<Float>, size: Float) {
        var c = pose
        (c.target, c.distance) = (p, min(max(size * 1.5 / (2 * tan(MacCamera.lens / 2)), size < 5 ? 62 : home.distance / 6), home.distance * 0.7))
        if abs(p.y) < 18 && abs(p.x) < 73 {
            c.pitch = 1.11
            c.yaw = -0.21
            // Leave the bottom corner free for the card, including when the whole die is in view.
            if size >= 50 && size <= 70 {
                c.distance *= 1.16
                c.target.z += 18
            }
        }
        travel(to: c)
    }
    /// Brings a place to the middle, no nearer and no farther.
    func look(at p: SIMD3<Float>) { var c = pose; c.target = p; travel(to: c) }
    /// A step nearer or farther, from a button or a key, about what is picked.
    func step(_ k: Float, about p: SIMD3<Float>?) {
        var c = road?.to ?? pose
        c.distance = min(max(c.distance / k, nearest), home.distance * 1.15)
        if k > 1, let p { c.target += (p - c.target) * 0.5 } else if k < 1 { c.target += (home.target - c.target) * 0.4 }
        travel(to: c)
    }
    func turn(by yaw: Float, _ pitch: Float) { var c = road?.to ?? pose; c.yaw += yaw; c.pitch += pitch; travel(to: c) }

    var isTravelling: Bool { road != nil }
    /// Moves along the road. True while there is more of it.
    func advance(_ now: TimeInterval) -> Bool {
        guard let r = road else { return false }
        let t = Float(min(max((now - r.start) / (Motion.slowTime * 1.6), 0), 1)), eased = 1 - pow(1 - t, 3)
        pose = r.from.towards(r.to, eased)
        if t >= 1 { (pose, road) = (r.to, nil); settle(); return false }
        return true
    }
    /// How much of the case and keyboard shows from here. They give way as the eye comes close.
    var shell: Float { min(max((pose.distance / home.distance - 0.34) / 0.4, 0.06), 1) }

    // MARK: Finding

    /// The place on the Mac under a point of the picture.
    private func surface(_ p: CGPoint, _ things: [MacModel.Thing]) -> SIMD3<Float>? {
        guard let hit = under(p, things) else { return nil }
        let q = hit.from + hit.way * hit.t
        return hit.thing.isOnLid ? (MacRenderer.lid(lid) * SIMD4(q, 1)).xyz : q
    }
    /// What is under a point of the picture, and which piece of it was met. A thing too small to hit gives way to the part it belongs to.
    func find(_ p: CGPoint, in things: [MacModel.Thing]) -> (spot: SensorSpot, place: Int?, piece: SIMD3<Float>)? {
        guard let found = under(p, things) else { return nil }
        let hit = found.thing, wide = CGFloat(min(hit.size.x, hit.size.z)) * pose.scale(at: hit.middle, in: size)
        if case .core = hit.spot, wide < 9 { return (.part(.cpu), nil, hit.middle) }
        if hit.spot == .part(.display) { return (hit.spot, hit.hasGrid ? cell(found.from, found.way, hit) : nil, hit.middle) }
        // A place among many is picked only once it is large enough to aim at.
        return (hit.spot, wide >= 6 ? hit.place : nil, hit.middle)
    }
    private func under(_ p: CGPoint, _ things: [MacModel.Thing]) -> (t: Float, thing: MacModel.Thing, from: SIMD3<Float>, way: SIMD3<Float>)? {
        let from = pose.eye, way = pose.ray(p, in: size), back = MacRenderer.lid(lid).inverse
        let lidFrom = (back * SIMD4(from, 1)).xyz, lidWay = (back * SIMD4(way, 0)).xyz
        var best: (t: Float, thing: MacModel.Thing)?
        // From behind, one looks through the lid at what is under it.
        let isBehind = lidFrom.y < 0
        for s in things where !(s.isOnLid && isBehind) {
            // A little is added round small things, so that a near miss counts.
            let slack = Float(3 / max(pose.scale(at: s.middle, in: size), 0.01)), extra = SIMD3<Float>(repeating: min(slack, 2))
            guard let t = MacCamera.hit(s.isOnLid ? lidFrom : from, s.isOnLid ? lidWay : way, middle: s.middle, size: s.size + extra), t < best?.t ?? .infinity else { continue }
            best = (t, s)
        }
        return best.map { b in b.thing.isOnLid ? (b.t, b.thing, lidFrom, lidWay) : (b.t, b.thing, from, way) }
    }
    private func cell(_ from: SIMD3<Float>, _ way: SIMD3<Float>, _ screen: MacModel.Thing) -> Int? {
        guard let t = MacCamera.hit(from, way, middle: screen.middle, size: screen.size) else { return nil }
        let q = (from + way * t - screen.middle) / screen.size + 0.5
        return min(max(Int(q.z * 3), 0), 2) * 5 + min(max(Int(q.x * 5), 0), 4)
    }
}

extension SIMD4 where Scalar == Float { var xyz: SIMD3<Float> { SIMD3(x, y, z) } }

extension MacCamera {
    /// Where the eye looks at the level of the board, through a point of the picture.
    func floor(_ p: CGPoint, in size: CGSize) -> SIMD3<Float>? {
        let from = eye, way = ray(p, in: size)
        guard way.y < -0.05 else { return nil }
        let q = from + way * ((6 - from.y) / way.y)
        return abs(q.x) < MacModel.width / 2 && abs(q.z) < MacModel.depth / 2 ? q : nil
    }
    func slid(_ dx: CGFloat, _ dy: CGFloat, in size: CGSize) -> MacCamera {
        var c = self
        let k = Float(1 / max(scale(at: target, in: size), 0.01)), side = SIMD3(cos(yaw), 0, -sin(yaw)), away = SIMD3(sin(yaw), 0, cos(yaw))
        c.target -= side * Float(dx) * k + away * Float(dy) * k / max(sin(pitch), 0.35)
        return c
    }
}

/// The Mac on screen: draws it, and takes the drag, the scroll, the pinch and the click.
struct MacSceneView: NSViewRepresentable {
    let model: MacModel
    let stage: MacStage
    var isDark: Bool
    /// The panel can be seen. Out of sight nothing is drawn.
    var isSeen: Bool
    var lit: (part: Float, place: Float), isFocused: Bool
    /// The turning of the fans and the beats on the wires. Off for a moment gone by.
    var isLive: Bool
    var fans: [Double]
    /// Scrolling zooms. Off where the page itself has to scroll, and then only with ⌥ held.
    var scrollZooms: Bool
    var onHover: ((spot: SensorSpot, place: Int?, piece: SIMD3<Float>)?, CGPoint?) -> Void
    var onPick: ((spot: SensorSpot, place: Int?, piece: SIMD3<Float>)?, Int) -> Void

    func makeNSView(context: Context) -> MacSceneNSView { MacSceneNSView(stage) }
    func updateNSView(_ v: MacSceneNSView, context: Context) {
        (v.onHover, v.onPick, v.scrollZooms, v.isLive, v.isSeen) = (onHover, onPick, scrollZooms, isLive, isSeen)
        v.show(model, isDark: isDark, lit: lit, isFocused: isFocused, fans: fans)
    }
    static func dismantleNSView(_ v: MacSceneNSView, coordinator: ()) { v.close() }
}

/// Draws the pictures on a thread of its own. Drawn from the main one, each picture
/// woke the whole panel to look at its layout, which cost several times the picture.
final class MacPainter: @unchecked Sendable {
    private struct State { var shapes = MacShapes(), moment = MacMoment(), spin = [0.0, 0.0], isAlive = false, lid = MacStage.usual }
    private let queue = DispatchQueue(label: "sys-monitor.mac", qos: .userInitiated), lock = NSLock()
    private var state = State(), isAsked = false, drawn = 0, slowest = 0.0, shown = 0, shownAt = 0.0
    /// Counts what reaches the screen and not what was drawn. Only while a test looks.
    nonisolated(unsafe) static var isCounting = false
    var presented: Int { locked { shown } }
    // Only on the queue.
    private var renderer: MacRenderer?, clock: DispatchSourceTimer?
    private var last = 0.0, seconds = 0.0, pulse = 0.0, turns = [0.0, 0.0]
    private let layer: CAMetalLayer
    /// Pictures a second while nobody touches it. The fans and the wires need no more.
    static let rate = Double(Motion.fanRate.minimum)

    init(_ layer: CAMetalLayer) { self.layer = layer }
    private func locked<T>(_ body: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return body() }
    var count: Int { locked { drawn } }
    /// The longest wait between two pictures since this was last asked.
    var longest: Double { locked { defer { slowest = 0 }; return slowest } }

    func begin(_ r: MacRenderer) { queue.async { [self] in renderer = r } }
    func end() { queue.async { [self] in clock?.cancel(); (clock, renderer) = (nil, nil) } }

    func show(_ shapes: MacShapes, _ moment: MacMoment, spin: [Double], isAlive: Bool) {
        let changed = locked {
            // When the motor is running, a new reading rides its next frame.
            // Camera moves, selection and visibility changes are always immediate.
            let different = state.moment != moment || state.isAlive != isAlive || (!isAlive && state.shapes != shapes)
            (state.shapes, state.moment, state.spin, state.isAlive) = (shapes, moment, spin, isAlive)
            return different
        }
        if changed { paint() }
    }
    func look(_ camera: MacCamera, shell: Float) {
        locked {
            (state.moment.camera, state.moment.shell) = (camera, shell)
        }
        paint()
    }
    func resized() { paint() }
    func tilt(_ degrees: Double) { locked { state.lid = Float(degrees) * .pi / 180 }; paint() }
    /// Starts and stops the clock the fans and the wires go by.
    func run(_ on: Bool) {
        queue.async { [self] in
            if !on { clock?.cancel(); clock = nil; return }
            guard clock == nil else { return }
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now(), repeating: 1 / Self.rate, leeway: .milliseconds(8))
            t.setEventHandler { [weak self] in
                // A camera frame already advances the blades and wires. Yield for
                // half a 60 Hz frame so the clock still fills gaps between events.
                guard let self, monoSeconds() - self.last >= 1.0 / 120 else { return }
                self.draw()
            }
            t.resume()
            clock = t
        }
    }
    /// One picture, soon. Asked again before it is drawn, there is still only one.
    private func paint() {
        guard locked({ defer { isAsked = true }; return !isAsked }) else { return }
        queue.async { [self] in draw() }
    }
    private func draw() {
        let s = locked { () -> State in isAsked = false; return state }
        guard let renderer else { return }
        let now = monoSeconds(), gone = min(now - last, 0.1)
        last = now
        if s.isAlive {
            seconds = (seconds + gone).truncatingRemainder(dividingBy: 1_000)
            pulse = (pulse + gone * 0.45).truncatingRemainder(dividingBy: 1)
            for i in 0..<2 where s.spin[i] > 0.01 { turns[i] = (turns[i] + gone * 2 * .pi / Motion.fanTime(pace: s.spin[i])).truncatingRemainder(dividingBy: 2 * .pi) }
        }
        var m = s.moment
        (m.seconds, m.pulse, m.turns, m.lid) = (Float(seconds), Float(pulse), SIMD2(Float(turns[0]), Float(turns[1])), s.lid)
        autoreleasepool {
            guard let d = layer.nextDrawable(), let work = renderer.picture(s.shapes, m, into: d.texture) else { return }
            if Self.isCounting {
                d.addPresentedHandler { [weak self] d in
                    guard let self, d.presentedTime > 0 else { return }
                    self.locked { if self.shownAt > 0 { self.slowest = max(self.slowest, d.presentedTime - self.shownAt) }; self.shownAt = d.presentedTime; self.shown += 1 }
                }
            }
            work.present(d)
            work.commit()
            locked { drawn += 1 }
        }
    }
}

final class MacSceneNSView: NSView {
    private let stage: MacStage
    private var painter: MacPainter?
    private var follower: LidFollower?, open: Double?
    private var renderer: MacRenderer?
    private var shapes = MacShapes(), things: [MacModel.Thing] = [], moment = MacMoment()
    private var link: AnyObject?, clock: Timer?
    private var isClosed = false, flows = false
    private var spin = [0.0, 0.0]
    var onHover: ((spot: SensorSpot, place: Int?, piece: SIMD3<Float>)?, CGPoint?) -> Void = { _, _ in }
    var onPick: ((spot: SensorSpot, place: Int?, piece: SIMD3<Float>)?, Int) -> Void = { _, _ in }
    var scrollZooms = true
    var isLive = true
    var isSeen = true
    /// How many pictures were drawn, and the longest wait between two, for the tests.
    static var drawn: Int { current?.painter?.count ?? 0 }
    static var slowest: Double { current?.painter?.longest ?? 0 }
    static var presented: Int { current?.painter?.presented ?? 0 }
    private static weak var current: MacSceneNSView?
    /// One for every view that is up, and gone with the last of them.
    private static weak var shared: MacRenderer?

    init(_ stage: MacStage) {
        self.stage = stage
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        Self.current = self
        stage.wake = { [weak self] in self?.moved() }
        if let metal {
            let p = MacPainter(metal), open = Double(stage.lid) * 180 / .pi
            p.tilt(open)
            painter = p
            follower = LidFollower(at: open, draw: { [weak p] in p?.tilt($0) }, told: { [weak stage] in stage?.tilt($0) })
        }
        if let r = Self.shared { attach(r) } else {
            // Making it ready takes a tenth of a second or more, so not here.
            Task.detached(priority: .userInitiated) { [weak self] in
                let r = MacRenderer()
                await MainActor.run { [weak self] in
                    guard let self, !self.isClosed else { return }
                    guard let r else { stage.hasFailed = true; return }
                    Self.shared = r
                    self.attach(r)
                }
            }
        }
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func makeBackingLayer() -> CALayer {
        let l = CAMetalLayer()
        (l.pixelFormat, l.isOpaque, l.framebufferOnly, l.maximumDrawableCount) = (MacRenderer.format, false, true, 3)
        l.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        l.allowsNextDrawableTimeout = true
        return l
    }
    private var metal: CAMetalLayer? { layer as? CAMetalLayer }
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    private func attach(_ r: MacRenderer) {
        renderer = r
        metal?.device = r.device
        painter?.begin(r)
        resize()
        if !stage.isReady { stage.isReady = true }
    }
    func close() {
        isClosed = true
        rest()
        follower?.follow(.nothing, jumps: true)
        painter?.end()
        (painter, renderer) = (nil, nil)
    }

    func show(_ m: MacModel, isDark: Bool, lit: (part: Float, place: Float), isFocused: Bool, fans: [Double]) {
        (shapes, things, flows, open) = (m.shapes, m.things, m.flows, m.isLaptop ? m.lid : nil)
        (moment.isDark, moment.part, moment.place, moment.dim) = (isDark, lit.part, lit.place, isFocused ? 0.55 : 0)
        spin = (0..<2).map { fans.indices.contains($0) ? fans[$0] : 0 }
        stage.fit(bounds.size, isLaptop: m.isLaptop)
        touch()
    }

    override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); resize() }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); resize() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); resize() }
    private func resize() {
        guard let metal, bounds.width > 1, bounds.height > 1 else { return }
        let scale = window?.backingScaleFactor ?? 2, size = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        if metal.contentsScale != scale { metal.contentsScale = scale }
        if metal.drawableSize != size { metal.drawableSize = size; if !isOut && renderer != nil { painter?.resized() } }
        stage.fit(bounds.size, isLaptop: stage.isLaptop)
        touch()
    }

    // MARK: Drawing

    private var isOut: Bool { isClosed || !isSeen || window == nil }
    /// Something turns, or something flows. A Mac at rest is drawn once and left alone.
    private var isAlive: Bool { isLive && !Motion.still && (spin.contains { $0 > 0.01 } || flows) }

    /// What is shown has changed: one picture is owed, and the clock runs or stops.
    private func touch() {
        // Live it follows the real lid. A moment gone by has the lid it had, if that was kept.
        follower?.follow(isOut || open == nil ? .nothing : isLive && SensorModel.fixture == nil ? .real : .at(open!), jumps: Motion.still)
        guard !isOut, renderer != nil else { painter?.run(false); return rest() }
        (moment.camera, moment.shell) = (stage.pose, stage.shell)
        painter?.show(shapes, moment, spin: spin, isAlive: isAlive)
        painter?.run(isAlive)
    }
    /// The eye has moved, or is on its way somewhere.
    private func moved() {
        guard !isOut, renderer != nil else { return rest() }
        if stage.isTravelling { travel() } else { painter?.look(stage.pose, shell: stage.shell) }
    }
    private func travel() {
        guard link == nil, clock == nil else { return }
        if #available(macOS 14, *) {
            let l = displayLink(target: self, selector: #selector(step))
            l.preferredFrameRateRange = .init(minimum: 48, maximum: 60, preferred: 60)
            l.add(to: .main, forMode: .common)
            link = l
        } else {
            let t = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.step() } }
            t.tolerance = 0.002
            RunLoop.main.add(t, forMode: .common)
            clock = t
        }
    }
    private func rest() {
        if #available(macOS 14, *) { (link as? CADisplayLink)?.invalidate() }
        clock?.invalidate()
        (link, clock) = (nil, nil)
    }
    /// One step of the way, while the eye travels by itself.
    @objc private func step() {
        guard !isOut else { return rest() }
        let goesOn = stage.advance(monoSeconds())
        painter?.look(stage.pose, shell: stage.shell)
        if !goesOn { rest() }
    }

    // MARK: The hand

    private var pressed: CGPoint?, isDragging = false, hovered: CGPoint?
    /// An event that came with no window says where it was on the screen.
    private func place(_ e: NSEvent) -> CGPoint { convert(e.window == nil ? window?.convertPoint(fromScreen: e.locationInWindow) ?? .zero : e.locationInWindow, from: nil) }
    private func hover(_ p: CGPoint?) {
        hovered = p
        guard !stage.isMoving else { return }
        onHover(p.flatMap { stage.find($0, in: things) }, p)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseMoved(with e: NSEvent) { hover(place(e)) }
    override func mouseEntered(with e: NSEvent) { hover(place(e)) }
    override func mouseExited(with e: NSEvent) { hover(nil) }

    override func mouseDown(with e: NSEvent) { (pressed, isDragging) = (place(e), false) }
    override func mouseDragged(with e: NSEvent) {
        guard let from = pressed else { return }
        let p = place(e)
        if !isDragging {
            guard hypot(p.x - from.x, p.y - from.y) > 3 else { return }
            isDragging = true
            onHover(nil, nil)
            stage.hold()
        }
        if e.modifierFlags.contains(.shift) { stage.slide(p.x - from.x, p.y - from.y) } else { stage.turn(p.x - from.x, p.y - from.y) }
        pressed = p
    }
    override func mouseUp(with e: NSEvent) {
        defer { pressed = nil }
        if isDragging { isDragging = false; stage.letGo(); return hover(place(e)) }
        guard pressed != nil else { return }
        onPick(stage.find(place(e), in: things), e.clickCount)
    }

    private var ending: DispatchWorkItem?
    /// A scroll has no clear end on every mouse, so it ends when nothing has come for a moment.
    private func endSoon() {
        ending?.cancel()
        let w = DispatchWorkItem { [weak self] in guard let self else { return }; self.stage.letGo(); self.hover(self.hovered) }
        ending = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: w)
    }
    /// Whose a scroll is, is settled when it starts and holds to its end.
    private var isZooming = false
    override func scrollWheel(with e: NSEvent) {
        if e.phase == .began || e.phase == .mayBegin || e.phase == [] && e.momentumPhase == [] { isZooming = scrollZooms || e.modifierFlags.contains(.option) }
        guard isZooming else { return super.scrollWheel(with: e) }
        // What a flick leaves behind would go on zooming after the fingers have left.
        guard e.momentumPhase == [] else { return }
        let d = e.hasPreciseScrollingDeltas ? e.scrollingDeltaY : e.scrollingDeltaY * 8
        guard d != 0 else { return }
        onHover(nil, nil)
        stage.hold()
        stage.zoom(by: exp(d * 0.006), at: place(e), on: things)
        endSoon()
    }
    override func magnify(with e: NSEvent) {
        onHover(nil, nil)
        stage.hold()
        stage.zoom(by: 1 + e.magnification, at: place(e), on: things)
        endSoon()
    }
}
