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
OPEN_PORTS=(
  "22/tcp"
  "53317/tcp" # LocalSend
  "53317/udp" # LocalSend
)

# Puertos que deben quedar CERRADOS explícitamente si aparecen.
# No pueden estar también en OPEN_PORTS.
CLOSED_PORTS=(
  # "23/tcp"
)

# Solo se podan reglas globales "ufw allow <spec>". Las reglas con interfaz o
# ruta (hotspot) y las deny/reject se conservan.

_ports_validate_spec() {
  local spec="$1"
  [[ "$spec" =~ ^[0-9]+(:[0-9]+)?(/[a-z]+)?$ || "$spec" =~ ^[A-Za-z0-9_.-]+$ ]]
}

# Lectura de reglas: necesita root (un único prompt si la elevación está cacheada).
_ports_current_global_allows() {
  local raw
  raw=$(root ufw show added 2>/dev/null) || return 1
  printf '%s\n' "$raw" | sed -nE 's/^ufw allow ([^[:space:]]+)$/\1/p' | sort -u
}

_ports_firewall_is_active() {
  local status
  status=$(root ufw status 2>/dev/null | head -n1 || true)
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
      warning_log "No se pudieron leer las reglas de UFW en DRY_RUN; se omite la simulación de puertos."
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

  local -a add=() remove=()
  for spec in "${OPEN_PORTS[@]}"; do
    [[ -z "${current_set[$spec]:-}" ]] && add+=("$spec")
  done
  for spec in "${!current_set[@]}"; do
    [[ -z "${open_set[$spec]:-}" ]] && remove+=("$spec")
  done

  local fw_active=0 fw_desired=0 fw_change=0
  _ports_firewall_is_active && fw_active=1
  [[ "$FIREWALL_ENABLED" == on ]] && fw_desired=1
  [[ "$fw_active" != "$fw_desired" ]] && fw_change=1

  if [[ ${#add[@]} -eq 0 && ${#remove[@]} -eq 0 && "$fw_change" == 0 ]]; then
    log "El firewall y los puertos ya están en el estado deseado."
    return 0
  fi

  local plan="" spec
  for spec in "${add[@]}"; do
    log "Abriendo puerto global $spec"
    plan+="$(cmd_line /usr/bin/ufw allow "$spec")"$'\n'
  done
  for spec in "${remove[@]}"; do
    if [[ -n "${closed_set[$spec]:-}" ]]; then
      log "Cerrando puerto global $spec (CLOSED_PORTS)"
    else
      log "Cerrando puerto global $spec (no está en OPEN_PORTS)"
    fi
    plan+="$(cmd_line /usr/bin/ufw --force delete allow "$spec") || true"$'\n'
  done
  if [[ "$fw_change" == 1 ]]; then
    if [[ "$FIREWALL_ENABLED" == on ]]; then
      plan+="$(cmd_line /usr/bin/ufw --force enable)"$'\n'
    else
      plan+="$(cmd_line /usr/bin/ufw --force disable)"$'\n'
    fi
  fi

  printf '%s' "$plan" | root_batch || {
    error_log "No se pudo aplicar el estado de UFW."
    return 1
  }
  log "Estado de puertos aplicado."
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
  ufw_status=$(root ufw status 2>/dev/null | head -n1 || true)
  fw_state=inactive
  [[ "$ufw_status" == *active* && "$ufw_status" != *inactive* ]] && fw_state=active
  desired_state="$FIREWALL_ENABLED"
  [[ "$desired_state" == on ]] && actual_state=active || actual_state=inactive

  local fw_ok=DRIFT
  if [[ "$desired_state" == on && "$fw_state" == active ]] || [[ "$desired_state" == off && "$fw_state" == inactive ]]; then
    fw_ok=OK
  fi
  printf 'Firewall deseado: %-7s actual: %-8s %s\n' "$desired_state" "$fw_state" "$fw_ok"

  printf '\n%-16s %-12s %-12s %s\n' PUERTO DESEADO ACTUAL ESTADO
  printf '%-16s %-12s %-12s %s\n' ---------------- ------------ ------------ ------
  declare -A open_set=() closed_set=() current_set=() all=()
  local spec
  for spec in "${OPEN_PORTS[@]}"; do
    open_set["$spec"]=1
    all["$spec"]=1
  done
  for spec in "${CLOSED_PORTS[@]}"; do
    closed_set["$spec"]=1
    all["$spec"]=1
  done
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
           activa/desactiva UFW según FIREWALL_ENABLED (un solo lote)
  list     Muestra los arrays de estado actuales

Edita FIREWALL_ENABLED, OPEN_PORTS y CLOSED_PORTS en este archivo.
Variables: DRY_RUN=y simula cambios.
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
