#!/bin/bash
# Hover itself on SkyBench: the real app, in Safari, with the pointer of this Mac. Hands off while it runs.
#   bench/skybench/screen.sh MODEL [URL] [SEEDS]     e.g. holo4-27b-hover, or holo4-35b http://127.0.0.1:8080/v1 "2 4 5"
# Build it first with HOVER_PREVIEW=1 scripts/build.sh, open it once and finish its setup. SKYBENCH is a checkout of
# SkyBench. The settings go in as arguments: nothing is saved in the preferences.
set -euo pipefail
cd "$(dirname "$0")/../.."
APP=$PWD/build/Hover.app
if [ "${1:-}" = agent ]; then # skybench.py calls this part: agent MODEL URL PROMPT
  RUN=$PWD/build/SkyBench/$(date +%Y%m%d-%H%M%S)
  mkdir -p "$RUN"
  ARGS=(-model "$2" -logLevel debug -checkForUpdates NO)
  [ "$3" = h ] || ARGS+=(-baseURL "$3")
  trap 'pkill -f "^$APP/Contents/MacOS/Hover" || true' EXIT
  trap 'exit 0' TERM INT
  open --env HOVER_LOG_ROOT="$RUN" --env HOVER_TASK="$4" "$APP" --args "${ARGS[@]}"
  for _ in {1..40}; do compgen -G "$RUN/*/log.jsonl" >/dev/null && break; sleep 0.5; done
  compgen -G "$RUN/*/log.jsonl" >/dev/null || { echo "Hover did not start the task: finish its setup, then run this again." >&2; exit 1; }
  until grep -qE '"type":"(answer|fail|stop)"' "$RUN"/*/log.jsonl; do sleep 0.3; done
  sleep 3 # a save still on its way
  exit 1  # SkyBench then records that the agent ended without saving, instead of waiting for the time limit
fi
MODEL=${1:?a model} URL=${2:-h} SEEDS=${3:-2 4 5}
: "${SKYBENCH:?the path of a checkout of https://github.com/0xtigerclaw/skybench}"
[ -d "$APP" ] || { echo "No build/Hover.app: HOVER_PREVIEW=1 scripts/build.sh" >&2; exit 1; }
! pgrep -x Hover >/dev/null || { echo "Quit the Hover that is open first." >&2; exit 1; }
WHERE=(--where cloud --billing api)
[ "$URL" = h ] || WHERE=(--where offline --billing local)
VERSION=$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist" | tr -d '()' | tr ' ' '+')
HERE=$PWD/bench/skybench
cd "$SKYBENCH"
for seed in $SEEDS; do
  caffeinate -du python3 skybench.py run --seed "$seed" --browser Safari --helped 0 --agent hover --agent-version "$VERSION" \
    --model "$MODEL" "${WHERE[@]}" --out "$HERE/out/screen" --cmd "'$HERE/screen.sh' agent {model} $URL {prompt}"
done
