#!/usr/bin/env bash
# Backup automático con restic. Muestra el progreso en pantalla y lo guarda en un log.
# Genera UN solo snapshot (etiqueta "auto") con todas las carpetas dentro.
# Uso: restic-auto.sh [--setup] [--force] [directorio ...]
#   --setup      crea el fichero de contraseña (se usa al abrir la terminal)
#   --force      ignora el límite de "backup reciente" (12 h)
#   RESTIC_TERM  fuerza un emulador concreto (kitty, foot, gnome-terminal, konsole, xterm...)
set -uo pipefail

REPO="$HOME/mnt/Crucial_X9/Backups/restic-backups"
MOUNT_POINT="$HOME/mnt/Crucial_X9"
MIRROR_MOUNT="$HOME/mnt/USB_LLAVERO"      # punto de montaje del pendrive (label USB_LLAVERO)
MIRROR_DIR="$MIRROR_MOUNT/restic-backups" # destino de la copia del repo
PASS_FILE="$HOME/.config/restic/pass"
LOG="$HOME/.logs/restic-auto.log"
STAMP="$HOME/.cache/restic-auto.last"        # último backup correcto
PRUNE_STAMP="$HOME/.cache/restic-auto.prune" # última retención/prune
PRUNE_INTERVAL=$((7 * 24 * 3600))            # forget/prune como máximo 1 vez por semana
MOUNT_WAIT=60                                # segundos esperando a que monte el disco
TAG="auto"
EXCLUDES=(--exclude .venv --exclude __pycache__)

DEFAULT_DIRS=(
  "$HOME/Documents"
  "$HOME/Music"
  "$HOME/Pictures"
  "$HOME/Library"
  "$HOME/Videos/"
  "$HOME/dotfiles"
  "$HOME/.ssh"
  "$HOME/Projects/univ"
  "$HOME/Projects/learning-projects"
  "$HOME/.local/share/com.github.johnfactotum.Foliate/library/"
)

SETUP=0
FORCE=0
ARGS=()
for a in "$@"; do
  case "$a" in
  --setup) SETUP=1 ;;
  --force) FORCE=1 ;;
  *) ARGS+=("$a") ;;
  esac
done

if ((${#ARGS[@]} > 0)); then DIRS=("${ARGS[@]}"); else DIRS=("${DEFAULT_DIRS[@]}"); fi

mkdir -p "$(dirname "$LOG")"

# Escribe en pantalla y en el log
log() { echo "$(date '+%F %T') $*" | tee -a "$LOG"; }

# Segundos desde la última modificación de un fichero (muy grande si no existe)
age() {
  if [[ -f "$1" ]]; then echo $(($(date +%s) - $(stat -c %Y "$1"))); else echo 999999999; fi
}

create_pass_file() {
  local p1 p2
  mkdir -p "$(dirname "$PASS_FILE")"
  while true; do
    read -rs -p "Contraseña del repositorio restic: " p1
    echo
    read -rs -p "Confirma contraseña: " p2
    echo
    [[ -n "$p1" && "$p1" == "$p2" ]] && break
    echo "No coinciden o están vacías. Inténtalo de nuevo."
  done
  (
    umask 077
    printf '%s' "$p1" >"$PASS_FILE"
  )
  echo "Contraseña guardada en $PASS_FILE"
}

# Abre el script en una terminal gráfica, probando varias en orden
open_terminal() {
  local cmd=("$0" --setup "${ARGS[@]}")
  if [[ -n "${RESTIC_TERM:-}" ]]; then
    "$RESTIC_TERM" -e "${cmd[@]}" && return 0
  fi
  local t
  for t in kitty foot alacritty wezterm gnome-terminal konsole xfce4-terminal xterm x-terminal-emulator; do
    command -v "$t" >/dev/null || continue
    case "$t" in
    gnome-terminal) gnome-terminal -- "${cmd[@]}" ;;
    xfce4-terminal) xfce4-terminal -x "${cmd[@]}" ;;
    *) "$t" -e "${cmd[@]}" ;;
    esac
    return 0
  done
  return 1
}

log "=== Inicio de backup restic ==="
notify-send "Backup restic: iniciando..." -t 1000

# 1. Disco: esperar un poco a que monte; si no, avisar y salir
waited=0
while ! mountpoint -q "$MOUNT_POINT"; do
  if ((waited >= MOUNT_WAIT)); then
    log "Disco no montado en $MOUNT_POINT tras ${MOUNT_WAIT}s, backup omitido"
    notify-send "Backup restic: disco no montado, omitido" -t 2000
    exit 0
  fi
  sleep 5
  waited=$((waited + 5))
done

# Contraseña
if [[ "$SETUP" -eq 1 ]]; then
  [[ -s "$PASS_FILE" ]] || create_pass_file
elif [[ ! -s "$PASS_FILE" ]]; then
  log "Falta el fichero de contraseña, abriendo terminal para crearlo"
  notify-send "Backup restic: falta la contraseña. Abriendo terminal para crearla." -t 1000
  if open_terminal; then
    exit 0
  fi
  log "Sin contraseña y sin terminal disponible"
  notify-send "Backup restic: no encuentro ningún emulador de terminal" -t 1000
  exit 1
fi

export RESTIC_PASSWORD_FILE="$PASS_FILE"

# Repositorio: crearlo solo si no existe
if [[ ! -f "$REPO/config" ]]; then
  log "Creando repositorio en $REPO"
  restic -r "$REPO" init 2>&1 | tee -a "$LOG"
  if [[ ${PIPESTATUS[0]} -ne 0 ]]; then
    log "No se pudo crear el repositorio"
    exit 1
  fi
fi

# Backup: un único snapshot con todas las carpetas.
# Las rutas dentro de $HOME se pasan de forma relativa para que la vista
# montada muestre, por ejemplo, "Pictures" en vez de "home/davidn/Pictures".
cd "$HOME" || exit 1
errors=0
existing=()
backup_paths=()
for d in "${DIRS[@]}"; do
  if [[ -d "$d" ]]; then
    existing+=("$d")
    case "$d" in
    "$HOME"/*) backup_paths+=("${d#"$HOME"/}") ;;
    *) backup_paths+=("$d") ;;
    esac
  else
    log "Saltando: $d (no existe)"
  fi
done

if ((${#existing[@]} == 0)); then
  log "Ninguna carpeta existe, nada que respaldar"
  exit 1
fi

log "Respaldando ${#backup_paths[@]} carpetas en un solo snapshot (etiqueta: $TAG)"
nice -n 19 restic -r "$REPO" backup "${backup_paths[@]}" --tag "$TAG" "${EXCLUDES[@]}" 2>&1 | tee -a "$LOG"
rc=${PIPESTATUS[0]}
# 0 = OK, 3 = snapshot creado pero algún archivo no se pudo leer
if [[ $rc -eq 0 || $rc -eq 3 ]]; then
  log "Backup OK (código $rc)"
  touch "$STAMP"
else
  log "Error en el backup (código $rc)"
  errors=$((errors + 1))
fi

# Retención y prune: como máximo una vez por semana, y solo si el backup fue bien
if ((errors == 0)) && (($(age "$PRUNE_STAMP") > PRUNE_INTERVAL)); then
  log "Aplicando política de retención"
  restic -r "$REPO" forget --tag "$TAG" --group-by host,tags \
    --keep-daily 7 --keep-weekly 4 --keep-monthly 6 --prune 2>&1 | tee -a "$LOG"
  if [[ ${PIPESTATUS[0]} -eq 0 ]]; then
    log "Retención aplicada"
    touch "$PRUNE_STAMP"
  else
    log "Error en forget/prune"
    errors=$((errors + 1))
  fi
fi

# Copia espejo del repo al USB_LLAVERO, solo si está montado y el backup fue bien
if ((errors == 0)); then
  if mountpoint -q "$MIRROR_MOUNT"; then
    log "Copiando el repositorio a $MIRROR_DIR con rsync"
    mkdir -p "$MIRROR_DIR"
    nice -n 19 rsync -rt --modify-window=1 --delete --info=progress2 "$REPO/" "$MIRROR_DIR/" 2>&1 | tee -a "$LOG"
    rc=${PIPESTATUS[0]}
    if [[ $rc -eq 0 ]]; then
      log "Copia a USB_LLAVERO OK"
    else
      log "Error en rsync a USB_LLAVERO (código $rc)"
      errors=$((errors + 1))
    fi
  else
    log "USB_LLAVERO no montado en $MIRROR_MOUNT, copia espejo omitida"
  fi
fi

# Resumen
if ((errors > 0)); then
  log "=== Terminado con $errors error(es) ==="
  notify-send "Backup restic: $errors error(es). Revisa $LOG" -t 2000
else
  log "=== Terminado sin errores ==="
  notify-send "Backup restic terminado correctamente" -t 1000
fi

# Si se abrió en terminal para crear la contraseña, dejarla abierta
if [[ "$SETUP" -eq 1 ]]; then
  read -rp "Pulsa Enter para cerrar..."
fi
