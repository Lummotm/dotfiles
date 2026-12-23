#!/usr/bin/env bash

# Don't wanna dupe scripts
SCRIPTS=(
  "battery-notification.sh"
)
STATUS=0
for power_supply in /sys/class/power_supply/*; do
  if [[ -r "$power_supply/type" && "$(cat "$power_supply/type")" == "Mains" &&
    -r "$power_supply/online" ]]; then
    STATUS=$(<"$power_supply/online")
    break
  fi
done

for s in "${SCRIPTS[@]}"; do
  pkill -f "$s"
done

# No arrancar polkit-gnome: Noctalia registra su propio agente Polkit.
# Lanzar ambos provoca "An authentication agent already exists".
# awww-daemon &
# dunst &
# sunsetr &
# $HOME/bin/utils/start-talis.sh &
mpd-mpris &
# bluetoothctl power off &

"$HOME/bin/sys/mute-sound.sh"
"$HOME"/bin/sys/monitor-toggle.sh startup
mpc stop

# Mantener la batería del portátil al 80 % por defecto. El script comprueba
# si el hardware expone charge_control_end_threshold y sale en un sobremesa.
"$HOME/bin/sys/init-power.sh"

# Launch stuff when on charger
if [[ "$STATUS" == "1" ]]; then
  # steam 2>&1 &
  true
else
  brightnessctl set 20%
fi

# {
#   "$HOME"/bin/sys/battery-mode-check.sh
#   "$HOME"/bin/sys/battery-notification.sh
# } &

{
  # Deberia de esperar a que se busque wifi antes de sync
  sleep 2
  "$HOME"/bin/sys/sync-git.sh ~/Documents/Obsidian/ ~/Documents/Keepass/
} &

{
  # Now its a standalone script, and automatically creates the desktop shortcuts
  "$HOME"/bin/utils/mount-crucial.sh
  "$HOME"/bin/utils/mount-canon.sh --mount-copy
  "$HOME/bin/sys/autobackup-loop.sh"
} &

# Legacy from my wallpaper selector
# {
#   sleep 2
#   # $HOME/bin/ui/wallpaper-randomizer.sh --score
#   # "$HOME"/bin/pickers/bgselector/bgselector --cache
#   # "$HOME"/.config/hypr/bin/gen-art.sh
# } &

{
  "$HOME"/bin/utils/parse-books-from-library.py
  "$HOME/bin/utils/create-desktops"
} &
