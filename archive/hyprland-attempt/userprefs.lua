hl.config({
	general = {
		layout = "scrolling",
		gaps_in = 3,
		gaps_out = 8,
		border_size = 3,
		extend_border_grab_area = 10,
		resize_on_border = true,
	},

	-- Input Devices
	input = {
		sensitivity = -0.25,
		accel_profile = "flat",
	},
	cursor = {
		no_hardware_cursors = 1,
		use_cpu_buffer = 1,
	},

	-- experimental = {
	--     wp_cm_1_2 = true,
	-- },

	-- debug = {
	--     ds_handle_same_buffer = false,
	--     ds_handle_same_buffer_fifo = false,
	--     full_cm_proto = true
	--     render_solitary_wo_damage = true,
	-- },

	-- Misc
	misc = {
		middle_click_paste = false,
		enable_swallow = true,
		swallow_regex = "(kitty)",
		swallow_exception_regex = "wev",
		disable_splash_rendering = true,
		disable_hyprland_logo = true,
		vrr = 3,
		-- new_window_takes_over_fullscreen = 2,
	},
	xwayland = {
		force_zero_scaling = true,
	},
	render = {
		direct_scanout = 2,
		-- non_shader_cm = 0,
		-- non_shader_cm_interop = 0,
		-- cm_auto_hdr = 2,
		-- new_render_scheduling = true,
		-- cm_sdr_eotf = "default",
	},
	quirks = {
		-- prefer_hdr = 1,
		-- skip_non_kms_dmabuf_formats = true,
	},

	-- Ecosystem
	ecosystem = {
		no_update_news = true,
		no_donation_nag = true,
	},

	-- Decorations
	decoration = {
		dim_special = 0.3,
		rounding = 10,
		-- shadow:enabled = false
		active_opacity = 0.95,
		inactive_opacity = 0.85,
		fullscreen_opacity = 1,
		blur = {
			size = 4,
			passes = 4,
			special = true,
		},
		-- motion_blur = {
		--     enabled = true
		-- },
	},

	-- Animations
	-- animations = {
	--     workspace_wraparound = true,
	-- },

	-- Layouts
	-- See https://wiki.hypr.land/Configuring/Layouts/Dwindle-Layout/ for more
	dwindle = {
		preserve_split = true, -- You probably want this
	},
	-- See https://wiki.hypr.land/Configuring/Layouts/Master-Layout/ for more
	master = {
		new_status = "slave",
	},
	-- See https://wiki.hypr.land/Configuring/Layouts/Scrolling-Layout/ for more
	scrolling = {
		fullscreen_on_one_column = false, -- En Niri una sola ventana respeta su ancho
		column_width = 1, -- 0.5 permite ver dos ventanas a la vez (o deja 0.7 si prefieres)
		focus_fit_method = 1, -- 1 = comportamiento por defecto de Niri (solo ajusta si sobresale); pon 0 si quieres centrar siempre
		follow_focus = 1,
		follow_min_visible = 0.10,
		explicit_column_widths = "0.333, 0.5, 0.667, 1.0",
		wrap_focus = false,
		wrap_swapcol = false,
	},
})

-- Video (runs on every config load)
hl.exec_cmd("xrandr --output DP-1 --primary")
