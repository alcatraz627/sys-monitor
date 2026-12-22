---
reader: anyone using the app
symbol: list.bullet
---
# Processes

## Three lists

| List | One row is |
|---|---|
| Processes | One program. "server.js, node in web-shop", not the seventieth node |
| Apps | An app with all its helpers |
| Projects | Everything running in one repository, whichever tool started it |

⌘[ and ⌘] move between them.

## Find

Press the magnifying glass, ⌘F or ⌘K.

| Type | To find |
|---|---|
| `chrome tab` | Rows where every word appears in a name or a project |
| `:3000` | What listens on that port |
| `4120` | That process number |
| `>5:cpu` | Rows above 5% of a core |

The best match is selected as you type. ↑ and ↓ move, ↩ opens, esc clears it and a second esc leaves.

## Open a row

A row opens to its path, its ports, when it started, and what is in it.

| Action | What happens |
|---|---|
| Quit | Asks it to quit. Press twice |
| Force quit | Ends it at once, with nothing saved. Press twice |
| Pause | Freezes it and everything it started. Press twice. It keeps its memory and uses no CPU |
| Bell | Notifies you when it passes a memory limit. It never stops anything |
| Focus | Brings its window forward |
| Pin | Keeps the row at the top |

Pause is not offered for macOS itself, for another user's processes, or for a terminal.
Everything paused is resumed when sys-monitor quits.

## Left behind

A server or a build tool that kept running after its session closed. A process is listed
only when every one of these is true:

- It is a developer's tool, such as node, python or a test browser.
- It has no terminal, and nothing it started has one.
- macOS does not manage it, and it is not one that is meant to stay.
- It is not serving a process that still runs.
- It is at least 30 minutes old.
- It and everything it started use less than 2% of a core.

Nothing here is quit without a click. Keep takes one off the list for good. Settings >
General brings those back.
