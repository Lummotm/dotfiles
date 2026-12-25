#!/usr/bin/env bash
# center-noctalia.sh - hub de pickers para el launcher de Noctalia.
#
#   center-noctalia.sh --list      imprime las opciones, una por linea
#   center-noctalia.sh "<opcion>"  ejecuta la opcion (Noctalia pasa {selection})
#   center-noctalia.sh             menu interactivo (fallback rofi/tofi)

source "$HOME/bin/pickers/dependencies/core.sh"

P="$HOME/bin/pickers"
LOG_DIR="$HOME/logs"
LOG_FILE="$LOG_DIR/noctalia-pickers.log"
mkdir -p "$LOG_DIR"

log_debug() {
  printf '[%s] %s\n' "$(date '+%F %T.%3N')" "$*" >>"$LOG_FILE"
}

log_debug "START pid=$$ argv=$* env_engine=${PICKER_ENGINE:-<unset>}"
trap 'rc=$?; log_debug "EXIT pid=$$ rc=$rc choice=${choice:-<unset>}"; exit "$rc"' EXIT

pick_color() { yad --color --title="Selector" | wl-copy; }

# Orden de la lista y comando asociado a cada opcion
ORDER=(Audio Network Monitor Brightness Bluetooth Backup Music Killer Mount "Color Picker" Icons Notes Documents Themes)
declare -A ACTIONS=(
  [Audio]="$P/audio.sh"
  [Network]="$P/ronema/network.sh"
  [Monitor]="$P/monitors.sh"
  [Brightness]="$P/brightness.sh"
  [Bluetooth]="$P/bluetooth.sh"
  [Killer]="$P/process-killer.sh"
  [Music]="$P/music.sh"
  [Mount]="$P/mount.sh"
  ["Color Picker"]=pick_color
  [Icons]="$P/nerd-icons.sh"
  [Notes]="$P/notes.sh"
  [Documents]="$P/document-opener.sh"
  [Themes]="$P/theme-selector.sh"
  [Backup]="$P/backup.sh"
)

# Charge Mode: solo en portatil enchufado
if compgen -G "/sys/class/power_supply/BAT*" >/dev/null &&
  [[ $(cat /sys/class/power_supply/AC0/online 2>/dev/null) == 1 ]]; then
  ORDER+=("Charge Mode")
  ACTIONS["Charge Mode"]="$HOME/bin/sys/battery-mode-check.sh"
fi

trim() {
  local s="${1#"${1%%[![:space:]]*}"}"
  printf '%s' "${s%"${s##*[![:space:]]}"}"
}

if [[ "$1" == "--list" ]]; then
  log_debug "LIST count=${#ORDER[@]}"
  printf '%s\n' "${ORDER[@]}"
  exit 0
fi

if [[ -n "$1" ]]; then
  # Noctalia puede expandir "{selection}" como varios argumentos cuando la
  # selección contiene espacios (por ejemplo, "Charge Mode").
  choice=$(trim "$*")
  export PICKER_ENGINE="${PICKER_ENGINE:-noctalia}"
  log_debug "ARG choice_raw=$* choice=$choice engine=$PICKER_ENGINE"
else
  export PICKER_ENGINE="${PICKER_ENGINE:-rofi}"
  choice=$(printf '%s\n' "${ORDER[@]}" | rofi_core -w "35ch" -p "Select Menu:")
  choice=$(trim "$choice")
  log_debug "INTERACTIVE choice=$choice engine=$PICKER_ENGINE"
fi

if [[ -n "${ACTIONS[$choice]}" ]]; then
  # Noctalia no siempre conserva las variables del entry al ejecutar el
  # comando. Forzar el engine evita que los pickers intenten abrir rofi.
  log_debug "ACTION choice=$choice action=${ACTIONS[$choice]} forced_engine=noctalia"
  PICKER_ENGINE=noctalia "${ACTIONS[$choice]}"
  rc=$?
  log_debug "ACTION_DONE choice=$choice rc=$rc"
  exit "$rc"
else
  log_debug "NO_ACTION choice=$choice"
fi
