local sdk = require("simulator-mobile.sdk")

local M = {}

-- Internal: poll until emulator is fully booted, then callback silently
local function poll_boot_complete(adb_bin, serial, on_ready, attempt)
	attempt = attempt or 1
	local max_attempts = 60 -- ~60 seconds max wait

	if attempt > max_attempts then
		if on_ready then on_ready() end
		return
	end

	vim.system({ adb_bin, "-s", serial, "shell", "getprop", "sys.boot_completed" }, { text = true }, function(obj)
		local val = obj.stdout and vim.trim(obj.stdout) or ""
		if val == "1" then
			if on_ready then on_ready() end
		else
			vim.defer_fn(function()
				poll_boot_complete(adb_bin, serial, on_ready, attempt + 1)
			end, 1000)
		end
	end)
end

-- Internal: wait for the emulator serial to appear in `adb devices`, then poll boot
local function wait_for_device(adb_bin, on_ready, attempt)
	attempt = attempt or 1
	local max_attempts = 30 -- ~30 seconds to detect device

	if attempt > max_attempts then
		if on_ready then on_ready() end
		return
	end

	vim.system({ adb_bin, "devices" }, { text = true }, function(obj)
		local serial = nil
		if obj.stdout then
			for line in obj.stdout:gmatch("[^\r\n]+") do
				local s, state = line:match("^(emulator%-(%d+))%s+device")
				if s and state then
					serial = s
					break
				end
			end
		end

		if serial then
			poll_boot_complete(adb_bin, serial, on_ready)
		else
			vim.defer_fn(function()
				wait_for_device(adb_bin, on_ready, attempt + 1)
			end, 1000)
		end
	end)
end

-- Internal: align emulator window coordinates in emulator-user.ini to exact mouse cursor or active monitor position
local function sync_emulator_window_position(avd_name)
	local home = vim.fn.expand("~")
	local ini_path = string.format("%s/.android/avd/%s.avd/emulator-user.ini", home, avd_name)

	local target_x, target_y = 100, 100
	local detected = false

	-- 1. Try exact mouse cursor position via hyprctl cursorpos (Hyprland)
	if vim.fn.executable("hyprctl") == 1 then
		local obj = vim.system({ "hyprctl", "cursorpos" }, { text = true }):wait()
		if obj.code == 0 and obj.stdout then
			local cx, cy = obj.stdout:match("(%d+)%s*,%s*(%d+)")
			if cx and cy then
				target_x = math.max(0, tonumber(cx) - 100)
				target_y = math.max(0, tonumber(cy) - 100)
				detected = true
			end
		end
	end

	-- 2. Fallback to xdotool cursor position (X11)
	if not detected and vim.fn.executable("xdotool") == 1 then
		local obj = vim.system({ "xdotool", "getmouselocation" }, { text = true }):wait()
		if obj.code == 0 and obj.stdout then
			local cx, cy = obj.stdout:match("x:(%d+)%s+y:(%d+)")
			if cx and cy then
				target_x = math.max(0, tonumber(cx) - 100)
				target_y = math.max(0, tonumber(cy) - 100)
				detected = true
			end
		end
	end

	-- 3. Fallback to focused monitor in Hyprland
	if not detected and vim.fn.executable("hyprctl") == 1 then
		local obj = vim.system({ "hyprctl", "monitors", "-j" }, { text = true }):wait()
		if obj.code == 0 and obj.stdout then
			local ok, json = pcall(vim.json.decode, obj.stdout)
			if ok and type(json) == "table" then
				for _, mon in ipairs(json) do
					if mon.focused then
						target_x = (mon.x or 0) + 100
						target_y = (mon.y or 0) + 100
						break
					end
				end
			end
		end
	end

	-- Update emulator-user.ini
	local lines = {}
	local f = io.open(ini_path, "r")
	if f then
		for line in f:lines() do
			if not line:match("^window%.x%s*=") and not line:match("^window%.y%s*=") then
				table.insert(lines, line)
			end
		end
		f:close()
	end

	table.insert(lines, string.format("window.x = %d", target_x))
	table.insert(lines, string.format("window.y = %d", target_y))

	local out = io.open(ini_path, "w")
	if out then
		out:write(table.concat(lines, "\n") .. "\n")
		out:close()
	end
end

-- Internal: move spawned window to current active workspace (Hyprland / WM helper)
local function focus_window_on_active_workspace(attempt)
	attempt = attempt or 1
	if attempt > 8 then return end

	if vim.fn.executable("hyprctl") == 1 then
		vim.system({ "hyprctl", "activeworkspace", "-j" }, { text = true }, function(obj)
			if obj.code == 0 and obj.stdout then
				local ok, json = pcall(vim.json.decode, obj.stdout)
				if ok and json and json.id then
					local ws_id = tostring(json.id)
					vim.system({ "hyprctl", "dispatch", "movetoworkspacesilent", ws_id .. ",class:^Emulator$" }, {})
					vim.system({ "hyprctl", "dispatch", "movetoworkspacesilent", ws_id .. ",class:^qemu-system.*$" }, {})
				end
			end
		end)
	end

	if attempt < 8 then
		vim.defer_fn(function()
			focus_window_on_active_workspace(attempt + 1)
		end, 500)
	end
end

---Start an AVD in background (quick boot, like VSCode)
---@param avd_name string
---@param callback? function(success: boolean, msg: string)
function M.start_emulator(avd_name, callback)
	local emu_bin = sdk.get_emulator_bin()
	local adb_bin = sdk.get_adb_bin()
	if not avd_name or avd_name == "" then
		if callback then callback(false, "No AVD name provided") end
		return
	end

	-- Check if emulator instance is already running to prevent lock hangs
	local running = sdk.get_running_emulators()
	for serial, info in pairs(running) do
		if info.avd_name == avd_name or info.avd_name == "" then
			if callback then callback(true, "Already running") end
			return
		end
	end

	-- Align initial window coordinates to current active monitor/workspace
	sync_emulator_window_position(avd_name)

	-- Clean launch with no background snapshot overhead (maximum smoothness like Cold Boot)
	local cmd = {
		emu_bin,
		"-avd", avd_name,
		"-memory", "6144",      -- 6GB RAM
		"-cores", "6",          -- 6 CPU Cores
		"-no-snapshot-load",    -- Don't load snapshot
		"-no-snapshot-save",    -- Don't save snapshot (disables background snapshot process for max performance)
		"-no-boot-anim",        -- Skip boot animation
		"-gpu", "host",         -- Use host GPU directly (AMD Radeon)
	}

	local stderr_lines = {}
	local job_id = vim.fn.jobstart(cmd, {
		detach = true,
		on_stderr = function(_, data)
			if data then
				for _, line in ipairs(data) do
					if line ~= "" then
						table.insert(stderr_lines, line)
					end
				end
			end
		end,
		on_exit = function(_, code)
			if code ~= 0 and #stderr_lines > 0 then
				vim.schedule(function()
					vim.notify("Emulator exited with code " .. code, vim.log.levels.ERROR, { title = "Mobile Simulator" })
				end)
			end
		end,
	})

	if job_id <= 0 then
		vim.notify("Failed to launch emulator process", vim.log.levels.ERROR, { title = "Mobile Simulator" })
		if callback then callback(false, "Failed to launch emulator process") end
		return
	end

	-- Move spawned emulator window to active workspace if on Hyprland/WM
	focus_window_on_active_workspace(1)

	-- Auto-detect when emulator is booted, then callback
	wait_for_device(adb_bin, function()
		if callback then callback(true, "Emulator booted") end
	end)
end

---Cold boot an AVD in background (wipes snapshot data)
---@param avd_name string
---@param callback? function(success: boolean, msg: string)
function M.cold_boot(avd_name, callback)
	local emu_bin = sdk.get_emulator_bin()
	local adb_bin = sdk.get_adb_bin()
	if not avd_name or avd_name == "" then
		if callback then callback(false, "No AVD name provided") end
		return
	end

	vim.notify("❄ Cold Boot: " .. avd_name .. " (wiping snapshot)", vim.log.levels.INFO, { title = "Mobile Simulator" })

	-- Align initial window coordinates to current active monitor/workspace
	sync_emulator_window_position(avd_name)

	local cmd = {
		emu_bin,
		"-avd", avd_name,
		"-memory", "6144",      -- 6GB RAM
		"-cores", "6",          -- 6 CPU Cores
		"-no-snapshot-load",    -- Force cold boot
		"-no-snapshot-save",    -- Don't save snapshot on exit (clean state)
		"-no-boot-anim",        -- Skip boot animation
		"-gpu", "host",         -- Use host GPU directly
	}

	local job_id = vim.fn.jobstart(cmd, {
		detach = true,
		on_exit = function(_, code)
			if code ~= 0 then
				vim.schedule(function()
					vim.notify("❌ Cold boot emulator exited with code " .. code, vim.log.levels.ERROR, { title = "Mobile Simulator" })
				end)
			end
		end,
	})

	if job_id <= 0 then
		vim.notify("❌ Failed to launch cold boot process", vim.log.levels.ERROR, { title = "Mobile Simulator" })
		if callback then callback(false, "Failed to launch") end
		return
	end

	-- Move spawned emulator window to active workspace if on Hyprland/WM
	focus_window_on_active_workspace(1)

	wait_for_device(adb_bin, function()
		if callback then callback(true, "Cold boot complete") end
	end)
end

---Stop running emulator by serial or AVD name
---@param serial? string
---@param callback? function()
function M.stop_emulator(serial, callback)
	local adb_bin = sdk.get_adb_bin()

	if not serial or serial == "" then
		local running = sdk.get_running_emulators()
		local first = next(running)
		if first then
			serial = first
		else
			vim.notify("No running emulator found to stop.", vim.log.levels.WARN, { title = "Mobile Simulator" })
			if callback then callback() end
			return
		end
	end

	vim.notify("⏹ Stopping emulator " .. serial .. "...", vim.log.levels.INFO, { title = "Mobile Simulator" })

	vim.system({ adb_bin, "-s", serial, "emu", "kill" }, {}, function(obj)
		vim.schedule(function()
			if obj.code == 0 then
				vim.notify("✅ Emulator stopped (" .. serial .. ")", vim.log.levels.INFO, { title = "Mobile Simulator" })
			else
				-- Fallback: force kill via pkill
				vim.system({ "pkill", "-f", "qemu-system.*" .. (serial:match("%d+$") or "") }, {}, function()
					vim.schedule(function()
						vim.notify("✅ Emulator force-stopped (" .. serial .. ")", vim.log.levels.INFO, { title = "Mobile Simulator" })
					end)
				end)
			end
			if callback then callback() end
		end)
	end)
end

---Send Key event to running emulator (Home=3, Back=4, AppSwitch=187, VolUp=24, VolDown=25, Power=26)
---@param keycode integer
---@param serial? string
function M.send_keyevent(keycode, serial)
	local adb_bin = sdk.get_adb_bin()
	local cmd = { adb_bin }
	if serial and serial ~= "" then
		table.insert(cmd, "-s")
		table.insert(cmd, serial)
	end
	table.insert(cmd, "shell")
	table.insert(cmd, "input")
	table.insert(cmd, "keyevent")
	table.insert(cmd, tostring(keycode))

	vim.system(cmd, {}, function(obj)
		if obj.code ~= 0 then
			vim.schedule(function()
				vim.notify("ADB keyevent failed: " .. (obj.stderr or ""), vim.log.levels.WARN, { title = "Mobile Simulator" })
			end)
		end
	end)
end

---Take screenshot of running emulator
---@param serial? string
function M.take_screenshot(serial)
	local adb_bin = sdk.get_adb_bin()
	local timestamp = os.date("%Y%m%d_%H%M%S")
	local pictures_dir = vim.fn.expand("~/Pictures")
	vim.fn.mkdir(pictures_dir, "p")
	local filepath = pictures_dir .. "/emulator_screenshot_" .. timestamp .. ".png"

	local cmd = { adb_bin }
	if serial and serial ~= "" then
		table.insert(cmd, "-s")
		table.insert(cmd, serial)
	end
	table.insert(cmd, "exec-out")
	table.insert(cmd, "screencap")
	table.insert(cmd, "-p")

	vim.notify("📷 Taking screenshot...", vim.log.levels.INFO, { title = "Mobile Simulator" })

	local file = io.open(filepath, "wb")
	if not file then
		vim.notify("Cannot open file for writing: " .. filepath, vim.log.levels.ERROR, { title = "Mobile Simulator" })
		return
	end

	vim.system(cmd, { text = false }, function(obj)
		if obj.stdout then
			file:write(obj.stdout)
		end
		file:close()

		vim.schedule(function()
			if obj.code == 0 then
				vim.notify("📸 Screenshot saved to: " .. filepath, vim.log.levels.INFO, { title = "Mobile Simulator" })
			else
				vim.notify("Failed to take screenshot: " .. (obj.stderr or ""), vim.log.levels.ERROR, { title = "Mobile Simulator" })
			end
		end)
	end)
end

return M
