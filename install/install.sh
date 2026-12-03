#!/usr/bin/env bash
set -e

IS_PERSONAL=""
DRY_RUN=""
PS3="Introduce el número de tu elección: "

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

trap 'rm -rf /tmp/yay_install 2>/dev/null || true' EXIT

service_install() {
  local service="$1"
  local flag="$2"
  local cmd="sudo systemctl"
  [[ "$flag" == "--user" ]] && cmd="systemctl --user"

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: $cmd enable --now $service"
    return 0
  fi

  $cmd enable --now "$service" 2>/dev/null || warning_log "No se pudo habilitar $service"
}

ask_machine_type() {
  [[ -n "$machine_type" ]] && return
  echo -e "\n¿Qué tipo de máquina es esta?"
  select machine_type in "laptop" "desktop" "salir"; do
    case $machine_type in
    laptop | desktop) break ;;
    salir) exit 0 ;;
    *) echo "Opción inválida. Inténtalo de nuevo." ;;
    esac
  done
}

ask_de_profile() {
  [[ -n "$de_profile" ]] && return
  echo -e "\n¿Qué Entorno de Escritorio quieres instalar?"
  select de_profile in "niri" "hyprland" "salir"; do
    case $de_profile in
    niri | hyprland) break ;;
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

ask_autoyes() {
  [[ -n "$autoyes" ]] && return
  read -p "¿Autoconfirmar todas las instalaciones y reiniciar al terminar? (y/N): " -n 1 -r autoyes
  echo
}

ask_autologin() {
  [[ -n "$use_autologin" ]] && return
  read -p "¿Deseas habilitar el autologin con Greetd? (y/N): " -n 1 -r use_autologin
  echo
}

ask_personal_modules() {
  [[ -n "$IS_PERSONAL" ]] && return
  read -p "¿Instalar módulos personales (disco Crucial X9, hotspot, GPU toggle)? (y/N): " -n 1 -r IS_PERSONAL
  echo
}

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
  local available=$(df / | awk 'NR==2{print $4}')
  [ "$available" -lt 10000000 ] && warning_log "Poco espacio en disco (< 10GB)"
}

update_system_and_yay() {
  log "Actualizando sistema e instalando yay..."

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Actualizando mirrorlist con reflector"
    log "DRY RUN: Instalando base-devel y git"
    log "DRY RUN: Instalando yay desde AUR"
    return 0
  fi

  sudo reflector --latest 10 --sort rate --protocol https --country Spain,France,Germany --save /etc/pacman.d/mirrorlist || true
  sudo pacman -Syu --noconfirm --needed base-devel git

  if ! command -v yay &>/dev/null; then
    git clone https://aur.archlinux.org/yay.git /tmp/yay_install
    (cd /tmp/yay_install && makepkg -si --noconfirm)
  fi
}

install_all_packages() {
  local PKG_CORE=(
    git stow unzip unrar 7zip ncdu fish tmux
    base-devel pipewire pipewire-alsa pipewire-pulse libpulse
    starship reflector inotify-tools
    zip expect bc libgit2 libmpdclient alsa-utils fd
    # Ntfs deppendencies
    ntfs-3g ntfsprogs curl
    npm

    # For backups
    restic
  )
  local PKG_USER_APPS=(
    kitty neovim yazi btop eza fzf zoxide lazygit wikiman man-db man-pages arch-wiki-docs
    vlc vlc-plugin-ffmpeg
    mpd mpc rmpc mpd-mpris
    zen-browser-bin yt-dlp
    keepassxc obsidian-bin anki
    discord steam proton-ge-custom-bin protonplus heroic-games-launcher-bin atlauncher-bin
    gamemode gamescope lib32-gamemode
    calibre-bin
    udisks2 proton-vpn-gtk-app gimp qpdf transmission-qt
    perl-image-exiftool imagemagick
    # Thumnails on nautilus
    xapp-mp3-thumbnailer nautilus
  )
  local PKG_NVIM_DEPS=(
    tree-sitter tree-sitter-c tree-sitter-cli tree-sitter-lua
    tree-sitter-markdown tree-sitter-query tree-sitter-vim tree-sitter-vimdoc
    python python-pip python-pillow gcc clang make cmake typst nodejs
  )
  local PKG_DE_GENERAL=(
    libxkbcommon-x11 libdecor waybar awww cliphist keyd
    pywal nwg-look aurutils polkit-gnome tumbler gvfs-mtp hyprlock
    qview   # Image view with no bullshit, actually usefull
    foliate # Epub reader, beter that sioyek
    evince  # Document viewer, that renders better than sioyek
    # sioyek generally errors for me on big documents
    dunst gtk2 betterbird-bin wl-clipboard libnotify bluez-utils
    qrencode nm-connection-editor xorg-xrandr ddcutil
    # install launchers
    # rofi rofi-calc tofi
    noctalia
    # for the color picker
    yad
  )
  local PKG_LAPTOP=(brightnessctl auto-cpufreq)
  local PKG_NIRI=(niri xwayland-satellite xdg-desktop-portal-gnome)
  local PKG_HYPRLAND=(
    hyprland hyprcursor hyprgraphics hyprland-qt-support
    hyprlang hyprshot hyprsunset hyprwayland-scanner xdg-desktop-portal-hyprland
    hyprutils
  )
  local PKG_PRINTERS=(
    cups cups-pdf system-config-printer cups-pk-helper
    ghostscript gsfonts # Recomendado para que procese bien los PDFs al imprimir
  )
  local PKG_GPU=()

  if [[ "$gpu_type" == *"amd"* ]]; then
    PKG_GPU+=(amd-ucode mesa lib32-mesa vulkan-radeon lib32-vulkan-radeon xf86-video-amdgpu linux-firmware-amdgpu)
  fi
  if [[ "$gpu_type" == *"intel"* ]]; then
    PKG_GPU+=(intel-ucode mesa lib32-mesa vulkan-intel lib32-vulkan-intel)
  fi
  if [[ "$gpu_type" == *"nvidia"* ]]; then
    # Using propietary drivers
    PKG_GPU+=(nvidia-580xx-dkms nvidia-580xx-settings nvidia-580xx-utils lib32-nvidia-580xx-utils egl-wayland)
  fi

  local ALL_PACKAGES=("${PKG_CORE[@]}" "${PKG_USER_APPS[@]}" "${PKG_NVIM_DEPS[@]}" "${PKG_DE_GENERAL[@]}" "${PKG_GPU[@]}" "${PKG_PRINTERS[@]}")

  if [[ "$machine_type" == "laptop" ]]; then ALL_PACKAGES+=("${PKG_LAPTOP[@]}"); fi
  if [[ "$de_profile" == "niri" ]]; then ALL_PACKAGES+=("${PKG_NIRI[@]}"); fi
  if [[ "$de_profile" == "hyprland" ]]; then ALL_PACKAGES+=("${PKG_HYPRLAND[@]}"); fi

  mapfile -t packages < <(printf '%s\n' "${ALL_PACKAGES[@]}" | sort -u)

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Se instalarían ${#packages[@]} paquetes:"
    printf '%s\n' "${packages[@]}" | while read pkg; do
      log "  - $pkg"
    done
    return 0
  fi

  log "Validando disponibilidad de paquetes en los repositorios y AUR..."
  local valid_packages=()
  local missing_packages=()

  for pkg in "${packages[@]}"; do
    # Comprobamos silenciosamente si el paquete existe
    if yay -Si "$pkg" &>/dev/null; then
      valid_packages+=("$pkg")
    else
      missing_packages+=("$pkg")
      warning_log "No se encontró el paquete '$pkg'. Se omitirá de la instalación."
    fi
  done

  # Si hay paquetes perdidos, dejamos un bloque claro en el log para que los busques después
  if [[ ${#missing_packages[@]} -gt 0 ]]; then
    log "---------------------------------------------------"
    log "RESUMEN DE PAQUETES NO ENCONTRADOS (Revisión manual):"
    for missing in "${missing_packages[@]}"; do
      log " - $missing"
    done
    log "---------------------------------------------------"
  fi

  log "Instalando paquetes validados. Primero mediante pacman para mayor velocidad..."
  sudo pacman -S --needed --noconfirm "${valid_packages[@]}" 2>/dev/null || true

  log "Asegurando paquetes restantes y de AUR con yay..."
  set +e
  yay -S --needed --noconfirm "${valid_packages[@]}"
  set -e
}

setup_dotfiles() {
  log "Clonando y aplicando dotfiles..."
  local REPO_DIR="$HOME/dotfiles"

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Clonando dotfiles desde github.com/Lummotm/dotfiles"
    log "DRY RUN: Aplicando dotfiles para $machine_type"
    return 0
  fi

  [ ! -d "$REPO_DIR" ] && git clone "https://github.com/Lummotm/dotfiles" "$REPO_DIR"

  cd "$REPO_DIR"
  log "Ajustando variables de usuario en archivos de configuración..."
  find . -type f -not -path "*/\.git/*" -not -name "*.7z" -not -name "*.zip" -not -name "*.png" -not -name "*.jpg" -exec sed -i "s/davidn/$USER/g" {} + 2>/dev/null || true

  local APPLY_SCRIPT="$REPO_DIR/install/apply.sh"
  if [ -f "$APPLY_SCRIPT" ]; then
    chmod +x "$APPLY_SCRIPT"
    "$APPLY_SCRIPT" "$machine_type"
  else
    error_log "Script de aplicación no encontrado en $APPLY_SCRIPT"
  fi
}

setup_audio() {
  log "Aplicando exclusión a discord en audio."

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Copiando 10-adjustQuirkRules.conf a /etc/pipewire/pipewire-pulse.d/"
    log "DRY RUN: Reiniciando pipewire, pipewire-pulse y wireplumber"
    return 0
  fi

  local TARGET_DIR="/etc/pipewire/pipewire-pulse.d"
  sudo mkdir -p "$TARGET_DIR"
  if sudo cp $HOME/dotfiles/extra/10-adjustQuirkRules.conf \
    "$TARGET_DIR"/10-adjustQuirkRules.conf; then
    systemctl --user restart pipewire pipewire-pulse wireplumber || warning_log
  else
    error_log "No se pudo configurar la exclusión de audio para Discord"
  fi
}

setup_mpd_service() {
  log "Configurando MPD..."

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Creando directorios ~/.config/mpd/playlists y ~/.local/state/mpd"
    log "DRY RUN: Habilitando servicio mpd (user)"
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
    log "DRY RUN: Copiando configuración de keyd a /etc/keyd/default.conf"
    log "DRY RUN: Habilitando servicio keyd"
    return 0
  fi

  local src="$HOME/dotfiles/extra/keyd/default.conf"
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

  local current=$(getent passwd "$USER" | cut -d: -f7)
  if [ "$current" != "/usr/bin/fish" ]; then
    sudo chsh -s /usr/bin/fish "$USER" || error_log "No se pudo cambiar la shell a Fish"
  fi
}

setup_cool_greeter() {
  log "Instalando fggreeter."
  git clone https://github.com/Lummotm/fggreeter
  cd fggreeter
  sudo cp $HOME/dotfiles/extra/bin/start-niri /usr/local/bin/start-niri
  ./install.sh --session /usr/local/bin/start-niri --user "$USER"
}

setup_login_greeter() {
  log "Configurando el gestor de sesión..."

  local wm_name="$de_profile"
  local greetd_base="$HOME/dotfiles/extra/greetd"
  local greetd_config
  local use_fggreeter=0

  if [[ "$machine_type" == "laptop" ]]; then
    use_fggreeter=1
    greetd_config="$greetd_base/noctalia.toml" # fallback si fggreeter falla
  elif [[ "$use_autologin" =~ ^[Yy]$ ]]; then
    greetd_config="$greetd_base/${wm_name}.toml"
  else
    greetd_config="$greetd_base/noctalia.toml"
  fi

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Deshabilitando servicios de login antiguos"
    log "DRY RUN: Instalando wayland-launcher"
    log "DRY RUN: Copiando sesiones .desktop"
    if [[ "$use_fggreeter" -eq 1 ]]; then
      setup_cool_greeter
    else
      log "DRY RUN: Configurando Greetd con $greetd_config"
    fi
    return 0
  fi

  if [[ ! -f "$greetd_config" ]]; then
    error_log "No se encontró la configuración en $greetd_config"
    return 1
  fi

  sudo systemctl disable ly.service ly@tty2.service sddm getty@tty2.service 2>/dev/null || true
  sudo rm -f /etc/systemd/system/getty@tty1.service.d/autologin.conf 2>/dev/null
  sudo systemctl daemon-reload

  if [ -f "$HOME/dotfiles/extra/bin/wayland-launcher" ]; then
    sudo cp "$HOME/dotfiles/extra/bin/wayland-launcher" /usr/local/bin/wayland-launcher
    sudo chmod 755 /usr/local/bin/wayland-launcher
  else
    warning_log "No se encontró wayland-launcher en extra/bin/"
  fi

  sudo mkdir -p /usr/share/wayland-sessions/
  sudo cp "$HOME"/dotfiles/extra/wayland-sessions/*.desktop /usr/share/wayland-sessions/ 2>/dev/null || true

  local pkgs=(greetd python)
  [[ "$use_autologin" =~ ^[Yy]$ ]] && pkgs+=(hyprlock)
  sudo pacman -S --needed --noconfirm "${pkgs[@]}"

  pacman -Qi ly &>/dev/null && sudo pacman -Rns --noconfirm ly

  sudo mkdir -p /etc/greetd
  if [[ "$use_fggreeter" -eq 1 ]]; then
    if setup_cool_greeter; then
      log "fggreeter instalado; greetd configurado por su install.sh."
    else
      warning_log "fggreeter falló; usando $(basename "$greetd_config") como respaldo."
      sudo cp "$greetd_config" /etc/greetd/config.toml
    fi
  else
    log "Habilitando Greetd con $(basename "$greetd_config")..."
    sudo cp "$greetd_config" /etc/greetd/config.toml
  fi
  sudo systemctl enable greetd.service
}

setup_autocpufreq() {
  log "Instalando autocpufreq..."

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Deshabilitando cpupower y thermald"
    log "DRY RUN: Instalando servicio auto-cpufreq"
    return 0
  fi

  sudo systemctl disable --now cpupower.service thermald.service 2>/dev/null || true
  sudo auto-cpufreq --install || warning_log "No se pudo instalar auto-cpufreq"
  sudo systemctl enable --now auto-cpufreq
}

setup_sudoers() {
  log "Configurando reglas sudoers..."

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Copiando custom-rules a /etc/sudoers.d/"
    [[ "$machine_type" == "laptop" ]] && log "DRY RUN: Copiando laptop-rules a /etc/sudoers.d/"
    return 0
  fi

  if [ -f "$HOME/dotfiles/extra/sudoers/custom-rules" ]; then
    if sudo visudo -cf "$HOME/dotfiles/extra/sudoers/custom-rules" &>/dev/null; then
      sudo cp "$HOME/dotfiles/extra/sudoers/custom-rules" /etc/sudoers.d/custom-rules
      sudo chmod 440 /etc/sudoers.d/custom-rules
    else
      error_log "Fallos de sintaxis en custom-rules"
    fi
  fi

  if [[ "$machine_type" == "laptop" && -f "$HOME/dotfiles/extra/sudoers/laptop-rules" ]]; then
    if sudo visudo -cf "$HOME/dotfiles/extra/sudoers/laptop-rules" &>/dev/null; then
      sudo cp "$HOME/dotfiles/extra/sudoers/laptop-rules" /etc/sudoers.d/laptop-rules
      sudo chmod 440 /etc/sudoers.d/laptop-rules
    else
      error_log "Fallos de sintaxis en laptop-rules"
    fi
  fi
}

setup_crucial_disk_fstab() {
  log "Configurando Crucial X9 en fstab con candados de seguridad..."

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Detectando particiones del Crucial X9"
    log "DRY RUN: Configurando montaje en /home/$USER/mnt/"
    return 0
  fi

  local LABEL_NTFS="CrucialX9"
  local LABEL_EXT4="CrucialX9_ext4"

  # Resolver UUIDs dinámicamente por label (no hardcodeados)
  local UUID_NTFS UUID_EXT4
  UUID_NTFS=$(sudo blkid -o value -s UUID "$(sudo blkid -L "$LABEL_NTFS" 2>/dev/null)" 2>/dev/null || true)
  UUID_EXT4=$(sudo blkid -o value -s UUID "$(sudo blkid -L "$LABEL_EXT4" 2>/dev/null)" 2>/dev/null || true)

  if [[ -z "$UUID_NTFS" && -z "$UUID_EXT4" ]]; then
    warning_log "Disco Crucial X9 no detectado (ninguna partición encontrada). Saltando configuración de fstab."
    return
  fi
  if [[ -z "$UUID_NTFS" ]]; then
    warning_log "Partición NTFS del Crucial X9 (label: $LABEL_NTFS) no detectada. Se omitirá."
  fi
  if [[ -z "$UUID_EXT4" ]]; then
    warning_log "Partición ext4 del Crucial X9 (label: $LABEL_EXT4) no detectada. Se omitirá."
  fi

  local MOUNT_NTFS="/home/$USER/mnt/Crucial_X9"
  local MOUNT_EXT4="/home/$USER/mnt/Crucial_X9_ext4"

  # Verificamos si ambas particiones ya están en fstab
  if grep -q "$UUID_NTFS" /etc/fstab && grep -q "$UUID_EXT4" /etc/fstab; then
    log "Las particiones del Crucial X9 ya existen en fstab. Verificando candados..."
    [ -d "$MOUNT_NTFS" ] && sudo chattr +i "$MOUNT_NTFS" 2>/dev/null
    [ -d "$MOUNT_EXT4" ] && sudo chattr +i "$MOUNT_EXT4" 2>/dev/null
    return
  fi

  log "Añadiendo Crucial X9 a fstab..."

  # Preparación del directorio base
  mkdir -p "/home/$USER/mnt"
  sudo chown -R "$USER:$USER" "/home/$USER/mnt"

  # Partición NTFS
  if [[ -n "$UUID_NTFS" ]] && ! grep -q "$UUID_NTFS" /etc/fstab; then
    [ -d "$MOUNT_NTFS" ] && sudo chattr -i "$MOUNT_NTFS" 2>/dev/null
    mkdir -p "$MOUNT_NTFS"
    sudo chown "$USER:$USER" "$MOUNT_NTFS"
    sudo chattr +i "$MOUNT_NTFS"

    echo -e "\n# Crucial X9 (Steam & Backups - NTFS)\nUUID=$UUID_NTFS $MOUNT_NTFS ntfs3 user,noauto,uid=1000,gid=1000,exec,rw,nofail,prealloc,discard,windows_names,noatime 0 0" | sudo tee -a /etc/fstab >/dev/null
  fi

  # Partición ext4
  if [[ -n "$UUID_EXT4" ]] && ! grep -q "$UUID_EXT4" /etc/fstab; then
    [ -d "$MOUNT_EXT4" ] && sudo chattr -i "$MOUNT_EXT4" 2>/dev/null
    mkdir -p "$MOUNT_EXT4"
    sudo chown "$USER:$USER" "$MOUNT_EXT4"
    sudo chattr +i "$MOUNT_EXT4"

    echo -e "# Crucial X9 (Proton compatdata - ext4)\nUUID=$UUID_EXT4 $MOUNT_EXT4 ext4 user,noauto,rw,exec,nofail 0 2" | sudo tee -a /etc/fstab >/dev/null
  fi

  sudo systemctl daemon-reload
  log "fstab actualizado para el Crucial X9. Candados de seguridad aplicados."
}

setup_sysctl_gaming() {
  log "Optimizando sysctl para gaming (vm.max_map_count)..."

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Copiando 80-gamecompatibility.conf a /etc/sysctl.d/"
    return 0
  fi

  local src="$HOME/dotfiles/extra/80-gamecompatibility.conf"
  if [ -f "$src" ]; then
    if sudo cp "$src" /etc/sysctl.d/80-gamecompatibility.conf; then
      sudo sysctl --system >/dev/null
    else
      error_log "No se pudo copiar la configuración de sysctl"
    fi
  else
    warning_log "No se encontró 80-gamecompatibility.conf en extra/"
  fi
}

setup_toggle_gpu() {
  log "Configurando scripts de GPU (Solo Laptop)..."

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Copiando gpu-check y gpu-toggle a /usr/local/bin/"
    log "DRY RUN: Aplicando reglas sudoers para GPU"
    return 0
  fi

  # Copiamos solo los scripts individuales
  if sudo cp ~/dotfiles/extra/bin/gpu-check /usr/local/bin/gpu-check 2>/dev/null; then
    sudo cp ~/dotfiles/extra/bin/gpu-toggle /usr/local/bin/gpu-toggle 2>/dev/null
    sudo cp ~/dotfiles/extra/bin/gpu-wrapper /usr/local/bin/gpu-wrapper 2>/dev/null
    sudo chmod 755 /usr/local/bin/gpu-check /usr/local/bin/gpu-toggle /usr/local/bin/gpu-wrapper 2>/dev/null
  else
    warning_log "No se encontraron los scripts de GPU para copiar"
  fi

  # Aplicamos reglas de Sudoers exclusivas de la GPU
  if [ -f "$HOME/dotfiles/extra/sudoers/gpu-rules" ]; then
    if sudo visudo -cf "$HOME/dotfiles/extra/sudoers/gpu-rules" &>/dev/null; then
      sudo cp "$HOME/dotfiles/extra/sudoers/gpu-rules" /etc/sudoers.d/gpu-rules
      sudo chmod 440 /etc/sudoers.d/gpu-rules
    else
      error_log "Fallos de sintaxis en gpu-rules"
    fi
  fi
}

setup_hotspot_network() {
  log "Configurando Hotspot..."

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Detectando interfaz wifi"
    log "DRY RUN: Configurando IP forwarding y reglas UFW"
    log "DRY RUN: Creando conexión Hotspot en NetworkManager"
    return 0
  fi

  local wifi
  wifi=$(nmcli -t -f DEVICE,TYPE device status | awk -F: '$2=="wifi"{print $1; exit}')

  if [[ -z "$wifi" ]]; then
    warning_log "No se encontró interfaz wifi para configurar el hotspot"
    return 1
  fi

  # IP forwarding persistente
  echo "net.ipv4.ip_forward=1" | sudo tee /etc/sysctl.d/99-hotspot.conf >/dev/null
  sudo sysctl --system >/dev/null

  # UFW: reglas por wifi, independientes del nombre del ethernet
  if command -v ufw &>/dev/null; then
    sudo ufw route allow in on "$wifi"
    sudo ufw route allow out on "$wifi"
    sudo ufw allow in on "$wifi" to any port 67 proto udp
    sudo ufw allow in on "$wifi" to any port 53 proto udp
    sudo ufw allow in on "$wifi" to any port 53 proto tcp
    sudo ufw --force enable
  fi

  # Conexión Hotspot (se recrea para que quede siempre con la config actual)
  nmcli con delete "Hotspot" 2>/dev/null || true
  nmcli con add type wifi ifname "$wifi" con-name "Hotspot" autoconnect no \
    ssid "Hotspot" \
    802-11-wireless.mode ap \
    802-11-wireless-security.key-mgmt wpa-psk \
    802-11-wireless-security.psk "ThinkingRock123" \
    802-11-wireless-security.proto rsn \
    802-11-wireless-security.group ccmp \
    802-11-wireless-security.pairwise ccmp \
    802-11-wireless-security.pmf 0 \
    ipv4.method shared
}

setup_bgselector() {
  log "Instalando bgselector..."

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Clonando e instalando bgselector desde GitHub"
    return 0
  fi

  # Unique temp dir
  cd "$(mktemp -d)" || exit

  # Install
  git clone https://github.com/Lummotm/bgselector.git || error_log "No se pudo clonar bgselector"
  cd bgselector
  make install || error_log "No se pudo instalar bgselector"

  cd >/dev/null
}

setup_pacman() {
  log "Configurando pacman..."

  if [[ "$DRY_RUN" == "y" ]]; then
    log "DRY RUN: Verificando distribución y configurando /etc/pacman.conf"
    return 0
  fi

  # Comprobamos si la distro es CachyOS
  if grep -qi "cachyos" /etc/os-release 2>/dev/null || grep -qi "cachyos" /proc/version 2>/dev/null; then
    log "Sistema CachyOS detectado. Aplicando pacman.conf completo con repositorios CachyOS..."
    sudo cp "$HOME/dotfiles/extra/pacman-cachyos.conf" /etc/pacman.conf
  else
    warning_log "No estás en CachyOS. Evitando añadir repos de CachyOS por seguridad."
    log "Habilitando multilib y optimizaciones estándar en el pacman.conf actual..."

    sudo cp "$HOME/dotfiles/extra/pacman.conf" /etc/pacman.conf
  fi

  # Refrescar bases de datos tras el cambio
  sudo pacman -Sy
}

setup_grub() {
  git clone https://github.com/Lummotm/minimal-grub-theme.git
  cd minimal-grub-theme
  chmod +x install.sh uninstall.sh
  sudo ./install.sh -font 24
}

update_repo_tracking() {
  STATE="$1"

  cd "$HOME/dotfiles/" || exit

  files=(
    "common/.config/rofi/colors.rasi"
    "common/.config/waybar/colors.css"
    "common/.config/nvim/lazy-lock.json"
    "common/.config/discord/settings.json"
    "common/.config/sioyek/prefs_user.config"
    "common/.config/niri/colors.kdl"
    "common/.config/btop/themes/noctalia.theme"
    "common/.config/gtk-3.0/noctalia.css"
    "common/.config/tmux/themes/noctalia.conf"
    "common/.config/yazi/flavors/noctalia.yazi/flavor.toml"
    "common/.config/yazi/flavors/noctalia.yazi/tmtheme.xml"
    "common/.config/kitty/themes/noctalia.conf"
    "common/.config/niri/noctalia.kdl"
    "common/.config/nvim/lua/matugen.lua"
  )

  case "$STATE" in
  "--track")
    for file in "${files[@]}"; do
      git update-index --no-skip-worktree "$file" 2>/dev/null
      git update-index --no-assume-unchanged "$file" 2>/dev/null
    done
    ;;
  "--untrack")
    for file in "${files[@]}"; do
      git update-index --skip-worktree "$file" 2>/dev/null
      git update-index --assume-unchanged "$file" 2>/dev/null
    done
    ;;
  *)
    echo "Not a valid mode."
    echo "Use: --track, --untrack"
    ;;
  esac

  git config --global http.postBuffer 52428800
}

show_help() {
  cat <<EOF
Uso: $0 [opción]

Opciones modulares:
  --full              Ejecución completa (por defecto)
  --login             Configura solo el gestor de sesión (Ly/Greetd)
  --dotfiles          Solo clona y aplica dotfiles
  --gpu               Configura solo el toggle de GPU
  --bgselector        Instala bgselector
  --printers          Instala y configura CUPS y utilidades
  --sudoers           Aplica reglas personalizadas de sudoers
  --hotspot           Configura la red hotspot (solo laptop)
  --services-desktop  Configura servicios para desktop (sin instalación completa)
  --services-laptop   Configura servicios para laptop (sin instalación completa)
  --dns               Reglas de dns custom
  --update-tracking   Hace que el repo de dotfiles deje de trackear ciertos recursos específicos
  --help              Muestra este menú

Variables de entorno:
  IS_PERSONAL=y       Activa módulos personales sin preguntar
  DRY_RUN=y           Simula la ejecución sin hacer cambios reales

Ejemplos:
  $0 --full                          # Instalación completa interactiva
  $0 --services-desktop              # Solo servicios de desktop
  IS_PERSONAL=y $0 --services-desktop # Servicios desktop con módulos personales
  DRY_RUN=y $0 --services-laptop     # Simular servicios de laptop
  IS_PERSONAL=y DRY_RUN=y $0 --full  # Simular instalación completa con módulos personales
EOF
}

setup_custom_dns() {
  echo "Instalando reglas custom de dns."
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

full_install() {
  clear
  echo "Instalador Base del Sistema"
  echo "------------------------------"

  if [[ "$DRY_RUN" == "y" ]]; then
    log "MODO DRY RUN ACTIVADO - No se realizarán cambios reales"
  fi

  ask_machine_type
  ask_de_profile
  ask_gpu_type
  ask_autoyes

  check_basics
  setup_pacman
  update_system_and_yay
  install_all_packages
  setup_dotfiles
  setup_sysctl_gaming
  setup_custom_dns

  setup_sudoers
  setup_audio
  setup_mpd_service
  setup_keyd_service
  setup_bgselector
  setup_printers
  setup_fish_shell
  service_install bluetooth

  if [[ "$machine_type" == "laptop" ]]; then
    setup_autocpufreq
  fi

  ask_personal_modules
  if [[ "$IS_PERSONAL" =~ ^[Yy]$ ]]; then
    log "Módulos personales activados por el usuario..."
    setup_crucial_disk_fstab
    if [[ "$machine_type" == "laptop" ]]; then
      setup_hotspot_network
      setup_toggle_gpu
    fi
  fi

  setup_login_greeter

  log "¡Instalación completada!"
  if [[ "$autoyes" =~ ^[Yy]$ ]]; then
    reboot
  else
    if [[ "$DRY_RUN" == "y" ]]; then
      log "DRY RUN: No se reiniciará el sistema"
      exit 0
    fi
    read -p "¿Reiniciar ahora? (y/N): " -n 1 -r
    [[ $REPLY =~ ^[Yy]$ ]] && reboot
  fi
}

[[ $# -eq 0 ]] && set -- --full

while [[ $# -gt 0 ]]; do
  case "$1" in
  --login)
    ask_machine_type
    ask_de_profile
    ask_autologin
    setup_login_greeter
    shift
    ;;

  --audio)
    setup_audio
    shift
    ;;

  --dotfiles)
    ask_machine_type
    setup_dotfiles
    shift
    ;;

  --gpu)
    setup_toggle_gpu
    shift
    ;;

  --sudoers)
    ask_machine_type
    setup_sudoers
    shift
    ;;

  --bgselector)
    setup_bgselector
    shift
    ;;

  --hotspot)
    setup_hotspot_network
    shift
    ;;

  --printers)
    setup_printers
    shift
    ;;

  --dns)
    setup_custom_dns
    shift
    ;;

  --full)
    full_install
    shift
    ;;

  --services-desktop)
    machine_type="desktop"
    setup_audio
    setup_mpd_service
    setup_keyd_service
    setup_sysctl_gaming
    setup_fish_shell
    service_install bluetooth

    if [[ "$IS_PERSONAL" =~ ^[Yy]$ ]]; then
      setup_crucial_disk_fstab
    fi
    shift
    ;;

  --services-laptop)
    machine_type="laptop"
    setup_audio
    setup_mpd_service
    setup_keyd_service
    setup_sysctl_gaming
    setup_fish_shell
    service_install bluetooth
    setup_autocpufreq

    if [[ "$IS_PERSONAL" =~ ^[Yy]$ ]]; then
      setup_crucial_disk_fstab
      setup_hotspot_network
      setup_toggle_gpu
    fi
    shift
    ;;

  --update-tracking)
    shift
    case "$1" in
    --track | --untrack)
      mode="$1"
      shift
      ;;
    *)
      echo "Error: --update-tracking requiere --track o --untrack" >&2
      exit 1
      ;;
    esac
    update_repo_tracking "$mode"
    ;;

  --help)
    show_help
    exit 0
    ;;

  *)
    echo "Opción desconocida: $1" >&2
    show_help
    exit 1
    ;;
  esac
done
