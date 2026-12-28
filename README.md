# Lummotm's Dotfiles

Mis dotfiles personales para Arch Linux (CachyOS) en Wayland. La sesión principal usa **niri** con **Noctalia** como interfaz (barra, notificaciones, paneles, selector de fondos), fish como shell, Neovim como editor, kitty y tmux, y mpd/rmpc para música.

El repositorio cubre tanto el portátil (ASUS Vivobook, gráfica híbrida AMD + NVIDIA, ahorro de batería) como perfiles de escritorio, y mantiene varios perfiles visuales intercambiables.

## Instalación rápida

```bash
git clone https://github.com/Lummotm/dotfiles.git ~/dotfiles
~/dotfiles/install/install.sh --full
```

El instalador es interactivo y detecta el tipo de máquina y la GPU. Sin argumentos equivale a `--full`; las opciones se ejecutan en el orden en que se pasan. Se puede simular con `DRY_RUN=y` y evitar preguntas con `AUTOYES=y`. Toda la lista de opciones y variables está en `install.sh --help`.

### Módulos habituales

```bash
~/dotfiles/install/install.sh --apply                  # enlaza system con stow y aplica tema
~/dotfiles/install/install.sh --theme blur-rounded     # tema para --apply (por defecto: blur-rounded)
~/dotfiles/install/install.sh --dotfiles               # clona el repo y configura git
~/dotfiles/install/install.sh --resources              # extrae fuentes, iconos, temas y wallpapers
~/dotfiles/install/install.sh --timers                 # timers por defecto: backup sí, fondos no
~/dotfiles/install/install.sh --timer wallpaper-cycle  # activa solo el timer de fondos
~/dotfiles/install/install.sh --no-timer restic-auto   # desactiva solo el timer de backup
~/dotfiles/install/install.sh --packages               # instala paquetes de install/packages.txt
~/dotfiles/install/install.sh --pkg-add --section=misc <paquete>
~/dotfiles/install/install.sh --pkg-del <paquete>
~/dotfiles/install/install.sh --login                  # greetd (--greetd noctalia|fgreeter)
~/dotfiles/install/install.sh --bluetooth              # servicio y reset del controlador tras arrancar
~/dotfiles/install/install.sh --gpu                    # supergfxctl para portátil híbrido
~/dotfiles/install/install.sh --update-tracking --track|--untrack
```

`--bluetooth` habilita el servicio y configura la recuperación del controlador
tras cada arranque. El adaptador se reinicia una vez (`off → on → off`) para
limpiar estados defectuosos al cambiar de Windows a Linux, y queda apagado al
terminar el arranque para que los cascos no se conecten automáticamente. Se
puede encender manualmente con:

```bash
bluetoothctl power on
```

La sesión usa el agente Polkit integrado de Noctalia; no se instala ni se arranca `polkit-gnome`.

## Estructura del repositorio

El repositorio está pensado para GNU stow, con un único paquete (`system/`) que replica `$HOME`:

* `system/`: el paquete stow (`system/bin` → `~/bin`, `system/.config` → `~/.config`, `system/.local` → `~/.local`, `system/.sage` → `~/.sage`).
  * `system/bin/{apps,pickers,sys,ui,utils}/`: scripts personales, expuestos en `~/bin/...`.
  * `system/bin/lib/compositor.sh`: adaptador común para detectar el compositor y operar sobre monitores/configuración.
  * `system/.config/`: configuración de las aplicaciones (niri, Noctalia, fish, Neovim, tmux, mpd, kitty, etc.) y unidades systemd de usuario.
  * `system/.local/state/noctalia/`: estado y ajustes de Noctalia.
* `themes/`: estilos de ventana por tema y por compositor (`.config/<compositor>/...`); ahora mismo solo Niri está activo. Los aplica `~/bin/ui/theme-selector.sh`.
* `install/`: `install.sh` (instalación completa y módulos sueltos) y `packages.txt`.
* `extra/`: archivos del sistema que requieren root o no deben enlazarse con stow (`greetd`, `keyd`, `sudoers`, `systemd`, `pacman`, `mimeapps.list`, `bashrc`) y `resources.7z` con fuentes, iconos, temas y fondos. Se copian o extraen con el instalador (`--resources`, `--login`, `--sudoers`, etc.).
* `archive/`: configuraciones antiguas (Rofi/Waybar/Hyprland, scripts y temas retirados) que se conservan como referencia; no son configuraciones activas.

`install.sh --apply` crea previamente las carpetas reales necesarias para que stow enlace archivos individuales en lugar de plegar directorios completos, y marca con `skip-worktree` los archivos personales/generados por temas para no commitear cambios locales accidentales.

## Temas

Los perfiles visuales se aplican con:

```bash
~/bin/ui/theme-selector.sh --theme <tema>
~/bin/ui/theme-selector.sh --current
~/bin/ui/theme-selector.sh              # menú interactivo
```

Temas disponibles (nombrados por el estilo de ventana): `borderless-gaps`, `blur-rounded`, `blur-square`, `bordered-rounded`, `bordered-square`, `edge-to-edge`.

Cada tema puede aportar archivos para varios compositores bajo `.config/<compositor>/`; el selector los enlaza y recarga el compositor activo. Niri es el único compositor activo por ahora, pero el instalador (`--compositor`), los scripts (`~/bin/lib/compositor.sh`) y los temas están preparados para añadir otros compositores sin rehacer la lógica.

## Fondos de pantalla y timers

Los fondos se gestionan solo con Noctalia (`noctalia msg wallpaper-set`). El script `~/bin/ui/wallpaper.sh` permite:

```bash
~/bin/ui/wallpaper.sh random [--all|<directorio>]   # fondo aleatorio de favoritos, biblioteca o carpeta
~/bin/ui/wallpaper.sh add [ruta]                    # añade a favoritos (sin ruta, el actual)
~/bin/ui/wallpaper.sh rm [ruta]                     # quita de favoritos
~/bin/ui/wallpaper.sh ls                            # lista favoritos
~/bin/ui/wallpaper.sh clean                         # limpia rutas inexistentes
```

Los favoritos se guardan en `~/.cache/wallpaper-favoritos.txt` (respetando `XDG_CACHE_HOME`; se puede sobrescribir con `WALLPAPER_FAVORITES_FILE`). No hay que copiar ni enlazar favoritos dentro de `~/Pictures/Wallpapers`: Noctalia usa `flatten = true` y aparecerían duplicados.

Atajos en niri: `Super+Shift+A` abre el panel de fondos de Noctalia y `Super+Alt+W` aplica un favorito aleatorio.

Los timers de usuario viven en `system/.config/systemd/user/` y son opcionales. `install.sh --timers` (y `--full`/`--services-*`) aplica la selección por defecto: `restic-auto.timer` activo y `wallpaper-cycle.timer` inactivo.

* `restic-auto.timer`: cada 30 minutos lanza el backup con restic (activo por defecto).
* `wallpaper-cycle.timer`: cada 30 minutos aplica un fondo favorito aleatorio (inactivo por defecto).

Para activar o desactivar cada uno por separado:

```bash
~/dotfiles/install/install.sh --timer wallpaper-cycle   # activa ese timer
~/dotfiles/install/install.sh --no-timer restic-auto    # desactiva ese timer
```

También aceptan `all` (`--timer all`, `--no-timer all`) y se pueden combinar con `--timers`, `--full` o `--services-*` para partir de los valores por defecto y sobrescribir solo los indicados (por ejemplo, `--full --timer wallpaper-cycle`).

Ambos están ligados a `graphical-session.target` (`PartOf`/`After`/`WantedBy`) y se ejecutan solo con sesión gráfica activa.

## Notas

Estos dotfiles son totalmente personales y muchos de los scripts de `system/bin` son demasiado específicos para ser útiles fuera de mi equipo.

Si te gusta la base, la estructura modular permite hacer un fork, eliminar lo que no necesites y ajustar los archivos a tu gusto antes de lanzar el instalador.

Documentación adicional de la máquina en `~/Documents/opencode/` (índice en `README.md`; contexto de fondos y timers en `wallpaper-y-timers.md`). Si hay conflicto entre esa documentación y el repositorio, manda el repositorio.
