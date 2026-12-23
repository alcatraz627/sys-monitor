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
| Mine | Whether agents' heavy jobs are giving way to you, and for how long | Off, 1 hour, or on until you turn it off |
| The list | Processes, apps or projects | A row's details and actions |

A part with nothing to say is not shown.

## Point at things

Every graph shares one pointer. Rest on a spike in one, and the others show their reading
at the same moment. The line at the foot of the panel says what is under the pointer.

## Its height

Drag the foot of the panel, on the edge or just below it. The edge lights up where a drag
would start. The list scrolls in the height you give it. Double-click the edge to have the
whole list back.

## The day

Point at a minute to see its figures and who was on top. A dot marks a minute when zrecover
stopped something. A gap is a time when the Mac was off or the app was not running.

Under the open day, one line says what is different from the same hours yesterday. It
appears only when the difference is large: 1 GB of memory, 20 minutes of CPU, or 5 GB of disk.

## Keys

<!-- live: keys -->

⌘ keys work while you type. The key that opens the panel can be changed in Settings >
Keyboard.

## Desktop widgets

Right-click the desktop, choose Edit Widgets, and search for sys-monitor. They need macOS 14.

| Widget | The question it answers | A click opens |
|---|---|---|
| The past day | How hard did this Mac work, and for what? | The day |
| The week | Which hours are the busiest? A red square with a dot had work waiting | The day |
| Memory | Is it tight, and who holds it? | Memory, or the process of a row |
| Storage | How long until the disk is full, at the pace of the last two weeks? | Storage |
| Your apps | What do my own apps and their widgets cost? | Settings > Speed |
| Left behind | What is still running that nobody needs? | The list. Quitting is done there |

macOS decides when a widget redraws, a few times an hour, so the panel is always the fresher
of the two. The round arrow on Memory and Left behind asks for a fresh reading.
