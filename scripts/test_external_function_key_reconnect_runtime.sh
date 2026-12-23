#!/usr/bin/env bash
set -euo pipefail

label="${1:-snapshot}"
report="${2:-artifacts/external-function-key-hub-reconnect.log}"

mkdir -p "$(dirname "$report")"
{
    printf '\n=== %s %s ===\n' "$(date '+%Y-%m-%d %H:%M:%S %z')" "$label"
    printf '%s\n' '-- setting --'
    defaults read com.snapclick.app externalFunctionKeysUseStandard 2>&1 || true
    printf '%s\n' '-- keyboard services --'
    hidutil list --ndjson --matching keyboard 2>&1 || true
    printf '%s\n' '-- user mappings --'
    hidutil property --matching keyboard --get UserKeyMapping 2>&1 || true
    printf '%s\n' '-- controller log --'
    /usr/bin/log show --style compact --last 2m \
        --predicate 'subsystem == "com.snapclick.app" AND category == "ExternalFunctionKey"' \
        2>&1 || true
} >> "$report"

printf 'external function key runtime snapshot appended: %s\n' "$report"
