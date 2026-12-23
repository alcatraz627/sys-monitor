# Panel size: how it works, and why the first zoom failed

The panel and Settings come in five sizes: 0.8, 0.9, 1, 1.2 and 1.4 (three of them since 1.3.0). Every
measurement is written `12.pt` and multiplied in `UI/UISize.swift`, so there is one layout
pass at the true size and no transform. The self-test fails on a bare measurement in `UI/`
or `Settings/`, and `--probe-sizes` checks that they keep the panel's proportions.

The rest of this page is the record of the first attempt, a transform, which was removed on
2026-09-08. Read it before reaching for `scaleEffect`.

Zoom was built on 2026-09-07, failed in four distinct ways on the owner's display,
and was removed on 2026-09-08 (`b523f55`). This records what was tried, what killed
each attempt, and the one approach left. It exists so the next attempt starts from
the evidence rather than from the first plausible idea.

## The requirement

Owner, verbatim: "it is JUST the relative scaling of all elements and the spacing
around them that keeps getting messed up", and "ensure it doesn't misbehave or
distort the relative shape". Range 50% to 200% in steps of 10.

## The structural finding

`scaleEffect` is a Core Animation transform. It does not change the size a view
reports for layout, and `NSHostingController` sizes the window from that report.

That forces a choice, and both halves are needed:

- The window grows when a section opens. Requires the panel to report a natural
  height.
- Zoom is proportional across steps. Requires the panel to fill its container, so
  the scaled result matches the window.

No arrangement of `scaleEffect` gives both. Every attempt below traded one for the
other, which is why the symptom kept moving rather than going away.

## What was tried, and what killed it

| Approach | Killed by |
|---|---|
| `DropPanel.zoom` override | `zoom` and `performZoom` never fire. An instrumented build showed the real caller is `NSHostingView.updateWindowContentSizeExtremaIfNecessary`. The override was dead code. |
| Clear `NSHostingController.sizingOptions` | Holds the height perfectly and stops the content laying out. The panel opens blank. `fittingSize` reads 0x0. |
| Pin the height in `DropPanel.setFrame` | Clips. At a 505 pt panel an expanded CPU section needs about 666 and the process list floor is 140, so 160 pt has nowhere to go and the header goes off the top. |
| Measure height via a `PreferenceKey` | The measurement never arrived. `naturalHeight` stayed 0, the height frame fell to `nil`, and the panel reported its unscaled height at every zoom. This was the frozen-height bug itself. |
| `drawingGroup` before the transform | Did not resolve the sibling-size disagreement. |
| `scaleUnitSquare` on the hosting view | Ratios did become uniform, which was the point, and the render came back clipped and corrupt. SwiftUI fights an AppKit coordinate transform beneath it. |
| Container authoritative (`GeometryReader`, height ÷ zoom) | Passed the grid at all sixteen steps and still failed on the owner's screen. It also cost natural-size reporting: `--probe-resize` fittingSize went from `360x666` to `360x320`, so the window could no longer grow on expand. |

Symptoms the owner reported on the last build, all traceable to the transform: the
corner radius disappeared at some zooms (the transform clips outside the shaped
container), height did not scale with width (reported size is unscaled), text stayed
blurry on Retina (a raster is stretched rather than re-rendered), and a forced resize
arrived about two seconds later (the raster re-apply ran late).

## The remaining path

Metric scaling. One layout pass at true size, no transform anywhere. Nothing is
rasterised small and stretched, the reported size genuinely is the scaled size, and
proportions hold by construction because every metric is multiplied.

Census, 2026-09-08:

| Site | Count |
|---|---|
| Raw metric literals in `UI/PanelRootView.swift` | 132 |
| Raw metric literals in `UI/GraphView.swift` | 3 |
| `DesignTokens` fonts and `Space` | the token source |

The count is the risk. A conversion judged by eye converts what the author looked at,
so the done-condition is a grep returning zero unscaled literals, not a screenshot.

This is what 1.3.0 does.

## Instruments kept

| Command | What it answers |
|---|---|
| `--probe-sizes` | Is each size the medium one times its factor? Exits non-zero when one is not |
| `--probe-live <out.png> [--size large]` | What did the window server actually composite? |
| `--probe-resize [--regress] [--break-content] [--shot <p>]` | Does the top edge hold, and does the content lay out? |

`--probe-panel` draws through `cacheDisplay`, which lays the tree out again at final
resolution. It cannot see a transform's blur, and once reported "crisp" while the owner saw
pixels.
