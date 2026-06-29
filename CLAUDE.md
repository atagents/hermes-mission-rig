# Project rules — Hermes · Mission Control

Operational rules for this repo + the live stack on the box. See `AGENTS.md` for
the broader architecture; this file is the **gotchas + how-to** for things that
have bitten us.

## Updating OpenClaw (the fleet) — ALWAYS use the script

Manual OpenClaw updates are error-prone (Docker DNS, live-fleet recreate, the
cockpit token coupling). Don't hand-roll it — run:

```bash
cd openclaw-official
./update-openclaw.sh --check      # what's current vs latest stable
./update-openclaw.sh              # update to latest STABLE (skips -beta)
./update-openclaw.sh 2026.6.9     # pin a specific version
./update-openclaw.sh --rollback   # revert Dockerfile + image to previous build
```

What the script encodes (and what to remember if you ever do it by hand):

1. **Build with `--network=host`.** Docker's bridge DNS fails on this box —
   plain `docker build` dies with `Could not resolve deb.debian.org` and npm
   hangs (we lost ~2h to this). `--network=host` uses the working host network.
2. **Recreate `openclaw-experiment` first, validate health, then `openclaw`
   (main).** Never recreate both blind.
3. **The gateway token is `${OPENCLAW_GATEWAY_TOKEN}` from `openclaw-official/.env`.**
   A recreate keeps the SAME token, so the SPACEAGENT cockpit `#token=` tiles
   stay live — **no re-sync needed** *as long as you don't rotate the token*.
   (If you ever rotate it, you must also update the hardcoded `#token=` in the
   cockpit panel YAMLs or the embedded tiles go blank.)
4. **Stable only.** Skip `-beta` / `-rc` releases for the live fleet.
5. **Rollback is one command** — the script tags the old image `openclaw-fleet:prev`
   and snapshots `Dockerfile.prev` before changing anything.

The live containers run `openclaw-fleet:latest`, built from
`openclaw-official/Dockerfile` (`FROM ghcr.io/openclaw/openclaw:<version>` +
docker-cli/gh/jq/ffmpeg + npm globals + repo skills). Both `openclaw` (→
`openclaw-main`) and `openclaw-experiment` services use that one image.

## ClawBench (agent benchmarking) — version-drift caveat

`clawbench run` spawns its own OpenClaw gateway and is **sensitive to the
OpenClaw base version**. A real scored run needs the image built on ClawBench's
*pinned* OpenClaw sha; building on the fleet's current version causes a
gateway-token handshake mismatch (`unauthorized: gateway token mismatch`) and a
floor score. The free `clawbench diagnose <profile>` (config fingerprint) works
on any base and costs nothing — use it for quick checks. Vendored tooling +
notes live under `tools/grounded-research/` and `research/`.

### Eval is DECOUPLED from updates — do not re-benchmark every release

OpenClaw ships every few days. **Update the fleet freely** (cheap, scripted via
`update-openclaw.sh`); do **NOT** gate updates on a benchmark or run ClawBench on
every bump — eval is heavy (multi-GB build, API credits, browser deps) and
version-sensitive, so per-release benchmarking is impractical.

**A scored run is NOT a `docker run … clawbench run` one-liner.** We confirmed
empirically (6 attempts, incl. rebuilding on ClawBench's own pinned `2026.4.26`
base): the harness client's control-UI auth handshake cannot be satisfied via a
hand-rolled `docker run` — device-identity ON → `gateway token mismatch`;
device-identity OFF → `control ui requires … localhost secure context`; no
`--network=host` → can't reach the spawned gateway at all. It fails the same way
on its *own* pinned base, so raw `docker run` is simply the wrong entrypoint.
**Scored runs go through the maintainers' eval wrappers** —
`clawbench/scripts/container_lane_eval.sh` / `clawbench/scripts/k8s/deploy.sh` —
which set up the gateway secure-context the raw invocation lacks. That harness
(its own setup, likely k8s) is the starting point for a real number.

Treat eval as an **occasional, deliberate checkpoint**, not a CI step:
- Pick a cadence (e.g. monthly, or before a buyer demo / a major version jump),
  not per-release.
- Run it as its own task on a **pinned** ClawBench base (a *reference*
  measurement — it is NOT your live fleet's exact version, and that's fine).
- Between checkpoints, `clawbench diagnose` (free, any base) is enough to
  fingerprint config changes.
- Record which OpenClaw version a score belongs to; scores from different
  versions are different populations — never compare across a version bump.

## Git hygiene

Pull + **rebase** before pushing. Never commit secrets — tokens live only in
git-ignored `.env` files.
