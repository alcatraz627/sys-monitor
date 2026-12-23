---
reader: anyone using the app, and agents whose process was stopped
symbol: shield.lefthalf.filled
---
# Safeguard

The safeguard is zrecover, a separate tool that slows or stops a runaway process before the
Mac freezes. sys-monitor shows what it does and passes your choices to it. On a Mac without
zrecover, the tab and the Settings page are not there.

## Who does what

| | sys-monitor | zrecover |
|---|---|---|
| Watches | Everything, to show it | Memory, CPU and freezes, to act on them |
| Acts by itself | Never | Yes, by its policy |
| Limits | Notify you | Slow or stop a process |

## The shield tab

| Part | What is in it |
|---|---|
| State | Watching, paused, or not running |
| About to stop | What it will stop, with the seconds left. The shield turns red |
| Near a limit | Processes past 70% of the limit that applies to them |
| Slowed | What it is holding back now |
| Past day | What it did, and why |

Open a row for the reason in words, and for what would have kept the process running.

## Mine

The Mine tab is zrecover's too. While it is on, heavy jobs that coding agents started run at
a low priority, so the Mac stays quick for you. Nothing is paused or stopped, and nothing
you started yourself is slowed.

| | |
|---|---|
| On, Off | Starts it and ends it. The tab keeps its colour while it is on |
| Until | When it ends by itself. Click it to type a time or to jump by 5 minutes up to 6 hours |
| No end | Lasts until you press Off |
| The strip | The hours ahead. Drag the end of the coloured part to move it |
| Orange on the strip | When an agent has the screen, or has booked it |
| A game's name | zrecover turned it on because that game is running |

You can change the time while it is on. A time you chose is forgotten once you press Off and
close the panel.

An agent you are waiting for is slower too while it is on. The tab is not there when
zrecover is older and has no `mine` command.

## Give something more room

Open its row and choose to allow more for two hours. The limit comes back by itself.

For good, change the limits in Settings > Safeguard. They apply when you press Apply.
Anything that takes protection away asks first.

## When your server was stopped

```bash
sys-monitor --why next-server
```

It takes a name, a process number or a port, and looks back seven days. It says when it was
stopped, by which limit, what else was busy, and the command that gives it more room next
time. It also finds crashes. Commands has the full path of the program.
