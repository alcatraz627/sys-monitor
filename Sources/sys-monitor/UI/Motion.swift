import AppKit
import SwiftUI

/// How things move in sys-monitor: two speeds and one curve, shared with
/// Switchboard and the session hub so the owner's apps feel the same. With
/// Reduce Motion on nothing slides; it is simply in its new place.
///
/// Every animation in the app uses one of these. `--self-test` reads the
/// sources and fails on any other.
enum Motion {
    static let fastTime = 0.13
    static let slowTime = 0.26

    static var reduced: Bool { still || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    /// `--still` holds everything in place, to measure what motion costs.
    private static let still = CommandLine.arguments.contains("--still")

    /// A value changed where it stands, or a hover or press.
    static var fast: Animation? { reduced ? nil : .timingCurve(0.2, 0, 0, 1, duration: fastTime) }
    /// Something opened, closed or moved to another place.
    static var slow: Animation? { reduced ? nil : .timingCurve(0.2, 0, 0, 1, duration: slowTime) }

    /// The one loop: grey rows while a first reading is awaited.
    static var breathe: Animation? { reduced ? nil : .easeInOut(duration: 0.8).repeatForever(autoreverses: true) }
    /// The ring that marks a change of verdict. Longer, because it is the one
    /// thing meant to be caught from the corner of an eye.
    static var ripple: Animation? { reduced ? nil : .timingCurve(0.2, 0, 0, 1, duration: 0.7) }

    /// One pass of the slow wave behind the app's name in Settings, and of the
    /// marker that crosses the speed preview. Both are drawn by the window
    /// server and stop while the window cannot be seen.
    static let driftTime = 14.0
    static let sweepTime = 10.0

    /// Lifts four points into place while fading in; fades out where it was.
    static var arrive: AnyTransition {
        reduced ? .identity : .asymmetric(insertion: .opacity.combined(with: .offset(y: -4)), removal: .opacity)
    }
}

/// A control that gives a little under the pointer when pressed.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(Motion.fast, value: configuration.isPressed)
    }
}
