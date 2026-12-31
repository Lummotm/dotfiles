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
    root /usr/bin/pacman -S --needed --noconfirm pciutils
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
source "$SCRIPT_DIR/modules/services.sh"
source "$SCRIPT_DIR/modules/network.sh"
source "$SCRIPT_DIR/modules/ports.sh"
source "$SCRIPT_DIR/modules/binaries.sh"

# Con sudo pide la contraseña una vez y mantiene el ticket vivo durante la
# instalación. Con pkexec no hace falta: los cambios van en lotes (root_batch).
start_sudo_keepalive() {
  [[ "$DRY_RUN" == "y" ]] && return 0
  [[ -n "$SUDO_KEEPALIVE_PID" ]] && return 0
  local method
  method=$(elevation_method) || exit 1
  [[ "$method" == "sudo" ]] || return 0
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

  local plan=""
  if grep -qi "cachyos" /etc/os-release 2>/dev/null || grep -qi "cachyos" /proc/version 2>/dev/null; then
    log "Sistema CachyOS detectado. Aplicando pacman.conf con repositorios CachyOS..."
    plan+="$(cmd_line /usr/bin/cp "$REPO_DIR/extra/pacman-cachyos.conf" /etc/pacman.conf)"$'\n'
  else
    warning_log "No estás en CachyOS. Se usa el pacman.conf estándar."
    plan+="$(cmd_line /usr/bin/cp "$REPO_DIR/extra/pacman.conf" /etc/pacman.conf)"$'\n'
  fi
  plan+="$(cmd_line /usr/bin/pacman -Sy)"$'\n'

  printf '%s' "$plan" | root_batch || {
    error_log "No se pudo configurar pacman"
    return 1
  }
}

update_system_and_yay() {
  log "Actualizando sistema e instalando yay..."

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Actualizando mirrorlist con reflector"
    log "DRY RUN: Instalando base-devel y git"
    log "DRY RUN: Instalando yay desde AUR"
    return 0
  fi

  root /usr/bin/pacman -Syu --noconfirm --needed base-devel git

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
    # hyprpm depende de hyprland: debe quitarse antes que el compositor.
    if [[ "$old" == "hyprland" ]] && pacman -Q hyprpm &>/dev/null; then
      installed+=(hyprpm)
    fi
    for package in "${packages[@]}"; do
      pacman -Q "$package" &>/dev/null && installed+=("$package")
    done
    ((${#installed[@]})) || continue

    if [[ "$DRY_RUN" == "y" ]]; then
      log "DRY RUN: Se desactivarían los paquetes de $old: ${installed[*]}"
    else
      log "Quitando paquetes del compositor inactivo ($old): ${installed[*]}"
      root /usr/bin/pacman -R --noconfirm "${installed[@]}" ||
        warning_log "No se pudieron quitar algunos paquetes de $old"
    fi
  done
}

disable_hyprland_extras() {
  local package has_changes=0
  local -a installed=()
  # hyprpm depende de hyprland: se quita primero para evitar romper pacman.
  for package in hyprpm hyprland xdg-desktop-portal-hyprland; do
    if pacman -Q "$package" &>/dev/null; then
      installed+=("$package")
      has_changes=1
    fi
  done
  if [[ -d /var/cache/hyprpm || -d "$HOME/.cache/hyprpm" ]]; then has_changes=1; fi
  if [[ -n "${XDG_RUNTIME_DIR:-}" && -d "$XDG_RUNTIME_DIR/hyprpm" ]]; then has_changes=1; fi
  # Ojo: no tocar hyprland-session.target. Esa unidad tiene
  # PropagatesStopTo=graphical-session.target y pararla cierra la sesión
  # gráfica activa (niri incluido) aunque se esté limpiando Hyprland.
  if [[ "$has_changes" == 0 ]]; then
    return 0
  fi

  if [[ "$DRY_RUN" == "y" ]]; then
    if [[ -n "$(command -v hyprpm || true)" ]]; then
      log "DRY RUN: Se desactivarían los plugins de hyprpm"
    fi
    if [[ ${#installed[@]} -gt 0 ]]; then
      log "DRY RUN: Se quitarían restos de Hyprland: ${installed[*]}"
    fi
    log "DRY RUN: Limpiando cachés de Hyprland"
    return 0
  fi

  log "Desactivando plugins de hyprpm y limpiando restos de Hyprland..."
  if command -v hyprpm &>/dev/null; then
    hyprpm disable "*" &>/dev/null || true
  fi

  local plan=""
  if [[ ${#installed[@]} -gt 0 ]]; then
    plan+="$(cmd_line /usr/bin/pacman -R --noconfirm "${installed[@]}")"$'\n'
  fi
  if [[ -d /var/cache/hyprpm || -d "$HOME/.cache/hyprpm" ]]; then
    plan+="$(cmd_line /usr/bin/rm -rf /var/cache/hyprpm "$HOME/.cache/hyprpm") 2>/dev/null || true"$'\n'
  fi
  if [[ -n "$plan" ]]; then
    printf '%s' "$plan" | root_batch || warning_log "No se pudieron quitar todos los restos de Hyprland"
  fi
  if [[ -n "${XDG_RUNTIME_DIR:-}" && -d "$XDG_RUNTIME_DIR/hyprpm" ]]; then
    rm -rf "$XDG_RUNTIME_DIR/hyprpm" 2>/dev/null || true
  fi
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
  local dirs=("${STOW_REAL_DIRS[@]}") f
  # Las carpetas de los archivos generados por temas también deben ser reales
  for f in "${TRACKED_FILES[@]}"; do
    f="${f#system/}"
    dirs+=("$(dirname "$f")")
  done

  local d part cur changed=0
  local -a parts
  while IFS= read -r d; do
    cur="$HOME"
    IFS=/ read -ra parts <<<"$d"
    for part in "${parts[@]}"; do
      cur="$cur/$part"
      # Un symlink al repo (stow plegado de antes) se sustituye por carpeta real
      if [[ -L "$cur" && "$(readlink "$cur")" == *dotfiles/* ]]; then
        rm -f "$cur"
        changed=1
      fi
      if [[ ! -d "$cur" ]]; then
        mkdir -p "$cur"
        changed=1
      fi
    done
  done < <(printf '%s\n' "${dirs[@]}" | sort -u)

  # Limpia symlinks rotos de ejecuciones anteriores
  local broken
  broken="$(find "$HOME/.local/share" -xtype l -print -delete 2>/dev/null || true)"
  if [[ -n "$broken" ]]; then changed=1; fi
  if [[ "$changed" == 1 ]]; then
    log "Carpetas reales preparadas."
  fi
}

theme_is_applied() {
  local theme="$1"
  local base="$REPO_DIR/themes/$theme/.config"
  local current manifest expected rel src dst
  [[ -d "$base" ]] || return 1
  [[ -f "$HOME/.cache/theme-selector/current" && -f "$HOME/.cache/theme-selector/manifest" ]] || return 1
  current="$(cat "$HOME/.cache/theme-selector/current" 2>/dev/null || true)"
  [[ "$current" == "$theme" ]] || return 1
  expected="$(find "$base" -type f -printf '%P\n' | LC_ALL=C sort)"
  manifest="$(LC_ALL=C sort "$HOME/.cache/theme-selector/manifest" 2>/dev/null || true)"
  [[ "$manifest" == "$expected" ]] || return 1
  while IFS= read -r rel; do
    [[ -z "$rel" ]] && continue
    src="$base/$rel"
    dst="$HOME/.config/$rel"
    [[ -L "$dst" && "$(readlink "$dst")" == "$src" ]] || return 1
  done <<<"$expected"
  return 0
}

setup_apply() {
  local theme="${THEME_NAME:-blur-rounded}"
  local changed=0

  if [[ "$COMPOSITOR" != "hyprland" ]]; then
    disable_hyprland_extras
    remove_inactive_compositor_packages "$COMPOSITOR"
  fi

  if [ ! -d "$REPO_DIR/system" ]; then
    error_log "No existe $REPO_DIR/system. Ejecuta --dotfiles primero."
    return 1
  fi

  local src_mime="$REPO_DIR/extra/mimeapps.list" dst_mime="$HOME/.config/mimeapps.list"
  local src_bashrc="$REPO_DIR/extra/bashrc" dst_bashrc="$HOME/.bashrc"

  if [[ -f "$src_mime" ]] && ! cmp -s "$src_mime" "$dst_mime" 2>/dev/null; then
    if [[ "$DRY_RUN" == "y" ]]; then
      log "DRY RUN: cp $src_mime $dst_mime"
    else
      mkdir -p "$HOME/.config"
      cp "$src_mime" "$dst_mime"
      changed=1
    fi
  fi

  if ! cmp -s "$src_bashrc" "$dst_bashrc" 2>/dev/null; then
    if [[ "$DRY_RUN" == "y" ]]; then
      log "DRY RUN: cp $src_bashrc $dst_bashrc"
    else
      cp "$src_bashrc" "$dst_bashrc"
      changed=1
    fi
  fi

  local stow_args=(--target="$HOME" --ignore='opencode\.desktop' -S system)
  local stow_pending=0
  if [[ -n "$(stow -n -v "${stow_args[@]}" 2>/dev/null || true)" ]]; then
    stow_pending=1
  fi

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Creando carpetas reales para stow"
    log "DRY RUN: Marcando archivos de tema como skip-worktree"
    if [[ "$stow_pending" == 1 ]]; then
      log "DRY RUN: Enlazando system con stow"
    else
      log "Los enlaces de stow ya están en el estado deseado."
    fi
    if theme_is_applied "$theme"; then
      log "El tema $theme ya está aplicado."
    else
      log "DRY RUN: Aplicando tema $theme"
    fi
    return 0
  fi

  if [[ "$changed" == 1 ]]; then
    log "Dotfiles comunes actualizados."
  fi

  cd "$REPO_DIR" || return 1
  update_repo_tracking --untrack

  mkdir -p "$HOME/.config" "$HOME/.themes" "$HOME/temp"
  ensure_real_dirs

  if [[ "$stow_pending" == 1 ]]; then
    log "Enlazando system con stow..."
    if ! stow "${stow_args[@]}"; then
      error_log "Falló stow de system"
      return 1
    fi
  else
    log "Los enlaces de stow ya están en el estado deseado."
  fi

  local selector="$REPO_DIR/system/bin/ui/theme-selector.sh"
  if [ ! -x "$selector" ]; then
    error_log "No se encuentra el selector de temas en $selector"
    return 1
  fi

  if theme_is_applied "$theme"; then
    log "El tema $theme ya está aplicado."
  else
    log "Aplicando tema: $theme"
    if ! "$selector" --theme "$theme"; then
      error_log "No se pudo aplicar el tema $theme"
    fi
  fi
}

_resources_paths_present() {
  local zip="$1" path dest
  while IFS= read -r path; do
    [[ -n "$path" ]] || continue
    case "$path" in
    fonts/*) dest="$HOME/.local/share/fonts/${path#fonts/}" ;;
    icons/*) dest="$HOME/.local/share/icons/${path#icons/}" ;;
    themes/*) dest="$HOME/.themes/${path#themes/}" ;;
    *) continue ;;
    esac
    [[ -e "$dest" ]] || return 1
  done < <(7z l -slt "$zip" 2>/dev/null | awk -F' = ' '/^Path = / { p = $2; if (p ~ /^(fonts|icons|themes)\/[^\/]+$/) print p }')
  return 0
}

setup_resources() {
  local zip="$REPO_DIR/extra/resources.7z"
  local tmp="/tmp/dotfiles_resources"
  local stamp="$HOME/.cache/dotfiles-resources.stamp"

  if [[ ! -f "$zip" ]]; then
    warning_log "No existe $zip. Se omite la extracción de recursos."
    return 0
  fi

  local zip_sig stamp_value=""
  zip_sig="$(stat -c '%s:%Y' "$zip" 2>/dev/null || true)"
  if [[ -f "$stamp" ]]; then
    stamp_value="$(cat "$stamp" 2>/dev/null || true)"
  fi
  if [[ -n "$zip_sig" && "$stamp_value" == "$zip_sig" ]] &&
    [[ -d "$HOME/.local/share/fonts" && -d "$HOME/.local/share/icons" && -d "$HOME/.themes" ]]; then
    if [[ "$DRY_RUN" == "y" ]]; then
      log "DRY RUN: Los recursos ya están extraídos; se omite."
    else
      log "Los recursos ya están extraídos; se omite."
    fi
    return 0
  fi

  # Sin stamp (por ejemplo tras actualizar el script), detecta si ya se extrajo.
  if [[ -z "$stamp_value" ]] && _resources_paths_present "$zip"; then
    if [[ "$DRY_RUN" == "y" ]]; then
      log "DRY RUN: Los recursos ya están extraídos; se omite."
    else
      mkdir -p "$(dirname "$stamp")"
      printf '%s\n' "$zip_sig" >"$stamp"
      log "Los recursos ya están extraídos; se omite."
    fi
    return 0
  fi

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Extrayendo $zip"
    return 0
  fi

  rm -rf "$tmp" && mkdir -p "$tmp"
  7z x "$zip" -o"$tmp" -aoa >/dev/null

  mkdir -p "$HOME/.local/share/fonts" "$HOME/.local/share/icons" \
    "$HOME/.themes"
  local changed=0 out
  if [ -d "$tmp/fonts" ]; then
    out=$(rsync -aui --out-format='%n' "$tmp/fonts/" "$HOME/.local/share/fonts/" 2>/dev/null || true)
    if [[ -n "$out" ]]; then changed=1; fi
  fi
  if [ -d "$tmp/icons" ]; then
    out=$(rsync -aui --out-format='%n' "$tmp/icons/" "$HOME/.local/share/icons/" 2>/dev/null || true)
    if [[ -n "$out" ]]; then changed=1; fi
  fi
  if [ -d "$tmp/themes" ]; then
    out=$(rsync -aui --out-format='%n' "$tmp/themes/" "$HOME/.themes/" 2>/dev/null || true)
    if [[ -n "$out" ]]; then changed=1; fi
  fi

  rm -rf "$tmp"
  mkdir -p "$(dirname "$stamp")"
  printf '%s\n' "$zip_sig" >"$stamp"
  if [[ "$changed" == 1 ]]; then
    fc-cache -f >/dev/null
    update-desktop-database "$HOME/.local/share/applications/" >/dev/null 2>&1 || true
    log "Recursos extraídos y actualizados."
  else
    log "Los recursos ya estaban actualizados."
  fi
}

# ---------------------------------------------------------------------------
# Servicios y sistema
# ---------------------------------------------------------------------------
setup_audio() {
  log "Aplicando exclusión de Discord en audio."

  local src="$REPO_DIR/extra/10-adjustQuirkRules.conf"
  local dst="/etc/pipewire/pipewire-pulse.d/10-adjustQuirkRules.conf"

  if system_file_matches "$src" "$dst" 644; then
    log "La exclusión de audio ya está configurada."
    return 0
  fi

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Copiando 10-adjustQuirkRules.conf a /etc/pipewire/pipewire-pulse.d/"
    log "DRY RUN: Reiniciando pipewire, pipewire-pulse y wireplumber"
    return 0
  fi

  if printf '%s\n' "$(cmd_line /usr/bin/install -Dm644 "$src" "$dst")" | root_batch; then
    systemctl --user restart pipewire pipewire-pulse wireplumber || warning_log "No se pudo reiniciar pipewire"
  else
    error_log "No se pudo configurar la exclusión de audio para Discord"
  fi
}

setup_fish_shell() {
  log "Configurando Fish..."

  local current
  current=$(getent passwd "$USER" | cut -d: -f7)
  if [ "$current" = "/usr/bin/fish" ]; then
    log "La shell por defecto ya es Fish."
    return 0
  fi

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Cambiando shell por defecto a /usr/bin/fish"
    return 0
  fi

  printf '%s\n' "$(cmd_line /usr/bin/chsh -s /usr/bin/fish "$USER")" | root_batch ||
    error_log "No se pudo cambiar la shell a Fish"
}

setup_sysctl_gaming() {
  log "Optimizando sysctl para gaming (vm.max_map_count)..."

  local target="/etc/sysctl.d/80-gamecompatibility.conf"
  local desired="vm.max_map_count = 2147483642"
  local current_file="" current_value need_write=0 need_apply=0
  if [[ -r "$target" ]]; then
    current_file="$(cat "$target" 2>/dev/null || true)"
  fi
  current_value="$(sysctl -n vm.max_map_count 2>/dev/null || true)"
  if [[ "$current_file" != "$desired" ]]; then need_write=1; fi
  if [[ "$current_value" != "2147483642" ]]; then need_apply=1; fi

  if [[ "$need_write" == 0 && "$need_apply" == 0 ]]; then
    log "sysctl de gaming ya está en el estado deseado."
    return 0
  fi

  local plan=""
  if [[ "$need_write" == 1 ]]; then
    plan+="$(printf 'cat > %q <<'\''SYSCTL'\''\n%s\nSYSCTL\n' "$target" "$desired")"$'\n'
  fi
  if [[ "$need_apply" == 1 ]]; then
    plan+="$(cmd_line /usr/bin/sysctl --system) >/dev/null"$'\n'
  fi

  if [[ "$DRY_RUN" == "y" ]]; then
    if [[ "$need_write" == 1 ]]; then
      log "DRY RUN: Copiando 80-gamecompatibility.conf a /etc/sysctl.d/"
    fi
    if [[ "$need_apply" == 1 ]]; then
      log "DRY RUN: root sysctl --system"
    fi
    return 0
  fi

  printf '%s' "$plan" | root_batch
}

setup_sudoers() {
  log "Configurando reglas sudoers..."

  local tmpdir plan="" pending=0 changed=0
  tmpdir="$(mktemp -d)" || return 1
  chmod 700 "$tmpdir"

  if [ -f "$REPO_DIR/extra/sudoers/custom-rules" ]; then
    local custom_rules="$tmpdir/custom-rules"
    local custom_dst="/etc/sudoers.d/custom-rules"
    sed "s/^davidn[[:space:]]/$USER /" "$REPO_DIR/extra/sudoers/custom-rules" >"$custom_rules"
    if system_file_matches "$custom_rules" "$custom_dst" 440; then
      :
    elif [[ "$DRY_RUN" == "y" ]]; then
      log "DRY RUN: Copiando custom-rules a /etc/sudoers.d/"
      pending=1
    else
      plan+="$(cmd_line /usr/bin/visudo -cf "$custom_rules") || { echo 'visudo: errores de sintaxis en custom-rules' >&2; exit 1; }"$'\n'
      plan+="$(cmd_line /usr/bin/install -Dm440 "$custom_rules" "$custom_dst")"$'\n'
    fi
  fi

  if [[ "$machine_type" == "laptop" && -f "$REPO_DIR/extra/sudoers/laptop-rules" ]]; then
    local laptop_rules="$tmpdir/laptop-rules"
    local laptop_dst="/etc/sudoers.d/laptop-rules"
    local battery_threshold
    local -a laptop_sed_args
    battery_threshold=$(find /sys/class/power_supply -maxdepth 2 -type f \
      -name charge_control_end_threshold -print -quit 2>/dev/null || true)
    laptop_sed_args=(-e "s/^davidn[[:space:]]/$USER /")
    [[ -n "$battery_threshold" ]] &&
      laptop_sed_args+=(-e "s#/sys/class/power_supply/BAT0/charge_control_end_threshold#$battery_threshold#")
    sed "${laptop_sed_args[@]}" "$REPO_DIR/extra/sudoers/laptop-rules" >"$laptop_rules"
    if system_file_matches "$laptop_rules" "$laptop_dst" 440; then
      :
    elif [[ "$DRY_RUN" == "y" ]]; then
      log "DRY RUN: Copiando laptop-rules a /etc/sudoers.d/"
      pending=1
    else
      plan+="$(cmd_line /usr/bin/visudo -cf "$laptop_rules") || { echo 'visudo: errores de sintaxis en laptop-rules' >&2; exit 1; }"$'\n'
      plan+="$(cmd_line /usr/bin/install -Dm440 "$laptop_rules" "$laptop_dst")"$'\n'
    fi
  fi

  if [[ -n "$plan" ]]; then
    if printf '%s' "$plan" | root_batch; then
      changed=1
    else
      rm -rf "$tmpdir"
      error_log "No se pudieron aplicar las reglas sudoers"
      return 1
    fi
  fi
  rm -rf "$tmpdir"

  if [[ "$changed" == 1 ]]; then
    log "Reglas sudoers aplicadas."
  elif [[ "$pending" == 0 ]]; then
    log "Las reglas sudoers ya están en el estado deseado."
  fi
}

setup_crucial_disk_fstab() {
  log "Configurando Crucial X9 en fstab..."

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

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Detectando particiones del Crucial X9"
    log "DRY RUN: Configurando montaje en /home/$USER/mnt/"
    return 0
  fi

  local LABEL_NTFS="CrucialX9"
  local LABEL_EXT4="CrucialX9_ext4"
  local UUID_NTFS="" UUID_EXT4="" uuid_out="" label uuid

  # Una sola lectura elevada para los dos UUID.
  uuid_out=$(root /usr/bin/bash -c '
    for l in "$@"; do
      dev=$(/usr/bin/blkid -L "$l" 2>/dev/null || true)
      uuid=""
      [[ -n "$dev" ]] && uuid=$(/usr/bin/blkid -o value -s UUID "$dev" 2>/dev/null || true)
      printf "%s=%s\n" "$l" "$uuid"
    done
  ' _ "$LABEL_NTFS" "$LABEL_EXT4") || uuid_out=""
  while IFS='=' read -r label uuid; do
    case "$label" in
    "$LABEL_NTFS") UUID_NTFS="$uuid" ;;
    "$LABEL_EXT4") UUID_EXT4="$uuid" ;;
    esac
  done <<<"$uuid_out"

  if [[ -z "$UUID_NTFS" && -z "$UUID_EXT4" ]]; then
    warning_log "Disco Crucial X9 no detectado. Se omite la configuración de fstab."
    return 0
  fi
  [[ -z "$UUID_NTFS" ]] && warning_log "Partición NTFS del Crucial X9 no detectada. Se omitirá."
  [[ -z "$UUID_EXT4" ]] && warning_log "Partición ext4 del Crucial X9 no detectada. Se omitirá."

  # Un UUID vacío no debe contar como "ya está en fstab"
  in_fstab() { [[ -n "$1" ]] && grep -q "$1" /etc/fstab; }

  local add_ntfs=0 add_ext4=0 changed=0
  if [[ -n "$UUID_NTFS" ]] && ! in_fstab "$UUID_NTFS"; then add_ntfs=1; fi
  if [[ -n "$UUID_EXT4" ]] && ! in_fstab "$UUID_EXT4"; then add_ext4=1; fi
  if [[ "$add_ntfs" == 0 && "$add_ext4" == 0 ]]; then
    log "fstab del Crucial X9 ya está actualizado. Se omite."
    return 0
  fi

  mkdir -p "/home/$USER/mnt"
  local plan=""
  plan+="$(cmd_line /usr/bin/chown "$USER:$USER" "/home/$USER/mnt")"$'\n'

  if [[ "$add_ntfs" == 1 ]]; then
    log "Añadiendo partición NTFS del Crucial X9 a fstab..."
    mkdir -p "$MOUNT_NTFS"
    [ -d "$MOUNT_NTFS" ] && plan+="$(cmd_line /usr/bin/chattr -i "$MOUNT_NTFS") 2>/dev/null || true"$'\n'
    plan+="$(cmd_line /usr/bin/chown "$USER:$USER" "$MOUNT_NTFS")"$'\n'
    plan+="$(cmd_line /usr/bin/chattr +i "$MOUNT_NTFS")"$'\n'
    local ntfs_line=$'\n# Crucial X9 (Steam y backups - NTFS)\n'"UUID=$UUID_NTFS $MOUNT_NTFS ntfs3 user,noauto,uid=1000,gid=1000,exec,rw,nofail,prealloc,discard,windows_names,noatime 0 0"
    plan+="$(printf 'cat >> /etc/fstab <<'\''FSTAB'\''\n%s\nFSTAB\n' "$ntfs_line")"$'\n'
    changed=1
  fi

  if [[ "$add_ext4" == 1 ]]; then
    log "Añadiendo partición ext4 del Crucial X9 a fstab..."
    mkdir -p "$MOUNT_EXT4"
    [ -d "$MOUNT_EXT4" ] && plan+="$(cmd_line /usr/bin/chattr -i "$MOUNT_EXT4") 2>/dev/null || true"$'\n'
    plan+="$(cmd_line /usr/bin/chown "$USER:$USER" "$MOUNT_EXT4")"$'\n'
    plan+="$(cmd_line /usr/bin/chattr +i "$MOUNT_EXT4")"$'\n'
    local ext4_line=$'# Crucial X9 (Proton compatdata - ext4)\n'"UUID=$UUID_EXT4 $MOUNT_EXT4 ext4 user,noauto,rw,exec,nofail 0 2"
    plan+="$(printf 'cat >> /etc/fstab <<'\''FSTAB'\''\n%s\nFSTAB\n' "$ext4_line")"$'\n'
    changed=1
  fi

  if [[ "$changed" == 1 ]]; then
    plan+="$(cmd_line /usr/bin/systemctl daemon-reload)"$'\n'
    if printf '%s' "$plan" | root_batch; then
      log "fstab del Crucial X9 actualizado."
    else
      error_log "No se pudo actualizar fstab del Crucial X9"
      return 1
    fi
  else
    log "fstab del Crucial X9 ya está actualizado."
  fi
}

# ---------------------------------------------------------------------------
# Portátil
# ---------------------------------------------------------------------------
setup_time_sync() {
  log "Configurando sincronización de hora (NTP + respaldo HTTP)..."

  local tz local_rtc ntp
  tz=$(timedatectl show -p Timezone --value 2>/dev/null || true)
  local_rtc=$(timedatectl show -p LocalRTC --value 2>/dev/null || true)
  ntp=$(timedatectl show -p NTP --value 2>/dev/null || true)

  local plan="" changed=0 unit_changed=0
  if [[ "$tz" != "Europe/Madrid" ]]; then
    plan+="$(cmd_line /usr/bin/timedatectl set-timezone Europe/Madrid)"$'\n'
    changed=1
  fi
  if [[ "$local_rtc" != "no" && "$local_rtc" != "0" ]]; then
    plan+="$(cmd_line /usr/bin/timedatectl set-local-rtc 0)"$'\n'
    changed=1
  fi
  if [[ "$ntp" != "yes" ]]; then
    plan+="$(cmd_line /usr/bin/timedatectl set-ntp true)"$'\n'
    changed=1
  fi

  local sync_script sync_service sync_timer
  sync_script=$(cat <<'EOF'
#!/bin/sh
# Solo actúa si NTP no está sincronizado (p. ej. redes que bloquean UDP 123)
[ "$(timedatectl show -p NTPSynchronized --value)" = "yes" ] && exit 0
d=$(curl -sI --max-time 10 http://example.com | grep -i '^date:' | sed 's/^[Dd]ate: //' | tr -d '\r')
[ -n "$d" ] || exit 1
date -s "$d" && hwclock --systohc
EOF
)
  sync_service=$(cat <<'EOF'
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
)
  sync_timer=$(cat <<'EOF'
[Unit]
Description=HTTP time sync fallback at boot and hourly

[Timer]
OnBootSec=20
OnUnitActiveSec=1h

[Install]
WantedBy=timers.target
EOF
)

  local tmpdir
  tmpdir="$(mktemp -d)" || return 1
  chmod 700 "$tmpdir"
  printf '%s\n' "$sync_script" >"$tmpdir/sync-time-http"
  printf '%s\n' "$sync_service" >"$tmpdir/sync-time-http.service"
  printf '%s\n' "$sync_timer" >"$tmpdir/sync-time-http.timer"

  if ! system_file_matches "$tmpdir/sync-time-http" "/usr/local/bin/sync-time-http" 755; then
    plan+="$(cmd_line /usr/bin/install -Dm755 "$tmpdir/sync-time-http" /usr/local/bin/sync-time-http)"$'\n'
    changed=1
  fi
  if ! system_file_matches "$tmpdir/sync-time-http.service" "/etc/systemd/system/sync-time-http.service" 644; then
    plan+="$(cmd_line /usr/bin/install -Dm644 "$tmpdir/sync-time-http.service" /etc/systemd/system/sync-time-http.service)"$'\n'
    changed=1
    unit_changed=1
  fi
  if ! system_file_matches "$tmpdir/sync-time-http.timer" "/etc/systemd/system/sync-time-http.timer" 644; then
    plan+="$(cmd_line /usr/bin/install -Dm644 "$tmpdir/sync-time-http.timer" /etc/systemd/system/sync-time-http.timer)"$'\n'
    changed=1
    unit_changed=1
  fi
  if [[ "$unit_changed" == 1 ]]; then
    plan+="$(cmd_line /usr/bin/systemctl daemon-reload)"$'\n'
  fi

  if [[ -n "$plan" ]]; then
    if ! printf '%s' "$plan" | root_batch; then
      rm -rf "$tmpdir"
      error_log "No se pudo configurar la sincronización de hora"
      return 1
    fi
  fi
  rm -rf "$tmpdir"
  service_install sync-time-http.timer
  if [[ "$changed" == 0 ]]; then
    log "La configuración de hora ya está en el estado deseado."
  fi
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

  if system_file_matches "$src" "$dest" 755; then
    return 0
  fi
  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: root install -Dm755 $src $dest"
    return 0
  fi
  printf '%s\n' "$(cmd_line /usr/bin/install -Dm755 "$src" "$dest")" | root_batch
}

# GPU híbrida con supergfxctl (iGPU AMD/Intel + Nvidia).
# Sustituye al método antiguo (gpu-toggle / gpu-wrapper), que descargaba módulos
# en caliente y podía colgar el sistema.
setup_toggle_gpu() {
  log "Configurando supergfxctl (GPU híbrida, portátil)..."

  [[ -z "$gpu_type" ]] && detect_gpu

  # Solo tiene sentido con iGPU + Nvidia
  if [[ "$gpu_type" != *nvidia* || ("$gpu_type" != *amd* && "$gpu_type" != *intel*) ]]; then
    warning_log "No hay combinación iGPU + Nvidia ($gpu_type). Se omite supergfxctl."
    return 0
  fi

  local old
  local -a old_files=(/usr/local/bin/gpu-toggle /usr/local/bin/gpu-wrapper /etc/sudoers.d/gpu-rules)
  local gpu_check_src="$REPO_DIR/extra/bin/gpu-check"
  local gpu_check_dst="/usr/local/bin/gpu-check"

  if [[ "$DRY_RUN" == "y" ]]; then
    if ! command -v supergfxctl &>/dev/null; then
      log "DRY RUN: Instalando supergfxctl"
    fi
    for old in "${old_files[@]}"; do
      if [[ -e "$old" ]]; then
        log "DRY RUN: root rm -f $old"
      fi
    done
    if [[ -f "$gpu_check_src" ]] && ! system_file_matches "$gpu_check_src" "$gpu_check_dst" 755; then
      log "DRY RUN: root install -Dm755 $gpu_check_src $gpu_check_dst"
    fi
    write_gpu_sleep_hook
    service_install supergfxd
    return 0
  fi

  if ! command -v supergfxctl &>/dev/null; then
    yay -S --needed --noconfirm supergfxctl || {
      error_log "No se pudo instalar supergfxctl"
      return 1
    }
  fi

  # Limpieza del método antiguo y ficheros nuevos, en un solo lote
  local plan=""
  for old in "${old_files[@]}"; do
    if [[ -e "$old" ]]; then
      plan+="$(cmd_line /usr/bin/rm -f "$old")"$'\n'
    fi
  done

  if [ -f "$gpu_check_src" ]; then
    if ! system_file_matches "$gpu_check_src" "$gpu_check_dst" 755; then
      plan+="$(cmd_line /usr/bin/install -Dm755 "$gpu_check_src" "$gpu_check_dst")"$'\n'
    fi
  else
    warning_log "No se encontró extra/bin/gpu-check"
  fi

  local hook_src="$REPO_DIR/extra/bin/gpu-integrated-sleep"
  local hook_dst="/usr/lib/systemd/system-sleep/gpu-integrated"
  if [ ! -f "$hook_src" ]; then
    warning_log "No se encontró $hook_src. Sin él, la dGPU reaparecerá al despertar de suspensión."
  elif ! system_file_matches "$hook_src" "$hook_dst" 755; then
    plan+="$(cmd_line /usr/bin/install -Dm755 "$hook_src" "$hook_dst")"$'\n'
  fi

  if [[ -n "$plan" ]]; then
    if ! printf '%s' "$plan" | root_batch; then
      error_log "No se pudieron instalar los ficheros de supergfxctl"
      return 1
    fi
  fi

  service_install supergfxd

  # Si nvidia se carga en el initramfs, supergfxd no puede bloquearla al arrancar
  if grep -Eqs '^[[:space:]]*MODULES=.*nvidia' /etc/mkinitcpio.conf /etc/mkinitcpio.conf.d/* 2>/dev/null; then
    warning_log "Hay módulos nvidia en MODULES de mkinitcpio. Quítalos y ejecuta 'sudo mkinitcpio -P', o el modo Integrated no funcionará."
  fi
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

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Instalando fggreeter (wrapper $wrapper_name)"
    return 0
  fi

  # Si el greeter ya está instalado y tenemos su checkout local,
  # reconfiguramos sin recompilar.
  if [[ -x /usr/local/bin/fggreeter && -x "$local_fggreeter" ]]; then
    if ! printf '%s\n' "$(cmd_line /usr/bin/install -Dm755 "$wrapper_src" "$session_wrapper")" | root_batch; then
      error_log "No se pudo instalar el wrapper de sesión $session_wrapper"
      return 1
    fi
    "$local_fggreeter" --no-build --no-deps --command "$session_wrapper" --user "$USER"
    return 0
  fi

  dir=$(mktemp -d) || return 1

  if git clone https://github.com/Lummotm/fggreeter "$dir/fggreeter"; then
    if (
      cd "$dir/fggreeter" &&
        printf '%s\n' "$(cmd_line /usr/bin/install -Dm755 "$wrapper_src" "$session_wrapper")" | root_batch &&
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

  local plan=""
  plan+="$(cmd_line /usr/bin/systemctl disable ly.service ly@tty2.service sddm getty@tty2.service) 2>/dev/null || true"$'\n'
  plan+="$(cmd_line /usr/bin/rm -f /etc/systemd/system/getty@tty1.service.d/autologin.conf) 2>/dev/null || true"$'\n'
  plan+="$(cmd_line /usr/bin/systemctl daemon-reload)"$'\n'

  if [ -f "$REPO_DIR/extra/bin/wayland-launcher" ]; then
    plan+="$(cmd_line /usr/bin/install -Dm755 "$REPO_DIR/extra/bin/wayland-launcher" /usr/local/bin/wayland-launcher)"$'\n'
  fi

  # Los paquetes del compositor instalan su propio .desktop.

  plan+="$(cmd_line /usr/bin/pacman -S --needed --noconfirm greetd python)"$'\n'
  if pacman -Qi ly &>/dev/null; then
    plan+="$(cmd_line /usr/bin/pacman -Rns --noconfirm ly)"$'\n'
  fi

  plan+="$(cmd_line /usr/bin/mkdir -p /etc/greetd)"$'\n'
  if ! printf '%s' "$plan" | root_batch; then
    error_log "No se pudieron preparar los paquetes y ficheros de greetd"
    return 1
  fi

  if [[ "$use_fggreeter" -eq 1 ]] && setup_cool_greeter; then
    log "fggreeter instalado."
  else
    if [[ "$use_fggreeter" -eq 1 ]]; then
      warning_log "fggreeter falló; usando noctalia.toml como respaldo."
    fi
    if ! printf '%s\n' "$(cmd_line /usr/bin/install -Dm644 "$greetd_config" /etc/greetd/config.toml)" | root_batch; then
      error_log "No se pudo instalar /etc/greetd/config.toml"
      return 1
    fi
  fi
  if systemctl is-active --quiet greetd.service 2>/dev/null; then
    log "greetd.service ya está activo; no se modifica su estado."
  elif ! systemctl is-enabled --quiet greetd.service 2>/dev/null; then
    if ! printf '%s\n' "$(cmd_line /usr/bin/systemctl enable greetd.service)" | root_batch; then
      error_log "No se pudo habilitar greetd.service"
      return 1
    fi
  fi
}

# ---------------------------------------------------------------------------
# Extras: GRUB
# ---------------------------------------------------------------------------
setup_grub() {
  log "Instalando tema de GRUB (fuente ${GRUB_FONT_SIZE}pt)..."

  local grub_theme=""
  if [[ -d /boot/grub ]]; then
    grub_theme="/boot/grub/themes/minimal/theme.txt"
  elif [[ -d /boot/grub2 ]]; then
    grub_theme="/boot/grub2/themes/minimal/theme.txt"
  else
    warning_log "No se encuentra /boot/grub. Se omite el tema de GRUB."
    return 0
  fi

  local stamp="$HOME/.cache/dotfiles-grub-theme.stamp"
  local installed=0
  if [[ -f "$grub_theme" ]] && grep -Eqs "^[[:space:]]*GRUB_THEME=\"$grub_theme\"" /etc/default/grub 2>/dev/null; then
    installed=1
  fi
  if [[ "$installed" == 1 ]]; then
    local stamp_size=""
    if [[ -f "$stamp" ]]; then stamp_size="$(cat "$stamp" 2>/dev/null || true)"; fi
    if [[ -z "$stamp_size" || "$stamp_size" == "$GRUB_FONT_SIZE" ]]; then
      if [[ ! -f "$stamp" && "$DRY_RUN" != "y" ]]; then
        mkdir -p "$(dirname "$stamp")"
        printf '%s\n' "$GRUB_FONT_SIZE" >"$stamp"
      fi
      log "El tema de GRUB ya está instalado."
      return 0
    fi
  fi

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Instalando minimal-grub-theme con fuente $GRUB_FONT_SIZE"
    return 0
  fi

  local dir
  dir=$(mktemp -d) || return 1
  if git clone https://github.com/Lummotm/minimal-grub-theme.git "$dir/grub"; then
    local plan
    plan="cd -- $(printf '%q' "$dir/grub")"$'\n'
    plan+="$(cmd_line /usr/bin/bash ./install.sh -font "$GRUB_FONT_SIZE")"$'\n'
    if printf '%s' "$plan" | root_batch; then
      mkdir -p "$(dirname "$stamp")"
      printf '%s\n' "$GRUB_FONT_SIZE" >"$stamp"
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

Estado declarativo
  --state-services           Aplica SYSTEM/USER_SERVICES_ON/OFF de modules/services.sh
  --state-ports              Aplica FIREWALL_ENABLED y OPEN_PORTS/CLOSED_PORTS (UFW)
  --state-network            Aplica DNS e IP_FORWARD de modules/network.sh
  --state-all                Aplica TODO el estado: paquetes, dotfiles, binarios,
                             recursos, sudoers, sistema, red, puertos y timers
  all | state                Atajo equivalente a --state-all
  --state-status             Muestra el estado de servicios, red, binarios, puertos y timers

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
  $0 --state-status
  $0 --state-services
  $0 all
  DRY_RUN=y $0 all
  $0 all --no-timer wallpaper-cycle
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
# Estado declarativo completo
# ---------------------------------------------------------------------------
state_apply_all() {
  log "Aplicando estado completo del sistema..."
  detect_machine_type
  detect_gpu

  # Paquetes y dotfiles/binarios de usuario
  packages_sync || {
    error_log "Falló la aplicación del estado de paquetes"
    return 1
  }
  setup_apply || return 1
  setup_resources
  binaries_apply_state

  # Configuración del sistema
  setup_sysctl_gaming
  network_apply_state
  setup_sudoers
  setup_audio
  setup_mpd_service
  setup_keyd_service
  setup_printers
  setup_fish_shell
  setup_bluetooth_recover
  setup_crucial_disk_fstab
  setup_user_timers all
  setup_grub

  if [[ "$machine_type" == "laptop" ]]; then
    setup_autocpufreq
    setup_time_sync
    setup_hotspot_network
    setup_toggle_gpu
  fi

  # Estado de servicios y puertos al final, cuando ya existen binarios/unidades
  services_apply_state
  ports_apply_state
  log "Estado completo aplicado."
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
  all | state)
    ACTIONS+=("--state-all")
    ;;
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
    --timers | --grub | --dns | --full | --services-desktop | --services-laptop | --greeter | --keyd | \
    --state-services | --state-ports | --state-network | --state-all | --state-status)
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

# --state-all ya aplica los timers; evita repetir --timers si se combinaron.
if [[ " ${ACTIONS[*]} " == *" --state-all "* ]]; then
  _actions_without_timers=()
  for action in "${ACTIONS[@]}"; do
    [[ "$action" == "--timers" ]] && continue
    _actions_without_timers+=("$action")
  done
  ACTIONS=("${_actions_without_timers[@]}")
  unset _actions_without_timers
fi

# Segunda pasada: ejecutar en el orden en que se escribieron
for action in "${ACTIONS[@]}"; do
  case "$action" in
  --login)
    start_sudo_keepalive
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
    start_sudo_keepalive
    ask_machine_type
    setup_sudoers
    ;;
  --hotspot)
    start_sudo_keepalive
    setup_hotspot_network
    ;;
  --printers)
    start_sudo_keepalive
    setup_printers
    ;;
  --grub)
    start_sudo_keepalive
    setup_grub
    ;;
  --timers)
    setup_user_timers
    ;;
  --dns)
    start_sudo_keepalive
    setup_custom_dns
    ;;
  --state-services)
    start_sudo_keepalive
    services_apply_state
    ;;
  --state-ports)
    start_sudo_keepalive
    ports_apply_state
    ;;
  --state-network)
    start_sudo_keepalive
    network_apply_state
    ;;
  --state-all)
    start_sudo_keepalive
    state_apply_all
    ;;
  --state-status)
    services_print_status || true
    network_print_status || true
    binaries_print_status || true
    ports_print_status || true
    "$SCRIPT_DIR/modules/timer.sh" status || true
    ;;
  --full)
    full_install
    ;;
  --services-desktop)
    start_sudo_keepalive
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
    start_sudo_keepalive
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
    start_sudo_keepalive
    setup_cool_greeter
    ;;
  --keyd)
    start_sudo_keepalive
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
