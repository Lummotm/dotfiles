#!/usr/bin/env bash
set -e

MODULE_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "$MODULE_DIR/common.sh"
REPO_DIR="${REPO_DIR:-$HOME/dotfiles}"
DRY_RUN="${DRY_RUN:-}"

# ===========================================================================
# Estado deseado de binarios y ficheros de sistema de extra/
# ===========================================================================
# Formato: "origen_relativo_al_repo:destino_absoluto"
BINARIES=(
  "extra/bin/bluetooth-recover:/usr/local/bin/bluetooth-recover"
  "extra/bin/gpu-check:/usr/local/bin/gpu-check"
  "extra/bin/wayland-launcher:/usr/local/bin/wayland-launcher"
  "extra/bin/start-niri:/usr/local/bin/start-niri"
  "extra/bin/start-hypr-session:/usr/local/bin/start-hypr-session"
  "extra/bin/gpu-integrated-sleep:/usr/lib/systemd/system-sleep/gpu-integrated"
)

binaries_apply_state() {
  local entry src_rel dst src changed=0 missing=0
  for entry in "${BINARIES[@]}"; do
    src_rel="${entry%%:*}"
    dst="${entry#*:}"
    src="$REPO_DIR/$src_rel"
    if [[ ! -f "$src" ]]; then
      warning_log "No existe el binario origen $src; se omite."
      missing=1
      continue
    fi
    if [[ -f "$dst" && -x "$dst" ]] && cmp -s "$src" "$dst"; then
      continue
    fi
    if [[ "$DRY_RUN" == "y" ]]; then
      log "DRY RUN: sudo install -Dm755 $src $dst"
    else
      log "Instalando $dst"
      sudo install -Dm755 "$src" "$dst" || {
        warning_log "No se pudo instalar $dst"
        continue
      }
    fi
    changed=1
  done
  if [[ "$changed" == 0 ]]; then
    log "Los binarios de sistema ya están en el estado deseado."
  else
    log "Binarios de sistema aplicados."
  fi
  return 0
}

binaries_print_status() {
  printf '%-44s %s\n' DESTINO ESTADO
  printf '%-44s %s\n' -------------------------------------------- ------
  local entry src_rel dst src state any_drift=0
  for entry in "${BINARIES[@]}"; do
    src_rel="${entry%%:*}"
    dst="${entry#*:}"
    src="$REPO_DIR/$src_rel"
    if [[ ! -f "$src" ]]; then
      state=MISSING_SRC
      any_drift=1
    elif [[ ! -f "$dst" || ! -x "$dst" ]]; then
      state=FALTA
      any_drift=1
    elif cmp -s "$src" "$dst"; then
      state=OK
    else
      state=DESACTUALIZADO
      any_drift=1
    fi
    printf '%-44s %s\n' "$dst" "$state"
  done
  [[ "$any_drift" == 1 ]] && printf '\nHay diferencias en binarios. Usa: %s/../install.sh all\n' "$MODULE_DIR"
  return 0
}

binaries_usage() {
  cat <<EOF
Uso: $0 <comando>

Comandos:
  status   Comprueba si los binarios de extra/bin coinciden con sus destinos
  apply    Instala los binarios que falten o hayan cambiado
  list     Muestra el array BINARIES

Edita BINARIES en este archivo. Variables: DRY_RUN=y simula cambios.
EOF
}

binaries_main() {
  case "${1:-}" in
  status) binaries_print_status ;;
  apply) binaries_apply_state ;;
  list) printf 'BINARIES=(%s)\n' "${BINARIES[*]}" ;;
  -h | --help | "") binaries_usage ;;
  *)
    echo "Comando desconocido: $1" >&2
    binaries_usage
    return 1
    ;;
  esac
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  binaries_main "$@"
fi
