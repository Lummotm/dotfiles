#!/usr/bin/env bash
# Utilidades compartidas para detectar el compositor activo y abstraer
# operaciones básicas. Añadir un compositor nuevo aquí y en COMPOSITORS
# de install/install.sh; los scripts y temas no necesitan cambios.

compositor_detect() {
  local c="${COMPOSITOR:-}"
  if [[ -n "$c" ]]; then
    printf '%s\n' "${c,,}"
    return 0
  fi

  # 1. Priorizar variables de entorno de la sesión actual
  if [[ -n "${NIRI_SOCKET:-}" ]]; then
    echo niri
  elif [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]]; then
    echo hyprland
  elif [[ -n "${SWAYSOCK:-}" ]]; then
    echo sway
  # 2. Fallback por procesos
  elif pgrep -x niri-session >/dev/null 2>&1 || pgrep -x niri >/dev/null 2>&1; then
    echo niri
  elif pgrep -x Hyprland >/dev/null 2>&1; then
    echo hyprland
  elif pgrep -x sway >/dev/null 2>&1; then
    echo sway
  else
    local desktop="${XDG_CURRENT_DESKTOP:-${XDG_SESSION_DESKTOP:-}}"
    desktop="${desktop%%:*}"
    printf '%s\n' "${desktop,,}"
  fi
}

_niri_ensure_socket() {
  if [[ -n "${NIRI_SOCKET:-}" && -S "$NIRI_SOCKET" ]]; then
    return 0
  fi

  local runtime_dir="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
  local sock
  sock="$(
    find "$runtime_dir" -maxdepth 1 -type s -name 'niri*.sock' -printf '%T@ %p\0' 2>/dev/null |
      sort -zk1,1nr |
      head -zn1 |
      cut -zd' ' -f2- |
      tr -d '\0'
  )"

  if [[ -n "$sock" && -S "$sock" ]]; then
    export NIRI_SOCKET="$sock"
    return 0
  fi

  echo "niri: no se encontró ningún socket activo en $runtime_dir" >&2
  return 1
}

_niri_outputs_json() {
  _niri_ensure_socket || return 1
  niri msg --json outputs
}

compositor_list_outputs() {
  local compositor="${1:-$(compositor_detect)}"
  case "$compositor" in
  niri)
    local json
    json="$(_niri_outputs_json)" || return 1
    if command -v jq >/dev/null 2>&1; then
      printf '%s\n' "$json" | jq -r 'to_entries[] | select(.value.logical != null) | .key'
    else
      printf '%s\n' "$json" | python3 -c '
import json, sys
data = json.load(sys.stdin)
for name, info in data.items():
    if isinstance(info, dict) and info.get("logical") is not None:
        print(name)
'
    fi
    ;;
  hyprland)
    hyprctl monitors -j | jq -r '.[].name'
    ;;
  sway)
    swaymsg -t get_outputs -r | jq -r '.[].name'
    ;;
  *)
    echo "compositor no soportado: $compositor" >&2
    return 1
    ;;
  esac
}

compositor_has_output() {
  local name="$1"
  local compositor="${2:-$(compositor_detect)}"
  case "$compositor" in
  niri)
    local json
    json="$(_niri_outputs_json)" || return 1
    if command -v jq >/dev/null 2>&1; then
      printf '%s\n' "$json" | jq -e --arg name "$name" 'has($name)' >/dev/null
    else
      printf '%s\n' "$json" | python3 -c '
import json, sys
data = json.load(sys.stdin)
sys.exit(0 if sys.argv[1] in data else 1)
' "$name"
    fi
    ;;
  hyprland)
    { hyprctl monitors all -j 2>/dev/null || hyprctl monitors -j; } |
      jq -e --arg name "$name" 'any(.[]; .name == $name)' >/dev/null
    ;;
  sway)
    swaymsg -t get_outputs -r | jq -e --arg name "$name" 'any(.[]; .name == $name)' >/dev/null
    ;;
  *)
    echo "compositor no soportado: $compositor" >&2
    return 1
    ;;
  esac
}

compositor_set_output() {
  local name="$1"
  local state="$2"
  local compositor="${3:-$(compositor_detect)}"
  case "$compositor" in
  niri)
    _niri_ensure_socket || return 1
    niri msg output "$name" "$state"
    ;;
  hyprland)
    if [[ "$state" == "off" ]]; then
      hyprctl keyword monitor "$name,disable"
    else
      hyprctl keyword monitor "$name,preferred,auto,1"
      hyprctl dispatch dpms on "$name" >/dev/null 2>&1 || true
    fi
    ;;
  sway)
    swaymsg output "$name" "$state"
    ;;
  *)
    echo "compositor no soportado: $compositor" >&2
    return 1
    ;;
  esac
}

compositor_power_off_monitors() {
  local compositor="${1:-$(compositor_detect)}"
  case "$compositor" in
  niri)
    _niri_ensure_socket || return 1
    niri msg action power-off-monitors
    ;;
  hyprland)
    hyprctl dispatch dpms off
    ;;
  sway)
    swaymsg "output * dpms off"
    ;;
  *)
    echo "compositor no soportado: $compositor" >&2
    return 1
    ;;
  esac
}

compositor_reload_config() {
  local compositor="${1:-$(compositor_detect)}"
  case "$compositor" in
  niri)
    _niri_ensure_socket || return 1
    niri msg action reload-config
    ;;
  hyprland)
    hyprctl reload
    ;;
  sway)
    swaymsg reload
    ;;
  *)
    return 1
    ;;
  esac
}
