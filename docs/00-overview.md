# Architecture overview (current)

The one doc to read first. It describes sys-monitor as it stands today: what the
pieces are and where each feature lives. The numbered `01` to `03` docs are the original v1 planning narrative (WHAT / HOW-IT-BEHAVES /
HOW-IT'S-BUILT) and are kept as design records; this overview supersedes their
module inventories.

## The shape

A menu bar AppKit app. It starts with no Dock icon (`.accessory`, set at launch)
and joins the Dock only while Settings is open, if that is switched on. Two
halves, one boundary, and a third that runs once a minute:

```
main thread (AppKit + SwiftUI)                 background serial queue
┌───────────────────────────────┐             ┌──────────────────────────────┐
│ StatusItemController            │  tier cmds  │ SamplingCoordinator          │
│   └ GlyphRenderer → NSImage     │◀───────────▶│   ├ idle / open timers       │
│ PanelController → DropPanel      │             │   ├ rate math vs measured Δt  │
│   └ NSHostingView(PanelRootView) │             │   └ samplers (raw → rates)   │
│ AlertNotifier · GlobalHotkey     │             └──────────────┬───────────────┘
└───────────────┬─────────────────┘                            │ one immutable
                │      MetricsStore (@MainActor, @Published)     │ MetricsSnapshot
                └────────────────────◀──────────────────────────┘ per tick
```

- **All sampling lives on one serial queue.** The only thing that crosses to
  the main thread is an immutable, `Sendable` `MetricsSnapshot` value, published
  once per tick. No shared mutable state.
- **Two sampling tiers.** *Idle* (panel closed) samples only what the menu-bar
  glyph needs. *Open* (panel visible) adds process enumeration, power, battery,
  storage, load, and per-interface network — the expensive work. Rates always
  divide by *measured* `CLOCK_MONOTONIC` elapsed, never nominal cadence, so tier
  switches and timer jitter are correct by construction.
- **The history is separate.** `HistoryKeeper` has its own queue and timer, reads
  the counters once a minute and appends one line to a file. It keeps going with
  the panel closed and the display asleep. The panel, the widget and `--json` only
  read those files.
- **The panel is fed only while open.** It watches its own store, which stops
  receiving when it closes, so a closed panel draws nothing.
- **Private frameworks behind degrade-to-unavailable adapters.** Power and
  per-process network use private APIs via `dlsym`; any resolution failure
  flips the feature to "unavailable" and the rest of the app is unaffected.

## Module map

### `Model/` — the data that crosses the boundary
| File | Role |
|------|------|
| `Raw.swift` | Raw counter readings (`CPUTicks`, `NetCounters`, `ProcRaw`, etc.) before rate math |
| `Samples.swift` | Render-ready samples (`CPUSample`, `MemorySample`, `Throughput`, `PowerSample`, `BatterySample`, `DiskSpaceSample`, `LoadAverage`, `InterfaceThroughput`, `ClusterFrequency`, `ProcSample`) |
| `Metric.swift` | `Metric<T>` = `.ok` / `.measuring` / `.unavailable` |
| `MetricsSnapshot.swift` | The immutable per-tick value; `Equatable` by `generation` (cheap SwiftUI diff) |
| `MetricsStore.swift` | `@MainActor ObservableObject` holding `@Published snapshot` |
| `Verdict.swift` | The one word at the top and the app behind it; `AppUse`, usage added up by app |

### `Sampling/` — raw reads + the coordinator
| File | Role |
|------|------|
| `SamplingCoordinator.swift` | The two-tier state machine; owns timers, rate math, all queue-isolated state, alert evaluation, and `publishSnapshot` |
| `Sampler.swift` | The sampler protocol + errors |
| `CPUSampler` · `MemorySampler` · `NetworkSampler` · `DiskSampler` · `ProcessSampler` | Core mach/sysctl/libproc reads |
| `RateMath.swift` | Pure rate functions (tick-wrap-safe util, bytes/sec, pages/sec, gap detection, per-metric `SampleClock`) plus the two severity policies, `cpuSeverity` and `memorySeverity` — heavily unit-tested |
| `RingBuffer.swift` | Time-windowed history (value type, COW); adjustable window |
| `PerProcessNetworkMonitor.swift` | Private NetworkStatistics framework (per-pid net) |
| `PowerMonitor.swift` | Private IOReport energy counters → CPU/GPU/ANE watts |
| `FrequencyMonitor.swift` | Per-cluster CPU frequency (IOReport residency × IORegistry DVFS) — engine only, see perf audit |
| `BatterySampler.swift` | Public IOKit power-sources |
| `DiskSpaceSampler.swift` · `LoadSampler.swift` | Free space as Finder counts it · `getloadavg` and uptime |
| `ProcessNaming.swift` · `SystemProcesses.swift` | What a process is in plain words, from its path, arguments and working folder; the table of macOS services |
| `CostBook.swift` · `WidgetState.swift` | What each app costs; what the widgets need from the app, their links, and the week and storage sums |
| `Felt.swift` · `GoneFinder.swift` | What went wrong that a person would notice (the widget compiles it); what was stopped, crashed, froze or is missing. `22-what-happened-widget.md` |
| `History.swift` · `HistoryStore.swift` | The minute recorder; the files, their totals and the thinning (the widget compiles the second) |
| `HeatSampler.swift` | How far macOS is slowing the Mac to cool it |
| `Leftovers.swift` | Which processes a closed session left behind: the signs, the reading, the quit |
| `Command.swift` | Runs a system command with a time limit |
| `ZrecoverLog.swift` | What the safeguard stopped, for the day chart |
| `Mine.swift` | zrecover's `mine`: its answer, its commands, when it is asked; whose turn the screen is |
| `Sensors.swift` | Temperatures, fans and watts from the SMC, every two seconds while the Sensors tab shows |
| `SensorMinutes.swift` | The same once a minute in the background: the rules for when, the record, the file and what it costs |
| `LidSensor.swift` | How far the lid is open, from the hinge, and the way the drawn one takes to get there |
| `SensorLinks.swift` | Ports, charger, radios, graphics use and which core is of which kind, none of which needs a permission |
| `Safeguard.swift` | zrecover's log, limits and commands: parsing, wording, the model its two screens share |
| `Ports.swift` | Which ports a process listens on |
| `Pauser.swift` | What may be paused and in what order; what is paused now, kept on disk |
| `Diagnosis.swift` | The text behind the copy button and `--diagnose`; `--why` |
| `InterfaceNames.swift` | "Wi-Fi" for `en0`, and which interfaces ride on another |
| `AlertEvaluator.swift` | Pure debounce/cooldown decision core for threshold alerts |
| `ProcessIntrospection.swift` | One-shot per-process detail (owner, threads, parent, app icon) |

### `Shell/` — the AppKit surface
| File | Role |
|------|------|
| `StatusItemController.swift` | Owns the `NSStatusItem`; per-tick glyph redraw + render-skip cache; right-click menu (top consumer) |
| `GlyphRenderer.swift` | Draws the menu-bar cells (`BarCell`, `ThroughputUnit`, `GlyphDensity`, `SeverityThresholds`) into an `NSImage` |
| `DropPanel.swift` · `PanelController.swift` | Borderless key-eligible panel + open/close/pin lifecycle |
| `SettingsWindowController.swift` | The settings window host |
| `AlertNotifier.swift` | `UNUserNotificationCenter` wrapper (bundle-id guarded) |
| `GlobalHotkey.swift` | The key that opens the panel from any app; no Accessibility permission |
| `PanelKeys.swift` | The panel's keys, in one table that Settings also lists |
| `SingleInstance.swift` | A second launch shows the first copy's panel and leaves |

### `UI/` — SwiftUI
| File | Role |
|------|------|
| `Panel/PanelRootView.swift` | What the panel holds and in what order. Each part below is an extension of it |
| `Panel/PanelDay` · `PanelCPU` · `PanelMemory` · `PanelTraffic` · `PanelStorage` · `PanelEnergy` · `PanelLeftBehind` · `PanelFooter` | One section each, with the views only it uses |
| `Panel/PanelLists.swift` | Which list, the find box, the order, and what fills them |
| `Panel/ProcessList.swift` · `ProcessDetail.swift` | The rows and the arrow keys · an open row and its actions |
| `Panel/PanelParts.swift` · `PanelHints.swift` · `HoverHelp.swift` · `Format.swift` | Section names and carets · every fixed hint · the hint line · sizes and rates as text |
| `Buttons.swift` | The icon button, the one pressed twice, and the one with words |
| `Preview/` | Pictures of every state, of changes as they happen (`MotionProbe`), and the app in use by key and click (`Rehearsal`) |
| `DaySection.swift` | The top line, the strip of the day, and the chart under it |
| `MineView.swift` | The Mine tab: the switch, the time it ends, the hours ahead |
| `SensorsView.swift` | The Sensors tab: the 3D Mac, the line under it and its graphs |
| `SensorCard.swift` | The card about a part, and the names on the Mac |
| `SensorGraphs.swift` | The stacked graphs and the lanes of heat |
| `Settings/MacPage.swift` | The same view in Settings, with an eye of its own |
| `Mac3D/` | The Mac itself: its parts, the eye, the hand on it, and the drawing with Metal |
| `MacDrawing.swift` | The flat Mac, for one without Metal |
| `MacDrawing.swift` | The open Mac: where each part is, how it is drawn, the close-up, the fan blades |
| `SafeguardView.swift` | The panel's Safeguard list |
| `ProcessRows.swift` | Filter, order and cut the list, once per reading |
| `BarLayers.swift` | Bars moved by Core Animation, so gliding costs the app nothing |
| `GraphView.swift` · `GraphCursor.swift` | The sparkline renderer; the one moment every graph marks |
| `Looks.swift` | How graphs, bars and cores are drawn; the picture buttons that choose |
| `TintTabs.swift` | The tabs used in the panel and Settings |
| `UISize.swift` | The five sizes; `12.pt` is a measurement that follows them |
| `Motion.swift` | The two speeds, the curve and Reduce Motion; every animation comes from here |
| `DesignTokens.swift` | Colors, spacing, the load-color ramp, the severity colours and the CPU heat scale |

### `Settings/`
The window itself (sidebar, search, size, appearance, About) is the kit's `SettingsKit`.
`SettingsStore.swift` (the stored settings), `SettingsView.swift` (the pages and the list
the search reads), `SettingsParts.swift` (menu bar preview, sliders against the live reading,
the history page), `Previews.swift` (what a page controls, above its controls),
`LiveHeader.swift` (the live icon and the waves), `DocsPage.swift` (the Docs page: each file in
`docs/guide/` is a tab), `AboutPage.swift` (what About says of this app), `SafeguardPage.swift` (zrecover's policy; the app limits on
the Alerts page).

### Entry points
`main.swift` dispatches: default → the app; `--self-test` → the regression
suite; `--json`, `--who`, `--why` and `--diagnose` → answers for other tools
([19-phone-contract.md](19-phone-contract.md)); `--names` → what every process is
called; `--probe-settings` → the Settings pages as PNG; `--probe-cpu` and `--still` →
what the open panel costs, with and without motion; `--probe` → headless sampler readout; `--probe-freq` → frequency
validation; `--preview-widget` → the glyph design harness; `--probe-panel` →
renders the panel itself to PNG, headless and without taking focus, so a layout
can be looked at rather than reasoned about; `--dev-autoquit` → the isolated
dev-build self-terminator.

## To add one

| Adding | Touch |
|---|---|
| A look | A case in `UI/Looks.swift` and its drawing. Settings and the docs list it |
| A tab in Docs | A Markdown file in `docs/guide/`. Its number is its place |
| A key | A case in `Shell/PanelKeys.swift`, and what it does in `PanelController.handle`. Check `~/.claude/conventions/shared-keys.md` first |
| A setting | `SettingsStore`, its row in `SettingsView` marked `.setting("id")`, and a `SettingItem` with that id so search finds it |
| A list tab or a metric | Many places today: section "Two changes, traced" of the 2026-12-22 review, in `docs/21-architecture-plan.md` |

## Feature → where it lives

| Feature | Primary files |
|---------|---------------|
| Menu-bar cells (CPU/MEM/NET/DISK/Battery), reorder, compact, bytes↔bits | `GlyphRenderer`, `SettingsStore`, `StatusItemController` |
| CPU severity: run queue, gated by utilisation | `RateMath.cpuSeverity` ← `PanelRootView.cpuSeverity` + `GlyphRenderer.cpuSeverityCell` |
| Memory severity: reclaim evidence, not percent used | `RateMath.memorySeverity` ← `MemorySampler.toSample`; the wording in `PanelRootView.reclaimPhrase` |
| Expand / collapse per metric section | `SettingsStore.PanelSection` + `expandedSections` → `PanelRootView` (`CoreHeatmap`, `MemoryPoolsView`, `ThroughputCell.topConsumers`) |
| Per-process watts | `ProcRaw.energyNanojoules` (`ri_energy_nj`) → `SamplingCoordinator.prevProcEnergy` → `ProcSample.watts` |
| Per-core strip + the expanded heatmap | `CoreStrip` in `PanelCPU` (collapsed) · `CoreHeatmap` over `MetricsSnapshot.perCoreHistory` |
| Threshold alerts | `AlertEvaluator` (logic) + `AlertNotifier` (I/O) + coordinator hook |
| Power / battery / storage / load rows | `PowerMonitor` · `BatterySampler` · `DiskSpaceSampler` · `LoadSampler` → `PanelRootView` |
| Largest folders under Storage | `DiskUsageScanner` → `storageUsage` in `PanelStorage` |
| System processes in the list | `RestrictedProcessReader` · `SystemFootprintReader` → `SamplingCoordinator.readProcesses` |
| Culprit line under CPU and MEM | `PanelRootView.culpritLine` ← `AppUse.total` |
| The day: strip, chart, who used it | `HistoryKeeper` → `HistoryStore` → `HistoryModel` → `DaySection` |
| Left behind by closed sessions | `Leftovers.find` ← `LeftoverModel` (open panel, every 30 s) → `PanelLeftBehind` |
| Size | `UISize` ← `SettingsStore.uiSize`; `PanelController.resized` |
| Panel fed only while open | `PanelController.panelStore` |
| Desktop and Notification Centre widgets | `Widget/`, built by `build.sh --install` and `release.sh`. What they need from the app: `HistoryKeeper.serve` → `WidgetState` → `WidgetHost` |
| What each app costs | `HistoryKeeper` → `CostBook` → `shared/cost.json` → `YourApps`, the widgets, the other apps |
| Per-interface network split | `NetworkSampler` + `SamplingCoordinator.perInterfaceRates` |
| Watch-a-process (pin) | `SettingsStore.pinnedPids` + `ProcessRows` ranking |
| Kill / Focus / Copy / Reveal | `ProcessDetail` (`ExpandedRow`) |
| Copy a diagnosis | `copyDiagnosis` in `PanelFooter` ← `Diagnosis.make` |
| Projects | `ProcessNamer` (own folder, else the parent's) → `ProcessIdentity.project` → `ProcGroup.byProject` |
| Ports | `Ports.all` ← `PortModel` (open panel, every 15 s) |
| Safeguard | `SafeguardModel`: `ask` runs zrecover, only while its screen is open; `peek` reads the log's end |
| Pause and resume | `Pauser.plan` → `PauseModel.shared`; `AppDelegate.applicationWillTerminate` resumes |
| Limits on apps and projects | `SettingsStore.appLimits` → `HistoryKeeper` → `LimitWatch` → `AlertNotifier` |
| Since yesterday | `HistorySummary.sinceYesterday` → `HistoryModel.change` → `DayDetail` |
| Global hotkey · top-consumer menu | `GlobalHotkey` · `StatusItemController` |
| History window, display toggles, reset | `SettingsStore` + `RingBuffer.setWindow` |

## Verifying changes

- `sys-monitor --self-test` — the runnable regression suite (rate math,
  formatters, settings persistence, alert state machine, DVFS parsing, sampler
  invariants, both severity policies). Exit 0 = pass. It prints no total, so
  count with `rg -c '^  ok   '` on its output.
- `sys-monitor --probe-panel <dir>` — every state of the panel as a PNG.
  A layout reasoned about is not a layout seen: this caught a header that slid
  down the screen and a picker that drew past the panel edge, neither of which
  any assertion noticed.
- `tools/drills/` — timed behavioral drills (tier transitions, pressure, sleep).
- `docs/09-manual-checks.md` — the human-glance list for pixels/interactions
  that can't be checked headlessly.
- `docs/11-perf-audit.md` — measured footprint + the standing optimization notes.
