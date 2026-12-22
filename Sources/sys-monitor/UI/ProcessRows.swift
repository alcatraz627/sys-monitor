import SwiftUI

/// Works out which process rows the panel shows, and in what order.
///
/// A sweep of 1,400 processes is filtered, sorted and cut once per reading,
/// however many times the panel redraws in between. A plain class on purpose:
/// it is a memory of the last answer, and changing it must not redraw anything.
@MainActor
final class ProcessRows {
    struct Request: Equatable {
        var generation: UInt64 = 0
        var sort: SettingsStore.ProcSort = .cpu
        var search = ""
        var view = ListView.processes
        /// What each process listens on, for a search like ":3000".
        var ports: [Int32: [UInt16]] = [:]
        var pins: Set<Int32> = []
        var limit = 10
        /// The order to keep while the pointer is over the list.
        var held: [Int32]?
    }

    struct Answer {
        var rows: [ProcSample] = []
        /// How many processes or apps match the search.
        var matching = 0
        /// The largest value of the sorted metric, which the row bars scale to.
        var top = 0.0
    }

    private var last: (request: Request, answer: Answer)?
    private var smoothed: [Int32: Double] = [:]
    private var smoothedGeneration: UInt64 = 0

    func answer(_ request: Request, from processes: Metric<[ProcSample]>) -> Answer {
        guard case .ok(let all) = processes else { return Answer() }
        if let last, last.request == request { return last.answer }
        smooth(all, generation: request.generation)

        let rows = PanelRootView.addUp(all, by: request.view)
        let matching = Self.filter(rows, by: request.search, ports: request.ports)
        var answer = Answer(matching: matching.count)
        if let held = request.held, !held.isEmpty {
            // Same rows, same places, fresh figures. A process that ended
            // drops out; one that began waits until the pointer leaves.
            let byPid = Dictionary(rows.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
            answer.rows = held.compactMap { byPid[$0] }
        } else {
            let sorted = matching.sorted { before($0, $1, request.sort) }
            // Someone who typed a whole name or number means that one.
            let exact = request.search.isEmpty ? [] : sorted.filter { Self.isExactly($0, request.search) }
            let ranked = exact.isEmpty ? sorted : exact + sorted.filter { !Self.isExactly($0, request.search) }
            let pinned = request.pins.isEmpty ? [] : ranked.filter { request.pins.contains($0.pid) }
            let rest = request.pins.isEmpty ? ranked : ranked.filter { !request.pins.contains($0.pid) }
            answer.rows = pinned + rest.prefix(max(0, request.limit - pinned.count))
        }
        answer.top = answer.rows.map { Self.value($0, request.sort) }.max() ?? 0
        last = (request, answer)
        return answer
    }

    /// The figure a sort goes by.
    static func value(_ p: ProcSample, _ sort: SettingsStore.ProcSort) -> Double {
        switch sort {
        case .cpu:  return p.cpu
        case .mem:  return Double(p.memBytes)
        case .disk: return p.diskBps
        case .net:  return p.netBps
        case .pwr:  return p.watts
        }
    }

    /// CPU ranks by a running average, so a process that spikes for one
    /// reading does not jump the queue. The rest are ranked as read: someone
    /// sorting by disk or network is looking for the burst.
    private func before(_ a: ProcSample, _ b: ProcSample, _ sort: SettingsStore.ProcSort) -> Bool {
        let x, y: Double
        if sort == .cpu {
            x = steady(a); y = steady(b)
        } else {
            x = Self.value(a, sort); y = Self.value(b, sort)
        }
        if x != y { return x > y }
        if sort == .cpu { if a.memBytes != b.memBytes { return a.memBytes > b.memBytes } }
        else if a.cpu != b.cpu { return a.cpu > b.cpu }
        return a.pid < b.pid
    }

    /// The running average of a process, or of all an app or project holds.
    private func steady(_ p: ProcSample) -> Double {
        p.members > 1 ? p.memberPids.reduce(0) { $0 + (smoothed[$1] ?? 0) } : smoothed[p.pid] ?? p.cpu
    }

    private func smooth(_ all: [ProcSample], generation: UInt64) {
        guard generation != smoothedGeneration else { return }
        smoothedGeneration = generation
        var next: [Int32: Double] = [:]
        next.reserveCapacity(all.count)
        for p in all { next[p.pid] = 0.4 * p.cpu + 0.6 * (smoothed[p.pid] ?? 0) }
        smoothed = next
    }

    /// A limit (">5:cpu"), a port (":3000"), a pid, or words found in any of a
    /// process's names.
    static func filter(_ rows: [ProcSample], by search: String, ports: [Int32: [UInt16]] = [:]) -> [ProcSample] {
        let raw = search.trimmingCharacters(in: .whitespaces)
        if raw.isEmpty { return rows }
        if raw.hasPrefix(":"), raw.dropFirst().allSatisfy(\.isNumber) {
            let holders = Set(ports.filter { $0.value.contains { String($0).hasPrefix(raw.dropFirst()) } }.keys)
            return rows.filter { holders.contains($0.pid) || !holders.isDisjoint(with: $0.memberPids) }
        }
        if let limit = ProcessList.thresholdFilter(raw) { return rows.filter(limit) }
        if raw.allSatisfy(\.isNumber) { return rows.filter { String($0.pid).contains(raw) } }
        let words = raw.lowercased().split(separator: " ")
        return rows.filter { p in
            let names = [p.name, p.title, p.identity?.detail ?? "", p.identity?.project ?? "", p.owner].map { $0.lowercased() }
            return words.allSatisfy { w in names.contains { $0.contains(w) } }
        }
    }

    static func isExactly(_ p: ProcSample, _ search: String) -> Bool {
        let raw = search.trimmingCharacters(in: .whitespaces).lowercased()
        return p.title.lowercased() == raw || String(p.pid) == raw
    }

    /// Plain text unless there is a search: marked text costs more to draw.
    static func text(_ s: String, _ search: String) -> Text {
        search.isEmpty ? Text(verbatim: s) : Text(marked(s, search))
    }

    /// The text with every searched word lit where it appears.
    static func marked(_ text: String, _ search: String) -> AttributedString {
        var out = AttributedString(text)
        for word in search.split(separator: " ") where !word.contains(":") {
            var from = out.startIndex
            while from < out.endIndex, let r = out[from...].range(of: word, options: .caseInsensitive) {
                out[r].backgroundColor = Color.accentColor.opacity(0.32)
                from = r.upperBound
            }
        }
        return out
    }
}
