#!/usr/bin/env bash
#
# update-openclaw.sh — safe, repeatable OpenClaw fleet updater.
#
# Why this exists: bumping OpenClaw by hand is fiddly and the Docker build
# breaks on flaky networks. This script encodes the gotchas we hit:
#   * the fleet image MUST build with --network=host (Docker's bridge DNS
#     fails on this box → "Could not resolve deb.debian.org" / npm hangs).
#   * recreate experiment FIRST, validate health, THEN main.
#   * the gateway token is ${OPENCLAW_GATEWAY_TOKEN} from .env, so a recreate
#     keeps the SAME token → the cockpit #token= tiles stay live (no re-sync).
#   * always pin a STABLE release (skip -beta/-rc).
#   * keep openclaw-fleet:prev so we can roll back instantly.
#
# Usage:
#   ./update-openclaw.sh            # update to latest STABLE if newer
#   ./update-openclaw.sh --check    # just report current vs latest, change nothing
#   ./update-openclaw.sh VERSION    # pin a specific version, e.g. 2026.6.9
#   ./update-openclaw.sh --rollback # revert Dockerfile + image to the previous build
#
set -euo pipefail

cd "$(dirname "$(readlink -f "$0")")"   # openclaw-official/
DOCKERFILE="Dockerfile"
IMAGE="openclaw-fleet:latest"
PREV_IMAGE="openclaw-fleet:prev"
BASE_REPO="ghcr.io/openclaw/openclaw"
SVC_EXPERIMENT="openclaw-experiment"   # compose service -> container openclaw-experiment
SVC_MAIN="openclaw"                    # compose service -> container openclaw-main

log()  { printf '\033[36m[update]\033[0m %s\n' "$*"; }
ok()   { printf '\033[32m[ ok ]\033[0m %s\n' "$*"; }
warn() { printf '\033[33m[warn]\033[0m %s\n' "$*"; }
die()  { printf '\033[31m[fail]\033[0m %s\n' "$*" >&2; exit 1; }

current_from() { grep -oE "${BASE_REPO}:[^ ]+" "$DOCKERFILE" | head -1 | cut -d: -f2-; }

latest_stable() {
  # newest non-prerelease tag (skip *-beta.* / *-rc.*) via the GitHub API
  gh api "repos/openclaw/openclaw/releases?per_page=20" 2>/dev/null \
    | python3 -c "import sys,json
rs=[r for r in json.load(sys.stdin) if not r.get('prerelease')]
print(rs[0]['tag_name'].lstrip('v') if rs else '')" 2>/dev/null
}

# ---- rollback -------------------------------------------------------------
if [[ "${1:-}" == "--rollback" ]]; then
  docker image inspect "$PREV_IMAGE" >/dev/null 2>&1 || die "no $PREV_IMAGE to roll back to."
  [[ -f "${DOCKERFILE}.prev" ]] && cp "${DOCKERFILE}.prev" "$DOCKERFILE" && log "restored ${DOCKERFILE}.prev"
  docker tag "$PREV_IMAGE" "$IMAGE"
  log "recreating fleet from previous image..."
  docker compose up -d --force-recreate --no-build "$SVC_EXPERIMENT" "$SVC_MAIN"
  ok "rolled back to previous build."
  exit 0
fi

CUR="$(current_from)"
log "current fleet base: ${BASE_REPO}:${CUR}"

if [[ "${1:-}" =~ ^[0-9] ]]; then
  TARGET="$1"; log "pinned target: $TARGET"
else
  log "querying latest STABLE release..."
  TARGET="$(latest_stable)"
  [[ -n "$TARGET" ]] || die "could not resolve latest release (is 'gh' authed? try: gh auth status)"
  log "latest stable: $TARGET"
fi

if [[ "${1:-}" == "--check" ]]; then
  [[ "$CUR" == "$TARGET" ]] && ok "already on the latest stable ($CUR)." || warn "update available: $CUR -> $TARGET"
  exit 0
fi

if [[ "$CUR" == "$TARGET" ]]; then
  ok "already on $CUR — nothing to do. (use a VERSION arg to force a rebuild)"
  exit 0
fi

# ---- 1. snapshot for rollback --------------------------------------------
cp "$DOCKERFILE" "${DOCKERFILE}.prev"
if docker image inspect "$IMAGE" >/dev/null 2>&1; then
  docker tag "$IMAGE" "$PREV_IMAGE"; log "tagged current image as $PREV_IMAGE (rollback point)"
fi

# ---- 2. bump the FROM line ------------------------------------------------
sed -i -E "s|(${BASE_REPO}):[^ ]+|\1:${TARGET}|" "$DOCKERFILE"
grep -q "${BASE_REPO}:${TARGET}" "$DOCKERFILE" || die "failed to bump Dockerfile FROM line."
ok "Dockerfile -> ${BASE_REPO}:${TARGET}"

# ---- 3. build (MUST be --network=host on this box) ------------------------
log "building $IMAGE on the $TARGET base (--network=host)..."
docker build --network=host -t "$IMAGE" -f "$DOCKERFILE" . \
  || die "build failed. Dockerfile reverted? run: cp ${DOCKERFILE}.prev ${DOCKERFILE}"
ok "image built."

# ---- 4. recreate experiment first, then main (health-gated) --------------
wait_healthy() { # $1 = container name
  local c="$1" i
  for i in $(seq 1 24); do
    local st; st="$(docker ps --filter "name=^${c}$" --format '{{.Status}}')"
    [[ "$st" == *healthy* ]] && { ok "$c healthy"; return 0; }
    [[ "$st" == *Restarting* || -z "$st" ]] && { warn "$c not running ($st)"; }
    sleep 5
  done
  return 1
}

for pair in "$SVC_EXPERIMENT:openclaw-experiment" "$SVC_MAIN:openclaw-main"; do
  svc="${pair%%:*}"; cnt="${pair##*:}"
  log "recreating $cnt..."
  docker compose up -d --force-recreate --no-build "$svc"
  if ! wait_healthy "$cnt"; then
    warn "$cnt did not go healthy in time. Logs:"; docker logs --tail 30 "$cnt" 2>&1 | tail -30
    die "ABORTED after $cnt. Roll back with: $0 --rollback"
  fi
  ver="$(docker exec "$cnt" openclaw --version 2>/dev/null | head -1)"
  ok "$cnt up on: ${ver:-unknown}"
done

# ---- 5. verify gateways reachable (cockpit tiles) ------------------------
log "verifying gateway reachability (cockpit tiles use these)..."
for p in 18789 18790 18799; do
  code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 4 "http://127.0.0.1:${p}/" 2>/dev/null || echo 000)"
  [[ "$code" =~ ^(200|401|426)$ ]] && ok ":$p -> $code (up)" || warn ":$p -> $code (check this)"
done

ok "fleet updated to $TARGET. Token unchanged (.env) -> cockpit tiles stay live."
log "rollback any time with: $0 --rollback"
