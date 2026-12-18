-- =============================================================================
-- Display & Rendering
-- =============================================================================
hl.window_rule({
	name = "fullscreen-force-opaque",
	match = { fullscreen_state_client = 2 },
	force_rgbx = true,
	opaque = true,
})

hl.window_rule({
	name = "media-force-opaque",
	match = { class = "^(mpv|org.jellyfin.JellyfinDesktop)$" },
	force_rgbx = true,
	opaque = true,
})

local function make_browser_tab_opaque(title_keyword, browser_class)
	local target_browser_class <const> = browser_class or "zen-beta"

	hl.window_rule({
		name = "opaque-zen-tab-" .. string.lower(title_keyword),
		match = {
			class = target_browser_class,
			title = ".*" .. title_keyword .. " — Zen Browser.*",
		},
		opacity = 1.0,
		opaque = true,
	})
end

make_browser_tab_opaque("YouTube")

-- =============================================================================
-- Centered Floating Windows
-- =============================================================================
local default_centered_float_size <const> = "(monitor_w*0.5) (monitor_h*0.5)"

local function register_window_rule(rule_definition, extra_properties)
	if extra_properties then
		for property_key, property_value in pairs(extra_properties) do
			rule_definition[property_key] = property_value
		end
	end
	hl.window_rule(rule_definition)
end

local function apply_centered_float(rule_name, match_criteria, extra_properties)
	register_window_rule({
		name = rule_name,
		match = match_criteria,
		float = true,
		center = true,
		size = default_centered_float_size,
	}, extra_properties)
end

local function float_and_center(window_address, options)
	local window_param = "address:" .. tostring(window_address)
	hl.dispatch(hl.dsp.window.float({ action = "set", window = window_param }))

	local monitor = hl.get_active_monitor()
	if monitor then
		local target_width <const> = math.floor((monitor.width / monitor.scale) * 0.5)
		local target_height <const> = math.floor((monitor.height / monitor.scale) * 0.5)
		hl.dispatch(hl.dsp.window.resize({
			x = target_width,
			y = target_height,
			relative = false,
			window = window_param,
		}))

		local center_x <const> = math.floor(monitor.x + target_width)
		local center_y <const> = math.floor(monitor.y + target_height)
		local cursor_delay_milliseconds <const> = 100

		hl.timer(function()
			hl.dispatch(hl.dsp.cursor.move({ x = center_x, y = center_y }))
		end, { timeout = cursor_delay_milliseconds, type = "oneshot" })
	end

	hl.dispatch(hl.dsp.window.center({ window = window_param }))
	if options and options.dim_around then
		hl.dispatch(hl.dsp.window.set_prop({ prop = "dim_around", value = "1", window = window_param }))
	end
end

apply_centered_float("float-wrapped-tui", { class = "tui-float.*" })
apply_centered_float("media", { class = "^(qimgv|mpv)$" })
apply_centered_float("noctalia", { class = "dev.noctalia.Noctalia" }, { dim_around = true })
apply_centered_float("zen-popups", { class = "zen-beta", initial_title = "^(Library|)" }, { dim_around = true })
apply_centered_float("vpn", { class = "Nordvpn-gui" }, { dim_around = true })
apply_centered_float(
	"hyprland-file-chooser",
	{ class = "^(xdg-desktop-portal-gtk|dev\\.noctalia\\.luciole-chooser)$" },
	{ dim_around = true }
)

hl.window_rule({
	name = "little-zen",
	match = { class = "zen-beta", initial_title = "^Little Zen$" },
	float = true,
})

local function float_full_height(window_address)
	local monitor = hl.get_active_monitor()
	if not monitor then
		return
	end

	local window_param = "address:" .. tostring(window_address)
	local reserved = monitor.reserved or monitor.reserved_area or {}
	local reserved_left = reserved.left or reserved[1] or 0
	local reserved_top = reserved.top or reserved[2] or 0
	local reserved_right = reserved.right or reserved[3] or 0
	local reserved_bottom = reserved.bottom or reserved[4] or 0

	-- Match looknfeel.lua (float_gaps.bottom = 20, border_size = 2)
	local bottom_gap = 20
	local border_size = 2
	local width_ratio = 0.5

	local logical_monitor_width = monitor.width / monitor.scale
	local logical_monitor_height = monitor.height / monitor.scale
	local usable_width = logical_monitor_width - reserved_left - reserved_right
	local usable_height = logical_monitor_height - reserved_top - reserved_bottom

	local target_width = math.floor(usable_width * width_ratio)
	local target_height = math.floor(usable_height - bottom_gap - (border_size * 2))
	local target_x = math.floor(monitor.x + reserved_left + (usable_width - target_width) / 2)
	local target_y = math.floor(monitor.y + reserved_top + border_size)

	hl.dispatch(hl.dsp.window.resize({
		x = target_width,
		y = target_height,
		relative = false,
		window = window_param,
	}))
	hl.dispatch(hl.dsp.window.move({
		x = target_x,
		y = target_y,
		relative = false,
		window = window_param,
	}))
end

hl.on("window.open", function(opened_window)
	if not opened_window then
		return
	end

	local initial_title = opened_window.initial_title or opened_window.initialTitle
	if opened_window.class == "zen-beta" and initial_title == "Little Zen" then
		float_full_height(opened_window.address)
	end
end)

-- Dolphin file job progress dialogs (pinned to corner without stealing focus)
hl.window_rule({
	name = "dolphin-progress-dialog",
	match = {
		class = "org.kde.dolphin",
		title = "^(Extracting|Compressing|Copying|Moving|Deleting|Emptying|Cleaning).*",
	},
	float = true,
	move = "(monitor_w-450) (monitor_h-210)",
	no_initial_focus = true,
})

-- Dolphin confirmation, warning, and modal action dialogs (e.g. Empty Trash, Delete Permanently)
hl.window_rule({
	name = "dolphin-confirmation-dialog",
	match = {
		class = "org.kde.dolphin",
		title = "^(Empty Trash|Delete|Move to Trash|Delete Permanently|Confirm|Warning|Error|Confirmation|Properties|Preferences|Create New|Overwrite).*",
	},
	float = true,
	center = true,
	dim_around = true,
})

-- =============================================================================
-- Workspace Routing
-- =============================================================================
local function assign_workspace(rule_name, match_criteria, workspace_target, extra_properties)
	register_window_rule({
		name = rule_name,
		match = match_criteria,
		workspace = workspace_target,
	}, extra_properties)
end

-- Workspace 1: Web browser
assign_workspace("browser", { class = "^(zen-beta|helium)$", initial_title = "negative:^Little Zen$" }, 1)

-- Workspace 2: Terminal
assign_workspace("kitty", { class = "kitty" }, 2)

-- Workspace 3: Communication
local line_class <const> = "chrome-ophjlpahpchlmihnnnihgmmeilfjmjjc__index.html-Default"

assign_workspace("vesktop", { class = "vesktop" }, "3 silent", { opacity = 1.0 })
assign_workspace("line", { class = "^" .. line_class .. "$" }, "3 silent")

-- Automatically float secondary LINE instances (e.g. popout chats, dialogs)
hl.on("window.open", function(opened_window)
	if opened_window and opened_window.class == line_class then
		local all_windows = hl.get_windows()
		local line_window_count = 0
		for _, window in ipairs(all_windows) do
			if window.class == line_class then
				line_window_count = line_window_count + 1
			end
		end

		if line_window_count > 1 then
			float_and_center(opened_window.address, { dim_around = true })
		end
	end
end)

-- Workspace 4: Audio / Media
assign_workspace("feishin", { class = "feishin" }, "4")

-- =============================================================================
-- Gaming
-- =============================================================================
local gaming_workspace <const> = "5"

local function gaming_window(rule_name, match_criteria, extra_properties)
	assign_workspace(rule_name, match_criteria, gaming_workspace, extra_properties)
end

local function gaming_float(rule_name, match_criteria)
	apply_centered_float(rule_name, match_criteria, { workspace = gaming_workspace })
end

-- Steam client & games
gaming_window("steam", { class = "steam" })
gaming_window("steam-games", { initial_class = "^(steam_app_.*)$|^(gamescope)$" }, { maximize = true, float = false })
gaming_window("steam-subwindows", { class = "steam", title = "negative:^Steam$" }, { float = true, center = true })

-- Compatibility & Wine tools
gaming_float("protonfixes", { title = "ProtonFixes" })
gaming_float("protonqt", { class = "net.davidotek.pupgui2" })
gaming_float("protontricks", { title = "Protontricks" })
gaming_float("winetricks", { title = "^(Winetricks.*)$" })
