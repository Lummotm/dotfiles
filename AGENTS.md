# Dotfiles Agent Guide

## Repo Overview

Personal Arch Linux (CachyOS) dotfiles for Wayland, managed with GNU stow. The stow package is `system/`, which mirrors `$HOME`: `system/bin` → `~/bin`, `system/.config` → `~/.config`, `system/.local` → `~/.local`, `system/.sage` → `~/.sage`. Themes are visual overlays symlinked file-by-file by `theme-selector.sh`.

## Key Directories

- `system/` — Stow package for `$HOME` (configs, scripts, `.local`, `.sage`).
  - `system/bin/{apps,pickers,sys,ui,utils}/` — Personal scripts, exposed at `~/bin/...`.
  - `system/bin/lib/compositor.sh` — Shared compositor detection and actions (outputs, monitor power, reload).
  - `system/.config/` — App configs, including `systemd/user/` units.
  - `system/.local/state/noctalia/` — Noctalia state/settings.
- `themes/` — Window-style profiles, layered by compositor under `.config/<compositor>/`; currently only Niri is active. Applied by `system/bin/ui/theme-selector.sh`.
- `install/` — `install.sh` (full install and per-module actions) and `packages.txt`.
- `extra/` — Root/system files not stowed (greetd, keyd, sudoers, systemd, `resources.7z` with fonts/icons/themes/wallpapers).
- `archive/` — Old Rofi/Waybar/Hyprland configs kept for reference; not active configs.

## Critical Conventions

### Stow layout and real directories
- Only `system` is stowed: `stow --target="$HOME" --ignore='opencode\.desktop' -S system`.
- Directories in `STOW_REAL_DIRS` (in `install/install.sh`) must be real directories in `$HOME` so stow links individual files instead of folding the whole directory into the repo. Add new top-level config directories there when needed.
- `install/install.sh --apply` runs `ensure_real_dirs`, stows `system`, copies `extra/mimeapps.list` → `~/.config/mimeapps.list` and `extra/bashrc` → `~/.bashrc`, then applies the selected theme (default `blur-rounded`).

### Generated/personal files marked in git
`setup_apply` marks the files in `TRACKED_FILES` (`install/install.sh`) with `skip-worktree`/`assume-unchanged` via `update_repo_tracking --untrack`, so personal/theme-generated files are not committed accidentally. Do not include those local changes in commits; toggle with `--update-tracking track|untrack`.

### Username substitution
`install.sh` runs `find . ... -exec sed -i "s/davidn/$USER/g"` during deployment (skips archives/images). Avoid hardcoding `davidn` in new files; prefer `$HOME`, variables or placeholders.

### Resources archive
`extra/resources.7z` contains fonts, icons, themes and Wallpapers. `install.sh --resources` extracts them with `rsync -au` to `~/.local/share/fonts`, `~/.local/share/icons`, `~/.themes` and `~/Pictures/Wallpapers`. It does not sync local changes back into the archive.

### Wallpapers and user timers (specific gotcha)
- Wallpapers/favorites are managed by `system/bin/ui/wallpaper.sh`; favorites live in `~/.cache/wallpaper-favoritos.txt` (override `WALLPAPER_FAVORITES_FILE`).
- Never put favorite copies/symlinks inside `~/Pictures/Wallpapers`: Noctalia has `flatten = true` in `~/.local/state/noctalia/state.toml` and would duplicate entries.
- Wallpapers are applied only through Noctalia (`noctalia msg wallpaper-set`); do not reintroduce `awww`/`swww`.
- User timers live in `system/.config/systemd/user/` (`restic-auto.timer`, `wallpaper-cycle.timer`) and are tied to `graphical-session.target`. They are optional: defaults are `restic-auto.timer` on and `wallpaper-cycle.timer` off. `install.sh --timers` applies defaults; `--timer <name>` / `--no-timer <name>` toggle each one (accepts `all`, repeatable; combined with `--timers`/`--full`/`--services-*` they override the defaults).
- Background/rationale: `~/Documents/opencode/wallpaper-y-timers.md`.

## Common Workflows

### Apply dotfiles after editing
```bash
cd ~/dotfiles
stow --target="$HOME" --ignore='opencode\.desktop' -S system
# o completo (crea carpetas reales, tracking y tema):
./install/install.sh --apply --theme blur-rounded
```

### Switch visual theme
```bash
~/bin/ui/theme-selector.sh --theme <theme-name>
~/bin/ui/theme-selector.sh           # menú interactivo
```
Themes: `borderless-gaps`, `blur-rounded`, `blur-square`, `bordered-rounded`, `bordered-square`, `edge-to-edge`.

### Run install modules independently
```bash
cd ~/dotfiles/install
./install.sh --full          # instalación completa interactiva
./install.sh --dotfiles      # clona el repo y ajusta usuario
./install.sh --apply         # stow + tema
./install.sh --resources     # extrae resources.7z
./install.sh --login         # gestor de sesión (greetd)
./install.sh --sudoers       # reglas sudoers
./install.sh --gpu           # GPU toggle (laptop)
./install.sh --timers        # timers por defecto (backup on, fondos off)
./install.sh --timer wallpaper-cycle
./install.sh --no-timer restic-auto
./install.sh --help          # todas las opciones
```
`DRY_RUN=y` simula sin cambios; `AUTOYES=y` evita preguntas.

### User timers
```bash
systemctl --user daemon-reload
./install/install.sh --timers                 # backup on, fondos off
./install/install.sh --timer wallpaper-cycle  # activa solo fondos
./install/install.sh --no-timer restic-auto   # desactiva solo backup
systemctl --user list-timers --all
```

### Verification
- Shell edits: `bash -n <script>`
- Niri config: `niri validate`
- Units: `systemd-analyze --user verify ~/.config/systemd/user/<unit>`
- Do not commit unrelated local changes (e.g. `system/.local/state/noctalia/settings.toml`).

## System Info

- Distro: Arch Linux (CachyOS)
- WM: niri (only active compositor; logic is compositor-agnostic, see `SUPPORTED_COMPOSITORS` in `install/install.sh` and `system/bin/lib/compositor.sh`); legacy configs live in `archive/`
- Shell: fish with vi bindings
- Session/greeter: greetd (`noctalia` or `fgreeter`)
- GPU: amd + nvidia (desktop), intel + nvidia (laptop)
- Package manager: pacman + yay (AUR)
- Audio: pipewire + mpd (rmpc)
- UI: Noctalia (bar/notifications/panels/wallpaper/pickers); legacy Rofi/Waybar configs in `archive/`

## Contexto adicional

- Documentación general de la máquina: `~/Documents/opencode/` (algunos documentos son antiguos; si hay conflicto, manda el repo). Índice y estado: `~/Documents/opencode/README.md`.
- Fondos, favoritos y timers systemd de usuario: `~/Documents/opencode/wallpaper-y-timers.md` (leer antes de tocar `system/bin/ui/wallpaper.sh`, `system/.config/systemd/user/` o `setup_user_timers`).
