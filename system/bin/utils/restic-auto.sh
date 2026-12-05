#!/usr/bin/env bash
# Backup automático con restic. Muestra el progreso en pantalla y lo guarda en un log.
# Uso: restic-auto.sh [--setup] [directorio ...]
#   --setup      crea el fichero de contraseña (se usa al abrir la terminal)
#   RESTIC_TERM  fuerza un emulador concreto (kitty, foot, gnome-terminal, konsole, xterm...)
set -uo pipefail

REPO="$HOME/mnt/Crucial_X9/Backups/restic-backups"
MOUNT_POINT="$HOME/mnt/Crucial_X9"
PASS_FILE="$HOME/.config/restic/pass"
LOG="$HOME/.cache/restic-auto.log"
EXCLUDES=(--exclude .venv --exclude __pycache__ --exclude .git)

DEFAULT_DIRS=(
  "$HOME/Documents"
  "$HOME/Music"
  "$HOME/Pictures"
  "$HOME/Library"
  "$HOME/dotfiles"
  "$HOME/.ssh"
  "$HOME/Projects/univ"
  "$HOME/Projects/learning-projects"
)

SETUP=0
ARGS=()
for a in "$@"; do
  if [[ "$a" == "--setup" ]]; then SETUP=1; else ARGS+=("$a"); fi
done

if ((${#ARGS[@]} > 0)); then DIRS=("${ARGS[@]}"); else DIRS=("${DEFAULT_DIRS[@]}"); fi

mkdir -p "$(dirname "$LOG")"

# Escribe en pantalla y en el log
log() { echo "$(date '+%F %T') $*" | tee -a "$LOG"; }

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

# 1. Disco no montado: avisar y salir
if ! mountpoint -q "$MOUNT_POINT"; then
  log "Disco no montado en $MOUNT_POINT, backup omitido"
  notify-send "Backup restic: disco no montado, omitido" -t 500
  exit 0
fi

# 2. Contraseña
if [[ "$SETUP" -eq 1 ]]; then
  [[ -s "$PASS_FILE" ]] || create_pass_file
elif [[ ! -s "$PASS_FILE" ]]; then
  log "Falta el fichero de contraseña, abriendo terminal para crearlo"
  notify-send "Backup restic: falta la contraseña. Abriendo terminal para crearla." -t 500
  if open_terminal; then
    exit 0
  fi
  log "Sin contraseña y sin terminal disponible"
  notify-send "Backup restic: no encuentro ningún emulador de terminal" -t 500
  exit 1
fi

export RESTIC_PASSWORD_FILE="$PASS_FILE"

# 3. Repositorio: crearlo solo si no existe
if [[ ! -f "$REPO/config" ]]; then
  log "Creando repositorio en $REPO"
  restic -r "$REPO" init 2>&1 | tee -a "$LOG" || {
    log "No se pudo crear el repositorio"
    exit 1
  }
fi

# 4. Backup
cd "$HOME" || exit 1
errors=0
for d in "${DIRS[@]}"; do
  if [[ ! -d "$d" ]]; then
    log "Saltando: $d (no existe)"
    continue
  fi
  TAG=$(basename "$d" | sed 's/^\.//; s/ /_/g')
  log "Respaldando: $d (etiqueta: $TAG)"
  if nice -n 19 restic -r "$REPO" backup "$d" --tag "$TAG" "${EXCLUDES[@]}" 2>&1 | tee -a "$LOG"; then
    log "OK: $d"
  else
    log "Error en: $d"
    errors=$((errors + 1))
  fi
done

log "Aplicando política de retención"
if restic -r "$REPO" forget --keep-daily 7 --keep-weekly 4 --keep-monthly 6 --prune 2>&1 | tee -a "$LOG"; then
  log "Retención aplicada"
else
  log "Error en forget/prune"
  errors=$((errors + 1))
fi

# 5. Resumen
if ((errors > 0)); then
  log "=== Terminado con $errors error(es) ==="
  notify-send "Backup restic: $errors error(es). Revisa $LOG"
else
  log "=== Terminado sin errores ==="
  notify-send "Backup restic terminado correctamente"
fi

# Si se abrió en terminal para crear la contraseña, dejarla abierta
if [[ "$SETUP" -eq 1 ]]; then
  read -rp "Pulsa Enter para cerrar..."
fi
