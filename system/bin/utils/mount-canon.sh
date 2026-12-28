#!/usr/bin/env bash
source "$HOME/bin/pickers/dependencies/core.sh"

LOG_FILE="$HOME/.logs/mount_canon.log"
DEST_DIR="$HOME/Pictures/Cámara"
MOUNT_LINK="$HOME/mnt/CANON_DC"
FLAG="$1"

usage() {
  cat <<EOF
Uso: ${0##*/} [opción]

Sin opción     Abre el menú (montar, desmontar o sincronizar y extraer)
--mount-copy   Sin menú: sincroniza, extrae y convierte. Sin tarjeta, sale en silencio
-h, --help     Muestra esta ayuda

Destino: $DEST_DIR
Log:     $LOG_FILE
EOF
}

case "$FLAG" in
"" | --mount-copy) ;;
-h | --help)
  usage
  exit 0
  ;;
*)
  echo "Opción desconocida: $FLAG" >&2
  usage >&2
  exit 2
  ;;
esac

DEVICE="$(blkid -L "CANON_DC")"

mkdir -p "$HOME/.logs"
log() { echo "[$(date '+%H:%M:%S')] [CANON] $1" >>"$LOG_FILE"; }

create_mount_link() {
  [[ -n "$MOUNT_POINT" && -d "$MOUNT_POINT" ]] || return 0
  mkdir -p "$HOME/mnt"
  ln -sfn "$MOUNT_POINT" "$MOUNT_LINK"
}

remove_mount_link() {
  [[ -L "$MOUNT_LINK" ]] && rm -f "$MOUNT_LINK"
}

# Reutiliza el ID real que asigna el servidor, guardado por canal (card / video).
# Va en un archivo porque las barras de progreso se envían desde subshells.
send_notification() {
  local file="${XDG_RUNTIME_DIR:-/tmp}/canon_notify_$1" id
  shift
  command -v notify-send >/dev/null || return 0
  id=$(cat "$file" 2>/dev/null)
  notify-send -p ${id:+-r "$id"} "$@" >"$file"
}
rm -f "${XDG_RUNTIME_DIR:-/tmp}"/canon_notify_{card,video}

notification() {
  send_notification card -t 1000 -u low "$1" "$2" -i "${3:-camera-photo}"
}

# Notificación con barra de progreso (dunst, mako, etc. leen int:value)
notify_progress() {
  send_notification card -t 15000 -u low -h "int:value:$1" "Sincronizando... $1%" "$2" -i camera-photo
}

# Lee la salida de --info=progress2 y notifica como mucho cada 2 s
show_progress() {
  local total_bytes="$1" total_files="$2"
  local line bytes speed pct eta eta_txt files=0 start=$SECONDS last=$SECONDS

  while IFS= read -r line; do
    read -r bytes _ speed _ <<<"$line"
    bytes=${bytes//,/}
    [[ $bytes =~ ^[0-9]+$ ]] || continue
    [[ $line =~ xfr#([0-9]+) ]] && files=${BASH_REMATCH[1]}

    ((SECONDS - last >= 2 && bytes > 0)) || continue
    last=$SECONDS

    pct=$((bytes * 100 / total_bytes))
    ((pct > 100)) && pct=100
    eta=$(((SECONDS - start) * (total_bytes - bytes) / bytes))
    ((eta < 0)) && eta=0
    printf -v eta_txt '%d:%02d' $((eta / 60)) $((eta % 60))

    notify_progress "$pct" "$files/$total_files archivos · $speed · quedan $eta_txt"
  done
}

sync_photos() {
  local src="$MOUNT_POINT/DCIM/" stats total_files total_bytes status msg mp4
  local opts=(-rtu --no-perms -O --modify-window=1 --exclude="CANONMSC")

  mkdir -p "$DEST_DIR"

  # No copiar el .MOV si en la misma carpeta de destino ya está su .mp4
  while IFS= read -r -d '' mp4; do
    opts+=(--exclude="/${mp4%.*}.MOV")
  done < <(find "$DEST_DIR" -type f -iname '*.mp4' -printf '%P\0')

  notification "Sincronizando..." "Buscando fotos nuevas..."

  # Simulación previa: cuánto hay que copiar realmente
  if ! stats=$(LC_ALL=C rsync "${opts[@]}" --dry-run --stats "$src" "$DEST_DIR/" 2>>"$LOG_FILE"); then
    log "ERROR: Fallo al analizar la tarjeta."
    return 1
  fi
  total_files=$(awk -F': ' '/^Number of regular files transferred/ {gsub(/[^0-9]/, "", $2); print $2}' <<<"$stats")
  total_bytes=$(awk -F': ' '/^Total transferred file size/ {gsub(/[^0-9]/, "", $2); print $2}' <<<"$stats")

  if ((${total_files:-0} == 0)); then
    msg="No hay archivos nuevos."
  else
    msg="Copiando $total_files archivos ($(numfmt --to=iec-i --suffix=B "$total_bytes"))..."
  fi
  log "$msg"
  notify_progress 0 "$msg"
  ((${total_bytes:-0} > 0)) || total_bytes=1

  LC_ALL=C rsync "${opts[@]}" --info=progress2 --no-inc-recursive --outbuf=N \
    --log-file="$LOG_FILE" "$src" "$DEST_DIR/" 2>>"$LOG_FILE" |
    stdbuf -oL tr '\r' '\n' |
    show_progress "$total_bytes" "${total_files:-0}"
  status=${PIPESTATUS[0]}

  return "$status"
}

rofi_cmd() {
  rofi_core --noctalia -mesg "Acción para CANON_DC:"
}

[[ -z "$DEVICE" ]] && {
  if ! [[ $FLAG == "--mount-copy" ]]; then
    log "ERROR: Tarjeta no detectada."
    notification "Error" "Tarjeta no detectada." "dialog-error"
  fi
  exit 1
}

# Comprobamos el estado actual antes de mostrar el menú
MOUNT_POINT=$(lsblk -no MOUNTPOINT "$DEVICE")

if [[ -n "$MOUNT_POINT" ]]; then
  create_mount_link
  MENU_OPTIONS="Sincronizar y Extraer\nSolo Desmontar"
else
  MENU_OPTIONS="Sincronizar y Extraer\nSolo Montar"
fi

# Mostrar el menú
if [[ $FLAG == "--mount-copy" ]]; then
  ACTION="Sincronizar y Extraer"
else
  ACTION=$(echo -e "$MENU_OPTIONS" | rofi_cmd)
  [[ -z "$ACTION" ]] && exit 0
fi

# Lógica según la acción seleccionada
if [[ "$ACTION" == "Solo Montar" ]]; then
  log "Montando $DEVICE en modo manual..."
  udisksctl mount -b "$DEVICE" >>"$LOG_FILE" 2>&1 || {
    notification "Error Crítico" "Fallo al montar." "dialog-error"
    exit 1
  }
  MOUNT_POINT=$(lsblk -no MOUNTPOINT "$DEVICE")
  create_mount_link
  log "SUCCESS: Tarjeta montada."
  notification "Montado" "Tarjeta lista para uso manual." "folder-open"
  exit 0
fi

if [[ "$ACTION" == "Solo Desmontar" ]]; then
  log "Desmontando $DEVICE en modo manual..."
  udisksctl unmount -b "$DEVICE" >>"$LOG_FILE" 2>&1 &&
    { remove_mount_link; notification "Tarjeta Segura" "Puedes extraer la SD." "media-eject"; } ||
    notification "Error" "Fallo de desmontaje." "dialog-error"
  exit 0
fi

if [[ "$ACTION" == "Sincronizar y Extraer" ]]; then
  # 1. Asegurar montaje si no estaba montada
  if [[ -z "$MOUNT_POINT" ]]; then
    log "Montando $DEVICE para sincronización..."
    udisksctl mount -b "$DEVICE" >>"$LOG_FILE" 2>&1 || {
      notification "Error Crítico" "Fallo al montar." "dialog-error"
      exit 1
    }
    MOUNT_POINT=$(lsblk -no MOUNTPOINT "$DEVICE")
    create_mount_link
  fi

  # 2. Sincronización
  RESULT="Fotos actualizadas."
  if [[ -d "$MOUNT_POINT/DCIM" ]]; then
    if sync_photos; then
      log "SUCCESS: Sincronizado."
    else
      log "ERROR: Fallo parcial en rsync."
      RESULT="Hubo errores al sincronizar. Revisa el log."
    fi
  else
    log "WARNING: No se encontró DCIM."
    RESULT="Carpeta DCIM ausente."
  fi

  # 3. Extracción (un solo aviso final, para que no se pisen)
  udisksctl unmount -b "$DEVICE" >>"$LOG_FILE" 2>&1 &&
    { remove_mount_link; notification "Tarjeta Segura" "$RESULT Puedes extraer la SD." "media-eject"; } ||
    notification "Error" "$RESULT No extraer la tarjeta: fallo de desmontaje." "dialog-error"

fi
