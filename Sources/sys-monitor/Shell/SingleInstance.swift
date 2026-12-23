import AppKit

/// Keeps one copy of the app in the menu bar. Opening it again shows the copy
/// already running instead of adding a second icon.
enum SingleInstance {
    static let show = Notification.Name("dev.sys-monitor.menubar.show")

    /// True when another copy is running and has been asked to show itself.
    @MainActor
    static func handOver() -> Bool {
        guard let id = Bundle.main.bundleIdentifier else { return false }
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .filter { $0.processIdentifier != getpid() && !isHeadless($0.processIdentifier) }
        guard !others.isEmpty else { return false }
        DistributedNotificationCenter.default().postNotificationName(show, object: id, userInfo: nil,
                                                                      deliverImmediately: true)
        return true
    }

    /// A copy made to try something out, which may run beside the real app. It can
    /// read what that one keeps, and writes none of it.
    static let isTrial = trial(id: Bundle.main.bundleIdentifier, arguments: CommandLine.arguments)
    static func trial(id: String?, arguments: [String]) -> Bool {
        id != "dev.sys-monitor.menubar" || arguments.contains("--dev-autoquit")
    }

    /// A check or a render started with a flag is not a copy of the app.
    static func isHeadless(_ pid: Int32) -> Bool {
        ProcessNamer.arguments(of: pid).dropFirst().contains { $0.hasPrefix("--") && $0 != "--dev-autoquit" }
    }
}
