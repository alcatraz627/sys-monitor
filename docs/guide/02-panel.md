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
| The foot | The load on the Mac, how long it has been on, and what sys-monitor itself costs | Settings, your Mac in 3D, a copy of what is wrong, Activity Monitor, or quitting |
| The tabs | Processes, Apps, Projects and Safeguard are lists. Mine and Sensors have parts of their own below | A row's details and actions |

A part with nothing to say is not shown.

## Point at things

Every graph shares one pointer. Rest on a spike in one, and the others show their reading
at the same moment. The line at the foot of the panel says what is under the pointer.

## Sensors

Your Mac in 3D, with its case turned to glass. What a part is gives it its hue. Heat colours,
from blue for cool to red for hot, are only on what has a sensor. Each part has its own scale:
a battery is hot at 45 degrees and a chip at 100, so the same colour means the same worry.

The sections above keep a state of their own here: they start folded, and what you open over
Sensors does not open on the other tabs.

| In the drawing | What it shows |
|---|---|
| Blocks on the left half of the chip | Its cores. Each stands as tall as it is busy: gold for the fast ones, orange for the rest |
| Blocks on the right half | The graphics cores. macOS gives one figure for all of them, so they rise together |
| Rows of beads | The sensors, one bead each. The tall one is the hottest, a grey one is asleep |
| Striped chips at the sides | Memory: blue for the system, teal for apps, violet for what is squeezed |
| Two chips under the fans | Storage, lit as far as the disk is full |
| The screen | Fifteen sensors blended into one map, with a line at each step of heat |
| The lid | As far open as yours, and it moves with it. The bar at the hinge has the angle |
| The eye beside the camera | The light in the room: it glows more the lighter it is |
| Battery | Six cells with a gold gauge for the charge, red when little is left |
| Fans | They turn while the real ones do. The bright ring is full at full speed |
| Plugs and cables | What is connected now, with a coloured wire for each thing it carries |
| Rings at the hinge | Wi-Fi, stronger with a better signal |
| Beats along a wire | Power, disk or Wi-Fi traffic, measured now. A wire that is only lit has no reading |

| Do this | To |
|---|---|
| Drag | Turn the Mac. With ⇧, slide it |
| Scroll or pinch | Go closer or back out. Names come first, then figures, then each sensor's own |
| Point at a part | Open its card |
| Press a part | Stay with it. Esc or a press beside the Mac lets go |
| Press twice beside the Mac, or 0 | See the whole Mac again |
| , and . | Step back and forward in time, and stay there. Esc is now again |
| Point at a graph | See the whole Mac as it was at that moment |
| Press the first graph | Hold that moment while new readings come in. Press again, press the time, or Esc for now |
| Press a band or a lane in a graph | Pick the part it is about |
| The graph key, right of 24 h | Swap the Mac for every part's temperature and all the graphs. The laptop key brings it back |
| 10 min or 24 h | Look back at this visit, or at the day |

The day is read once a minute while the Mac is awake and unlocked, also with the panel closed.
It stops in Low Power Mode and at 10% charge, and slows down below 20%. The last graph shows
what that reading costs. It keeps a figure for each part, not for each sensor.

The layout is an illustration, and the chip is drawn larger than it is. The Mac does not say
which sensor sits where, so they stand in the order it lists them.

The same Mac, larger, is in Settings > This Mac.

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
| What happened | What felt wrong today, when, and what was behind it? Slow, memory short, hot, battery, stopped, crashed, froze, missing | The day at that minute |
| The past day | How hard did this Mac work, and for what? | The day |
| The week | Which hours are the busiest? A red square with a dot had work waiting | The day |
| Memory | Is it tight, and who holds it? | Memory, or the process of a row |
| Storage | How long until the disk is full, at the pace of the last two weeks? | Storage |
| This Mac | How warm is it, and what does it draw? Your Mac in 3D, drawn again every 15 minutes | Sensors |
| Your apps | What do my own apps and their widgets cost? | Settings > Speed |
| Left behind | What is still running that nobody needs? | The list. Quitting is done there |

macOS decides when a widget redraws, a few times an hour, so the panel is always the fresher
of the two. The round arrow on Memory, This Mac and Left behind asks for a fresh reading.
