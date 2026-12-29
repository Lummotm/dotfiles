#!/usr/bin/env bash
set -e

MODULE_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "$MODULE_DIR/common.sh"
REPO_DIR="${REPO_DIR:-$HOME/dotfiles}"
DRY_RUN="${DRY_RUN:-}"

# ===========================================================================
# Estado deseado de servicios
# ===========================================================================
# Solo se tocan los servicios listados aquí; el resto no se modifica.
# Añade o quita unidades para llevar el sistema a este estado.
# Los timers (*.timer) se gestionan aparte en modules/timer.sh; no los añadas
# aquí para evitar que ambos módulos se pisen.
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

# ---------------------------------------------------------------------------
# Utilidades de servicios
# ---------------------------------------------------------------------------
service_install() {
  local service="$1"
  local flag="${2:-}"
  local scope=system
  local -a cmd
  if [[ "$flag" == "--user" ]]; then
    scope=user
    cmd=(systemctl --user)
  elif [[ $EUID -eq 0 ]]; then
    cmd=(systemctl)
  else
    cmd=(sudo systemctl)
  fi

  local enabled=0 active=0
  if _service_enabled "$scope" "$service"; then enabled=1; fi
  if _service_active "$scope" "$service"; then active=1; fi

  if [[ "$enabled" == 1 && "$active" == 1 ]]; then
    return 0
  fi

  if [[ "$DRY_RUN" == "y" ]]; then
    if [[ "$enabled" == 0 ]]; then log "DRY RUN: ${cmd[*]} enable $service"; fi
    if [[ "$active" == 0 ]]; then log "DRY RUN: ${cmd[*]} start $service"; fi
    return 0
  fi

  if [[ "$enabled" == 0 ]]; then
    "${cmd[@]}" enable "$service" 2>/dev/null || warning_log "No se pudo habilitar $service"
  fi
  if [[ "$active" == 0 ]]; then
    "${cmd[@]}" start "$service" 2>/dev/null || warning_log "No se pudo iniciar $service"
  fi
}

_service_systemctl() {
  local scope="$1"
  shift
  if [[ "$scope" == "user" ]]; then
    systemctl --user "$@"
  elif [[ $EUID -eq 0 ]]; then
    systemctl "$@"
  else
    sudo systemctl "$@"
  fi
}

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

_services_validate_state() {
  local scope unit other
  for scope in system user; do
    local on_name="${scope^^}_SERVICES_ON[@]"
    local off_name="${scope^^}_SERVICES_OFF[@]"
    local on=("${!on_name}")
    local off=("${!off_name}")
    for unit in "${on[@]}" "${off[@]}"; do
      if [[ "$unit" == *.timer ]]; then
        error_log "El timer '$unit' se gestiona en modules/timer.sh, no en services.sh"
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

# Aplica un único servicio al estado deseado (on/off) y devuelve 0 si hubo cambios.
_services_apply_unit() {
  local scope="$1" unit="$2" desired="$3"
  local changed=0 enabled=0 active=0 prefix

  if ! _service_exists "$scope" "$unit"; then
    warning_log "El servicio $scope '$unit' no existe; se omite."
    return 1
  fi

  prefix="$(_services_prefix_for_scope "$scope")"
  _service_enabled "$scope" "$unit" && enabled=1
  _service_active "$scope" "$unit" && active=1

  if [[ "$desired" == "on" ]]; then
    if [[ "$DRY_RUN" == "y" ]]; then
      if [[ "$enabled" == 0 ]]; then log "DRY RUN: $prefix enable $unit"; fi
      if [[ "$active" == 0 ]]; then log "DRY RUN: $prefix start $unit"; fi
      [[ "$enabled" == 0 || "$active" == 0 ]] && return 0
      return 1
    fi
    if [[ "$enabled" == 0 ]]; then
      _service_systemctl "$scope" enable "$unit" && changed=1 || warning_log "No se pudo habilitar $unit"
    fi
    if [[ "$active" == 0 ]]; then
      _service_systemctl "$scope" start "$unit" && changed=1 || warning_log "No se pudo iniciar $unit"
    fi
  else
    if [[ "$DRY_RUN" == "y" ]]; then
      if [[ "$enabled" == 1 ]]; then log "DRY RUN: $prefix disable $unit"; fi
      if [[ "$active" == 1 ]]; then log "DRY RUN: $prefix stop $unit"; fi
      [[ "$enabled" == 1 || "$active" == 1 ]] && return 0
      return 1
    fi
    if [[ "$enabled" == 1 ]]; then
      _service_systemctl "$scope" disable "$unit" && changed=1 || warning_log "No se pudo deshabilitar $unit"
    fi
    if [[ "$active" == 1 ]]; then
      _service_systemctl "$scope" stop "$unit" && changed=1 || warning_log "No se pudo detener $unit"
    fi
  fi

  return $((1 - changed))
}

services_apply_state() {
  _services_validate_state || return 1

  local scope unit on_name off_name
  local changed_units=0 total_changes=0

  for scope in system user; do
    on_name="${scope^^}_SERVICES_ON[@]"
    off_name="${scope^^}_SERVICES_OFF[@]"
    for unit in "${!on_name}"; do
      total_changes=$((total_changes + 1))
      if _services_apply_unit "$scope" "$unit" on; then
        changed_units=$((changed_units + 1))
      fi
    done
    for unit in "${!off_name}"; do
      total_changes=$((total_changes + 1))
      if _services_apply_unit "$scope" "$unit" off; then
        changed_units=$((changed_units + 1))
      fi
    done
  done

  if [[ "$changed_units" == 0 ]]; then
    log "Los servicios ya están en el estado deseado."
  else
    log "Servicios aplicados: $changed_units de $total_changes unidades actualizadas."
  fi
}

_services_prefix_for_scope() {
  local scope="$1"
  if [[ "$scope" == "user" ]]; then
    echo "systemctl --user"
  elif [[ $EUID -eq 0 ]]; then
    echo "systemctl"
  else
    echo "sudo systemctl"
  fi
}

services_print_status() {
  printf '%-6s %-32s %-7s %-7s %-7s %s\n' SCOPE UNIT DESEADO ENABLED ACTIVE ESTADO
  printf '%-6s %-32s %-7s %-7s %-7s %s\n' ------ -------------------------------- ------- ------- ------ ------
  local scope on_name off_name desired unit enabled active state any_drift=0
  for scope in system user; do
    on_name="${scope^^}_SERVICES_ON[@]"
    off_name="${scope^^}_SERVICES_OFF[@]"
    for desired in on off; do
      local arr_name
      [[ "$desired" == on ]] && arr_name="$on_name" || arr_name="$off_name"
      for unit in "${!arr_name}"; do
        if ! _service_exists "$scope" "$unit"; then
          printf '%-6s %-32s %-7s %-7s %-7s %s\n' "$scope" "$unit" "$desired" "-" "-" "MISSING"
          any_drift=1
          continue
        fi
        _service_enabled "$scope" "$unit" && enabled=yes || enabled=no
        _service_active "$scope" "$unit" && active=yes || active=no
        if [[ "$desired" == on ]]; then
          if [[ "$enabled" == yes && "$active" == yes ]]; then state=OK; else
            state=DRIFT
            any_drift=1
          fi
        else
          if [[ "$enabled" == no && "$active" == no ]]; then state=OK; else
            state=DRIFT
            any_drift=1
          fi
        fi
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
  apply    Lleva los servicios listados al estado deseado
  list     Muestra los arrays ON/OFF actuales

Edita SYSTEM_SERVICES_ON/OFF y USER_SERVICES_ON/OFF en este archivo.
Los timers (*.timer) se gestionan en modules/timer.sh.
Variables: DRY_RUN=y simula cambios sin ejecutarlos.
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
# Configuración de servicios usada por install.sh
# ---------------------------------------------------------------------------
# Reinicia una vez el controlador Bluetooth después de arrancar y lo deja
# apagado. Algunos adaptadores MediaTek combo conservan un estado BR/EDR
# inválido al cambiar desde Windows a Linux aunque Windows se haya apagado
# completamente.
setup_bluetooth_recover() {
  local script="$REPO_DIR/extra/bin/bluetooth-recover"
  local unit="$REPO_DIR/extra/systemd/bluetooth-recover.service"
  local script_dst="/usr/local/bin/bluetooth-recover"
  local unit_dst="/etc/systemd/system/bluetooth-recover.service"

  if [[ ! -f "$script" || ! -f "$unit" ]]; then
    warning_log "No se encuentran los archivos de recuperación Bluetooth"
    return 0
  fi

  local same_script=0 same_unit=0
  if system_file_matches "$script" "$script_dst" 755; then same_script=1; fi
  if system_file_matches "$unit" "$unit_dst" 644; then same_unit=1; fi

  if [[ "$same_script" == 1 && "$same_unit" == 1 ]]; then
    service_install bluetooth-recover.service
    return 0
  fi

  if [[ "$DRY_RUN" == "y" ]]; then
    if [[ "$same_script" == 0 ]]; then
      log "DRY RUN: sudo install -Dm755 $script $script_dst"
    fi
    if [[ "$same_unit" == 0 ]]; then
      log "DRY RUN: sudo install -Dm644 $unit $unit_dst"
      log "DRY RUN: sudo systemctl daemon-reload"
    fi
    service_install bluetooth-recover.service
    return 0
  fi

  if [[ "$same_script" == 0 ]]; then
    sudo install -Dm755 "$script" "$script_dst"
  fi
  if [[ "$same_unit" == 0 ]]; then
    sudo install -Dm644 "$unit" "$unit_dst"
    sudo systemctl daemon-reload
  fi
  service_install bluetooth-recover.service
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

  # Solo se habilita en la instalación; no se arranca ni reinicia aquí.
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
  if [ ! -f "$src" ]; then
    warning_log "No se encontró la configuración de keyd en $src"
    return 0
  fi

  if system_file_matches "$src" "$dst" 644; then
    log "La configuración de keyd ya está aplicada."
  elif [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: sudo install -Dm644 $src $dst"
  else
    if sudo install -Dm644 "$src" "$dst"; then
      log "Configuración de keyd actualizada."
    else
      error_log "No se pudo copiar la configuración de keyd"
      return 1
    fi
  fi
  service_install keyd
}

setup_printers() {
  log "Configurando CUPS..."
  service_install cups.socket
}

setup_autocpufreq() {
  log "Instalando auto-cpufreq..."

  local unit
  for unit in cpupower.service thermald.service; do
    if systemctl is-active --quiet "$unit" 2>/dev/null || systemctl is-enabled --quiet "$unit" 2>/dev/null; then
      if [[ "$DRY_RUN" == "y" ]]; then
        log "DRY RUN: sudo systemctl disable --now $unit"
      else
        sudo systemctl disable --now "$unit" 2>/dev/null || true
      fi
    fi
  done

  local active=0 enabled=0
  if systemctl is-active --quiet auto-cpufreq.service 2>/dev/null; then active=1; fi
  if systemctl is-enabled --quiet auto-cpufreq.service 2>/dev/null; then enabled=1; fi
  if [[ "$active" == 1 && "$enabled" == 1 ]]; then
    log "auto-cpufreq ya está instalado y activo, se omite."
    return 0
  fi

  if [[ "$DRY_RUN" == "y" ]]; then
    if [[ "$active" == 0 || "$enabled" == 0 ]]; then
      log "DRY RUN: sudo auto-cpufreq --install"
      log "DRY RUN: sudo systemctl enable --now auto-cpufreq"
    fi
    return 0
  fi

  if ! command -v auto-cpufreq &>/dev/null; then
    sudo auto-cpufreq --install || warning_log "No se pudo instalar auto-cpufreq"
  fi
  service_install auto-cpufreq.service
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  services_main "$@"
fi
