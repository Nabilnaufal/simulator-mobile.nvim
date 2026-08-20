local sdk = require("simulator-mobile.sdk")
local adb = require("simulator-mobile.adb")

local M = {}

local win_id = nil
local buf_id = nil
local ns_id = vim.api.nvim_create_namespace("mobile_simulator_ui")

local state = {
	avds = {},
	running = {},
	selected_index = 1,
}

-- Setup highlight groups
local function setup_highlights()
	vim.api.nvim_set_hl(0, "MobileSimTitle", { fg = "#7aa2f7", bold = true, default = true })
	vim.api.nvim_set_hl(0, "MobileSimSection", { fg = "#bb9af7", bold = true, default = true })
	vim.api.nvim_set_hl(0, "MobileSimSelected", { fg = "#7dcfff", bg = "#292e42", bold = true, default = true })
	vim.api.nvim_set_hl(0, "MobileSimDevice", { fg = "#c0caf5", bold = true, default = true })
	vim.api.nvim_set_hl(0, "MobileSimRunning", { fg = "#9ece6a", bold = true, default = true })
	vim.api.nvim_set_hl(0, "MobileSimStopped", { fg = "#565f89", italic = true, default = true })
	vim.api.nvim_set_hl(0, "MobileSimKey", { fg = "#e0af68", bold = true, default = true })
	vim.api.nvim_set_hl(0, "MobileSimDesc", { fg = "#a9b1d6", default = true })
	vim.api.nvim_set_hl(0, "MobileSimFooter", { fg = "#565f89", italic = true, default = true })
end

local function render()
	if not buf_id or not vim.api.nvim_buf_is_valid(buf_id) then
		return
	end

	setup_highlights()
	vim.api.nvim_buf_clear_namespace(buf_id, ns_id, 0, -1)
	vim.bo[buf_id].modifiable = true

	local lines = {}
	local highlights = {} -- list of {line_idx, col_start, col_end, hl_group}

	table.insert(lines, "   DEVICES")
	table.insert(highlights, { 0, 2, -1, "MobileSimSection" })

	if #state.avds == 0 then
		table.insert(lines, "     󰅖 No AVDs found in ~/Android/Sdk")
		table.insert(highlights, { 1, 5, -1, "MobileSimStopped" })
	else
		for idx, avd_name in ipairs(state.avds) do
			local is_selected = (idx == state.selected_index)
			local cursor = is_selected and " ❯ " or "   "

			local is_running = false
			local serial_name = ""
			for serial, info in pairs(state.running) do
				if info.avd_name == avd_name or (info.avd_name == "" and idx == 1) then
					is_running = true
					serial_name = serial
					break
				end
			end

			local line = ""
			local line_idx = #lines
			if is_running then
				line = string.format("%s%s  ● %s", cursor, avd_name, serial_name)
				table.insert(lines, line)
				table.insert(highlights, { line_idx, 0, -1, is_selected and "MobileSimSelected" or "Normal" })
				table.insert(highlights, { line_idx, #cursor, #cursor + #avd_name, "MobileSimDevice" })
				table.insert(highlights, { line_idx, #line - #serial_name - 4, -1, "MobileSimRunning" })
			else
				line = string.format("%s%s  ○ Offline", cursor, avd_name)
				table.insert(lines, line)
				table.insert(highlights, { line_idx, 0, -1, is_selected and "MobileSimSelected" or "Normal" })
				table.insert(highlights, { line_idx, #cursor, #cursor + #avd_name, "MobileSimDevice" })
				table.insert(highlights, { line_idx, #line - 9, -1, "MobileSimStopped" })
			end
		end
	end

	table.insert(lines, "")
	table.insert(lines, "  ──────────────────────────────────────────────────────")
	table.insert(highlights, { #lines - 1, 2, -1, "MobileSimFooter" })

	table.insert(lines, "   CONTROLS")
	table.insert(highlights, { #lines - 1, 2, -1, "MobileSimSection" })

	local controls = {
		{ key = "Enter / s", desc = "Start Emulator" },
		{ key = "x        ", desc = "Stop Emulator" },
		{ key = "r        ", desc = "Refresh Devices" },
	}

	for _, ctrl in ipairs(controls) do
		local line = string.format("     [%s]  %s", ctrl.key, ctrl.desc)
		local l_idx = #lines
		table.insert(lines, line)
		table.insert(highlights, { l_idx, 5, 5 + #ctrl.key + 2, "MobileSimKey" })
		table.insert(highlights, { l_idx, 5 + #ctrl.key + 4, -1, "MobileSimDesc" })
	end

	table.insert(lines, "")
	table.insert(lines, "  Press [q] or [<Esc>] to close")
	table.insert(highlights, { #lines - 1, 2, -1, "MobileSimFooter" })

	vim.api.nvim_buf_set_lines(buf_id, 0, -1, false, lines)
	vim.bo[buf_id].modifiable = false

	-- Apply highlights
	for _, hl in ipairs(highlights) do
		vim.api.nvim_buf_add_highlight(buf_id, ns_id, hl[4], hl[1], hl[2], hl[3])
	end
end

local function refresh_data()
	state.avds = sdk.list_avds()
	state.running = sdk.get_running_emulators()
	if state.selected_index > #state.avds then
		state.selected_index = math.max(1, #state.avds)
	end
	render()
end

local function get_selected_avd()
	return state.avds[state.selected_index]
end

local function get_active_serial()
	local selected_avd = get_selected_avd()
	for serial, info in pairs(state.running) do
		if info.avd_name == selected_avd or info.avd_name == "" then
			return serial
		end
	end
	local first = next(state.running)
	return first
end

function M.toggle()
	if win_id and vim.api.nvim_win_is_valid(win_id) then
		vim.api.nvim_win_close(win_id, true)
		win_id = nil
		return
	end

	local width = 58
	local height = 13

	buf_id = vim.api.nvim_create_buf(false, true)
	vim.bo[buf_id].bufhidden = "wipe"
	vim.bo[buf_id].filetype = "mobilesimulator"

	win_id = vim.api.nvim_open_win(buf_id, true, {
		relative = "editor",
		style = "minimal",
		border = "rounded",
		title = "  Mobile Simulator ",
		title_pos = "center",
		width = width,
		height = height,
		row = math.floor((vim.o.lines - height) / 2),
		col = math.floor((vim.o.columns - width) / 2),
	})

	-- Keybindings inside floating buffer
	local function keymap(mode, key, func)
		vim.keymap.set(mode, key, func, { buffer = buf_id, nowait = true, silent = true })
	end

	keymap("n", "q", M.toggle)
	keymap("n", "<Esc>", M.toggle)

	keymap("n", "j", function()
		if #state.avds > 0 then
			state.selected_index = (state.selected_index % #state.avds) + 1
			render()
		end
	end)

	keymap("n", "k", function()
		if #state.avds > 0 then
			state.selected_index = state.selected_index - 1
			if state.selected_index < 1 then
				state.selected_index = #state.avds
			end
			render()
		end
	end)

	keymap("n", "<CR>", function()
		local avd = get_selected_avd()
		if avd then
			adb.start_emulator(avd, function()
				vim.schedule(refresh_data)
			end)
		end
	end)

	keymap("n", "s", function()
		local avd = get_selected_avd()
		if avd then
			adb.start_emulator(avd, function()
				vim.schedule(refresh_data)
			end)
		end
	end)

	keymap("n", "x", function()
		local serial = get_active_serial()
		adb.stop_emulator(serial, function()
			vim.defer_fn(refresh_data, 2000)
		end)
	end)

	keymap("n", "r", refresh_data)

	refresh_data()
end

return M
