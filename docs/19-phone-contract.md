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
~/Applications/sys-monitor.app/Contents/MacOS/sys-monitor --sensors          # heat, fans, watts, cores, ports
~/Applications/sys-monitor.app/Contents/MacOS/sys-monitor --who 4312         # one process, one line
~/Applications/sys-monitor.app/Contents/MacOS/sys-monitor --who :3000        # what listens on a port
~/Applications/sys-monitor.app/Contents/MacOS/sys-monitor --why next-server  # what happened to it
~/Applications/sys-monitor.app/Contents/MacOS/sys-monitor --diagnose         # what is wrong now, as text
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
| `state` | `calm`, `busy`, `overloaded` or `waiting` (no reading). Uses "Busy above" from Settings (1.5) |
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
| `processes` | Up to 12, most CPU first: `pid`, `name`, `detail` or null, `cpu_cores`, `mem_gb`, `project` or null, `ports` it listens on (1.4) |
| `projects` | Up to 8, most memory first: `name`, `cpu_cores`, `mem_gb`, `processes` (1.4) |
| `history` | Null without `--hours` |

## History

| Key | Meaning |
|---|---|
| `hours`, `minutes_recorded` | Asked for, and how much of it was recorded |
| `cpu_avg_pct` | Null when nothing was recorded |
| `minutes_hot` | Minutes in which the Mac was slowed by heat |
| `longest_busy` | `from`, `to`, `who`; null when no queue lasted five minutes |
| `apps` | Up to 8: `name`, `cpu_minutes`, `mem_peak_gb`. From 1.15 the minutes take in short processes the app started |
| `projects` | The same as `apps`, by project. Recorded from 1.4 on |
| `points` | Up to 288, oldest first: `t`, `cpu_pct`, `mem_pct`. A long stretch is thinned by keeping the busiest minute of each group, so spikes survive |

Leave a gap in a chart where two points are more than ten minutes apart. The Mac
was off or the app was not running, and a line across it would be made up.

Size: about 2 KB now, about 14 KB with 24 hours. Time: about 1 s, and 3 to 4 s on
a Mac with five times more work than cores.

## The sensors

`--sensors` prints what the Sensors tab draws from, one JSON object on one line. It reads no
processes. `--hours N`, up to 24, adds the background record. Exit 1 on a Mac with no
sensors to read.

| Key | Meaning |
|---|---|
| `version`, `at`, `chip`, `is_laptop` | `version` is 1 and follows the rules above |
| `parts` | `id`, `name`, `c` (average), `max_c`, `sensors` (how many), `warmth` 0 to 1 on that part's own scale: a battery at 45 is as far gone as a chip at 100. Ids: `cpu`, `gpu`, `fabric`, `power`, `board`, `charger`, `ssd`, `wifi`, `battery`, `display`, `airLeft`, `airRight`, `shell`; only those this Mac has |
| `display_c` | 15 figures, three rows of five, the row by the hinge first. Null where there are not 15 |
| `fans` | `rpm`, `max_rpm`; left, then right on a laptop with two |
| `draw_w`, `charger_w` | The whole Mac, and what comes in |
| `cores` | `kind` ("Super", "Performance", or null when this Mac does not say), `pct` over a fifth of a second |
| `gpu_pct`, `memory`, `battery` | `memory`: `apps_gb`, `system_gb`, `compressed_gb`, `total_gb`. `battery`: `pct`, `volts`, `amps` (below 0 while it empties), `cycles`, `health_pct`; null without one |
| `ports` | `id`, `name`, `connected`, `carries` ("Thunderbolt", "DisplayPort", "USB 3", "USB 2") |
| `wifi`, `bluetooth_devices`, `screens` | `on`, `signal_dbm`, `rate_mbps`, `band`; never the network's name. Bluetooth is a count of keyboards, mice and pads |
| `lid_deg`, `room_lux`, `screen_nits` | How far the lid is open (0 is shut), the light that falls on it, and how bright the Mac's own screen is. Null on a Mac that cannot say (1.13) |
| `points` | Null without `--hours`. Oldest first: `t`, `every_s` (60, or 300 on a low battery), `starts` (nothing before it belongs to it), `c` by part id, `fans_rpm`, `draw_w`, `charger_w`, `cores_fast`, `cores_other`, `gpu_pct` |

Join two points only when they are no further apart than 1.25 times the larger `every_s`
and the later one does not have `starts`.

## What happened to a process

`--why <pid|name|:port>` looks back seven days. Exit 0 when anything is known, 1 when
nothing is. Add `--json` for this shape:

| Key | Meaning |
|---|---|
| `found`, `asked` | |
| `running` | What fits and runs now, a line each |
| `events` | Up to 8, newest first, from zrecover's log: `at`, `name`, `detail`, `pid`, `what` (`stopped`, `slowed`, `warned`, `stopping soon`), `why`, `limit_rule`, `mem_gb`, `worked`, `busiest_then`, `next_time` (the `zrecover allow` command, or null) |
| `crashes` | Up to 8: `name`, `at`. From the names of the reports in `~/Library/Logs/DiagnosticReports` |
| `safeguard_installed` | False on a Mac without zrecover; `events` is then empty |

A port answers only with what holds it now. Which project a port was meant for is the port
ledger's to say.

## Diagnosis

`--diagnose` prints Markdown; `--diagnose --json` prints the first table above with an hour
of history, plus `largest`, `left_behind`, `paused`, `safeguard.past_day`, `mac` and
`app_version`. It takes 2 to 4 s.
