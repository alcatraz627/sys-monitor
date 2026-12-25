import Foundation
import Darwin

/// Enumerates running processes and reads cumulative CPU time + resident
/// size for each. Uses `proc_listpids` (two-call sizing) then a single
/// `proc_pidinfo(PROC_PIDTASKINFO)` per PID — `pti_total_user +
/// pti_total_system` is the canonical CPU-time pair. The kernel reports it
/// in mach ticks; it is converted to nanoseconds here so the coordinator can
/// delta straight against wall-clock elapsed seconds.
///
/// `proc_pid_rusage` IS used (once per PID) for the cumulative disk-I/O bytes
/// that feed the per-process disk rate — there is no `PROC_PIDTASKINFO` field
/// for that. It roughly doubles this sampler's syscall count, which is the
/// main reason process sampling runs ONLY on the open tier and only every
/// 2nd tick. (An earlier version avoided rusage entirely; the per-process
/// disk I/O feature reintroduced it. See docs/11-perf-audit.md finding #1 for
/// a deferral that would skip it for non-displayed PIDs under a CPU sort.)
///
/// Per-process memory is `ri_phys_footprint`, which is what Activity
/// Monitor's "Memory" column shows, with RSS as the fallback when rusage is
/// denied. An earlier version used RSS throughout on the belief that rusage
/// was privilege-denied for other users' PIDs; measured on macOS 26.6, every
/// one of the 620 PIDs that answered `PROC_PIDTASKINFO` also answered
/// `proc_pid_rusage`, so RSS bought no coverage. See docs/12-parity-baseline.md.
///
/// This sampler sees ONLY the user's own processes. 321 of 941 PIDs on a
/// typical desktop return EPERM from `PROC_PIDTASKINFO`, including launchd
/// and WindowServer; `ps` and `top` see them because they carry
/// `com.apple.system-task-ports.read`, which an ad-hoc-signed binary cannot.
/// `RestrictedProcessReader` supplies the rest by asking `ps`.
///
/// Vanished / privilege-denied PIDs are simply skipped (the `proc_pidinfo`
/// race between listing and reading is normal on a busy system; skipping
/// is the documented fix, not retrying).
public final class ProcessSampler: Sampler {
    public init() {}

    /// Names already read, by pid, each with a mark that tells a reused pid
    /// from the process that had it before: the short name in `read`, the start
    /// time in `readUsage`. One sampler uses one of the two.
    private var names: [Int32: (short: UInt64, name: String, parent: Int32)] = [:]

    /// Drop the names of processes that have ended.
    public func forget(except live: Set<Int32>) {
        if names.count > live.count { names = names.filter { live.contains($0.key) } }
    }

    /// Nanoseconds per mach tick, as numerator and denominator. Fixed for the
    /// life of the machine, so it is read once.
    private static let timebase: (numer: UInt64, denom: UInt64) = {
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        return (UInt64(max(tb.numer, 1)), UInt64(max(tb.denom, 1)))
    }()

    /// Convert a mach tick count to nanoseconds. Splits the division so a
    /// long-lived process's tick count cannot overflow on the multiply.
    static func machTicksToNs(_ ticks: UInt64) -> UInt64 {
        let (n, d) = timebase
        if n == d { return ticks }
        return (ticks / d) &* n &+ (ticks % d) &* n / d
    }

    /// CPU time and memory only, one system call a process where `read` makes
    /// three. The minute history needs nothing else, and runs all day.
    public func readUsage() throws -> [ProcRaw] {
        let pids = try Self.pids()
        var out: [ProcRaw] = []
        out.reserveCapacity(pids.count)
        for pid in pids {
            var u = rusage_info_current()
            let ok = withUnsafeMutablePointer(to: &u) { p in
                p.withMemoryRebound(to: (rusage_info_t?).self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_CURRENT, $0) == 0
                }
            }
            guard ok else { continue }
            // When it started tells a reused number from the process before it.
            let name: String, parent: Int32
            if let known = names[pid], known.short == u.ri_proc_start_abstime {
                (name, parent) = (known.name, known.parent)
            } else {
                // A process that has ended but not been cleared away still
                // answers with its last figures, memory included, and no name.
                guard let found = ProcessIntrospection.name(for: pid) else { continue }
                (name, parent) = (found, ProcessIntrospection.parent(of: pid) ?? 0)
                names[pid] = (u.ri_proc_start_abstime, name, parent)
            }
            out.append(ProcRaw(pid: pid, ppid: parent, name: name,
                               cpuTimeNs: Self.machTicksToNs(u.ri_user_time &+ u.ri_system_time),
                               residentBytes: u.ri_resident_size, footprintBytes: u.ri_phys_footprint,
                               diskBytes: 0, energyNanojoules: 0,
                               endedNs: Self.machTicksToNs(u.ri_child_user_time &+ u.ri_child_system_time),
                               startedTicks: u.ri_proc_start_abstime))
        }
        forget(except: Set(pids))
        return out
    }

    /// Every process number in use, less the kernel's placeholder.
    private static func pids() throws -> [pid_t] {
        // Size probe — passing NULL buffer with 0 size returns the number
        // of bytes needed to hold every PID.
        let neededBytes = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        guard neededBytes > 0 else {
            throw SamplerError.unavailable(reason: "proc_listpids size probe failed")
        }
        let capacity = Int(neededBytes) / MemoryLayout<pid_t>.stride
        var pids = [pid_t](repeating: 0, count: capacity)
        let written = pids.withUnsafeMutableBufferPointer { buf -> Int32 in
            proc_listpids(
                UInt32(PROC_ALL_PIDS), 0,
                buf.baseAddress,
                Int32(buf.count * MemoryLayout<pid_t>.stride)
            )
        }
        guard written > 0 else {
            throw SamplerError.unavailable(reason: "proc_listpids fetch failed")
        }
        let validCount = Int(written) / MemoryLayout<pid_t>.stride
        return pids.prefix(validCount).filter { $0 > 0 }
    }

    public func read() throws -> [ProcRaw] {
        let pids = try Self.pids()

        var result: [ProcRaw] = []
        result.reserveCapacity(pids.count)
        var nameBuf = [CChar](repeating: 0, count: 256)

        for pid in pids {
            var info = proc_taskinfo()
            let rc = withUnsafeMutablePointer(to: &info) { ptr -> Int32 in
                proc_pidinfo(
                    pid, PROC_PIDTASKINFO, 0,
                    ptr, Int32(MemoryLayout<proc_taskinfo>.size)
                )
            }
            // rc == 0 typically means the PID vanished between listing and
            // querying; rc < 0 means permission denied. Both are "skip,
            // don't error" per the unavailable-PID contract.
            if rc <= 0 { continue }

            // Name via proc_name — returns the short "comm" name (up to
            // about 16 chars on macOS). Empty-name fallback to "[pid N]"
            // is handled in the UI, not here.
            // Parent pid for tree roll-up. `proc_taskinfo` carries no ppid,
            // so this is a second call per pid — the SHORT variant, which is
            // the cheapest struct that has it. Open-tier only, like the rest
            // of process enumeration.
            var shortInfo = proc_bsdshortinfo()
            let ppid: Int32 = withUnsafeMutablePointer(to: &shortInfo) { ptr -> Int32 in
                let rc = proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0,
                                      ptr, Int32(MemoryLayout<proc_bsdshortinfo>.size))
                return rc > 0 ? Int32(bitPattern: ptr.pointee.pbsi_ppid) : 0
            }

            // The first eight letters of the short name, as one number.
            let short = withUnsafeBytes(of: &shortInfo.pbsi_comm) { $0.loadUnaligned(as: UInt64.self) }
            let name: String
            if let known = names[pid], known.short == short {
                name = known.name
            } else {
                let nameLen = nameBuf.withUnsafeMutableBufferPointer { buf -> Int32 in
                    proc_name(pid, buf.baseAddress, UInt32(buf.count))
                }
                name = (nameLen > 0) ? String(cString: nameBuf) : ""
                names[pid] = (short, name, 0)
            }

            // The kernel reports these in mach ticks, not nanoseconds. On Intel
            // the two are the same; on Apple Silicon a tick is 125/3 ns, so
            // reading them as nanoseconds shows every process at 1/42 of its
            // real CPU.
            let cpuTimeNs = Self.machTicksToNs(info.pti_total_user &+ info.pti_total_system)

            // Lifetime disk bytes via rusage — feeds the per-process disk
            // rate. Denied (other-user) pids report 0 and simply rank at
            // the bottom of a disk sort; that's the honest floor without
            // root.
            var usage = rusage_info_current()
            let gotUsage = withUnsafeMutablePointer(to: &usage) { ptr -> Bool in
                ptr.withMemoryRebound(to: (rusage_info_t?).self, capacity: 1) { reb in
                    proc_pid_rusage(pid, RUSAGE_INFO_CURRENT, reb) == 0
                }
            }
            let diskBytes = gotUsage
                ? usage.ri_diskio_bytesread &+ usage.ri_diskio_byteswritten
                : 0
            // Same call, same struct, one more field. Footprint is what
            // Activity Monitor shows; RSS below is only the fallback.
            let footprintBytes = gotUsage ? usage.ri_phys_footprint : 0
            // Third field off the same call. Measured live at 0.112 W for a
            // node process over a 5.01 s interval, readable for every visible
            // pid without root.
            let energyNj = gotUsage ? usage.ri_energy_nj : 0

            result.append(ProcRaw(
                pid: pid,
                ppid: ppid,
                name: name,
                cpuTimeNs: cpuTimeNs,
                residentBytes: info.pti_resident_size,
                footprintBytes: footprintBytes,
                diskBytes: diskBytes,
                energyNanojoules: energyNj
            ))
        }
        return result
    }
}
