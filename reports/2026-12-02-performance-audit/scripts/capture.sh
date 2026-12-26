#!/bin/bash
set -euo pipefail

repo=$(cd "$(dirname "$0")/../../.." && pwd)
report=$(cd "$(dirname "$0")/.." && pwd)
scratch="$repo/tmp/performance-audit"
raw="${HAGIMI_AUDIT_RAW:-$repo/tmp/performance-audit/raw}"
mkdir -p "$scratch" "$raw"
cd "$repo"

case "${1:-}" in
  prepare)
    swiftc -O "$report/scripts/metrics.swift" -o "$scratch/metrics"
    swiftc -O scripts/hagimi-ui.swift -o "$scratch/hagimi-ui"
    ;;
  metrics)
    label=$2 pid=$3 duration=$4 step=$5
    "$scratch/metrics" "$duration" "$step" "$pid" > "$raw/$label.metrics.jsonl" &
    metrics_pid=$!
    trap 'kill "$metrics_pid" 2>/dev/null || true' EXIT
    # top 能看到 root 所属的 WindowServer；proc_pid_rusage 对它返回权限错误。
    ws=$(pgrep -x WindowServer | head -1)
    period=$(printf "%.0f" "$step")
    if [ "$period" -lt 1 ]; then period=1; fi
    samples=$((duration / period + 1))
    top -l "$samples" -s "$period" -pid "$ws" -stats pid,cpu,time,threads,boosts > "$raw/$label.windowserver.txt"
    wait "$metrics_pid"
    ;;
  trace)
    label=$2 template=$3 duration=$4
    shift 4
    xcrun xctrace record --no-prompt --template "$template" --time-limit "$duration" \
      --output "$raw/$label.trace" "$@" > "$raw/$label.trace.log" 2>&1
    ;;
  toc)
    label=$2
    xcrun xctrace export --input "$raw/$label.trace" --toc --output "$raw/$label.toc.xml" \
      > "$raw/$label.export.log" 2>&1
    ;;
  export)
    label=$2 schema=$3
    xcrun xctrace export --input "$raw/$label.trace" \
      --xpath "/trace-toc/run[@number='1']/data/table[@schema='$schema']" \
      --output "$raw/$label.$schema.xml" > "$raw/$label.$schema.export.log" 2>&1
    ;;
  *)
    echo "用法: $0 {prepare|metrics 场景 PID 秒数 间隔|trace 名称 模板 时长 xctrace目标|toc 名称|export 名称 schema}" >&2
    exit 64
    ;;
esac
