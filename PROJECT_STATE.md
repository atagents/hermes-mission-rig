# Hermes Fleet — Project State & Architecture
_Verified 2026-06-19 on the Ubuntu (Hyper-V) sandbox VM. Single-user portfolio/MVP stack._

## TL;DR
A local **multi-agent fleet** run from one Ubuntu VM. **Hermes** (NousResearch `hermes-agent`,
installed natively on the host) is the autonomous, self-learning **orchestrator brain**. It drives
a fleet of Dockerized engines, all surfaced in one browser cockpit ("**Hermes · Mission Control**").
Hermes can control everything because it runs *on the host* — it has the Docker CLI plus localhost
access to every container's published port.

## The stack (what runs where)
| Layer | What | Where | Runs as |
|---|---|---|---|
| **Hermes** | NousResearch hermes-agent — orchestrator + self-learning loop | host `~/.hermes`, dashboard **:9119**, CLI `hermes` | native venv (Python 3.11) |
| **Cockpit** | Space Agent "Mission Control" — embeds every engine | host `~/Desktop/SPACEAGENT`, **:3000** | node process |
| **Fleet 1** | OpenClaw main gateway (+5 sub-agents, Docker control) | **:18789** (embed proxy **:18799**) | Docker `openclaw-main` |
| **Fleet 2** | OpenClaw experiment gateway (different free models) | **:18790** (embed proxy **:18800**) | Docker `openclaw-experiment` |
| Worker | Agent Zero (heavy coding/shell/browser) | **:8080** (CSRF/embed proxy **:8081**) | Docker `agent-zero` |

## Brain config
- Hermes runs on **DeepSeek v4 pro** (`~/.hermes/.env` = `DEEPSEEK_API_KEY`, `~/.hermes/config.yaml` = model/provider).
- Verified thinking end-to-end (one-shot prompt returned correctly).
- **To switch later:** add `OPENROUTER_API_KEY` to `~/.hermes/.env`, run `hermes model`, pick e.g.
  `nousresearch/hermes-3-llama-3.1-405b` (the actual Nous model) or `deepseek/deepseek-v4-pro`.
- Self-learning loop is native to hermes-agent (it distills successful workflows into new skills).

## Fleet orchestration — the unique, demoable capability
Hermes doesn't just *sit beside* the engines — it **commands** them. Wired via:
- **`fleet-control` skill** (`~/.hermes/skills/fleet/fleet-control/SKILL.md`) — teaches Hermes the
  engines, their endpoints, and exactly how to drive each. Plus a Mission Control identity in
  `~/.hermes/SOUL.md`, so Hermes knows it's the orchestrator in every session.
- **`fleet` command** (`~/Desktop/SPACEAGENT/bin/fleet.sh`, on PATH as `fleet`):
  - `fleet status` — live health of every engine.
  - `fleet ask <f1|f2> [agent] "<msg>"` — one-shot delegation to a fleet sub-agent.
  - `fleet research "<topic>"` — **the signature move**: dispatches the topic to **both fleets'
    `scout` agents in parallel**, collects both reports, then has **Hermes cross-synthesize** them
    into one brief (consensus / unique findings / conflicts it adjudicates / confidence + gaps).
    Saved to `~/Desktop/fleet-reports/<timestamp>.md`.
- **Why it's not just a wrapper:** Fleet 1 and Fleet 2 run **different free models** on purpose,
  so dispatching the same task to both yields an **ensemble** — two independent takes that the
  orchestrator reconciles, not redundant copies. One brain over a model-diverse swarm.
- **Rebuild the cockpit:** Hermes can edit the Space Agent spaces (file-driven; a watchdog
  re-indexes on write) under `customware/L2/user/spaces/` — so it reshapes its own UI.
- **★ Publish to cockpit (the full loop):** `fleet research` ends by calling `fleet publish`
  (`bin/fleet-publish.py`), which renders the brief into a **brand-new Space** (`fleet-brief-<ts>`)
  using the cockpit's native markdown renderer (`space.utils.markdown.render`). So the loop is:
  **fleet works → Hermes synthesizes → a new Space appears in Mission Control showing the brief.**
  Verified end-to-end (the `/api/file_list` the frontend uses returns the new space).

## Fleet models & keys — DeepSeek direct (the reliable backbone)
- Research runs on **DeepSeek's own API** (`api.deepseek.com`), which has no harsh rate limits:
  **Fleet 1 → `deepseek/deepseek-v4-flash`** (fast), **Fleet 2 → `deepseek/deepseek-v4-pro`** (deep)
  = a genuinely model-diverse, reliable ensemble.
- Per-fleet DeepSeek keys: Fleet 1 → `openclaw-official/.env` (`DEEPSEEK_API_KEY`), Fleet 2 →
  `.env.experiment`. Models registered in each fleet's `config*/openclaw.json` `agents.defaults.models`
  allowlist (OpenClaw rejects un-registered model overrides). Change a key = edit env + `docker compose
  up -d --force-recreate openclaw openclaw-experiment`.
- **Why `infer model run`, not `agent`:** `fleet research` dispatches a *raw model completion*
  (`openclaw infer model run --model … --prompt …`), NOT the full agent loop. The agent loop fires
  extra free utility-model calls for tool-routing that hit OpenRouter free-tier 429s; the raw
  completion goes straight to DeepSeek and is reliable. (`fleet ask` still uses the agent for
  tool-capable delegation.)
- OpenRouter keys (`OPENROUTER_API_KEY` in the same env files) are kept for the sub-agents' default
  models, but they're a low-balance shared account → 429 under load, so research no longer relies on them.

## How to open it
1. Chrome → **http://127.0.0.1:3000** → open the **"Hermes · Mission Control"** space (4 live panels:
   Hermes + OpenClaw F1 + OpenClaw F2 + Agent Zero). **Record on the host at `http://127.0.0.1:3000`
   (plain http)** — all panels render there. (Through an https tunnel the panels go blank: mixed-content
   blocking + `127.0.0.1` resolving to the viewer's own machine.)
2. Hermes dashboard alone → **http://127.0.0.1:9119**.
3. OpenClaw dashboard token: `docker exec openclaw-main node openclaw.mjs dashboard --no-open`.

## Start / restart (durability)
Docker engines auto-restart on boot (`restart: unless-stopped`). The host processes (proxies, Hermes
dashboard, cockpit) do **not** — bring them back with one command:
```
~/Desktop/SPACEAGENT/bin/start-hermes-stack.sh
```
**Boot autostart is INSTALLED** — a `@reboot` cron line runs `bin/boot-hermes-stack.sh`, which
waits for Docker + the OpenClaw gateways, fixes PATH (nvm `node` + `~/.local/bin/hermes`, since
cron's env is minimal), then hands off to `start-hermes-stack.sh`. So after any reboot the cockpit,
Hermes dashboard, and embed proxies come back on their own. Boot log: `~/hermes-boot.log`.
Proxies only: `~/Desktop/SPACEAGENT/bin/start-proxies.sh`.

## The embedding fix (the interesting engineering bit)
OpenClaw refused iframing (`X-Frame-Options: DENY` + CSP `frame-ancestors 'none'`) **and** its
dashboard is WebSocket-driven. The rebuilt `~/Desktop/SPACEAGENT/bin/openclaw-proxy.mjs` strips the
frame headers, **forwards the WebSocket upgrade**, and rewrites `Origin` so OpenClaw's allowedOrigins
check passes — no gateway config change. Agent Zero embeds via `agent-zero-proxy.mjs` (:8081), which
injects `Origin` so its CSRF check passes.

## Honest gaps / notes
- Hermes runs on DeepSeek today; the *actual* Nous Hermes model needs the new OpenRouter key.
- Each OpenClaw "fleet" now has its **own OpenRouter key** and 5 sub-agents (main/scout/forge/
  maker/scribe) on a model-diverse free set; the 15–30 worker fleets are **not yet generated/
  right-sized** — free-tier model saturation makes big fleets demo-scale, not real concurrency.
- Host processes are nohup (not systemd yet) — durable via the start script, not yet auto-on-boot.
- **Never expose / commit:** `~/.hermes/.env`, OpenClaw `config/` tokens, panel `#token=` URLs,
  DeepSeek/any API keys.

## Walkthrough (what the stack demonstrates)
1. `fleet status` (or `docker ps`) — every engine healthy in one glance.
2. Mission Control (:3000) — all engines live in one cockpit, one browser.
3. **The signature loop:** `fleet research "<topic>"` fans the topic out to two model-diverse
   fleets in parallel, then Hermes synthesizes both into one brief (saved to
   `~/Desktop/fleet-reports/`) with consensus / conflict sections. This is the differentiator.
4. Hermes itself (DeepSeek brain) + its dashboard (:9119) + the self-learning loop.
5. The architecture: host orchestrator → Docker fleet via CLI + localhost (one brain, many engines).
6. The engineering highlight: the OpenClaw WebSocket/iframe embed-proxy fix.
