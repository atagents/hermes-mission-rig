#!/usr/bin/env bash
# Seed config-experiment agent dirs with models.json only (no sessions from production).
# Run from repo root: bash scripts/init-openclaw-experiment.sh

set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/openclaw-official/config/agents/main/agent/models.json"
DST_ROOT="$ROOT/openclaw-official/config-experiment"

if [[ ! -f "$SRC" ]]; then
  echo "Missing source models.json: $SRC" >&2
  exit 1
fi

for id in main forge scribe; do
  dir="$DST_ROOT/agents/$id/agent"
  mkdir -p "$dir"
  cp -f "$SRC" "$dir/models.json"
  echo "Wrote $dir/models.json"
done

mkdir -p "$DST_ROOT/agents/main/sessions" \
  "$DST_ROOT/agents/forge/sessions" \
  "$DST_ROOT/agents/scribe/sessions" \
  "$DST_ROOT/subagents" \
  "$DST_ROOT/canvas" \
  "$DST_ROOT/cron" \
  "$DST_ROOT/logs" \
  "$DST_ROOT/devices" \
  "$DST_ROOT/identity"

echo "Done. Start experiment: cd openclaw-official && docker-compose up -d openclaw-experiment"
