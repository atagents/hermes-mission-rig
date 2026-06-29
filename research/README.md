# Research archive — grounded fleet briefs

Sample outputs of the **web-grounded, citation-gated** research pipeline in
[`tools/grounded-research/`](../tools/grounded-research/). They demonstrate the
governance layer: every figure is either sourced or explicitly flagged.

Each brief carries:

- an **evidence ledger** — `N figures · X sourced · Y unverified`,
- inline **[S#] citations**,
- **UNRESOLVED** markers where the two model-diverse fleets disagree,
- a numbered **Sources** list.

The ledger + citations + conflict-honesty are the point: the pipeline is built
to **cite or omit**, and to quarantine anything it can't ground.

## Index

| File | Topic | Ledger |
|------|-------|--------|
| `20260621T205709Z-grounded.md` | London AI/ML talent-market map (early-stage / Series A) | 16 figures · 16 sourced · 0 unverified |
| `20260621T152225Z-grounded.md` | Monzo (UK neobank) — first-pass investment screen, public info only | 21 figures · 20 sourced · 1 unverified (UNRESOLVED) |
| `20260621T154517Z-swarm.md` | Swarm mode — engineering an LLM fine-tuning & eval harness | grounded swarm (N sub-question agents) |
| `20260621T160241Z-grounded.md` | Raspberry Pi 5 specs / price / release date | grounded (consumer-tech generality check) |

## On using these

These are **first-pass, machine-generated drafts with citations attached** —
meant to be human-verified before use, not treated as final. The `unverified` /
`UNRESOLVED` markers are doing exactly that job: surfacing what a reviewer still
needs to check. That conservative, cite-or-omit behaviour is the feature, not a
limitation.
