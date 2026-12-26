#!/usr/bin/env bash
set -euo pipefail

FAVORITES_FILE="${WALLPAPER_FAVORITES_FILE:-${XDG_CACHE_HOME:-$HOME/.cache}/wallpaper-favoritos.txt}"
RANDOMIZER="$HOME/bin/ui/wallpaper-randomizer.sh"

usage() {
  cat <<'EOF'
Uso: wallpaper-fav.sh <comando> [ruta]

Comandos:
  add [ruta]     Añade un fondo a favoritos (sin ruta, añade el wallpaper actual)
  rm [ruta]      Quita un fondo de favoritos (sin ruta, quita el wallpaper actual)
  ls             Lista los favoritos
  random         Aplica un fondo aleatorio de favoritos
  clean          Elimina de la lista las rutas que ya no existen
  help           Muestra esta ayuda

La lista se guarda en ~/.cache/wallpaper-favoritos.txt
EOF
}

current_wallpaper() {
  if command -v noctalia >/dev/null 2>&1; then
    noctalia msg wallpaper-get 2>/dev/null | head -n 1 || true
  fi
}

resolve_wallpaper() {
  local input="${1:-}"

  if [[ -z "$input" ]]; then
    input="$(current_wallpaper)"
  fi

  if [[ -z "$input" ]]; then
    echo "Error: no se indicó ninguna ruta y no se pudo obtener el wallpaper actual de Noctalia." >&2
    return 1
  fi

  if [[ ! -f "$input" ]]; then
    echo "Error: '$input' no es un archivo válido." >&2
    return 1
  fi

  realpath "$input"
}

ensure_file() {
  mkdir -p "$(dirname "$FAVORITES_FILE")"
  [[ -f "$FAVORITES_FILE" ]] || : >"$FAVORITES_FILE"
}

line_present() {
  local path="$1"
  [[ -f "$FAVORITES_FILE" ]] || return 1
  grep -Fxq -- "$path" "$FAVORITES_FILE"
}

cmd_add() {
  local path
  path="$(resolve_wallpaper "${1:-}")" || exit 1
  ensure_file

  if line_present "$path"; then
    echo "Ya está en favoritos: $path"
    return 0
  fi

  printf '%s\n' "$path" >>"$FAVORITES_FILE"
  echo "Añadido a favoritos: $path"
}

cmd_rm() {
  local path
  path="$(resolve_wallpaper "${1:-}")" || exit 1

  if [[ ! -f "$FAVORITES_FILE" ]] || ! line_present "$path"; then
    echo "No estaba en favoritos: $path" >&2
    return 1
  fi

  local tmp
  tmp="$(mktemp "${FAVORITES_FILE}.XXXXXX")"
  grep -Fxv -- "$path" "$FAVORITES_FILE" >"$tmp" || true
  mv "$tmp" "$FAVORITES_FILE"
  echo "Quitado de favoritos: $path"
}

cmd_ls() {
  if [[ ! -f "$FAVORITES_FILE" ]]; then
    echo "No hay favoritos todavía ($FAVORITES_FILE)."
    return 0
  fi

  local count=0 line
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%$'\r'}"
    [[ -z "$line" ]] && continue
    count=$((count + 1))
    if [[ -f "$line" ]]; then
      printf '%s\n' "$line"
    else
      printf '[falta] %s\n' "$line"
    fi
  done <"$FAVORITES_FILE"

  if [[ $count -eq 0 ]]; then
    echo "No hay favoritos todavía."
  fi
}

cmd_random() {
  "$RANDOMIZER" --favoritos
}

cmd_clean() {
  if [[ ! -f "$FAVORITES_FILE" ]]; then
    echo "No hay favoritos todavía."
    return 0
  fi

  local tmp line removed=0
  tmp="$(mktemp "${FAVORITES_FILE}.XXXXXX")"
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%$'\r'}"
    [[ -z "$line" ]] && continue
    if [[ -f "$line" ]]; then
      printf '%s\n' "$line"
    else
      echo "Eliminado de la lista (ya no existe): $line" >&2
      removed=$((removed + 1))
    fi
  done <"$FAVORITES_FILE" >"$tmp"
  mv "$tmp" "$FAVORITES_FILE"
  echo "Favoritos limpiados ($removed entradas eliminadas)."
}

case "${1:-help}" in
  add | a)
    shift
    cmd_add "${1:-}"
    ;;
  rm | remove | del)
    shift
    cmd_rm "${1:-}"
    ;;
  ls | list)
    cmd_ls
    ;;
  random | rand)
    cmd_random
    ;;
  clean | prune)
    cmd_clean
    ;;
  help | -h | --help)
    usage
    ;;
  *)
    echo "Error: comando desconocido '$1'." >&2
    usage >&2
    exit 1
    ;;
esac
