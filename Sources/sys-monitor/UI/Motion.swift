import AppKit
import ClaudeMacKit
import SwiftUI

/// How things move in sys-monitor: the speeds and the curve every one of the
/// owner's apps shares, from the kit, and the few movements only this app has.
///
/// Every animation in the app uses one of these. `--self-test` reads the
/// sources and fails on any other.
typealias Motion = KitMotion
typealias PressStyle = KitPressStyle

extension KitMotion {
    static var reduced: Bool { still }

    /// The ring that marks a change of verdict. Longer, because it is the one
    /// thing meant to be caught from the corner of an eye.
    static var ripple: Animation? { still ? nil : .timingCurve(0.2, 0, 0, 1, duration: 0.7) }

    /// A button at the panel's foot coming alive under the pointer: a little past
    /// where it stops, and back.
    static var flourish: Animation? { still ? nil : .spring(response: 0.38, dampingFraction: 0.58) }
    /// The heartbeat drawn through the Activity Monitor button.
    static var pulse: Animation? { still ? nil : .timingCurve(0.3, 0, 0.3, 1, duration: 0.55) }

    /// One pass of the slow wave behind the app's name in Settings, and of the
    /// marker that crosses the speed preview. Both are drawn by the window
    /// server and stop while the window cannot be seen.
    static let driftTime = 14.0
    static let sweepTime = 10.0

    /// One turn of a fan's blades in the Sensors tab, at its slowest and at its
    /// fastest. Any quicker and the blades seem to turn backwards at this few pictures a second.
    static func fanTime(pace: Double) -> Double { 5.5 - 3.1 * pace }
    static let fanRate = CAFrameRateRange(minimum: 12, maximum: 24, preferred: 20)

    /// The lid of the 3D Mac: how often the real one is looked at, and how often it is drawn on its way.
    static let lidLook = 0.25, lidStep = 1.0 / 30

    /// One page in the place of another: the old one is gone at once and the new
    /// one fades in, so their words never lie over each other.
    static var swap: AnyTransition { still ? .identity : .asymmetric(insertion: .opacity, removal: .identity) }

    /// Lifts four points into place while fading in; fades out where it was.
    static var arrive: AnyTransition {
        still ? .identity : .asymmetric(insertion: .opacity.combined(with: .offset(y: -4)), removal: .opacity)
    }
}
