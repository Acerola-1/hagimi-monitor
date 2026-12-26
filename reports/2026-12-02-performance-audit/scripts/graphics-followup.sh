#!/bin/bash
set -euo pipefail

repo=$(cd "$(dirname "$0")/../../.." && pwd)
report=$(cd "$(dirname "$0")/.." && pwd)
work="$repo/tmp/performance-audit"
raw=${HAGIMI_AUDIT_RAW:-"$repo/tmp/performance-audit/raw/graphics-followup"}
ui="$work/ui-state"
app=$1
shift
mkdir -p "$raw"
pid=

stop_app() {
    local target=$1
    "$ui" quit "$target" 2>/dev/null || true
    for retry in {1..30}; do
        if ! kill -0 "$target" 2>/dev/null; then return 0; fi
        sleep .2
    done
    return 1
}

start_original() {
    if [[ -n "$pid" ]]; then stop_app "$pid" || true; fi
    if [[ -n "$installed" ]]; then open -a /Applications/HagimiMonitorDirect.app; fi
}

installed=$(ps -axo pid=,command= | awk '$2=="/Applications/HagimiMonitorDirect.app/Contents/MacOS/HagimiMonitorDirect"{print $1; exit}')
trap start_original EXIT
if [[ -n "$installed" ]]; then stop_app "$installed"; fi
export HAGIMI_AUDIT_RAW="$raw"

snapshot() {
    "$ui" windows "$pid" > "$raw/$label-$1.windows.json"
}

visible() {
    "$ui" windows "$pid" | python3 -c 'import json,sys; print(sum(w["kCGWindowAlpha"] > .95 and w["kCGWindowBounds"]["Width"] > 200 for w in json.load(sys.stdin)["windows"]))'
}

wait_visible() {
    local expected=$1
    for retry in {1..20}; do
        if [[ $(visible) == "$expected" ]]; then return 0; fi
        sleep .10
    done
    return 1
}

phase() {
    local events=${2:-"$raw/$label-panel-memory-1.events.tsv"}
    python3 -c 'import sys,time; print(sys.argv[1], time.time(), sep="\t")' "$1" >> "$events"
}

measure_reopen() {
    local events="$raw/$label-reopen.events.tsv"
    : > "$events"
    phase open_request "$events"
    "$ui" menu-activate "$pid" > "$raw/$label-reopen.ack.json"
    wait_visible 1
    phase opened "$events"
    snapshot reopen
    "$work/hagimi-ui" dump --pid "$pid" > "$raw/$label-reopen.ax.txt" 2>&1 || true
    sleep 2
    /usr/bin/footprint -f bytes -p "$pid" > "$raw/$label-reopen.footprint.txt" 2>&1
    "$ui" menu-activate "$pid" > "$raw/$label-reclose.ack.json"
    wait_visible 0
    snapshot reclose
}

for trial in "$@"; do
    label=$trial
    mode=${trial%-*}
    launch_app="$app"
    if [[ "$mode" == canvas-final && -n "${HAGIMI_AUDIT_BASELINE_APP:-}" ]]; then
        launch_app="$HAGIMI_AUDIT_BASELINE_APP"
    fi
    : > "$raw/$label-panel-memory-1.events.tsv"
    args=(-auditPanelGraphics "$mode")
    case "$mode" in
        cpu-only) args+=(-settings.visibleKinds '(cpu)') ;;
        no-rows) args+=(-settings.visibleKinds '()') ;;
    esac
    "$ui" ready "$launch_app" 12 "${args[@]}" > "$raw/$label.ready.json"
    pid=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["pid"])' "$raw/$label.ready.json")
    ps -p "$pid" -o command= > "$raw/$label.command.txt"
    wait_visible 0
    sleep 3
    snapshot pre
    /usr/bin/footprint -f bytes -p "$pid" > "$raw/$label-pre.footprint.txt" 2>&1
    if [[ ${HAGIMI_AUDIT_GRAPHICS_ZONES:-0} == 1 ]]; then
        /usr/bin/vmmap -summary "$pid" > "$raw/$label-pre.vmmap.txt" 2>&1
        /usr/bin/heap --noContent -s "$pid" > "$raw/$label-pre.heap.txt" 2>&1 || true
    fi
    "$report/scripts/capture.sh" metrics "$label-panel-memory-1" "$pid" 17 .1 &
    sampling=$!
    sleep 2
    phase open_request
    "$ui" menu-activate "$pid" > "$raw/$label-open.ack.json"
    wait_visible 1
    phase opened
    snapshot open
    sleep 3
    /usr/bin/footprint -f bytes -p "$pid" > "$raw/$label-open.footprint.txt" 2>&1
    /usr/bin/vmmap -summary "$pid" > "$raw/$label-open.vmmap.txt" 2>&1
    wait_visible 1
    phase close_request
    "$ui" menu-activate "$pid" > "$raw/$label-close.ack.json"
    wait_visible 0
    phase closed
    snapshot closed
    wait "$sampling"
    /usr/bin/footprint -f bytes -p "$pid" > "$raw/$label-closed.footprint.txt" 2>&1
    /usr/bin/vmmap -summary "$pid" > "$raw/$label-closed.vmmap.txt" 2>&1
    if [[ ${HAGIMI_AUDIT_GRAPHICS_ZONES:-0} == 1 ]]; then
        /usr/bin/heap --noContent -s "$pid" > "$raw/$label-closed.heap.txt" 2>&1 || true
        /usr/bin/leaks --noContent "$pid" > "$raw/$label-closed.leaks.txt" 2>&1 || true
    fi
    if [[ ${HAGIMI_AUDIT_GRAPHICS_REOPEN:-0} == 1 || "$mode" == cpu-only || "$mode" == no-rows ]]; then
        measure_reopen
    fi
    stop_app "$pid"
    pid=
    printf '%s\t完成\n' "$label"
    sleep 1
done
