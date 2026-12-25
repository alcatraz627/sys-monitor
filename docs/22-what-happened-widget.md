# The What happened widget

Reader: an agent changing `Felt.swift` or the widget drawn from it.

**Question it answers:** what was that, just now or earlier today, and what was behind it?

The panel answers for now, and only to someone who opens it in time and points at the right
minute. This answers afterwards, at a glance. A row that the panel answers on opening does not
belong here: no CPU, memory, network, storage or temperature figures.

## Rows

One row a kind of trouble, never one a spell. A row is there only when a person could have noticed.

| Row | Said when | Behind it |
|---|---|---|
| Slow | 3 minutes or more with every core taken (85%) and two jobs waiting a core | Who used more CPU than it does the rest of the day |
| Memory short | macOS said "very short", or a gigabyte went to swap within 5 minutes | Who held more than it does the rest of the day |
| Hot | 3 minutes or more slowed by macOS to cool, or with the fans past 60% | As for Slow |
| Battery | 10% or more gone within 30 minutes | As for Slow |
| Stopped | zrecover stopped it | Its name, how often, why |
| Crashed, Froze | macOS wrote a report about an app that is installed | Its name, how often |
| Missing | One of the owner's apps ran until the restart and has not been back | Its name |

- **There to notice.** Slow, Memory short and Hot count only minutes with a key pressed or the pointer moved in the
  5 before. Agents overload this Mac for hours at night: 892 minutes in the four days this was tuned on.
- **More than usual, not most.** An emulator that runs all day is not why the last ten minutes were slow.
- Spells less than 4 minutes apart are one. A day back, no further.
- Going on now comes first, then the latest.

## Where it comes from

```
 every minute, in the line already written        every 5 minutes, only while the widget is placed
 away · fan · low + cpu, queue, hot, bat, who     zrecover's log · crash and hang reports · apps not back
                  │                                               │
                  ▼                                               ▼
        history/<day>.jsonl ──────▶ Felt.all ◀────── widget/state.json
                                       │
                          the widget (15 min) and, for "now", the app
```

Three fields are new in a minute's line: `away` (1 when nobody was there), `fan` (percent of full speed), `low`
(macOS's pressure level above normal). A line without `away` counts as somebody there.

## Clicks

Every row opens the day at that minute (`sysmonitor://at/<seconds>`). Missing opens the list of the owner's apps.

## Drawing

Small shows two rows, medium four. Up to three rows get a second line: how long, how often, why. A fourth takes
that space, and the row names one cause. There is no large size: more rows would be older and more ordinary.

## Left out, and why

| Left out | Why |
|---|---|
| "The internet dropped" | Knowing needs a request to the network. This app makes none unless asked |
| "The network was slow" | Who used it is read only while the panel is open |
| Services that keep restarting | Switchboard owns services, and `pm2-calm.py` slows a loop within 5 minutes |
| Sound that broke up | Audio Doctor's own widget |
| Advice | The name is the answer. What to do about it is a click away |
