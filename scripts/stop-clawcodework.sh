#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"

echo "=== CLAWCODEWORK Stop ==="

cd "$ROOT/openclaw-official"
docker-compose -f docker-compose.yml -f docker-compose.clawcode.yml stop clawcode-worker 2>/dev/null || true

docker ps -a --format '{{.Names}}' --filter 'name=openclaw-experiment' \
  | python3 -c 'import subprocess, sys; names=[line.strip() for line in sys.stdin if line.strip()]; [subprocess.run(["docker","stop",name], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL) for name in names]'

echo ""
echo "=== Done ==="
