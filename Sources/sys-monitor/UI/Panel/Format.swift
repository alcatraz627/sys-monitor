import AppKit
import SwiftUI

// Width-stable throughput text: the glyph's 5-char value grammar plus
// "/s", so panel numbers stop jittering sideways every tick. The one
// divergence: the glyph renders zero as blank (its arrow opacity speaks
// for it); the panel has no second channel, so zero shows explicitly.
func formatBps(_ bps: Double, unit: ThroughputUnit) -> String {
    if bps < 0  { return "—" }
    if bps < 50 { return "  0K\(unit.letter)/s" }
    return GlyphRenderer.formatBps(bps, unit: unit) + "/s"
}

/// Disk sizes count in thousands, as Finder and the maker's label do. Memory
/// counts in 1,024s, as Activity Monitor does.
func formatDisk(_ bytes: UInt64) -> String {
    let b = Double(bytes)
    if b >= 1e12 { return String(format: "%.2f TB", b / 1e12) }
    if b >= 1e9  { return String(format: b >= 1e11 ? "%.0f GB" : "%.1f GB", b / 1e9) }
    if b >= 1e6  { return String(format: "%.0f MB", b / 1e6) }
    return String(format: "%.0f KB", b / 1e3)
}

func formatBytes(_ bytes: Double) -> String {
    // Three figures at most, so it fits its column.
    if bytes >= 10 * 1_073_741_824 { return String(format: "%.1f GB", bytes / 1_073_741_824) }
    if bytes >= 1_073_741_824 { return String(format: "%.2f GB", bytes / 1_073_741_824) }
    if bytes >= 1_048_576     { return String(format: "%.0f MB", bytes / 1_048_576) }
    if bytes >= 1_024         { return String(format: "%.0f KB", bytes / 1_024) }
    return String(format: "%.0f B", bytes)
}

/// This process's physical memory footprint in bytes — the number Activity
/// Monitor shows in its "Memory" column (`ri_phys_footprint`), not resident
/// size. Always readable for our own PID (no privilege needed). Returns 0 if
/// the syscall fails, so callers can fall back to RSS. Internal so the
/// self-test can exercise it.
func currentProcessFootprintBytes() -> UInt64 {
    var usage = rusage_info_current()
    let ok = withUnsafeMutablePointer(to: &usage) { ptr -> Bool in
        ptr.withMemoryRebound(to: (rusage_info_t?).self, capacity: 1) { reb in
            proc_pid_rusage(getpid(), RUSAGE_INFO_CURRENT, reb) == 0
        }
    }
    return ok ? usage.ri_phys_footprint : 0
}
