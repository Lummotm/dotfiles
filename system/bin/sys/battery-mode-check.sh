#!/usr/bin/env bash
# shellcheck source=/dev/null
[[ -f "$HOME/bin/lib/elevate.sh" ]] && source "$HOME/bin/lib/elevate.sh"
if ! declare -F root >/dev/null 2>&1; then root() { sudo "$@"; }; fi
source "$HOME/bin/pickers/dependencies/core.sh"

# Timeout del picker (segundos), lo aplica core.sh
PICKER_TIMEOUT=8
LOG_FILE="$HOME/.logs/noctalia-pickers.log"
mkdir -p "$(dirname "$LOG_FILE")"

log_debug() {
  printf '[%s] BATTERY pid=%s %s\n' "$(date '+%F %T.%3N')" "$$" "$*" >>"$LOG_FILE"
}

BAT_PATH=""

for battery in /sys/class/power_supply/BAT*; do
  if [[ -f "$battery/charge_control_end_threshold" ]]; then
    BAT_PATH="$battery/charge_control_end_threshold"
    break
  fi
done

# Revisar primero si existe el control de carga (las torres no lo tienen).
# No exigimos que el cargador esté conectado: el cambio se aplicará al próximo
# ciclo de carga.
if [[ -z "$BAT_PATH" ]]; then
  log_debug "NO_THRESHOLD engine=${PICKER_ENGINE:-<unset>}"
  exit 0
fi

rofi_cmd() {
  rofi_core -w "$CHARS" \
    -c 'textbox{ padding: 5px;}' \
    -c "listview {lines: $LINES; columns:$COLUMNS;}" \
    -p "Select Menu:" \
    -sort \
    -kb-accept-alt "" \
    -kb-custom-1 "Shift+Return"
}

OPT_DESKTOP="󰚥 Desktop Mode (Cap at 80%)"
OPT_FULL="󱊣 Full Charge (100%)"

# Cuando se entra desde un entry del launcher de Noctalia, el launcher padre
# necesita terminar de cerrarse antes de que pueda abrirse este segundo dmenu.
[[ "${PICKER_ENGINE:-}" == "noctalia" ]] && sleep 1

log_debug "OPEN_MENU engine=${PICKER_ENGINE:-<unset>} path=$BAT_PATH timeout=$PICKER_TIMEOUT"
CHOICE=$(echo -e "$OPT_FULL\n$OPT_DESKTOP" | rofi_cmd)
log_debug "MENU_RESULT choice=$CHOICE"

# Timeout o Escape: no tocar nada
[[ -z "$CHOICE" ]] && exit 0

if [[ "$CHOICE" == "$OPT_FULL" ]]; then
  printf '%s\n' 100 | root_write "$BAT_PATH"
  log_debug "SET threshold=100 rc=$?"
  notify-send "Carga al 100%" -i battery-full
else
  printf '%s\n' 80 | root_write "$BAT_PATH"
  log_debug "SET threshold=80 rc=$?"
  notify-send "Carga al 80%" -i battery-good
fi
