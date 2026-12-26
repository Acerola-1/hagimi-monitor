#!/bin/bash
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
cd "$here/../../../.."
mkdir -p tmp/performance-audit
out=$(mktemp -d "$PWD/tmp/performance-audit/chart-parity.XXXXXX")
panel=HagimiMonitor/Views/Panel

# 在临时目录编译两版图表，保持当前工作区和历史结果不变。
git show "c388e08f:$panel/PanelHistoryChart.swift" |
    sed 's/struct PanelHistoryChart:/struct CanvasBaselineChart:/' > "$out/CanvasBaselineChart.swift"
for name in PanelHistoryChart PanelChartReadings; do
    git show "01420370:$panel/$name.swift" > "$out/$name.swift"
done
swiftc -O "$out"/*.swift "$here/Compare.swift" "$here/Support.swift" -o "$out/compare"
"$out/compare" "$out" > "$out/pixel-comparison.tsv"
echo "$out/pixel-comparison.tsv"
