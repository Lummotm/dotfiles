-- Hyprland configuration.
-- This is intentionally native Lua: Hyprland 0.55+ loads this file directly.
-- Keep compositor-specific behavior here instead of scattering it through
-- shell wrappers and generated hyprlang files.

local home = os.getenv("HOME")
local terminal = "kitty"
local browser = "zen-browser"

hl.config({
    input = {
        kb_layout = "es,us",
        kb_options = "grp:alt_space_toggle",
        follow_mouse = 1,
        sensitivity = 0,
        touchpad = {
            disable_while_typing = true,
            natural_scroll = true,
            tap_to_click = true,
        },
    },
    general = {
        gaps_in = 5,
        gaps_out = 10,
        border_size = 2,
        ["col.active_border"] = "0xff89b4fa",
        ["col.inactive_border"] = "0x006c7086",
        resize_on_border = false,
        layout = "dwindle",
        allow_tearing = true,
    },
    decoration = {
        rounding = 0,
        active_opacity = 1,
        inactive_opacity = 1,
        fullscreen_opacity = 1,
        blur = {
            enabled = true,
            size = 3,
            passes = 3,
            new_optimizations = true,
            xray = true,
            ignore_opacity = true,
            popups = false,
        },
    },
    animations = {
        enabled = true,
        bezier = {
            "wind, 0.05, 0.9, 0.1, 1.05",
            "winIn, 0.1, 1.1, 0.1, 1.1",
            "winOut, 0.3, -0.3, 0, 1",
            "liner, 1, 1, 1, 1",
        },
        animation = {
            "windows, 1, 6, wind, slide",
            "windowsIn, 1, 6, winIn, popin",
            "windowsOut, 1, 5, winOut, slide",
            "windowsMove, 1, 5, wind, slide",
            "border, 1, 1, liner",
            "borderangle, 1, 30, liner, loop",
            "fade, 1, 10, default",
            "workspaces, 1, 5, wind",
        },
    },
    dwindle = {
        pseudotile = true,
        preserve_split = true,
        smart_split = false,
        smart_resizing = false,
        force_split = 2,
        split_width_multiplier = 1.0,
    },
    misc = {
        force_default_wallpaper = -1,
        disable_hyprland_logo = true,
        vfr = false,
    },
    cursor = {
        enable_hyprcursor = true,
        inactive_timeout = 2,
    },
    env = {
        "ELECTRON_OZONE_PLATFORM_HINT,auto",
        "QT_QPA_PLATFORM,wayland;xcb",
        "QT_QPA_PLATFORMTHEME,gtk3",
        "QT_WAYLAND_DISABLE_WINDOWDECORATION,1",
        "MOZ_ENABLE_WAYLAND,1",
        "_JAVA_AWT_WM_NONREPARENTING,1",
        "XDG_CURRENT_DESKTOP,Hyprland",
    },
})

-- The current Niri monitor mode is external-left.kdl. Keep the same layout.
local external_rotated = false
local function set_external_rotation(transform)
    hl.monitor({ output = "HDMI-A-1", mode = "1920x1080@144", position = "0x0", scale = 1, transform = transform })
    hl.monitor({ output = "DP-1", mode = "1920x1080@144", position = "0x0", scale = 1, transform = transform })
end

set_external_rotation(0)
hl.monitor({ output = "eDP-1", mode = "1920x1080@60", position = "1920x0", scale = 1 })
hl.monitor({ output = "", mode = "preferred", position = "auto", scale = 1 })

local function external_monitor_connected()
    for _, monitor in ipairs(hl.get_monitors()) do
        if monitor.name == "HDMI-A-1" or monitor.name == "DP-1" then
            return true
        end
    end
    return false
end

local function update_laptop_monitor()
    if external_monitor_connected() then
        hl.monitor({ output = "eDP-1", disabled = true })
    else
        hl.monitor({ output = "eDP-1", mode = "1920x1080@60", position = "0x0", scale = 1 })
    end
end

-- Keep the laptop display policy dynamic when HDMI/DP is hot-plugged.
hl.on("monitor.added", update_laptop_monitor)
hl.on("monitor.removed", update_laptop_monitor)
update_laptop_monitor()

local function cmd(command)
    return hl.dsp.exec_cmd(command)
end

local function bind(keys, command, description)
    local flags = description and { description = description } or nil
    hl.bind(keys, cmd(command), flags)
end

-- Startup replaces Niri's startup.kdl without modifying it.
hl.on("hyprland.start", function()
    -- Mirror niri/startup.kdl: keep each startup action independent.
    update_laptop_monitor()
    hl.exec_cmd("noctalia")
    hl.exec_cmd(home .. "/bin/sys/0-post-boot.sh")
end)

-- Applications and shell panels.
bind("SUPER + E", terminal .. " --title=yazi -e yazi", "File manager")
bind("SUPER + ALT + E", "nautilus", "Nautilus")
bind("SUPER + Q", home .. "/.config/tmux/bin/tmux-launcher.sh kitty", "Tmux session")
bind("SUPER + ALT + Q", terminal, "New terminal")
bind("SUPER + W", browser, "Browser")
bind("SUPER + R", "noctalia msg panel-toggle launcher", "Application launcher")
bind("SUPER + F", "noctalia msg panel-toggle launcher .", "Application launcher")
bind("SUPER + A", "noctalia msg panel-toggle control-center", "Control center")
bind("SUPER + SHIFT + A", "noctalia msg panel-toggle wallpaper", "Wallpaper selector")
bind("SUPER + ALT + A", "noctalia msg theme-mode-toggle", "Toggle theme")
bind("SUPER + SHIFT + Q", "noctalia msg panel-open control-center calendar", "Calendar")
bind("SUPER + SHIFT + C", "noctalia msg panel-toggle clipboard", "Clipboard history")
bind("SUPER + N", "PICKER_ENGINE=noctalia " .. home .. "/bin/pickers/notes.sh", "Notes")
bind("SUPER + SHIFT + N", "PICKER_ENGINE=noctalia " .. home .. "/bin/pickers/document-opener.sh", "Documents")
bind("SUPER + M", "PICKER_ENGINE=noctalia " .. home .. "/bin/pickers/music.sh", "Music")
bind("SUPER + SHIFT + L", "noctalia msg session lock", "Lock screen")
bind("SUPER + SHIFT + ALT + Q", "hyprctl dispatch exit", "Exit Hyprland")

-- Tiling and focus.
hl.bind("SUPER + C", hl.dsp.window.close())
bind("SUPER + ALT + C", "tmux kill-session")
bind("SUPER + ALT + SHIFT + C", "tmux kill-server")
hl.bind("SUPER + V", function()
    hl.dispatch(hl.dsp.window.float({ action = "toggle" }))
    hl.dispatch(hl.dsp.window.center({ action = "on" }))
end, { description = "Toggle floating" })
hl.bind("SUPER + SHIFT + F", hl.dsp.window.fullscreen())
hl.bind("SUPER + D", hl.dsp.window.fullscreen())
-- 3x3 workspace grid:
--   1 2 3
--   4 5 6
--   7 8 9
local function move_workspace_grid(dx, dy)
    local workspace = hl.get_active_workspace()
    local current = workspace and tonumber(workspace.name)
    if not current or current < 1 or current > 9 then
        return
    end

    local column = (current - 1) % 3
    local row = math.floor((current - 1) / 3)
    local next_column = column + dx
    local next_row = row + dy
    if next_column < 0 or next_column > 2 or next_row < 0 or next_row > 2 then
        return
    end

    local target = next_row * 3 + next_column + 1
    hl.dispatch(hl.dsp.focus({ workspace = target }))
end

hl.bind("SUPER + H", function() move_workspace_grid(-1, 0) end)
hl.bind("SUPER + J", function() move_workspace_grid(0, 1) end)
hl.bind("SUPER + K", function() move_workspace_grid(0, -1) end)
hl.bind("SUPER + L", function() move_workspace_grid(1, 0) end)
hl.bind("SUPER + ALT + H", hl.dsp.window.move({ direction = "left" }))
hl.bind("SUPER + ALT + J", hl.dsp.window.move({ direction = "down" }))
hl.bind("SUPER + ALT + K", hl.dsp.window.move({ direction = "up" }))
hl.bind("SUPER + ALT + L", hl.dsp.window.move({ direction = "right" }))
hl.bind("SUPER + PLUS", hl.dsp.window.resize({ x = 30, y = 0, relative = true }))
hl.bind("SUPER + MINUS", hl.dsp.window.resize({ x = -30, y = 0, relative = true }))
hl.bind("SUPER + SHIFT + PLUS", hl.dsp.window.resize({ x = 0, y = 30, relative = true }))
hl.bind("SUPER + SHIFT + MINUS", hl.dsp.window.resize({ x = 0, y = -30, relative = true }))
hl.bind("SUPER + COMMA", hl.dsp.window.move({ direction = "left" }))
hl.bind("SUPER + PERIOD", hl.dsp.window.move({ direction = "right" }))

for i = 1, 9 do
    hl.bind("SUPER + " .. i, hl.dsp.focus({ workspace = i }))
    hl.bind("SUPER + ALT + " .. i, hl.dsp.window.move({ workspace = i }))
end
hl.bind("SUPER + 0", hl.dsp.focus({ workspace = 10 }))
hl.bind("SUPER + ALT + 0", hl.dsp.window.move({ workspace = 10 }))
hl.bind("SUPER + mouse_down", hl.dsp.focus({ workspace = "e+1" }), { mouse = true })
hl.bind("SUPER + mouse_up", hl.dsp.focus({ workspace = "e-1" }), { mouse = true })
hl.bind("SUPER + mouse:272", hl.dsp.window.drag(), { mouse = true })
hl.bind("SUPER + mouse:273", hl.dsp.window.resize(), { mouse = true })

-- Media, screenshots, monitors and input.
bind("XF86AudioRaiseVolume", "noctalia msg volume-up")
bind("XF86AudioLowerVolume", "noctalia msg volume-down")
bind("XF86AudioMute", "noctalia msg volume-mute")
bind("XF86AudioMicMute", "noctalia msg mic-mute")
bind("XF86MonBrightnessUp", "noctalia msg brightness-up")
bind("XF86MonBrightnessDown", "noctalia msg brightness-down")
bind("XF86AudioPlay", "playerctl play-pause")
bind("XF86AudioPause", "playerctl play-pause")
bind("XF86AudioNext", "playerctl next")
bind("XF86AudioPrev", "playerctl previous")
bind("PRINT", "grim " .. home .. "/Pictures/Screenshots/cap-$(date +%Y-%m-%d_%H-%M-%S).png")
bind("SUPER + PRINT", "grim -g \"$(slurp)\" " .. home .. "/Pictures/Screenshots/cap-$(date +%Y-%m-%d_%H-%M-%S).png")
bind("F8", home .. "/bin/sys/touchpad-toggle.sh hyprland", "Toggle touchpad")
bind("SUPER + ALT + P", home .. "/bin/sys/monitor-toggle.sh", "Toggle monitors")
hl.bind("SUPER + ALT + R", function()
    external_rotated = not external_rotated
    set_external_rotation(external_rotated and 1 or 0)
end, { description = "Rotate external monitors" })
bind("ALT + SPACE", home .. "/bin/sys/toggle-keyboard-layout.sh", "Toggle keyboard layout")
bind("SUPER + ESCAPE", "hyprctl dispatch submap reset")

-- Window rules migrated from the active Niri setup and the useful old rules.
hl.window_rule({ match = { class = "^(steam)$" }, workspace = "9" })
hl.window_rule({ match = { class = "^(heroic|com-atlauncher-App)$" }, workspace = "9" })
hl.window_rule({ match = { class = "^(cs2)$" }, workspace = "special:gaming", immediate = true })
hl.window_rule({ match = { class = "^(Minecraft.*|steam_app_.*|Katana ZERO)$" }, workspace = "special:gaming", fullscreen = true })
hl.window_rule({ match = { title = "^tmux$" }, workspace = "1" })
hl.window_rule({ match = { class = "^zen$" }, workspace = "2" })
hl.window_rule({ match = { class = "^(thunar|org.pwmt.zathura)$" }, workspace = "3" })
hl.window_rule({ match = { class = "^(obsidian|anki|org.musicbrainz.Picard|org.pulseaudio.pavucontrol)$" }, workspace = "4" })
hl.window_rule({ match = { class = "^(vesktop|discord)$" }, workspace = "8" })
hl.window_rule({ match = { class = "org.keepassxc.KeePassXC" }, workspace = "special" })
hl.window_rule({ match = { class = "^yad$" }, float = true, focus = false })
hl.window_rule({ match = { class = "^zenity$" }, float = true, size = "720 480", center = true })
hl.window_rule({ match = { title = "(?i)foliate" }, float = true, size = "920 960", center = true })
hl.window_rule({ match = { title = "^foot$" }, opacity = "0.7 override 0.7 override" })
