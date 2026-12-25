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
            .filter { $0.processIdentifier != getpid() && !isHeadless($0.processIdentifier) && !isLeaving($0) }
        guard !others.isEmpty else { return false }
        DistributedNotificationCenter.default().postNotificationName(show, object: id, userInfo: nil,
                                                                      deliverImmediately: true)
        return true
    }

    /// Where the app people use lives. Only that copy carries the widgets.
    static let installed = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/sys-monitor.app")

    /// The copy to open in place of this one, or nil when this is the one to run.
    /// macOS can start a build folder's copy at login, because both have one name.
    /// `--here` keeps a build that was opened to be looked at.
    static func better(than bundle: URL, id: String?, arguments: [String], installed: URL, exists: (String) -> Bool) -> URL? {
        guard !trial(id: id, arguments: arguments), !arguments.contains("--here"),
              bundle.pathExtension == "app", exists(installed.path),
              !["/Applications/", installed.deletingLastPathComponent().path + "/"].contains(where: { bundle.path.hasPrefix($0) })
        else { return nil }
        return installed
    }

    /// True when the installed copy was opened instead, and this one should leave.
    @MainActor
    static func gaveWay() -> Bool {
        guard let other = better(than: Bundle.main.bundleURL.resolvingSymlinksInPath(), id: Bundle.main.bundleIdentifier, arguments: CommandLine.arguments,
                                 installed: installed, exists: FileManager.default.fileExists(atPath:)) else { return false }
        let how = NSWorkspace.OpenConfiguration()
        how.activates = false
        // Without this, macOS takes the copy already starting for the one asked for.
        how.createsNewApplicationInstance = true
        let opened = Opened()
        NSWorkspace.shared.openApplication(at: other, configuration: how) { app, _ in opened.set(app != nil) }
        return opened.wait()
    }

    /// A copy that is about to give way is not one to hand over to, or both would leave.
    private static func isLeaving(_ app: NSRunningApplication) -> Bool {
        guard let at = app.bundleURL?.resolvingSymlinksInPath() else { return false }
        return better(than: at, id: app.bundleIdentifier, arguments: ProcessNamer.arguments(of: app.processIdentifier),
                      installed: installed, exists: FileManager.default.fileExists(atPath:)) != nil
    }

    /// The answer to one open, handed from the thread it comes back on.
    private final class Opened: @unchecked Sendable {
        private let done = DispatchSemaphore(value: 0)
        private var ok = false
        func set(_ v: Bool) { ok = v; done.signal() }
        func wait() -> Bool { done.wait(timeout: .now() + 10) == .success && ok }
    }

    /// A copy made to try something out, which may run beside the real app. It can
    /// read what that one keeps, and writes none of it.
    static let isTrial = trial(id: Bundle.main.bundleIdentifier, arguments: CommandLine.arguments)
    static func trial(id: String?, arguments: [String]) -> Bool {
        id != "dev.sys-monitor.menubar" || arguments.contains("--dev-autoquit")
    }

    /// A check or a render started with a flag is not a copy of the app.
    static func isHeadless(_ pid: Int32) -> Bool {
        ProcessNamer.arguments(of: pid).dropFirst().contains { $0.hasPrefix("--") && $0 != "--dev-autoquit" && $0 != "--here" }
    }
}
