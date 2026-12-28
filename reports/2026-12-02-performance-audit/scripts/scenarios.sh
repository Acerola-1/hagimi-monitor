#!/bin/bash
set -euo pipefail

repo=$(cd "$(dirname "$0")/../../.." && pwd)
report=$(cd "$(dirname "$0")/.." && pwd)
capture="$report/scripts/capture.sh"
raw="${HAGIMI_AUDIT_RAW:-$repo/tmp/performance-audit/raw}"
mkdir -p "$raw"
work="$repo/tmp/performance-audit"
state="$work/ui-state"
ui="$work/hagimi-ui"

prefix=$1
pid=$2
operation=${3:-basic}
seconds=${HAGIMI_AUDIT_SAMPLE_SECONDS:-20}
settings_text=${HAGIMI_AUDIT_SETTINGS_LABEL:-设置}
pinned_key=${HAGIMI_AUDIT_PINNED_KEY:-34}
pinned_modifier=${HAGIMI_AUDIT_PINNED_MODIFIER:-4096}

snapshot() {
    "$state" windows "$pid" > "$raw/$prefix-$1.windows.json"
    "$ui" windows --pid "$pid" >> "$raw/$prefix-$1.ui.txt"
}

visible_count() {
    "$state" windows "$pid" | python3 -c '
import json, sys
windows = json.load(sys.stdin)["windows"]
print(sum(w.get("kCGWindowBounds", {}).get("Height", 0) >= 100 and w.get("kCGWindowAlpha", 1) > 0 for w in windows))
'
}

expect_count() {
    local expected=$1 tries
    for tries in {1..12}; do
        if [[ $(visible_count) == "$expected" ]]; then return 0; fi
        sleep .25
    done
    return 1
}

ui_action() {
    if [[ "$1" == click-menubar ]]; then
        "$state" menu-activate "$pid" >> "$raw/$prefix-actions.txt"
        return
    fi
    "$ui" "$@" --pid "$pid" >> "$raw/$prefix-actions.txt"
}

measure() {
    local scenario=$1 duration=$2
    snapshot "$scenario-start"
    "$capture" metrics "$prefix-$scenario" "$pid" "$duration" 1
    snapshot "$scenario-end"
}

two_runs() {
    measure "$1-1" "$seconds"
    measure "$1-2" "$seconds"
}

window_runs() {
    local scenario=$1 expected=$2
    for trial in 1 2; do
        expect_count "$expected"
        measure "$scenario-$trial" "$seconds"
        expect_count "$expected"
    done
}

show_panel() {
    expect_count 0
    for trial in 1 2 3; do
        ui_action click-menubar
        if expect_count 1; then
            sleep 1
            if [[ $(visible_count) == 1 ]]; then return 0; fi
        fi
        expect_count 0
    done
    return 2
}

trace() {
    local label=$1 template=$2 duration=$3
    shift 3
    "$capture" trace "$prefix-$label" "$template" "$duration" "$@" || true
}

cycle() {
    local count=$1 pause=$2 index
    for ((index=0; index<count; index++)); do
        ui_action click-menubar
        expect_count 1
        sleep "$pause"
        ui_action click-menubar
        expect_count 0
        sleep "$pause"
    done
}

cycle_during_trace() {
    local label=$1 template=$2 duration=$3 count=$4 pause=$5 recording
    shift 5
    trace "$label" "$template" "$duration" --attach "$pid" "$@" &
    recording=$!
    for attempt in {1..20}; do
        if rg -q 'Ctrl-C to stop' "$raw/$prefix-$label.trace.log" 2>/dev/null; then break; fi
        if ! kill -0 "$recording" 2>/dev/null; then wait "$recording"; return 0; fi
        sleep .25
    done
    if ! cycle "$count" "$pause"; then
        echo "交互循环未达到预期窗口数" >> "$raw/$prefix-$label.actions-error.txt"
    fi
    wait "$recording"
}

panel_memory() {
    local trial label record event trial_count
    trial_count=${HAGIMI_AUDIT_PANEL_MEMORY_TRIALS:-3}
    expect_count 0
    for ((trial=1; trial<=trial_count; trial++)); do
        label="panel-memory-$trial"
        event="$raw/$prefix-$label.events.tsv"
        snapshot "$label-closed"
        "$capture" metrics "$prefix-$label" "$pid" 34 .1 &
        record=$!
        sleep 3
        python3 -c 'import time; print("open_request", time.time(), sep="\t")' > "$event"
        if ! ui_action click-menubar || ! expect_count 1; then
            wait "$record"
            echo "主面板未出现，已保留原始快照 $label" >&2
            return 2
        fi
        python3 -c 'import time; print("opened", time.time(), sep="\t")' >> "$event"
        snapshot "$label-open"
        sleep 15
        python3 -c 'import time; print("close_request", time.time(), sep="\t")' >> "$event"
        if ! ui_action click-menubar || ! expect_count 0; then
            wait "$record"
            echo "主面板未关闭，已保留原始快照 $label" >&2
            return 2
        fi
        python3 -c 'import time; print("closed", time.time(), sep="\t")' >> "$event"
        wait "$record"
        snapshot "$label-reclosed"
    done
    footprint -p "$pid" > "$raw/$prefix-panel-memory-closed.footprint.txt" 2>&1 || true
    vmmap -summary "$pid" > "$raw/$prefix-panel-memory-closed.vmmap.txt" 2>&1 || true
    ui_action click-menubar
    expect_count 1
    sleep 4
    footprint -p "$pid" > "$raw/$prefix-panel-memory-open.footprint.txt" 2>&1 || true
    vmmap -summary "$pid" > "$raw/$prefix-panel-memory-open.vmmap.txt" 2>&1 || true
    ui_action click-menubar
    expect_count 0
}

case "$operation" in
basic)
    snapshot initial
    expect_count 0
    panel_memory
    "$state" menu "$pid" > "$raw/$prefix-menu-accessibility.json" 2>&1 || true
    window_runs menu 0
    trace menu-time 'Time Profiler' 20s --attach "$pid"
    trace menu-swiftui 'SwiftUI' 16s --attach "$pid"
    trace menu-system 'System Trace' 14s --attach "$pid"
    trace menu-activity 'Activity Monitor' 14s --all-processes
    trace menu-network Network 12s --attach "$pid"
    trace menu-ca 'Time Profiler' 12s --attach "$pid" --instrument 'Core Animation Commits'
    trace menu-metal 'Metal System Trace' 12s --all-processes
    snapshot menu-end
    ui_action click-menubar
    if expect_count 1; then
        "$ui" dump 10 --pid "$pid" > "$raw/$prefix-panel.ax.txt"
        sleep 3
        window_runs panel 1
        trace panel-swiftui 'SwiftUI' 20s --attach "$pid"
        trace panel-metal 'Metal System Trace' 14s --all-processes --instrument 'Core Animation Commits'
        if ui_action click-button CPU; then
            sleep 3
            snapshot cpu-interaction
            "$ui" dump 11 --pid "$pid" > "$raw/$prefix-cpu.ax.txt"
            window_runs cpu-interaction 1
            trace cpu-swiftui 'SwiftUI' 18s --attach "$pid"
            trace cpu-concurrency 'Swift Concurrency' 14s --attach "$pid"
        fi
        if ui_action click-button "$settings_text"; then
            sleep 2
            snapshot settings
            "$ui" dump 8 --pid "$pid" > "$raw/$prefix-settings.ax.txt"
            if expect_count 1; then
                window_runs settings 1
                trace settings-swiftui 'SwiftUI' 16s --attach "$pid"
            fi
            "$state" close "$pid" || true
        fi
    else
        echo "未验证菜单栏面板已打开" >> "$raw/$prefix-actions-error.txt"
    fi
    if ! expect_count 0; then
        snapshot unexpected-windows
        exit 2
    fi
    "$state" shortcut "$pinned_key" "$pinned_modifier"
    if expect_count 1; then
        sleep 2
        window_runs pinned 1
        trace pinned-swiftui 'SwiftUI' 16s --attach "$pid"
        "$state" shortcut "$pinned_key" "$pinned_modifier"
    else
        echo "未验证快捷键打开独立监控面板" >> "$raw/$prefix-actions-error.txt"
    fi
    expect_count 0
    footprint -p "$pid" > "$raw/$prefix-pre-cycle.footprint.txt" 2>&1 || true
    vmmap -summary "$pid" > "$raw/$prefix-pre-cycle.vmmap.txt" 2>&1 || true
    cycle_during_trace cycles-hitches 'Animation Hitches' 20s 5 .45
    cycle_during_trace cycles-allocations Allocations 24s 5 .45 --instrument 'VM Tracker'
    cycle_during_trace cycles-leaks Leaks 24s 5 .45
    {
        snapshot cycles-metrics-start
        "$capture" metrics "$prefix-cycles" "$pid" 25 1 &
        measurement=$!
        cycle 8 .40 || true
        wait "$measurement"
        snapshot cycles-metrics-end
    }
    sleep 8
    measure post-cycle 20
    trace post-cycle-swiftui 'SwiftUI' 12s --attach "$pid"
    footprint -p "$pid" > "$raw/$prefix-post-cycle.footprint.txt" 2>&1 || true
    vmmap -summary "$pid" > "$raw/$prefix-post-cycle.vmmap.txt" 2>&1 || true
    leaks --noContent "$pid" > "$raw/$prefix-post-cycle.leaks.txt" 2>&1 || true
    sample "$pid" 3 2 -file "$raw/$prefix-post-cycle.sample.txt" > "$raw/$prefix-post-cycle.sample.log" 2>&1 || true
    /usr/bin/pmset -g assertions > "$raw/$prefix-power-assertions.txt"
    ;;
panel-memory)
    panel_memory
    ;;
detail)
    detail_trace=${HAGIMI_AUDIT_DETAIL_TRACE:-all}
    detail_cycles=${HAGIMI_AUDIT_DETAIL_CYCLES:-8}
    expect_count 0
    show_panel
    "$ui" dump 10 --pid "$pid" > "$raw/$prefix-panel.ax.txt"
    window_runs panel 1
    snapshot panel-swiftui-start
    trace panel-swiftui SwiftUI 10s --attach "$pid"
    snapshot panel-swiftui-end
    if ! expect_count 1; then show_panel; fi
    ui_action click-button CPU
    sleep 2
    "$ui" dump 12 --pid "$pid" > "$raw/$prefix-cpu.ax.txt"
    rg -q 'CPU.*(已展开|Expanded|expanded)' "$raw/$prefix-cpu.ax.txt"
    window_runs cpu-interaction 1
    if [[ "$detail_trace" == all ]]; then
        trace cpu-swiftui SwiftUI 12s --attach "$pid"
    fi
    if ! expect_count 1; then show_panel; fi
    ui_action click-button "$settings_text"
    sleep 2
    expect_count 1
    "$ui" dump 10 --pid "$pid" > "$raw/$prefix-settings.ax.txt"
    rg -q 'AXOutline.*(边栏|[Ss]idebar)' "$raw/$prefix-settings.ax.txt"
    window_runs settings 1
    if [[ "$detail_trace" == all ]]; then
        trace settings-swiftui SwiftUI 10s --attach "$pid"
    fi
    "$state" close "$pid"
    expect_count 0
    footprint -p "$pid" > "$raw/$prefix-pre-cycle.footprint.txt" 2>&1 || true
    "$capture" metrics "$prefix-cycles" "$pid" "$((detail_cycles * 3 + 4))" 1 &
    measurement=$!
    cycle "$detail_cycles" .40
    wait "$measurement"
    expect_count 0
    window_runs post-cycle 0
    footprint -p "$pid" > "$raw/$prefix-post-cycle.footprint.txt" 2>&1 || true
    vmmap -summary "$pid" > "$raw/$prefix-post-cycle.vmmap.txt" 2>&1 || true
    leaks --noContent "$pid" > "$raw/$prefix-post-cycle.leaks.txt" 2>&1 || true
    ;;
settings)
    show_panel
    ui_action click-button "$settings_text"
    sleep 2
    "$ui" dump 10 --pid "$pid" > "$raw/$prefix-settings.ax.txt"
    rg -q 'AXOutline.*(边栏|[Ss]idebar)' "$raw/$prefix-settings.ax.txt"
    window_runs settings 1
    "$state" close "$pid"
    expect_count 0
    ;;
cycles)
    expect_count 0
    footprint -p "$pid" > "$raw/$prefix-pre-cycle.footprint.txt" 2>&1 || true
    "$capture" metrics "$prefix-cycles" "$pid" 24 1 &
    measurement=$!
    cycle 6 .40
    wait "$measurement"
    expect_count 0
    window_runs post-cycle 0
    footprint -p "$pid" > "$raw/$prefix-post-cycle.footprint.txt" 2>&1 || true
    vmmap -summary "$pid" > "$raw/$prefix-post-cycle.vmmap.txt" 2>&1 || true
    leaks --noContent "$pid" > "$raw/$prefix-post-cycle.leaks.txt" 2>&1 || true
    ;;
menu)
    expect_count 0
    window_runs menu 0
    ;;
panel)
    expect_count 0
    show_panel
    window_runs panel 1
    ui_action click-menubar
    expect_count 0
    ;;
hud)
    snapshot hud-ready
    two_runs hud
    if [[ ${HAGIMI_AUDIT_HUD_METAL:-always} == always || "$prefix" == *-hud-on ]]; then
        trace hud-metal 'Metal System Trace' 10s --all-processes
    fi
    snapshot hud-end
    ;;
*)
    echo "未知场景 $operation" >&2
    exit 64
    ;;
esac
