#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# Swift only allows top-level expressions in a file named main.swift.
cp "$root/scripts/bench_launcher_reorder.swift" "$tmp/main.swift"
swiftc -O \
    "$root/SnapClick/Modules/Launcher/LauncherModels.swift" \
    "$tmp/main.swift" \
    -o "$tmp/bench_launcher_reorder"
"$tmp/bench_launcher_reorder"
