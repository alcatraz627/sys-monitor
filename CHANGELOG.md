# Changelog

Newest first. The version is `CFBundleShortVersionString` in
`Resources/Info.plist`. `RELEASING.md` has the release steps.

## Unreleased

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
