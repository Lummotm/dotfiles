#!/usr/bin/env bash
set -uo pipefail

SCRIPT="$HOME/.local/bin/restic-auto.sh"
LOCKFILE="$HOME/.cache/restic-loop.lock"
INTERVAL=$((30 * 60)) #30 mins

mkdir -p "$(dirname "$LOCKFILE")"

# Evita que existan dos bucles corriendo a la vez
exec 9>"$LOCKFILE"
if ! flock -n 9; then
  echo "Ya hay un bucle de backup activo."
  exit 0
fi

while true; do
  "$SCRIPT" || true
  sleep "$INTERVAL"
done
