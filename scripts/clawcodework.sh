#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CONTAINER="clawcode-worker"
WORKDIR="/work"

usage() {
  cat <<'EOF'
Usage:
  scripts/clawcodework.sh shell [subdir]
  scripts/clawcodework.sh prompt [subdir] -- <prompt text>
  scripts/clawcodework.sh prompt-model <model> [subdir] -- <prompt text>
  scripts/clawcodework.sh init <project-name>
  scripts/clawcodework.sh models
  scripts/clawcodework.sh status

Examples:
  scripts/clawcodework.sh shell
  scripts/clawcodework.sh shell react-dashboard-spike
  scripts/clawcodework.sh init freelance-api-prototype
  scripts/clawcodework.sh prompt freelance-api-prototype -- "Create a FastAPI starter app with tests."
  scripts/clawcodework.sh prompt-model qwen/qwen3-coder:free freelance-api-prototype -- "Refactor this API client."
EOF
}

require_container() {
  if ! docker inspect "$CONTAINER" >/dev/null 2>&1; then
    echo "Container '$CONTAINER' is not running. Start it with: $ROOT/scripts/start-clawcodework.sh" >&2
    exit 1
  fi
}

container_primary_model() {
  docker exec "$CONTAINER" bash -lc 'printf "%s" "${CLAWCODE_PRIMARY_MODEL:-qwen/qwen3.6-plus:free}"'
}

container_fallback_models() {
  docker exec "$CONTAINER" bash -lc 'printf "%s" "${CLAWCODE_FALLBACK_MODELS:-qwen/qwen3-coder:free,stepfun/step-3.5-flash:free}"'
}

run_prompt_with_model() {
  local model="$1"
  local target="$2"
  local prompt="$3"
  docker exec -i "$CONTAINER" bash -lc "cd \"$target\" && claw --model \"$model\" prompt $(printf '%q' "$prompt")"
}

command="${1:-}"
case "$command" in
  shell)
    require_container
    subdir="${2:-}"
    if [[ -n "$subdir" ]]; then
      docker exec -it "$CONTAINER" bash -lc "cd \"$WORKDIR/$subdir\" && exec bash"
    else
      docker exec -it "$CONTAINER" bash -lc "cd \"$WORKDIR\" && exec bash"
    fi
    ;;
  prompt)
    require_container
    subdir="${2:-}"
    shift 2 || true
    if [[ "${1:-}" != "--" ]]; then
      usage
      exit 1
    fi
    shift
    if [[ $# -eq 0 ]]; then
      echo "Missing prompt text." >&2
      exit 1
    fi
    prompt="$*"
    target="$WORKDIR"
    if [[ -n "$subdir" ]]; then
      target="$WORKDIR/$subdir"
    fi
    primary="$(container_primary_model)"
    fallbacks="$(container_fallback_models)"

    echo "Using primary model: $primary"
    if run_prompt_with_model "$primary" "$target" "$prompt"; then
      exit 0
    fi

    IFS=',' read -r -a fallback_array <<< "$fallbacks"
    for fallback in "${fallback_array[@]}"; do
      fallback="$(echo "$fallback" | xargs)"
      [[ -z "$fallback" ]] && continue
      echo "Primary failed. Trying fallback: $fallback" >&2
      if run_prompt_with_model "$fallback" "$target" "$prompt"; then
        exit 0
      fi
    done

    echo "All configured models failed." >&2
    exit 1
    ;;
  prompt-model)
    require_container
    model="${2:-}"
    if [[ -z "$model" ]]; then
      echo "Missing model id." >&2
      exit 1
    fi
    shift 2 || true
    subdir=""
    if [[ "${1:-}" != "--" ]]; then
      subdir="${1:-}"
      shift || true
    fi
    if [[ "${1:-}" != "--" ]]; then
      usage
      exit 1
    fi
    shift
    if [[ $# -eq 0 ]]; then
      echo "Missing prompt text." >&2
      exit 1
    fi
    prompt="$*"
    target="$WORKDIR"
    if [[ -n "$subdir" ]]; then
      target="$WORKDIR/$subdir"
    fi
    run_prompt_with_model "$model" "$target" "$prompt"
    ;;
  init)
    project="${2:-}"
    if [[ -z "$project" ]]; then
      echo "Missing project name." >&2
      exit 1
    fi
    mkdir -p "$ROOT/CLAWCODEWORK/$project"
    echo "Created: $ROOT/CLAWCODEWORK/$project"
    ;;
  models)
    require_container
    echo "Primary:   $(container_primary_model)"
    echo "Fallbacks: $(container_fallback_models)"
    echo "Manual switch inside REPL: /model <model-id>"
    echo "One-shot override: scripts/clawcodework.sh prompt-model <model-id> [subdir] -- <prompt>"
    ;;
  status)
    if docker inspect "$CONTAINER" >/dev/null 2>&1; then
      docker ps --filter "name=$CONTAINER" --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}"
    else
      echo "clawcode-worker is not running"
    fi
    ;;
  *)
    usage
    exit 1
    ;;
esac
