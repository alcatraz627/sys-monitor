import Foundation
import UserNotifications

/// Posts macOS notifications for fired alerts. A thin main-actor wrapper over
/// `UNUserNotificationCenter`: authorization is requested once at launch, and
/// each fired alert becomes a banner. If the user denied permission, `add`
/// silently no-ops — so there's no need to gate on the grant result.
@MainActor
final class AlertNotifier: NSObject, UNUserNotificationCenterDelegate {
    // `UNUserNotificationCenter.current()` TRAPS when the process has no
    // bundle identifier — true for a bare `.build/debug/sys-monitor` run
    // outside the .app build.sh assembles. Guard on the identifier so dev
    // runs of the raw executable don't crash; the shipped .app
    // (dev.sys-monitor.menubar) has one, so notifications work there.
    private let center: UNUserNotificationCenter? =
        Bundle.main.bundleIdentifier == nil ? nil : .current()

    /// Takes a person where the notice they clicked points.
    var onOpen: ((WidgetPlace) -> Void)?

    override init() {
        super.init()
        // Before the app has finished starting, so a click that starts it is heard.
        center?.delegate = self
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler done: @escaping () -> Void) {
        let link = response.notification.request.content.userInfo["place"] as? String
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier, let place = link.flatMap(URL.init).flatMap(WidgetPlace.init) {
            Task { @MainActor in self.onOpen?(place) }
        }
        done()
    }

    /// Prompt for notification permission once. Safe to call at launch even
    /// while alerts are disabled — it primes the grant so the first real
    /// alert (after the user enables alerts) isn't swallowed by a prompt.
    func requestAuthorization() {
        center?.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    /// What macOS does with a notice from this app. It is asked, never changed.
    enum Shown: Equatable, Sendable { case banner, listOnly, blocked }
    static func shown(_ done: @escaping @Sendable (Shown) -> Void) {
        guard Bundle.main.bundleIdentifier != nil else { return done(.banner) }
        UNUserNotificationCenter.current().getNotificationSettings { s in
            done(s.authorizationStatus == .denied ? .blocked : s.authorizationStatus == .authorized && s.alertStyle == .none ? .listOnly : .banner)
        }
    }
    static var settingsPage: URL? { URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(Bundle.main.bundleIdentifier ?? "")") }

    func post(_ events: [AlertEvent]) {
        guard let center else { return }
        for e in events {
            let content = UNMutableNotificationContent()
            content.title = e.title
            content.body = e.body
            content.sound = .default
            if let place = e.place { content.userInfo = ["place": place.url.absoluteString] }
            // Per-kind identifier: a repeat alert of the same kind replaces
            // the prior banner instead of stacking duplicates. nil trigger
            // delivers immediately.
            let req = UNNotificationRequest(
                identifier: "sysmon.alert.\(e.kind.rawValue)\(e.tag)",
                content: content, trigger: nil)
            center.add(req)
        }
    }
}
