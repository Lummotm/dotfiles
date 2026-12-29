#!/usr/bin/env bash
set -e

MODULE_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "$MODULE_DIR/common.sh"
DRY_RUN="${DRY_RUN:-}"

# ===========================================================================
# Estado deseado del firewall (UFW)
# ===========================================================================
# FIREWALL_ENABLED=on deja UFW activo; off lo desactiva.
FIREWALL_ENABLED="${FIREWALL_ENABLED:-on}"

# Puertos/reglas globales que deben quedar ABIERTOS.
# Formato: puerto, puerto/proto o perfil de aplicación sin espacios.
OPEN_PORTS=(
  "22/tcp"
)

# Puertos que deben quedar CERRADOS explícitamente si aparecen. No pueden
# estar también en OPEN_PORTS. Las reglas globales allow que no estén en
# OPEN_PORTS también se eliminan al aplicar (estado declarativo).
CLOSED_PORTS=(
  # "23/tcp"
)

# Este módulo solo poda reglas globales "ufw allow <spec>". Conserva las
# reglas con interfaz/ruta (por ejemplo las del hotspot: "allow in on wlan0"
# o "route allow in on wlan0") y las reglas deny/reject.

_ports_ufw() {
  if [[ $EUID -eq 0 ]]; then
    ufw "$@"
  else
    sudo ufw "$@"
  fi
}

_ports_validate_spec() {
  local spec="$1"
  [[ "$spec" =~ ^[0-9]+(:[0-9]+)?(/[a-z]+)?$ || "$spec" =~ ^[A-Za-z0-9_.-]+$ ]]
}

_ports_current_global_allows() {
  local raw
  raw=$(_ports_ufw show added 2>/dev/null) || return 1
  printf '%s\n' "$raw" | sed -nE 's/^ufw allow ([^[:space:]]+)$/\1/p' | sort -u
}

_ports_firewall_is_active() {
  local status
  status=$(_ports_ufw status 2>/dev/null | head -n1 || true)
  [[ "$status" == *active* && "$status" != *inactive* ]]
}

_ports_validate_state() {
  local spec other
  [[ "$FIREWALL_ENABLED" == on || "$FIREWALL_ENABLED" == off ]] || {
    error_log "FIREWALL_ENABLED debe ser on u off (valor: '$FIREWALL_ENABLED')"
    return 1
  }
  for spec in "${OPEN_PORTS[@]}" "${CLOSED_PORTS[@]}"; do
    _ports_validate_spec "$spec" || {
      error_log "Especificación de puerto inválida: '$spec'"
      return 1
    }
  done
  for spec in "${CLOSED_PORTS[@]}"; do
    for other in "${OPEN_PORTS[@]}"; do
      [[ "$spec" == "$other" ]] && {
        error_log "El puerto '$spec' está a la vez en OPEN_PORTS y CLOSED_PORTS"
        return 1
      }
    done
  done
}

ports_apply_state() {
  _ports_validate_state || return 1
  command -v ufw >/dev/null 2>&1 || {
    error_log "ufw no está instalado"
    return 1
  }

  local current
  if ! current=$(_ports_current_global_allows); then
    if [[ "$DRY_RUN" == "y" ]]; then
      warning_log "No se pudieron leer las reglas actuales de UFW en DRY_RUN (requiere sudo); se omite la simulación de puertos."
      return 0
    fi
    error_log "No se pudieron leer las reglas actuales de UFW"
    return 1
  fi

  declare -A current_set=() open_set=() closed_set=()
  local spec
  while IFS= read -r spec; do
    [[ -n "$spec" ]] && current_set["$spec"]=1
  done <<<"$current"
  for spec in "${OPEN_PORTS[@]}"; do open_set["$spec"]=1; done
  for spec in "${CLOSED_PORTS[@]}"; do closed_set["$spec"]=1; done

  local add=() remove=()
  for spec in "${OPEN_PORTS[@]}"; do
    [[ -z "${current_set[$spec]:-}" ]] && add+=("$spec")
  done
  for spec in "${!current_set[@]}"; do
    if [[ -z "${open_set[$spec]:-}" ]]; then
      remove+=("$spec")
    fi
  done
  # CLOSED_PORTS que no existan no necesitan acción; si existen ya salen en
  # remove por no estar en OPEN_PORTS.

  local changed=0
  local fw_active=0 fw_desired=0 fw_change=0
  if _ports_firewall_is_active; then fw_active=1; fi
  if [[ "$FIREWALL_ENABLED" == on ]]; then fw_desired=1; fi
  if [[ "$fw_active" != "$fw_desired" ]]; then fw_change=1; fi

  if [[ "$DRY_RUN" == "y" ]]; then
    for spec in "${add[@]}"; do log "DRY RUN: ufw allow $spec"; done
    for spec in "${remove[@]}"; do log "DRY RUN: ufw --force delete allow $spec"; done
    if [[ "$fw_change" == 1 ]]; then
      log "DRY RUN: ufw --force $([[ "$FIREWALL_ENABLED" == on ]] && echo enable || echo disable)"
    fi
    if [[ ${#add[@]} -eq 0 && ${#remove[@]} -eq 0 && "$fw_change" == 0 ]]; then
      log "DRY RUN: El firewall y los puertos ya están en el estado deseado."
    fi
    return 0
  fi

  for spec in "${add[@]}"; do
    log "Abriendo puerto global $spec"
    _ports_ufw allow "$spec" || {
      warning_log "No se pudo abrir $spec"
      continue
    }
    changed=1
  done
  for spec in "${remove[@]}"; do
    if [[ -n "${closed_set[$spec]:-}" ]]; then
      log "Cerrando puerto global $spec (CLOSED_PORTS)"
    else
      log "Cerrando puerto global $spec (no está en OPEN_PORTS)"
    fi
    _ports_ufw --force delete allow "$spec" 2>/dev/null || warning_log "No se pudo cerrar $spec"
    changed=1
  done

  if [[ "$fw_change" == 1 ]]; then
    if [[ "$FIREWALL_ENABLED" == on ]]; then
      if _ports_ufw --force enable >/dev/null; then changed=1; else warning_log "No se pudo activar UFW"; fi
    else
      if _ports_ufw --force disable >/dev/null; then changed=1; else warning_log "No se pudo desactivar UFW"; fi
    fi
  fi

  if [[ "$changed" == 0 ]]; then
    log "El firewall y los puertos ya están en el estado deseado."
  else
    log "Estado de puertos aplicado."
  fi
}

ports_print_status() {
  command -v ufw >/dev/null 2>&1 || {
    echo "ufw no está instalado."
    return 1
  }
  local current ufw_status fw_state desired_state actual_state
  if ! current=$(_ports_current_global_allows); then
    echo "No se pudieron leer las reglas de UFW (¿permisos?)."
    return 1
  fi
  ufw_status=$(_ports_ufw status 2>/dev/null | head -n1 || true)
  fw_state=inactive
  [[ "$ufw_status" == *active* && "$ufw_status" != *inactive* ]] && fw_state=active
  desired_state="$FIREWALL_ENABLED"
  [[ "$desired_state" == on ]] && actual_state=active || actual_state=inactive
  printf 'Firewall deseado: %-7s actual: %-8s %s\n' "$desired_state" "$fw_state" \
    "$([[ ("$desired_state" == on && "$fw_state" == active) || ("$desired_state" == off && "$fw_state" == inactive) ]] && echo OK || echo DRIFT)"
  printf '\n%-16s %-12s %-12s %s\n' PUERTO DESEADO ACTUAL ESTADO
  printf '%-16s %-12s %-12s %s\n' ---------------- ------------ ------------ ------
  declare -A open_set=() closed_set=() current_set=() all=()
  local spec
  for spec in "${OPEN_PORTS[@]}"; do open_set["$spec"]=1; all["$spec"]=1; done
  for spec in "${CLOSED_PORTS[@]}"; do closed_set["$spec"]=1; all["$spec"]=1; done
  while IFS= read -r spec; do
    if [[ -n "$spec" ]]; then
      current_set["$spec"]=1
      all["$spec"]=1
    fi
  done <<<"$current"

  local want actual state
  while IFS= read -r spec; do
    [[ -z "$spec" ]] && continue
    if [[ -n "${open_set[$spec]:-}" ]]; then want=abierto; else want=cerrado; fi
    if [[ -n "${current_set[$spec]:-}" ]]; then actual=abierto; else actual=cerrado; fi
    if [[ "$want" == "$actual" ]]; then state=OK; else state=DRIFT; fi
    printf '%-16s %-12s %-12s %s\n' "$spec" "$want" "$actual" "$state"
  done < <(printf '%s\n' "${!all[@]}" | sort)
  printf '\nLas reglas de interfaz/ruta (hotspot) no se gestionan aquí y se conservan.\n'
}

ports_usage() {
  cat <<EOF
Uso: $0 <comando>

Comandos:
  status   Muestra firewall y puertos globales frente al estado deseado
  apply    Abre OPEN_PORTS, cierra el resto de reglas globales allow y
           activa/desactiva UFW según FIREWALL_ENABLED
  list     Muestra los arrays de estado actuales

Edita FIREWALL_ENABLED, OPEN_PORTS y CLOSED_PORTS en este archivo.
Variables: DRY_RUN=y simula cambios sin ejecutarlos.
EOF
}

ports_main() {
  case "${1:-}" in
  status) ports_print_status ;;
  apply) ports_apply_state ;;
  list)
    printf 'FIREWALL_ENABLED=%s\n' "$FIREWALL_ENABLED"
    printf 'OPEN_PORTS=(%s)\n' "${OPEN_PORTS[*]}"
    printf 'CLOSED_PORTS=(%s)\n' "${CLOSED_PORTS[*]}"
    ;;
  -h | --help | "") ports_usage ;;
  *)
    echo "Comando desconocido: $1" >&2
    ports_usage
    return 1
    ;;
  esac
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  ports_main "$@"
fi
