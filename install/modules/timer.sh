#!/usr/bin/env bash
set -e

MODULE_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
LOG_FILE="${LOG_FILE:-${HOME}/.logs/install_dotfiles.log}"
source "$MODULE_DIR/common.sh"
DRY_RUN="${DRY_RUN:-}"

TIMER_KEYS=(restic-auto wallpaper-cycle)
declare -A TIMER_DEFAULTS=(
  [restic-auto]=on
  [wallpaper-cycle]=off
)
declare -A TIMER_DESCRIPTIONS=(
  [restic-auto]="Backup automático con restic"
  [wallpaper-cycle]="Rotación automática de fondos"
)

timer_key_from_arg() {
  local name="${1%.timer}" key
  [[ "$name" == all ]] && { printf '%s\n' all; return 0; }
  for key in "${TIMER_KEYS[@]}"; do
    [[ "$key" == "$name" ]] && { printf '%s\n' "$key"; return 0; }
  done
  return 1
}

timer_available_list() {
  printf '%s\n' "${TIMER_KEYS[*]}"
}

usage() {
  cat <<EOF
Uso: $0 <comando> [timer...]

Comandos:
  apply [all|timer|timer=on|timer=off ...]  Aplica timers y valores por defecto
  enable <timer|all>                       Activa timers
  disable <timer|all>                      Desactiva timers
  status                                   Muestra el estado de los timers

Timers disponibles: ${TIMER_KEYS[*]}
Variables: DRY_RUN=y simula cambios sin ejecutarlos.
EOF
}

expand_keys() {
  local key
  if [[ "$1" == all ]]; then
    printf '%s\n' "${TIMER_KEYS[@]}"
  else
    key="$(timer_key_from_arg "$1")" || return 1
    [[ "$key" != all ]] && printf '%s\n' "$key"
  fi
}

# Uso: apply_timers <modo> [timer=on|off ...]
#   modo = all            -> todos los timers, valor por defecto (o override)
#   modo = overrides      -> solo los timers indicados con timer=on|off
#   modo = <nombre>|all   -> un timer concreto (o todos) con su valor por defecto
apply_timers() {
  local mode="${1:-all}" key desired unit graphical_active=0
  shift || true
  declare -A overrides=()
  local item name value
  for item in "$@"; do
    name="${item%%=*}"; value="${item#*=}"
    [[ "$value" == on || "$value" == off ]] || {
      echo "Error: valor inválido para $item (usa on u off)" >&2; return 1;
    }
    key="$(timer_key_from_arg "$name")" || {
      echo "Error: timer desconocido: '$name' (disponibles: $(timer_available_list) | all)" >&2
      return 1
    }
    if [[ "$key" == all ]]; then
      for key in "${TIMER_KEYS[@]}"; do overrides["$key"]="$value"; done
    else
      overrides["$key"]="$value"
    fi
  done

  local keys=()
  if [[ "$mode" == all ]]; then
    keys=("${TIMER_KEYS[@]}")
  elif [[ "$mode" == overrides ]]; then
    for key in "${TIMER_KEYS[@]}"; do
      [[ -v "overrides[$key]" ]] && keys+=("$key")
    done
  else
    while read -r key; do keys+=("$key"); done < <(expand_keys "$mode")
  fi
  ((${#keys[@]})) || { log "No hay timers de usuario que cambiar."; return 0; }

  systemctl --user is-active --quiet graphical-session.target 2>/dev/null && graphical_active=1

  local -a pending=()
  local enabled active
  for key in "${keys[@]}"; do
    unit="${key}.timer"
    desired="${overrides[$key]:-${TIMER_DEFAULTS[$key]}}"
    enabled=0
    active=0
    if systemctl --user is-enabled --quiet "$unit" 2>/dev/null; then enabled=1; fi
    if systemctl --user is-active --quiet "$unit" 2>/dev/null; then active=1; fi
    if [[ "$desired" == on ]]; then
      if [[ "$enabled" == 0 || ("$graphical_active" == 1 && "$active" == 0) ]]; then
        pending+=("$key")
      fi
    else
      if [[ "$enabled" == 1 || "$active" == 1 ]]; then
        pending+=("$key")
      fi
    fi
  done

  if ((${#pending[@]} == 0)); then
    log "Los timers ya están en el estado deseado."
    return 0
  fi

  if [[ "$DRY_RUN" == y ]]; then
    for key in "${pending[@]}"; do
      unit="${key}.timer"
      desired="${overrides[$key]:-${TIMER_DEFAULTS[$key]}}"
      enabled=0
      active=0
      if systemctl --user is-enabled --quiet "$unit" 2>/dev/null; then enabled=1; fi
      if systemctl --user is-active --quiet "$unit" 2>/dev/null; then active=1; fi
      if [[ "$desired" == on ]]; then
        [[ "$enabled" == 0 ]] && log "DRY RUN: systemctl --user enable $unit"
        if [[ "$graphical_active" == 1 && "$active" == 0 ]]; then
          log "DRY RUN: systemctl --user start $unit"
        fi
      else
        [[ "$enabled" == 1 ]] && log "DRY RUN: systemctl --user disable $unit"
        [[ "$active" == 1 ]] && log "DRY RUN: systemctl --user stop $unit"
      fi
    done
    return 0
  fi

  log "Aplicando timers de usuario..."
  systemctl --user daemon-reload || log "ADVERTENCIA: no se pudo recargar systemd de usuario"
  for key in "${pending[@]}"; do
    unit="${key}.timer"
    desired="${overrides[$key]:-${TIMER_DEFAULTS[$key]}}"
    if [[ "$desired" == on ]]; then
      log "Activando $unit (${TIMER_DESCRIPTIONS[$key]})"
      if ! systemctl --user is-enabled --quiet "$unit" 2>/dev/null; then
        systemctl --user enable "$unit" 2>/dev/null || log "ADVERTENCIA: no se pudo habilitar $unit"
      fi
      if [[ "$graphical_active" == 1 ]] && ! systemctl --user is-active --quiet "$unit" 2>/dev/null; then
        systemctl --user start "$unit" 2>/dev/null || log "ADVERTENCIA: no se pudo iniciar $unit"
      fi
    else
      log "Desactivando $unit (${TIMER_DESCRIPTIONS[$key]})"
      if systemctl --user is-enabled --quiet "$unit" 2>/dev/null; then
        systemctl --user disable "$unit" 2>/dev/null || true
      fi
      if systemctl --user is-active --quiet "$unit" 2>/dev/null; then
        systemctl --user stop "$unit" 2>/dev/null || true
      fi
    fi
  done
  log "Timers de usuario aplicados."
}

[[ $# -gt 0 ]] || { usage; exit 1; }
case "$1" in
  apply)
    shift
    mode=all
    if [[ $# -gt 0 && "$1" != *=* ]]; then
      mode="$1"; shift
    elif [[ $# -gt 0 ]]; then
      mode=overrides          # apply restic-auto=off -> solo ese timer
    fi
    apply_timers "$mode" "$@"
    ;;
  enable|disable)
    action="$1"; shift
    [[ $# -gt 0 ]] || { echo "Falta el nombre del timer." >&2; exit 1; }
    value=$([[ "$action" == enable ]] && echo on || echo off)
    args=()
    for item in "$@"; do
      key="$(timer_key_from_arg "$item")" || { echo "Timer desconocido: $item" >&2; exit 1; }
      args+=("$key=$value")
    done
    apply_timers overrides "${args[@]}"   # solo los timers indicados
    ;;
  status)
    systemctl --user list-timers "${TIMER_KEYS[@]/%/.timer}" --all
    ;;
  -h|--help) usage ;;
  *) echo "Comando desconocido: $1" >&2; usage; exit 1 ;;
esac
