---
reader: developer
---

# What sys-monitor costs

Measured 2026-12-22 on an 18-core M5 Max with macOS 27.2, about 1,400 processes and a
load of 45 to 90. Percentages are of one core. The Mac was busy throughout, so an idle
one should read lower. That has not been measured.

| State | 1.1.0 | 1.2.0 |
|---|---|---|
| Panel closed, 5 s updates, five readings in the menu bar | 0.79% | **0.32%**, history included |
| Panel open, 1 s updates (`--probe-cpu 22`) | 28.9% | **10.7%** |
| Panel open on screen, 2 s updates | not measured | 10.3% |
| Settings open, the waves moving (1.3.0) | not measured | 1.2%, 146 MB |
| Memory, panel closed again | 276 MB after 3 days | **68 MB** after 10 minutes |
| History on disk | none | about 0.5 MB a day, 14 days kept |
| Desktop widget between redraws | none | **0%**, no wakeups, 9.6 MB |
| Desktop widget, one redraw | none | 0.08 s of CPU with 9 hours of history, about 0.12 s expected with two full days; at most 96 a day |

The 1.2.0 memory figure is young. After 7 hours it read 87 MB, so read it again
after a few days before trusting it.

With the panel closed the app now does nothing between updates: a second-by-second
trace reads 0.0 ms, then 13 ms at each update, then 25 ms more once a minute for the
history.

The open figure leaves out two helpers it starts: `ps` on every second update (73 ms)
and `top` once a minute (1.4 s). They read the system processes macOS hides from an
unprivileged app.

## What was wrong in 1.1.0

| Cause | Cost | Now |
|---|---|---|
| Header digits rolled with `.contentTransition(.numericText())` | 85 MB of glyph images after 200 changes, never given back; 96 ms of CPU a change against 2 ms | Plain text |
| Power subscribed to every counter on the Mac | 125 ms a reading | The energy group only, 8 ms |
| The per-app network subscription outlived the panel | Half of the idle cost on a busy Mac. The system reports every connection any program opens | Held only while open |
| Bars animated by SwiftUI | A redraw of the panel for each frame | Core Animation layers |
| The window asked for its content's height on every frame | A third of the open cost | Once after each reading |
| Rows sorted twice for every redraw | | Once for each reading |
| A new menu bar image for any change of digit | 14 ms each | Only for a change worth seeing, or after 20 s |

## Rules that keep it there

- Listing processes runs while the panel is open, and once a minute for the history.
  The history's reading makes one system call a process where the panel's makes three.
- A closed panel receives no readings, so it draws nothing.
- Never start a program, or wait on a file, while drawing.
- Free space has a fast part, read each time, and a slow part (120 ms), asked for off to
  the side once a minute.

## The widgets

They read files the app already writes. Two need the app to look at processes for them,
Memory (once a minute, in the history's own pass) and Left behind (every half hour), and
the app does that only while a person has that widget on the desktop.
What each app costs is added up in the same pass: one path lookup a process.
The largest read, two full days, takes 50 ms of CPU. macOS allows a widget 40 to 70
redraws a day, and this one asks for one no sooner than every 15 minutes.
Check it with `ps -o etime,time,rss -p $(pgrep SysMonitorWidget)` twice, a minute
apart: TIME must not move.

## How to measure

```bash
python3 ../claude-mac-kit/tools/perf-check.py sys-monitor   # start here: cost, rhythm, past day, and the busy function
APP=~/Applications/sys-monitor.app/Contents/MacOS/sys-monitor
$APP --probe-cpu 22                    # the open panel, sitting still
$APP --probe-cpu 22 --still            # the same with nothing moving
$APP --probe-cpu 22 --look neon,peaks,columns   # the same with other looks
top -l 5 -s 4 -stats pid,cpu,mem -pid $(pgrep -f sys-monitor.app/Contents/MacOS)
footprint -p $(pgrep -f sys-monitor.app/Contents/MacOS)
```

On a busy Mac one run can differ from the next by two points. To compare versions, run the
old and the new at the same moment, twice.

For the closed state read `proc_pid_rusage` a second apart rather than one average: the
trace shows at once whether something runs between updates, which is how the network
subscription was found.
