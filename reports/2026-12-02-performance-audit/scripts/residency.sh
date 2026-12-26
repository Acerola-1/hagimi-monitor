#!/bin/bash
set -euo pipefail

repo=$(cd "$(dirname "$0")/../../.." && pwd)
report=$(cd "$(dirname "$0")/.." && pwd)
raw="${HAGIMI_AUDIT_RAW:-$repo/tmp/performance-audit/raw}"
mkdir -p "$raw"
capture="$report/scripts/capture.sh"
work="$repo/tmp/performance-audit"
prefix=$1 pid=$2
reference=${3:-}

"$work/hagimi-ui" status --pid "$pid" > "$raw/$prefix-background-30m-start.ui.txt"
rg -q '可见窗口数: 0' "$raw/$prefix-background-30m-start.ui.txt"
"$work/ui-state" windows "$pid" > "$raw/$prefix-background-30m-start.windows.json"

wait_for_recording_offset() {
    python3 - "$reference" "$1" "$raw/$prefix-background-30m.metrics.jsonl" <<'PY'
import json, pathlib, sys, time
reference = pathlib.Path(sys.argv[1])
scene = sys.argv[2]
metrics = pathlib.Path(sys.argv[3])
previous = json.loads(reference.open().readline())["epoch"]
mark = reference.with_name(reference.name.replace("-background-30m.metrics.jsonl",
                        f"-residency-{scene}.overlap-start"))
start = float(mark.read_text())
current = json.loads(metrics.open().readline())["epoch"]
time.sleep(max(0, current + start - previous - time.time()))
PY
}

matched_traces() {
    local label
    for delay in {1..20}; do
        if [[ -s "$raw/$prefix-background-30m.metrics.jsonl" ]]; then break; fi
        sleep .15
    done
    for scene in time swiftui activity system metal memory memory-repeat; do
        wait_for_recording_offset "$scene"
        label="$prefix-residency-$scene"
        python3 -c 'import time; print(time.time())' > "$raw/$label.overlap-start"
        case "$scene" in
          time) "$capture" trace "$label" 'Time Profiler' 24s --attach "$pid" || true ;;
          swiftui) "$capture" trace "$label" SwiftUI 16s --attach "$pid" || true ;;
          activity) "$capture" trace "$label" 'Activity Monitor' 14s --all-processes || true ;;
          system) "$capture" trace "$label" 'System Trace' 14s --attach "$pid" || true ;;
          metal) "$capture" trace "$label" 'Metal System Trace' 14s --all-processes || true ;;
          memory)
              footprint -p "$pid" > "$raw/$prefix-residency.footprint.txt" 2>&1 || true
              vmmap -summary "$pid" > "$raw/$prefix-residency.vmmap.txt" 2>&1 || true
              leaks --noContent "$pid" > "$raw/$prefix-residency.leaks.txt" 2>&1 || true
              ;;
          memory-repeat) leaks --noContent "$pid" > "$raw/$prefix-residency-repeat.leaks.txt" 2>&1 || true ;;
        esac
        python3 -c 'import time; print(time.time())' > "$raw/$label.overlap-end"
    done
}

caffeinate -di "$capture" metrics "$prefix-background-30m" "$pid" 1800 5 &
sampling=$!
if [[ -n "$reference" ]]; then matched_traces; fi
wait "$sampling"
"$work/ui-state" windows "$pid" > "$raw/$prefix-background-30m-end.windows.json"
"$work/hagimi-ui" status --pid "$pid" > "$raw/$prefix-background-30m-end.ui.txt"
rg -q '可见窗口数: 0' "$raw/$prefix-background-30m-end.ui.txt"
