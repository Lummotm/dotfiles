#!/usr/bin/env bash
# shellcheck source=/dev/null
[[ -f "$HOME/bin/lib/elevate.sh" ]] && source "$HOME/bin/lib/elevate.sh"
if ! declare -F root >/dev/null 2>&1; then root() { sudo "$@"; }; fi

# Limitar carga de batería. No asumir que la batería se llama BAT0 (el nombre
# depende del firmware y puede cambiar entre portátiles).
for battery in /sys/class/power_supply/BAT*; do
  threshold="$battery/charge_control_end_threshold"
  if [[ -w "$threshold" || -r "$threshold" ]]; then
    printf '%s\n' 80 | root_write "$threshold"
    exit $?
  fi
done

# Equipos sin batería o sin soporte de umbral: no es un error.
exit 0
