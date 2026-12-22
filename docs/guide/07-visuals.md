---
reader: anyone choosing a look, and developers adding one
symbol: paintpalette
---
# Visuals

A look changes the drawing and never the reading. Every one shows the same values on the
same scale. Choose them in Settings > Panel.

## Graphs

<!-- live: graphs -->

| Look | Good for |
|---|---|
| Area | Reading a level at a glance |
| Columns | Comparing moments. Each column is the highest reading in its few seconds |
| Dots | A quiet board of lamps |
| Contour | A softer line, with lines under it like a map |
| Neon | A dark desktop |

## Bars

<!-- live: bars -->

Peaks leave a thin mark at the highest point, which sinks slowly. It shows a spike you just
missed. Segments fill block by block. Glow is lit at the tip.

## Cores

<!-- live: cores -->

## Glow while the Mac is busy

Light from the top edge of the panel, orange when busy and red when overloaded. A calm Mac
has none. It is off until you switch it on in Settings > Panel.

## Colour

<!-- live: metrics -->

Each metric has one colour everywhere: the menu bar, the graphs, the tabs and the rows.
Orange and red mean trouble.

## Motion

| Speed | Used for |
|---|---|
| 0.13 s | Answers to the pointer |
| 0.26 s | Things that move, open or change place |

One curve for both. Nothing moves with Reduce Motion on, and nothing moves while the panel
is closed. Bars slide on the graphics side, so motion costs the app almost nothing.

## Rules for adding to it

- Every choice between tabs is `UI/TintTabs.swift`. A tab that leads somewhere has an icon and a
  name. A choice of a figure is the figure alone.
- A setting's name has an icon, from `SettingLabel`. A section of the panel has its metric's.
- A change of page, list or section moves. `--probe-motion` photographs each one on its way.
- An icon button is `IconAction`, or `ConfirmAction` when it is pressed twice.
- Gigabytes come from `SizeText`: "6.55 GB", or "7.4 of 8 GB" for a part of a whole.
- A size is written `12.pt`, so it follows the size setting.
- An animation comes from `UI/Motion.swift`.
- A colour for a metric comes from `UI/DesignTokens.swift`.
- A new look is one case in `UI/Looks.swift` and its drawing. Settings lists it by itself.
- A control says its name, and its key if it has one, when pointed at.
- A state is a word, a dot or a number, not a sentence.
- Figures use digits of equal width, and never roll: rolling digits kept 85 MB of pictures.

The self-test fails on a bare size and on an animation from anywhere else.
