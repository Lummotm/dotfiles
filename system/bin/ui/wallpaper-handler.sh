#!/usr/bin/env bash
set -euo pipefail

CURRENT_WALL="$HOME/.cache/current-wallpaper"
TMP_FILE_PATH="$HOME/.cache/tmp.png"

if [[ -z "${1:-}" || ! -f "$1" ]]; then
  exit 1
fi

cp "$1" "$CURRENT_WALL"

rm -f "$TMP_FILE_PATH" || true
ffmpeg -i "$CURRENT_WALL" -frames:v 1 "$TMP_FILE_PATH" 2>/dev/null || true

if command -v noctalia >/dev/null 2>&1 && noctalia msg wallpaper-set "$1" >/dev/null 2>&1; then
  notify-send "Fondo aplicado" -i image-x-generic -t 1500 || true
else
  notify-send "No se pudo aplicar el fondo" -i dialog-error -t 3000 || true
  exit 1
fi
