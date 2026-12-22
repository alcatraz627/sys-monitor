---
reader: developer
---

# Architecture review and plan (2026-12-22)

By a reviewer that did not write the code. Line numbers are from commit `d679ac2`.

Done in 1.5.0: B1 to B11, B13 to B15, and step 2. For B8 the widget's word follows the shared
rule; the red bars of the day still go by the queue alone, in the widget and the panel alike.

Done in 1.6.0: B12 (orange), step 3 (the panel is `UI/Panel/`, a file a section), the icon
buttons and carets of step 7, and one way to write a size (`SizeText`).

Done in 1.6.2: B16 (`Sampling/Command.swift`), step 4 with its source check, and step 5: one row
a list in `ListView.spec`, one row a page in `SettingsPage.spec`. Search entries stay in one table;
the self-test fails when a control has none.

Closed, not planned: steps 6 and 8 to 10. They save time only on the change that needs them, so
each belongs to that change: 6 and 8 to the next metric, 9 to the next probe, 10 to the next app
that takes the kit. Paths and line numbers below are from before the split.

## Verdict

1. The sampling side is sound: one queue, one immutable snapshot, a clock per metric. Keep it as it is.
2. A change is slow because one fact is written in many places. A new metric touches about 44 places, a new list tab about 33. Three small tables cut that to about 19 and 10.
3. Splitting `PanelRootView` is worth doing as a pure move into files. Do not turn it into a plug-in system: the sections differ too much for a registry to help.
4. Fix the bugs first. A tenth Settings page crashes Settings (the Docs page is the tenth), and the panel's Safeguard list goes on using old limits after they are changed in Settings.
5. Little belongs in the kit today, and the kit cannot take it safely yet: three apps compile it into their own module, where names like `Motion` and `UISize` already exist.

## How it is built now

```
 sampling queue                       main thread
┌──────────────────────┐  snapshot  ┌────────────────────────────────────┐
│ SamplingCoordinator  │───────────▶│ MetricsStore                       │
│  13 samplers, 5 kinds│            │  ├ StatusItem ─ GlyphRenderer      │
│  of history buffer   │            │  ├ panelStore ─ PanelRootView 2887 │
└──────────────────────┘            │  └ shown ─ SettingsView 657        │
┌──────────────────────┐            └──────────────┬─────────────────────┘
│ HistoryKeeper, 1/min │─▶ files ─▶ HistoryModel ──┤ made 4 times
└──────────────────────┘      └───▶ widget, --json │
┌──────────────────────┐                           │
│ zrecover (command,   │─▶ SafeguardModel ─────────┘ made twice, no link
│ log file)            │
└──────────────────────┘
 The wrong way round: Sampling reads SeverityThresholds (UI), AppLimit and
 AppFacts (Settings). ProcessRows calls PanelRootView.addUp.
```

## Two changes, traced

### A. A new metric with a menu bar cell (GPU load)

| Where | Places now | After |
|---|---|---|
| New sampler; `Model/Samples.swift` | 2 | 2 |
| `Model/MetricsSnapshot.swift`: value, history, `initial()` (16, 47, 65-79) | 3 | 1 |
| `Sampling/SamplingCoordinator.swift`: sampler 29-41, idle flag 70 and 312-325, buffer 142-155, window 192-204, baselines 475-497, idle tick 512-548, open tick 553-602, a read function, publish arguments 882-893, snapshot 905-924 | 10 | 3 |
| `Shell/GlyphRenderer.swift`: 9, 14, 140, 191, 238, 298, 357, 370, 728, and a value reader at 632-670 | 10 | 2 |
| `Settings/SettingsParts.swift` 5, 15; `UI/DesignTokens.swift` 84-93 | 3 | 1 (one table row) |
| `AppDelegate.swift` 78-81, 122-130 | 2 | 0 |
| `Settings/SettingsStore.swift` 65 | 1 | 1 |
| `UI/PanelRootView.swift`: two hints and the `all()` list, the body at 344, the section, its derived text | 5 | 2 |
| `Headless.swift` 180; `Sampling/Diagnosis.swift` 47 | 2 | 2 |
| `main.swift` 251, 344, 431 (fixtures and case) | 3 | 2 |
| `SelfTest.swift`; docs `00` and `19` | 3 | 3 |
| **Total** | **44 in 16 files** | **19 in about 15 files** |

The file count hardly moves. What goes is repetition: most of the 19 left are the metric itself (its
reading, its drawing, its words, its test).

### B. A new list tab with its own Settings page (Safeguard, as shipped in 1.4.0)

| Where | Places now | After |
|---|---|---|
| New model, view and page files | 3 | 3 |
| `Settings/SettingsStore.swift` 15, 21, 29 | 3 | 1 row |
| `UI/PanelRootView.swift` 149 with 220, 289, 292, 382, 397-398, 403, 829, 831-833, 871, 905-920 | 11 | 1 |
| `Settings/SettingsView.swift` 209, 523, 526, 536, 550, 565, 608-616 | 7 | 1 row |
| `Shell/PanelController.swift` 363; `Shell/PanelKeys.swift` 27 | 2 | 0 |
| `main.swift` 422-423, 569-571, 597-599 | 3 | 1 |
| `Preview/SettingsRender.swift` 27-28; `Preview/PanelFixture.swift` 20 | 2 | 1 |
| `SelfTest.swift`; docs `00` | 2 | 2 |
| **Total** | **33 in 13 files** | **10 in 9 files** |

## Findings

### Bugs

| # | Sev | Where | What happens, and the input | Confirmed | Fix |
|---|---|---|---|---|---|
| B1 | High, next change | `Settings/SettingsView.swift:83-84` | `Character("\(i + 1)")` for each page. Nine pages show today on a Mac with zrecover. A tenth makes `Character("10")`, which traps when Settings opens | run: the expression alone, exit 133 | `.prefix(9)` on the pages |
| B2 | High | `Sampling/Safeguard.swift:423`, `UI/PanelRootView.swift:289`, `Settings/SafeguardPage.swift:9` | Two models. The panel's keeps its first policy: `known = force ? nil : policy`, and its own asks (382, 398, `SafeguardView.swift:38`) are never forced. Change "Stop above" in Settings and the panel shows the old limit until a button in the panel is used or the app restarts | read | One shared model, as `PauseModel.shared` already is |
| B3 | Med | `UI/PanelRootView.swift:292, 832`, `Shell/PanelController.swift:236-241` | `onShowSafeguard` is never passed, so "Limits and rules" opens Settings on whatever page was last used | read, and a search of all sources | Pass it; set `settings.page` before showing |
| B4 | Med | `Headless.swift:176` | `--json` and the copied diagnosis use the default CPU gate, 0.60. The panel, the menu bar and alerts use the one from Settings. With "Busy above" at 90%, a load of 70% and a queue over 1, the panel is not Busy and `--json` says it is. `docs/19-phone-contract.md` calls it "The headline the panel shows" | read | Read `sevCpuWarn` from defaults |
| B5 | Med | `Settings/Previews.swift:184-191` against `Sampling/SamplingCoordinator.swift:938-946` | The preview counts every minute over the threshold. Real alerts also need the severity to be raised. A Mac at 90% with no queue shows many notices and would send none | read | Gate CPU minutes with `HistoryMinute.queue`. Memory pressure is not in the history, so say "at most" or leave memory out |
| B6 | Med | `Settings/SettingsView.swift:333-335`, `Sampling/AlertEvaluator.swift:98-99`, `SamplingCoordinator.swift:947` | "For at least 10 s" is 5 readings at the closed speed. With the panel open they come every second, so it fires after about 5 s | read | Hold in seconds; `now` is already passed in |
| B7 | Med | `UI/PanelRootView.swift:850-863, 897-902`, `UI/ProcessRows.swift:43-47` | The row order is frozen under the pointer and only a search clears it. Press ⌘2 or ⌘G with the pointer on the list: ⌘2 does not re-sort, and ⌘G shows only the apps whose pid was in the old list | read | Clear `hoverFrozenPids` when the sort or the view changes |
| B8 | Med | `Widget/SysMonitorWidget.swift:46-48` against `Sampling/RateMath.swift:179-193` | The widget says Overloaded from a queue of 1.5 whatever the CPU is doing. The panel needs 2.0 and a busy CPU. The load average lags by a minute, so they can disagree after a burst. `DaySection.swift:135` also uses 1.5 | read | One `HistoryMinute.severity` through `RateMath.cpuSeverity`; the widget compiles both files already |
| B9 | Med | `Settings/SafeguardPage.swift:68` against `UI/SafeguardView.swift:52` | Pausing the safeguard is one click in Settings and two in the panel. The spec says "Taking protection away asks first" | read | Ask in Settings too |
| B10 | Med | `Shell/PanelController.swift:182-192` | A pinned panel that is covered drops to the slow sampling but keeps `panelFeed` and the history timer, so it still redraws. The comment at 58-61 says why that was stopped for a closed panel | read; cost not measured | Drop the feed when covered, restore it when visible |
| B11 | Low | `UI/PanelRootView.swift:753-769` against `Shell/GlyphRenderer.swift:750-772` | Battery colours differ. Unplugged at 18%, the menu bar is red and the panel orange. The widget has a third rule (line 170) | read | One `BatterySample.severity` |
| B12 | Low | `Shell/GlyphRenderer.swift:560` against `UI/DesignTokens.swift:75` | "Warn" is yellow in the menu bar and orange in the panel | read | Orange, unless yellow was chosen for the small bar. Ask |
| B13 | Low | `Settings/Previews.swift:81` against `UI/PanelRootView.swift:1887` | The preview colours cores by load at all times. The real strip stays gold while the Mac is calm | read | Pass the same `calm` |
| B14 | Low | `Sampling/Safeguard.swift:420, 471` | After a command, `ask(force: true)` is skipped if another ask is running, so the screen can show the state from before the command | read | Remember that one is owed |
| B15 | Low | `Shell/PanelController.swift:358-365`, `UI/PanelRootView.swift:831` | With Safeguard showing, ⌘1 to ⌘5 change a sort nobody sees, and the arrow keys are taken and do nothing | read | Ignore them there, or give the list arrow keys |
| B16 | Low | `Sampling/Leftovers.swift:130-138`, `Sampling/RestrictedProcessReader.swift:26-37, 171-179` | `launchctl`, `ps` and `top` run with no time limit. A `ps` that hangs stops the sampling queue. Only `Safeguard.run` has a limit | read | One `Command.run(path, args, limit)` |

### Structure

Ranked by what it saves on the next change.

| # | Where | Cost today | Fix |
|---|---|---|---|
| S1 | `Shell/GlyphRenderer.swift` 14, 140, 191, 238, 298, 357, 370, 728; `Settings/SettingsParts.swift` 5, 15 | Ten switches over the same five cells. `renderKey` and `shown` must match `drawCell` by hand, or the menu bar goes stale | One `content(of:in:)` returns what a cell shows; the rest read that |
| S2 | `Settings/SettingsStore.swift:14-32`, `UI/PanelRootView.swift:905-920`, `Settings/SettingsView.swift:294`, `Shell/PanelController.swift:363` | The lists are named in four places, and `!= .safeguard` is tested in three more | One row per list, with "shows processes" and "is available" |
| S3 | `Settings/SettingsView.swift:522-572, 581-627` | A page is five switch arms plus search entries far from its controls. A setting left out of search fails nothing | One row per page, search entries in the page's own file |
| S4 | `UI/PanelRootView.swift` | 2,887 lines: hover help 1-94, hints 96-238, root 243-1545, 11 cell types 1548-2099, list 2101-2420, open row 2425-2828, helpers 2830-2887 | Move into files |
| S5 | `Sampling/SamplingCoordinator.swift:142-155, 882-924` | Four named buffers and a 10-argument publish, called in two places | `histories[MetricID]`; the ticks fill in a snapshot |
| S6 | `main.swift` | 17 probe modes in one closure. The panel fixture and its case list are about 260 of its lines | `Probes/`, one function a mode |
| S7 | `SelfTest.swift` | One 1,800-line function | One function an area. Do this last |
| S8 | `Sampling/SamplingCoordinator.swift:82` uses a type from `UI/DesignTokens.swift:8`; `Sampling/History.swift:49` one from `Settings/SettingsStore.swift:36`; `Sampling/Diagnosis.swift:18` one from `Settings/AboutPage.swift:5` | Sampling cannot be read or reused alone | Move the three types to `Model/`; add a source check |
| S9 | CPU or memory in use is worked out again at `PanelRootView.swift:1323, 1355`, `SettingsView.swift:402, 406`, `GlyphRenderer.swift:632, 642`, `LiveHeader.swift:47` | `MetricsSnapshot.cpuLoad` exists, at the foot of `LiveHeader.swift:243-251`, where nobody finds it | Move it to the model and use it |

### Traps in the refactor itself

- **Both source checks can go quiet.** The size check lists only files directly inside `UI/` and
  `Settings/` (`SelfTest.swift:177-178`). Move a view into `UI/Panel/` and it is no longer checked, with
  the test still green. Both checks also find their folder from the test file's own path (1622), and
  both pass when they find no files.
- `formatBytes` is private in `PanelRootView.swift:2869` and again in `Probe.swift:131`. Making the
  first one shared will probably not compile (not tried). Put it in an `enum Format`.
- Move code as `extension PanelRootView` first. New `View` types change what redraws, and the open
  panel's 9.5% depends on that.

### Clean areas

The snapshot boundary and per-metric clocks; pid reuse guards in kill, pause and quit; pause kept on
disk and undone at exit; every animation from `Motion`; hidden-screen handling in the Settings waves.
Process arguments were spot-checked in `Safeguard`, `Diagnosis` and `Headless`, and nothing leaked;
that was not a full audit.

## The target shape

One target, more files. A second target would need access marks on every shared type and changes to
the widget's build, to enforce what one source check can.

```
Model/      + MetricID, SeverityThresholds, AppLimit, AppFacts, snapshot loads
Sampling/   + Command
UI/Kit/     HoverHelp, Buttons, Caret, Chip, Format, TintTabs, BarLayers, Motion
UI/Panel/   PanelRootView, Hints, Day, CPU, Memory, Traffic, Storage, Energy,
            LeftBehind, Footer
UI/Lists/   ListView, ProcessList, ProcessDetail, ProcessRows, SafeguardView
Settings/   one file a page, each with its search entries
Probes/     one file a mode, PanelCases, PanelFixture
```

```swift
/// One measured thing: its names, symbols and colour, written once.
enum MetricID: String, CaseIterable { case cpu, mem, net, disk, battery, power
    var look: MetricLook { Self.looks[self]! } }
struct MetricLook { let name, short, symbol, barSymbol: String; let tint: NSColor }

/// What a menu bar cell shows. Its key, width, drawing and spoken text read this.
enum CellContent: Equatable {
    case meter(load: Double, text: String, severity: MetricSeverity)
    case rates(down: Double, up: Double)
    case level(text: String, symbol: String, severity: MetricSeverity) }

struct ListSpec { let label, symbol, hint: String; let showsProcesses: Bool
                  let isAvailable: () -> Bool }
struct PageSpec { let title, symbol: String; let tint: Color; let items: [SettingItem]
                  let isAvailable: () -> Bool }
```

| New type | Callers that exist today |
|---|---|
| `MetricID` | `BarCell`, `SettingsStore.ProcSort`, `GlyphRenderer.identityColor`, `ProcessList.tint` |
| `CellContent` | `renderKey`, `shown`, `measureCell`, `drawCell`, `accessibilityFor`, `tooltipValue` |
| `ListSpec` | The panel tabs, the Settings picker, ⌘G |
| `PageSpec` | The sidebar, the search, the page shortcuts, `--probe-settings` |
| `Format` | Panel, Safeguard, day chart, Settings, notices |
| `Command` | `Safeguard`, `Leftovers`, two readers in `RestrictedProcessReader` |

`BarCell` and `ProcSort` keep their stored names; each gains a `metric`. The menu bar's own network and
disk symbols are deliberate (`GlyphRenderer.swift:388-399`), hence `barSymbol`.

**Another tool like zrecover:** no protocol. There is one such tool, and its commands and wording are
its own. A second gets its own model, a `ListSpec` row and a `PageSpec` row.

**Where the two parallel jobs plug in.** Looks: `UI/Looks.swift` through `BarLayers` and `GraphView`,
as already started; commit it before step 3. Docs page: a `SettingsPage` case and a full-page branch
beside About (`SettingsView.swift:37`), after B1.

## The visual standard

| Part | Written by hand now | Keep |
|---|---|---|
| Icon button | Seven: `PanelRootView` 1301 (26x22), 1595 (18x18, no fill), 2616 (22x20), 2633, 2820; `SafeguardView` 292 (20x18); `AboutPage` 280 | `IconAction` at 22x20, radius 4, tint at 12%. In `drawn-project-open-light.png` the pin and the bell sit side by side at two sizes. The footer keeps 26x22 as a named large size |
| Press twice to confirm | Three: `PanelRootView` 1570-1582, 2636-2645; `SafeguardView` 314-325 | `ConfirmAction` |
| Open and close caret | Four: `PanelRootView` 1745, 2243; `SafeguardView` 189 (8 pt); `AboutPage` 220 (10 pt) | `SectionCaret`, 9 pt |
| Small capsule | `PanelRootView` 880, 2276, 2284; `AboutPage` 216; `SafeguardPage` 181 | One `Chip(text, tint)`, fill 10%, tinted 13% |
| Hover shade | 7% at `PanelRootView` 1588, 1778, `SafeguardView` 201, `SettingsView` 479 | 7%, as a token |
| Search field | `PanelRootView` 927-961 (radius 4, grey 12%); `SettingsView` 138-158 (radius 7, 7%) | One view, the Settings look |
| Card | `AboutPage` 308 (4%); `LiveHeader` 237-239 (5%) | `Card` |
| Corner radius | 1, 2.5, 3, 4, 5, 5.5, 6, 7, 10, 12 | mark 3, chip and row 4, group 6, control 7, card 10. The lit tab stays 5: it sits 2 inside a 7 |
| Bar track | 18% at `PanelRootView` 1621, 1888, `SettingsParts` 91, `Previews` 82; 14% in `TintTabs` 79; 7% in `SafeguardView` 281 | 18% for a bar, 7% behind text |
| CPU and disk colour | `DesignTokens` 84-92 and again in `GlyphRenderer` 141, 144; gold a third time in the widget, 64 | `MetricID`. The menu bar has only the dark-mode gold today |
| Memory teal | `Color.teal` at `PanelRootView` 1820, 1842, 1847 | `memTint` |
| Watts colours | `PanelRootView` 718-723: CPU orange, GPU teal, Neural Engine purple | Orange means trouble, teal is memory, purple is network. Use `cpuTint` for CPU and plain text for the others |
| State colours | `.orange` and `.red` by hand in about 25 places | `severityColor` where it is a level; leave actions alone |
| Text size | Fixed-width 8 to 12, system 8 to 24, chosen at each use | Name four: caption 9, detail 10, body 11, figure 12 |
| Duration text | Six: `PanelRootView` 1180, 1605, 2764, 2771; `DaySection` 293; widget 120 | `Format.duration` with a short form |
| Gigabytes | `6.55 GB`, `7.4 of 8 GB`, `39.5 / 64 GB`: `PanelRootView` 2869, 1489; `Safeguard` 368; `DaySection` 299 | Name the styles in `Format` first, with no text changed. Choosing fewer is the owner's call |
| Traffic scale | The same curve at `PanelRootView` 2038, `GlyphRenderer` 520, `SamplingCoordinator` 728 | `throughputFrac` |
| Backdrop | `PanelRootView` 2878 copies the kit's `VisualEffect` | The kit's, with `.menu` |

## The kit

**First, a safe way in.** Switchboard (`scripts/build.sh:30`), ntfsutil (`app/build.sh:58`) and i-dream
(`tools/widget2/build.sh:21`) compile the kit in the same module as their own code, and `kit-sync.sh`
copies every file to every app. Switchboard and i-dream have their own `Motion`; Switchboard and
ntfsutil their own `UISize`. Adding either name to the kit breaks those builds at the next sync. Let
`apps.txt` list which modules each app takes, and add a module to an app in the commit that deletes
its copy.

| Goes to the kit | Second caller today | Note |
|---|---|---|
| `UpdateCheck` | Switchboard `SettingsAbout.swift:105` | Same code, already drifted: Switchboard checks that the link is on github.com, sys-monitor (`AboutPage.swift:89`) does not |
| Changelog parser | Switchboard `SettingsAbout.swift:60` | Share the reading. Each app keeps its own look |
| Motion: two speeds, curve, Reduce Motion | Switchboard `Motion.swift:11`, i-dream `Kit.swift:179` | Same numbers. "Arrive" comes from above here and from below in Switchboard, with no reason given; pick one |
| Hover help | Switchboard `FooterTips`, `Kit.swift:1483` | The same stack, written twice |
| `SingleInstance` | Xenon Doctor `AppDelegate.swift:40`, i-dream `App.swift:36` | The headless check needs a hook |

| Stays here | Why |
|---|---|
| `UISize` | Switchboard scales text, icons and controls by three factors, this app by one. Same name, different idea |
| `TintTabs` | Switchboard's `SubTabs` looks and behaves differently |
| `BarLayers`, `GraphView`, `GraphCursor` | No second caller found |
| Settings window | Switchboard's is tied to its key router and drafts. Share the parts above, not the frame |
| Colours | Each app's identity |

So of the suspected kit parts, only `Motion` and `HoverHelp` hold up.

## Steps, in order

Each builds and ships alone. "Same pictures" means `--probe-panel` in dark and light plus
`--probe-settings`, before and after, compared by eye or by hash. The history fixture uses the current
time, so pictures that show a clock will differ.

| # | Step | Check |
|---|---|---|
| 1 | B1, B2, B3, then B4 to B10, one commit each | A test for each that fails without the fix. B2: change a limit in Settings, look at the panel |
| 2 | Make both source checks search all folders and fail on fewer files than expected | Put a bare `12` in a file in a new subfolder: the check goes red. Remove it: green |
| 3 | Split `PanelRootView` into files as extensions. Move `Format`, hints and hover help out | Same pictures; `--probe-cpu 22` near 9.5% |
| 4 | Move `SeverityThresholds`, `AppLimit`, `AppFacts` and the snapshot loads to `Model/`. Add the check that `Sampling/` names no UI type | Self-test; the widget still builds |
| 5 | `ListSpec` and `PageSpec` | Same pictures; search finds every page; ⌘1 to ⌘9 |
| 6 | `MetricID` and `CellContent` | Same pictures from `--probe-glyph`; the redraw tests; closed CPU still 0.30% |
| 7 | One button, caret, chip and search field | **Pixels change here.** Show before and after |
| 8 | Named histories; the ticks fill in a snapshot | Self-test; the tier drills in `tools/drills/`; both CPU figures |
| 9 | `Probes/` out of `main.swift`, then the self-test by area | Every flag still answers; the same number of `ok` lines |
| 10 | Kit modules, then `UpdateCheck`, then Motion | `kit-sync.sh --check`; build all six apps |

Steps 1 to 5 bring most of the gain. Stop there if time is short.

## Leave alone

- **The coordinator's timers, tiers and baselines.** Each odd line answers a recorded bug.
- **`BarLayers` and the feed that runs only while open.** They are why the panel costs 9.5%.
- **A registry of panel sections.** Each has its own layout, and the body at 344-373 already reads as a list.
- **`SettingsStore`'s long form.** A property wrapper would save lines and risk stored settings.
- **`Safeguard` as one file.** It is long but about one thing.
- **The widget's separate drawing.** Only its verdict should be shared (B8).
- **`--json` keys.** Only the value fixed by B4 changes; note it in `docs/19-phone-contract.md`.

## Not proven

- B2 to B16 were traced in the code and not reproduced in the app.
- The "after" counts are estimates from the proposed shape.
- B10's cost needs a CPU reading with a pinned, covered panel.
- A frozen list may also survive closing the panel with the pointer on it. That depends on whether SwiftUI sends the hover exit: a guess.
- The owner's choice: B12, gigabyte styles and step 7.
