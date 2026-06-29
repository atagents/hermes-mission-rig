# Hermes · Mission Control

A local **multi-agent orchestration stack** run from a single Ubuntu VM: one
self-learning **orchestrator brain** (**Hermes**, NousResearch `hermes-agent`,
installed natively on the host) commands a fleet of Dockerized engines, all
surfaced in one browser cockpit. Hermes runs *on the host*, so it controls the
fleet directly — Docker CLI plus localhost access to every container's port.

> **Full architecture, what's live vs. pending, and honest gaps:** see
> [`PROJECT_STATE.md`](PROJECT_STATE.md). This README is the entry point; that
> file is the source of truth.

## What this repository is

This repo is the **fleet / engine layer + operations scripts** of the stack.
The host-side **orchestrator (Hermes)** and the **cockpit (Space Agent)** run
*outside* this repo (`~/.hermes/` and `~/Desktop/SPACEAGENT/`). What lives here:

- `openclaw-official/` — the two **OpenClaw gateways** (Fleet 1 + Fleet 2):
  Docker Compose, the image that adds the Docker CLI for fleet control, each
  gateway's `openclaw.json` (model allowlist, sub-agent routing), and
  `update-openclaw.sh` — the safe, one-command fleet updater.
- `tools/grounded-research/` — the **web-grounded, citation-gated** research
  pipeline (cite-or-omit + a deterministic citation gate).
- `research/` — sample grounded briefs produced by that pipeline.
- `scripts/` — start / stop / status / backup helpers for the fleet layer.
- `clawcode-worker/` — a containerized Claude-Code worker.
- `security/` — security policy + VM hardening checklist.
- `AGENTS.md`, `PROJECT_STATE.md` — the agent topology and the full
  architecture / status (live vs. pending, honest gaps).

## Architecture

```mermaid
graph TB
  subgraph host [Ubuntu VM Host]
    Hermes[Hermes orchestrator<br/>hermes-agent · DeepSeek v4 pro<br/>dashboard :9119]
    Cockpit[Space Agent cockpit<br/>Hermes · Mission Control · :3000]
    DockerEngine[Docker Engine]
  end

  subgraph f1 [openclaw-main :18789]
    F1[Fleet 1 gateway<br/>+ sub-agents]
  end
  subgraph f2 [openclaw-experiment :18790]
    F2[Fleet 2 gateway<br/>+ sub-agents]
  end
  subgraph az [agent-zero :8080]
    AZ[Worker · RAG / heavy coding]
  end

  Hermes -->|docker CLI + localhost| F1
  Hermes --> F2
  Hermes --> AZ
  Hermes --> Cockpit
  Cockpit -->|embed proxies| F1
  Cockpit --> F2
  Cockpit --> AZ
  F1 --> DockerEngine
  F2 --> DockerEngine
```

| Layer | What | Where | Runs as |
|---|---|---|---|
| **Hermes** | NousResearch hermes-agent — orchestrator + self-learning loop | host `~/.hermes`, dashboard **:9119**, CLI `hermes` | native venv |
| **Cockpit** | Space Agent "Mission Control" — embeds every engine | host `~/Desktop/SPACEAGENT`, **:3000** | node process |
| **Fleet 1** | OpenClaw main gateway (+ sub-agents, Docker control) | **:18789** (embed proxy :18799) | Docker `openclaw-main` |
| **Fleet 2** | OpenClaw experiment gateway (different model mix) | **:18790** (embed proxy :18800) | Docker `openclaw-experiment` |
| Worker | Agent Zero (RAG via local FAISS, heavy coding/shell) | **:8080** (proxy :8081) | Docker `agent-zero` |

Honest note: both OpenClaw gateways share `/var/run/docker.sock`, so the Fleet
1 / Fleet 2 split is a **logical** grouping (which gateway drives them), not
network isolation.

## The signature capability — fleet research → synthesis → cockpit

Hermes doesn't just sit beside the engines; it commands them. The `fleet`
command (`~/Desktop/SPACEAGENT/bin/fleet.sh`) drives the loop:

1. `fleet research "<topic>"` dispatches the topic to **both fleets in
   parallel**, each running a **different model** (Fleet 1 → `deepseek-v4-flash`,
   Fleet 2 → `deepseek-v4-pro`) — an ensemble, not redundant copies.
2. **Hermes cross-synthesizes** both reports into one brief: consensus / unique
   findings / conflicts it adjudicates / confidence + gaps.
3. The brief is **published as a brand-new Space** in the cockpit
   (`fleet-publish.py` → native markdown renderer), so it appears live in
   Mission Control: **fleet works → Hermes synthesizes → a new panel shows it.**

## Running the fleet layer (this repo)

> The full stack (Hermes + cockpit + proxies) is brought up by
> `~/Desktop/SPACEAGENT/bin/start-hermes-stack.sh`, and re-armed on reboot by a
> `@reboot` cron → `boot-hermes-stack.sh`. The steps below cover only the
> OpenClaw fleet that lives in this repo.

```bash
# Per-fleet keys (git-ignored): openclaw-official/.env and .env.experiment
#   DEEPSEEK_API_KEY=...      (research backbone — reliable, no harsh limits)
#   OPENROUTER_API_KEY=...    (sub-agents' default free models)

cd openclaw-official
docker compose up -d --build         # Fleet 1 (openclaw-main, :18789)
docker compose up -d --build openclaw-experiment   # Fleet 2 (:18790)

# Health
docker exec openclaw-main node openclaw.mjs models status
curl -s http://127.0.0.1:18789/healthz
```

OpenClaw rejects un-registered model overrides, so any model used must be in
each gateway's `config*/openclaw.json` → `agents.defaults.models` allowlist.

## Security notes

- **API keys** live only in git-ignored `.env` files (`chmod 600`). No secrets
  are committed; `.gitignore` also blocks `auth.json`, `*.token`, credential
  dirs, and the OpenClaw runtime state DBs.
- **Docker socket** is mounted into OpenClaw for fleet control — root-equivalent
  access to the host daemon. Only run trusted images. (Flagged by the security
  audit as informational, expected for an orchestrator-on-host design.)
- **Gateway tokens** are auto-generated in `config/openclaw.json`; reach the
  dashboards only via their tokenized URLs. Never commit or expose `.env`,
  `config/` tokens, or `#token=` URLs.
- See [`security/SECURITY.md`](security/SECURITY.md) and
  [`PROJECT_STATE.md`](PROJECT_STATE.md) for full status.

## Useful commands

```bash
docker ps --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}"   # fleet health
docker logs -f openclaw-main                                      # gateway logs
fleet status                                                      # every engine, one glance
fleet research "<topic>"                                          # the signature loop
docker exec openclaw-main node openclaw.mjs dashboard --no-open   # tokenized dashboard URL
```
