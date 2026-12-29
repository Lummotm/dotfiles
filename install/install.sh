#!/usr/bin/env bash
set -e
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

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
# extra/greetd/nombre.toml y extra/bin/start-*.
SUPPORTED_COMPOSITORS=(niri hyprland)

compositor_supported() {
  local candidate="$1" c
  for c in "${SUPPORTED_COMPOSITORS[@]}"; do
    [[ "$c" == "$candidate" ]] && return 0
  done
  return 1
}

compositor_wrapper_name() {
  case "$1" in
  hyprland) echo "hypr-session" ;;
  *) echo "$1" ;;
  esac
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

TIMER_REQUESTS=()
TIMER_APPLY_ALL=0

# ---------------------------------------------------------------------------
# Logs
# ---------------------------------------------------------------------------
log() {
  echo -e "\n[$(date '+%H:%M:%S')] $1"
  mkdir -p "$HOME/.logs"
  echo "[$(date '+%H:%M:%S')] $1" >>"$HOME/.logs/install_dotfiles.log"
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
# Paquetes (módulo en packages.sh)
# ---------------------------------------------------------------------------
source "$SCRIPT_DIR/modules/packages.sh"

# Instala únicamente los paquetes del compositor seleccionado cuando se
# configura greetd de forma independiente (--login).
install_compositor_packages() {
  local compositor="${1:-$COMPOSITOR}" compositor_packages=()

  mapfile -t compositor_packages < <(read_pkg_section "$compositor")
  if [[ ${#compositor_packages[@]} -eq 0 ]]; then
    compositor_packages=("$compositor")
  fi

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Se instalarían los paquetes de $compositor: ${compositor_packages[*]}"
    return 0
  fi

  command -v yay &>/dev/null || {
    error_log "yay no está instalado"
    return 1
  }

  log "Instalando paquetes de $compositor..."
  local sudo_helper
  sudo_helper=$(yay_sudo_helper) || return 1
  yay --sudo "$sudo_helper" -S --needed "${compositor_packages[@]}"
}

remove_inactive_compositor_packages() {
  local active="${1:-$COMPOSITOR}" old package
  local -a packages installed

  for old in "${SUPPORTED_COMPOSITORS[@]}"; do
    [[ "$old" == "$active" ]] && continue
    mapfile -t packages < <(read_pkg_section "$old")
    installed=()
    for package in "${packages[@]}"; do
      pacman -Q "$package" &>/dev/null && installed+=("$package")
    done
    ((${#installed[@]})) || continue

    if [[ "$DRY_RUN" == "y" ]]; then
      log "DRY RUN: Se desactivarían los paquetes de $old: ${installed[*]}"
    else
      log "Quitando paquetes del compositor inactivo ($old): ${installed[*]}"
      sudo pacman -R --noconfirm "${installed[@]}" ||
        warning_log "No se pudieron quitar algunos paquetes de $old"
    fi
  done
}

disable_hyprland_extras() {
  if ! command -v hyprpm &>/dev/null; then
    return 0
  fi

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Se desactivarían los plugins de hyprpm y se quitarían restos de Hyprland"
    return 0
  fi

  log "Desactivando plugins de hyprpm y limpiando restos de Hyprland..."
  hyprpm disable "*" &>/dev/null || true

  for package in hyprland xdg-desktop-portal-hyprland; do
    pacman -Q "$package" &>/dev/null &&
      sudo pacman -R --noconfirm "$package" ||
      warning_log "No se pudo quitar $package"
  done

  sudo rm -rf /var/cache/hyprpm "$HOME/.cache/hyprpm" 2>/dev/null || true
  [[ -n "${XDG_RUNTIME_DIR:-}" ]] && rm -rf "$XDG_RUNTIME_DIR/hyprpm" 2>/dev/null || true
  systemctl --user disable --now hyprland-session.target &>/dev/null || true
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
  local args=()
  [[ "$mode" == "" ]] && mode="$([[ "$TIMER_APPLY_ALL" == 1 ]] && echo all || echo overrides)"
  [[ "$mode" == all ]] || args+=("$mode")
  "$SCRIPT_DIR/modules/timer.sh" apply "${args[@]}" "${TIMER_REQUESTS[@]}"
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

  if [[ "$COMPOSITOR" != "hyprland" ]]; then
    disable_hyprland_extras
    remove_inactive_compositor_packages "$COMPOSITOR"
  fi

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
  local wrapper_name
  wrapper_name="$(compositor_wrapper_name "$COMPOSITOR")"
  local session_wrapper="/usr/local/bin/start-$wrapper_name"
  local wrapper_src="$REPO_DIR/extra/bin/start-$wrapper_name"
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
  --pkg-update               Actualiza repos oficiales con Polkit y después AUR
  --packages-diff            Muestra paquetes instalados que no están en packages.txt
  --packages-sync            Instala lo que falta y elimina lo que no está (pide confirmación)
  --keyring                  Limpia y repara las claves de pacman (archlinux + cachyos)
  --pkg-add [--section=X] <paquetes...>   Instala y los añade a packages.txt (sección por defecto: misc)
  --pkg-del <paquetes...>    Desinstala y los quita de packages.txt
                             (--pkg-add y --pkg-del consumen el resto de argumentos)

Sesión y sistema
  --login                    Configura el gestor de sesión (greetd)
  --greetd <greeter>         Igual que --login con greeter: noctalia | fgreeter
  --greeter                  Instala solo fggreeter
  --compositor <nombre>      Compositor de la sesión (disponibles: niri | hyprland)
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
  COMPOSITOR=...       Compositor de la sesión (niri | hyprland; por defecto: niri)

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
  $0 --login --compositor hyprland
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
  setup_pacman_polkit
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
    timer_key="${2%.timer}"
    if [[ "$timer_key" != all && "$timer_key" != restic-auto && "$timer_key" != wallpaper-cycle ]]; then
      echo "Error: timer desconocido: '$2' (disponibles: restic-auto wallpaper-cycle | all)" >&2
      exit 1
    fi
    TIMER_REQUESTS+=("$timer_key=$([[ "$1" == "--timer" ]] && echo on || echo off)")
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
  --dotfiles | --apply | --packages | --packages-diff | --packages-sync | --pkg-update | --keyring | --resources | \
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
    setup_pacman_polkit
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
  --pkg-update)
    start_sudo_keepalive
    packages_update
    ;;
  --keyring)
    start_sudo_keepalive
    repair_keyring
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
