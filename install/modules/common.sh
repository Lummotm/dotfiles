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

# elevate: imprime el comando de elevación ("pkexec", "sudo" o nada si ya es root).
# Uso: $(elevate) /usr/bin/pacman -Syu
# Sin entorno gráfico (SSH) usa sudo, para no depender de un diálogo Polkit.
elevate() {
  if [[ $EUID -eq 0 ]]; then
    return 0
  fi
  if command -v pkexec &>/dev/null && [[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]]; then
    echo pkexec
  else
    echo sudo
  fi
}

# Comprueba si un archivo del sistema coincide con src y, si se indica, con su modo.
system_file_matches() {
  local src="$1" dst="$2" mode="${3:-}" content_ok=0 current_mode=""
  if cmp -s "$src" "$dst" 2>/dev/null; then
    content_ok=1
  elif [[ "${DRY_RUN:-}" != "y" ]] && sudo cmp -s "$src" "$dst" 2>/dev/null; then
    content_ok=1
  fi
  [[ "$content_ok" == 1 ]] || return 1
  if [[ -n "$mode" ]]; then
    current_mode="$(stat -c %a "$dst" 2>/dev/null || true)"
    if [[ -z "$current_mode" && "${DRY_RUN:-}" != "y" ]]; then
      current_mode="$(sudo stat -c %a "$dst" 2>/dev/null || true)"
    fi
    [[ "$current_mode" == "$mode" ]] || return 1
  fi
  return 0
}

# Escribe contenido en un archivo del sistema solo si difiere del actual.
# Devuelve 0 si había cambio (o lo simula en DRY_RUN), 1 si ya estaba igual.
system_write_content() {
  local dst="$1" mode="$2" content="$3" tmp
  tmp="$(mktemp)" || return 1
  printf '%s\n' "$content" >"$tmp"
  if system_file_matches "$tmp" "$dst" "$mode"; then
    rm -f "$tmp"
    return 1
  fi
  if [[ "${DRY_RUN:-}" == "y" ]]; then
    log "DRY RUN: Escribiendo $dst"
  else
    if ! sudo install -Dm"$mode" "$tmp" "$dst"; then
      rm -f "$tmp"
      error_log "No se pudo escribir $dst"
      return 1
    fi
  fi
  rm -f "$tmp"
  return 0
}
