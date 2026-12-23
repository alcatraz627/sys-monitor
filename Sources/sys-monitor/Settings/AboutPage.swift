import ClaudeMacKit
import SwiftUI

extension AppFacts {
    /// The same, as the kit's Settings window says it.
    static var kit: SettingsKit.Facts {
        .init(name: "sys-monitor", line: "How your Mac is doing, at a glance", version: version, repo: repo,
              places: places.map { .init($0.name, $0.symbol, $0.url.path) },
              machine: [PanelRootView.clusters.map { "\($0.cores) \($0.name)" }.joined(separator: " + ")])
    }
}
