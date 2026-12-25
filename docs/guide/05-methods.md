---
reader: anyone who wants to know where a figure comes from
symbol: function
---
# Methods

## Rates

Every rate is a difference between two readings, divided by the time that really passed.
A late reading cannot invent a spike. After a gap, such as sleep, the first reading only
sets a new start.

## CPU

| Figure | From |
|---|---|
| Percent in use | Time each core spent working, from the kernel's counters |
| A process's percent | Its own CPU time. 100% is one whole core, so a row can pass 100% |
| Colour | Two things together: the CPU is past "Busy above", and work is waiting |

In the day's list, an app is also credited with what it started and saw end within the
minute, which macOS keeps for the parent. The live list shows each process's own time only,
as Activity Monitor does, so a script made of short commands looks smaller there.

Waiting work is the one-minute load average for each core. From 1 it is orange, from 2 it is
red. The average lags, so a hitch of a few seconds stays green.

## Memory

| Figure | From |
|---|---|
| Used | App, wired and compressed memory added up, as Activity Monitor does |
| Cached | Files kept in case they are needed. macOS gives this back when asked |
| A process's memory | Its footprint, the figure Activity Monitor shows |
| Colour | The kernel's own pressure level, or how fast memory is being brought back |

Percent used does not set the colour. Memory at 90% with nothing being moved is fine.
Memory at 70% that keeps coming back from compression or swap is not. Orange starts at
about 32 MB brought back each second, red at ten times that.

## Network and disk

Traffic is counted once, so a VPN is not added to the Wi-Fi that carries it. Traffic for each
process comes from the framework Activity Monitor uses. Graphs of traffic use a curved scale,
so a small transfer is still visible beside a large one.

## Storage

Free space is what Finder shows: empty space and what macOS would clear to make room. It
counts in thousands, as Finder does. Memory counts in 1024s, as Activity Monitor does.

## Power and heat

Temperatures, fans and the whole Mac's watts come from the controller that runs the fans.
In the background every second sensor of a large part is read each minute, and the others the
minute after. A day takes 184 KB and never more.

Watts come from the chip's own energy counters. The battery and the heat level come from
macOS. Power for one process is what the kernel charges it for.

## Names

A name comes from the program's path, its working folder, and the script it was given.
Only a script's file name, a project's folder or a session's label is ever kept. The rest of
a command line can hold passwords, so it is never shown or stored.

## History

One line a minute, on this Mac only, for 14 days. That is about half a megabyte a day. It
keeps the figures and the names of the busiest apps.

It also keeps whether a key was pressed or the pointer moved in the last five minutes: yes or
no, and never which key. The What happened widget leaves out what nobody was there for.

| It says | When |
|---|---|
| Slow | Every core taken and work waiting, for 3 minutes or more |
| Memory short | macOS says it is very short, or a gigabyte goes to swap within 5 minutes |
| Hot | macOS slows the Mac to cool it, or the fans pass 60%, for 3 minutes or more |
| Battery | It falls 10% or more within half an hour |
| Stopped, crashed, froze | The safeguard stopped it, or macOS wrote a report about it |
| Missing | One of your apps ran until the restart and has not been back |

Behind each is what did more than it does the rest of the day.

## What macOS does not say

- System processes belong to another user, so their figures come from macOS's own tools and
  are read less often.
- CPU speed for each group of cores is not shown. The reader for it is not yet checked.
- Power for each process depends on the chip. Where it is missing, it is left out.
