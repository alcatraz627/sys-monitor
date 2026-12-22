---
reader: developer
---

# Ideas: more useful, better looking

Ranked by what they would give a person per unit of cost. "Built" means in 1.2.0.
Sources and links for the ideas taken from other tools: iStat Menus, Stats, btop,
Glances, MacThrottle, LeftOpen, Process Explorer.

## Built in 1.2.0

| Idea | What it answers |
|---|---|
| Plain process names | "What are these seventy things called node?" Script, project and job, from the arguments and the working folder |
| Usage added up by app, not by terminal | "Who has my memory?" |
| One word at the top: Calm, Working, Busy, Overloaded, Short on memory, Slowed by heat | "Is it me or the Mac?" |
| A line a minute, 14 days | "What was slowing it down at 3?" Point at the chart to see who was on top |
| Heat state from the system | The Mac can be slow while memory and CPU look fine |
| Stops by zrecover on the chart | "Where did my dev server go?" |
| Desktop widget of the past day | |
| JSON for the phone and other tools | [19-phone-contract.md](19-phone-contract.md) |

## Next, most useful first

1. **Left behind by closed sessions.** "14 processes from closed sessions, 3 GB",
   listed for review. Flag only when several signs agree: parent is launchd, no
   terminal, a dev runtime, old, idle, not a launchd or pm2 job. Never quit
   anything by itself: a parentless process is not proof.
2. **Who is on which port.** "3000: web-shop, up 2 days", in a row's details.
   `proc_pidfdinfo` on the open row only.
3. **macOS is doing its chores.** "Time Machine is backing up", "Spotlight is
   indexing", in the verdict line. `tmutil status` answers the first. The CPU
   of `mds` and `mdworker` answers the second.
4. **What keeps it awake.** `IOPMCopyAssertionsByProcess`, when the panel opens.
5. **Unusual for you.** Compare this hour with the same hour on other days. Needs
   a week of history before it can say anything.
6. **Group by project.** A third choice beside Processes and Apps. The working
   folder of each process is already known.
7. **Alert log.** Mark each alert on the day chart with the app behind it.
8. **CPU speed per cluster.** The reader exists (`--probe-freq`). Its alignment
   needs checking against `powermetrics`, which needs root.

## Flair

Rules the look follows: one colour per metric everywhere, trouble's colours only for
trouble, two speeds and one curve, nothing moves with Reduce Motion on, and nothing
animates while the panel is closed.

Built: the verdict dot with a single ring when it changes, the day as a strip of
light, soft fills under the graphs with a dot at "now", rows washed to their share
of the top one, sections that lift into place, bars that glide on the graphics side.

| Idea | Why not yet |
|---|---|
| Point at an app in the list and its share lights up in the graph above | Best of these. Needs history per app in memory while open |
| The strip of light in the menu bar, as an optional reading | 24 bars fit in 40 pt. A new image costs about 14 ms, so once a minute at most |
| The panel's edge takes a faint tint of the verdict | Cheap. Needs an eye on it in both themes |
| Bars for cores that keep a falling peak mark, like a mixing desk | Pretty, and says "it just spiked". Core Animation only |
| A week as a grid, hour by day | Fits Settings > History better than the panel |

Tried and dropped: digits that roll to the next value. `.contentTransition(.numericText())`
kept 85 MB of glyph images after 200 changes and cost 96 ms of CPU a change, against
2 ms for plain text.

## With the other tools

| Tool | Now | Could |
|---|---|---|
| zrecover | Its stops show on the day chart | Its watch list in a row's details: "will be stopped at 8 GB" |
| zap | `--who <pid>` answers with the plain name | Show that line in its preview pane |
| Switchboard | Same look and speeds | Show `state_text` from `--json` on its overview |
| csync | Serves `--json` to the phone | A push when `state` stays `overloaded`, as the Mac's own alert does |
