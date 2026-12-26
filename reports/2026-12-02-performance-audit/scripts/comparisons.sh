#!/bin/bash
set -euo pipefail

repo=$(cd "$(dirname "$0")/../../.." && pwd)
report=$(cd "$(dirname "$0")/.." && pwd)
work="$repo/tmp/performance-audit"
raw="${HAGIMI_AUDIT_RAW:-$repo/tmp/performance-audit/raw}"
mkdir -p "$raw"
capture="$report/scripts/capture.sh"
scenarios="$report/scripts/scenarios.sh"
fixtures="$report/scripts/fixtures.sh"
ui="$work/ui-state"
display="$work/display-modes"
limited_flags=(-SUEnableAutomaticChecks NO -settings.statistics.enabled NO)
bluetooth_kinds='(cpu,gpu,fan,memory,storage,network,battery,bluetooth)'
no_bluetooth_kinds='(cpu,gpu,fan,memory,storage,network,battery)'
ready() {
    local result=$1 app=$2 wait=$3
    shift 3
    if "$ui" ready "$app" "$wait" "$@" > "$raw/$result.ready.json"; then
        python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["pid"])' "$raw/$result.ready.json"
    else
        return 1
    fi
}

quit() {
    local pid=$1
    if ! kill -0 "$pid" 2>/dev/null; then return; fi
    "$ui" quit "$pid" 2>/dev/null || true
    for delay in {1..50}; do
        if ! kill -0 "$pid" 2>/dev/null; then return; fi
        sleep .2
    done
    # 已精确定位为本轮测试进程时，允许停止无法处理退出事件的挂起实例。
    kill -TERM "$pid" 2>/dev/null || true
    sleep 1
    if kill -0 "$pid" 2>/dev/null; then return 3; fi
}

open_workload() {
    open -n "$work/HUDWorkload.app" "$@"
    local pid
    for attempt in {1..30}; do
        pid=$(pgrep -x HUDWorkload | head -1 || true)
        if [[ "$pid" =~ ^[0-9]+$ ]]; then
            printf '%s\n' "$pid"
            return 0
        fi
        sleep .2
    done
    return 1
}

case "$1" in
  allocations)
    prefix=$2 app=$3
    pid=$(ready "$prefix-allocations" "$app" 10 -settings.visibleKinds "$no_bluetooth_kinds")
    trap 'quit "$pid" || true' EXIT
    "$capture" trace "$prefix-allocations" Allocations 14s --attach "$pid" --instrument 'VM Tracker' &
    recording=$!
    for delay in {1..50}; do
        if rg -q 'Ctrl-C to stop' "$raw/$prefix-allocations.trace.log" 2>/dev/null; then break; fi
        if ! kill -0 "$recording" 2>/dev/null; then break; fi
        sleep .2
    done
    for retry in {1..12}; do
        if "$ui" menu-activate "$pid" > "$raw/$prefix-allocations-open.ack.json"; then break; fi
        sleep .25
    done
    sleep 1
    "$ui" windows "$pid" > "$raw/$prefix-allocations-open.windows.json"
    sleep 5
    "$ui" menu-activate "$pid" > "$raw/$prefix-allocations-close.ack.json"
    sleep 1
    "$ui" windows "$pid" > "$raw/$prefix-allocations-closed.windows.json"
    wait "$recording" || true
    leaks --noContent "$pid" > "$raw/$prefix-allocations.leaks.txt" 2>&1 || true
    ;;
  panel-modules)
    prefix=$2 app=$3
    for mode in full cpu-only; do
        kinds=$bluetooth_kinds
        if [[ "$mode" == cpu-only ]]; then kinds='(cpu)'; fi
        pid=$(ready "$prefix-$mode" "$app" 10 -settings.visibleKinds "$kinds")
        trap 'quit "$pid" || true' EXIT
        sleep 8
        HAGIMI_AUDIT_PANEL_MEMORY_TRIALS=1 "$scenarios" "$prefix-$mode" "$pid" panel-memory
        quit "$pid"
        trap - EXIT
        sleep 3
    done
    ;;
  memory)
    prefix=$2 app=$3
    export HAGIMI_AUDIT_MALLOC_STACK_LOGGING=1
    pid=$(ready "$prefix-memory-stacks" "$app" 10)
    trap 'quit "$pid" || true' EXIT
    sleep 18
    leaks --noContent "$pid" > "$raw/$prefix-memory-stacks.leaks.txt" 2>&1 || true
    address_file="$raw/$prefix-memory-stacks.root-addresses.txt"
    sed -nE 's/.*ROOT LEAK:.* (0x[[:xdigit:]]+).*/\1/p; s/.*ROOT LEAK: (0x[[:xdigit:]]+) .*/\1/p' \
        "$raw/$prefix-memory-stacks.leaks.txt" | sed -n '1,25p' > "$address_file"
    while IFS= read -r address; do
        /usr/bin/malloc_history "$pid" "$address" > "$raw/$prefix-memory-stacks.$address.txt" 2>&1 || true
    done < "$address_file"
    ;;
  launch)
    prefix=$2 app=$3
    for ((repeat=1; repeat<=${HAGIMI_AUDIT_LAUNCH_TRIALS:-3}; repeat++)); do
        pid=$(ready "$prefix-launch-ready-$repeat" "$app" 10)
        quit "$pid"
        sleep 3
    done
    "$capture" trace "$prefix-launch-application" 'App Launch' 10s \
        --launch -- "$app/Contents/MacOS/HagimiMonitorDirect" || true
    ;;
  permission)
    prefix=$2 app=$3 nonce=$4
    for ((repeat=1; repeat<=${HAGIMI_AUDIT_PERMISSION_TRIALS:-2}; repeat++)); do
        copy="$work/fresh-$prefix-$nonce-$repeat/HagimiMonitorDirect.app"
        "$fixtures" isolate "$app" "$copy" "$prefix-$nonce-$repeat" >> "$raw/$prefix-permission-sign.log" 2>&1
        label="$prefix-permission-$repeat"
        ready "$label" "$copy" 10 "${limited_flags[@]}" \
            -settings.visibleKinds "$bluetooth_kinds" -settings.bluetoothVisibilityMigrated YES \
            -settings.bluetoothDefaultOffMigrated YES > /dev/null || true
        pid=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["pid"])' "$raw/$label.ready.json")
        if [[ "$pid" -gt 0 ]]; then
            "$ui" windows "$pid" > "$raw/$label.windows.json"
            sample "$pid" 2 2 -file "$raw/$label.sample.txt" > "$raw/$label.sample.log" 2>&1 || true
            if ! quit "$pid"; then
                echo "授权测试实例退出失败 $pid" >&2
                exit 2
            fi
        fi
        sleep 2
    done
    ;;
  display)
    prefix=$2 app=$3
    "$display" > "$raw/$prefix-display-start.json"
    read -r original fixed <<<"$(python3 - "$raw/$prefix-display-start.json" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
active = data["current"]
size = ("width", "height", "pixel_width", "pixel_height")
matching = [m["id"] for m in data["modes"] if m["usable"] and m["refresh_hz"] == 60
            and all(m[k] == active[k] for k in size)]
print(active["id"], matching[0] if matching else -1)
PY
)"
    if [[ "$fixed" == -1 || "$fixed" == "$original" ]]; then exit 4; fi
    workload=$(open_workload --args --desktop)
    restore_display() {
        if [[ ${pid:-0} -gt 0 ]]; then quit "$pid" || true; fi
        "$display" "$original" > "$raw/$prefix-display-restored.json"
        quit "$workload" || true
    }
    trap restore_display EXIT
    rates=(native fixed60)
    if [[ ${HAGIMI_AUDIT_DISPLAY_SCOPE:-both} == fixed60 ]]; then rates=(fixed60); fi
    for rate in "${rates[@]}"; do
        if [[ "$rate" == fixed60 ]]; then "$display" "$fixed" > "$raw/$prefix-display-fixed60.json"; fi
        "$ui" activate "$workload" || true
        sleep 5
        "$ui" windows "$workload" > "$raw/$prefix-display-$rate-workload.windows.json"
        "$capture" metrics "$prefix-display-$rate-off-1" 0 "${HAGIMI_AUDIT_DISPLAY_SECONDS:-18}" 1
        if [[ ${HAGIMI_AUDIT_DISPLAY_METAL:-1} == 1 ]]; then
            "$capture" trace "$prefix-display-$rate-off-metal" 'Metal System Trace' 10s --all-processes || true
        fi
        pid=$(ready "$prefix-display-$rate" "$app" 10)
        sleep 7
        "$scenarios" "$prefix-display-$rate" "$pid" menu
        if [[ ${HAGIMI_AUDIT_DISPLAY_METAL:-1} == 1 ]]; then
            "$capture" trace "$prefix-display-$rate-menu-metal" 'Metal System Trace' 10s --all-processes || true
        fi
        "$scenarios" "$prefix-display-$rate" "$pid" panel
        quit "$pid"
        pid=0
        "$ui" activate "$workload" || true
        sleep 5
        "$capture" metrics "$prefix-display-$rate-off-2" 0 "${HAGIMI_AUDIT_DISPLAY_SECONDS:-18}" 1
    done
    ;;
  hud)
    prefix=$2 app=$3 nonce=$4
    copy="$work/hud-$prefix-$nonce/HagimiMonitorDirect.app"
    "$fixtures" isolate "$app" "$copy" "$prefix-hud-$nonce" >> "$raw/$prefix-hud-sign.log" 2>&1
    domain=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$copy/Contents/Info.plist")
    workload=$(open_workload)
    trap 'if [[ ${pid:-0} -gt 0 ]]; then quit "$pid" || true; fi; quit "$workload" || true' EXIT
    for mode in off on; do
        enabled=false
        if [[ "$mode" == on ]]; then enabled=true; fi
        # 模拟应用保存的布尔偏好。命令行参数会进入 NSArgumentDomain，类型和存储值不同。
        defaults write "$domain" settings.gameHUD.masterEnabled -bool "$enabled"
        defaults read "$domain" settings.gameHUD.masterEnabled > "$raw/$prefix-hud-$mode.preference.txt"
        pid=$(ready "$prefix-hud-$mode" "$copy" 10 "${limited_flags[@]}" \
            -settings.visibleKinds "$no_bluetooth_kinds")
        "$ui" activate "$workload" || true
        sleep 8
        "$ui" windows "$workload" > "$raw/$prefix-hud-$mode-workload.windows.json"
        HAGIMI_AUDIT_HUD_METAL="${HAGIMI_AUDIT_HUD_METAL:-always}" "$scenarios" "$prefix-hud-$mode" "$pid" hud
        quit "$pid"
        pid=0
    done
    ;;
  *)
    echo "用法: $0 {launch|permission|display|hud|memory|panel-modules|allocations} 前缀 应用路径 [新的试验后缀]" >&2
    exit 64
    ;;
esac
