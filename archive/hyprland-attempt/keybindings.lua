local mainMod = "SUPER"
local noctCall = "noctalia msg "

local function bind(key, action, options)
	hl.bind(mainMod .. " + " .. key, action, options)
end

local function exec(key, command, options)
	bind(key, hl.dsp.exec_cmd(command), options)
end

local function dispatch(key, cmd, arg, options)
	bind(key, function()
		if arg then
			hl.dispatch(cmd, arg)
		else
			hl.dispatch(cmd)
		end
	end, options)
end

-- General
exec("P", "~/.config/hypr/bin/show_binds ~/.config/hypr/keybindings.lua") -- Ver atajos de teclado
exec("ALT + P", "~/bin/sys/monitor-toggle.sh") -- Power on/off monitors

-- Aplicaciones
exec("ALT + E", "luciole")
exec("E", "kitty --title=yazi -e yazi")
exec("Q", "~/.config/tmux/bin/tmux-launcher.sh kitty")
exec("ALT + Q", TERMINAL)
exec("W", "brave-origin")

-- Noctalia
exec("A", noctCall .. "panel-toggle control-center")
exec("SHIFT + A", noctCall .. "panel-toggle wallpaper")
exec("ALT + W", "~/bin/ui/wallpaper.sh random")
exec("ALT + A", noctCall .. "theme-mode-toggle")
exec("SHIFT + Q", noctCall .. "panel-open control-center calendar")

-- Sesión y bloqueo
dispatch("SHIFT + ALT + Q", "exit")
exec("SHIFT + L", noctCall .. "session lock")

-- Lanzadores y pickers
exec("R", noctCall .. "panel-toggle launcher")
exec("F", noctCall .. "panel-toggle launcher .")
exec("Space", noctCall .. "panel-toggle launcher .pk")
exec("SHIFT + C", noctCall .. "panel-toggle clipboard")
exec("N", "PICKER_ENGINE=noctalia ~/bin/pickers/notes.sh")
exec("SHIFT + N", "PICKER_ENGINE=noctalia ~/bin/pickers/document-opener.sh")
exec("M", "PICKER_ENGINE=noctalia ~/bin/pickers/music.sh")

-- Ventanas
bind("C", hl.dsp.window.close())
exec("ALT + C", "tmux kill-session")
exec("ALT + SHIFT + C", "tmux kill-server")
bind("V", function()
	hl.dispatch("togglefloating")
	hl.dispatch("centerwindow")
end)
dispatch("SHIFT + V", "cyclenext")
bind("D", hl.dsp.window.fullscreen({ mode = 1 }))
bind("SHIFT + F", hl.dsp.window.fullscreen())

-- Tamaño de columna (horizontal con scrolling, vertical con resize)
bind("PLUS", hl.dsp.layout("colresize +0.1"))
bind("MINUS", hl.dsp.layout("colresize -0.1"))
bind("SHIFT + PLUS", hl.dsp.window.resize({ x = 0, y = 10, relative = true }))
bind("SHIFT + MINUS", hl.dsp.window.resize({ x = 0, y = -10, relative = true }))

-- Foco (H/L recorren la cinta; J/K cambian de escritorio; SHIFT+J/K recorren ventanas apiladas en la columna)
bind("H", hl.dsp.layout("focus l"))
bind("L", hl.dsp.layout("focus r"))
bind("J", hl.dsp.focus({ workspace = "m+1" }))
bind("K", hl.dsp.focus({ workspace = "m-1" }))
bind("SHIFT + J", hl.dsp.layout("focus d"))
bind("SHIFT + K", hl.dsp.layout("focus u"))

-- Mover columnas y ventanas
bind("ALT + H", hl.dsp.layout("swapcol l"))
bind("ALT + L", hl.dsp.layout("swapcol r"))
bind("ALT + K", hl.dsp.window.move({ direction = "up" }))
bind("ALT + J", hl.dsp.window.move({ direction = "down" }))
bind("SHIFT + ALT + J", hl.dsp.window.move({ workspace = "m+1" }))
bind("SHIFT + ALT + K", hl.dsp.window.move({ workspace = "m-1" }))

-- Consume / Expel, anchos predefinidos y centrado (estilo Niri)
bind("comma", hl.dsp.layout("consume_or_expel prev"))
bind("period", hl.dsp.layout("consume_or_expel next"))
bind("S", hl.dsp.layout("colresize +conf"))
bind("Z", hl.dsp.layout("center"))

-- Workspaces
for i = 1, 10 do
	local key = i % 10
	if i ~= 10 then
		bind(tostring(key), hl.dsp.focus({ workspace = i }))
	end
	bind("ALT + " .. key, hl.dsp.window.move({ workspace = i }))
end
hl.bind(mainMod .. " + mouse_down", hl.dsp.focus({ workspace = "e+1" }), { mouse = true })
hl.bind(mainMod .. " + mouse_up", hl.dsp.focus({ workspace = "e-1" }), { mouse = true })
hl.bind(mainMod .. " + SHIFT + mouse_down", hl.dsp.layout("focus r"), { mouse = true })
hl.bind(mainMod .. " + SHIFT + mouse_up", hl.dsp.layout("focus l"), { mouse = true })

-- Audio, brillo y capturas
local hardware = {
	{ "XF86AudioRaiseVolume", noctCall .. "volume-up" },
	{ "XF86AudioLowerVolume", noctCall .. "volume-down" },
	{ "XF86AudioMute", noctCall .. "volume-mute" },
	{ "XF86AudioMicMute", noctCall .. "mic-mute" },
	{ "XF86MonBrightnessUp", noctCall .. "brightness-up" },
	{ "XF86MonBrightnessDown", noctCall .. "brightness-down" },
}
for _, item in ipairs(hardware) do
	hl.bind(item[1], hl.dsp.exec_cmd(item[2]), { locked = true, repeating = true })
end
hl.bind("Print", hl.dsp.exec_cmd(noctCall .. "screenshot-fullscreen --save-to-file"))
bind("Print", hl.dsp.exec_cmd(noctCall .. "screenshot-region --save-to-file"))

-- Multimedia y teclado
for _, key in ipairs({ "XF86AudioPlay", "XF86AudioPause" }) do
	hl.bind(key, hl.dsp.exec_cmd("playerctl play-pause"), { locked = true })
end
hl.bind("XF86AudioNext", hl.dsp.exec_cmd("playerctl next"), { locked = true })
hl.bind("XF86AudioPrev", hl.dsp.exec_cmd("playerctl previous"), { locked = true })
hl.bind("ALT + Space", hl.dsp.exec_cmd("hyprctl switchxkblayout all next"))

-- Equivalente a toggle-keyboard-shortcuts-inhibit
dispatch("Escape", "submap", "clean")

-- Ratón
hl.bind(mainMod .. " + mouse:272", hl.dsp.window.drag())
hl.bind(mainMod .. " + mouse:273", hl.dsp.window.resize())

-- Niri like overview
hl.config({
	plugin = {
		scrolloverview = {
			gesture_distance = 300, -- how far is the "max" for the gesture
			scale = 0.5, -- preferred overview scale
			workspace_gap = 100,
			layout = "vertical", -- vertical, horizontal, or auto (per-monitor orientation)
			wallpaper = 2, -- 0: global only, 1: per-workspace only, 2: both
			wallpaper_layer = "background", -- auto, background, or bottom
			blur = false, -- blur only the main overview wallpaper

			shadow = {
				enabled = false,
				range = 50,
			},
		},
	},
})

-- Toggle ScrollOverview with SUPER+g
hl.bind("SUPER + TAB", function()
	hl.plugin.scrolloverview.overview("toggle all")
end)
