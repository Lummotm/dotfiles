#!/usr/bin/env bash
set -e

MODULE_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "$MODULE_DIR/common.sh"
REPO_DIR="${REPO_DIR:-$HOME/dotfiles}"
DRY_RUN="${DRY_RUN:-}"

# ===========================================================================
# Estado deseado de servicios
# ===========================================================================
# Solo se tocan los servicios listados aquí. Los timers se gestionan en timer.sh.
SYSTEM_SERVICES_ON=(
  NetworkManager.service
  bluetooth.service
  bluetooth-recover.service
  keyd.service
  systemd-resolved.service
  systemd-timesyncd.service
  ufw.service
  # greetd.service no se gestiona aquí: se configura en la instalación del login.
  cups.socket
  auto-cpufreq.service
  supergfxd.service
)

SYSTEM_SERVICES_OFF=(
  sshd.service
)

USER_SERVICES_ON=(
  mpd.service
  # noctalia.service no se gestiona aquí: lo controla la sesión de escritorio.
)

USER_SERVICES_OFF=(
)

# Órdenes de root acumuladas durante una pasada de services_apply_state.
_svc_plan=""
# Lo marca _services_apply_unit / _service_user_apply: 1 si la unidad necesitó cambios.
_SVC_CHANGED=0

# ---------------------------------------------------------------------------
# Lectura de estado (sin privilegios)
# ---------------------------------------------------------------------------
_service_exists() {
  local scope="$1" unit="$2"
  if [[ "$scope" == "user" ]]; then
    systemctl --user cat "$unit" >/dev/null 2>&1
  else
    systemctl cat "$unit" >/dev/null 2>&1
  fi
}

_service_enabled() {
  local scope="$1" unit="$2"
  if [[ "$scope" == "user" ]]; then
    systemctl --user is-enabled --quiet "$unit" 2>/dev/null
  else
    systemctl is-enabled --quiet "$unit" 2>/dev/null
  fi
}

_service_active() {
  local scope="$1" unit="$2"
  if [[ "$scope" == "user" ]]; then
    systemctl --user is-active --quiet "$unit" 2>/dev/null
  else
    systemctl is-active --quiet "$unit" 2>/dev/null
  fi
}

# ---------------------------------------------------------------------------
# Órdenes
# ---------------------------------------------------------------------------
# Imprime (una por línea) las órdenes systemctl de sistema necesarias para
# llevar $1 a on/off. Si ya está en ese estado, no imprime nada.
_service_plan_lines() {
  local unit="$1" desired="$2" enabled=0 active=0
  local -a todo=()
  _service_enabled system "$unit" && enabled=1
  _service_active system "$unit" && active=1
  if [[ "$desired" == on ]]; then
    if [[ "$enabled" == 0 ]]; then todo+=(enable); fi
    if [[ "$active" == 0 ]]; then todo+=(start); fi
  else
    if [[ "$enabled" == 1 ]]; then todo+=(disable); fi
    if [[ "$active" == 1 ]]; then todo+=(stop); fi
  fi
  local action
  for action in "${todo[@]}"; do
    printf '%s || true\n' "$(cmd_line /usr/bin/systemctl "$action" "$unit")"
  done
  return 0
}

# Ejecuta como usuario una orden de systemctl --user (o la simula).
_service_user_run() {
  local action="$1" unit="$2"
  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: systemctl --user $action $unit"
    return 0
  fi
  systemctl --user "$action" "$unit" 2>/dev/null || warning_log "No se pudo $action $unit"
}

# Lleva una unidad de usuario a on/off directamente (sin root).
_service_user_apply() {
  local unit="$1" desired="$2" enabled=0 active=0
  _SVC_CHANGED=0
  _service_enabled user "$unit" && enabled=1
  _service_active user "$unit" && active=1
  if [[ "$desired" == on ]]; then
    if [[ "$enabled" == 0 ]]; then
      _SVC_CHANGED=1
      _service_user_run enable "$unit"
    fi
    if [[ "$active" == 0 ]]; then
      _SVC_CHANGED=1
      _service_user_run start "$unit"
    fi
  else
    if [[ "$enabled" == 1 ]]; then
      _SVC_CHANGED=1
      _service_user_run disable "$unit"
    fi
    if [[ "$active" == 1 ]]; then
      _SVC_CHANGED=1
      _service_user_run stop "$unit"
    fi
  fi
  return 0
}

# Acumula en _svc_plan (system) o aplica directamente (user) la unidad.
# Siempre devuelve 0; el resultado queda en _SVC_CHANGED.
_services_apply_unit() {
  local scope="$1" unit="$2" desired="$3" lines=""
  _SVC_CHANGED=0
  if ! _service_exists "$scope" "$unit"; then
    warning_log "El servicio $scope '$unit' no existe; se omite."
    return 0
  fi
  if [[ "$scope" == "system" ]]; then
    lines="$(_service_plan_lines "$unit" "$desired")"
    if [[ -n "$lines" ]]; then
      _SVC_CHANGED=1
      _svc_plan+="$lines"$'\n'
    fi
  else
    _service_user_apply "$unit" "$desired"
  fi
  return 0
}

# Ejecuta un lote de órdenes de sistema. Vacío = no hace nada.
_svc_run_system() {
  local plan="$1"
  [[ -z "$plan" ]] && return 0
  printf '%s' "$plan" | root_batch
}

_services_validate_state() {
  local scope unit other
  for scope in system user; do
    local on_name="${scope^^}_SERVICES_ON[@]"
    local off_name="${scope^^}_SERVICES_OFF[@]"
    local on=("${!on_name}")
    local off=("${!off_name}")
    for unit in "${on[@]}" "${off[@]}"; do
      if [[ "$unit" == *.timer ]]; then
        error_log "El timer '$unit' se gestiona en timer.sh, no en services.sh"
        return 1
      fi
    done
    for unit in "${on[@]}"; do
      for other in "${off[@]}"; do
        if [[ "$unit" == "$other" ]]; then
          error_log "El servicio '$unit' está a la vez en ${scope^^}_SERVICES_ON y ${scope^^}_SERVICES_OFF"
          return 1
        fi
      done
    done
  done
}

services_apply_state() {
  _services_validate_state || return 1
  _svc_plan=""

  local scope unit on_name off_name
  local changed_units=0 total_changes=0

  for scope in system user; do
    on_name="${scope^^}_SERVICES_ON[@]"
    off_name="${scope^^}_SERVICES_OFF[@]"
    for unit in "${!on_name}"; do
      total_changes=$((total_changes + 1))
      _services_apply_unit "$scope" "$unit" on
      changed_units=$((changed_units + _SVC_CHANGED))
    done
    for unit in "${!off_name}"; do
      total_changes=$((total_changes + 1))
      _services_apply_unit "$scope" "$unit" off
      changed_units=$((changed_units + _SVC_CHANGED))
    done
  done

  if [[ -n "$_svc_plan" ]]; then
    if [[ "$DRY_RUN" == "y" ]]; then
      log "DRY RUN: lote de systemctl (sistema):"
    fi
    _svc_run_system "$_svc_plan" || {
      error_log "No se pudieron aplicar los servicios de sistema."
      return 1
    }
  fi

  if [[ "$changed_units" == 0 ]]; then
    log "Los servicios ya están en el estado deseado."
  else
    log "Servicios aplicados: $changed_units de $total_changes unidades actualizadas."
  fi
}

services_print_status() {
  printf '%-6s %-32s %-7s %-7s %-7s %s\n' SCOPE UNIT DESEADO ENABLED ACTIVE ESTADO
  printf '%-6s %-32s %-7s %-7s %-7s %s\n' ------ -------------------------------- ------- ------- ------ ------
  local scope on_name off_name desired unit enabled active state any_drift=0 arr_name
  for scope in system user; do
    on_name="${scope^^}_SERVICES_ON[@]"
    off_name="${scope^^}_SERVICES_OFF[@]"
    for desired in on off; do
      if [[ "$desired" == on ]]; then arr_name="$on_name"; else arr_name="$off_name"; fi
      for unit in "${!arr_name}"; do
        if ! _service_exists "$scope" "$unit"; then
          printf '%-6s %-32s %-7s %-7s %-7s %s\n' "$scope" "$unit" "$desired" "-" "-" "MISSING"
          any_drift=1
          continue
        fi
        _service_enabled "$scope" "$unit" && enabled=yes || enabled=no
        _service_active "$scope" "$unit" && active=yes || active=no
        state=OK
        if [[ "$desired" == on && ! ("$enabled" == yes && "$active" == yes) ]]; then state=DRIFT; fi
        if [[ "$desired" == off && ! ("$enabled" == no && "$active" == no) ]]; then state=DRIFT; fi
        [[ "$state" == DRIFT ]] && any_drift=1
        printf '%-6s %-32s %-7s %-7s %-7s %s\n' "$scope" "$unit" "$desired" "$enabled" "$active" "$state"
      done
    done
  done
  [[ "$any_drift" == 1 ]] && printf '\nHay diferencias con el estado deseado. Usa: %s apply\n' "$MODULE_DIR/services.sh"
  return 0
}

services_list_state() {
  printf 'SYSTEM_SERVICES_ON=(%s)\n' "${SYSTEM_SERVICES_ON[*]}"
  printf 'SYSTEM_SERVICES_OFF=(%s)\n' "${SYSTEM_SERVICES_OFF[*]}"
  printf 'USER_SERVICES_ON=(%s)\n' "${USER_SERVICES_ON[*]}"
  printf 'USER_SERVICES_OFF=(%s)\n' "${USER_SERVICES_OFF[*]}"
}

services_usage() {
  cat <<EOF
Uso: $0 <comando>

Comandos:
  status   Muestra el estado actual frente al deseado
  apply    Lleva los servicios listados al estado deseado (system en un solo lote)
  list     Muestra los arrays ON/OFF actuales

Edita SYSTEM_SERVICES_ON/OFF y USER_SERVICES_ON/OFF en este archivo.
Variables: DRY_RUN=y simula cambios.
EOF
}

services_main() {
  case "${1:-}" in
  status) services_print_status ;;
  apply) services_apply_state ;;
  list) services_list_state ;;
  -h | --help | "") services_usage ;;
  *)
    echo "Comando desconocido: $1" >&2
    services_usage
    return 1
    ;;
  esac
}

# ---------------------------------------------------------------------------
# Servicios individuales usados por install.sh
# ---------------------------------------------------------------------------
# service_install <unidad> [--user]: lleva la unidad a "on".
service_install() {
  local service="$1" flag="${2:-}" lines=""
  if [[ "$flag" == "--user" ]]; then
    _service_user_apply "$service" on
    return 0
  fi
  lines="$(_service_plan_lines "$service" on)"
  _svc_run_system "$lines"$'\n' || {
    error_log "No se pudo activar $service"
    return 1
  }
}

# Reinicia una vez el controlador Bluetooth tras el arranque (MediaTek combo).
setup_bluetooth_recover() {
  local script="$REPO_DIR/extra/bin/bluetooth-recover"
  local unit="$REPO_DIR/extra/systemd/bluetooth-recover.service"
  local script_dst="/usr/local/bin/bluetooth-recover"
  local unit_dst="/etc/systemd/system/bluetooth-recover.service"

  if [[ ! -f "$script" || ! -f "$unit" ]]; then
    warning_log "No se encuentran los archivos de recuperación Bluetooth"
    return 0
  fi

  local plan=""
  if ! system_file_matches "$script" "$script_dst" 755; then
    plan+="$(cmd_line /usr/bin/install -Dm755 "$script" "$script_dst")"$'\n'
  fi
  if ! system_file_matches "$unit" "$unit_dst" 644; then
    plan+="$(cmd_line /usr/bin/install -Dm644 "$unit" "$unit_dst")"$'\n'
    plan+="$(cmd_line /usr/bin/systemctl daemon-reload)"$'\n'
  fi
  # Tras daemon-reload, la unidad ya existe: habilitar/arrancar si falta.
  plan+="$(_service_plan_lines bluetooth-recover.service on)"$'\n'

  if [[ "$DRY_RUN" == "y" ]]; then
    [[ -n "$plan" ]] && log "DRY RUN: recuperación Bluetooth pendiente de aplicar"
    return 0
  fi
  _svc_run_system "$plan" || {
    error_log "No se pudo configurar la recuperación Bluetooth."
    return 1
  }
}

setup_bluetooth() {
  service_install bluetooth
  setup_bluetooth_recover
}

setup_noctalia_systemd_service() {
  local service_source=""
  local service_target="$HOME/.config/systemd/user/noctalia.service"

  for candidate in \
    /usr/share/noctalia/assets/noctalia.service \
    /usr/local/share/noctalia/assets/noctalia.service \
    "$HOME/.local/share/noctalia/assets/noctalia.service"; do
    if [[ -f "$candidate" ]]; then
      service_source="$candidate"
      break
    fi
  done

  if [[ -z "$service_source" ]]; then
    warning_log "No se encontró el servicio systemd de Noctalia; se omite su configuración."
    return 0
  fi

  local tmp
  tmp="$(mktemp)" || return 1
  sed '/^[[:space:]]*# WantedBy=niri\.service[[:space:]]*$/s/^[[:space:]]*# //' \
    "$service_source" >"$tmp"

  if cmp -s "$tmp" "$service_target" 2>/dev/null; then
    rm -f "$tmp"
    log "El servicio systemd de Noctalia ya está configurado."
  elif [[ "$DRY_RUN" == "y" ]]; then
    rm -f "$tmp"
    log "DRY RUN: Configurando $service_target desde $service_source"
  else
    log "Configurando Noctalia como servicio systemd de usuario para Niri..."
    mkdir -p "$(dirname "$service_target")"
    install -Dm644 "$tmp" "$service_target"
    rm -f "$tmp"
    systemctl --user daemon-reload
  fi

  # Solo se habilita; no se arranca ni reinicia aquí.
  if ! systemctl --user is-enabled --quiet noctalia.service 2>/dev/null; then
    if [[ "$DRY_RUN" == "y" ]]; then
      log "DRY RUN: systemctl --user enable noctalia.service"
    else
      systemctl --user enable noctalia.service ||
        warning_log "No se pudo habilitar noctalia.service en el gestor systemd de usuario."
    fi
  fi
}

setup_mpd_service() {
  log "Configurando MPD..."

  if [[ ! -d "$HOME/.config/mpd/playlists" || ! -d "$HOME/.local/state/mpd" ]]; then
    if [[ "$DRY_RUN" == "y" ]]; then
      log "DRY RUN: Creando directorios de MPD"
    elif mkdir -p ~/.config/mpd/playlists ~/.local/state/mpd; then
      log "Directorios de MPD creados."
    else
      error_log "No se pudieron crear los directorios de MPD"
      return 1
    fi
  fi

  if [[ "$DRY_RUN" != "y" ]]; then
    local d mode
    for d in "$HOME/.config/mpd" "$HOME/.local/state/mpd" "$HOME/Music"; do
      [[ -d "$d" ]] || continue
      mode=$(stat -c %a "$d" 2>/dev/null || true)
      if [[ "$mode" != "755" ]]; then
        chmod 755 "$d"
      fi
    done
  fi
  service_install mpd --user
}

setup_keyd_service() {
  log "Configurando keyd..."

  local src="$REPO_DIR/extra/keyd/default.conf"
  local dst="/etc/keyd/default.conf"
  if [[ ! -f "$src" ]]; then
    warning_log "No se encontró la configuración de keyd en $src"
    return 0
  fi

  local plan=""
  if ! system_file_matches "$src" "$dst" 644; then
    plan+="$(cmd_line /usr/bin/install -Dm644 "$src" "$dst")"$'\n'
  fi
  plan+="$(_service_plan_lines keyd.service on)"$'\n'

  if [[ "$DRY_RUN" == "y" ]]; then
    [[ -n "$plan" ]] && log "DRY RUN: configuración de keyd pendiente de aplicar"
    return 0
  fi
  if [[ -z "$plan" ]]; then
    log "La configuración de keyd ya está aplicada."
    return 0
  fi
  _svc_run_system "$plan" || {
    error_log "No se pudo aplicar la configuración de keyd"
    return 1
  }
  log "Configuración de keyd actualizada."
}

setup_printers() {
  log "Configurando CUPS..."
  service_install cups.socket
}

setup_autocpufreq() {
  log "Instalando auto-cpufreq..."

  local plan="" unit
  for unit in cpupower.service thermald.service; do
    if systemctl is-active --quiet "$unit" 2>/dev/null || systemctl is-enabled --quiet "$unit" 2>/dev/null; then
      plan+="$(cmd_line /usr/bin/systemctl disable --now "$unit") || true"$'\n'
    fi
  done

  if ! command -v auto-cpufreq &>/dev/null; then
    plan+="$(cmd_line auto-cpufreq --install) || true"$'\n'
  fi
  plan+="$(_service_plan_lines auto-cpufreq.service on)"$'\n'

  if [[ "$DRY_RUN" == "y" ]]; then
    [[ -n "$plan" ]] && log "DRY RUN: auto-cpufreq pendiente de aplicar"
    return 0
  fi
  _svc_run_system "$plan" || {
    error_log "No se pudo configurar auto-cpufreq"
    return 1
  }
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  services_main "$@"
fi
