#!/bin/bash
set -euo pipefail

repo=$(cd "$(dirname "$0")/../../.." && pwd)
report=$(cd "$(dirname "$0")/.." && pwd)
work="$repo/tmp/performance-audit"
mkdir -p "$work"
case "$1" in
  helpers)
    "$report/scripts/capture.sh" prepare
    for name in ui-state display-modes; do
        swiftc -O "$report/scripts/$name.swift" -o "$work/$name"
    done
    ;;
  game)
    app="$work/HUDWorkload.app"
    mkdir -p "$app/Contents/MacOS"
    swiftc -O "$report/scripts/hud-workload.swift" -o "$app/Contents/MacOS/HUDWorkload"
    cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>local.hagimi.performance.hud-workload</string>
  <key>CFBundleName</key><string>HUD Workload</string>
  <key>CFBundleExecutable</key><string>HUDWorkload</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.action-games</string>
</dict>
</plist>
PLIST
    codesign --force --sign - "$app"
    printf '%s\n' "$app"
    ;;
  isolate)
    src=$2 dst=$3 suffix=$4
    identity=${HAGIMI_AUDIT_SIGNING_IDENTITY:?设置本机 Developer ID 签名标识}
    [[ "$suffix" =~ ^[a-z0-9][a-z0-9-]*$ && "$dst" == "$work/"* && ! -e "$dst" ]]
    ditto "$src" "$dst"
    /usr/libexec/PlistBuddy -c "Set CFBundleIdentifier com.acerola.hagimi-monitor.direct.audit-$suffix" "$dst/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Set CFBundleName Hagimi Performance Audit" "$dst/Contents/Info.plist"
    codesign --force --sign "$identity" --options runtime --timestamp=none "$dst"
    codesign --verify --strict "$dst"
    ;;
  profile)
    src=$2 dst=$3
    identity=${HAGIMI_AUDIT_SIGNING_IDENTITY:?设置本机 Developer ID 签名标识}
    [[ "$dst" == "$work/"* && ! -e "$dst" ]]
    ditto "$src" "$dst"
    codesign --force --sign "$identity" --options runtime --timestamp=none "$dst"
    codesign --verify --strict "$dst"
    codesign -d -r- --entitlements - "$dst"
    dwarfdump --uuid "$dst/Contents/MacOS/HagimiMonitorDirect"
    ;;
  *)
    echo "用法: $0 helpers | game | isolate 源APP 目标APP 独立标识后缀 | profile 源APP 目标APP" >&2
    exit 64
    ;;
esac
