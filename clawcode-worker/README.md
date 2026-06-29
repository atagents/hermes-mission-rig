# Claw Code Worker

Dedicated Docker worker for running the upstream `claw-code` CLI against the isolated `CLAWCODEWORK/` mount.

Design choices:

- CLI-first worker, not a browser-first dashboard
- mounted writable area only: `CLAWCODEWORK/`
- separate home/config volume for `claw` sessions and local settings
- intended to be orchestrated by `openclaw-experiment` or host scripts

Notes:

- The upstream repo exposes a `claw` CLI binary and a lightweight server library, but not a polished standalone Web UI out of the box.
- This worker keeps the runtime alive so you can use `docker exec` or helper scripts to run prompts, shells, or future wrapper APIs.
- The worker expects its dedicated OpenRouter key via `openclaw-official/.env.experiment`.
- Default model policy in this repo:
  - primary: `qwen/qwen3.6-plus:free`
  - fallbacks: `qwen/qwen3-coder:free`, `stepfun/step-3.5-flash:free`
- You can inspect that policy with `scripts/clawcodework.sh models` and override per run with `scripts/clawcodework.sh prompt-model ...`.
