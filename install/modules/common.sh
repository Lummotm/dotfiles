#!/usr/bin/env bash
# Utilidades compartidas por los módulos independientes.
# Cada función solo se define si install.sh no la definió ya.
DRY_RUN="${DRY_RUN:-}"
AUTOYES="${AUTOYES:-}"
LOG_FILE="${LOG_FILE:-${HOME}/.logs/install_dotfiles.log}"

if ! declare -F log >/dev/null 2>&1; then
  log() {
    echo -e "\n[$(date '+%H:%M:%S')] $1"
    mkdir -p "$(dirname "$LOG_FILE")"
    echo "[$(date '+%H:%M:%S')] $1" >>"$LOG_FILE"
  }
fi

if ! declare -F error_log >/dev/null 2>&1; then
  error_log() {
    log "ERROR CRÍTICO: $1"
  }
fi

if ! declare -F warning_log >/dev/null 2>&1; then
  warning_log() {
    log "ADVERTENCIA: $1"
  }
fi

if ! declare -F is_autoyes >/dev/null 2>&1; then
  is_autoyes() {
    [[ "$AUTOYES" =~ ^[Yy]$ ]]
  }
fi

# ask_yn "pregunta" [y|n]: devuelve 0 si sí. Con AUTOYES usa el valor por defecto.
if ! declare -F ask_yn >/dev/null 2>&1; then
  ask_yn() {
    local question="$1" default="${2:-n}" answer hint
    if is_autoyes; then
      [[ "$default" == "y" ]]
      return
    fi
    [[ "$default" == "y" ]] && hint="Y/n" || hint="y/N"
    read -r -p "$question ($hint): " answer
    answer="${answer:-$default}"
    [[ "$answer" =~ ^[Yy]$ ]]
  }
fi

# Carga de elevate.sh con un mensaje claro si la estructura del repo no es la esperada.
_COMMON_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
_ELEVATE_LIB="$_COMMON_DIR/../../system/bin/lib/elevate.sh"
if [[ ! -r "$_ELEVATE_LIB" ]]; then
  printf 'ERROR: no se encuentra elevate.sh (%s). Revisa la estructura del repo.\n' "$_ELEVATE_LIB" >&2
  return 1 2>/dev/null || exit 1
fi
# shellcheck source=/dev/null
source "$_ELEVATE_LIB"

# cmd_line arg...: imprime un comando con los argumentos escapados (%q),
# listo para añadirlo a un lote de root_batch.
cmd_line() {
  local a out=""
  for a in "$@"; do
    out+="$(printf '%q ' "$a")"
  done
  printf '%s\n' "${out% }"
}

# Comprueba si un fichero del sistema coincide con src y, si se indica, con su modo.
# Solo lee sin privilegios: si el destino no es legible, se considera distinto
# y el lote lo reescribe.
system_file_matches() {
  local src="$1" dst="$2" mode="${3:-}" current_mode=""
  cmp -s "$src" "$dst" 2>/dev/null || return 1
  if [[ -n "$mode" ]]; then
    current_mode="$(stat -c %a "$dst" 2>/dev/null || true)"
    [[ "$current_mode" == "$mode" ]] || return 1
  fi
  return 0
}
