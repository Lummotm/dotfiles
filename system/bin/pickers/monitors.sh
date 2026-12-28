#!/usr/bin/env bash
source "$HOME/bin/pickers/dependencies/core.sh"
source "$HOME/bin/lib/compositor.sh"

CONFIG_STR="$HOME/dotfiles/system/.config/niri/monitors.kdl"
PY_TOGGLE="$HOME/.config/niri/bin/niri_prop_toggle.py"

INTERNAL="eDP-1"
EXT_HDMI="HDMI-A-1"
EXT_DP="DP-1"
ROTATED_FLAG="/tmp/monitor-rotated-flag"

LAPTOP_ONLY=" Only Laptop"
EXT_ONLY="󰍹 Only External"
ROTATE=" Swap to Vertical"
TOGGLE_OFF="󰶐 All Off"
TOGGLE_ON="󰍺 All On"

rofi_cmd() {
  rofi_core -p "Select an option:"
}

COMPOSITOR="$(compositor_detect)"

if [ -f "$ROTATED_FLAG" ]; then
  ROTATE=" Swap to Horizontal"
fi

if grep -q '^include "monitor-modes/external-right.kdl"' "$CONFIG_STR" 2>/dev/null; then
  SIDE_TOGGLE="󰹑 External Left"
else
  SIDE_TOGGLE="󰹈 External Right"
fi

monitor_toggle_cmd() {
  compositor_set_output "$1" "$2"
}

monitor_rotate() {
  local FIELD="HDMI-A-1"
  local PROPERTY="transform \"90\""

  python3 "$PY_TOGGLE" "$CONFIG_STR" "$FIELD" "$PROPERTY"
}

options="$LAPTOP_ONLY\n$EXT_ONLY\n$TOGGLE_ON\n$TOGGLE_OFF"
if [[ "$COMPOSITOR" == "niri" ]]; then
  options+="\n$ROTATE\n$SIDE_TOGGLE"
fi
selected=$(echo -e "$options" | rofi_cmd)

case "$selected" in
"$LAPTOP_ONLY")
  monitor_toggle_cmd "$INTERNAL" on
  monitor_toggle_cmd "$EXT_HDMI" off
  monitor_toggle_cmd "$EXT_DP" off
  ;;
"$EXT_ONLY")
  monitor_toggle_cmd "$EXT_HDMI" on
  monitor_toggle_cmd "$EXT_DP" on
  monitor_toggle_cmd "$INTERNAL" off
  ;;
"$TOGGLE_ON")
  monitor_toggle_cmd "$EXT_HDMI" on
  monitor_toggle_cmd "$EXT_DP" on
  monitor_toggle_cmd "$INTERNAL" on
  ;;
"$TOGGLE_OFF")
  compositor_power_off_monitors
  ;;
"$SIDE_TOGGLE")
  if [[ "$COMPOSITOR" == "niri" ]]; then
    python3 "$PY_TOGGLE" "$CONFIG_STR" "monitor-modes/external-right.kdl" "include"
    python3 "$PY_TOGGLE" "$CONFIG_STR" "monitor-modes/external-left.kdl" "include"
    compositor_reload_config
  fi
  ;;
"$ROTATE")
  if [[ "$COMPOSITOR" == "niri" ]]; then
    if [ -f "$ROTATED_FLAG" ]; then
      monitor_rotate
      rm "$ROTATED_FLAG"
    else
      monitor_rotate
      touch "$ROTATED_FLAG"
    fi
    if niri msg outputs | grep -qE "($EXT_HDMI|$EXT_DP)"; then
      sleep 1
      monitor_toggle_cmd "$INTERNAL" off
    fi
  fi
  ;;
esac
