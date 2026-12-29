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

compositor_list_outputs() {
  local compositor="${1:-$(compositor_detect)}"
  case "$compositor" in
  niri)
    niri msg --json outputs |
      jq -r 'to_entries[] | select(.value.logical != null) | .key'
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
    niri msg --json outputs | jq -e --arg name "$name" 'has($name)' >/dev/null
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
    niri msg output "$name" "$state"
    ;;
  hyprland)
    if [[ "$state" == "off" ]]; then
      hyprctl eval "hl.monitor({ output = '$name', disabled = true })"
    else
      hyprctl eval "hl.monitor({ output = '$name', disabled = false, mode = 'preferred', position = 'auto', scale = 1 })"
      hyprctl eval "hl.dispatch('dpms', 'on $name')"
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
    niri msg action power-off-monitors
    ;;
  hyprland)
    hyprctl eval "hl.dispatch('dpms', 'off')"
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
