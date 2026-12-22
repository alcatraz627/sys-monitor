import CoreGraphics

/// How large everything in the panel and Settings is drawn.
///
/// Every measurement is written as `12.pt` and multiplied here, so the layout
/// is done once at its true size. Nothing is drawn small and stretched, which
/// is what made an earlier zoom blur and drift: docs/15-zoom.md.
public enum UISize: String, CaseIterable, Sendable {
    case small, medium, large

    public var factor: CGFloat { self == .small ? 0.9 : self == .medium ? 1 : 1.2 }
    public var displayName: String { self == .small ? "Small" : self == .medium ? "Medium" : "Large" }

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
