import Foundation

/// Where the app lives and what it is, asked of the running copy.
enum AppFacts {
    /// A bare build has no bundle to ask.
    static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0 (dev)" }
    static let repo = URL(string: "https://github.com/alcatraz627/sys-monitor")!

    static var places: [(name: String, symbol: String, url: URL)] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let id = Bundle.main.bundleIdentifier ?? "dev.sys-monitor.menubar"
        return [
            ("App", "app.dashed", Bundle.main.bundleURL),
            ("History", "chart.bar.xaxis", HistoryStore.defaultFolder),
            ("Settings", "gearshape", home.appendingPathComponent("Library/Preferences/\(id).plist")),
            ("Widget", "rectangle.on.rectangle", Bundle.main.bundleURL.appendingPathComponent("Contents/PlugIns/SysMonitorWidget.appex")),
        ].filter { FileManager.default.fileExists(atPath: $0.2.path) }
    }

    static var chip: String {
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        var buf = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("machdep.cpu.brand_string", &buf, &size, nil, 0)
        return String(cString: buf)
    }

    static var system: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "macOS \(v.majorVersion).\(v.minorVersion)" + (v.patchVersion > 0 ? ".\(v.patchVersion)" : "")
    }
}
