#!/usr/bin/env bash

notify-send -t 1000 "Shuting Down"

mpc stop
systemd-inhibit \
  --what=handle-lid-switch \
  --who="PowerMenu" \
  --why="Git sync before poweroff" \
  --mode=block \
  bash -c '
    pre_shutdown() {
      local restic_view="$HOME/restic-view"

      # `restic mount` permanece ejecutándose en primer plano; al terminar
      # el proceso, FUSE desmonta automáticamente la vista.
      local restic_pids
      restic_pids="$(pgrep -f "restic .* mount .*${restic_view}" || true)"
      if [[ -n "$restic_pids" ]]; then
        notify-send -t 1500 "Cerrando vista de Restic"
        kill $restic_pids 2>/dev/null || true
      fi

      "$HOME/bin/sys/sync-git.sh" "$HOME/Documents/Obsidian/" "$HOME/Documents/Keepass/"
    }

    timeout --kill-after=5 10 bash -c "$(declare -f pre_shutdown); pre_shutdown"
  '
