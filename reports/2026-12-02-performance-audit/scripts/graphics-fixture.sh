#!/bin/bash
set -euo pipefail

repo=$(cd "$(dirname "$0")/../../.." && pwd)
report=$(cd "$(dirname "$0")/.." && pwd)
work="$repo/tmp/performance-audit"
raw=${HAGIMI_AUDIT_RAW:-"$repo/tmp/performance-audit/raw/graphics-followup"}
executable=$1
shift
mkdir -p "$raw"
export HAGIMI_AUDIT_RAW="$raw"
pid=
trap 'if [[ -n "$pid" ]]; then kill "$pid" 2>/dev/null || true; fi' EXIT

for trial in "$@"; do
    label="fixture-$trial"
    height=${trial%%-*}
    style=${trial#*-}
    events="$raw/$label-panel-memory-1.events.tsv"
    "$executable" "$height" "$style" > "$events" 2> "$raw/$label.log" &
    pid=$!
    "$report/scripts/capture.sh" metrics "$label-panel-memory-1" "$pid" 16 .1 &
    sampling=$!
    sleep 1.5
    "$work/ui-state" windows "$pid" > "$raw/$label-pre.windows.json"
    /usr/bin/footprint -f bytes -p "$pid" > "$raw/$label-pre.footprint.txt" 2>&1
    for retry in {1..30}; do
        if rg -q '^opened[[:space:]]' "$events"; then break; fi
        sleep .1
    done
    sleep 2
    "$work/ui-state" windows "$pid" > "$raw/$label-open.windows.json"
    /usr/bin/footprint -f bytes -p "$pid" > "$raw/$label-open.footprint.txt" 2>&1
    for retry in {1..100}; do
        if rg -q '^closed[[:space:]]' "$events"; then break; fi
        sleep .1
    done
    sleep 1.5
    "$work/ui-state" windows "$pid" > "$raw/$label-closed.windows.json"
    /usr/bin/footprint -f bytes -p "$pid" > "$raw/$label-closed.footprint.txt" 2>&1
    wait "$sampling"
    wait "$pid"
    pid=
    printf '%s\t完成\n' "$label"
done
