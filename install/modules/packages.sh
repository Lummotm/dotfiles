#!/usr/bin/env bash
# Paquetes (módulo compartido por install.sh)
MODULE_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "$MODULE_DIR/common.sh"
SCRIPT_DIR="${SCRIPT_DIR:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)}"
[[ -n "${PACKAGES_FILE:-}" ]] || PACKAGES_FILE="${REPO_DIR:-$HOME/dotfiles}/install/packages.txt"
# ---------------------------------------------------------------------------
# Paquetes (lista declarativa en install/packages.txt)
# ---------------------------------------------------------------------------

yay_sudo_helper() {
  local helper
  helper=$(elevation_method) || {
    error_log "No se encontró pkexec ni sudo. No se pueden instalar paquetes."
    return 1
  }
  log "Usando $helper para elevar privilegios." >&2
  printf '%s\n' "$helper"
}

# Imprime los paquetes de una sección de packages.txt, uno por línea
read_pkg_section() {
  awk -v sec="$1" '
    /^[ \t]*\[/ { gsub(/[\[\] \t\r]/, ""); cur = $0; next }
    cur == sec { sub(/#.*/, ""); for (i = 1; i <= NF; i++) print $i }
  ' "$PACKAGES_FILE"
}

# Rellena el array global "packages" según máquina y GPU
load_packages() {
  if [[ ! -f "$PACKAGES_FILE" ]]; then
    error_log "No existe $PACKAGES_FILE (ejecuta --dotfiles primero)"
    return 1
  fi

  local sections=(core apps nvim de misc "$COMPOSITOR" printers) s
  [[ "$gpu_type" == *amd* ]] && sections+=(amd)
  [[ "$gpu_type" == *intel* ]] && sections+=(intel)
  [[ "$gpu_type" == *nvidia* ]] && sections+=(nvidia)
  [[ "$machine_type" == "laptop" ]] && sections+=(laptop)
  # supergfxctl: solo portátiles con iGPU + Nvidia (sección [hybrid] en packages.txt)
  if [[ "$machine_type" == "laptop" && "$gpu_type" == *nvidia* &&
    ("$gpu_type" == *amd* || "$gpu_type" == *intel*) ]]; then
    sections+=(hybrid)
  fi

  mapfile -t packages < <(for s in "${sections[@]}"; do read_pkg_section "$s"; done | sort -u)
}

# Imprime todos los paquetes de packages.txt, de cualquier sección (incluida [keep])
read_pkg_all() {
  awk '
    /^[ \t]*\[/ { inside = 1; next }
    inside { sub(/#.*/, ""); for (i = 1; i <= NF; i++) print $i }
  ' "$PACKAGES_FILE"
}

# Instala paquetes con yay y los añade a la sección indicada de packages.txt si no existen
pkg_add() {
  local section="${1:-misc}"
  shift
  local pkgs=("$@")

  if [[ ${#pkgs[@]} -eq 0 ]]; then
    error_log "Debes indicar al menos un paquete para instalar."
    return 1
  fi

  # 1. Instalar con yay (si falla o cancelas, no toca packages.txt)
  # --needed evita reinstalar paquetes que ya están instalados.
  local helper
  helper=$(yay_sudo_helper) || return 1
  yay --sudo "$helper" -S --needed --noconfirm --ask=4 \
    --answerclean None --answerdiff None --answeredit None --answerupgrade None \
    "${pkgs[@]}" || return 1

  # 2. Comprobar qué paquetes ya existen en alguna sección de packages.txt
  declare -A existing=()
  local p
  while IFS= read -r p; do
    [[ -n "$p" ]] && existing["$p"]=1
  done < <(read_pkg_all)

  local to_add=()
  for p in "${pkgs[@]}"; do
    if [[ -n "${existing[$p]:-}" ]]; then
      log "'$p' ya estaba en packages.txt."
    else
      to_add+=("$p")
    fi
  done

  [[ ${#to_add[@]} -eq 0 ]] && return 0

  # 3. Si la sección no existe, crearla al final del archivo
  if ! grep -Eq "^\[${section}\]" "$PACKAGES_FILE"; then
    printf '\n[%s]\n' "$section" >>"$PACKAGES_FILE"
  fi

  # 4. Insertar paquetes nuevos al final de [section] (uno por línea)
  local new_lines
  new_lines=$(printf '%s\n' "${to_add[@]}")

  awk -v sec="$section" -v block="$new_lines" '
    BEGIN { in_sec = 0; inserted = 0 }
    /^[[:space:]]*\[/ {
      if (in_sec && !inserted) {
        print block
        inserted = 1
      }
      in_sec = ($0 ~ "^[[:space:]]*\\[" sec "\\][[:space:]]*$")
    }
    { print }
    END {
      if (in_sec && !inserted) print block
    }
  ' "$PACKAGES_FILE" >"${PACKAGES_FILE}.tmp" && mv "${PACKAGES_FILE}.tmp" "$PACKAGES_FILE"

  for p in "${to_add[@]}"; do
    log "Añadido '$p' a [$section] en packages.txt"
  done
}

# Elimina paquetes con yay -Rns y los borra de packages.txt
pkg_del() {
  local pkgs=("$@")

  if [[ ${#pkgs[@]} -eq 0 ]]; then
    error_log "Debes indicar al menos un paquete para eliminar."
    return 1
  fi

  if [[ ! -f "$PACKAGES_FILE" ]]; then
    error_log "No existe $PACKAGES_FILE"
    return 1
  fi

  # 1. Desinstalar con yay -Rns (si falla o cancelas, no toca packages.txt)
  local helper
  helper=$(yay_sudo_helper) || return 1
  yay --sudo "$helper" -Rns "${pkgs[@]}" || return 1

  # 2. Quitar cada paquete como token exacto (sin regex), conservando comentarios
  local p
  for p in "${pkgs[@]}"; do
    awk -v pkg="$p" '
      {
        line = $0; comment = ""
        if (match(line, /#.*/)) { comment = substr(line, RSTART); line = substr(line, 1, RSTART - 1) }
        n = split(line, toks, /[ \t\r]+/)
        out = ""; removed = 0
        for (i = 1; i <= n; i++) {
          if (toks[i] == "") continue
          if (toks[i] == pkg) { removed = 1; continue }
          out = out (out == "" ? "" : " ") toks[i]
        }
        if (!removed) { print; next }
        if (out == "") next
        print out (comment != "" ? " " comment : "")
      }
    ' "$PACKAGES_FILE" >"${PACKAGES_FILE}.tmp" && mv "${PACKAGES_FILE}.tmp" "$PACKAGES_FILE"
    log "Eliminado '$p' de packages.txt (si figuraba allí)."
  done
}

# Paquetes del sistema que NUNCA se tocan, aunque no estén en packages.txt.
# Cada entrada es una regex (grep -E) que debe coincidir con el nombre completo.
PROTECTED_PATTERNS=(
  # Base y kernel
  'base' 'base-devel' 'linux[a-z0-9_.+-]*' 'filesystem' 'systemd.*'
  '.*-ucode' '.*-firmware'

  # Arranque
  'grub' 'grub-.*' 'efibootmgr' 'efitools' 'os-prober'

  # Gestores de paquetes, root y distro
  'sudo' 'pacman.*' 'yay.*' 'paru.*' 'cachyos-.*' 'rebuild-detector'

  # Red
  'networkmanager' 'netctl' 'inetutils' 'ethtool' 'nfs-utils' 'ntp' 'xl2tpd'

  # Sistemas de ficheros y discos
  '.*-progs' 'e2fsprogs' 'dosfstools' 'xfsprogs' 'jfsutils'
  'dmraid' 'fsarchiver' 'hdparm' 'lsscsi' 'sg3_utils'

  # Hardware y diagnóstico
  'hwinfo' 'hwdetect' 'bluez-.*' 'switcheroo-control' 'haveged' 'accountsservice'

  # Sesión
  'greetd.*'

  # Fuentes de sistema
  'cantarell-fonts' 'awesome-terminal-fonts' 'noto-color-emoji.*'
)
PROTECTED_RE="^($(
  IFS='|'
  echo "${PROTECTED_PATTERNS[*]}"
))$"

# Imprime los paquetes instalados explícitamente que no están en packages.txt
# (en ninguna sección) ni son protegidos
packages_extras() {
  [[ -f "$PACKAGES_FILE" ]] || {
    error_log "No existe $PACKAGES_FILE"
    return 1
  }
  comm -13 <(read_pkg_all | sort -u) <(pacman -Qqet | sort -u) | grep -Ev "$PROTECTED_RE" || true
}

# Imprime la lista de "Optional For" de un paquete instalado (vacío si ninguna)
optional_for() {
  LC_ALL=C pacman -Qi "$1" | awk '
    /^Optional For/ { f = 1; sub(/^[^:]*: */, ""); line = $0; next }
    f && /^ /       { gsub(/^ +/, ""); line = line " " $0; next }
    f               { exit }
    END             { if (line != "None") print line }'
}

packages_diff() {
  log "Instalados explícitamente pero NO presentes en packages.txt:"
  local pkg opt
  while IFS= read -r pkg; do
    opt=$(optional_for "$pkg")
    if [[ -n "$opt" ]]; then
      echo "$pkg  (opcional de: $opt)"
    else
      echo "$pkg"
    fi
  done < <(packages_extras)
}

# Instala lo que falta y ELIMINA lo que no está en packages.txt (pide confirmación)
packages_sync() {
  load_packages || return 1
  if [[ ${#packages[@]} -eq 0 ]]; then
    error_log "La lista de paquetes está vacía; se aborta para no borrar nada."
    return 1
  fi

  install_all_packages || return 1

  local extras=()
  mapfile -t extras < <(packages_extras)
  if [[ ${#extras[@]} -eq 0 ]]; then
    log "Nada que eliminar: el sistema coincide con packages.txt."
    return 0
  fi

  log "Paquetes a ELIMINAR (no están en packages.txt):"
  printf '  - %s\n' "${extras[@]}"

  # Simula -Rns para mostrar también las dependencias huérfanas que arrastraría
  local full dragged=()
  if full=$(pacman -Rsp --print-format '%n' "${extras[@]}" 2>&1); then
    mapfile -t dragged < <(comm -13 \
      <(printf '%s\n' "${extras[@]}" | sort -u) \
      <(sort -u <<<"$full"))
    if [[ ${#dragged[@]} -gt 0 ]]; then
      log "Además se eliminarían estas dependencias huérfanas:"
      printf '  - %s\n' "${dragged[@]}"
    fi
  else
    warning_log "pacman no puede eliminar el conjunto tal cual:"
    echo "$full"
    log "No se elimina nada. Revisa los paquetes o añádelos a packages.txt."
    return 0
  fi

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: se eliminarían ${#extras[@]} paquetes con pacman -Rns"
    return 0
  fi

  # Nunca se confirma solo: con AUTOYES la respuesta por defecto es "no"
  if ask_yn "¿Eliminar estos ${#extras[@]} paquetes (y sus dependencias huérfanas)?" n; then
    root /usr/bin/pacman -Rns --noconfirm "${extras[@]}" || warning_log "No se pudieron eliminar todos (¿dependencias de otros paquetes?)"
  else
    log "No se ha eliminado nada."
  fi
}

install_all_packages() {
  if [[ "$DRY_RUN" == "y" && ! -f "$PACKAGES_FILE" ]]; then
    log "DRY RUN: $PACKAGES_FILE aún no existe (el repo no está clonado)"
    return 0
  fi
  load_packages || return 1

  local missing=() pkg
  declare -A installed=()
  while IFS= read -r pkg; do
    [[ -n "$pkg" ]] && installed["$pkg"]=1
  done < <(pacman -Qq 2>/dev/null)
  for pkg in "${packages[@]}"; do
    [[ -z "${installed[$pkg]:-}" ]] && missing+=("$pkg")
  done

  if [[ ${#missing[@]} -eq 0 ]]; then
    log "Todos los paquetes de packages.txt ya están instalados."
    return 0
  fi

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Se instalarían ${#missing[@]} paquetes que faltan:"
    printf '%s\n' "${missing[@]}" | while read -r pkg; do
      log "  - $pkg"
    done
    return 0
  fi

  command -v yay &>/dev/null || {
    error_log "yay no está instalado"
    return 1
  }

  log "Validando disponibilidad de ${#missing[@]} paquetes pendientes en repositorios y AUR..."
  local valid_packages=() not_found_packages=() not_in_repo=()
  declare -A in_repo=()

  # 1) Repos oficiales: una sola lectura local, sin red
  while IFS= read -r pkg; do in_repo["$pkg"]=1; done < <(pacman -Slq)

  for pkg in "${missing[@]}"; do
    if [[ -n "${in_repo[$pkg]:-}" ]]; then
      valid_packages+=("$pkg")
    else
      not_in_repo+=("$pkg")
    fi
  done

  # 2) AUR: una única petición con todos los que faltan
  if [[ ${#not_in_repo[@]} -gt 0 ]]; then
    local args=() resp
    for pkg in "${not_in_repo[@]}"; do
      args+=(--data-urlencode "arg[]=$pkg")
    done

    if resp=$(curl -fsS --max-time 20 "https://aur.archlinux.org/rpc/v5/info" "${args[@]}"); then
      for pkg in "${not_in_repo[@]}"; do
        if grep -q "\"Name\":\"$pkg\"" <<<"$resp"; then
          valid_packages+=("$pkg")
        else
          not_found_packages+=("$pkg")
          warning_log "No se encontró el paquete '$pkg'. Se omitirá."
        fi
      done
    else
      warning_log "No se pudo consultar el AUR; se asume que los paquetes restantes existen."
      valid_packages+=("${not_in_repo[@]}")
    fi
  fi

  if [[ ${#not_found_packages[@]} -gt 0 ]]; then
    log "---------------------------------------------------"
    log "PAQUETES NO ENCONTRADOS (revisión manual):"
    for missing in "${not_found_packages[@]}"; do
      log " - $missing"
    done
    log "---------------------------------------------------"
  fi

  if [[ ${#valid_packages[@]} -eq 0 ]]; then
    error_log "Ningún paquete válido para instalar."
    return 1
  fi

  local sudo_helper
  sudo_helper=$(yay_sudo_helper) || return 1
  log "Instalando ${#valid_packages[@]} paquetes con yay (repos + AUR)..."
  set +e
  yay --sudo "$sudo_helper" -S --needed --noconfirm --ask=4 \
    --answerclean None --answerdiff None --answeredit None --answerupgrade None \
    "${valid_packages[@]}"
  local rc=$?
  set -e
  [[ $rc -ne 0 ]] && warning_log "yay terminó con errores (código $rc). Revisa la salida."
  return 0
}

repair_keyring() {
  log "Reparando los keyrings de pacman..."
  [[ -d /var/lib/pacman/sync ]] || {
    error_log "no existe /var/lib/pacman/sync"
    return 1
  }

  local plan=""
  plan+="$(cmd_line /usr/bin/find /var/lib/pacman/sync -mindepth 1 -maxdepth 1 -delete)"$'\n'
  plan+="$(cmd_line /usr/bin/pacman -Sy --noconfirm archlinux-keyring cachyos-keyring)"$'\n'
  plan+="$(cmd_line /usr/bin/pacman-key --populate archlinux cachyos)"$'\n'

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: reparación de keyrings (lote de ${#plan} caracteres, no se ejecuta)"
    return 0
  fi
  printf '%s' "$plan" | root_batch || {
    error_log "No se pudieron reparar los keyrings."
    return 1
  }
  log "Keyrings reparados correctamente."
}

setup_pacman_polkit() {
  local rule="$REPO_DIR/extra/49-arch-updater-pacman.rules"
  local target="/etc/polkit-1/rules.d/49-arch-updater-pacman.rules"

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: instalaría $rule en $target"
    return 0
  fi
  [[ -f "$rule" ]] || {
    error_log "No existe la regla Polkit: $rule"
    return 1
  }
  if system_file_matches "$rule" "$target" 644; then
    log "La regla Polkit de pacman ya está instalada."
    return 0
  fi
  printf '%s\n' "$(cmd_line /usr/bin/install -Dm644 "$rule" "$target")" | root_batch || {
    error_log "No se pudo instalar la regla Polkit."
    return 1
  }
  log "Regla Polkit de pacman instalada."
}

packages_update() {
  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: root /usr/bin/pacman -Syu"
    log "DRY RUN: yay --sudo <helper> -Sua"
    return 0
  fi

  local helper
  helper=$(yay_sudo_helper) || return 1
  root /usr/bin/pacman -Syu || return 1
  yay --sudo "$helper" -Sua
}

# También puede usarse directamente para las operaciones frecuentes.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  case "${1:-}" in
  update)
    exec "$SCRIPT_DIR/../install.sh" --pkg-update
    ;;
  add)
    shift
    exec "$SCRIPT_DIR/../install.sh" --pkg-add "$@"
    ;;
  del | remove)
    shift
    exec "$SCRIPT_DIR/../install.sh" --pkg-del "$@"
    ;;
  diff)
    exec "$SCRIPT_DIR/../install.sh" --packages-diff
    ;;
  sync)
    exec "$SCRIPT_DIR/../install.sh" --packages-sync
    ;;
  keyring | repair-keyring)
    exec "$SCRIPT_DIR/../install.sh" --keyring
    ;;
  install)
    exec "$SCRIPT_DIR/../install.sh" --packages
    ;;
  *)
    echo "Uso: $0 {add|del|diff|sync|keyring|update|install} [paquetes...]" >&2
    exit 1
    ;;
  esac
fi
