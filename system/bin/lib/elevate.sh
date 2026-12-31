#!/usr/bin/env bash
# Elevación de privilegios compartida.
#   ELEVATE_METHOD=auto    pkexec en sesión gráfica, sudo si no (por defecto)
#   ELEVATE_METHOD=sudo    fuerza sudo
#   ELEVATE_METHOD=pkexec  fuerza pkexec
# Uso:
#   root systemctl start sshd
#   printf '%s\n' "$contenido" | root_write /ruta [append]
#   printf '%s\n' "$lote"      | root_batch

_elevate_err() {
  if declare -F error_log >/dev/null 2>&1; then
    error_log "$1"
  else
    printf '%s\n' "$1" >&2
  fi
}

# elevation_method: imprime "pkexec" o "sudo".
elevation_method() {
  local method="${ELEVATE_METHOD:-auto}"
  case "$method" in
  auto)
    if command -v pkexec >/dev/null 2>&1 && [[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]]; then
      method=pkexec
    else
      method=sudo
    fi
    ;;
  sudo | pkexec) ;;
  *)
    _elevate_err "ELEVATE_METHOD inválido: '$method' (usa auto, sudo o pkexec)"
    return 1
    ;;
  esac
  if ! command -v "$method" >/dev/null 2>&1; then
    _elevate_err "No se encontró '$method' para elevar privilegios"
    return 1
  fi
  printf '%s\n' "$method"
}

# root: ejecuta un comando como root con el método activo.
# Con pkexec el programa debe ser una ruta absoluta: se resuelve aquí.
root() {
  if [[ $EUID -eq 0 ]]; then
    "$@"
    return
  fi
  case "$(elevation_method)" in
  sudo) sudo "$@" ;;
  pkexec)
    local cmd="${1:?falta comando}" orig="${1:-}" rc
    shift
    if [[ "$cmd" != /* ]]; then
      if [[ "$cmd" == */* ]]; then
        cmd="$(readlink -f -- "$cmd" 2>/dev/null || true)"
      else
        cmd="$(command -v -- "$cmd" 2>/dev/null || true)"
      fi
      if [[ -z "$cmd" || "$cmd" != /* ]]; then
        _elevate_err "No se encontró el comando '$orig' para elevar privilegios"
        return 127
      fi
    fi
    pkexec "$cmd" "$@"
    rc=$?
    return "$rc"
    ;;
  *) return 1 ;;
  esac
}

# root_write: escribe stdin en un fichero como root.
root_write() {
  local target="$1" mode="${2:-}"
  local -a flag=()
  [[ "$mode" == append || "$mode" == -a ]] && flag=(-a)
  root /usr/bin/tee "${flag[@]}" "$target" >/dev/null
}

# root_batch: lee órdenes de stdin, las guarda en un script del usuario y lo
# ejecuta como root una sola vez. Sin DRY_RUN, el script no se imprime porque
# puede contener secretos (p. ej. HOTSPOT_PSK).
root_batch() {
  local dir script rc
  dir="$(mktemp -d)" || return 1
  chmod 700 "$dir"
  script="$dir/batch.sh"

  {
    printf '#!/usr/bin/env bash\nset -euo pipefail\n'
    cat
  } >"$script"
  chmod 700 "$script"

  if [[ "${DRY_RUN:-}" == "y" ]]; then
    printf 'DRY RUN: lote de root con %s líneas (no se ejecuta)\n' "$(wc -l <"$script")"
    rm -rf "$dir"
    return 0
  fi

  root /usr/bin/bash "$script"
  rc=$?
  rm -rf "$dir" # limpieza como usuario
  return "$rc"
}
