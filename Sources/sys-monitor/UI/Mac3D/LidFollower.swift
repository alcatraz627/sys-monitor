import Foundation

/// Keeps the lid in the picture where the real one is.
///
/// It looks a few times a second, and as often as the eye needs only while the
/// lid is on its way. It works on a queue of its own and hands each step to the
/// painter; the page hears only that a movement began and where it ended.
final class LidFollower: @unchecked Sendable {
    enum Goal: Equatable { case nothing, real, at(Double) }
    private let queue = DispatchQueue(label: "sys-monitor.lid", qos: .userInitiated)
    private let draw: (Double) -> Void
    /// Nil when the lid sets off, and its angle when it has come to rest. On the main thread.
    private let told: @MainActor (Double?) -> Void
    /// Stands in for the sensor in a rehearsal.
    nonisolated(unsafe) static var pretend: Double?
    // Only on the queue.
    private var path: LidPath, goal = Goal.nothing, jumps = false
    private var sensor: LidSensor?, hasLooked = false
    private var clock: DispatchSourceTimer?, isFast = false

    init(at degrees: Double, draw: @escaping (Double) -> Void, told: @escaping @MainActor (Double?) -> Void) {
        (path, self.draw, self.told) = (LidPath(degrees), draw, told)
    }

    /// What to follow from now on. `nothing` leaves the lid where it is and stops looking.
    func follow(_ g: Goal, jumps: Bool) {
        queue.async { [self] in
            self.jumps = jumps
            guard g != goal else { return }
            goal = g
            if g == .nothing { stop() } else { step(); if clock == nil { run(fast: path.isMoving) } }
        }
    }
    private func stop() {
        clock?.cancel()
        clock = nil
        // Left half way, the page would wait for an end that never comes.
        if path.isMoving { path = LidPath(path.shown); tell(path.shown) }
    }
    private func run(fast: Bool) {
        if case .at = goal, !fast { clock?.cancel(); clock = nil; return }
        guard clock == nil || fast != isFast else { return }
        clock?.cancel()
        isFast = fast
        let wait = fast ? Motion.lidStep : Motion.lidLook, t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + wait, repeating: wait, leeway: .milliseconds(fast ? 4 : 60))
        t.setEventHandler { [weak self] in self?.step() }
        t.resume()
        clock = t
    }
    private func step() {
        var to: Double?
        switch goal {
        case .nothing:   return
        case .at(let d): to = d
        case .real:
            if let p = Self.pretend { to = p; break }
            if !hasLooked { hasLooked = true; sensor = LidSensor() }
            // This Mac has none, so there is nothing to look for.
            guard let sensor else { return stop() }
            to = sensor.read()
        }
        guard let to else { return }
        switch path.step(to: to, jumps: jumps) {
        case .rest:   return
        case .began:  tell(nil); draw(path.shown); run(fast: true)
        case .moving: draw(path.shown)
        case .ended:  draw(path.shown); tell(path.shown); run(fast: false)
        }
    }
    private func tell(_ d: Double?) { DispatchQueue.main.async { [told] in MainActor.assumeIsolated { told(d) } } }
}
