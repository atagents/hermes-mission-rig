# Grounded fleet research (v1)

Web-grounded, citation-gated version of `fleet research`. Kills the fabrication problem
(the ungrounded loop invented a "$20B valuation", a "£60M FCA fine" that was really £21M,
etc.) by retrieving real sources first and quarantining any figure it can't trace to one.

These files live on the Hermes box at **`~/Desktop/SPACEAGENT/bin/`** (not version-controlled
there — `SPACEAGENT` isn't a git repo), so they are **vendored here** for reference and
installation. To install on a box that has the stack:

```bash
cp tools/grounded-research/fleet.sh                ~/Desktop/SPACEAGENT/bin/fleet.sh
cp tools/grounded-research/fleet-retrieve.py       ~/Desktop/SPACEAGENT/bin/fleet-retrieve.py
cp tools/grounded-research/fleet-citation-gate.py  ~/Desktop/SPACEAGENT/bin/fleet-citation-gate.py
chmod +x ~/Desktop/SPACEAGENT/bin/fleet.sh
```

## Run

```bash
fleet research "<topic>"              # original ungrounded path — UNCHANGED (deadline-safe fallback)
fleet research-grounded "<topic>"     # grounded: 2 agents (flash + pro), cited + gated
fleet research-swarm "<topic>"        # grounded SWARM: N sub-question agents, cited + gated
```

### Swarm mode (`research-swarm`)

Decomposes the topic into `SWARM_F1 + SWARM_F2` sub-questions, retrieves one shared
evidence pack, then fans out that many **grounded sub-question agents in parallel**
(SWARM_F1 on Fleet 1 / flash, SWARM_F2 on Fleet 2 / pro), and Hermes synthesises +
gates the result. Default **3+3 = 6 agents**. Resize with no code change:

```bash
SWARM_F1=5 SWARM_F2=5 fleet research-swarm "<topic>"   # 10-agent swarm
```

Credit cost ≈ `SWARM_F1 + SWARM_F2 + 2` DeepSeek calls (workers + decompose + synth);
web search/fetch are free. It is genuinely parallel (a swarm), bounded by API
rate/cost, not the box. **More agents = more coverage only if each owns a distinct
sub-question** — count is a coverage lever, not a quality lever (2 ungrounded agents
already invent a fake "consensus"; grounding + the gate are what make it trustworthy).
Proven on the LLM-harness topic: it correctly answered the well-sourced facets with
citations and flagged the unsourced ones as "not in sources" rather than fabricating.

## Pipeline (all on the existing engines, no new paid service)

```
0 DECOMPOSE   Hermes/Fleet-1 splits the topic into 5–7 searchable sub-questions
1 RETRIEVE    fleet-retrieve.py → `infer web search --json` (DuckDuckGo, no key, no 429)
              + `curl` page fetch → numbered EVIDENCE PACK S1..Sn (url, title, snippet)
2 GENERATE    BOTH fleets (deepseek-v4-flash / -pro) write citing [S#] only — "cite or omit"
3 AUDIT       Hermes cross-synthesises; consensus = both fleets grounded to the SAME [S#];
              conflicting numbers shown with [S#] and marked UNRESOLVED (no invented bridge)
4 GATE        fleet-citation-gate.py sweeps every figure (£/$/%/year/millions) and quarantines
              any not present in a source → "Unverified — do not trust" block
5 PUBLISH     brief + numbered Sources + ledger header "N figures · X sourced · Y unverified"
```

## Why it works

OpenClaw's `infer web search --json` returns real DuckDuckGo results with **no API key and no
OpenRouter/429 path** — the search snippets already carry the hard facts (Monzo's real
"£15.4m FY24 PBT", the FCA's "£21,091,300" fine). Grounding generation on those, then gating
the output, converts confident fabrication into cited fact (or an honest "unverified" flag).

Proven: the same Monzo topic that fabricated a $20B peak / £60M fine now returns
**£21,091,300 [S12]**, **£15.4M [S9]**, conflicts marked UNRESOLVED, ledger **31 figures · 30 sourced**.

## Knobs (env vars)

- `RETRIEVE_FETCH=0` — snippets only (faster, no page fetch)
- `RESEARCH_MODEL_F1` / `RESEARCH_MODEL_F2` — per-fleet models (default flash / pro)
- `REPORTS_DIR` — where briefs are written (default `~/Desktop/fleet-reports`)

## v2 (next)

Point the same retrieve interface at a **local document corpus** (via Agent Zero's FAISS
RAG) instead of the web — producing a cited memo that *refuses* unsupported claims. Same
cite-or-omit + citation gate, applied to private documents rather than public sources.
