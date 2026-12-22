# Changelog

Newest first. The version is in `VERSION`. `RELEASING.md` has the release steps.

## Unreleased

### Fixed
- Quitting while Storage measures folders stops the measurement too. It used to stay
  behind, waiting on a permission question nobody would answer.
- NET and DISK say "measuring" or "not available" when the apps behind them cannot be
  read yet, instead of "no traffic".
- The memory bar is drawn against the memory fitted, so what no band covers is a gap.

## 1.2.1 (2026-12-22)

### Fixed
- CPU no longer reads 0% for a moment on a busy Mac. macOS answers from a copy of its
  counters up to a second old, and two readings of one copy looked like no work.
- Memory no longer turns orange under ordinary heavy work. The warning starts where
  bringing memory back out of compression costs time you could notice.

## 1.2.0 (2026-12-22)

### Added
- One word at the top of the panel for how the Mac is, with the app behind it and the
  past day as a strip. It opens into a chart of 6 hours, 24 hours or 7 days. Point at it
  to see who was using the CPU in that minute.
- History: one line a minute, kept 14 days on this Mac. Settings > History turns it off
  or clears it.
- Processes in plain words: the script, project and job behind `node` or `python`, what
  macOS services do, and coding agents by session name.
- An Apps view that adds up everything belonging to one app.
- The desktop widget shows the past day and who used it, in three sizes.
- Keys for the panel, listed in Settings > Keyboard. The key that opens it can be
  changed, and Settings says so when another app holds it.
- Light, dark or system appearance.
- `--json`, `--who` and `--names`, for other tools.
- A mark on the day chart where zrecover stopped something, on a Mac that has it.

### Changed
- Settings is rebuilt: a live preview of the menu bar item, limits set against the
  current reading, and pages for History, Speed and Keyboard. Colours and Processes
  moved into Panel.
- Process numbers are off by default. Settings > Panel > Process numbers brings them
  back.
- The pin moved from the CPU header to the top line.
- Free storage matches Finder, and its colour follows the room left.
- Folder sizes are kept for a day, with a button to measure again.
- Opening the app a second time shows the panel of the copy already running.

### Fixed
- Memory no longer grows with use: 68 MB where 1.1.0 held 276 MB after three days.
- CPU with the panel closed is less than half of 1.1.0's, and about a third with it open.
- CPU power no longer reads 0 W where macOS gives no figure.
- VPN traffic is counted once.
- The memory line names the app and not the terminal it was started from.
- The right-click menu names the busiest app with the panel closed.
- The panel opens at the height you chose after a section had made it taller.
- Processes that have ended are no longer listed or counted.

## 1.1.0 (2026-12-03)

### Added
- An app icon, in the Dock, the app switcher and Finder. The source is
  `assets/icon.svg`, built by `assets/make-icon.sh`.
- A standard menu bar while Settings is open: Cmd-Q quits, Cmd-W closes, Cmd-,
  opens Settings, Cmd-M minimizes, and the editing keys keep working.
- The app joins the Dock and app switchers while Settings is open and leaves
  when it closes. Clicking the app again opens Settings.
- `AGENTS.md`, the setup guide for working on the repo.
- Settings search: Cmd-F finds any page or setting, Cmd-G and Shift-Cmd-G
  step through the matches, and the last search stays until it is cleared.
- A card at the top of the Settings sidebar with the app icon, name and
  version.
- General > Window > "Show in Dock and app switcher", which takes effect at
  once.

## Since 1.0.0

### Added
- Storage view: which folders use the disk.
- A Notification Centre widget.
- The panel names the process behind CPU and memory load.

### Fixed
- A closed panel no longer costs CPU.
- Real per-process CPU, and system processes are listed.
- A pin is dropped when its process is gone.
- The window is no longer shorter than its content.

## 1.0.0 (2026-06-18)

First public release.
