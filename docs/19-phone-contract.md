---
reader: developer
---

# The JSON other tools read

`sys-monitor --json` prints one JSON object on one line and exits. Nothing is
polled while nobody asks. The csync agent serves it to the phone; any other tool
may call it the same way.

```bash
~/Applications/sys-monitor.app/Contents/MacOS/sys-monitor --json             # now
~/Applications/sys-monitor.app/Contents/MacOS/sys-monitor --json --hours 24  # now, plus history
~/Applications/sys-monitor.app/Contents/MacOS/sys-monitor --who 4312         # one process, one line
```

The app does not have to be running for the first figure set. History exists only
for the minutes in which it was.

## Rules

- `version` is 1. A key may be added without changing it. Removing a key, or
  changing what one means, raises it.
- Every key is always present. A figure that could not be read is `null`, never 0.
- Units are in the key: `_pct`, `_gb`, `_mbps` (megabits), `_mb_s` (megabytes),
  `_cores` (1 is one whole core), `_s`. Times are seconds since 1970.
- Memory is in GB of 1,024³ bytes, as Activity Monitor shows it. Storage is in GB
  of 1000³, as Finder shows it.
- On failure: exit code 1, nothing on stdout, one sentence on stderr.
- No command-line arguments and no full paths appear, because arguments can hold
  passwords. Names are app, script and project names.

## Now

| Key | Meaning |
|---|---|
| `at` | When it was read |
| `state` | `calm`, `busy`, `overloaded` or `waiting` (no reading) |
| `state_text`, `state_who` | The headline the panel shows ("Short on memory"), and the app behind it or null |
| `cpu_pct`, `cpu_cores` | Share of the whole CPU in use, over half a second; number of cores |
| `cpu_waiting_per_core` | Work running or waiting, per core, averaged over a minute. Over 1 means a queue |
| `mem_used_gb`, `mem_total_gb`, `swap_used_gb` | |
| `mem_pressure` | `normal`, `warn`, `critical`, from the kernel |
| `net_down_mbps`, `net_up_mbps` | VPN traffic is counted once |
| `disk_read_mb_s`, `disk_write_mb_s` | |
| `storage_free_gb`, `storage_total_gb` | Free counts what macOS would clear to make room |
| `heat` | How far macOS is slowing the Mac to cool it, in a word |
| `battery_pct`, `battery_charging`, `battery_plugged_in`, `battery_minutes_left` | Null on a Mac with no battery. Minutes are null while macOS is working it out |
| `uptime_s` | |
| `apps` | Up to 8, most CPU first: `name`, `cpu_cores`, `mem_gb`, `processes` |
| `processes` | Up to 12, most CPU first: `pid`, `name`, `detail` or null, `cpu_cores`, `mem_gb` |
| `history` | Null without `--hours` |

## History

| Key | Meaning |
|---|---|
| `hours`, `minutes_recorded` | Asked for, and how much of it was recorded |
| `cpu_avg_pct` | Null when nothing was recorded |
| `minutes_hot` | Minutes in which the Mac was slowed by heat |
| `longest_busy` | `from`, `to`, `who`; null when no queue lasted five minutes |
| `apps` | Up to 8: `name`, `cpu_minutes`, `mem_peak_gb` |
| `points` | Up to 288, oldest first: `t`, `cpu_pct`, `mem_pct`. A long stretch is thinned by keeping the busiest minute of each group, so spikes survive |

Leave a gap in a chart where two points are more than ten minutes apart. The Mac
was off or the app was not running, and a line across it would be made up.

Size: about 2 KB now, about 14 KB with 24 hours. Time: about 1 s, and 3 to 4 s on
a Mac with five times more work than cores.
