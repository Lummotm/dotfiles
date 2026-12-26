#!/usr/bin/env bash
set -euo pipefail

FAVORITES_FILE="${WALLPAPER_FAVORITES_FILE:-${XDG_CACHE_HOME:-$HOME/.cache}/wallpaper-favoritos.txt}"
WALLPAPERS_DIR="${WALLPAPERS_DIR:-$HOME/Pictures/Wallpapers}"

usage() {
  cat <<'EOF'
Uso: wallpaper.sh <comando> [opción]

Comandos:
  add [ruta]             Añade un fondo a favoritos (sin ruta, el actual)
  rm [ruta]              Quita un fondo de favoritos (sin ruta, el actual)
  ls                     Lista los favoritos
  clean                  Elimina de la lista las rutas que ya no existen
  random                 Aplica un favorito aleatorio
  random --all           Aplica uno aleatorio de toda la biblioteca
  random <directorio>    Aplica uno aleatorio de ese directorio
  help                   Muestra esta ayuda

La lista de favoritos se guarda en ~/.cache/wallpaper-favoritos.txt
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

apply_wallpaper() {
  local path="$1"

  if [[ -z "$path" || ! -f "$path" ]]; then
    echo "Error: No se pudo encontrar el wallpaper." >&2
    exit 1
  fi

  if command -v noctalia >/dev/null 2>&1 && noctalia msg wallpaper-set "$path" >/dev/null 2>&1; then
    notify-send "Fondo aplicado" -i image-x-generic -t 1500 || true
  else
    notify-send "No se pudo aplicar el fondo" -i dialog-error -t 3000 || true
    exit 1
  fi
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

pick_from_favorites() {
  if [[ ! -f "$FAVORITES_FILE" ]]; then
    echo "Error: No existe la lista de favoritos en $FAVORITES_FILE." >&2
    echo "Añade fondos con: $HOME/bin/ui/wallpaper.sh add <ruta>" >&2
    exit 1
  fi

  local -a favorites=()
  local line
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%$'\r'}"
    [[ -z "$line" ]] && continue
    if [[ -f "$line" ]]; then
      favorites+=("$line")
    fi
  done <"$FAVORITES_FILE"

  if [[ ${#favorites[@]} -eq 0 ]]; then
    echo "Error: No hay fondos favoritos existentes en $FAVORITES_FILE." >&2
    exit 1
  fi

  printf '%s\n' "${favorites[@]}" | shuf -n 1
}

pick_from_directory() {
  local target_dir="$1"

  if [[ ! -d "$target_dir" ]]; then
    echo "Error: '$target_dir' no es un directorio válido." >&2
    exit 1
  fi

  local -a clean_dirs=()
  local dir lower
  while IFS= read -r dir; do
    lower="${dir,,}"
    if [[ "$lower" == *phone* ]] || [[ "$lower" == *zip* ]]; then
      continue
    fi
    clean_dirs+=("$dir")
  done < <(find "$target_dir" -type d)

  local -a files=()
  local file
  for dir in "${clean_dirs[@]}"; do
    while IFS= read -r file; do
      files+=("$file")
    done < <(find "$dir" -maxdepth 1 -type f \( -iname "*.jpg" -o -iname "*.jpeg" -o -iname "*.png" -o -iname "*.webp" -o -iname "*.gif" \))
  done

  if [[ ${#files[@]} -eq 0 ]]; then
    echo "Error: No se encontraron imágenes en '$target_dir'." >&2
    exit 1
  fi

  printf '%s\n' "${files[@]}" | shuf -n 1
}

cmd_random() {
  local target="${1:-}"
  local selected

  if [[ -z "$target" ]]; then
    selected="$(pick_from_favorites)"
  elif [[ "$target" == "--all" || "$target" == "-a" ]]; then
    selected="$(pick_from_directory "$WALLPAPERS_DIR")"
  else
    selected="$(pick_from_directory "$target")"
  fi

  apply_wallpaper "$selected"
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
  clean | prune)
    cmd_clean
    ;;
  random | rand)
    shift
    cmd_random "${1:-}"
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
