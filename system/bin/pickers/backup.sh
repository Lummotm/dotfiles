#!/usr/bin/env bash

source "$HOME/bin/pickers/dependencies/core.sh"

REPO="$HOME/mnt/Crucial_X9/Backups/restic-backups"
DISK_MOUNT="$HOME/mnt/Crucial_X9"
PASS_FILE="$HOME/.config/restic/pass"
DEST="$HOME/mnt/restic-view"
MOUNT_LOG="$HOME/.logs/restic-mount.log"
USB_MOUNT="$HOME/mnt/USB_LLAVERO"
USB_REPO="$USB_MOUNT/restic-backups"
USB_LOG="$HOME/.logs/restic-usb-clone.log"

OPTIONS=(
  "Hacer backup"
  "Clonar repo al USB_LLAVERO"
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

clone_to_usb() {
  if ! mountpoint -q "$USB_MOUNT"; then
    notify-send "Restic" "USB_LLAVERO no está montado" -t 2000
    return 1
  fi

  if [[ ! -f "$REPO/config" ]]; then
    notify-send "Restic" "No existe el repositorio en $REPO" -t 2000
    return 1
  fi

  mkdir -p "$USB_REPO" "$(dirname "$USB_LOG")"
  notify-send "Restic" "Copiando repositorio a $USB_REPO..." -t 1500
  setsid -f bash -c '
    echo "$(date "+%F %T") === Copia a USB_LLAVERO ===" >>"$3"
    nice -n 19 rsync -rt --modify-window=1 --delete --info=progress2 "$1/" "$2/" >>"$3" 2>&1
    rc=$?
    if [[ $rc -eq 0 ]]; then
      echo "$(date "+%F %T") Copia OK" >>"$3"
      notify-send "Restic" "Copia a USB_LLAVERO completada" -t 2000
    else
      echo "$(date "+%F %T") Error en rsync (código $rc)" >>"$3"
      notify-send "Restic" "Error en la copia al USB_LLAVERO. Revisa $3" -t 3000
    fi
  ' _ "$REPO" "$USB_REPO" "$USB_LOG" >/dev/null 2>&1 </dev/null
}

choice=$(printf '%s\n' "${OPTIONS[@]}" | rofi_core -w "38ch" -p "Backup:")

case "$choice" in
"Hacer backup")
  setsid -f "$HOME/bin/utils/restic-auto.sh" --force >/dev/null 2>&1 </dev/null
  notify-send "Restic" "Backup iniciado" -t 1500
  ;;
"Clonar repo al USB_LLAVERO")
  clone_to_usb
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
