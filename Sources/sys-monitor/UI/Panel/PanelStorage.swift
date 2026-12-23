import SwiftUI

/// Room on the startup disk, and the folders that fill it.
extension PanelRootView {
    /// Boot-volume capacity (distinct from the DISK throughput row above,
    /// which is read/write *rate*). The bar fills and colours with how full
    /// the disk is, so a nearly-full disk reads red.
    @ViewBuilder
    var storageRow: some View {
        if let d = store.snapshot.diskSpace {
            let used = d.totalBytes >= d.freeBytes ? d.totalBytes - d.freeBytes : 0
            let frac = d.totalBytes > 0 ? Double(used) / Double(d.totalBytes) : 0
            let room = d.severity
            let expanded = settings.expandedSections.contains(.storage)
            VStack(alignment: .leading, spacing: DesignTokens.Space.xs) {
                SectionHeader(expanded: expanded,
                              onTap: { panelState.openedByLink = false; settings.toggleSection(.storage) }) {
                    SectionName("STORAGE", "cylinder.split.1x2", DesignTokens.diskTint)
                    UsageBar(load: frac, height: storageLit ? 9 : 6, color: room == .normal ? DesignTokens.diskTint : DesignTokens.severityColor(room))
                    Spacer()
                    Text(storageLit ? "\(Int((frac * 100).rounded()))% used" : "\(formatDisk(d.freeBytes)) free")
                        .font(DesignTokens.numericFont(size: 10))
                        .foregroundStyle(room == .normal ? Color.secondary : DesignTokens.severityColor(room))
                }
                .frame(height: 16.pt)
                .onHover { storageLit = $0 }
                .animation(Motion.fast, value: storageLit)
                .explain(PanelHints.storage(used: formatDisk(used),
                                            total: formatDisk(d.totalBytes)))
                if expanded {
                    storageUsage
                        .padding(.bottom, DesignTokens.Space.s)
                        .transition(Motion.arrive)
                }
            }
            // Measuring starts when the section is open and the panel is
            // showing it, and stops if the section is closed part-way. It is minutes of
            // work and asks for permissions, so a link alone never starts it.
            .onAppear { if expanded { diskUsage.scanIfStale(mayStart: !panelState.openedByLink) } }
            .onChange(of: expanded) { open in
                if open { diskUsage.scanIfStale(mayStart: !panelState.openedByLink) } else { diskUsage.cancel() }
            }
        }
    }

    /// The largest folders in the home directory, biggest first. Clicking one
    /// shows it in Finder. Nothing here deletes anything.
    ///
    /// A first scan draws grey bars over the rows it has not found yet, so the
    /// section is its final height from the start. A re-scan keeps the list
    /// already shown, dimmed, until the new one replaces it whole.
    var storageUsage: some View {
        VStack(alignment: .leading, spacing: 1.pt) {
            let rows = Array(diskUsage.entries.prefix(6))
            ForEach(rows) { e in
                Button(action: {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: e.path)])
                }) {
                    HStack(spacing: 4.pt) {
                        Text("~/\(e.name)").lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 2.pt)
                        Text(formatDisk(e.bytes)).foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .explain("Show \(e.path) in Finder")
            }
            .opacity(diskUsage.refreshingOldList ? 0.55 : 1)
            if diskUsage.scanning && !diskUsage.refreshingOldList {
                ForEach(0..<max(0, 6 - rows.count), id: \.self) { i in
                    HStack(spacing: 4.pt) {
                        RoundedRectangle(cornerRadius: 3.pt).fill(Color.primary.opacity(0.10))
                            .frame(width: (60 + (i * 29) % 70).pt, height: 8.pt)
                        Spacer(minLength: 2.pt)
                        RoundedRectangle(cornerRadius: 3.pt).fill(Color.primary.opacity(0.10))
                            .frame(width: 44.pt, height: 8.pt)
                    }
                    .frame(height: 13.pt)
                    .accessibilityHidden(true)
                }
            }
            HStack(alignment: .top, spacing: 5.pt) {
                if diskUsage.scanning {
                    // A measurement goes on after the panel is closed. Its spinner does not.
                    Group { if panelState.seen { ProgressView().controlSize(.mini) } else { Color.clear } }
                        .frame(width: 12.pt, height: 12.pt)
                        .accessibilityLabel("Reading folders")
                }
                // Past ten seconds the wait is named, so nobody wonders whether
                // it has stopped. A full home folder took 2 minutes here.
                VStack(alignment: .leading, spacing: 1.pt) {
                    Text(storageScanStatus)
                    if let detail = storageScanDetail { Text(detail) }
                }
                .lineLimit(1)
                .truncationMode(.middle)
                if !diskUsage.scanning, diskUsage.finishedAt != nil || !diskUsage.complete {
                    let hint = diskUsage.finishedAt == nil ? PanelHints.measure : PanelHints.measureAgain
                    Spacer(minLength: 4.pt)
                    Button(action: { diskUsage.scanIfStale(maxAge: 0) }) {
                        HStack(spacing: 3.pt) {
                            Text(diskUsage.finishedAt.map { $0.timeIntervalSinceNow > -60 ? "now" : $0.formatted(.relative(presentation: .numeric, unitsStyle: .narrow)) } ?? "Measure")
                            Image(systemName: "arrow.clockwise")
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .explain(hint)
                    .accessibilityLabel(hint)
                }
            }
            .foregroundStyle(.tertiary)
            .padding(.top, 1.pt)
        }
        .font(DesignTokens.numericFont(size: 10))
        .animation(Motion.slow, value: diskUsage.entries)
    }

    var storageScanDetail: String? {
        DiskUsageScanner.statusDetail(scanning: diskUsage.scanning, slow: diskUsage.slow,
                                      hasEntries: !diskUsage.entries.isEmpty,
                                      complete: diskUsage.complete)
    }

    var storageScanStatus: String {
        DiskUsageScanner.statusText(scanning: diskUsage.scanning, folder: diskUsage.currentFolder,
                                    done: diskUsage.done, total: diskUsage.total,
                                    hasEntries: !diskUsage.entries.isEmpty,
                                    complete: diskUsage.complete)
    }
}
