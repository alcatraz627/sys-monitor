import ClaudeMacKit
import CoreGraphics

/// How large everything in the panel and Settings is drawn.
///
/// Every measurement is written as `12.pt` and multiplied here, so the layout
/// is done once at its true size. Nothing is drawn small and stretched, which
/// is what made an earlier zoom blur and drift: docs/15-zoom.md.
public typealias UISize = SettingsKit.Size

extension UISize {
    /// One factor for every measurement, so the steps are the app's own.
    var factor: CGFloat {
        switch self { case .smallest: 0.8; case .small: 0.9; case .medium: 1; case .large: 1.2; case .largest: 1.4 }
    }

    /// The factor in use. Set by the settings store, read while drawing; the
    /// views are rebuilt when it changes.
    static var current: CGFloat = 1
}

extension BinaryInteger {
    var pt: CGFloat { CGFloat(self) * UISize.current }
}

extension BinaryFloatingPoint {
    var pt: CGFloat { CGFloat(self) * UISize.current }
}
