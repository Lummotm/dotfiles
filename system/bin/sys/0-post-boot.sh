#!/usr/bin/env bash

# Don't wanna dupe scripts
SCRIPTS=(
  "battery-notification.sh"
)
STATUS=$(cat /sys/class/power_supply/AC0/online)

for s in "${SCRIPTS[@]}"; do
  pkill -f "$s"
done

/usr/lib/polkit-gnome/polkit-gnome-authentication-agent-1 &
# awww-daemon &
# dunst &
# sunsetr &
# $HOME/bin/utils/start-talis.sh &
mpd-mpris &
# bluetoothctl power off &

"$HOME"/bin/sys/mute-sound.sh
"$HOME"/bin/sys/monitor-toggle.sh startup
mpc stop

# Launch stuff when on charger
if [[ "$STATUS" == "1" ]]; then
  # steam 2>&1 &
  True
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
  if [[ "$STATUS" == "1" ]]; then
    "$HOME/bin/utils/restic-auto.sh"
  fi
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

{
  "$HOME/bin/sys/autobackup-loop.sh"
} &

# noctalia &

# Clipboard
cliphist wipe
wl-paste --type text --watch cliphist store &
wl-paste --type image --watch cliphist store &
