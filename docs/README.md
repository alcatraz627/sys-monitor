# sys-monitor docs

**Start here:** [`00-overview.md`](00-overview.md) — the current architecture and
module map (what the code is *today*).

The rest splits into the **v1 design narrative** (the planning-first record the
project was built from — accurate as history, but predates v2/v2.1 features) and
**specialized current references**.

## Current

| Doc | What it is |
|-----|------------|
| [00-overview.md](00-overview.md) | **Current** architecture + per-module map + feature→file index |
| [guide/](guide/01-start.md) | **Current** the user's guide, a file a topic. Settings > Docs shows the same files |
| [21-architecture-plan.md](21-architecture-plan.md) | An outside review of the code: what is fixed, and the steps that would make the next change smaller |
| [14-panel-spec.md](14-panel-spec.md) | **Current** product spec of the panel: what each surface is, the principles behind the flow, what it is for, and the known divergences |
| [18-ideas.md](18-ideas.md) | What to build next, the rules the look follows, and what was tried and dropped |
| [19-phone-contract.md](19-phone-contract.md) | **Current** the JSON other tools read |
| [20-coherence-spec.md](20-coherence-spec.md) | **Current** who owns which fact among sys-monitor, Switchboard and zrecover, and how 1.4.0 was cut |
| [15-zoom.md](15-zoom.md) | **Current** how the three sizes work, and the seven zoom approaches that failed before them |
| [09-manual-checks.md](09-manual-checks.md) | The human-glance checklist — pixel/interaction items automated checks can't cover |
| [11-perf-audit.md](11-perf-audit.md) | What it costs, measured, and why |
| [17-audit-2026-11.md](17-audit-2026-11.md) | Accuracy and usability audit, 2026-11-12, with the widget's state |

Runtime regression coverage is the binary itself: `sys-monitor --self-test`
(math, settings persistence, sampler invariants, alert state machine) and the
timed drills in `tools/drills/`.

## v1 design narrative (planning-first record)

These describe the v1 build's *intent*; their module inventories are superseded
by `00-overview.md` but the reasoning is still the best "why is it like this."

| Doc | What it is |
|-----|------------|
| [01-spec.md](01-spec.md) | v1 goals, non-goals, requirements, data sources |
| [02-behavior.md](02-behavior.md) | v1 state machine: idle ↔ open tier, re-baseline triggers, every flow |
| [03-implementation.md](03-implementation.md) | v1 module breakdown, sampler protocol, publish path, panel event routing |

## Historical (point-in-time, not maintained)

| Doc | What it was |
|-----|-------------|
| [04-acceptance.md](04-acceptance.md) | v1 acceptance sweep (superseded by 09 + 11) |
| [05-v2-plan.md](05-v2-plan.md) | v2 roadmap — all phases shipped |
| [06-architecture-audit.md](06-architecture-audit.md) | v2 independent architecture audit |
| [07-perf-ux-findings.md](07-perf-ux-findings.md) | v2 perf/UX findings sweep |
| [08-external-research.md](08-external-research.md) | Survey of other monitors (stats, htop, macmon, etc.) |
| [12-parity-baseline.md](12-parity-baseline.md) | What the figures read before the v3 accuracy work |
| [13-panel-v3-plan.md](13-panel-v3-plan.md) | Panel v3: expandable sections, felt severity, power |
| [16-disk-cleanup-note.md](16-disk-cleanup-note.md) | Disk and cleanup belongs here |
| [10-v2.1-plan.md](10-v2.1-plan.md) | v2.1 scope — all items shipped (one deferred: the per-cluster GHz panel row) |

## Installing / releasing

- End users and builders: the top-level [README](../README.md).
- Cutting a release (signing, notarization, GitHub Releases): [RELEASING.md](../RELEASING.md).
