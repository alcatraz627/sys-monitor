import Foundation

/// Free and total space on the startup disk, as Finder shows them.
///
/// Two parts. What is empty right now is one cheap system call, made on every
/// read. What macOS could clear to make room (caches, old snapshots) takes it
/// a tenth of a second to work out, so that part is asked for off to the side,
/// at most once a minute, and added on.
final class DiskSpaceSampler: @unchecked Sendable {
    private let lock = NSLock()
    private var clearable: UInt64?
    private var askedAt: TimeInterval = 0
    private let queue = DispatchQueue(label: "sys-monitor.diskspace", qos: .utility)

    /// With `waiting` false the answer comes at once and the slow part arrives
    /// for a later read; until it first has, the answer is nil.
    func read(waiting: Bool = true) -> DiskSpaceSample? {
        guard let empty = Self.empty() else { return nil }
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        let due = askedAt == 0 || now - askedAt > 60
        if due { askedAt = now }
        lock.unlock()
        if due { if waiting { ask() } else { queue.async { self.ask() } } }
        lock.lock(); defer { lock.unlock() }
        guard let clearable else { return nil }
        return DiskSpaceSample(freeBytes: min(empty.free + clearable, empty.total), totalBytes: empty.total)
    }

    private func ask() {
        let free = (try? URL(fileURLWithPath: "/").resourceValues(
            forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? 0
        let empty = Self.empty()?.free ?? 0
        // Zero means macOS would not say, so only the empty space is claimed.
        let extra = free > 0 && UInt64(free) > empty ? UInt64(free) - empty : 0
        lock.lock(); clearable = extra; lock.unlock()
    }

    private static func empty() -> (free: UInt64, total: UInt64)? {
        var buf = statfs()
        guard statfs("/", &buf) == 0, buf.f_blocks > 0 else { return nil }
        let block = UInt64(buf.f_bsize)
        return (UInt64(buf.f_bavail) * block, UInt64(buf.f_blocks) * block)
    }
}
