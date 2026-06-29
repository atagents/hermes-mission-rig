# Agents — Hermes · Mission Control

This stack is a single **orchestrator brain** commanding a model-diverse fleet of
Dockerized engines. The "agents" here are the real runtime roles in that
topology. For the full architecture and the end-to-end research loop, see
[`PROJECT_STATE.md`](PROJECT_STATE.md).

## The orchestrator

- **Hermes** — NousResearch `hermes-agent`, installed natively on the host. The
  autonomous, self-learning orchestrator brain. Because it runs *on the host* it
  drives every engine directly: Docker CLI + localhost access to each
  container's port. Wired to the fleet via a `fleet-control` skill and a `fleet`
  CLI (`fleet status` / `fleet ask` / `fleet research`). Dashboard on **:9119**.

## The fleet (engines Hermes commands)

| Engine | Role | Where |
|---|---|---|
| **OpenClaw — Fleet 1** (`openclaw-main`) | Primary gateway + sub-agents; carries the Docker CLI for fleet control | :18789 |
| **OpenClaw — Fleet 2** (`openclaw-experiment`) | Second gateway on a **different model mix** — the ensemble's second opinion | :18790 |
| **Agent Zero** (`agent-zero`) | Heavy worker: coding / shell / browser, local FAISS RAG | :8080 |

Each OpenClaw gateway runs five sub-agents on a model-diverse set:

| Sub-agent | Job |
|---|---|
| `main`   | Coordinates the gateway's own sub-agents |
| `scout`  | Research / retrieval (the target of `fleet research`) |
| `forge`  | Builds / transforms |
| `maker`  | Produces artifacts |
| `scribe` | Final formatting / write-up |

## Why two fleets

Fleet 1 and Fleet 2 run different models on purpose. Dispatching the same task
to both yields an **ensemble** — two independent takes that the orchestrator
reconciles (consensus / conflicts it adjudicates / confidence + gaps), not
redundant copies. One brain over a model-diverse swarm.

## Safety constraints

All agents operate under [`security/SECURITY.md`](security/SECURITY.md):

- Human gate for irreversible / outward-facing actions.
- No credential exposure — secrets live only in **git-ignored `.env` files**.
- Docker container boundaries; least-privilege tool access per role.
- The grounded-research pipeline ([`tools/grounded-research/`](tools/grounded-research/))
  is built to **cite or omit** and to quarantine anything it can't ground.
