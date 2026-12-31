#!/usr/bin/env bash
set -e

MODULE_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "$MODULE_DIR/common.sh"
REPO_DIR="${REPO_DIR:-$HOME/dotfiles}"
DRY_RUN="${DRY_RUN:-}"
HOTSPOT_PSK="${HOTSPOT_PSK:-ThinkingRock123}"

# ===========================================================================
# Estado deseado de red
# ===========================================================================
DNS_SERVERS=(
  1.1.1.1
  1.0.0.1
  2606:4700:4700::1111
  2606:4700:4700::1001
)
DNS_FALLBACK_SERVERS=(
  8.8.8.8
  8.8.4.4
)
DNS_OVER_TLS=opportunistic
IP_FORWARD=on

_network_dns_target() {
  echo "/etc/systemd/resolved.conf.d/dns_servers.conf"
}

_network_dns_desired() {
  printf '[Resolve]\nDNS=%s\nFallbackDNS=%s\nDNSOverTLS=%s\n' \
    "${DNS_SERVERS[*]}" "${DNS_FALLBACK_SERVERS[*]}" "$DNS_OVER_TLS"
}

network_apply_dns() {
  local target desired current=""
  target="$(_network_dns_target)"
  desired="$(_network_dns_desired)"

  if [[ -r "$target" ]]; then
    current="$(cat "$target" 2>/dev/null || true)"
  fi
  if [[ "$current" == "$desired" ]]; then
    log "La configuración DNS ya está en el estado deseado."
    return 0
  fi

  local plan=""
  plan+="$(cmd_line /usr/bin/mkdir -p "$(dirname "$target")")"$'\n'
  plan+="$(printf 'cat > %q <<'\''NETCONF'\''\n%s\nNETCONF\n' "$target" "$desired")"$'\n'
  plan+="$(cmd_line /usr/bin/systemctl restart systemd-resolved) || true"$'\n'
  plan+="$(cmd_line /usr/bin/resolvectl flush-caches) || true"$'\n'

  log "Instalando reglas de DNS personalizadas."
  printf '%s' "$plan" | root_batch || {
    error_log "No se pudo aplicar la configuración DNS."
    return 1
  }
}

_network_hotspot_exists() {
  nmcli -t -f NAME con show 2>/dev/null | grep -qx "Hotspot"
}

# Valor efectivo: el perfil Hotspot necesita forwarding activo.
_network_ip_forward_effective() {
  if [[ "$IP_FORWARD" == off ]] && _network_hotspot_exists; then
    echo on
  else
    echo "$IP_FORWARD"
  fi
}

# Imprime la orden (sin ejecutarla) que deja net.ipv4.ip_forward en $1 (0|1),
# tanto en el fichero persistente como en el kernel.
_network_forward_line() {
  local value="$1" target="/etc/sysctl.d/99-hotspot.conf"
  cmd_line /usr/bin/sh -c \
    'printf "net.ipv4.ip_forward=%s\n" "$1" > "$2" && /usr/bin/sysctl -w "net.ipv4.ip_forward=$1" >/dev/null' \
    _ "$value" "$target"
}

network_apply_ip_forward() {
  local effective desired_value=0 current_value target current=""
  [[ "$IP_FORWARD" == on || "$IP_FORWARD" == off ]] || {
    error_log "IP_FORWARD debe ser on u off (valor: '$IP_FORWARD')"
    return 1
  }
  effective="$(_network_ip_forward_effective)"
  if [[ "$effective" != "$IP_FORWARD" ]]; then
    warning_log "IP_FORWARD=off se ignora porque el perfil Hotspot necesita forwarding."
  fi
  [[ "$effective" == on ]] && desired_value=1

  target="/etc/sysctl.d/99-hotspot.conf"
  current_value=$(sysctl -n net.ipv4.ip_forward 2>/dev/null || true)
  if [[ -r "$target" ]]; then
    current="$(cat "$target" 2>/dev/null || true)"
  fi

  if [[ "$current" == "net.ipv4.ip_forward=$desired_value" && "$current_value" == "$desired_value" ]]; then
    log "IP forwarding ya está en el estado deseado ($effective)."
    return 0
  fi

  log "Configurando IP forwarding ($effective)..."
  printf '%s\n' "$(_network_forward_line "$desired_value")" | root_batch
}

network_apply_state() {
  network_apply_dns || return 1
  network_apply_ip_forward || return 1
}

network_print_status() {
  local target desired current state
  target="$(_network_dns_target)"
  desired="$(_network_dns_desired)"
  current=""
  if [[ -r "$target" ]]; then
    current="$(cat "$target" 2>/dev/null || true)"
  fi
  [[ "$current" == "$desired" ]] && state=OK || state=DRIFT
  printf 'DNS (%s): %s\n' "$target" "$state"
  printf '  deseado: DNS=%s FallbackDNS=%s DNSOverTLS=%s\n' \
    "${DNS_SERVERS[*]}" "${DNS_FALLBACK_SERVERS[*]}" "$DNS_OVER_TLS"
  if [[ -r "$target" ]]; then
    printf '  actual:  %s\n' "$(tr '\n' ' ' <"$target")"
  else
    printf '  actual:  (archivo no encontrado)\n'
  fi

  local effective desired_value current_value
  effective="$(_network_ip_forward_effective)"
  desired_value=0
  [[ "$effective" == on ]] && desired_value=1
  current_value=$(sysctl -n net.ipv4.ip_forward 2>/dev/null || echo "?")
  [[ "$current_value" == "$desired_value" ]] && state=OK || state=DRIFT
  printf 'IP forwarding: deseado=%s (%s) actual=%s %s\n' "$effective" "$desired_value" "$current_value" "$state"
  printf '\nEl hotspot se configura con: %s hotspot\n' "$MODULE_DIR/network.sh"
}

# Devuelve 0 si el perfil Hotspot ya tiene la interfaz $1 y la PSK actual.
# Lee la PSK como root (un único prompt, solo si el resto coincide).
_hotspot_profile_ok() {
  local wifi="$1" ifname ssid mode method psk
  _network_hotspot_exists || return 1
  ifname=$(nmcli -g connection.interface-name connection show Hotspot 2>/dev/null || true)
  ssid=$(nmcli -g 802-11-wireless.ssid connection show Hotspot 2>/dev/null || true)
  mode=$(nmcli -g 802-11-wireless.mode connection show Hotspot 2>/dev/null || true)
  method=$(nmcli -g ipv4.method connection show Hotspot 2>/dev/null || true)
  [[ "$ifname" == "$wifi" && "$ssid" == "Hotspot" && "$mode" == "ap" && "$method" == "shared" ]] || return 1
  psk=$(root nmcli --show-secrets -g 802-11-wireless-security.psk connection show Hotspot 2>/dev/null || true)
  [[ "$psk" == "$HOTSPOT_PSK" ]]
}

# ---------------------------------------------------------------------------
# Configuración de red usada por install.sh
# ---------------------------------------------------------------------------
setup_custom_dns() {
  network_apply_dns
}

setup_hotspot_network() {
  log "Configurando hotspot..."

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Detectando interfaz wifi, IP forwarding, UFW y conexión Hotspot"
    return 0
  fi

  local wifi
  wifi=$(nmcli -t -f DEVICE,TYPE device status | awk -F: '$2=="wifi"{print $1; exit}')
  if [[ -z "$wifi" ]]; then
    warning_log "No se encontró interfaz wifi para el hotspot"
    return 0
  fi
  if ((${#HOTSPOT_PSK} < 8)); then
    error_log "HOTSPOT_PSK debe tener al menos 8 caracteres"
    return 1
  fi

  # Forwarding y reglas UFW por interfaz, en un solo lote.
  local saved_ip_forward="$IP_FORWARD" plan=""
  IP_FORWARD=on
  plan+="$(_network_forward_line 1)"$'\n'
  IP_FORWARD="$saved_ip_forward"

  if command -v ufw &>/dev/null; then
    # ufw allow sobre una regla existente es idempotente, así que no hace falta leerlas.
    plan+="$(cmd_line /usr/bin/ufw route allow in on "$wifi")"$'\n'
    plan+="$(cmd_line /usr/bin/ufw route allow out on "$wifi")"$'\n'
    plan+="$(cmd_line /usr/bin/ufw allow in on "$wifi" to any port 67 proto udp)"$'\n'
    plan+="$(cmd_line /usr/bin/ufw allow in on "$wifi" to any port 53 proto udp)"$'\n'
    plan+="$(cmd_line /usr/bin/ufw allow in on "$wifi" to any port 53 proto tcp)"$'\n'
  fi

  printf '%s' "$plan" | root_batch || {
    error_log "No se pudieron aplicar el forwarding y las reglas UFW del hotspot."
    return 1
  }

  # UFW se activa a través de ports.sh (abre primero OPEN_PORTS, SSH incluido).
  if command -v ufw &>/dev/null; then
    if declare -F ports_apply_state >/dev/null; then
      ports_apply_state || warning_log "No se pudo aplicar el estado de UFW (ports.sh)"
    else
      warning_log "ports.sh no está cargado; UFW no se ha activado desde el hotspot"
    fi
  fi

  if _hotspot_profile_ok "$wifi"; then
    log "El perfil Hotspot ya está en el estado deseado."
    return 0
  fi

  local psk_plan=""
  psk_plan+="$(cmd_line /usr/bin/nmcli con delete Hotspot) || true"$'\n'
  psk_plan+="$(cmd_line /usr/bin/nmcli con add type wifi ifname "$wifi" con-name Hotspot autoconnect no \
    ssid Hotspot \
    802-11-wireless.mode ap \
    802-11-wireless-security.key-mgmt wpa-psk \
    802-11-wireless-security.psk "$HOTSPOT_PSK" \
    802-11-wireless-security.proto rsn \
    802-11-wireless-security.group ccmp \
    802-11-wireless-security.pairwise ccmp \
    802-11-wireless-security.pmf 0 \
    ipv4.method shared)"$'\n'

  printf '%s' "$psk_plan" | root_batch || {
    error_log "No se pudo crear el perfil Hotspot."
    return 1
  }
  log "Perfil Hotspot creado."
}

network_usage() {
  cat <<EOF
Uso: $0 <comando>

Comandos:
  status      Muestra el DNS y el IP forwarding actuales frente al deseado
  apply       Aplica DNS y IP forwarding según los arrays de este archivo
  dns         Aplica solo la configuración DNS
  ip-forward  Aplica solo IP forwarding
  hotspot     Configura el perfil Hotspot de NetworkManager (portátil)
  list        Muestra el estado deseado actual

Edita DNS_SERVERS, DNS_FALLBACK_SERVERS, DNS_OVER_TLS e IP_FORWARD en este archivo.
Variables: DRY_RUN=y simula cambios; HOTSPOT_PSK=... para el hotspot.
EOF
}

network_main() {
  case "${1:-}" in
  status) network_print_status ;;
  apply) network_apply_state ;;
  dns) network_apply_dns ;;
  ip-forward) network_apply_ip_forward ;;
  hotspot)
    setup_hotspot_network
    ;;
  list)
    printf 'DNS_SERVERS=(%s)\n' "${DNS_SERVERS[*]}"
    printf 'DNS_FALLBACK_SERVERS=(%s)\n' "${DNS_FALLBACK_SERVERS[*]}"
    printf 'DNS_OVER_TLS=%s\n' "$DNS_OVER_TLS"
    printf 'IP_FORWARD=%s\n' "$IP_FORWARD"
    ;;
  -h | --help | "") network_usage ;;
  *)
    echo "Comando desconocido: $1" >&2
    network_usage
    return 1
    ;;
  esac
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  source "$MODULE_DIR/ports.sh"
  network_main "$@"
fi
