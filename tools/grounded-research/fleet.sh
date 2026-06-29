#!/usr/bin/env bash
# ============================================================================
# fleet.sh — Hermes · Mission Control fleet orchestrator
# ----------------------------------------------------------------------------
# Hermes (the host-installed NousResearch hermes-agent orchestrator) uses this
# to COMMAND the Dockerized engine fleet and SYNTHESIZE the results.
#
# The unique capability it enables:
#   Hermes fans one research task out to TWO model-diverse OpenClaw fleets in
#   parallel, then cross-synthesizes both fleets' findings into one brief.
#   (Fleet 1 + Fleet 2 run different free models, so this is an ENSEMBLE — the
#   orchestrator gets two independent takes and reconciles them.)
#
# Engines:
#   Fleet 1  → openclaw-main        gateway :18789   (main/scout/forge/maker/scribe)
#   Fleet 2  → openclaw-experiment  gateway :18790   (different free models)
#   Agent Zero → container agent-zero (:8080 / proxy :8081)  heavy code/shell
#   Hermes brain → `hermes -z` (one-shot synthesis)
#
# Usage:
#   fleet.sh status                       Health of every engine
#   fleet.sh ask <f1|f2> [agent] "<msg>"  One-shot to a fleet sub-agent
#   fleet.sh research "<topic>"           Dual-fleet research → Hermes brief
#   fleet.sh reports                      List saved briefs
# ============================================================================
set -uo pipefail

OC1=openclaw-main          # Fleet 1 gateway (:18789)
OC2=openclaw-experiment    # Fleet 2 gateway (:18790)
HERMES_BIN="${HERMES_BIN:-$HOME/.local/bin/hermes}"
REPORTS_DIR="${REPORTS_DIR:-$HOME/Desktop/fleet-reports}"
DISPATCH_TIMEOUT="${DISPATCH_TIMEOUT:-300}"   # per-dispatch hard timeout (s)
DISPATCH_RETRIES="${DISPATCH_RETRIES:-1}"     # retries on HTTP 429 / timeout
RL_BACKOFF="${RL_BACKOFF:-30}"                # backoff between retries (s) — free-tier resets ~per-minute
FLEET_STAGGER="${FLEET_STAGGER:-8}"           # offset between the two parallel fleet launches (s)
DISPATCH_MODEL="${DISPATCH_MODEL:-}"          # optional model override (provider/model); empty = agent default
RESEARCH_MODEL="${RESEARCH_MODEL:-}"          # default research model override (free models 429 a lot)
RESEARCH_AGENT="${RESEARCH_AGENT:-main}"      # sub-agent for research (main routes cleaner than scout's browse loop)
RESEARCH_MODEL_F1="${RESEARCH_MODEL_F1:-deepseek/deepseek-v4-flash}"   # DeepSeek direct = no OpenRouter rate tier
RESEARCH_MODEL_F2="${RESEARCH_MODEL_F2:-deepseek/deepseek-v4-pro}"     # flash (fast) + pro (deep) = diverse + reliable

c_blue=$'\e[36m'; c_grn=$'\e[32m'; c_red=$'\e[31m'; c_dim=$'\e[2m'; c_off=$'\e[0m'

# --- extract the agent's visible reply from openclaw `agent --json` output ----
# Prints the reply text, or NOTHING if there is no usable visible text (so the
# caller can classify *why* — rate limit, timeout, empty).
_extract_reply() {
  python3 - "$1" <<'PY'
import sys, re, json
s = open(sys.argv[1]).read()
for field in ("finalAssistantVisibleText", "finalAssistantRawText"):
    m = re.search(r'"' + field + r'"\s*:\s*("(?:[^"\\]|\\.)*")', s)
    if m:
        v = json.loads(m.group(1))
        if v.strip():
            sys.stdout.write(v)
            break
PY
}

# --- dispatch <container> <agent> <message>  → prints reply text or ⚠ reason ---
# Retries on HTTP 429 / timeout (free-tier resets ~per-minute). On terminal
# failure it returns a clear ⚠ marker instead of a blank, so reports are honest.
dispatch() {
  local container="$1" agent="$2" msg="$3"
  local attempt=0 raw rc reply model_args=""
  [ -n "${DISPATCH_MODEL:-}" ] && model_args="--model $DISPATCH_MODEL"
  while : ; do
    raw=$(mktemp)
    timeout "$DISPATCH_TIMEOUT" docker exec "$container" \
      node openclaw.mjs agent --agent "$agent" --message "$msg" $model_args --json > "$raw" 2>/dev/null
    rc=$?
    reply=$(_extract_reply "$raw")
    if [ -n "$reply" ]; then rm -f "$raw"; printf '%s' "$reply"; return 0; fi
    # no usable reply — classify the failure
    if [ "$rc" -eq 124 ]; then
      if [ "$attempt" -lt "$DISPATCH_RETRIES" ]; then
        attempt=$((attempt+1)); rm -f "$raw"
        echo "  ↻ $container/$agent timed out — retry $attempt/$DISPATCH_RETRIES" >&2
        continue
      fi
      rm -f "$raw"; printf '⚠ no reply — dispatch timed out after %ss' "$DISPATCH_TIMEOUT"; return 0
    fi
    if grep -qiE '429|rate.?limit|FailoverError' "$raw"; then
      rm -f "$raw"
      if [ "$attempt" -lt "$DISPATCH_RETRIES" ]; then
        attempt=$((attempt+1))
        echo "  ↻ $container/$agent rate-limited (429) — backoff ${RL_BACKOFF}s, retry $attempt/$DISPATCH_RETRIES" >&2
        sleep "$RL_BACKOFF"; continue
      fi
      printf '⚠ no reply — OpenRouter free-tier rate limit (HTTP 429); quota exhausted'; return 0
    fi
    rm -f "$raw"; printf '⚠ no reply — engine returned no visible text'; return 0
  done
}

# --- raw model completion via `infer model run` --------------------------------
# No agent loop = no tool-routing through free models = reliable. This is the path
# `fleet research` uses. dispatch_infer <container> <model> <prompt> → reply or ⚠.
_extract_infer() {
  python3 - "$1" <<'PY'
import sys, re, json
s = open(sys.argv[1]).read()
m = re.search(r'"text"\s*:\s*("(?:[^"\\]|\\.)*")', s)
if m:
    v = json.loads(m.group(1))
    if v.strip():
        sys.stdout.write(v)
PY
}

dispatch_infer() {
  local container="$1" model="$2" prompt="$3"
  local attempt=0 raw rc reply
  while : ; do
    raw=$(mktemp)
    timeout "$DISPATCH_TIMEOUT" docker exec "$container" \
      node openclaw.mjs infer model run --model "$model" --prompt "$prompt" --json > "$raw" 2>/dev/null
    rc=$?
    reply=$(_extract_infer "$raw")
    if [ -n "$reply" ]; then rm -f "$raw"; printf '%s' "$reply"; return 0; fi
    if [ "$rc" -eq 124 ]; then
      if [ "$attempt" -lt "$DISPATCH_RETRIES" ]; then attempt=$((attempt+1)); rm -f "$raw"; continue; fi
      rm -f "$raw"; printf '⚠ no reply — completion timed out after %ss' "$DISPATCH_TIMEOUT"; return 0
    fi
    if grep -qiE '429|rate.?limit|FailoverError|insufficient' "$raw"; then
      rm -f "$raw"
      if [ "$attempt" -lt "$DISPATCH_RETRIES" ]; then attempt=$((attempt+1)); sleep "$RL_BACKOFF"; continue; fi
      printf '⚠ no reply — provider rate limit / error (429)'; return 0
    fi
    rm -f "$raw"; printf '⚠ no reply — model returned no text'; return 0
  done
}

cmd_status() {
  echo "${c_blue}⬡ HERMES · MISSION CONTROL — fleet status${c_off}"
  echo "${c_dim}$(date -u '+%Y-%m-%d %H:%M:%SZ')${c_off}"
  echo
  printf '%-22s %-10s %s\n' "ENGINE" "STATE" "DETAIL"
  printf '%-22s %-10s %s\n' "------" "-----" "------"
  # Docker engines
  for row in "openclaw-main|Fleet 1 :18789" "openclaw-experiment|Fleet 2 :18790" "agent-zero|Agent Zero :8080"; do
    name="${row%%|*}"; detail="${row##*|}"
    if docker ps --format '{{.Names}}' | grep -qx "$name"; then
      st=$(docker inspect -f '{{.State.Status}}' "$name" 2>/dev/null)
      printf '%-22s %b%-10s%b %s\n' "$name" "$c_grn" "$st" "$c_off" "$detail"
    else
      printf '%-22s %b%-10s%b %s\n' "$name" "$c_red" "down" "$c_off" "$detail"
    fi
  done
  # Host services
  for row in "9119|Hermes dashboard" "3000|Space Agent cockpit" "8081|Agent Zero proxy"; do
    port="${row%%|*}"; detail="${row##*|}"
    if ss -tlnp 2>/dev/null | grep -q ":$port "; then
      printf '%-22s %b%-10s%b %s\n' "host:$port" "$c_grn" "listening" "$c_off" "$detail"
    else
      printf '%-22s %b%-10s%b %s\n' "host:$port" "$c_red" "down" "$c_off" "$detail"
    fi
  done
  # OpenClaw sub-agent sandboxes
  echo; echo "${c_dim}active sub-agent sandboxes:${c_off}"
  docker ps --format '{{.Names}}' | grep '^openclaw-sbx-' | sed 's/^/  • /' || echo "  (none)"
}

cmd_ask() {
  local fleet="${1:-}" ; shift || true
  local agent msg container
  case "$fleet" in
    f1|fleet1|1) container=$OC1 ;;
    f2|fleet2|2) container=$OC2 ;;
    *) echo "usage: fleet.sh ask <f1|f2> [agent] \"<message>\"" >&2; return 2 ;;
  esac
  # optional agent arg (defaults to scout)
  if [ "$#" -ge 2 ]; then agent="$1"; shift; else agent="scout"; fi
  msg="$*"
  [ -z "$msg" ] && { echo "fleet.sh ask: empty message" >&2; return 2; }
  echo "${c_dim}→ $container / $agent${c_off}" >&2
  dispatch "$container" "$agent" "$msg"
}

cmd_research() {
  local topic="$*"
  [ -z "$topic" ] && { echo "usage: fleet.sh research \"<topic>\"" >&2; return 2; }
  local m1="${RESEARCH_MODEL_F1:-${RESEARCH_MODEL:-${DISPATCH_MODEL:-}}}"
  local m2="${RESEARCH_MODEL_F2:-${RESEARCH_MODEL:-${DISPATCH_MODEL:-}}}"
  echo "${c_dim}  (raw infer · F1=${m1:-default} · F2=${m2:-default})${c_off}" >&2
  mkdir -p "$REPORTS_DIR"
  local ts; ts=$(date -u '+%Y%m%dT%H%M%SZ')
  local out="$REPORTS_DIR/$ts.md"
  local f1raw f2raw; f1raw=$(mktemp); f2raw=$(mktemp)

  local brief="Research task. Investigate the following and report concrete, \
specific findings: facts, current state of the art, named tools/companies/numbers, \
trade-offs, and any risks. Be dense and cite specifics. Answer directly from your \
knowledge; do not browse the web. Topic: $topic"

  # Sequential by default: firing both fleets at once trips OpenRouter burst limits
  # and collides on sandbox-container spawns. Set FLEET_PARALLEL=1 to override.
  if [ -n "${FLEET_PARALLEL:-}" ]; then
    echo "${c_blue}⬡ Hermes → dispatching to BOTH fleets in parallel…${c_off}" >&2
    dispatch_infer "$OC1" "$m1" "$brief" > "$f1raw" &
    local p1=$!
    sleep "$FLEET_STAGGER"
    dispatch_infer "$OC2" "$m2" "$brief" > "$f2raw" &
    local p2=$!
    wait $p1; wait $p2
  else
    echo "${c_blue}⬡ Hermes → querying Fleet 1 ($m1)…${c_off}" >&2
    dispatch_infer "$OC1" "$m1" "$brief" > "$f1raw"
    [ "${FLEET_STAGGER:-0}" -gt 0 ] && sleep "$FLEET_STAGGER"
    echo "${c_blue}⬡ Hermes → querying Fleet 2 ($m2)…${c_off}" >&2
    dispatch_infer "$OC2" "$m2" "$brief" > "$f2raw"
  fi
  echo "${c_grn}✓ both fleets returned${c_off}" >&2

  local f1; f1=$(cat "$f1raw"); local f2; f2=$(cat "$f2raw")

  echo "${c_blue}⬡ Hermes → synthesizing ensemble brief…${c_off}" >&2
  local synth_prompt="You are Hermes, orchestrator of a multi-agent fleet. You dispatched \
the SAME research topic to two INDEPENDENT model-diverse agent fleets and received two \
separate reports. Cross-synthesize them into ONE intelligence brief. Structure:
1. Executive summary (3-4 sentences).
2. Consensus findings (what BOTH fleets agree on — highest confidence).
3. Unique findings (what only one fleet surfaced — flag which).
4. Conflicts / disagreements (and your adjudication).
5. Confidence & gaps (what to verify next).
Be concise and specific. Do not invent facts not present in the reports.

TOPIC: $topic

=== FLEET 1 REPORT (openclaw-main) ===
$f1

=== FLEET 2 REPORT (openclaw-experiment) ===
$f2"

  local synthesis
  synthesis=$("$HERMES_BIN" -z "$synth_prompt" 2>/dev/null) \
    || synthesis="[hermes synthesis failed — raw fleet reports preserved below]"

  {
    echo "# Fleet Research Brief"
    echo "_Topic: **$topic**_"
    echo "_Generated: $(date -u '+%Y-%m-%d %H:%M:%SZ') · Hermes · Mission Control_"
    echo
    echo "---"
    echo
    echo "## ⬡ Hermes Ensemble Synthesis"
    echo
    echo "$synthesis"
    echo
    echo "---"
    echo
    echo "## Fleet 1 — raw (openclaw-main · ${m1:-default})"
    echo
    echo "$f1"
    echo
    echo "## Fleet 2 — raw (openclaw-experiment · ${m2:-default})"
    echo
    echo "$f2"
  } > "$out"

  rm -f "$f1raw" "$f2raw"
  echo "${c_grn}✓ brief saved:${c_off} $out"

  # ★ publish the brief into the cockpit as a new Space
  echo "${c_blue}⬡ Hermes → publishing brief to the cockpit…${c_off}" >&2
  cmd_publish "$out" >&2 || echo "  (publish skipped)" >&2
  echo "$out"
}

SPACES_ROOT="${SPACES_ROOT:-$HOME/Desktop/SPACEAGENT/customware/L2/user/spaces}"
PUBLISH_PY="${PUBLISH_PY:-$HOME/Desktop/SPACEAGENT/bin/fleet-publish.py}"
RETRIEVE_PY="${RETRIEVE_PY:-$HOME/Desktop/SPACEAGENT/bin/fleet-retrieve.py}"
GATE_PY="${GATE_PY:-$HOME/Desktop/SPACEAGENT/bin/fleet-citation-gate.py}"
RETRIEVE_FETCH="${RETRIEVE_FETCH:-1}"   # 1 = also fetch page bodies (richer pack), 0 = snippets only

cmd_publish() {
  local brief="${1:-}"
  # default to the most recent brief
  if [ -z "$brief" ]; then
    brief=$(ls -1t "$REPORTS_DIR"/*.md 2>/dev/null | head -1)
  fi
  [ -z "$brief" ] || [ ! -f "$brief" ] && { echo "fleet.sh publish: no brief found (run: fleet research \"<topic>\")" >&2; return 2; }
  local space_id
  space_id=$(python3 "$PUBLISH_PY" "$brief" "$SPACES_ROOT") || { echo "publish failed" >&2; return 1; }
  echo "${c_grn}✓ published space:${c_off} $space_id"
  echo "  open the cockpit → http://127.0.0.1:3000 → space \"$space_id\" (watchdog auto-indexes)"
}

# --- GROUNDED research: decompose → web-retrieve → cite-only generation → -------
# auditor synthesis → deterministic citation gate → publish. Every figure traces
# to a retrieved source [S#]; unsourced numbers are quarantined, not asserted.
cmd_research_grounded() {
  local topic="$*"
  [ -z "$topic" ] && { echo "usage: fleet.sh research-grounded \"<topic>\"" >&2; return 2; }
  local m1="${RESEARCH_MODEL_F1:-${RESEARCH_MODEL:-}}"
  local m2="${RESEARCH_MODEL_F2:-${RESEARCH_MODEL:-}}"
  mkdir -p "$REPORTS_DIR"
  local ts; ts=$(date -u '+%Y%m%dT%H%M%SZ')
  local out="$REPORTS_DIR/${ts}-grounded.md"

  # 1) DECOMPOSE → searchable sub-questions
  echo "${c_blue}⬡ Hermes → decomposing topic into sub-questions…${c_off}" >&2
  local decomp subq_file; subq_file=$(mktemp)
  decomp=$(dispatch_infer "$OC1" "$m1" "Break this research topic into 5 to 7 specific, separately-searchable factual sub-questions that target concrete numbers, dates, named entities and primary sources. Output ONLY the questions, one per line, no numbering, no preamble. Topic: $topic")
  printf '%s\n' "$decomp" | grep -vE '^[[:space:]]*$|^⚠' | sed -E 's/^[0-9]+[.):][[:space:]]*//; s/^[-*][[:space:]]*//' | head -7 > "$subq_file"
  [ -s "$subq_file" ] || printf '%s\n' "$topic" > "$subq_file"
  echo "${c_dim}  sub-questions:${c_off}" >&2; sed 's/^/    • /' "$subq_file" >&2

  # 2) RETRIEVE → numbered evidence pack with sources
  local fetch_flag=""; [ "$RETRIEVE_FETCH" = 1 ] && fetch_flag="--fetch"
  echo "${c_blue}⬡ Hermes → retrieving sources (web search${fetch_flag:+ + fetch})…${c_off}" >&2
  local pack_json; pack_json=$(mktemp)
  python3 "$RETRIEVE_PY" $fetch_flag < "$subq_file" > "$pack_json" 2>/dev/null
  local nsrc; nsrc=$(python3 -c "import json,sys;print(json.load(open(sys.argv[1]))['n_sources'])" "$pack_json" 2>/dev/null || echo 0)
  if [ "${nsrc:-0}" -eq 0 ]; then
    echo "${c_red}✗ no sources retrieved — aborting grounded run (try fleet.sh research for the ungrounded path)${c_off}" >&2
    rm -f "$subq_file" "$pack_json"; return 1
  fi
  echo "${c_grn}✓ ${nsrc} sources retrieved${c_off}" >&2
  local pack_text; pack_text=$(python3 -c "import json,sys;print(json.load(open(sys.argv[1]))['pack_text'])" "$pack_json")

  # 3) GROUNDED generation on both fleets (cite-only)
  local gprompt="You are a research analyst. Using ONLY the EVIDENCE PACK below, write a dense, specific brief on the topic. RULES: (1) every figure, date, company name or quantitative claim MUST be immediately followed by its source tag, e.g. [S3]. (2) If the pack does not support a claim, OMIT it or write 'not in sources' — NEVER state a number, valuation, fine or date from your own memory. (3) Use only [S#] tags that exist in the pack; never invent a source. Structure: 1) Business model & revenue drivers 2) Top competitors 3) Key risks 4) What to diligence next.

EVIDENCE PACK (cite by [S#]):
$pack_text

TOPIC: $topic"
  local f1raw f2raw; f1raw=$(mktemp); f2raw=$(mktemp)
  echo "${c_blue}⬡ Hermes → Fleet 1 ($m1) [grounded]…${c_off}" >&2
  dispatch_infer "$OC1" "$m1" "$gprompt" > "$f1raw"
  [ "${FLEET_STAGGER:-0}" -gt 0 ] && sleep "$FLEET_STAGGER"
  echo "${c_blue}⬡ Hermes → Fleet 2 ($m2) [grounded]…${c_off}" >&2
  dispatch_infer "$OC2" "$m2" "$gprompt" > "$f2raw"
  echo "${c_grn}✓ both fleets returned${c_off}" >&2
  local f1 f2; f1=$(cat "$f1raw"); f2=$(cat "$f2raw")

  # 4) AUDITOR synthesis (citation-preserving)
  echo "${c_blue}⬡ Hermes → auditing + synthesizing…${c_off}" >&2
  local synth_prompt="You are Hermes auditing TWO grounded fleet reports that both cite the SAME evidence pack. Cross-synthesize into ONE brief. RULES: (a) carry the [S#] tag through on EVERY figure/date/name; (b) a CONSENSUS claim is one BOTH fleets grounded to the SAME [S#]; (c) NEVER upgrade an unsourced or 'not in sources' item into a stated fact; (d) if the two reports give different numbers for the same thing, show BOTH with their [S#] and label it UNRESOLVED — do not invent a reconciliation; (e) introduce NO figure that is not already [S#]-tagged below. Structure: Executive summary / Consensus findings (with [S#]) / Conflicts (with [S#], UNRESOLVED unless a source decides) / What to verify next.

TOPIC: $topic

=== FLEET 1 (grounded) ===
$f1

=== FLEET 2 (grounded) ===
$f2"
  local synthesis
  synthesis=$("$HERMES_BIN" -z "$synth_prompt" 2>/dev/null) || synthesis="[hermes synthesis failed — grounded fleet reports preserved below]"

  # 5) CITATION GATE — quarantine any figure not present in the sources
  echo "${c_blue}⬡ Hermes → citation gate…${c_off}" >&2
  local gated gerr; gated=$(mktemp); gerr=$(mktemp)
  printf '%s' "$synthesis" | python3 "$GATE_PY" --sources "$pack_json" > "$gated" 2>"$gerr"
  local ledger; ledger=$(grep '^LEDGER' "$gerr" | head -1)
  echo "${c_grn}✓ ${ledger:-citation gate done}${c_off}" >&2

  # 6) ASSEMBLE: synthesis (gated) + Sources + raw grounded fleet reports
  local sources_md; sources_md=$(python3 - "$pack_json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
for s in d["sources"]:
    site = (" · " + s["siteName"]) if s.get("siteName") else ""
    t = (s["title"][:90] or s["url"]).replace("[", "(").replace("]", ")")
    print(f"- **[{s['id']}]** [{t}]({s['url']}){site}")
PY
)
  {
    echo "# Fleet Research Brief (grounded)"
    echo "_Topic: **$topic**_"
    echo "_Generated: $(date -u '+%Y-%m-%d %H:%M:%SZ') · Hermes · Mission Control · web-grounded + citation-gated_"
    echo; echo "---"; echo
    echo "## ⬡ Hermes Ensemble Synthesis (sourced)"
    echo
    cat "$gated"
    echo; echo
    echo "## Sources"
    echo
    echo "$sources_md"
    echo; echo "---"; echo
    echo "## Fleet 1 — raw grounded (openclaw-main · ${m1:-default})"
    echo; echo "$f1"; echo
    echo "## Fleet 2 — raw grounded (openclaw-experiment · ${m2:-default})"
    echo; echo "$f2"
  } > "$out"

  rm -f "$f1raw" "$f2raw" "$subq_file" "$gated" "$gerr" "$pack_json"
  echo "${c_grn}✓ grounded brief saved:${c_off} $out"
  echo "${c_blue}⬡ Hermes → publishing to cockpit…${c_off}" >&2
  cmd_publish "$out" >&2 || echo "  (publish skipped)" >&2
  echo "$out"
}

# --- GROUNDED SWARM: decompose into N sub-questions, fan out N grounded -----------
# sub-question agents (SWARM_F1 on Fleet 1 + SWARM_F2 on Fleet 2) in parallel,
# then auditor synthesis + citation gate + publish. Default 3+3. Credit cost ≈
# (SWARM_F1+SWARM_F2 workers + 1 decompose + 1 synth) DeepSeek calls.
SWARM_F1="${SWARM_F1:-3}"   # grounded sub-question agents on Fleet 1 (flash)
SWARM_F2="${SWARM_F2:-3}"   # grounded sub-question agents on Fleet 2 (pro)

cmd_research_swarm() {
  local topic="$*"
  [ -z "$topic" ] && { echo "usage: fleet.sh research-swarm \"<topic>\"  (size via SWARM_F1/SWARM_F2, default 3+3)" >&2; return 2; }
  local m1="${RESEARCH_MODEL_F1:-${RESEARCH_MODEL:-}}"
  local m2="${RESEARCH_MODEL_F2:-${RESEARCH_MODEL:-}}"
  local nq=$((SWARM_F1 + SWARM_F2))
  mkdir -p "$REPORTS_DIR"
  local ts; ts=$(date -u '+%Y%m%dT%H%M%SZ')
  local out="$REPORTS_DIR/${ts}-swarm.md"

  # 1) DECOMPOSE into exactly nq sub-questions
  echo "${c_blue}⬡ Hermes → decomposing into $nq sub-questions (swarm ${SWARM_F1}+${SWARM_F2})…${c_off}" >&2
  local subq_file; subq_file=$(mktemp)
  dispatch_infer "$OC1" "$m1" "Break this research topic into EXACTLY $nq specific, separately-researchable sub-questions that together cover it well. Output ONLY the questions, one per line, no numbering, no preamble. Topic: $topic" \
    | grep -vE '^[[:space:]]*$|^⚠' | sed -E 's/^[0-9]+[.):][[:space:]]*//; s/^[-*][[:space:]]*//' | head -"$nq" > "$subq_file"
  while [ "$(wc -l < "$subq_file")" -lt "$nq" ]; do printf '%s\n' "$topic" >> "$subq_file"; done
  mapfile -t SUBQS < "$subq_file"

  # 2) RETRIEVE one shared evidence pack across all sub-questions
  local fetch_flag=""; [ "$RETRIEVE_FETCH" = 1 ] && fetch_flag="--fetch"
  echo "${c_blue}⬡ Hermes → retrieving shared evidence pack (web search${fetch_flag:+ + fetch})…${c_off}" >&2
  local pack_json; pack_json=$(mktemp)
  python3 "$RETRIEVE_PY" $fetch_flag < "$subq_file" > "$pack_json" 2>/dev/null
  local nsrc; nsrc=$(python3 -c "import json,sys;print(json.load(open(sys.argv[1]))['n_sources'])" "$pack_json" 2>/dev/null || echo 0)
  [ "${nsrc:-0}" -eq 0 ] && { echo "${c_red}✗ no sources — aborting swarm${c_off}" >&2; rm -f "$subq_file" "$pack_json"; return 1; }
  echo "${c_grn}✓ ${nsrc} sources${c_off}" >&2
  local pack_text; pack_text=$(python3 -c "import json,sys;print(json.load(open(sys.argv[1]))['pack_text'])" "$pack_json")

  # 3) SWARM: fan out nq grounded sub-question agents in parallel
  echo "${c_blue}⬡ Hermes → spawning swarm: Fleet 1 ×${SWARM_F1} ($m1) + Fleet 2 ×${SWARM_F2} ($m2)…${c_off}" >&2
  local wdir; wdir=$(mktemp -d); local pids=() i
  for i in $(seq 0 $((nq-1))); do
    local sq cont model tag
    sq="${SUBQS[$i]}"
    if [ "$i" -lt "$SWARM_F1" ]; then cont=$OC1; model=$m1; tag="F1.$((i+1))"; else cont=$OC2; model=$m2; tag="F2.$((i-SWARM_F1+1))"; fi
    echo "${c_dim}  ▸ $tag → ${sq:0:74}${c_off}" >&2
    local wprompt="Using ONLY the EVIDENCE PACK below, answer THIS ONE sub-question with dense, specific findings. RULES: tag every figure/date/name/quote with its [S#]; if the pack does not support a point write 'not in sources' — never use prior knowledge for a fact. Keep it tight (a few paragraphs or bullets).

SUB-QUESTION: $sq

EVIDENCE PACK (cite by [S#]):
$pack_text"
    ( printf '### [%s] %s\n\n' "$tag" "$sq"; dispatch_infer "$cont" "$model" "$wprompt"; printf '\n' ) > "$wdir/$(printf '%02d' "$i").md" &
    pids+=($!)
  done
  [ ${#pids[@]} -gt 0 ] && wait "${pids[@]}" 2>/dev/null
  echo "${c_grn}✓ ${nq}/${nq} agents returned${c_off}" >&2
  local findings; findings=$(cat "$wdir"/*.md)

  # 4) AUDITOR synthesis over the swarm findings
  echo "${c_blue}⬡ Hermes → synthesizing swarm findings…${c_off}" >&2
  local synth_prompt="You are Hermes synthesizing the findings of a SWARM of $nq grounded sub-question agents (each answered one facet, all citing the same evidence pack) into ONE coherent brief. RULES: carry [S#] tags through on every figure/date/name; mark disagreements UNRESOLVED with both [S#]; introduce NO figure not already [S#]-tagged below; never upgrade a 'not in sources' item to fact. Structure: Executive summary / Key findings by theme (with [S#]) / Conflicts or gaps / What to verify next.

TOPIC: $topic

=== SWARM FINDINGS ($nq agents) ===
$findings"
  local synthesis
  synthesis=$("$HERMES_BIN" -z "$synth_prompt" 2>/dev/null) || synthesis="[hermes synthesis failed — swarm findings preserved below]"

  # 5) CITATION GATE
  echo "${c_blue}⬡ Hermes → citation gate…${c_off}" >&2
  local gated gerr; gated=$(mktemp); gerr=$(mktemp)
  printf '%s' "$synthesis" | python3 "$GATE_PY" --sources "$pack_json" > "$gated" 2>"$gerr"
  local ledger; ledger=$(grep '^LEDGER' "$gerr" | head -1)
  echo "${c_grn}✓ ${ledger:-citation gate done}${c_off}" >&2

  # 6) ASSEMBLE + publish
  local sources_md; sources_md=$(python3 - "$pack_json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
for s in d["sources"]:
    site = (" · " + s["siteName"]) if s.get("siteName") else ""
    t = (s["title"][:90] or s["url"]).replace("[", "(").replace("]", ")")
    print(f"- **[{s['id']}]** [{t}]({s['url']}){site}")
PY
)
  {
    echo "# Fleet Research Brief (swarm ${SWARM_F1}+${SWARM_F2}, grounded)"
    echo "_Topic: **$topic**_"
    echo "_Generated: $(date -u '+%Y-%m-%d %H:%M:%SZ') · Hermes · Mission Control · ${nq}-agent swarm · web-grounded + citation-gated_"
    echo; echo "---"; echo
    echo "## ⬡ Hermes Swarm Synthesis (sourced)"
    echo; cat "$gated"; echo; echo
    echo "## Sources"; echo; echo "$sources_md"; echo; echo "---"; echo
    echo "## Swarm findings — raw (${nq} grounded sub-question agents)"
    echo; echo "$findings"
  } > "$out"

  rm -rf "$wdir"; rm -f "$subq_file" "$pack_json" "$gated" "$gerr"
  echo "${c_grn}✓ swarm brief saved:${c_off} $out"
  echo "${c_blue}⬡ Hermes → publishing…${c_off}" >&2
  cmd_publish "$out" >&2 || echo "  (publish skipped)" >&2
  echo "$out"
}

cmd_reports() {
  mkdir -p "$REPORTS_DIR"
  echo "${c_blue}saved briefs in $REPORTS_DIR:${c_off}"
  ls -1t "$REPORTS_DIR"/*.md 2>/dev/null | sed 's/^/  • /' || echo "  (none yet — run: fleet.sh research \"<topic>\")"
}

case "${1:-}" in
  status)   shift; cmd_status "$@" ;;
  ask)      shift; cmd_ask "$@" ;;
  research) shift; cmd_research "$@" ;;
  research-grounded|gresearch) shift; cmd_research_grounded "$@" ;;
  research-swarm|swarm) shift; cmd_research_swarm "$@" ;;
  publish)  shift; cmd_publish "$@" ;;
  reports)  shift; cmd_reports "$@" ;;
  *) sed -n '2,40p' "$0" | sed 's/^# \{0,1\}//' ;;
esac
