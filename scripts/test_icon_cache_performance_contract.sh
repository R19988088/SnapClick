#!/bin/bash
set -euo pipefail

cache="Shared/IconCache.swift"
delegate="SnapClick/App/AppDelegate.swift"

if rg -q '\.tiffRepresentation' "$cache"; then
    echo "icon cache must not decode every representation through TIFF" >&2
    exit 1
fi
rg -q 'NSBitmapImageRep\(' "$cache"
rg -q 'pixelsWide: pixelSize' "$cache"
rg -q 'static var isCurrent: Bool' "$cache"
rg -q 'IconCache\.isCurrent' "$delegate"
rg -q 'preheatFinderMenuAssets\(force: true\)' "$delegate"

echo "Icon cache performance contracts passed"
