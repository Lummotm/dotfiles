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

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Escribiendo $target"
    log "DRY RUN: sudo systemctl restart systemd-resolved && sudo resolvectl flush-caches"
    return 0
  fi

  log "Instalando reglas de DNS personalizadas."
  sudo mkdir -p "$(dirname "$target")"
  printf '%s\n' "$desired" | sudo tee "$target" >/dev/null
  sudo systemctl restart systemd-resolved || warning_log "No se pudo reiniciar systemd-resolved"
  sudo resolvectl flush-caches || true
}

_network_hotspot_exists() {
  nmcli -t -f NAME con show 2>/dev/null | grep -qx "Hotspot"
}

_hotspot_ufw() {
  if declare -F _ports_ufw >/dev/null 2>&1; then
    _ports_ufw "$@"
  elif [[ $EUID -eq 0 ]]; then
    ufw "$@"
  else
    sudo ufw "$@"
  fi
}

# Las escrituras de NetworkManager pueden fallar por polkit si no hay sesión
# gráfica/agente activo; usando sudo no dependen de la sesión.
_hotspot_nmcli_write() {
  if [[ $EUID -eq 0 ]]; then
    nmcli "$@"
  else
    sudo nmcli "$@"
  fi
}

# Valor efectivo: el perfil Hotspot necesita forwarding activo.
_network_ip_forward_effective() {
  if [[ "$IP_FORWARD" == off ]] && _network_hotspot_exists; then
    echo on
  else
    echo "$IP_FORWARD"
  fi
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

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Escribiendo $target (net.ipv4.ip_forward=$desired_value)"
    log "DRY RUN: sudo sysctl -w net.ipv4.ip_forward=$desired_value"
    return 0
  fi

  log "Configurando IP forwarding ($effective)..."
  echo "net.ipv4.ip_forward=$desired_value" | sudo tee "$target" >/dev/null
  sudo sysctl -w "net.ipv4.ip_forward=$desired_value" >/dev/null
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
  printf '\nEl hotspot (perfil NetworkManager y reglas UFW por interfaz) se configura con: %s hotspot\n' "$MODULE_DIR/network.sh"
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

  local saved_ip_forward="$IP_FORWARD"
  IP_FORWARD=on
  network_apply_ip_forward
  IP_FORWARD="$saved_ip_forward"

  if command -v ufw &>/dev/null; then
    local added=""
    added="$(_hotspot_ufw show added 2>/dev/null || true)"
    local -a ufw_rules=(
      "route allow in on $wifi"
      "route allow out on $wifi"
      "allow in on $wifi to any port 67 proto udp"
      "allow in on $wifi to any port 53 proto udp"
      "allow in on $wifi to any port 53 proto tcp"
    )
    local rule
    for rule in "${ufw_rules[@]}"; do
      if printf '%s\n' "$added" | grep -Fxq "ufw $rule"; then
        continue
      fi
      log "Añadiendo regla UFW: ufw $rule"
      # shellcheck disable=SC2086
      _hotspot_ufw $rule || warning_log "No se pudo añadir la regla UFW: ufw $rule"
    done
    # UFW se activa a través de ports.sh: abre primero OPEN_PORTS (SSH incluido)
    # y respeta FIREWALL_ENABLED.
    if declare -F ports_apply_state >/dev/null; then
      ports_apply_state || warning_log "No se pudo aplicar el estado de UFW (ports.sh)"
    else
      warning_log "ports.sh no está cargado; UFW no se ha activado desde el hotspot"
    fi
  fi

  local con_ok=0
  if _network_hotspot_exists; then
    local cur_ifname cur_ssid cur_mode cur_psk cur_method
    cur_ifname=$(nmcli -g connection.interface-name connection show "Hotspot" 2>/dev/null || true)
    cur_ssid=$(nmcli -g 802-11-wireless.ssid connection show "Hotspot" 2>/dev/null || true)
    cur_mode=$(nmcli -g 802-11-wireless.mode connection show "Hotspot" 2>/dev/null || true)
    cur_psk=$(nmcli --show-secrets -g 802-11-wireless-security.psk connection show "Hotspot" 2>/dev/null || true)
    cur_method=$(nmcli -g ipv4.method connection show "Hotspot" 2>/dev/null || true)
    if [[ "$cur_ifname" == "$wifi" && "$cur_ssid" == "Hotspot" && "$cur_mode" == "ap" &&
      "$cur_psk" == "$HOTSPOT_PSK" && "$cur_method" == "shared" ]]; then
      con_ok=1
    fi
  fi

  if [[ "$con_ok" == 1 ]]; then
    log "El perfil Hotspot ya está en el estado deseado."
  else
    _hotspot_nmcli_write con delete "Hotspot" 2>/dev/null || true
    _hotspot_nmcli_write con add type wifi ifname "$wifi" con-name "Hotspot" autoconnect no \
      ssid "Hotspot" \
      802-11-wireless.mode ap \
      802-11-wireless-security.key-mgmt wpa-psk \
      802-11-wireless-security.psk "$HOTSPOT_PSK" \
      802-11-wireless-security.proto rsn \
      802-11-wireless-security.group ccmp \
      802-11-wireless-security.pairwise ccmp \
      802-11-wireless-security.pmf 0 \
      ipv4.method shared
    log "Perfil Hotspot creado."
  fi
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
Variables: DRY_RUN=y simula cambios sin ejecutarlos; HOTSPOT_PSK=... para el hotspot.
EOF
}

network_main() {
  case "${1:-}" in
  status) network_print_status ;;
  apply) network_apply_state ;;
  dns) network_apply_dns ;;
  ip-forward) network_apply_ip_forward ;;
  hotspot) setup_hotspot_network ;;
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
