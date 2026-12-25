# sys-monitor agent guide

Reader: an agent about to change this repo.

sys-monitor is a menu bar system monitor meant to run all day. Its first rule is
that it must not add to the load it measures.

## Layout

| Part | Code | Job |
|---|---|---|
| Shell | `Sources/sys-monitor/Shell/` | Status item, panel, keys, settings window |
| Shared kit | `Vendor/ClaudeMacKit` (copy of `../claude-mac-kit`; edit the kit, run its `scripts/kit-sync.sh`) | App menu, Dock presence, translucent backdrop |
| Sampling | `Sources/sys-monitor/Sampling/` | Counters, process names, the minute history |
| Model | `Sources/sys-monitor/Model/` | Snapshots, the verdict, the stores the UI reads |
| UI | `Sources/sys-monitor/UI/`, `Settings/` | The SwiftUI panel, a file a section in `UI/Panel/`, and the pages of the kit's Settings window. `UISize.swift` scales both |
| Self-test | `Sources/sys-monitor/SelfTest.swift` | The decision and parsing checks, run by `--self-test` |
| Widgets | `Widget/`, `Vendor/ClaudeMacWidget` (the kit's half) | The eight desktop widgets, built into the installed copy and the release only |
| Guide | `docs/guide/` | What Settings > Docs shows, a tab a file. Change it with the feature |
| Icon | `assets/icon.svg`, `assets/make-icon.sh` | The app icon source and the script that makes the `.icns` |
| Version | `VERSION` | The one place it is written; `build.sh` stamps it |

`docs/00-overview.md` has every file and which feature lives where.

## Build, run, test

```bash
./build.sh                 # release build, assembles ./sys-monitor.app
./build.sh --install       # build and copy to ~/Applications (the copy launch-at-login uses)
./build.sh --dev           # an isolated dev copy that quits itself; never touches yours
./build.sh --dev-stop      # stop the dev copy
~/Applications/sys-monitor.app/Contents/MacOS/sys-monitor --self-test   # must end in ALL PASS
bash Widget/build-widget.sh --preview <dir>   # draw the widget's states to images
bash assets/make-icon.sh   # rebuild Resources/AppIcon.icns after editing the icon
python3 ~/.claude/scripts/suites/suites.py changed   # core, and what your files call for; `breaks` tests the tests (Tests/suites.json)
```

A bare `swift build` fails on `@State` with the command line tools' newest SDK.
`tools/sdk.sh` picks one that works; the build scripts source it.

## Before calling a change done

1. `--self-test` ends in `ALL PASS`.
2. After any change that adds work, compare with the baseline below.
3. For a UI change, read `--probe-panel <dir> --appearance dark|light` and
   `--probe-settings <dir> dark|light`, then open the panel and Settings on the
   real screen.
4. For a change of page, list or section, `--probe-motion <dir> --slow 8` on a debug build: every line says `moves`.
5. Use it: `--rehearse <dir> "key cmd f; type chrome; key return; shot found; key esc"` drives the
   real panel (after `settings`, a Settings window) out of sight, without taking the keyboard.
   Read the pictures; the log alone misses what a person would see.
6. Install with `--install`. The repo copy is not the one that runs at login.

## Measured baseline

| State | Figure (2026-12-22, busy M5 Max, percent of one core) |
|---|---|
| Panel closed, 5 s updates, 1.4.0 | 0.30% |
| Panel open, `--probe-cpu 22`, 1.4.0 | 9.5% |
| The same for 1.4.1, 1.5.0 and 1.5.0's dearest look, side by side under a load of 70 | 11.8%, 11.8%, 11.8% |
| 1.4.1 and 1.5.1 side by side; the rows now fit their words to the space | 11.1%, 11.8% |
| 1.4.1 and 1.6.0 side by side, two rounds | 12.3%, 12.9% then 11.8%, 11.8% |
| 1.4.1 and 1.6.1 side by side, two rounds; closed | 9.4%, 10.1% then 11.8%, 11.3%; 0.30% |
| 1.4.1 and 1.6.2 side by side, two rounds under a load of 50 | 14.3%, 14.1% then 14.0%, 13.1% |
| Panel open on Processes, Mine and Sensors side by side, two rounds under a load of 60 | 12.0%, 5.5%, 6.2% then 12.5%, 5.2%, 5.8% |
| 1.9.0: panel open on Processes and Sensors side by side; closed | 9.0%, 3.3%; 0.28% |
| 1.10.3 and 1.11.0 side by side, open on Sensors, two rounds: five more graphs, and the Mac in 3D drawn 15 times a second while its fans turn | 4.7%, 5.7% then 3.7%, 4.9% |
| 1.11.0 on Sensors: with nothing moving; turned by hand, 60 pictures a second reaching the screen and none over 17 ms apart | 4.8% then 4.1%; 10.2% |
| 1.11.0: a background reading of the sensors, once a minute; closed | 2.3 to 3.5 ms, 0.007% of a core; 0.02% |
| 1.10.3 and 1.11.0, memory open on Sensors; a minute after closing | 171 MB, 172 MB; 53 MB, 55 MB |
| 1.11.1 and 1.12.0 side by side, open on Sensors, three rounds; turned by hand; memory open, then closed | 4.8%, 5.0% then 6.4%, 6.1% then 7.4%, 7.0%; 8.6%, 9.0%; 175 MB, 171 MB, then 65 MB, 66 MB |
| 1.14.0: Settings on This Mac and on General, side by side in time, panel closed; the picture for the widget, every 15 minutes | 3.5%, 3.3%; 35 to 70 ms, under 0.01% of a core |
| 1.14.1 and 1.15.0 in turns, panel closed, two rounds under a busy Mac | 0.63%, 0.54% then 0.68%, 0.22% |
| 1.15.0 and 1.16.0 in turns, panel closed, two rounds; looking for what was stopped or crashed, every 5 minutes and only with that widget placed | 0.57%, 0.58% then 0.55%, 0.58%; 24 ms, 0.008% of a core (89 ms the first time) |
| `--sensors`, one call | 0.22 s, 35 ms of processor |
| Memory with the panel closed | 68 MB |
| Settings open, 1.3.0 | 1.2%, 146 MB |
| Safeguard list open, on top of the panel | about 1.7%, in zrecover's own process |
| Desktop widget between redraws | 0%, 9.6 MB |

How: `docs/11-perf-audit.md`. A change that raises a figure needs a reason in its
commit.

## Flair, kept on purpose

| Kind | What |
|---|---|
| Live | The verdict dot with one ring when it changes; the day as a strip of light; the icon in Settings drawn from the live readings |
| Looks | Graphs, bars and cores each drawn several ways, chosen in Settings > Panel; a glow while the Mac is busy, off by default |
| Material | Soft fills under the graphs, a dot at "now", rows washed to their share of the top one |
| Motion | Rows slide to a new rank, sections lift into place, bars glide, the lit tab slides, waves drift behind the name in Settings |

Rules and ideas: `docs/18-ideas.md`. Every animation comes from `UI/Motion.swift`, and
the self-test fails on one that does not.

## Release

`RELEASING.md` and `release.sh`. Edit `VERSION` and add the `CHANGELOG.md` entry first.

## Constraints

- The sensors are read in the background once a minute, on the history's own tick, and never by a timer of
  their own: at most 12 ms of processor or 0.02% of a core, or `SensorKeeper` slows itself down.
- `MacPortrait` draws the widget's picture every 15 minutes, only while that widget is placed, and lets the renderer go. `--probe-portrait` times it.
- Each view of the 3D Mac that can be up beside another has a `MacStage` of its own. Two sizes on one stage chase each other without end.
- `LidFollower` reads the hinge 4 times a second while Sensors is on screen, 30 while the lid moves, and never otherwise.
  The motion sensors beside it are marked as restricted by macOS: leave them alone.
- The Mac in 3D is drawn by `MacPainter` on its own queue. Nothing in `UI/Mac3D` may publish to SwiftUI for each picture.
- A copy opened from outside an Applications folder opens the installed one and leaves, so login never keeps a build.
  `--here` keeps it: `build.sh --run` passes that.
- Listing processes runs only while the panel is open, once a minute for the history, and once
  for a notice about to be sent, which names the app behind it.
- Process arguments can hold passwords and whole prompts. Only a script's file name, a
  project folder or a session's label may be shown, stored or printed.
- `--json` is a contract with other tools: `docs/19-phone-contract.md`. So is
  `~/Library/Application Support/sys-monitor/shared/cost.json`, which the other apps read
  their own cost from (`AppCost` in the kit). It holds app names and numbers only.
- `Sampling/` and `Model/` name no type from a screen, and a command runs through `Command.run`, with a limit.
- No sandbox, no root, no entitlements in the app. The widget is sandboxed, as macOS
  requires, and may read only the app's own folder. Its button asks for a fresh reading and
  its links open a place; neither ever acts, because anything on the Mac can send the same.
- The What happened widget holds only what a person there would have noticed, never a figure the panel shows on opening: `docs/22-what-happened-widget.md`.
- The panel hangs on the screen the pointer is on, and never outgrows it: `DropPanel.ceiling`, then
  `PanelState.tight`. `--rehearse <dir> "room 640; shot tight"` shows it on a short screen.
- Every measurement in `UI/` and `Settings/` is written `12.pt`, so the size setting reaches
  it. The self-test fails on a bare one.
- A process is called left behind only when every sign in `Sampling/Leftovers.swift` agrees.
  Never loosen one without a test, and never quit one without a click.
- zrecover alone slows or stops a process for the Mac's sake. This app shows it and passes
  choices to its command; it has no limit of its own that stops anything.
- Switchboard owns services and what a port is for. This app says which process holds one.
- Everything about zrecover, Claude or any other tool is absent, not broken, without it.
- Nothing stays paused once the app has quit.
- The network is used for one thing: Check for updates, when pressed.
- Never `.contentTransition(.numericText())`: it keeps an image of every digit it draws.
- The owner has whitelisted this repo for agent pushes.
- The app follows the shared Mac app standard: `~/.claude/features/mac-apps/`. Where it
  differs: a tooltip on the menu bar item in place of a hover card, one key open to change and the rest fixed.
