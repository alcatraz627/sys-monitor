<div align="center">
  <img src="assets/cover.svg" alt="sys-monitor, a system monitor for the macOS menu bar" width="900">
</div>

<h1 align="center">sys-monitor</h1>

<p align="center">
  A macOS menu bar system monitor that says how your Mac is in one word, who is behind
  it, and what it was doing an hour ago.
</p>

<p align="center">
  <img alt="Swift 5.9" src="https://img.shields.io/badge/Swift-5.9-orange?logo=swift&logoColor=white">
  <img alt="macOS 13+" src="https://img.shields.io/badge/macOS-13%2B-007AFF?logo=apple&logoColor=white">
  <img alt="Architecture" src="https://img.shields.io/badge/arch-Apple%20Silicon-555">
  <img alt="Closed CPU" src="https://img.shields.io/badge/CPU%20closed-0.3%25%20of%20a%20core-success">
  <img alt="Footprint" src="https://img.shields.io/badge/footprint-68%20MB-3ddb84">
  <img alt="License" src="https://img.shields.io/badge/license-MIT-blue">
</p>

---

## What it is

A small native app that lives in the menu bar. The menu bar item is a live readout of any
of CPU, memory, network, disk and battery, in the order you like.

Click it for the panel. The top line is one word (Calm, Working, Busy, Overloaded, Short
on memory, Slowed by heat) beside the past day as a strip. Under it are CPU, memory,
network, disk, storage and power, each naming the apps behind it. Below those is a list of
processes in plain words: "server.js, node in web-shop" and not the seventieth `node`.

It is meant to run all day without adding to the load it measures. A cheap reading feeds
the menu bar, the expensive one runs only while the panel is open, and one line a minute
goes into the history.

It uses AppKit, SwiftUI, Combine, IOKit and Darwin, and nothing from outside macOS. It
needs no root and no special permission. It is not sandboxed, because a sandboxed app
cannot list processes.

---

## Install

### 1. Download it

Get the latest `sys-monitor-X.Y.Z.zip` from
[**Releases**](https://github.com/alcatraz627/sys-monitor/releases/latest), unzip it, and
move `sys-monitor.app` to `/Applications` or `~/Applications`. Opening at login needs it to
stay in one place.

> **Gatekeeper.** Unless a release says it is notarized, macOS quarantines the download.
> Clear that once:
> ```bash
> xattr -dr com.apple.quarantine /Applications/sys-monitor.app
> ```
> Or right-click the app, choose **Open**, and **Open** again.

### 2. Build it

You need the Xcode Command Line Tools (`xcode-select --install`), not full Xcode.

```bash
git clone https://github.com/alcatraz627/sys-monitor.git
cd sys-monitor
./build.sh --install        # build it and its widget into ~/Applications
open ~/Applications/sys-monitor.app
```

A copy you build is not quarantined. `./build.sh` alone only makes `./sys-monitor.app`.

### 3. Work on it

```bash
./build.sh --dev            # a separate dev copy, marked "·dev", that quits itself
./build.sh --dev-stop       # quit the dev copy
sys-monitor --self-test     # the regression suite
sys-monitor --json          # everything it reads, as JSON
tools/drills/               # timed behavioural drills
```

Here `sys-monitor` is `sys-monitor.app/Contents/MacOS/sys-monitor`. Start with
[`AGENTS.md`](AGENTS.md) and [`docs/README.md`](docs/README.md).
[`RELEASING.md`](RELEASING.md) covers a release.

**Requirements:** macOS 13 or newer on Apple Silicon. The desktop widgets need macOS 14.
The source has Intel fallbacks, where power reads "unavailable", but releases carry no
Intel build.

---

## Features

| Area | What you get |
|------|--------------|
| **Menu bar** | Any of CPU, memory, network, disk and battery, in any order. Compact size, bytes or bits, and fewer readings on a notched display. |
| **The day** | The top line opens into a chart of 6 hours, 24 hours or 7 days with the apps that used the most CPU time. Point at a spike to see who was on top. Kept 14 days, on this Mac only, about half a megabyte a day. |
| **Plain names** | The script, project and job behind `node`, `python` and `Helper (Renderer)`. What macOS services do. Coding agents by session name. |
| **Sections** | Each opens for detail. CPU has a map of every core over time. Memory has its five pools. Network and disk have the processes behind the number, and storage has your largest folders. |
| **Processes, apps, projects** | Sort by CPU, memory, disk, network or power. Find by name, port (`:3000`) or limit (`>5:cpu`). The Apps and Projects views add up everything that belongs together. Open a row for its path, its ports and what is in it, and to quit, pause, focus or reveal it. |
| **Left behind** | Servers and build tools that closed sessions left running, with the memory they hold. |
| **Diagnosis** | One button copies what is wrong and what is behind it, as text for a bug report, a colleague or an agent. `--diagnose` prints it, and `--why next-server` says what happened to a process that is gone. |
| **Safeguard** | On a Mac that runs zrecover: what it is watching, what it stopped and why, and its limits as settings. Absent without it. |
| **Mine** | On a Mac that runs zrecover: has coding agents' heavy jobs give way to you until a time you set. |
| **Sensors** | Your Mac in 3D, seen through its case: each core, chip, cable and sensor, live. Turn it, go close, or look back over the day. |
| **Colours that mean trouble** | CPU turns warm when work is queueing, not when it is busy. Memory turns warm when macOS is reclaiming it, not at a percentage. Storage goes by the room left. |
| **Desktop widgets** | Eight: what felt wrong today and why, your Mac in 3D, the past day, the week, memory, storage and when it will be full, what your own apps cost, and what was left running. macOS redraws them a few times an hour. |
| **Alerts** | A notification when CPU or memory stays high, off until you switch it on, or when an app or project passes a memory limit you set. |
| **Looks** | Five ways to draw graphs, four for bars and three for cores, chosen by picture. |
| **Settings** | A live preview of what each page controls, light or dark, five sizes, the docs as tabs, and search with ⌘F. |
| **Keyboard** | ⌥⌘M, or another key you choose, opens the panel from any app. Arrows, Return, ⌘F and ⌘1 to ⌘5 work inside it, and ⌘/ lists the rest. |

---

## How it works

```
┌───────────────────────── sys-monitor.app ─────────────────────────┐
│  main thread                        sampling queue                │
│  ┌──────────────────────┐           ┌──────────────────────────┐  │
│  │ menu bar item        │  closed   │ SamplingCoordinator      │  │
│  │ panel (SwiftUI)      │  or open  │  closed: CPU, memory,    │  │
│  │ settings             │──────────▶│          what is shown   │  │
│  └──────────▲───────────┘           │  open:   everything      │  │
│             │ one immutable         └────────────┬─────────────┘  │
│             └─ snapshot per update ──────────────┘                │
│                                                                   │
│  history queue: one line a minute ──▶ file ──▶ day chart, widget, │
│                                                --json             │
└───────────────────────────────────────────────────────────────────┘
```

Rates divide by the time that really passed, so a late timer cannot invent a spike. Private
frameworks (power, traffic per process) are looked up while running, and a missing one
turns off its own feature and nothing else.
[`docs/00-overview.md`](docs/00-overview.md) has the detail.

---

## Performance

On a busy 18-core Mac with 1,400 processes, in percent of one core: 0.32% with the panel
closed and 9.5% with it open. Memory is 68 MB.
[`docs/11-perf-audit.md`](docs/11-perf-audit.md) says what those include and how to measure
them.

---

## Documentation

| Doc | What it is |
|-----|------------|
| [`docs/guide/`](docs/guide/01-start.md) | How to use it, how each figure is measured, the safeguard, commands and looks. Also in Settings > Docs |
| [`docs/README.md`](docs/README.md) | The index |
| [`docs/00-overview.md`](docs/00-overview.md) | The pieces, and where each feature lives |
| [`docs/14-panel-spec.md`](docs/14-panel-spec.md) | What each part of the panel is for |
| [`docs/18-ideas.md`](docs/18-ideas.md) | What may come next |
| [`docs/19-phone-contract.md`](docs/19-phone-contract.md) | The JSON other tools read |
| [`CHANGELOG.md`](CHANGELOG.md) | What changed |

---

## Not planned

- **The App Store.** Power and traffic per process come from private frameworks, which
  review does not allow. Direct distribution does.
- **CPU speed per cluster, yet.** The reader exists (`--probe-freq`), but its figures need
  checking against `powermetrics` before they are shown.

---

## License

[MIT](LICENSE).

## Acknowledgements

- [`htop`](https://htop.dev/) for the interaction model.
- [`exelban/stats`](https://github.com/exelban/stats) for the sampling patterns.
- [`macmon`](https://github.com/vladkens/macmon) and socpowerbud for reading power without root.
- The Apple Developer Forums threads on `host_processor_info`, `IOBlockStorageDriver` and
  `proc_pidinfo`.
