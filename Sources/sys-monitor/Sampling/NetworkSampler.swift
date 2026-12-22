import Foundation
import Darwin

/// System-wide network throughput sampler.
///
/// Reads `sysctl(NET_RT_IFLIST2)`, walks the returned routing-message blob,
/// and sums `ifi_ibytes` / `ifi_obytes` across the interfaces that carry
/// traffic themselves. A VPN's packets travel inside Wi-Fi's, so counting both
/// would read double.
/// Uses the standard two-call sysctl pattern: ask once with a NULL buffer
/// to learn the needed size, then allocate and fetch.
public struct NetworkSampler: Sampler {
    public init() {}

    public func read() throws -> NetCounters {
        // Family 0 = all families; we only care about the interface-info
        // records (RTM_IFINFO2), which appear once per interface regardless.
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var len = 0
        if sysctl(&mib, u_int(mib.count), nil, &len, nil, 0) != 0 {
            throw SamplerError.sysctl(errno: errno, op: "sysctl size NET_RT_IFLIST2")
        }
        var buffer = [UInt8](repeating: 0, count: len)
        if sysctl(&mib, u_int(mib.count), &buffer, &len, nil, 0) != 0 {
            throw SamplerError.sysctl(errno: errno, op: "sysctl fetch NET_RT_IFLIST2")
        }

        var inBytes: UInt64 = 0
        var outBytes: UInt64 = 0
        var ifaces: Set<String> = []
        var perInterface: [String: NetIfaceBytes] = [:]

        buffer.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            var offset = 0
            while offset < len {
                let hdrPtr = base.advanced(by: offset).assumingMemoryBound(to: if_msghdr.self)
                let msglen = Int(hdrPtr.pointee.ifm_msglen)
                if msglen == 0 { break }
                // Only RTM_IFINFO2 records carry if_msghdr2 / if_data64. The
                // blob also contains address records (RTM_NEWADDR etc.) for
                // each interface — we skip those.
                if Int32(hdrPtr.pointee.ifm_type) == RTM_IFINFO2 {
                    let if2 = base.advanced(by: offset)
                        .assumingMemoryBound(to: if_msghdr2.self).pointee
                    // IFT_LOOP = 0x18 — loopback packets aren't real
                    // throughput and would dwarf the small numbers we care
                    // about during idle.
                    if if2.ifm_data.ifi_type != UInt8(IFT_LOOP) {
                        // The name (en0, utun3) follows the record it belongs
                        // to. Asking for it by index instead costs a system
                        // call for each interface on every tick.
                        let name = Self.name(at: base.advanced(by: offset), length: msglen)
                        if let name {
                            perInterface[name] = NetIfaceBytes(
                                inBytes: if2.ifm_data.ifi_ibytes,
                                outBytes: if2.ifm_data.ifi_obytes)
                        }
                        if !InterfaceNames.ridesOnAnother(name ?? "") {
                            inBytes  &+= if2.ifm_data.ifi_ibytes
                            outBytes &+= if2.ifm_data.ifi_obytes
                            ifaces.insert("if\(if2.ifm_index)")
                        }
                    }
                }
                offset += msglen
            }
        }

        return NetCounters(inBytes: inBytes, outBytes: outBytes, ifaceSet: ifaces,
                           perInterface: perInterface)
    }

    /// The interface name in the link address that follows an `if_msghdr2`.
    private static func name(at record: UnsafeRawPointer, length: Int) -> String? {
        let start = MemoryLayout<if_msghdr2>.size
        guard let data = MemoryLayout<sockaddr_dl>.offset(of: \.sdl_data), length >= start + data else { return nil }
        let link = record.advanced(by: start)
        guard link.load(fromByteOffset: 1, as: UInt8.self) == UInt8(AF_LINK) else { return nil }
        let count = Int(link.load(fromByteOffset: MemoryLayout<sockaddr_dl>.offset(of: \.sdl_nlen)!, as: UInt8.self))
        guard count > 0, length >= start + data + count else { return nil }
        return String(decoding: UnsafeRawBufferPointer(start: link.advanced(by: data), count: count), as: UTF8.self)
    }
}
