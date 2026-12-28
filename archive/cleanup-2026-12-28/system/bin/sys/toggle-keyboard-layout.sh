#!/usr/bin/env bash
set -euo pipefail

devices_json="$(hyprctl devices -j)"
current="$(jq -r '[.keyboards[] | select(.main == true) | .active_layout_index] | first // 0' <<<"$devices_json")"
target=$((1 - current))

jq -r '.keyboards[].name' <<<"$devices_json" |
while IFS= read -r device; do
    hyprctl switchxkblayout "$device" "$target" >/dev/null
done
