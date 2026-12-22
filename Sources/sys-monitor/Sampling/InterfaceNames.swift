import Foundation
import SystemConfiguration

/// What a network connection is called in System Settings: "Wi-Fi", not "en0".
enum InterfaceNames {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var known: [String: String] = [:]
    nonisolated(unsafe) private static var asked: Set<String> = []

    /// Interfaces whose packets are carried by another one: VPN tunnels, and
    /// the bridges and virtual cards of virtual machines.
    static func ridesOnAnother(_ name: String) -> Bool {
        ["utun", "ipsec", "ppp", "gif", "stf", "bridge", "vmenet", "feth"].contains { name.hasPrefix($0) }
    }

    static func shown(_ name: String) -> String {
        if ["utun", "ipsec", "ppp"].contains(where: name.hasPrefix) { return "VPN" }
        if ["awdl", "llw", "nan"].contains(where: name.hasPrefix) { return "AirDrop" }
        if name.hasPrefix("ap") { return "Hotspot" }
        if name.hasPrefix("bridge") || name.hasPrefix("vmenet") { return "Virtual Mac" }
        lock.lock(); defer { lock.unlock() }
        // Asked again only for a name not seen before, such as a new dongle.
        if known[name] == nil, asked.insert(name).inserted {
            for i in (SCNetworkInterfaceCopyAll() as? [SCNetworkInterface]) ?? [] {
                if let b = SCNetworkInterfaceGetBSDName(i), let n = SCNetworkInterfaceGetLocalizedDisplayName(i) {
                    known[b as String] = (n as String).replacingOccurrences(of: " (\(b))", with: "")
                }
            }
        }
        return known[name] ?? name
    }
}
