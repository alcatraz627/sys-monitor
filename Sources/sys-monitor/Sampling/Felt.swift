import Foundation

// What went wrong on this Mac that a person there would have noticed, and what was
// behind it. The widget compiles this file too, so it may use nothing from the app
// but the history. The rules and their reasons: docs/22-what-happened-widget.md

/// One kind of trouble over the past day, with every spell of it.
struct Felt: Equatable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable { case slow, memory, heat, battery, stopped, crashed, froze, missing }
    struct Spell: Equatable, Sendable { var from: Int; var to: Int }

    var kind: Kind
    /// What was behind it, the likeliest first. Empty when nothing stood out.
    var who: [String]
    /// Seconds since 1970, oldest first.
    var spells: [Spell]
    var isNow = false
    /// How often, for something that happens in a moment.
    var times = 0
    /// "60 to 23%", or why it was stopped.
    var detail: String?

    var id: String { kind.rawValue + (who.first ?? "") }
    var last: Int { spells.last?.to ?? 0 }
    var minutes: Int { spells.reduce(0) { $0 + ($1.to - $1.from) / 60 } }

    var word: String {
        switch kind {
        case .slow: return "Slow"
        case .memory: return "Memory short"
        case .heat: return "Hot"
        case .battery: return "Battery"
        case .stopped: return "Stopped"
        case .crashed: return "Crashed"
        case .froze: return "Froze"
        case .missing: return "Missing"
        }
    }

    // MARK: - The rules

    /// Shorter than this passes unnoticed.
    static let least = 3
    /// Spells closer than this are one, in seconds.
    static let apart = 240
    /// Nothing is "now" for longer than this after its last minute.
    private static let fresh = 180

    static func isSlow(_ m: HistoryMinute) -> Bool { m.away == nil && m.queue >= 2 && m.cpu >= 0.85 }
    static func isHot(_ m: HistoryMinute) -> Bool { m.away == nil && (m.hot == 1 || (m.fan ?? 0) >= 60) }

    /// Everything felt in these minutes, and what the app saw happen to other programs.
    static func all(_ minutes: [HistoryMinute], gone: [Gone] = [], now: Int) -> [Felt] {
        var out: [Felt] = []
        func add(_ kind: Kind, _ felt: [Int], least: Int = least, by amount: (HistoryUser) -> Double, detail: ([Spell]) -> String? = { _ in nil }) {
            let runs = spells(felt, in: minutes).filter { $0.count >= least }
            guard let end = runs.last?.last else { return }
            let s = runs.map { Spell(from: minutes[$0[0]].t - minutes[$0[0]].span, to: minutes[$0[$0.count - 1]].t) }
            out.append(Felt(kind: kind, who: behind(Set(runs.joined()), in: minutes, by: amount), spells: s,
                            isNow: now - minutes[end].t <= fresh, detail: detail(s)))
        }
        add(.slow, minutes.indices.filter { isSlow(minutes[$0]) }, by: \.c)
        add(.memory, short(minutes), least: 1, by: { Double($0.m) })
        add(.heat, minutes.indices.filter { isHot(minutes[$0]) }, by: \.c) { spells in
            minutes.contains { m in m.hot == 1 && spells.contains { $0.from < m.t && m.t <= $0.to } } ? "slowed to cool" : "fans loud"
        }
        add(.battery, falling(minutes), least: 2, by: \.c) { spells in
            guard let s = spells.last, let a = minutes.first(where: { $0.t > s.from })?.bat, let b = minutes.last(where: { $0.t <= s.to })?.bat else { return nil }
            return "\(a) to \(b)%"
        }
        out += gone.filter { now - $0.at < 86_400 }.map {
            Felt(kind: $0.kind, who: [$0.name], spells: [.init(from: $0.at, to: $0.at)], isNow: $0.kind == .missing, times: $0.times, detail: $0.why)
        }
        return out.sorted { ($0.isNow ? 1 : 0, $0.last) > ($1.isNow ? 1 : 0, $1.last) }
    }

    /// These minutes as spells, each a list of their places in the history.
    private static func spells(_ felt: [Int], in all: [HistoryMinute]) -> [[Int]] {
        felt.reduce(into: []) { out, i in
            if let j = out.last?.last, all[i].t - all[j].t <= apart { out[out.count - 1].append(i) } else { out.append([i]) }
        }
    }

    /// When memory ran out: macOS says so, or a gigabyte is pushed out to the disk within five minutes.
    private static func short(_ m: [HistoryMinute]) -> [Int] {
        m.indices.filter { i in
            guard m[i].away == nil else { return false }
            if (m[i].low ?? 0) >= 4 { return true }
            let j = max(0, i - 5)
            return m[i].t - m[j].t <= 400 && m[i].swap - m[j].swap >= 1_000 && i > 0 && m[i].swap > m[i - 1].swap
        }
    }

    /// Every minute of a half hour that took ten percent or more. Said whoever was there: it is found on coming back.
    private static func falling(_ m: [HistoryMinute]) -> [Int] {
        var hit: Set<Int> = [], start = 0
        for i in m.indices {
            while m[i].t - m[start].t > 1_800 { start += 1 }
            // From the highest since then, so the time before it was unplugged is left out.
            guard let now = m[i].bat, let most = m[start...i].compactMap(\.bat).max(), most - now >= 10,
                  let top = (start...i).last(where: { m[$0].bat == most }) else { continue }
            hit.formUnion(top...i)
        }
        return hit.sorted()
    }

    /// Who took more in these minutes than in the rest of the day, the most first. What runs hard all
    /// day is not why ten minutes of it were different. A second one is named when it did half as much.
    static func behind(_ felt: Set<Int>, in all: [HistoryMinute], by amount: (HistoryUser) -> Double) -> [String] {
        var during: [String: Double] = [:], usual: [String: Double] = [:]
        for (i, m) in all.enumerated() {
            for u in m.who { if felt.contains(i) { during[u.n, default: 0] += amount(u) } else { usual[u.n, default: 0] += amount(u) } }
        }
        let n = Double(max(felt.count, 1)), rest = Double(all.count - felt.count)
        // An hour of other minutes is needed to know what is usual.
        let more = during.map { (name: $0.key, by: $0.value / n - (rest >= 60 ? (usual[$0.key] ?? 0) / rest : 0)) }
            .filter { $0.by > 0 }.sorted { ($0.by, $1.name) > ($1.by, $0.name) }
        guard let first = more.first else { return [] }
        return [first.name] + more.dropFirst().prefix(1).filter { $0.by >= first.by / 2 }.map(\.name)
    }

    /// Something that happened to a program, which only the app may look for.
    struct Gone: Codable, Equatable, Sendable {
        var kind: Kind
        var name: String
        /// The latest time, in seconds since 1970, and how often in the past day.
        var at: Int, times: Int
        var why: String?
    }
}
