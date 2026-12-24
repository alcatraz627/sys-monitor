---
reader: developer or agent
symbol: terminal
---
# Commands

The app's own program answers questions from a terminal, a script or an agent. The app does
not have to be running, except for history.

```bash
alias sys-monitor=~/Applications/sys-monitor.app/Contents/MacOS/sys-monitor
```

## Ask

| Command | Answers |
|---|---|
| `--diagnose` | What is wrong and what is behind it, as Markdown. Add `--json` for data |
| `--why <pid, name or :port>` | What happened to a process: stopped, slowed or crashed, in the past 7 days |
| `--who <pid or :port>` | What a process is, in plain words |
| `--json` | Every reading. Add `--hours 24` for history |
| `--sensors` | Heat, fans, watts, cores and ports as data. Add `--hours 24` for the background record |
| `--left-behind` | What closed sessions left running |

`--why` exits 0 when it knows something and 1 when it does not. The keys of the JSON are a
contract: [the full list](../19-phone-contract.md).

## For an agent

1. A process you started is gone: `--why` with its name or its port.
2. A port is taken: `--who :3000`.
3. The Mac is slow: `--diagnose`.
4. A build needs more memory than the safeguard allows: run the `zrecover allow` line that
   `--why` prints, before starting again.

## Check the app

| Command | Does |
|---|---|
| `--self-test` | Runs every check. Ends in ALL PASS |
| `--probe-panel <folder>` | Draws every state of the panel to pictures |
| `--probe-settings <folder>` | Draws every page of Settings |
| `--probe-motion <folder> --slow 8` | Photographs each change on its way, and fails on one that jumps |
| `--probe-cpu 22` | Measures the open panel for 22 seconds |

## Build it

```bash
git clone https://github.com/alcatraz627/sys-monitor.git
cd sys-monitor
./build.sh --install
```

It needs the Xcode command line tools. [How the code is laid out](../00-overview.md) comes
first for anyone changing it.
