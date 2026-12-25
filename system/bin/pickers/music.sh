#!/usr/bin/env bash
# Port a bash de https://github.com/Marco98/rofi-mpc usando core.sh
# Motor: PICKER_ENGINE=rofi|tofi|noctalia (ver core.sh)

source "$HOME/bin/pickers/dependencies/core.sh"

command -v mpc >/dev/null 2>&1 || {
  echo "music: 'mpc' not found (install mpd / mpc)" >&2
  exit 127
}

# ---------- Etiquetas (Nerd Font) ----------
TOGGLE=$'\U000f040e Play/Pause'
NEXT=$'\U000f04ad Next'
PREV=$'\U000f04ae Prev'
STOP=$'\U000f06c9 Clear'
LIST=$'\uf03a Queue'

OPT_ALBUMS=$'\ue78c Albums'
OPT_ARTISTS=$'\U000f0009 Artists'
OPT_PLAYLISTS=$'\U000f0411 Playlists'
OPT_ALL_SONGS=$'\uf001 All Songs'
OPT_PLAY_ALL="[Play All]"
OPT_SHUFFLE_ALL="[Shuffle All]"
OPT_ADD_ALL="[Add All to Queue]"
OPT_EXIT="[Exit]"

# ---------- Helpers ----------
# menu "prompt" "mesg" [selected_row]   (opciones por stdin)
menu() {
  local prompt="$1" mesg="$2" row="$3"
  local args=()
  [[ -n "$row" ]] && args+=(-selected-row "$row")
  rofi_core -p "$prompt" -mesg "$mesg" -- "${args[@]}"
}

escape_markup() {
  local s="$1"
  s="${s//&/&amp;}"
  s="${s//</&lt;}"
  s="${s//>/&gt;}"
  printf '%s' "$s"
}

playlist_len() { mpc playlist | wc -l; }

# notification "titulo" "cuerpo" [icono]
notification() {
  command -v notify-send >/dev/null 2>&1 || return 0
  notify-send -r 99 -t 1500 -u low "$1" "$2" -i "${3:-multimedia-player}"
}

if ! mpc status >/dev/null 2>&1; then
  notification "Music" "Cannot connect to MPD" dialog-error
  echo "music: cannot connect to MPD (is mpd running?)" >&2
  exit 1
fi

# Notifica la pista actual, con título opcional ("Playing" por defecto)
notify_track() {
  local t
  t=$(mpc -f '[%artist% - ]%title%' current)
  notification "${1:-Playing}" "${t:-Nothing playing}" \
    "${2:-media-playback-start}"
}

toggle_playback() {
  mpc toggle >/dev/null
  if [[ "$(mpc)" == *"[playing]"* ]]; then
    notify_track "Playing"
  else
    notify_track "Paused" media-playback-pause
  fi
}

usage() {
  cat <<'EOF'
Usage: music.sh [action]

Without arguments, opens the interactive music picker.

Actions (for media keys / scripts):
  toggle, play, pause   Control playback
  next, prev, stop      Change track / stop playback
  status                Print current track and volume
  -h, --help            Show this help

Environment: PICKER_ENGINE=rofi|tofi|noctalia, PICKER_TIMEOUT=seconds
EOF
}

# Lee el estado actual (tras cambiarlo) desde mpc
mpc_flag() { mpc | grep -o "$1: [a-z]*" | head -n1 | cut -d' ' -f2; }

repeat_label() {
  if [[ "$(mpc_flag repeat)" != on ]]; then
    echo Off
  elif [[ "$(mpc_flag single)" == off ]]; then
    echo On
  else
    echo Single
  fi
}

play_last_added() { mpc play "$(playlist_len)"; }

show_all_songs() {
  local files chosen
  while true; do
    refresh_state
    files=$(mpc listall)
    chosen=$({
      printf '%s\n' "$OPT_PLAY_ALL" "$OPT_SHUFFLE_ALL" "$OPT_ADD_ALL" "$OPT_EXIT"
      printf '%s\n' "$files"
    } |
      menu "Search Song: " "$current_track")
    case "$chosen" in
    "$OPT_EXIT")
      exit 0
      ;;
    "$OPT_PLAY_ALL" | "$OPT_SHUFFLE_ALL")
      [[ -n "$files" ]] || return 0
      mpc clear >/dev/null
      printf '%s\n' "$files" | mpc add >/dev/null
      [[ "$chosen" == "$OPT_SHUFFLE_ALL" ]] && mpc random on >/dev/null
      mpc play >/dev/null
      notify_track "Playing"
      ;;
    "$OPT_ADD_ALL")
      [[ -n "$files" ]] || return 0
      printf '%s\n' "$files" | mpc add >/dev/null
      notification "Queue" "Added all songs ($(playlist_len))" media-playlist-append
      ;;
    "")
      return 0
      ;;
    *)
      mpc add "$chosen" >/dev/null
      play_last_added >/dev/null
      notify_track "Playing"
      ;;
    esac
  done
}

show_albums() {
  local chosen
  while true; do
    refresh_state
    chosen=$({
      mpc list album | grep -v '^[[:space:]]*$'
      printf '%s\n' "$OPT_EXIT"
    } | menu "Choose Album: " "$current_track")
    [[ -n "$chosen" ]] || return 0
    [[ "$chosen" == "$OPT_EXIT" ]] && exit 0
    mpc clear >/dev/null
    if mpc findadd album "$chosen" >/dev/null; then
      mpc play >/dev/null
      notify_track "Playing"
    fi
  done
}

show_artists() {
  local chosen files marked sel n uri
  while true; do
    refresh_state
    chosen=$({
      mpc list artist | grep -v '^[[:space:]]*$'
      printf '%s\n' "$OPT_EXIT"
    } | menu "Choose Artist: " "$current_track")
    [[ -n "$chosen" ]] || return 0
    [[ "$chosen" == "$OPT_EXIT" ]] && exit 0

    while true; do
      refresh_state
      files=$(mpc find artist "$chosen")
      [[ -n "$files" ]] || break

      marked=$(mpc -f '[%artist% - ]%title%' find artist "$chosen" |
        awk '{ printf "[%d] %s\n", NR, $0 }')

      sel=$({
        printf '%s\n' "$OPT_PLAY_ALL" "$OPT_SHUFFLE_ALL" "$OPT_ADD_ALL" "$OPT_EXIT"
        printf '%s\n' "$marked"
      } | menu "Songs: " "$current_track")

      [[ -z "$sel" ]] && break
      [[ "$sel" == "$OPT_EXIT" ]] && exit 0

      case "$sel" in
      "$OPT_PLAY_ALL" | "$OPT_SHUFFLE_ALL")
        mpc clear >/dev/null
        printf '%s\n' "$files" | mpc add >/dev/null
        [[ "$sel" == "$OPT_SHUFFLE_ALL" ]] && mpc random on >/dev/null
        mpc play >/dev/null
        notify_track "Playing"
        ;;
      "$OPT_ADD_ALL")
        printf '%s\n' "$files" | mpc add >/dev/null
        notification "Queue" "Added $chosen ($(playlist_len))" media-playlist-append
        ;;
      \[*)
        n="${sel#*[}"
        n="${n%%]*}"
        if [[ "$n" =~ ^[0-9]+$ ]]; then
          uri=$(printf '%s\n' "$files" | sed -n "${n}p")
          if [[ -n "$uri" ]]; then
            mpc add "$uri" >/dev/null
            play_last_added >/dev/null
            notify_track "Playing"
          fi
        fi
        ;;
      esac
    done
  done
}

show_playlists() {
  local chosen
  while true; do
    refresh_state
    chosen=$({
      mpc lsplaylists | grep -v -e '^[[:space:]]*$' -e '^tmp\.m3u$'
      printf '%s\n' "$OPT_EXIT"
    } | menu "Playlist: " "$current_track")
    [[ -n "$chosen" ]] || return 0
    [[ "$chosen" == "$OPT_EXIT" ]] && exit 0
    if mpc load "${chosen%.m3u}" >/dev/null; then
      mpc play >/dev/null
      notify_track "Playing"
    fi
  done
}

show_queue() {
  local pos list sel
  local shuffle_opt="[Shuffle Queue]"
  local remove_opt="[Remove Current Track]"
  local clear_opt="[Clear Queue]"
  while true; do
    [[ "$(playlist_len)" -eq 0 ]] && return 0
    refresh_state
    pos=$(mpc current -f '%position%')
    list=$({
      printf '%s\n' "$shuffle_opt" "$remove_opt" "$clear_opt" "$OPT_EXIT"
      mpc playlist -f '[%artist% - ]%title%' |
        awk -v cur="$pos" '{ printf "%s [%d] %s\n", (NR == cur ? ">" : " "), NR, $0 }'
    } | menu "Queue: " "$current_track")
    [[ -z "$list" ]] && return 0
    case "$list" in
    "$OPT_EXIT")
      exit 0
      ;;
    "$shuffle_opt")
      mpc shuffle >/dev/null
      notification "Queue" "Shuffled" media-playlist-shuffle
      continue
      ;;
    "$remove_opt")
      if [[ "$pos" =~ ^[0-9]+$ ]]; then
        mpc del "$pos" >/dev/null
        notification "Queue" "Removed current track" media-playlist-remove
      fi
      continue
      ;;
    "$clear_opt")
      mpc stop >/dev/null 2>&1 || true
      mpc clear >/dev/null
      notification "Stopped" "Queue cleared" media-playback-stop
      return 0
      ;;
    esac
    sel="${list#*[}"
    sel="${sel%%]*}"
    if [[ "$sel" =~ ^[0-9]+$ ]]; then
      mpc play "$sel" >/dev/null && notify_track "Playing"
    fi
  done
}

show_sources() {
  local sel
  sel=$(printf '%s\n' "$OPT_PLAYLISTS" "$OPT_ALBUMS" "$OPT_ARTISTS" "$OPT_ALL_SONGS" "$OPT_EXIT" |
    menu "Search by: " "$current_track")
  [[ -z "$sel" ]] && exit 0

  case "$sel" in
  "$OPT_EXIT") exit 0 ;;
  "$OPT_ALBUMS") show_albums ;;
  "$OPT_ARTISTS") show_artists ;;
  "$OPT_ALL_SONGS") show_all_songs ;;
  "$OPT_PLAYLISTS") show_playlists ;;
  esac
}

# ---------- Estado ----------
MUTE_STATE="${XDG_RUNTIME_DIR:-/tmp}/pickers-music-mute-$(id -u)"
volume_percent() { mpc volume | grep -o '[0-9]\+' | head -n1; }

onoff() { [[ "$status_output" == *"$1: on"* ]] && echo "[on] off" || echo "[off] on"; }

# Recarga el estado de MPD (se llama antes de cada menú para reflejar cambios)
refresh_state() {
  status_output=$(mpc)
  current_title=$(mpc -f '[%artist% - ]%title%' current)
  prefix=""
  track_info=""

  if [[ -z "$current_title" ]]; then
    current_track="Nothing is currently playing"
  else
    case "$status_output" in
    *"[playing]"*) prefix="Currently Playing" ;;
    *"[paused]"*) prefix="Paused" ;;
    *) prefix="Stopped" ;;
    esac
    state_line=$(printf '%s\n' "$status_output" | grep -m1 -E '^\[(playing|paused)\]')
    track_info=$(printf '%s\n' "$state_line" |
      sed -E 's/^\[[a-z]+\][[:space:]]*//; s/[[:space:]]+/ /g; s/^ //; s/ $//')
    current_track="$prefix: $(escape_markup "$current_title")"
    [[ -n "$track_info" ]] && current_track+=" — $track_info"
  fi

  RANDOM_OPT=$'\U000f049d Random: '"$(onoff random)"

  # Repeat cicla: Off -> On -> Single (repeat + single) -> Off
  if [[ "$status_output" != *"repeat: on"* ]]; then
    repeat_state=off
    REPEAT_LABEL="[off] on single"
  elif [[ "$status_output" == *"single: off"* ]]; then
    repeat_state=on
    REPEAT_LABEL="off [on] single"
  else
    repeat_state=single
    REPEAT_LABEL="off on [single]"
  fi
  REPEAT_OPT=$'\U000f0456 Repeat: '"$REPEAT_LABEL"
  CONSUME_OPT=$'\U000f10d8 Consume: '"$(onoff consume)"

  current_volume=$(volume_percent)
  if [[ -n "$current_volume" && "$current_volume" -gt 0 ]]; then
    MUTE_OPT=$'\uf026 Mute: [off] on'
  else
    MUTE_OPT=$'\uf028 Mute: [on] off'
  fi
}

refresh_state

# ---------- Acciones no interactivas ----------
case "${1:-}" in
"") ;;
toggle)
  toggle_playback
  exit 0
  ;;
play)
  if [[ "$(playlist_len)" -eq 0 ]]; then
    notification "Music" "Queue is empty"
    exit 1
  fi
  mpc play >/dev/null
  notify_track "Playing"
  exit 0
  ;;
pause)
  mpc pause >/dev/null 2>&1 || true
  notify_track "Paused" media-playback-pause
  exit 0
  ;;
next)
  mpc next >/dev/null 2>&1 || true
  notify_track "Playing"
  exit 0
  ;;
prev)
  mpc prev >/dev/null 2>&1 || true
  notify_track "Playing"
  exit 0
  ;;
stop)
  mpc stop >/dev/null 2>&1 || true
  notification "Stopped" "Playback stopped" media-playback-stop
  exit 0
  ;;
status)
  if [[ -z "$current_title" ]]; then
    echo "Nothing is playing"
  elif [[ -n "$track_info" ]]; then
    echo "$prefix: $current_title — $track_info"
  else
    echo "$prefix: $current_title"
  fi
  mpc volume
  exit 0
  ;;
-h | --help)
  usage
  exit 0
  ;;
*)
  echo "music: unknown action '$1'" >&2
  usage >&2
  exit 2
  ;;
esac

# ---------- Menú principal (se repite hasta Escape) ----------
while true; do
  refresh_state

  if [[ "$(playlist_len)" -eq 0 ]]; then
    show_sources
    continue
  fi

  selection=$(printf '%s\n' \
    "$TOGGLE" "$NEXT" "$PREV" "$STOP" "$LIST" \
    "Seek -10s" "Seek +10s" \
    "$REPEAT_OPT" "$RANDOM_OPT" "$CONSUME_OPT" \
    "Volume -5%" "Volume +5%" "$MUTE_OPT" \
    "Volume 25%" "Volume 50%" "Volume 75%" "Volume 100%" \
    "$OPT_PLAYLISTS" "$OPT_ALBUMS" "$OPT_ARTISTS" "$OPT_ALL_SONGS" "$OPT_EXIT" |
    menu "Select: " "$current_track" 0)

  # Escape / cancelar en el menú principal: salir
  [[ -z "$selection" ]] && exit 0

  case "$selection" in
  "$TOGGLE")
    toggle_playback
    exit 0
    ;;
  "$NEXT")
    mpc next >/dev/null
    notify_track "Playing"
    exit 0
    ;;
  "$PREV")
    mpc prev >/dev/null
    notify_track "Playing"
    exit 0
    ;;
  "$STOP")
    mpc stop >/dev/null && mpc clear >/dev/null
    notification "Stopped" "Queue cleared" media-playback-stop
    exit 0
    ;;
  "$LIST") show_queue ;;
  "Seek -10s")
    mpc seek -00:00:10 >/dev/null
    notification "Seek" "-10s" media-seek-backward
    exit 0
    ;;
  "Seek +10s")
    mpc seek +00:00:10 >/dev/null
    notification "Seek" "+10s" media-seek-forward
    exit 0
    ;;
  "$RANDOM_OPT")
    mpc random >/dev/null
    notification "Random" "$(mpc_flag random)" media-playlist-shuffle
    ;;
  "$REPEAT_OPT")
    case "$repeat_state" in
    off) mpc single off >/dev/null && mpc repeat on >/dev/null ;;
    on) mpc single on >/dev/null ;;
    single) mpc single off >/dev/null && mpc repeat off >/dev/null ;;
    esac
    notification "Repeat" "$(repeat_label)" media-playlist-repeat
    ;;
  "$CONSUME_OPT")
    mpc consume >/dev/null
    notification "Consume" "$(mpc_flag consume)" media-playlist-consume
    ;;
  "$MUTE_OPT")
    if [[ -n "$current_volume" && "$current_volume" -gt 0 ]]; then
      mkdir -p "${MUTE_STATE%/*}"
      printf '%s' "$current_volume" >"$MUTE_STATE"
      mpc volume 0 >/dev/null
      notification "Muted" "Volume 0%" audio-volume-muted
    else
      saved=""
      [[ -f "$MUTE_STATE" ]] && saved=$(<"$MUTE_STATE")
      [[ "$saved" =~ ^[0-9]+$ ]] || saved=50
      mpc volume "$saved" >/dev/null
      rm -f "$MUTE_STATE"
      notification "Volume" "${saved}%" audio-volume-high
    fi
    ;;
  "$OPT_PLAYLISTS") show_playlists ;;
  "$OPT_ALBUMS") show_albums ;;
  "$OPT_ARTISTS") show_artists ;;
  "$OPT_ALL_SONGS") show_all_songs ;;
  "$OPT_EXIT") exit 0 ;;
  Volume\ *)
    vol="${selection#Volume }"
    mpc volume "${vol%\%}" >/dev/null
    new_volume=$(volume_percent)
    notification "Volume" "${new_volume:+${new_volume}%}" audio-volume-high
    ;;
  esac
done
