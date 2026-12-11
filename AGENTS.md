# sys-monitor agent guide

Reader: an agent about to change this repo.

sys-monitor is a menu bar system monitor meant to run all day. Its first rule is
that it must not add to the load it measures: about 0% CPU at idle.

## Layout

| Part | Code | Job |
|---|---|---|
| Shell | `Sources/sys-monitor/Shell/` | Status item, panel, settings window |
| Shared kit | `Vendor/ClaudeMacKit` (copy of `../claude-mac-kit`; edit the kit, run its `scripts/kit-sync.sh`) | App menu, Dock presence, translucent backdrop |
| Sampling | `Sources/sys-monitor/Sampling/` | CPU, memory, processes, network, disk, power |
| Model | `Sources/sys-monitor/Model/` | Snapshots and the stores the UI reads |
| UI | `Sources/sys-monitor/UI/` | The SwiftUI panel and settings |
| Self-test | `Sources/sys-monitor/SelfTest.swift` | The decision and parsing checks, run by `--self-test` |
| Widget | `Widget/` | The Notification Centre widget, built into the installed copy only |
| Icon | `assets/icon.svg`, `assets/make-icon.sh` | The app icon source and the script that makes the `.icns` |

## Build, run, test

```bash
./build.sh                 # release build, assembles ./sys-monitor.app
./build.sh --install       # build and copy to ~/Applications (the copy launch-at-login uses)
./build.sh --dev           # an isolated dev copy that quits itself; never touches yours
./build.sh --dev-stop      # stop the dev copy
~/Applications/sys-monitor.app/Contents/MacOS/sys-monitor --self-test   # must end in ALL PASS
bash assets/make-icon.sh   # rebuild Resources/AppIcon.icns after editing the icon
```

## Before calling a change done

1. `--self-test` ends in `ALL PASS`.
2. After any change that adds work, measure idle cost with the panel closed:
   `top -l 5 -s 4 -pid <pid>`. It must stay near 0%.
3. For a UI change, open the panel and Settings on the real screen, in dark and
   light.
4. Install with `--install`. The repo copy is not the one that runs at login.

## Release

`RELEASING.md` and `release.sh`. Bump the version in `Resources/Info.plist` and
add the `CHANGELOG.md` entry first.

## Constraints

- Expensive sampling runs only while the panel is open.
- No sandbox, no root, no entitlements.
- The owner has whitelisted this repo for agent pushes.
- The app follows the shared Mac app standard:
  `~/.claude/features/macos-menubar-widget.md` §15.
