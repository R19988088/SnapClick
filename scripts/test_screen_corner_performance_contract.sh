#!/usr/bin/env bash
set -euo pipefail

source_file="SnapClick/App/ScreenCornerOverlayController.swift"

if rg -q 'contentRect: screen\.frame' "$source_file"; then
    echo "screen corners must not use full-screen transparent windows"
    exit 1
fi
rg -q 'cornerRects\(screenFrame: screen\.frame, radius: radius\)' "$source_file"
rg -q 'flatMap' "$source_file"

echo "Screen corner performance contract passed"
