#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"

echo "=== CLAWCODEWORK Start ==="

if ! docker info >/dev/null 2>&1; then
  echo "ERROR: Docker is not running. Start it with: sudo systemctl start docker"
  exit 1
fi

if [ ! -f "$ROOT/openclaw-official/.env.experiment" ]; then
  echo "ERROR: openclaw-official/.env.experiment not found."
  echo "Create it with your dedicated OpenRouter key for OpenClaw experiment + ClawCode."
  exit 1
fi

mkdir -p "$ROOT/CLAWCODEWORK"

cd "$ROOT/openclaw-official"

EXPERIMENT_CONTAINER="$(
  docker ps -a --format '{{.Names}}' --filter 'name=openclaw-experiment' \
    | python3 -c 'import sys; names=[line.strip() for line in sys.stdin if line.strip()]; exact=[n for n in names if n=="openclaw-experiment"]; print((exact or names or [""])[0])'
)"

if [[ -n "$EXPERIMENT_CONTAINER" ]]; then
  docker start "$EXPERIMENT_CONTAINER" >/dev/null 2>&1 || true
else
  docker-compose up -d openclaw-experiment
fi

docker-compose -f docker-compose.yml -f docker-compose.clawcode.yml up -d --build clawcode-worker

echo ""
echo "Worker started."
echo "  OpenClaw experiment: http://127.0.0.1:18790"
echo "  ClawCode work dir:   $ROOT/CLAWCODEWORK"
echo "  Enter worker shell:  $ROOT/scripts/clawcodework.sh shell"
echo ""
echo "=== Done ==="
