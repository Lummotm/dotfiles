#!/usr/bin/env bash
set -euo pipefail

WALLPAPERS_DIR="$HOME/Pictures/Wallpapers"
FAVORITES_FILE="${WALLPAPER_FAVORITES_FILE:-${XDG_CACHE_HOME:-$HOME/.cache}/wallpaper-favoritos.txt}"
HANDLER="${WALLPAPER_HANDLER:-$HOME/bin/ui/wallpaper-handler.sh}"

usage() {
  cat <<'EOF'
Uso:
  wallpaper-randomizer.sh [directorio]   Elige un fondo aleatorio del directorio
                                         (por defecto ~/Pictures/Wallpapers)
  wallpaper-randomizer.sh --favoritos    Elige un fondo aleatorio de la lista de favoritos
  wallpaper-randomizer.sh -f             Igual que --favoritos
EOF
}

pick_from_favorites() {
  if [[ ! -f "$FAVORITES_FILE" ]]; then
    echo "Error: No existe la lista de favoritos en $FAVORITES_FILE." >&2
    echo "Añade fondos con: $HOME/bin/ui/wallpaper-fav.sh add <ruta>" >&2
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

main() {
  local mode="dir"
  local target_dir="$WALLPAPERS_DIR"

  case "${1:-}" in
    "")
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    --favoritos | -f | favoritos)
      mode="favoritos"
      ;;
    --score)
      echo "Error: modo --score no soportado. Usa --favoritos o indica un directorio." >&2
      exit 1
      ;;
    -*)
      echo "Error: opción desconocida '$1'." >&2
      usage >&2
      exit 1
      ;;
    *)
      target_dir="$1"
      ;;
  esac

  local selected
  if [[ "$mode" == "favoritos" ]]; then
    selected="$(pick_from_favorites)"
  else
    selected="$(pick_from_directory "$target_dir")"
  fi

  if [[ -n "$selected" && -f "$selected" ]]; then
    "$HANDLER" "$selected"
  else
    echo "Error: No se pudo encontrar el wallpaper." >&2
    exit 1
  fi
}

main "$@"
