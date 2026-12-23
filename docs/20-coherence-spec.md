---
reader: developer
---

# 1.4.0: who owns what, and what was built

Built as written, released as 1.4.0. The code for each part: [00-overview.md](00-overview.md).

Owner, 2026-12-22: "all I want is coherence between all the apps instead of fighting over
the same thing", and "I do not want to couple it too much with claude".

Two rules follow. Each fact has one owner, and the others ask it. Everything here works on
a Mac with no Claude, no zrecover and no Switchboard: the parts that need them are absent,
not broken.

## Who owns what

| Fact | Owner | sys-monitor |
|---|---|---|
| What a process is, costs and holds right now | sys-monitor | Shows it, answers `--who` |
| Which services should run, start and stop, a port's purpose | Switchboard, with `ports.sh` as the ledger | Never lists services. Says which port a process holds |
| When a process is slowed or stopped for the Mac's sake | zrecover | Shows and edits zrecover's own policy. Never stops one by a limit |
| Whether agents' jobs give way to the person | zrecover (`mine`) | A tab: the switch, when it ends, the hours ahead. Never slows anything itself |
| When an agent has the screen | s4s | Its turns on Mine's strip, read from its file. Hands nothing over |
| A notice about an app's total | sys-monitor alerts | zrecover's limits are per process, so an app of 50 helpers has no owner today |
| Service cleanup, hung tests | `reap-leaks.py` | Not touched |

## The parts

### 1. Projects, a third list

`Processes | Apps | Projects`. Key, first that applies: the repository of the working folder
(`ProcessNamer` already reads it), the terminal session it hangs under, its app. Any tool
counts. A coding agent is one more row inside its project, never the key.

- Row: project, how many processes, CPU, memory. Open it for the processes, largest first.
- Today's cost: the minute history gains an optional `p` list, project and CPU seconds,
  beside `who`. Optional, so the widget and old files still read.

### 2. Ports, as a fact about a process

- `proc_pidfdinfo` on the processes on screen, listening TCP only, open panel only.
- A chip on the row, `:3000`. `:3000` in the find box finds its holder.
- `--who :3000` answers for scripts and for Switchboard, which may show cost beside a service.
- No list of ports here. That is Switchboard's Services tab.

### 3. Diagnosis

One text, three ways out: a panel button, `--diagnose`, and `--diagnose --json`.

- Verdict and why, readings, the five busiest and five largest, projects, what is left
  behind, what is paused, what the safeguard did in the past day, the past hour's peaks,
  the app's own version and cost.
- Names only. Never an argument, a path under home beyond the project's name, or a prompt.
- Plain markdown that a person can paste in a bug report. It is not addressed to an agent.
- `--json` stays as it is (`19-phone-contract.md`); new keys only.

### 4. Safeguard

zrecover's face. Shown only when `zrecover` is found.

- **Panel tab, `Safeguard`.** In order: state (watching, paused until, not running); about to
  act, with the seconds left; near a limit, at 70% of the limit that applies; slowed now;
  done in the past day. A row opens to why, in words, and what would have prevented it.
- **Actions**, each a zrecover command: allow more for two hours, revoke, pause for an hour,
  resume.
- **Settings page, `Safeguard`.** Profile, the general limits, the rules, what is never
  stopped, grants. Edits run `zrecover config set` and `daemon restart`. Taking protection
  away asks first. Putting it back does not (Switchboard's rule for every switch).
- **For agents:** `--why <pid|name|:port>` answers "what happened to it": when, by whom, the
  limit it met, what else was busy, and the exact `zrecover allow` line that gives it room.
  Exit 0 found, 1 nothing known.
- Reads go through the CLI's `--json`, off the main thread, 4 s limit, open panel or open
  page only. The day chart's marks keep reading the log file (`ZrecoverLog.swift`).

### 5. A limit for one app

In the row's details: "Tell me above", with a figure. It is a notice, sent once, then quiet
for the time set in Alerts. It sits on the Alerts page. It never stops anything. When the
row is one process with a zrecover limit, that limit is shown beside it.

### 6. Pause and resume

SIGSTOP to the process and everything it started, SIGCONT back.

- Two clicks to pause, one to resume. Not offered for system processes, sys-monitor itself,
  or a terminal that holds this Mac's sessions.
- A paused row carries a pause mark and "Paused" in place of its CPU. While any is paused the
  verdict line says how many, with Resume all.
- What is paused is stored with start times. Quitting sys-monitor resumes them, and a start
  after a crash offers to.

### 7. Since yesterday

One line under the open day: this app or project against the same hours yesterday, only when
the difference is large (over 1 GB, or 20 minutes of CPU, or 5 GB of disk). Free disk joins
the minute history as an optional `free`. History began 2026-12-22 07:05, so until there is a
yesterday the line is absent.

### 8. Settings, General

Appearance and Size use the same icon controls as the sidebar foot.

Left out: "click a minute, see its list". It was not in the owner's go-ahead.

## Shapes read from zrecover (2026-12-22)

```
status --json  readings{pressure_name,swap_gb,load1,ncpu,load_ratio,ram_gb,paused,paused_until}
               daemon{state{last_tick,last_scan,freeze_since,warn_since,grants},alive,fresh}
               grants[] top_mem[] top_cpu[] {pid,mem_gb,cores,class,rule?,cmd,ident}
plan --json    {would: []}            empty when nothing is due
log N --json --kind kill,demote,...   [{ts (local, no zone),action,pid,mem_gb,cores?,cmd,reason,rule,burners[],ok}]
rules --json   {globals{},rules[{name,match,warn_proc_gb?,kill_proc_gb?,cpu_*?,pressure_first}],protected[],slow_only[]}
config show --json  {effective{},overrides{},path}
explain <pid|regex>, allow --pid N|--match S --gb G --for 2h, revoke ID, pause --for 1h, resume,
profile list|use, config set K V, daemon restart
```

`cmd` and `ident` carry whole command lines, prompts included. They pass through
`ProcessNaming` and are never shown, stored or printed. Class is `protected`, `slow-only`,
`killable`, or `rule` with the rule's name.

## Order

8, then 1 and 2 (both read processes), 4, 6, 5, 3 (it reports the rest), 7. One release,
1.4.0. Each part gets its checks in `SelfTest.swift`, a `--probe-panel` case and a look at the
real screen. Closed stays at 0.30% of a core and open near 10.5%.
