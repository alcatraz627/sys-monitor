/// The one-word answer to "how is my Mac", and who is behind it.
///
/// It is built from the same severities that colour the menu bar and the
/// panel, so the word can never disagree with the colours.
public struct Verdict: Sendable, Equatable {
    public enum Level: String, Sendable { case calm, busy, overloaded, waiting }
    public let level: Level
    public let headline: String
    /// The app doing the most about it, when there is one worth naming.
    public let who: String?

    /// `users` is what each app is using now: cores for CPU, bytes for memory.
    public static func make(cpu: MetricSeverity, memory: MetricSeverity,
                            utilisation: Double?, users: [AppUse],
                            heat: Heat = .normal, memoryIsRead: Bool = true) -> Verdict {
        guard let utilisation else { return Verdict(level: .waiting, headline: "Reading", who: nil) }
        // Memory first: a Mac short of memory feels slow even when the CPU is idle.
        if memory != .normal, memory >= cpu {
            return Verdict(level: memory == .critical ? .overloaded : .busy, headline: "Short on memory",
                           who: users.max { $0.bytes < $1.bytes }?.name)
        }
        let top = users.max { $0.cores < $1.cores }.flatMap { $0.cores >= 0.5 ? $0.name : nil }
        switch cpu {
        case .critical: return Verdict(level: .overloaded, headline: "Overloaded", who: top)
        case .warn:     return Verdict(level: .busy, headline: "Busy", who: top)
        case .normal where heat >= .slowed:
            return Verdict(level: heat == .severe ? .overloaded : .busy, headline: "Slowed by heat", who: top)
        // Calm is a word about both, so it needs both.
        case .normal where !memoryIsRead: return Verdict(level: .waiting, headline: "Memory not read", who: nil)
        case .normal:
            // Working hard without a queue is not trouble, so it keeps the calm colour.
            return Verdict(level: .calm, headline: utilisation >= 0.5 ? "Working" : "Calm", who: top)
        }
    }
}

/// What one app is using, its helpers and scripts included.
public struct AppUse: Sendable, Equatable {
    public let name: String
    /// 1 is one whole core.
    public let cores: Double
    public let bytes: UInt64
    public let processes: Int

    /// Add processes up by the app they belong to, most CPU first.
    public static func total(_ procs: [ProcSample], owner: (ProcSample) -> String) -> [AppUse] {
        var sum: [String: (c: Double, b: UInt64, n: Int)] = [:]
        for p in procs {
            let k = owner(p), old = sum[k] ?? (0, 0, 0)
            sum[k] = (old.c + p.cpu, old.b &+ p.memBytes, old.n + 1)
        }
        return sum.map { AppUse(name: $0.key, cores: $0.value.c, bytes: $0.value.b, processes: $0.value.n) }
            .sorted { ($0.cores, $0.bytes, $1.name) > ($1.cores, $1.bytes, $0.name) }
    }
}
