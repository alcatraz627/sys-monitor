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

## Built in 1.3.0

| Idea | What it answers |
|---|---|
| Left behind by closed sessions | "What can I safely stop?" |
| One pointer shared by every graph | "What else moved when the CPU jumped?" |
| Tabs that carry their metric's level | "Which of these is worth sorting by?" |
| Alerts counted over the past day | "Would these limits nag me?" |

## Built in 1.4.0

| Idea | What it answers |
|---|---|
| Group by project | "What does this piece of work cost?" |
| Who is on which port | "What is on 3000?" |
| The safeguard's list and policy | "Why did my server stop, and how do I keep the next one?" |
| Diagnosis as text, and `--why` | The same, for an agent or a bug report |
| Pause and resume | "Get this out of my way for ten minutes" |
| Limits for one app or project | "Tell me if Chrome passes 12 GB" |
| Since yesterday | "Is today different?" |

## Built in 1.5.0

| Idea | What it answers |
|---|---|
| Five looks for graphs, four for bars, three for cores | Chosen by picture in Settings > Panel. Area, solid and bars stay the default |
| Peaks that sink slowly | "What just spiked?" |
| Light from the top edge while the Mac is busy | Trouble seen from the corner of an eye. Off until switched on |
| Docs in Settings, from the files in [guide/](guide/) | "How is this figure measured?" |

What each of these leaves to Switchboard and zrecover: [20-coherence-spec.md](20-coherence-spec.md).

## Next, most useful first

1. **macOS is doing its chores.** "Time Machine is backing up", "Spotlight is
   indexing", in the verdict line. `tmutil status` answers the first. The CPU
   of `mds` and `mdworker` answers the second.
2. **What keeps it awake.** `IOPMCopyAssertionsByProcess`, when the panel opens.
3. **It keeps crashing.** The crash reports are read for `--why` already; one line when a
   program crashes many times an hour.
4. **Unusual for you.** Compare this hour with the same hour on other days. Needs
   a week of history before it can say anything.
5. **Alert log.** Mark each alert on the day chart with the app behind it.
6. **Point at a minute, see its list.** Click the day chart and the process list becomes
   that minute's, from the history. Only the top few are kept, so it says so.
7. **CPU speed per cluster.** The reader exists (`--probe-freq`). Its alignment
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
| NET and DISK as twins: in above a middle line, out below it | Next best. Shows direction, which one line cannot. Needs both histories kept apart |
| Storage as a ring that fills, with the largest folder as its bright part | Reads well small. The bar beside it already says the same |
| Memory's five pools as one liquid level that settles | Pretty. The bar of pools is easier to read exactly |
| The largest row's icon glowing in its metric's colour | Cheap, but one more light in a panel that keeps light for meaning |
| Section names with their metric's icon, as the tabs have | Cheap. Ties the graph to its tab. Costs width beside the figures |
| Looks as named sets: Studio, Board, Map, Night | One click for all three. Worth it once the owner has favourites |
| A week as a grid, hour by day | Fits Settings > History better than the panel |

Tried and dropped: digits that roll to the next value. `.contentTransition(.numericText())`
kept 85 MB of glyph images after 200 changes and cost 96 ms of CPU a change, against
2 ms for plain text.

## With the other tools

| Tool | Now | Could |
|---|---|---|
| zrecover | Its list, its policy and its limit in a row's details | A socket it answers on, so asking costs less than 0.25 s of CPU |
| zap | `--who <pid>` answers with the plain name | Show that line in its preview pane |
| Switchboard | Owns services and ports; sys-monitor says what holds one and what it costs | Show `--who :port` beside each service |
| csync | Serves `--json` to the phone | A push when `state` stays `overloaded`, as the Mac's own alert does |
