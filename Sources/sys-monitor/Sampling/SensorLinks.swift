import CoreGraphics
import CoreWLAN
import Foundation
import IOKit

/// What is plugged into the Mac and what its radios are doing.
///
/// Everything here is open to any app: nothing asks the person for permission,
/// and what would need it (the name of the network, a list of paired devices)
/// is not read. A figure that did not come back is nil, never nought.
struct MacLinks: Equatable, Sendable {
    /// A socket, by where it is on the Mac.
    enum Socket: String, CaseIterable, Sendable { case magsafe, usbLeftBack, usbLeftFront, usbRight, hdmi, card }
    struct Port: Equatable, Sendable {
        var isConnected: Bool
        /// What runs over it, in the words of its maker: "USB 3", "Thunderbolt", "DisplayPort".
        var carries: [String] = []
    }
    struct Wifi: Equatable, Sendable {
        var isOn: Bool
        /// What the Mac calls it among its networks, to know its traffic from a cable's.
        var id = ""
        var signal: Int?, noise: Int?, rate: Int?, channel: Int?, width: Int?, power: Int?
        var band = ""
    }
    struct Device: Equatable, Sendable { var name: String; var speed: String }
    struct Charger: Equatable, Sendable { var watts: Int, volts: Double, amps: Double }

    var ports: [Socket: Port] = [:]
    var wifi: Wifi?
    /// Keyboards, mice and pads connected over Bluetooth. Headphones are not among them.
    var inputs: [String]?
    var devices: [Device] = []
    var charger: Charger?
    /// Screens that show a picture now.
    var screens: Int?
    /// Volts and amps coming in now, and amps into the battery: below nought while it empties.
    var volts: Double?, amps: Double?, batteryAmps: Double?
    /// How far the lid is open in degrees, and the light that falls on it in lux.
    var lid: Double?, light: Double?
    struct Glow: Equatable, Sendable { var share: Double, nits: Double }
    /// How bright the Mac's own screen is. Nil while it is off.
    var glow: Glow?
}

/// How busy the graphics chip is, by its own account.
struct GraphicsUse: Equatable, Sendable { var whole: Double, drawing: Double?, tiling: Double? }

/// Cores that share a cache, and what the maker calls their kind.
struct CoreCluster: Equatable, Sendable {
    var name: String
    /// Their places in the list of cores the rest of the app uses.
    var cores: [Int]

    /// The fast ones first. Empty where the Mac does not say, and then no core is given a kind.
    static let all: [CoreCluster] = {
        let root = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/cpus")
        guard root != 0 else { return [] }
        defer { IOObjectRelease(root) }
        var it: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(root, "IODeviceTree", &it) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(it) }
        var found: [UInt32: (kind: String, cores: [Int])] = [:]
        while case let c = IOIteratorNext(it), c != 0 {
            defer { IOObjectRelease(c) }
            guard let kind = (Registry.value(c, "cluster-type") as? Data).flatMap({ String(data: $0.prefix { $0 != 0 }, encoding: .utf8) }),
                  let id = (Registry.value(c, "cluster-id") as? Data).flatMap({ d in d.count >= 4 ? d.prefix(4).enumerated().reduce(UInt32(0)) { $0 | UInt32($1.element) << (8 * UInt32($1.offset)) } : nil }),
                  let core = Registry.value(c, "logical-cpu-id") as? Int else { return [] }
            found[id, default: (kind, [])].cores.append(core)
        }
        func name(_ level: Int) -> String? {
            var size = 0
            guard sysctlbyname("hw.perflevel\(level).name", nil, &size, nil, 0) == 0, size > 0 else { return nil }
            var s = [CChar](repeating: 0, count: size)
            return sysctlbyname("hw.perflevel\(level).name", &s, &size, nil, 0) == 0 ? String(cString: s) : nil
        }
        return found.sorted { ($0.value.kind == "P" ? 0 : 1, $0.key) < ($1.value.kind == "P" ? 0 : 1, $1.key) }
            .map { CoreCluster(name: name($0.value.kind == "P" ? 0 : 1) ?? "Core", cores: $0.value.cores.sorted()) }
    }()
}

/// Small questions to the Mac's own list of its hardware.
enum Registry {
    static func value(_ s: io_object_t, _ key: String) -> Any? { IORegistryEntryCreateCFProperty(s, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
    static func above(_ s: io_object_t, _ key: String) -> Any? {
        IORegistryEntrySearchCFProperty(s, kIOServicePlane, key as CFString, kCFAllocatorDefault, IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents))
    }
    /// The one of a kind that also has these figures, or nil. The caller lets it go.
    static func first(_ kind: String, with these: [String: Int]) -> io_object_t? {
        let ask = IOServiceMatching(kind) as NSMutableDictionary
        ask[kIOPropertyMatchKey] = these
        let s = IOServiceGetMatchingService(kIOMainPortDefault, ask)
        return s == 0 ? nil : s
    }
    /// Every one of a kind. The caller lets each go.
    @discardableResult static func all(_ kind: String, _ body: (io_object_t) -> Void) -> Bool {
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(kind), &it) == KERN_SUCCESS else { return false }
        defer { IOObjectRelease(it) }
        while case let s = IOIteratorNext(it), s != 0 { body(s) }
        return true
    }
}

/// Reads the links. The sockets are found once and asked again, which costs a
/// fraction of finding them; the rest is looked for each time. Owned by one queue.
final class LinkReader: @unchecked Sendable {
    private var sockets: [(socket: MacLinks.Socket, at: io_object_t)] = []
    private var eye: io_object_t?, lamp: io_object_t?, hinge: LidSensor?
    private var hasLooked = false
    private var last = MacLinks()
    private var count = 0

    deinit { (sockets.map(\.at) + [eye, lamp].compactMap { $0 }).forEach { IOObjectRelease($0) } }

    /// The names the Mac gives what a socket carries, and the names people know.
    static func words(_ tokens: [String]) -> [String] {
        // CC only says that a plug is in, which is not worth a word of its own.
        let known = ["USB2": "USB 2", "USB3": "USB 3", "CIO": "Thunderbolt", "DisplayPort": "DisplayPort"]
        return ["CIO", "DisplayPort", "USB3", "USB2"].filter(tokens.contains).compactMap { known[$0] }
    }

    static func socket(kind: String, location: String?) -> MacLinks.Socket? {
        if kind.hasPrefix("Port-MagSafe") { return .magsafe }
        if kind.hasPrefix("Port-HDMI") { return .hdmi }
        if kind.hasPrefix("Port-SD") { return .card }
        guard kind.hasPrefix("Port-USB-C") else { return nil }
        switch location {
        case "left-back":           return .usbLeftBack
        case "left-front":          return .usbLeftFront
        case let l? where l.hasPrefix("right"): return .usbRight
        default:                    return nil
        }
    }

    func read() -> MacLinks {
        if !hasLooked {
            hasLooked = true
            Registry.all("IOPort") { s in
                let place = (Registry.above(s, "port-location") as? Data).flatMap { String(data: $0.prefix { $0 != 0 }, encoding: .utf8) }
                if let k = Self.socket(kind: Registry.value(s, "PortDescription") as? String ?? "", location: place), !sockets.contains(where: { $0.socket == k }) { sockets.append((k, s)) } else { IOObjectRelease(s) }
            }
            (eye, lamp, hinge) = (Registry.first("IOHIDEventService", with: ["PrimaryUsagePage": 0xFF00, "PrimaryUsage": 4]), Registry.first("AppleARMBacklight", with: [:]), LidSensor())
        }
        var l = MacLinks()
        l.lid = hinge?.read()
        l.light = eye.flatMap { Registry.value($0, "CurrentLux") as? NSNumber }?.doubleValue
        l.glow = lamp.flatMap { Registry.value($0, "IODisplayParameters") as? [String: Any] }.flatMap(Self.glow)
        for (k, s) in sockets {
            guard let on = Registry.value(s, "ConnectionActive") as? Bool else { continue }
            l.ports[k] = .init(isConnected: on, carries: on ? Self.words(Registry.value(s, "TransportsActive") as? [String] ?? []) : [])
        }
        var screens: UInt32 = 0
        if CGGetActiveDisplayList(0, nil, &screens) == .success { l.screens = Int(screens) }
        // These change slowly or cost more, so they are asked every third time, and when a plug comes or goes.
        if count % 3 == 0 || l.ports != last.ports {
            l.wifi = Self.wifi()
            var seen = Set<String>(), inputs: [String] = []
            let asked = Registry.all("IOHIDDevice") { s in
                defer { IOObjectRelease(s) }
                guard (Registry.value(s, "Transport") as? String)?.hasPrefix("Bluetooth") == true, let n = Registry.value(s, "Product") as? String else { return }
                // One keyboard is several of these, all at one address, which is compared and not kept.
                if seen.insert(Registry.value(s, "DeviceAddress") as? String ?? n).inserted { inputs.append(n) }
            }
            l.inputs = asked ? inputs : nil
            Registry.all("IOUSBHostDevice") { s in
                defer { IOObjectRelease(s) }
                if let n = Registry.value(s, "USB Product Name") as? String { l.devices.append(.init(name: n.trimmingCharacters(in: .whitespaces), speed: Self.speed(Registry.value(s, "USBSpeed") as? Int))) }
            }
        } else { (l.wifi, l.inputs, l.devices) = (last.wifi, last.inputs, last.devices) }
        Self.power(&l)
        count += 1
        last = l
        return l
    }

    /// The screen's own account of its light, in thousandths of a nit. At its least it is off.
    static func glow(_ d: [String: Any]) -> MacLinks.Glow? {
        let ask = { (k: String, v: String) in ((d[k] as? [String: Any])?[v] as? NSNumber)?.doubleValue }
        guard let now = ask("brightness", "value"), let most = ask("brightness", "max"), most > 0, let nits = ask("BrightnessMilliNits", "value"), nits > 0 else { return nil }
        return .init(share: min(max(now / most, 0), 1), nits: nits / 1_000)
    }

    private static func speed(_ v: Int?) -> String { v.flatMap { [1: "12 Mb/s", 2: "1.5 Mb/s", 3: "480 Mb/s", 4: "5 Gb/s", 5: "10 Gb/s", 6: "20 Gb/s"][$0] } ?? "" }

    private static func wifi() -> MacLinks.Wifi? {
        guard let w = CWWiFiClient.shared().interface() else { return nil }
        guard w.powerOn() else { return .init(isOn: false, id: w.interfaceName ?? "") }
        let known = { (v: Int) in v == 0 ? nil : v }, c = w.wlanChannel()
        return .init(isOn: true, id: w.interfaceName ?? "", signal: known(w.rssiValue()), noise: known(w.noiseMeasurement()), rate: known(Int(w.transmitRate())), channel: c?.channelNumber,
                     width: c.flatMap { [.width20MHz: 20, .width40MHz: 40, .width80MHz: 80, .width160MHz: 160][$0.channelWidth] }, power: known(w.transmitPower()),
                     band: c.flatMap { [.band2GHz: "2.4 GHz", .band5GHz: "5 GHz", .band6GHz: "6 GHz"][$0.channelBand] } ?? "")
    }

    private static func power(_ l: inout MacLinks) {
        let s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard s != 0 else { return }
        defer { IOObjectRelease(s) }
        // Counted in thousandths. Below nought it comes back as a very large number.
        l.batteryAmps = (Registry.value(s, "InstantAmperage") as? NSNumber).map { Double($0.int64Value) / 1_000 }
        if let t = Registry.value(s, "PowerTelemetryData") as? [String: Any], let v = t["SystemVoltageIn"] as? Int, let a = t["SystemCurrentIn"] as? Int, v > 0 {
            (l.volts, l.amps) = (Double(v) / 1_000, Double(a) / 1_000)
        }
        if let a = Registry.value(s, "AdapterDetails") as? [String: Any], let w = a["Watts"] as? Int, w > 0 {
            l.charger = .init(watts: w, volts: Double(a["AdapterVoltage"] as? Int ?? 0) / 1_000, amps: Double(a["Current"] as? Int ?? 0) / 1_000)
        }
    }

    static func graphics() -> GraphicsUse? {
        var use: GraphicsUse?
        Registry.all("IOAccelerator") { s in
            defer { IOObjectRelease(s) }
            guard use == nil, let p = Registry.value(s, "PerformanceStatistics") as? [String: Any] else { return }
            let share = { (k: String) in (p[k] as? Int).map { min(max(Double($0) / 100, 0), 1) } }
            if let w = share("Device Utilization %") { use = .init(whole: w, drawing: share("Renderer Utilization %"), tiling: share("Tiler Utilization %")) }
        }
        return use
    }
}
