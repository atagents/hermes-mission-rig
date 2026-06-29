#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"

echo "=== Hermes · Mission Control — Start (fleet layer) ==="

if ! docker info >/dev/null 2>&1; then
  echo "ERROR: Docker is not running. Start it with: sudo systemctl start docker"
  exit 1
fi

echo ""
echo "[1/2] Building and starting the OpenClaw fleet (Fleet 1 + Fleet 2)..."
cd "$ROOT/openclaw-official"
if [ ! -f .env ]; then
  echo "WARNING: openclaw-official/.env not found. Copy the example and fill it in:"
  echo "  cp openclaw-official/.env.example openclaw-official/.env"
fi
docker compose up -d --build

echo ""
echo "[2/2] Waiting for the gateways to come up..."
for i in $(seq 1 30); do
  OC_UP=$(docker inspect --format='{{.State.Running}}' openclaw-main 2>/dev/null || echo "false")
  OC_EXP=$(docker inspect --format='{{.State.Running}}' openclaw-experiment 2>/dev/null || echo "false")
  if [ "$OC_UP" = "true" ] && [ "$OC_EXP" = "true" ]; then
    echo "  Fleet running."
    break
  fi
  if [ "$i" -eq 30 ]; then
    echo "  Timed out waiting for the fleet. Check: docker ps"
    break
  fi
  sleep 2
done

echo ""
echo "Dashboards:"
echo "  OpenClaw main:       http://127.0.0.1:18789"
echo "  OpenClaw experiment: http://127.0.0.1:18790"
echo "  (tokenized URL: docker exec openclaw-main node openclaw.mjs dashboard --no-open)"
echo ""
echo "Note: the full stack (Hermes orchestrator + cockpit + embed proxies) lives"
echo "outside this repo and is started by ~/Desktop/SPACEAGENT/bin/start-hermes-stack.sh."
echo ""
echo "=== Fleet started ==="
