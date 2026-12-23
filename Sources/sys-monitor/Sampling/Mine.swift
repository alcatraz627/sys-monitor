import Foundation

/// The Mac claimed for the person at it: while it is on, zrecover runs agents'
/// heavy jobs at a low priority. This app only turns it on and off and says how
/// it stands, and is silent on a Mac whose zrecover does not have it.
struct Mine: Equatable, Sendable {
    var on = false
    /// The app that turned it on by itself, such as a game. Nil when a person did.
    var startedBy: String?
    var until: Int?
    /// A round set for later.
    var booked: Booked?
    var slowed = 0
    struct Booked: Equatable, Sendable { var from: Int; var until: Int? }

    enum Choice: Hashable, Sendable { case off, hour, on
        var command: [String] {
            switch self {
            case .off:  return ["mine", "off"]
            case .hour: return ["mine", "1h"]
            case .on:   return ["mine"]
            }
        }
    }
    var choice: Choice { !on ? .off : until == nil ? .on : .hour }

    static func read(_ data: Data) -> Mine? {
        guard let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let on = d["on"] as? Bool else { return nil }
        func time(_ v: Any?) -> Int? { (v as? NSNumber)?.intValue }
        let why = d["why"] as? String
        var m = Mine(on: on, startedBy: on && why != "owner" ? why : nil, until: on ? time(d["until"]) : nil, slowed: time(d["slowed"]) ?? 0)
        if let b = d["booked"] as? [String: Any], let from = time(b["from"]) { m.booked = .init(from: from, until: time(b["until"])) }
        return m
    }
}

/// Asking costs zrecover a start of its own, so it is asked when the panel
/// opens, after a choice, and twice a minute while the panel stays open.
@MainActor
final class MineModel: ObservableObject {
    static let shared = MineModel()
    /// Nil until zrecover has answered, and for good where it has no such command.
    @Published private(set) var state: Mine?
    @Published private(set) var busy = false
    @Published private(set) var problem: String?
    /// The time the row counts from, moved on once a minute and only while the panel is open.
    @Published private(set) var now = Int(Date().timeIntervalSince1970)
    /// Set by a render, which must not ask the real one.
    static var fixture: Mine?

    private var last = Date.distantPast
    private var asking = false

    /// For a render of a Mac whose zrecover has no such command.
    func forget() { state = nil; last = Date() }

    func look(now: Date = Date()) {
        let t = Int(now.timeIntervalSince1970)
        if t / 60 != self.now / 60 { self.now = t }
        if let f = Self.fixture { state = f; return }
        guard Safeguard.tool != nil, !asking, !busy, now.timeIntervalSince(last) >= 30 else { return }
        last = now
        asking = true
        Task.detached(priority: .utility) {
            let answer = (try? Safeguard.run(["mine", "--json"]).get()).flatMap(Mine.read)
            await MainActor.run {
                self.asking = false
                if !self.busy, answer != self.state { self.state = answer }
            }
        }
    }

    func choose(_ c: Mine.Choice) {
        if Self.fixture != nil {
            Self.fixture = Mine(on: c != .off, until: c == .hour ? Int(Date().timeIntervalSince1970) + 3600 : nil)
            return look()
        }
        guard !busy else { return }
        busy = true
        problem = nil
        Task.detached(priority: .userInitiated) {
            var refused: String?
            if case .failure(let e) = Safeguard.run(c.command) { refused = e.text }
            let said = refused, answer = (try? Safeguard.run(["mine", "--json"]).get()).flatMap(Mine.read)
            await MainActor.run {
                self.busy = false
                self.problem = said
                // zrecover finds the jobs on its next scan, so the count is asked for again soon.
                self.last = Date().addingTimeInterval(c == .off ? 0 : -25)
                self.now = Int(Date().timeIntervalSince1970)
                if let answer { self.state = answer }
            }
        }
    }
}
