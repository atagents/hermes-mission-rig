#!/usr/bin/env bash
set -euo pipefail

echo "=== Hermes · Mission Control — Status (fleet layer) ==="

http_get() {
  python3 - "$1" <<'PY'
import sys
from urllib.request import urlopen
from urllib.error import URLError
url = sys.argv[1]
try:
    with urlopen(url, timeout=3) as r:
        print(r.read().decode("utf-8", "replace"))
except URLError:
    pass
PY
}

echo ""
echo "--- Docker Containers ---"
docker ps --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}" \
  --filter "name=openclaw-main" \
  --filter "name=openclaw-experiment" \
  --filter "name=clawcode-worker"

echo ""
echo "--- Health Checks ---"
OC_HEALTH=$(http_get http://127.0.0.1:18789/healthz)
echo "  OpenClaw main (18789):       ${OC_HEALTH:-'{\"ok\":false}'}"
OC_EXP=$(http_get http://127.0.0.1:18790/healthz)
echo "  OpenClaw experiment (18790): ${OC_EXP:-'{\"ok\":false}'}"

echo ""
echo "--- OpenClaw Model ---"
MODEL_STATUS=$(docker exec openclaw-main node openclaw.mjs models status 2>/dev/null || true)
if [[ -n "$MODEL_STATUS" ]]; then
  printf '%s\n' "$MODEL_STATUS" | head -5
else
  echo "  (container not running)"
fi

echo ""
echo "--- Dashboard URLs ---"
echo "  OpenClaw main:       http://127.0.0.1:18789/#token=<see openclaw-official/config/openclaw.json>"
echo "  OpenClaw experiment: http://127.0.0.1:18790/#token=<see openclaw-official/config-experiment/openclaw.json>"
echo "  Or: timeout 8 docker exec openclaw-main node openclaw.mjs dashboard --no-open"

if docker inspect clawcode-worker >/dev/null 2>&1; then
  CLAW_HEALTH=$(docker inspect --format='{{.State.Health.Status}}' clawcode-worker 2>/dev/null || echo "unknown")
  echo "  ClawCode worker: running (${CLAW_HEALTH})"
fi

echo ""
echo "=== End ==="
