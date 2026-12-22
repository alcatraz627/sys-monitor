import Darwin
import Foundation

/// Which ports a process waits for connections on: "what is on 3000" as a fact
/// about the process that holds it. What a port is for, and starting or
/// stopping the service behind it, belongs to other tools.
enum Ports {
    /// Above this macOS hands ports out by itself, so the number says nothing.
    static let assigned: UInt16 = 49_152

    /// The TCP ports one of this user's processes listens on, lowest first.
    /// Empty for a process owned by someone else.
    static func listening(_ pid: Int32) -> [UInt16] {
        let need = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard need > 0 else { return [] }
        let each = MemoryLayout<proc_fdinfo>.stride
        var files = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(need) / each + 8)
        let got = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &files, Int32(files.count * each))
        guard got > 0 else { return [] }
        var ports = Set<UInt16>()
        for f in files.prefix(Int(got) / each) where f.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
            var s = socket_fdinfo()
            let size = Int32(MemoryLayout<socket_fdinfo>.size)
            guard proc_pidfdinfo(pid, f.proc_fd, PROC_PIDFDSOCKETINFO, &s, size) == size,
                  s.psi.soi_kind == Int32(SOCKINFO_TCP),
                  s.psi.soi_proto.pri_tcp.tcpsi_state == Int32(TSI_S_LISTEN) else { continue }
            let raw = UInt16(truncatingIfNeeded: s.psi.soi_proto.pri_tcp.tcpsi_ini.insi_lport)
            ports.insert(UInt16(bigEndian: raw))
        }
        return ports.sorted()
    }

    static func all(_ pids: [Int32]) -> [Int32: [UInt16]] {
        var out: [Int32: [UInt16]] = [:]
        for pid in pids {
            let p = listening(pid)
            if !p.isEmpty { out[pid] = p }
        }
        return out
    }

    /// The one worth showing on a row: the lowest that someone chose.
    static func chosen(_ ports: [UInt16]) -> UInt16? { ports.first { $0 < assigned } }

    static func says(_ ports: [UInt16]) -> String {
        "Listening on " + ports.prefix(6).map(String.init).joined(separator: ", ") + (ports.count > 6 ? " and \(ports.count - 6) more" : "")
    }
}

/// The ports as the open panel shows them, read again every fifteen seconds.
@MainActor
final class PortModel: ObservableObject {
    @Published private(set) var byPid: [Int32: [UInt16]] = [:]
    /// Set by a render, which must not read this Mac's processes.
    static var fixture: [Int32: [UInt16]]?
    private var lastLook = Date.distantPast
    private var looking = false

    func look(at processes: Metric<[ProcSample]>, now: Date = Date()) {
        if let f = Self.fixture { byPid = f; return }
        guard case .ok(let all) = processes, !looking, now.timeIntervalSince(lastLook) >= 15 else { return }
        looking = true
        lastLook = now
        let pids = all.filter { !$0.isRestricted }.map(\.pid)
        Task.detached(priority: .utility) {
            let next = Ports.all(pids)
            await MainActor.run {
                self.looking = false
                if next != self.byPid { self.byPid = next }
            }
        }
    }

    /// Every port of a row, one process or many.
    func ports(of p: ProcSample) -> [UInt16] {
        guard p.members > 1 else { return byPid[p.pid] ?? [] }
        return Set(p.memberPids.flatMap { byPid[$0] ?? [] }).sorted()
    }
}
