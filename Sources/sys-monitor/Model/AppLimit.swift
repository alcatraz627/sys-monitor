import Foundation

/// Tell the owner when everything an app or project runs passes this much
/// memory. A notice only: nothing is stopped by it.
public struct AppLimit: Codable, Equatable, Sendable, Identifiable {
    public var name: String
    /// True when the name is a project and not an app.
    public var project: Bool
    public var gb: Double
    public var id: String { (project ? "p/" : "a/") + name }
}
