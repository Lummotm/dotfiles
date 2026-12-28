#!/usr/bin/env bash
set -e

# ---------------------------------------------------------------------------
# Configuración (todas se pueden sobrescribir desde el entorno)
# ---------------------------------------------------------------------------
DRY_RUN="${DRY_RUN:-}"
AUTOYES="${AUTOYES:-}"
HOTSPOT_PSK="${HOTSPOT_PSK:-ThinkingRock123}"
GRUB_FONT_SIZE="${GRUB_FONT_SIZE:-24}"

REPO_URL="https://github.com/Lummotm/dotfiles"
REPO_DIR="$HOME/dotfiles"
PACKAGES_FILE="${PACKAGES_FILE:-$REPO_DIR/install/packages.txt}"
PS3="Introduce el número de tu elección: "

machine_type="${MACHINE_TYPE:-}" # laptop | desktop (si no, se detecta)
gpu_type="${GPU_TYPE:-}"         # amd | intel | nvidia | amd+nvidia ... (si no, se detecta)
GREETER="${GREETER:-}"           # noctalia | fgreeter (si no, depende del tipo de máquina)
COMPOSITOR="${COMPOSITOR:-niri}"
THEME_NAME=""
TRACKING_MODE=""
SUDO_KEEPALIVE_PID=""
ACTIONS=()
packages=()

# Añadir aquí los compositores soportados (sección [nombre] en packages.txt,
# extra/greetd/nombre.toml y extra/bin/start-nombre).
SUPPORTED_COMPOSITORS=(niri)

compositor_supported() {
  local candidate="$1" c
  for c in "${SUPPORTED_COMPOSITORS[@]}"; do
    [[ "$c" == "$candidate" ]] && return 0
  done
  return 1
}

TRACKED_FILES=(
  "system/.config/nvim/lazy-lock.json"
  "system/.config/discord/settings.json"
  "system/.config/niri/colors.kdl"
  "system/.config/btop/themes/noctalia.theme"
  "system/.config/gtk-3.0/noctalia.css"
  "system/.config/tmux/themes/noctalia.conf"
  "system/.config/yazi/flavors/noctalia.yazi/flavor.toml"
  "system/.config/yazi/flavors/noctalia.yazi/tmtheme.xml"
  "system/.config/kitty/themes/noctalia.conf"
  "system/.config/niri/noctalia.kdl"
  "system/.config/nvim/lua/matugen.lua"
  "system/.sage"
  "system/.config/mpd"
)

# Carpetas que deben ser reales (no symlinks) para que stow enlace
# solo los archivos y no pliegue el directorio entero hacia el repo.
STOW_REAL_DIRS=(
  ".config/niri"
  ".config/discord"
  ".config/zathura"
  ".config/nvim"
  ".config/nvim/lua"
  ".config/noctalia"
  ".config/calibre"
  ".config/btop/themes"
  ".config/gtk-3.0"
  ".config/tmux/themes"
  ".config/yazi/flavors"
  ".config/kitty/themes"
  ".local/share/applications"
  ".local/share/icons"
  ".local/share/fonts"
  ".local/share/zoxide"
  ".config/systemd/user"
  ".local/bin"
)

# Timers de usuario y su estado por defecto. Los servicios viven en
# system/.config/systemd/user/. El backup se activa por defecto; la rotación de
# fondos no. Se pueden cambiar con --timer/--no-timer (o --timers para aplicar
# esta selección por defecto).
TIMER_KEYS=(restic-auto wallpaper-cycle)
declare -A TIMER_DEFAULTS=(
  [restic-auto]=on
  [wallpaper-cycle]=off
)
declare -A TIMER_DESCRIPTIONS=(
  [restic-auto]="Backup automático con restic"
  [wallpaper-cycle]="Rotación automática de fondos"
)
declare -A TIMER_OVERRIDES=()
TIMER_APPLY_ALL=0

timer_key_from_arg() {
  local name="${1%.timer}"
  if [[ "$name" == "all" ]]; then
    printf '%s\n' all
    return 0
  fi
  local key
  for key in "${TIMER_KEYS[@]}"; do
    if [[ "$key" == "$name" ]]; then
      printf '%s\n' "$key"
      return 0
    fi
  done
  return 1
}

timer_available_list() {
  local key list=()
  for key in "${TIMER_KEYS[@]}"; do
    list+=("$key")
  done
  printf '%s\n' "${list[*]}"
}

# ---------------------------------------------------------------------------
# Logs
# ---------------------------------------------------------------------------
log() {
  echo -e "\n[$(date '+%H:%M:%S')] $1"
  echo "[$(date '+%H:%M:%S')] $1" >>"$HOME/install_dotfiles.log"
}

error_log() {
  log "ERROR CRÍTICO: $1"
}

warning_log() {
  log "ADVERTENCIA: $1"
}

cleanup() {
  rm -rf /tmp/yay_install 2>/dev/null || true
  [[ -n "$SUDO_KEEPALIVE_PID" ]] && kill "$SUDO_KEEPALIVE_PID" 2>/dev/null || true
}
trap cleanup EXIT

# ---------------------------------------------------------------------------
# Preguntas y modo automático
# ---------------------------------------------------------------------------
is_autoyes() {
  [[ "$AUTOYES" =~ ^[Yy]$ ]]
}

# ask_yn "pregunta" [y|n]: devuelve 0 si sí. Con AUTOYES usa el valor por defecto.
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

ask_autoyes() {
  [[ -n "$AUTOYES" ]] && return
  if ask_yn "¿Autoconfirmar todo y reiniciar al terminar?" n; then
    AUTOYES=y
  else
    AUTOYES=n
  fi
}

detect_machine_type() {
  [[ -n "$machine_type" ]] && return
  if compgen -G "/sys/class/power_supply/BAT*" >/dev/null; then
    machine_type="laptop"
  else
    machine_type="desktop"
  fi
  log "Tipo de máquina detectado: $machine_type"
}

ask_machine_type() {
  [[ -n "$machine_type" ]] && return
  if is_autoyes; then
    detect_machine_type
    return
  fi
  echo -e "\n¿Qué tipo de máquina es esta?"
  select machine_type in "laptop" "desktop" "salir"; do
    case $machine_type in
    laptop | desktop) break ;;
    salir) exit 0 ;;
    *) echo "Opción inválida. Inténtalo de nuevo." ;;
    esac
  done
}

ask_gpu_type() {
  [[ -n "$gpu_type" ]] && return
  echo -e "\nSelecciona tus drivers gráficos:"
  select gpu_type in "amd" "nvidia" "intel" "amd+nvidia" "intel+nvidia" "ninguna" "salir"; do
    case $gpu_type in
    amd | nvidia | intel | amd+nvidia | intel+nvidia | ninguna) break ;;
    salir) exit 0 ;;
    *) echo "Opción inválida. Inténtalo de nuevo." ;;
    esac
  done
}

detect_gpu() {
  [[ -n "$gpu_type" ]] && return

  if ! command -v lspci >/dev/null; then
    sudo pacman -S --needed --noconfirm pciutils
  fi

  local gpus found=()
  gpus=$(lspci | grep -Ei 'vga|3d|display' || true)

  grep -Eq 'AMD|ATI' <<<"$gpus" && found+=(amd)
  grep -qi 'intel' <<<"$gpus" && found+=(intel)
  grep -qi 'nvidia' <<<"$gpus" && found+=(nvidia)

  # En modo Integrated (supergfxctl) la dGPU no aparece en lspci:
  # el driver instalado sirve como pista de que la máquina tiene Nvidia.
  if [[ " ${found[*]} " != *" nvidia "* ]] && pacman -Qq nvidia-utils &>/dev/null; then
    found+=(nvidia)
  fi

  if [[ ${#found[@]} -eq 0 ]]; then
    warning_log "No se detectó ninguna GPU conocida."
    if is_autoyes; then
      gpu_type="ninguna"
    else
      ask_gpu_type
    fi
    return
  fi

  gpu_type=$(
    IFS=+
    echo "${found[*]}"
  )
  log "GPU detectada: $gpu_type"
}

# ---------------------------------------------------------------------------
# Utilidades
# ---------------------------------------------------------------------------
service_install() {
  local service="$1"
  local flag="${2:-}"
  local cmd="sudo systemctl"
  [[ "$flag" == "--user" ]] && cmd="systemctl --user"

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: $cmd enable --now $service"
    return 0
  fi

  $cmd enable --now "$service" 2>/dev/null || warning_log "No se pudo habilitar $service"
}

# Reinicia una vez el controlador Bluetooth después de arrancar y lo deja
# apagado. Algunos adaptadores MediaTek combo conservan un estado BR/EDR
# inválido al cambiar desde Windows a Linux aunque Windows se haya apagado
# completamente.
setup_bluetooth_recover() {
  local script="$REPO_DIR/extra/bin/bluetooth-recover"
  local unit="$REPO_DIR/extra/systemd/bluetooth-recover.service"

  if [[ ! -f "$script" || ! -f "$unit" ]]; then
    warning_log "No se encuentran los archivos de recuperación Bluetooth"
    return 0
  fi

  sudo install -Dm755 "$script" /usr/local/bin/bluetooth-recover
  sudo install -Dm644 "$unit" /etc/systemd/system/bluetooth-recover.service
  sudo systemctl daemon-reload
  service_install bluetooth-recover.service
}

setup_bluetooth() {
  service_install bluetooth
  setup_bluetooth_recover
}

# Pide sudo una vez y mantiene el ticket vivo durante la instalación
start_sudo_keepalive() {
  [[ "$DRY_RUN" == "y" ]] && return 0
  [[ -n "$SUDO_KEEPALIVE_PID" ]] && return 0
  sudo -v || exit 1
  (
    while true; do
      sudo -n true 2>/dev/null || exit 0
      sleep 50
      kill -0 "$$" 2>/dev/null || exit 0
    done
  ) &
  SUDO_KEEPALIVE_PID=$!
}

# ---------------------------------------------------------------------------
# Sistema base
# ---------------------------------------------------------------------------
check_basics() {
  log "Comprobando conexión y espacio..."

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Verificando conexión a github.com"
    log "DRY RUN: Verificando espacio en disco"
    return 0
  fi

  ping -c 1 github.com &>/dev/null || {
    error_log "Sin internet"
    exit 1
  }

  local available
  available=$(df / | awk 'NR==2{print $4}')
  if [ "$available" -lt 10000000 ]; then
    warning_log "Poco espacio en disco (< 10GB)"
  fi
}

setup_pacman() {
  log "Configurando pacman..."

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Configurando /etc/pacman.conf"
    return 0
  fi

  if grep -qi "cachyos" /etc/os-release 2>/dev/null || grep -qi "cachyos" /proc/version 2>/dev/null; then
    log "Sistema CachyOS detectado. Aplicando pacman.conf con repositorios CachyOS..."
    sudo cp "$REPO_DIR/extra/pacman-cachyos.conf" /etc/pacman.conf
  else
    warning_log "No estás en CachyOS. Se usa el pacman.conf estándar."
    sudo cp "$REPO_DIR/extra/pacman.conf" /etc/pacman.conf
  fi

  sudo pacman -Sy
}

update_system_and_yay() {
  log "Actualizando sistema e instalando yay..."

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Actualizando mirrorlist con reflector"
    log "DRY RUN: Instalando base-devel y git"
    log "DRY RUN: Instalando yay desde AUR"
    return 0
  fi

  sudo pacman -Syu --noconfirm --needed base-devel git

  if ! command -v yay &>/dev/null; then
    rm -rf /tmp/yay_install
    git clone https://aur.archlinux.org/yay.git /tmp/yay_install
    (cd /tmp/yay_install && makepkg -si --noconfirm)
  fi
}

# ---------------------------------------------------------------------------
# Paquetes (lista declarativa en install/packages.txt)
# ---------------------------------------------------------------------------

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

  local sections=(core apps nvim de "$COMPOSITOR" printers) s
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
  yay -S "${pkgs[@]}" || return 1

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
  yay -Rns "${pkgs[@]}" || return 1

  # 2. Quitar los paquetes eliminados de packages.txt
  local p
  for p in "${pkgs[@]}"; do
    # Borra líneas que contengan solo ese paquete (con o sin espacios/comentario al final)
    sed -i -E "/^[[:space:]]*${p}[[:space:]]*(#.*)?$/d" "$PACKAGES_FILE"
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

  # Gestores de paquetes, sudo y distro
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
    sudo pacman -Rns --noconfirm "${extras[@]}" || warning_log "No se pudieron eliminar todos (¿dependencias de otros paquetes?)"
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

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Se instalarían ${#packages[@]} paquetes:"
    printf '%s\n' "${packages[@]}" | while read -r pkg; do
      log "  - $pkg"
    done
    return 0
  fi

  command -v yay &>/dev/null || {
    error_log "yay no está instalado"
    return 1
  }

  log "Validando disponibilidad de paquetes en repositorios y AUR..."
  local valid_packages=() missing_packages=() not_in_repo=()
  declare -A in_repo=()
  local pkg

  # 1) Repos oficiales: una sola lectura local, sin red
  while IFS= read -r pkg; do in_repo["$pkg"]=1; done < <(pacman -Slq)

  for pkg in "${packages[@]}"; do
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
          missing_packages+=("$pkg")
          warning_log "No se encontró el paquete '$pkg'. Se omitirá."
        fi
      done
    else
      warning_log "No se pudo consultar el AUR; se asume que los paquetes restantes existen."
      valid_packages+=("${not_in_repo[@]}")
    fi
  fi

  if [[ ${#missing_packages[@]} -gt 0 ]]; then
    log "---------------------------------------------------"
    log "PAQUETES NO ENCONTRADOS (revisión manual):"
    for missing in "${missing_packages[@]}"; do
      log " - $missing"
    done
    log "---------------------------------------------------"
  fi

  if [[ ${#valid_packages[@]} -eq 0 ]]; then
    error_log "Ningún paquete válido para instalar."
    return 1
  fi

  log "Instalando paquetes con yay (repos + AUR)..."
  cleanup_wayland_session_files
  set +e
  yay -S --needed --noconfirm --ask=4 \
    --answerclean None --answerdiff None --answeredit None --answerupgrade None \
    "${valid_packages[@]}"
  local rc=$?
  set -e
  [[ $rc -ne 0 ]] && warning_log "yay terminó con errores (código $rc). Revisa la salida."
  return 0
}

cleanup_wayland_session_files() {
  local compositor="${1:-$COMPOSITOR}"
  local session_file="/usr/share/wayland-sessions/${compositor}.desktop"

  if [[ -f "$session_file" ]] && ! pacman -Qo "$session_file" &>/dev/null; then
    sudo rm -f "$session_file"
  fi
}

install_compositor_packages() {
  local compositor="${1:-$COMPOSITOR}"
  local compositor_packages=()

  mapfile -t compositor_packages < <(read_pkg_section "$compositor")
  if [[ ${#compositor_packages[@]} -eq 0 ]]; then
    error_log "No hay paquetes definidos para la sección [$compositor]"
    return 1
  fi

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Se instalarían los paquetes de [$compositor]: ${compositor_packages[*]}"
    return 0
  fi

  cleanup_wayland_session_files "$compositor"
  log "Instalando paquetes del compositor [$compositor]..."
  sudo pacman -S --needed --noconfirm "${compositor_packages[@]}"

  case "$compositor" in
  niri) setup_noctalia_systemd_service ;;
  esac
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

  log "Configurando Noctalia como servicio systemd de usuario para Niri..."
  mkdir -p "$(dirname "$service_target")"
  sed '/^[[:space:]]*# WantedBy=niri\.service[[:space:]]*$/s/^[[:space:]]*# //' \
    "$service_source" >"$service_target"

  systemctl --user daemon-reload
  systemctl --user enable noctalia.service ||
    warning_log "No se pudo habilitar noctalia.service en el gestor systemd de usuario."
}

setup_user_timers() {
  local mode="${1:-}"
  if [[ -z "$mode" ]]; then
    if [[ "$TIMER_APPLY_ALL" == 1 ]]; then
      mode=all
    else
      mode=overrides
    fi
  fi

  local key unit desired has_changes=0
  local keys=()

  for key in "${TIMER_KEYS[@]}"; do
    if [[ "$mode" == "all" || -v "TIMER_OVERRIDES[$key]" ]]; then
      keys+=("$key")
      has_changes=1
    fi
  done

  if [[ "$has_changes" == 0 ]]; then
    log "No hay timers de usuario que cambiar."
    return 0
  fi

  log "Aplicando timers de usuario..."
  if [[ "$DRY_RUN" == "y" ]]; then
    for key in "${keys[@]}"; do
      desired="${TIMER_OVERRIDES[$key]:-${TIMER_DEFAULTS[$key]}}"
      if [[ "$desired" == "on" ]]; then
        log "DRY RUN: systemctl --user enable ${key}.timer"
      else
        log "DRY RUN: systemctl --user disable y stop ${key}.timer"
      fi
    done
    return 0
  fi

  systemctl --user daemon-reload ||
    warning_log "No se pudo recargar systemd de usuario"

  local graphical_active=0
  if systemctl --user is-active --quiet graphical-session.target; then
    graphical_active=1
  fi

  for key in "${keys[@]}"; do
    unit="${key}.timer"
    desired="${TIMER_OVERRIDES[$key]:-${TIMER_DEFAULTS[$key]}}"
    if [[ "$desired" == "on" ]]; then
      log "Activando $unit (${TIMER_DESCRIPTIONS[$key]})"
      systemctl --user enable "$unit" 2>/dev/null ||
        warning_log "No se pudo habilitar $unit"
      # Si ya hay sesión gráfica activa, arrancarlo también ahora
      if [[ "$graphical_active" == 1 ]]; then
        systemctl --user start "$unit" 2>/dev/null ||
          warning_log "No se pudo iniciar $unit"
      fi
    else
      log "Desactivando $unit (${TIMER_DESCRIPTIONS[$key]})"
      systemctl --user disable "$unit" 2>/dev/null || true
      systemctl --user stop "$unit" 2>/dev/null || true
    fi
  done
}

# ---------------------------------------------------------------------------
# Dotfiles y tema
# ---------------------------------------------------------------------------
setup_dotfiles() {
  log "Clonando dotfiles..."

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Clonando $REPO_URL en $REPO_DIR"
    return 0
  fi

  [ ! -d "$REPO_DIR" ] && git clone "$REPO_URL" "$REPO_DIR"

  cd "$REPO_DIR"
  log "Ajustando el nombre de usuario en los archivos de configuración..."
  find . -type f -not -path "*/\.git/*" -not -name "*.7z" -not -name "*.zip" \
    -not -name "*.png" -not -name "*.jpg" \
    -exec sed -i "s/davidn/$USER/g" {} + 2>/dev/null || true
}

setup_git_config() {
  log "Configurando git..."

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: git config --global http.postBuffer 52428800"
    return 0
  fi

  git config --global http.postBuffer 52428800
}

update_repo_tracking() {
  local STATE="$1"

  cd "$REPO_DIR" || return 1

  case "$STATE" in
  "--track")
    for file in "${TRACKED_FILES[@]}"; do
      git update-index --no-skip-worktree "$file" 2>/dev/null || true
      git update-index --no-assume-unchanged "$file" 2>/dev/null || true
    done
    ;;
  "--untrack")
    for file in "${TRACKED_FILES[@]}"; do
      git update-index --skip-worktree "$file" 2>/dev/null || true
      git update-index --assume-unchanged "$file" 2>/dev/null || true
    done
    ;;
  esac
}

ensure_real_dirs() {
  log "Creando carpetas reales para evitar el plegado de stow..."

  local dirs=("${STOW_REAL_DIRS[@]}") f
  # Las carpetas de los archivos generados por temas también deben ser reales
  for f in "${TRACKED_FILES[@]}"; do
    f="${f#system/}"
    dirs+=("$(dirname "$f")")
  done

  local d part cur
  local -a parts
  while IFS= read -r d; do
    cur="$HOME"
    IFS=/ read -ra parts <<<"$d"
    for part in "${parts[@]}"; do
      cur="$cur/$part"
      # Un symlink al repo (stow plegado de antes) se sustituye por carpeta real
      if [[ -L "$cur" && "$(readlink "$cur")" == *dotfiles/* ]]; then
        rm -f "$cur"
      fi
      [[ -d "$cur" ]] || mkdir -p "$cur"
    done
  done < <(printf '%s\n' "${dirs[@]}" | sort -u)

  # Limpia symlinks rotos de ejecuciones anteriores
  find "$HOME/.local/share" -xtype l -delete 2>/dev/null || true
}

setup_apply() {
  local theme="${THEME_NAME:-blur-rounded}"
  log "Aplicando dotfiles comunes y tema $theme..."

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Creando carpetas reales para stow"
    log "DRY RUN: Marcando archivos de tema como skip-worktree"
    log "DRY RUN: Enlazando system con stow y aplicando tema $theme"
    return 0
  fi

  if [ ! -d "$REPO_DIR/system" ]; then
    error_log "No existe $REPO_DIR/system. Ejecuta --dotfiles primero."
    return 1
  fi

  cd "$REPO_DIR" || return 1

  update_repo_tracking --untrack

  [ -f extra/mimeapps.list ] && cp extra/mimeapps.list "$HOME/.config/mimeapps.list"
  cp extra/bashrc "$HOME/.bashrc"

  mkdir -p "$HOME/.config" "$HOME/.themes" "$HOME/temp"
  ensure_real_dirs

  if ! stow --target="$HOME" --ignore='opencode\.desktop' -S system; then
    error_log "Falló stow de system"
    return 1
  fi

  local selector="$REPO_DIR/system/bin/ui/theme-selector.sh"
  if [ ! -x "$selector" ]; then
    error_log "No se encuentra el selector de temas en $selector"
    return 1
  fi

  log "Aplicando tema: $theme"
  if ! "$selector" --theme "$theme"; then
    error_log "No se pudo aplicar el tema $theme"
  fi
}

setup_resources() {
  log "Extrayendo fuentes, iconos y temas desde resources.7z..."
  local zip="$REPO_DIR/extra/resources.7z"
  local tmp="/tmp/dotfiles_resources"

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Extrayendo $zip"
    return 0
  fi

  if [ ! -f "$zip" ]; then
    warning_log "No existe $zip. Se omite la extracción de recursos."
    return 0
  fi

  rm -rf "$tmp" && mkdir -p "$tmp"
  7z x "$zip" -o"$tmp" -aoa >/dev/null

  mkdir -p "$HOME/.local/share/fonts" "$HOME/.local/share/icons" \
    "$HOME/.themes" "$HOME/Pictures/Wallpapers"
  [ -d "$tmp/fonts" ] && rsync -au "$tmp/fonts/" "$HOME/.local/share/fonts/"
  [ -d "$tmp/icons" ] && rsync -au "$tmp/icons/" "$HOME/.local/share/icons/"
  [ -d "$tmp/themes" ] && rsync -au "$tmp/themes/" "$HOME/.themes/"
  [ -d "$tmp/Wallpapers" ] && rsync -au "$tmp/Wallpapers/" "$HOME/Pictures/Wallpapers/"

  rm -rf "$tmp"
  fc-cache -f >/dev/null
  update-desktop-database "$HOME/.local/share/applications/" >/dev/null 2>&1 || true
  log "Recursos extraídos."
}

# ---------------------------------------------------------------------------
# Servicios y sistema
# ---------------------------------------------------------------------------
setup_audio() {
  log "Aplicando exclusión de Discord en audio."

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Copiando 10-adjustQuirkRules.conf a /etc/pipewire/pipewire-pulse.d/"
    log "DRY RUN: Reiniciando pipewire, pipewire-pulse y wireplumber"
    return 0
  fi

  local TARGET_DIR="/etc/pipewire/pipewire-pulse.d"
  sudo mkdir -p "$TARGET_DIR"
  if sudo cp "$REPO_DIR/extra/10-adjustQuirkRules.conf" "$TARGET_DIR/10-adjustQuirkRules.conf"; then
    systemctl --user restart pipewire pipewire-pulse wireplumber || warning_log "No se pudo reiniciar pipewire"
  else
    error_log "No se pudo configurar la exclusión de audio para Discord"
  fi
}

setup_mpd_service() {
  log "Configurando MPD..."

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Creando directorios de MPD y habilitando el servicio (user)"
    return 0
  fi

  if mkdir -p ~/.config/mpd/playlists ~/.local/state/mpd; then
    chmod 755 ~/.config/mpd ~/.local/state/mpd
    [ -d ~/Music ] && chmod 755 ~/Music
    service_install mpd --user
  else
    error_log "No se pudieron crear los directorios de MPD"
  fi
}

setup_keyd_service() {
  log "Configurando keyd..."

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Copiando configuración de keyd y habilitando el servicio"
    return 0
  fi

  local src="$REPO_DIR/extra/keyd/default.conf"
  if [ -f "$src" ]; then
    if sudo mkdir -p /etc/keyd && sudo cp "$src" /etc/keyd/default.conf; then
      service_install keyd
    else
      error_log "No se pudo copiar la configuración de keyd"
    fi
  else
    warning_log "No se encontró la configuración de keyd en $src"
  fi
}

setup_fish_shell() {
  log "Configurando Fish..."

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Cambiando shell por defecto a /usr/bin/fish"
    return 0
  fi

  local current
  current=$(getent passwd "$USER" | cut -d: -f7)
  if [ "$current" != "/usr/bin/fish" ]; then
    sudo chsh -s /usr/bin/fish "$USER" || error_log "No se pudo cambiar la shell a Fish"
  fi
}

setup_printers() {
  log "Configurando CUPS..."

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Habilitando cups.socket"
    return 0
  fi

  service_install cups.socket
}

setup_sysctl_gaming() {
  log "Optimizando sysctl para gaming (vm.max_map_count)..."

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Copiando 80-gamecompatibility.conf a /etc/sysctl.d/"
    return 0
  fi

  echo "vm.max_map_count = 2147483642" | sudo tee /etc/sysctl.d/80-gamecompatibility.conf >/dev/null
  sudo sysctl --system >/dev/null
}

setup_custom_dns() {
  log "Instalando reglas de DNS personalizadas."

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Escribiendo /etc/systemd/resolved.conf.d/dns_servers.conf"
    return 0
  fi

  sudo mkdir -p /etc/systemd/resolved.conf.d
  sudo tee /etc/systemd/resolved.conf.d/dns_servers.conf >/dev/null <<EOF
[Resolve]
DNS=1.1.1.1 1.0.0.1 2606:4700:4700::1111 2606:4700:4700::1001
FallbackDNS=8.8.8.8 8.8.4.4
DNSOverTLS=opportunistic
EOF

  sudo systemctl restart systemd-resolved
  sudo resolvectl flush-caches
}

setup_sudoers() {
  log "Configurando reglas sudoers..."

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Copiando custom-rules a /etc/sudoers.d/"
    if [[ "$machine_type" == "laptop" ]]; then
      log "DRY RUN: Copiando laptop-rules a /etc/sudoers.d/"
    fi
    return 0
  fi

  if [ -f "$REPO_DIR/extra/sudoers/custom-rules" ]; then
    local custom_rules="/tmp/dotfiles-custom-rules"
    sed "s/^davidn[[:space:]]/$USER /" "$REPO_DIR/extra/sudoers/custom-rules" >"$custom_rules"
    if sudo visudo -cf "$custom_rules" &>/dev/null; then
      sudo cp "$custom_rules" /etc/sudoers.d/custom-rules
      sudo chmod 440 /etc/sudoers.d/custom-rules
    else
      error_log "Errores de sintaxis en custom-rules"
    fi
  fi

  if [[ "$machine_type" == "laptop" && -f "$REPO_DIR/extra/sudoers/laptop-rules" ]]; then
    local laptop_rules="/tmp/dotfiles-laptop-rules"
    local battery_threshold
    local -a laptop_sed_args
    battery_threshold=$(find /sys/class/power_supply -maxdepth 2 -type f \
      -name charge_control_end_threshold -print -quit 2>/dev/null || true)
    laptop_sed_args=(-e "s/^davidn[[:space:]]/$USER /")
    [[ -n "$battery_threshold" ]] &&
      laptop_sed_args+=(-e "s#/sys/class/power_supply/BAT0/charge_control_end_threshold#$battery_threshold#")
    sed "${laptop_sed_args[@]}" "$REPO_DIR/extra/sudoers/laptop-rules" >"$laptop_rules"
    if sudo visudo -cf "$laptop_rules" &>/dev/null; then
      sudo cp "$laptop_rules" /etc/sudoers.d/laptop-rules
      sudo chmod 440 /etc/sudoers.d/laptop-rules
    else
      error_log "Errores de sintaxis en laptop-rules"
    fi
  fi
}

setup_crucial_disk_fstab() {
  log "Configurando Crucial X9 en fstab..."

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Detectando particiones del Crucial X9"
    log "DRY RUN: Configurando montaje en /home/$USER/mnt/"
    return 0
  fi

  local MOUNT_NTFS="/home/$USER/mnt/Crucial_X9"
  local MOUNT_EXT4="/home/$USER/mnt/Crucial_X9_ext4"

  # ¿Hay una línea (no comentada) de fstab con este punto de montaje?
  fstab_has_mount() {
    awk -v m="$1" '!/^[[:space:]]*#/ && $2 == m { f = 1 } END { exit !f }' /etc/fstab
  }

  if fstab_has_mount "$MOUNT_NTFS" && fstab_has_mount "$MOUNT_EXT4"; then
    log "Crucial X9 ya está en fstab. Se omite."
    return 0
  fi

  local LABEL_NTFS="CrucialX9"
  local LABEL_EXT4="CrucialX9_ext4"
  local UUID_NTFS UUID_EXT4

  UUID_NTFS=$(sudo blkid -o value -s UUID "$(sudo blkid -L "$LABEL_NTFS" 2>/dev/null)" 2>/dev/null || true)
  UUID_EXT4=$(sudo blkid -o value -s UUID "$(sudo blkid -L "$LABEL_EXT4" 2>/dev/null)" 2>/dev/null || true)

  if [[ -z "$UUID_NTFS" && -z "$UUID_EXT4" ]]; then
    warning_log "Disco Crucial X9 no detectado. Se omite la configuración de fstab."
    return 0
  fi
  [[ -z "$UUID_NTFS" ]] && warning_log "Partición NTFS del Crucial X9 no detectada. Se omitirá."
  [[ -z "$UUID_EXT4" ]] && warning_log "Partición ext4 del Crucial X9 no detectada. Se omitirá."

  local MOUNT_NTFS="/home/$USER/mnt/Crucial_X9"
  local MOUNT_EXT4="/home/$USER/mnt/Crucial_X9_ext4"

  # Un UUID vacío no debe contar como "ya está en fstab"
  in_fstab() { [[ -n "$1" ]] && grep -q "$1" /etc/fstab; }

  mkdir -p "/home/$USER/mnt"
  sudo chown -R "$USER:$USER" "/home/$USER/mnt"

  if [[ -n "$UUID_NTFS" ]] && ! in_fstab "$UUID_NTFS"; then
    log "Añadiendo partición NTFS del Crucial X9 a fstab..."
    [ -d "$MOUNT_NTFS" ] && sudo chattr -i "$MOUNT_NTFS" 2>/dev/null || true
    mkdir -p "$MOUNT_NTFS"
    sudo chown "$USER:$USER" "$MOUNT_NTFS"
    sudo chattr +i "$MOUNT_NTFS"
    echo -e "\n# Crucial X9 (Steam y backups - NTFS)\nUUID=$UUID_NTFS $MOUNT_NTFS ntfs3 user,noauto,uid=1000,gid=1000,exec,rw,nofail,prealloc,discard,windows_names,noatime 0 0" |
      sudo tee -a /etc/fstab >/dev/null
  fi

  if [[ -n "$UUID_EXT4" ]] && ! in_fstab "$UUID_EXT4"; then
    log "Añadiendo partición ext4 del Crucial X9 a fstab..."
    [ -d "$MOUNT_EXT4" ] && sudo chattr -i "$MOUNT_EXT4" 2>/dev/null || true
    mkdir -p "$MOUNT_EXT4"
    sudo chown "$USER:$USER" "$MOUNT_EXT4"
    sudo chattr +i "$MOUNT_EXT4"
    echo -e "# Crucial X9 (Proton compatdata - ext4)\nUUID=$UUID_EXT4 $MOUNT_EXT4 ext4 user,noauto,rw,exec,nofail 0 2" |
      sudo tee -a /etc/fstab >/dev/null
  fi

  sudo systemctl daemon-reload
  log "fstab del Crucial X9 revisado."
}

# ---------------------------------------------------------------------------
# Portátil
# ---------------------------------------------------------------------------
setup_autocpufreq() {
  log "Instalando auto-cpufreq..."

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Deshabilitando cpupower y thermald, instalando auto-cpufreq"
    return 0
  fi

  sudo systemctl disable --now cpupower.service thermald.service 2>/dev/null || true

  if systemctl is-active --quiet auto-cpufreq; then
    log "auto-cpufreq ya está activo, se omite."
    return 0
  fi

  sudo auto-cpufreq --install || warning_log "No se pudo instalar auto-cpufreq"
  sudo systemctl enable --now auto-cpufreq
}

setup_time_sync() {
  log "Configurando sincronización de hora (NTP + respaldo HTTP)..."

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Zona horaria, RTC en UTC y timer de respaldo HTTP"
    return 0
  fi

  sudo timedatectl set-timezone Europe/Madrid
  sudo timedatectl set-local-rtc 0
  sudo timedatectl set-ntp true

  sudo tee /usr/local/bin/sync-time-http >/dev/null <<'EOF'
#!/bin/sh
# Solo actúa si NTP no está sincronizado (p. ej. redes que bloquean UDP 123)
[ "$(timedatectl show -p NTPSynchronized --value)" = "yes" ] && exit 0
d=$(curl -sI --max-time 10 http://example.com | grep -i '^date:' | sed 's/^[Dd]ate: //' | tr -d '\r')
[ -n "$d" ] || exit 1
date -s "$d" && hwclock --systohc
EOF
  sudo chmod +x /usr/local/bin/sync-time-http

  sudo tee /etc/systemd/system/sync-time-http.service >/dev/null <<'EOF'
[Unit]
Description=Sync clock via HTTP Date header (fallback when NTP is blocked)
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/bin/sync-time-http
Restart=on-failure
RestartSec=15
EOF

  sudo tee /etc/systemd/system/sync-time-http.timer >/dev/null <<'EOF'
[Unit]
Description=HTTP time sync fallback at boot and hourly

[Timer]
OnBootSec=20
OnUnitActiveSec=1h

[Install]
WantedBy=timers.target
EOF

  sudo systemctl daemon-reload
  service_install sync-time-http.timer
}

# Hook de suspensión: tras despertar, el firmware vuelve a exponer la dGPU en
# el bus PCI y supergfxd no la quita de nuevo. Este hook lo hace en modo Integrated.
# El script vive en el repo: extra/bin/gpu-integrated-sleep
write_gpu_sleep_hook() {
  local src="$REPO_DIR/extra/bin/gpu-integrated-sleep"
  local dest="/usr/lib/systemd/system-sleep/gpu-integrated"

  if [ ! -f "$src" ]; then
    warning_log "No se encontró $src. Sin él, la dGPU reaparecerá al despertar de suspensión."
    return 0
  fi

  sudo install -Dm755 "$src" "$dest"
}

# GPU híbrida con supergfxctl (iGPU AMD/Intel + Nvidia).
# Sustituye al método antiguo (gpu-toggle / gpu-wrapper), que descargaba módulos
# en caliente y podía colgar el sistema.
setup_toggle_gpu() {
  log "Configurando supergfxctl (GPU híbrida, portátil)..."

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Instalando supergfxctl, copiando gpu-check y el hook de suspensión"
    log "DRY RUN: Habilitando supergfxd y eliminando gpu-toggle, gpu-wrapper y gpu-rules antiguos"
    return 0
  fi

  [[ -z "$gpu_type" ]] && detect_gpu

  # Solo tiene sentido con iGPU + Nvidia
  if [[ "$gpu_type" != *nvidia* || ("$gpu_type" != *amd* && "$gpu_type" != *intel*) ]]; then
    warning_log "No hay combinación iGPU + Nvidia ($gpu_type). Se omite supergfxctl."
    return 0
  fi

  if ! command -v supergfxctl &>/dev/null; then
    yay -S --needed --noconfirm supergfxctl || {
      error_log "No se pudo instalar supergfxctl"
      return 1
    }
  fi

  # Limpieza del método antiguo
  sudo rm -f /usr/local/bin/gpu-toggle /usr/local/bin/gpu-wrapper /etc/sudoers.d/gpu-rules

  if [ -f "$REPO_DIR/extra/bin/gpu-check" ]; then
    sudo cp "$REPO_DIR/extra/bin/gpu-check" /usr/local/bin/gpu-check
    sudo chmod 755 /usr/local/bin/gpu-check
  else
    warning_log "No se encontró extra/bin/gpu-check"
  fi

  write_gpu_sleep_hook

  service_install supergfxd

  # Si nvidia se carga en el initramfs, supergfxd no puede bloquearla al arrancar
  if grep -Eqs '^[[:space:]]*MODULES=.*nvidia' /etc/mkinitcpio.conf /etc/mkinitcpio.conf.d/* 2>/dev/null; then
    warning_log "Hay módulos nvidia en MODULES de mkinitcpio. Quítalos y ejecuta 'sudo mkinitcpio -P', o el modo Integrated no funcionará."
  fi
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

  echo "net.ipv4.ip_forward=1" | sudo tee /etc/sysctl.d/99-hotspot.conf >/dev/null
  sudo sysctl --system >/dev/null

  if command -v ufw &>/dev/null; then
    sudo ufw route allow in on "$wifi"
    sudo ufw route allow out on "$wifi"
    sudo ufw allow in on "$wifi" to any port 67 proto udp
    sudo ufw allow in on "$wifi" to any port 53 proto udp
    sudo ufw allow in on "$wifi" to any port 53 proto tcp
    sudo ufw --force enable
  fi

  nmcli con delete "Hotspot" 2>/dev/null || true
  nmcli con add type wifi ifname "$wifi" con-name "Hotspot" autoconnect no \
    ssid "Hotspot" \
    802-11-wireless.mode ap \
    802-11-wireless-security.key-mgmt wpa-psk \
    802-11-wireless-security.psk "$HOTSPOT_PSK" \
    802-11-wireless-security.proto rsn \
    802-11-wireless-security.group ccmp \
    802-11-wireless-security.pairwise ccmp \
    802-11-wireless-security.pmf 0 \
    ipv4.method shared
}

# ---------------------------------------------------------------------------
# Login (greetd)
# ---------------------------------------------------------------------------
setup_cool_greeter() {
  log "Instalando fggreeter..."
  local dir
  local session_wrapper="/usr/local/bin/start-$COMPOSITOR"
  local wrapper_src="$REPO_DIR/extra/bin/start-$COMPOSITOR"
  local local_fggreeter="$HOME/Projects/fggreeter/install.sh"

  if [[ ! -f "$wrapper_src" ]]; then
    error_log "No se encontró el wrapper de sesión $wrapper_src"
    return 1
  fi

  # Si el greeter ya está instalado y tenemos su checkout local,
  # reconfiguramos sin recompilar.
  if [[ -x /usr/local/bin/fggreeter && -x "$local_fggreeter" ]]; then
    sudo cp "$wrapper_src" "$session_wrapper"
    sudo chmod 755 "$session_wrapper"
    "$local_fggreeter" --no-build --no-deps --command "$session_wrapper" --user "$USER"
    return 0
  fi

  dir=$(mktemp -d) || return 1

  if git clone https://github.com/Lummotm/fggreeter "$dir/fggreeter"; then
    if (
      cd "$dir/fggreeter" &&
        sudo cp "$wrapper_src" "$session_wrapper" &&
        sudo chmod 755 "$session_wrapper" &&
        ./install.sh --command "$session_wrapper" --user "$USER"
    ); then
      rm -rf "$dir"
      return 0
    fi
  fi

  rm -rf "$dir"
  return 1
}

setup_login_greeter() {
  log "Configurando el gestor de sesión..."

  local greetd_base="$REPO_DIR/extra/greetd"
  local greetd_config use_fggreeter=0

  # noctalia-greeter permite elegir sesión; fgreeter/autologin necesitan una
  # sesión concreta y usan el wrapper del compositor seleccionado.
  install_compositor_packages "$COMPOSITOR"

  case "$GREETER" in
  noctalia)
    greetd_config="$greetd_base/noctalia.toml"
    ;;
  fgreeter)
    use_fggreeter=1
    greetd_config="$greetd_base/noctalia.toml" # respaldo si fggreeter falla
    ;;
  *)
    # Sin --greetd: portátil -> fggreeter, escritorio -> autologin
    if [[ "$machine_type" == "laptop" ]]; then
      use_fggreeter=1
      greetd_config="$greetd_base/noctalia.toml" # respaldo si fggreeter falla
    else
      greetd_config="$greetd_base/$COMPOSITOR.toml" # escritorio: autologin
    fi
    ;;
  esac

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Configurando greetd (greeter=${GREETER:-auto}, compositor=$COMPOSITOR, machine_type=$machine_type, fggreeter=$use_fggreeter)"
    return 0
  fi

  if [[ ! -f "$greetd_config" ]]; then
    error_log "No se encontró $greetd_config"
    return 1
  fi

  sudo systemctl disable ly.service ly@tty2.service sddm getty@tty2.service 2>/dev/null || true
  sudo rm -f /etc/systemd/system/getty@tty1.service.d/autologin.conf 2>/dev/null || true
  sudo systemctl daemon-reload

  if [ -f "$REPO_DIR/extra/bin/wayland-launcher" ]; then
    sudo cp "$REPO_DIR/extra/bin/wayland-launcher" /usr/local/bin/wayland-launcher
    sudo chmod 755 /usr/local/bin/wayland-launcher
  fi

  # Los paquetes del compositor instalan su propio .desktop.

  sudo pacman -S --needed --noconfirm greetd python
  if pacman -Qi ly &>/dev/null; then
    sudo pacman -Rns --noconfirm ly
  fi

  sudo mkdir -p /etc/greetd
  if [[ "$use_fggreeter" -eq 1 ]] && setup_cool_greeter; then
    log "fggreeter instalado."
  else
    if [[ "$use_fggreeter" -eq 1 ]]; then
      warning_log "fggreeter falló; usando noctalia.toml como respaldo."
    fi
    sudo cp "$greetd_config" /etc/greetd/config.toml
  fi
  sudo systemctl enable greetd.service
}

# ---------------------------------------------------------------------------
# Extras: GRUB
# ---------------------------------------------------------------------------
setup_grub() {
  log "Instalando tema de GRUB (fuente ${GRUB_FONT_SIZE}pt)..."

  if [[ ! -d /boot/grub && ! -d /boot/grub2 ]]; then
    warning_log "No se encuentra /boot/grub. Se omite el tema de GRUB."
    return 0
  fi

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Instalando minimal-grub-theme con fuente $GRUB_FONT_SIZE"
    return 0
  fi

  local dir
  dir=$(mktemp -d) || return 1
  if git clone https://github.com/Lummotm/minimal-grub-theme.git "$dir/grub"; then
    if (cd "$dir/grub" && chmod +x install.sh && sudo ./install.sh -font "$GRUB_FONT_SIZE"); then
      log "Tema de GRUB instalado."
    else
      error_log "Falló la instalación del tema de GRUB"
    fi
  else
    error_log "No se pudo clonar minimal-grub-theme"
  fi
  rm -rf "$dir"
}

# ---------------------------------------------------------------------------
# Ayuda
# ---------------------------------------------------------------------------
show_help() {
  cat <<EOF
Uso: $0 [opciones]

Sin opciones equivale a --full. Las opciones se ejecutan en el orden en que las escribes.

Instalación
  --full                     Instalación completa (detecta portátil y GPU)
  --dotfiles                 Clona el repo de dotfiles y configura git
  --apply                    Enlaza system con stow y aplica un tema
  --theme <nombre>           Tema para --apply (por defecto: blur-rounded)
  --resources                Extrae fuentes, iconos y temas desde resources.7z
  --update-tracking <modo>   --track | --untrack: marca o desmarca los archivos de tema en git

Paquetes
  --packages                 Instala/actualiza los paquetes de install/packages.txt
  --packages-diff            Muestra paquetes instalados que no están en packages.txt
  --packages-sync            Instala lo que falta y elimina lo que no está (pide confirmación)
  --pkg-add [--section=X] <paquetes...>   Instala y los añade a packages.txt (sección por defecto: misc)
  --pkg-del <paquetes...>    Desinstala y los quita de packages.txt
                             (--pkg-add y --pkg-del consumen el resto de argumentos)

Sesión y sistema
  --login                    Configura el gestor de sesión (greetd)
  --greetd <greeter>         Igual que --login con greeter: noctalia | fgreeter
  --greeter                  Instala solo fggreeter
  --compositor <nombre>      Compositor de la sesión (disponibles: niri)
  --audio                    Exclusión de Discord en PipeWire
  --keyd                     Configura keyd
  --bluetooth                Habilita Bluetooth y el reset del controlador tras arrancar
  --sudoers                  Reglas personalizadas de sudoers
  --dns                      Reglas de DNS personalizadas
  --printers                 Habilita CUPS
  --timers                   Aplica los timers de usuario según su valor por defecto
                             (restic-auto activo, wallpaper-cycle inactivo)
  --timer <nombre>           Activa un timer (restic-auto | wallpaper-cycle | all)
  --no-timer <nombre>        Desactiva un timer (restic-auto | wallpaper-cycle | all)
                             (--timer/--no-timer son repetibles; con --timers, --full o
                             --services-* parten de los valores por defecto; sueltos
                             cambian solo los timers indicados)
  --grub                     Instala el tema de GRUB

Portátil
  --gpu                      supergfxctl, gpu-check y hook de suspensión (iGPU + Nvidia)
  --hotspot                  Configura el hotspot
  --services-desktop         Servicios de escritorio (sin instalación completa)
  --services-laptop          Servicios de portátil (sin instalación completa)

  --help                     Muestra este menú

Variables de entorno:
  AUTOYES=y           No pregunta nada y reinicia al terminar
  DRY_RUN=y           Simula la ejecución sin hacer cambios reales
  HOTSPOT_PSK=...     Contraseña del hotspot (por defecto: ThinkingRock123)
  GRUB_FONT_SIZE=...  Tamaño de fuente de GRUB (por defecto: 24)
  PACKAGES_FILE=...   Lista de paquetes (por defecto: install/packages.txt)
  MACHINE_TYPE=...    laptop | desktop (por defecto: se detecta por la batería)
  GPU_TYPE=...        amd, intel, nvidia, amd+nvidia... (por defecto: se detecta con lspci)
  GREETER=...          noctalia | fgreeter (equivale a --greetd; por defecto: según la máquina)
  COMPOSITOR=...       Compositor de la sesión (por defecto: niri)

Ejemplos:
  $0 --full
  AUTOYES=y $0 --full
  DRY_RUN=y $0 --full
  $0 --dotfiles --apply --theme blur-rounded
  $0 --update-tracking --untrack
  $0 --pkg-add --section=apps firefox
  $0 --greetd fgreeter
  $0 --login --greetd noctalia
  $0 --login --compositor niri
  $0 --timer wallpaper-cycle
  $0 --no-timer restic-auto
  $0 --full --no-timer wallpaper-cycle
  GPU_TYPE=amd+nvidia $0 --gpu
EOF
}

# ---------------------------------------------------------------------------
# Instalación completa
# ---------------------------------------------------------------------------
full_install() {
  clear
  echo "Instalador base del sistema"
  echo "------------------------------"

  if [[ "$DRY_RUN" == "y" ]]; then
    log "MODO DRY RUN ACTIVADO - No se realizarán cambios reales"
  fi

  ask_autoyes
  start_sudo_keepalive

  ask_machine_type
  detect_gpu

  check_basics
  setup_pacman
  update_system_and_yay
  setup_dotfiles
  setup_git_config
  install_all_packages
  setup_apply
  setup_resources
  setup_sysctl_gaming
  setup_custom_dns

  setup_sudoers
  setup_audio
  setup_mpd_service
  setup_keyd_service
  setup_printers
  setup_fish_shell
  service_install bluetooth
  setup_bluetooth_recover
  setup_crucial_disk_fstab
  setup_user_timers all
  setup_grub

  if [[ "$machine_type" == "laptop" ]]; then
    setup_autocpufreq
    setup_hotspot_network
    setup_toggle_gpu
  fi

  log "¡Instalación completada!"

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: No se reiniciará el sistema"
    return 0
  fi

  if is_autoyes || ask_yn "¿Reiniciar ahora?" n; then
    reboot
  fi
}

# ---------------------------------------------------------------------------
# Argumentos
# ---------------------------------------------------------------------------
[[ $# -eq 0 ]] && set -- --full

if ! compositor_supported "$COMPOSITOR"; then
  echo "Error: compositor no soportado: '$COMPOSITOR'. Disponibles: ${SUPPORTED_COMPOSITORS[*]}" >&2
  exit 1
fi

# Primera pasada: leer argumentos sin ejecutar nada
while [[ $# -gt 0 ]]; do
  case "$1" in
  --theme)
    if [[ -z "${2:-}" ]]; then
      echo "Error: --theme requiere un nombre" >&2
      exit 1
    fi
    THEME_NAME="$2"
    shift 2
    continue
    ;;
  --greetd)
    case "${2:-}" in
    noctalia) GREETER="noctalia" ;;
    fgreeter | fggreeter) GREETER="fgreeter" ;;
    *)
      echo "Error: --greetd requiere 'noctalia' o 'fgreeter'" >&2
      exit 1
      ;;
    esac
    [[ " ${ACTIONS[*]} " == *" --login "* ]] || ACTIONS+=("--login")
    shift 2
    continue
    ;;
  --compositor)
    if ! compositor_supported "${2:-}"; then
      echo "Error: --compositor requiere uno de: ${SUPPORTED_COMPOSITORS[*]}" >&2
      exit 1
    fi
    COMPOSITOR="$2"
    shift 2
    continue
    ;;
  --timer | --no-timer)
    if [[ -z "${2:-}" ]]; then
      echo "Error: $1 requiere un nombre de timer (disponibles: $(timer_available_list) | all)" >&2
      exit 1
    fi
    if ! timer_key="$(timer_key_from_arg "$2")"; then
      echo "Error: timer desconocido: '$2' (disponibles: $(timer_available_list) | all)" >&2
      exit 1
    fi
    if [[ "$timer_key" == "all" ]]; then
      for timer_key_all in "${TIMER_KEYS[@]}"; do
        if [[ "$1" == "--timer" ]]; then
          TIMER_OVERRIDES["$timer_key_all"]=on
        else
          TIMER_OVERRIDES["$timer_key_all"]=off
        fi
      done
    else
      if [[ "$1" == "--timer" ]]; then
        TIMER_OVERRIDES["$timer_key"]=on
      else
        TIMER_OVERRIDES["$timer_key"]=off
      fi
    fi
    [[ " ${ACTIONS[*]} " == *" --timers "* ]] || ACTIONS+=("--timers")
    shift 2
    continue
    ;;
  --update-tracking)
    case "${2:-}" in
    --track | --untrack) TRACKING_MODE="$2" ;;
    "")
      echo "Error: a --update-tracking le falta el argumento (--track o --untrack)" >&2
      echo "Ejemplo: $0 --update-tracking --untrack" >&2
      exit 1
      ;;
    *)
      echo "Error: argumento inválido para --update-tracking: '$2' (usa --track o --untrack)" >&2
      exit 1
      ;;
    esac
    ACTIONS+=("--update-tracking")
    shift 2
    continue
    ;;
  --help)
    show_help
    exit 0
    ;;
  --pkg-add)
    shift
    PKG_ADD_SECTION="misc" # Sección por defecto (cámbiala a "apps" si prefieres)
    if [[ "${1:-}" == --section=* ]]; then
      PKG_ADD_SECTION="${1#*=}"
      shift
    fi
    PKG_ADD_LIST=("$@")
    ACTIONS+=("--pkg-add")
    break # Consume el resto de argumentos como nombres de paquetes
    ;;
  --login)
    [[ " ${ACTIONS[*]} " == *" --login "* ]] || ACTIONS+=("--login")
    ;;
  --dotfiles | --apply | --packages | --packages-diff | --packages-sync | --resources | \
    --audio | --gpu | --bluetooth | --sudoers | --hotspot | --printers | \
    --timers | --grub | --dns | --full | --services-desktop | --services-laptop | --greeter | --keyd)
    if [[ "$1" == "--timers" ]]; then
      TIMER_APPLY_ALL=1
      [[ " ${ACTIONS[*]} " == *" --timers "* ]] || ACTIONS+=("--timers")
    else
      ACTIONS+=("$1")
    fi
    ;;
  --pkg-del)
    shift
    PKG_DEL_LIST=("$@")
    ACTIONS+=("--pkg-del")
    break
    ;;
  *)
    echo "Opción desconocida: $1" >&2
    show_help
    exit 1
    ;;
  esac
  shift
done

# Segunda pasada: ejecutar en el orden en que se escribieron
for action in "${ACTIONS[@]}"; do
  case "$action" in
  --login)
    [[ -z "$machine_type" ]] && ask_machine_type
    setup_login_greeter
    ;;
  --dotfiles)
    setup_dotfiles
    setup_git_config
    ;;
  --apply)
    setup_apply
    ;;
  --packages)
    detect_machine_type
    detect_gpu
    start_sudo_keepalive
    install_all_packages
    ;;
  --packages-diff)
    detect_machine_type
    detect_gpu
    packages_diff
    ;;
  --packages-sync)
    detect_machine_type
    detect_gpu
    start_sudo_keepalive
    packages_sync
    ;;
  --resources)
    setup_resources
    ;;
  --audio)
    setup_audio
    ;;
  --bluetooth)
    start_sudo_keepalive
    setup_bluetooth
    ;;
  --gpu)
    start_sudo_keepalive
    detect_gpu
    setup_toggle_gpu
    ;;
  --sudoers)
    ask_machine_type
    setup_sudoers
    ;;
  --hotspot)
    setup_hotspot_network
    ;;
  --printers)
    setup_printers
    ;;
  --grub)
    setup_grub
    ;;
  --timers)
    setup_user_timers
    ;;
  --dns)
    setup_custom_dns
    ;;
  --full)
    full_install
    ;;
  --services-desktop)
    machine_type="desktop"
    setup_audio
    setup_mpd_service
    setup_keyd_service
    setup_sysctl_gaming
    setup_fish_shell
    service_install bluetooth
    setup_crucial_disk_fstab
    setup_user_timers all
    ;;
  --services-laptop)
    machine_type="laptop"
    detect_gpu
    setup_audio
    setup_mpd_service
    setup_keyd_service
    setup_sysctl_gaming
    setup_fish_shell
    service_install bluetooth
    setup_bluetooth_recover
    setup_time_sync
    setup_autocpufreq
    setup_crucial_disk_fstab
    setup_user_timers all
    setup_hotspot_network
    setup_toggle_gpu
    ;;
  --update-tracking)
    update_repo_tracking "$TRACKING_MODE"
    ;;
  --greeter)
    setup_cool_greeter
    ;;
  --keyd)
    setup_keyd_service
    ;;
  --pkg-add)
    pkg_add "$PKG_ADD_SECTION" "${PKG_ADD_LIST[@]}"
    ;;
  --pkg-del)
    pkg_del "${PKG_DEL_LIST[@]}"
    ;;
  esac
done
