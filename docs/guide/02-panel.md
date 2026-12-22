---
reader: anyone using the app
symbol: rectangle.split.1x2
---
# Panel

## From top to bottom

| Part | What it tells you | Click it for |
|---|---|---|
| Top line | The word for right now, and the past day as a strip | A chart of 6 hours, 24 hours or 7 days, with the apps that used the most |
| CPU | How much is in use, and by which apps | A map of every core over time |
| MEM | Memory in use, and by which apps | Its five pools, swap and pressure |
| NET, DISK | Traffic in and out | The processes behind it |
| STORAGE | Room left on the startup disk | Your largest folders |
| Power | What the chip draws, and the battery | |
| Left behind | Tools a closed session left running | Which ones, and what they hold |
| The list | Processes, apps or projects | A row's details and actions |

A part with nothing to say is not shown.

## Point at things

Every graph shares one pointer. Rest on a spike in one, and the others show their reading
at the same moment. The line at the foot of the panel says what is under the pointer.

## The day

Point at a minute to see its figures and who was on top. A dot marks a minute when zrecover
stopped something. A gap is a time when the Mac was off or the app was not running.

Under the open day, one line says what is different from the same hours yesterday. It
appears only when the difference is large: 1 GB of memory, 20 minutes of CPU, or 5 GB of disk.

## Keys

<!-- live: keys -->

⌘ keys work while you type. The key that opens the panel can be changed in Settings >
Keyboard.

## Desktop widget

Right-click the desktop, choose Edit Widgets, and search for sys-monitor. It shows the past
day in three sizes. macOS decides when it redraws, a few times an hour, so the panel is
always the fresher of the two. It needs macOS 14.
