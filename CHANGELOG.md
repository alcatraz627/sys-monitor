# Changelog

Newest first. The version is in `VERSION`. `RELEASING.md` has the release steps.

## 1.17.0 (2026-12-25)

### Changed
- **Every desktop widget says whose it is**: the app's icon in the top right corner, two waves in its colour behind
  it, and its name in the last line. All seven of your Mac apps with widgets do it the same way, each with its own touch.
- The Past day and Memory widgets have their first line across the whole width in the medium size.
- A long first line takes two lines before it is cut.

## 1.16.0 (2026-12-25)

### New
- **What happened, a desktop widget.** What felt wrong in the past day, when, and what was behind it: the Mac slow,
  memory short, loud fans or slowed to cool, the battery falling fast, a program stopped, crashed or frozen, and one
  of your apps not back after a restart. With nothing to tell, it says so. Small and medium.
  - Only what a person there would have noticed. A night of agents working is not on it.
  - It names what did more than usual, not what is always the busiest.
  - A click opens the day at that minute.
- The minute history also keeps whether anybody was at the Mac, the fans, and macOS's own warning about memory.

## 1.15.0 (2026-12-25)

### New
- **Starts per second** in the day's readout, from 50 up. Thousands of short commands can keep a Mac busy with
  nothing in the list to show for it.

### Fixed
- **The day credits work done in processes that came and went to the app that started them.** An agent or a script
  running many short commands used to show a small part of what it really used.
- After a restart, macOS could start a copy from a build folder, which has no widgets. That copy now opens the
  installed one and leaves.
- A panel stays open while a question it asked is on screen, and Settings page names stay whole at large text sizes.

## 1.14.1 (2026-12-24)

### New
- **This Mac at the panel's foot** opens the 3D Mac in Settings.

### Changed
- The panel's foot is calmer: load, uptime and what sys-monitor itself costs share one line, and the buttons
  under it are plain icons. Each comes alive under the pointer in its own way, and stays still with Reduce motion on.

## 1.14.0 (2026-12-24)

### New
- **Settings > This Mac.** The 3D Mac with more room, its cards and its graphs. Turning it leaves the panel's
  where it was.
- **A desktop widget of your Mac in 3D**, small, medium and large. macOS lets a widget show a picture and not a
  moving one, so the app draws a new one every 15 minutes, only while the widget is on your desktop. A click opens Sensors.

## 1.13.0 (2026-12-24)

### New
- **The lid in the 3D Mac is where yours is.** Open or close the real one and the drawn one goes with it. Point at
  the hinge for its angle. Shut, with the Mac on another screen, the inside still shows through it.
- **Room light.** The eye beside the camera glows with the light that falls on it. Its card has the figure, and how
  bright the screen is.
- `--sensors` has `lid_deg`, `room_lux` and `screen_nits`.

### Changed
- Looking back in time, the lid stands as it did then, for the ten minutes read while Sensors was open.

### Fixed
- Choosing another look for the cores in Settings no longer makes the open panel jump.

## 1.12.0 (2026-12-24)

### New
- **The Mac in Sensors is drawn again, in finer detail.** Etched cores, swept fan blades, contacts in the
  ports, collars on the cables, and the hottest spot of the display marked. It costs what the last one did.
- **A page of graphs alone.** The key at the end of the line under the Mac swaps it for every part's
  temperature and all the graphs.
- **Hold a moment.** Press the first graph and the Mac stays as it was then, while new readings come in. Esc, or
  a press on the time, is now again.

### Changed
- Going close to the chip leaves room for its card, and names come up a few at a time.
- The battery shows its charge as one narrow gauge.
- Power beats along the charger's wire only when watts were measured, and brighter with more of them.

### Fixed
- The memory card counts like the Memory section above it. It said 47 GB where the section said 44.1.
- A reading that was missed leaves a gap in the graphs. When the split of the watts is not known, the total stays.
- Zooming all the way out no longer moves the zoom keys from under the pointer.

## 1.11.1 (2026-12-24)

### Changed
- Sensors remembers its own open sections and starts with none, so the Mac and its graphs have room. What you
  keep open on the other tabs stays as it was.

## 1.11.0 (2026-12-24)

### New
- **Sensors is your Mac in 3D**, seen through its case. Drag to turn it, scroll or pinch to go close. Every
  core stands as tall as it is busy, every sensor has a bead in its own heat colour, and the display is a
  map of its fifteen sensors.
- **Plugs, cables and radios.** What is in each port, what it carries, the charger's volts and amps, the
  Wi-Fi signal and the keyboards and mice on Bluetooth. macOS asks no permission for any of it.
- **A card for every part**, opened by pointing at it. Names and figures come up on the Mac as you go closer.
- **A day of sensors.** One small reading a minute with the panel closed, so the graphs are never empty. It
  stops when the Mac is locked, asleep or low on charge.
- **Graphs of the whole picture:** heat part by part, cores at work, where the watts go, how many sensors are
  warm, and what the background reading costs. Point at any of them to see the Mac as it was then,
  or step through time with the comma and full stop keys.

- `--sensors` prints all of it as data for other tools, with `--hours 24` for the day.

### Changed
- A press in Sensors picks a part and no longer zooms.

## 1.10.3 (2026-12-24)

### Fixed
- Sensors goes on reading when you change the text size with the panel open. It stood still until the panel
  was opened again.
- Sensors says that a figure is an average and of how many, names the left and the right fan, and marks a
  stretch of the graph when nothing was read.
- Looking back in time, the drawing says how long ago it was.
- A fan that is off is drawn on its full scale, with when it last ran if that was seen.
- Pointing at the memory beside the chip says how much is in use.

## 1.10.2 (2026-12-24)

### Fixed
- The tabs stay still every time the panel opens. In 1.10.1 Storage still came in late on a second opening.

## 1.10.1 (2026-12-24)

### Fixed
- The tabs stay where they are while the panel opens. Networks, Storage and Left behind came in a moment
  late and pushed them down, so a quick press landed on the wrong row.
- Mine says Reading, not None, until it knows what agents run.

## 1.10.0 (2026-12-24)

### Added
- Settings > Alerts says when macOS shows no banners for the app, with a button to its settings.

### Changed
- One notice for a busy stretch, however long. It used to come again every few minutes while the Mac
  stayed busy. The next needs a calm of 5 minutes or more, set in Settings > Alerts.
- Mine lists what agents run now and how many cores each takes, with a tortoise on the ones slowed.
- Left behind: a job you hide can be brought back at once with Undo, or one by one in Settings > General.
- A press on a name under CPU or MEM opens Apps when the tab has no list to sort.
- Settings > Keyboard has the keys of the Sensors tab.
- Mine: a jump counts from the exact time, and from what is typed in the box. The rows say Later and Sooner.

### Fixed
- Safeguard says Not stopped or Not slowed when that is what happened, and offers more room only when it is more.
- Mine shows Starting and Stopping, and goes back to what is so when zrecover refuses. One missed answer no
  longer hides the tab.
- The word at the top is not Calm when macOS gave no answer about memory.
- Sensors says how old its picture is until the first new reading is in.
- "For at least 10 s" is 10 seconds. It could be 8.
- Asking an app to quit says so. It said terminated while the app could still be running.
- Figures that were hard to read: limits in Safeguard, the hours in Mine, the scale of the graphs, and the
  list while it is read again.
- The day says CPU time over its totals, and names the busiest app in full.
- `--help` lists the commands, and an unknown one says so. Both used to start the app.
- What your apps cost counts only the installed copy. Builds being tried carried the same name, and their
  memory and CPU were added to the app.
- On a short screen the panel never outgrows it, whatever the text size.

## 1.9.0 (2026-12-23)

### Added
- **Mine**, a tab: agents' heavy jobs give way to you. One button turns it on and off, another sets when
  it ends, by typing a time or in jumps of 5 minutes to 6 hours. A strip shows the hours ahead, with the
  times agents have booked the screen. It needs a zrecover that has `mine`.
- **Sensors**, a tab: the open Mac with about 250 of its own sensors, each in the colour of its warmth,
  and the fans, watts, charge, memory and storage. Press a part to go close and follow one sensor.
  Point at the graph to see the whole Mac as it was then. Nothing is read while the tab is out of sight.

### Fixed
- The guide in Settings describes the panel's edge, the five sizes and the search keys.
- A process is never named by the code it was started with, or by what a script was given.
- Quit ends only what the process started, and one that ignores it can be ended with a second try.
- Pausing a command that runs in the background leaves its terminal working.
- A night asleep no longer counts as one long minute in the day view.
- Large apps that sit idle are in the history, so their peaks and suggested limits are right.
- History older than two weeks goes without a restart, and a full disk costs at most one minute.
- The heat rows say the right moment from the first second.
- A reading you switch off leaves the notched display as well.
- The key opens the panel straight after a click elsewhere.
- Your apps: the total no longer counts apps that took turns as if they ran together, and a new
  build of an app is measured under its own name.
- The storage forecast starts from the room there is now.
- A limit you change while others are being applied is kept, and Settings no longer opens on an
  empty page after zrecover is removed.
- Widgets: a click opens its place even when it has to start the app first. They say when sys-monitor
  is not running. Memory keeps its list with the history off, Storage only shows the last list, and
  the week opens on seven days.

### Changed
- A notice names the app, such as "CPU: node", and a click opens the panel on it.
- The Safeguard list can start zrecover when it is not running, and says what failed in two words.

## 1.8.0 (2026-12-23)

### Fixed
- The panel's height can be dragged whatever it shows. With many rows or large text it was stuck
  at the height of the whole list. Now the list scrolls in the height you give it, up to the screen.
- A press on the very edge of the panel did nothing. It counts there now, a little below it and on
  the grip.

### Changed
- Five sizes in place of three, one more at each end. The three you know are as they were.
- Settings search takes the arrow keys, and finds words in any order.
- About shows what sys-monitor itself cost over the past day, hour by hour.
- The panel's border glows softly under the pointer, and its foot lights up where a press would drag.
- A double click on that edge makes the panel as tall as its list again.

## 1.7.3 (2026-12-23)

### Fixed
- Closed, the app could use 7 to 14% of a core instead of 0.3%. It happened when the panel was
  closed before its first reading arrived: the waiting rows went on pulsing out of sight.
- With many rows and sections open on one screen, an empty stretch sat between the sections
  and the list. The list has that room now, and the sections scroll only when they must.

## 1.7.2 (2026-12-23)

### Fixed
- A click in Settings closes the panel too. Before, only a click in another app did.

## 1.7.1 (2026-12-23)

### Fixed
- The Left behind widget said "Nothing left behind" whatever was running. It now lists what
  the panel lists.
- A click on a widget opens the panel on the screen the widget is on. With two screens it
  opened on whichever was in use.
- With several sections open the panel could be taller than a laptop's screen, cut at both
  ends. The sections scroll there now, and the list, the hints and the buttons stay in place.
- "What your apps cost" is only your own apps. Claude Code and other companies' apps that sit
  in your home folder were counted too.
- The first second after opening could show thousands of watts.
- Settings opens with no ring round its first control.

## 1.7.0 (2026-12-23)

### Added

- Five more desktop widgets: The week, Memory, Storage, Your apps and Left behind. A click
  on one opens the panel at that place, and a row opens its process.
- Settings > Speed says what each of your own apps costs over the past day, its widget
  counted in, and marks a heavy one. Your other apps read the same figures from here.
- The large widgets, Memory, Storage and Left behind say what sys-monitor itself costs.

### Fixed

- The widget no longer goes blank after an update.

## 1.6.3 (2026-12-22)

### Fixed

- Arrow keys and Return wait for the rows that match what was typed, so a fast search
  opens the right one.
- After the panel is closed with a search in it, typing and Delete work in the search
  as soon as it is opened again.
- Letters typed on the Safeguard list no longer fill a search that is out of sight,
  and one Esc closes the panel there.
- With two displays, a click on the icon of either closes an open panel for good.
- A right click on the icon closes the panel before it shows the menu.
- A command's time limit covers its end too, not only its output.
- Settings finds three Safeguard limits it had missed.

## 1.6.2 (2026-12-22)

### Fixed

- A click on the menu bar icon closes an open panel, on systems where it closed and opened again.
- The first click after the panel opens counts, on a plain row too.
- A system command that hangs no longer holds up the readings.
- In a search, the first Esc clears it and the second leaves it, as in the other apps.

## 1.6.1 (2026-12-22)

### Fixed

- Esc leaves the search first, and closes the panel only when no search is open.
- Find takes every letter from the first, even on a busy Mac, and Return opens the row that is lit.
- Rows hold their order while the arrow keys are in use, as they do under the pointer.
- The sections below NET no longer jump when a VPN falls quiet.
- A row opened near the bottom of the list scrolls into view.
- Project names are cut less often, and a long line in an open row wraps.
- Apps and projects keep a steadier order when sorted by CPU.
- Esc clears the search in Settings.

## 1.6.0 (2026-12-22)

### Changed

- The menu bar warns in orange, as the panel does. It was yellow.
- Sizes are written one way: "6.55 GB", or "7.4 of 8 GB" for a part of a whole.
- Find opens from the magnifying glass beside the lists, or with ⌘F, so the list has a row more.
- A long process name leaves room for the project it belongs to.
- The load line and the count of rows are easier to read.

### Fixed

- The words after a name move with their row when another row opens.
- An opening row stays inside its card, and a long program name keeps to one line.
- Icon buttons answer the pointer, and say what they do in Settings too.

## 1.5.1 (2026-12-22)

### Changed

- One kind of tab everywhere, at one height, with an icon and a name. Safeguard has its name too.
- Every setting and every section of the panel has an icon.
- The find box has its own line and says what it takes.
- Power is in plain text. Orange is for trouble.

### Fixed

- Settings pages, Docs tabs and the Safeguard list fade in. They used to jump.
- The words after a name are cut where they can still be read, or left out. They could be cut to one letter.
- Icon buttons are one size, and the cards in About are one height.

## 1.5.0 (2026-12-22)

### Added

- Looks. Graphs, bars and cores can each be drawn several ways. Choose by picture in
  Settings > Panel.
- A glow at the top of the panel while the Mac is busy. Off until you switch it on.
- Docs in Settings, as tabs: using it, how each figure is measured, the safeguard,
  commands, visuals and help. Search finds words in them.
- Keys: ⌘K finds, ⌘/ lists the keys, ⌘[ and ⌘] change the list, ⌘+ ⌘− and ⌘0 change the size.

### Changed

- ⌘G goes to the next match. It used to change the list.
- A search selects its best match, marks what matched and puts an exact name first.
- The battery turns orange at 20% and red at 10%, the same in the menu bar and the panel.
- Pausing the safeguard asks first in Settings too.

### Fixed

- A limit changed in Settings > Safeguard shows in the panel at once.
- "Limits and rules" opens the Safeguard page.
- An alert no longer comes sooner while the panel is open.
- The notice count in Settings > Alerts leaves out a busy CPU with nothing waiting.
- `--json` uses "Busy above" from Settings.
- The widget and the panel use one rule for busy and overloaded.
- Choosing another sort or list works with the pointer on the rows.
- A pinned panel that is covered stops drawing.

## 1.4.1 (2026-12-22)

### Fixed
- For a program inside an app, the safeguard's suggested command could carry the first
  words of that program's arguments. Only the program's name is kept now.

## 1.4.0 (2026-12-22)

### Added
- Projects: the list adds up everything that runs in a repository, whatever tool started
  it, and opens to show what is in it. The day view follows, so a project's day has a cost.
- Ports: a process that listens on one carries it, `:3000` in the find box finds it, and
  `--who :3000` names it.
- Safeguard, on a Mac that runs zrecover: a list of what is closest to a limit, what is
  slowed, what is about to be stopped and what was, each with why. Give something more
  room, or pause the safeguard, from there. Settings has its limits, rules and lists.
- `--why <pid, name or port>` says what happened to a process: stopped and by which limit,
  crashed, or still running, and the command that gives it room next time.
- Diagnosis: the copy button now copies what is wrong and what is behind it, as text for a
  bug report, a colleague or an agent. `--diagnose` prints the same.
- Pause a process, with everything it started, and resume it. What is paused is said at
  the top of the panel, and quitting sys-monitor resumes it.
- A notice when an app or a project passes a memory limit you set, from its row or in
  Settings > Alerts.
- The day view says how today differs from the same hours yesterday, when it does.

### Changed
- Appearance and size use the same controls in Settings > General as at the foot of the
  sidebar.
- A second checkout of a repository counts towards that repository.

### Fixed
- A server kept loaded on purpose by a guard is no longer listed as left behind.

## 1.3.1 (2026-12-22)

### Fixed
- The bars of the live icon in Settings stand on one line. Shorter ones hung below it.

## 1.3.0 (2026-12-22)

### Added
- Left behind: processes from sessions that have closed, with the memory they hold. One is
  listed only when it is a developer's tool, has no terminal, is not a job macOS looks
  after, serves nothing that still runs, is half an hour old and is idle. Nothing quits
  without two clicks, and one you want can be kept off the list.
- Point at any graph and the others mark the same moment, each with its value.
- Every bar answers the pointer: which core and what kind, what each part of memory is,
  how full the disk is, and who was busy at any point of the day strip.
- Size: small, medium or large, for the panel and Settings.
- Settings > About: what's new, links, where files are kept, what the app itself uses, and
  a check for updates that asks GitHub only when pressed.
- Settings shows what you are changing above the controls, for the menu bar, the panel,
  alerts and speed. The alerts one counts the notices your limits would have sent.

### Changed
- The tabs over the list carry their metric's colour and its level now.
- The card at the top of Settings is the app icon drawn from this Mac's own readings.
- Size and appearance sit at the foot of the Settings sidebar.
- On the desktop widget, overloaded hours carry a dot, because macOS greys widgets while
  another window is in use.

### Fixed
- Quitting while Storage measures folders stops the measurement too. It used to stay
  behind, waiting on a permission question nobody would answer.
- NET and DISK say "measuring" or "not available" when the apps behind them cannot be
  read yet, instead of "no traffic".
- The memory bar is drawn against the memory fitted, so what no band covers is a gap.

## 1.2.1 (2026-12-22)

### Fixed
- CPU no longer reads 0% for a moment on a busy Mac. macOS answers from a copy of its
  counters up to a second old, and two readings of one copy looked like no work.
- Memory no longer turns orange under ordinary heavy work. The warning starts where
  bringing memory back out of compression costs time you could notice.

## 1.2.0 (2026-12-22)

### Added
- One word at the top of the panel for how the Mac is, with the app behind it and the
  past day as a strip. It opens into a chart of 6 hours, 24 hours or 7 days. Point at it
  to see who was using the CPU in that minute.
- History: one line a minute, kept 14 days on this Mac. Settings > History turns it off
  or clears it.
- Processes in plain words: the script, project and job behind `node` or `python`, what
  macOS services do, and coding agents by session name.
- An Apps view that adds up everything belonging to one app.
- The desktop widget shows the past day and who used it, in three sizes.
- Keys for the panel, listed in Settings > Keyboard. The key that opens it can be
  changed, and Settings says so when another app holds it.
- Light, dark or system appearance.
- `--json`, `--who` and `--names`, for other tools.
- A mark on the day chart where zrecover stopped something, on a Mac that has it.

### Changed
- Settings is rebuilt: a live preview of the menu bar item, limits set against the
  current reading, and pages for History, Speed and Keyboard. Colours and Processes
  moved into Panel.
- Process numbers are off by default. Settings > Panel > Process numbers brings them
  back.
- The pin moved from the CPU header to the top line.
- Free storage matches Finder, and its colour follows the room left.
- Folder sizes are kept for a day, with a button to measure again.
- Opening the app a second time shows the panel of the copy already running.

### Fixed
- Memory no longer grows with use: 68 MB where 1.1.0 held 276 MB after three days.
- CPU with the panel closed is less than half of 1.1.0's, and about a third with it open.
- CPU power no longer reads 0 W where macOS gives no figure.
- VPN traffic is counted once.
- The memory line names the app and not the terminal it was started from.
- The right-click menu names the busiest app with the panel closed.
- The panel opens at the height you chose after a section had made it taller.
- Processes that have ended are no longer listed or counted.

## 1.1.0 (2026-12-03)

### Added
- An app icon, in the Dock, the app switcher and Finder. The source is
  `assets/icon.svg`, built by `assets/make-icon.sh`.
- A standard menu bar while Settings is open: Cmd-Q quits, Cmd-W closes, Cmd-,
  opens Settings, Cmd-M minimizes, and the editing keys keep working.
- The app joins the Dock and app switchers while Settings is open and leaves
  when it closes. Clicking the app again opens Settings.
- `AGENTS.md`, the setup guide for working on the repo.
- Settings search: Cmd-F finds any page or setting, Cmd-G and Shift-Cmd-G
  step through the matches, and the last search stays until it is cleared.
- A card at the top of the Settings sidebar with the app icon, name and
  version.
- General > Window > "Show in Dock and app switcher", which takes effect at
  once.

## Since 1.0.0

### Added
- Storage view: which folders use the disk.
- A Notification Centre widget.
- The panel names the process behind CPU and memory load.

### Fixed
- A closed panel no longer costs CPU.
- Real per-process CPU, and system processes are listed.
- A pin is dropped when its process is gone.
- The window is no longer shorter than its content.

## 1.0.0 (2026-06-18)

First public release.
