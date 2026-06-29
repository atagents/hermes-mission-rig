#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"

echo "=== Hermes · Mission Control — Stop (fleet layer) ==="

echo ""
echo "Stopping the OpenClaw fleet..."
cd "$ROOT/openclaw-official"
docker compose down 2>/dev/null || true

echo ""
echo "=== Fleet stopped ==="
