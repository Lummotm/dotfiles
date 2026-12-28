#!/usr/bin/env bash

source "$HOME/bin/pickers/dependencies/core.sh"

REPO="$HOME/mnt/Crucial_X9/Backups/restic-backups"
DISK_MOUNT="$HOME/mnt/Crucial_X9"
PASS_FILE="$HOME/.config/restic/pass"
DEST="$HOME/mnt/restic-view"
MOUNT_LOG="$HOME/.logs/restic-mount.log"

OPTIONS=(
  "Hacer backup"
  "Montar restic"
  "Montar restic y abrir Luciole"
)

mount_repo() {
  if ! mountpoint -q "$DISK_MOUNT"; then
    notify-send "Restic" "El disco no está montado" -t 2000
    return 1
  fi

  if [[ ! -s "$PASS_FILE" ]]; then
    notify-send "Restic" "No existe la contraseña del repositorio" -t 2000
    return 1
  fi

  mkdir -p "$DEST" "$(dirname "$MOUNT_LOG")"

  if mountpoint -q "$DEST"; then
    return 0
  fi

  notify-send "Restic" "Montando el repositorio..." -t 1500
  setsid -f restic \
    -r "$REPO" \
    --password-file "$PASS_FILE" \
    mount "$DEST" >>"$MOUNT_LOG" 2>&1 </dev/null

  # FUSE necesita unos instantes para dejar disponible el punto de montaje.
  for _ in {1..40}; do
    mountpoint -q "$DEST" && return 0
    sleep 0.25
  done

  notify-send "Restic" "No se pudo montar el repositorio. Revisa $MOUNT_LOG" -t 3000
  return 1
}

choice=$(printf '%s\n' "${OPTIONS[@]}" | rofi_core -w "38ch" -p "Backup:")

case "$choice" in
"Hacer backup")
  setsid -f "$HOME/bin/utils/restic-auto.sh" --force >/dev/null 2>&1 </dev/null
  notify-send "Restic" "Backup iniciado" -t 1500
  ;;
"Montar restic")
  mount_repo && notify-send "Restic" "Repositorio montado en $DEST" -t 2000
  ;;
"Montar restic y abrir Luciole")
  if mount_repo; then
    setsid -f luciole "$DEST" >/dev/null 2>&1 </dev/null
  fi
  ;;
esac
