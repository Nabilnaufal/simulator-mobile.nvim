local sdk = require("simulator-mobile.sdk")

local M = {}
local mirror_jobs = {}

local function get_scrcpy_bin()
	local in_path = vim.fn.exepath("scrcpy")
	if in_path ~= "" then
		return in_path
	end

	local candidates = {
		vim.fn.expand("~/.local/opt/scrcpy-5.0.1/scrcpy-linux-x86_64-v5.0.1/scrcpy"),
		vim.fn.expand("~/.local/opt/scrcpy-5.0.1/scrcpy"),
		vim.fn.expand("~/.local/opt/scrcpy/scrcpy"),
		vim.fn.expand("~/.local/bin/scrcpy"),
		"/usr/local/bin/scrcpy",
		"/usr/bin/scrcpy",
	}

	for _, path in ipairs(candidates) do
		if vim.fn.executable(path) == 1 then
			return path
		end
	end

	return ""
end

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

-- Internal: align emulator window coordinates in emulator-user.ini to current active workspace's monitor
local function sync_emulator_window_position(avd_name)
	local home = vim.fn.expand("~")
	local ini_path = string.format("%s/.android/avd/%s.avd/emulator-user.ini", home, avd_name)

	local target_x, target_y = 100, 100

	-- Detect active workspace monitor in Hyprland
	if vim.fn.executable("hyprctl") == 1 then
		local active_mon_name = nil
		local ws_obj = vim.system({ "hyprctl", "activeworkspace", "-j" }, { text = true }):wait()
		if ws_obj.code == 0 and ws_obj.stdout then
			local ok, ws_json = pcall(vim.json.decode, ws_obj.stdout)
			if ok and ws_json and ws_json.monitor then
				active_mon_name = ws_json.monitor
			end
		end

		local mon_obj = vim.system({ "hyprctl", "monitors", "-j" }, { text = true }):wait()
		if mon_obj.code == 0 and mon_obj.stdout then
			local ok, mon_json = pcall(vim.json.decode, mon_obj.stdout)
			if ok and type(mon_json) == "table" then
				for _, mon in ipairs(mon_json) do
					if (active_mon_name and mon.name == active_mon_name) or mon.focused then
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

-- Make a newly opened scrcpy window floating on Hyprland.
local function float_scrcpy_window(title, attempt)
	attempt = attempt or 1
	if attempt > 20 or vim.fn.executable("hyprctl") ~= 1 then
		return
	end

	vim.system({ "hyprctl", "clients", "-j" }, { text = true }, function(obj)
		if obj.code == 0 and obj.stdout then
			local ok, clients = pcall(vim.json.decode, obj.stdout)
			if ok and type(clients) == "table" then
				for _, client in ipairs(clients) do
					if client.title == title then
						if not client.floating and client.address then
							vim.system({
								"hyprctl",
								"dispatch",
								"togglefloating",
								"address:" .. client.address,
							}, {})
						end
						return
					end
				end
			end
		end

		vim.defer_fn(function()
			float_scrcpy_window(title, attempt + 1)
		end, 250)
	end)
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

---Mirror a physical Android device using scrcpy.
---@param serial string
---@param display_name? string
function M.mirror_device(serial, display_name)
	if not serial or serial == "" then
		vim.notify("No Android device selected", vim.log.levels.WARN, { title = "Mobile Simulator" })
		return
	end

	local scrcpy = get_scrcpy_bin()
	if scrcpy == "" then
		vim.notify("scrcpy is required to mirror Android devices (install scrcpy first)", vim.log.levels.ERROR, {
			title = "Mobile Simulator",
		})
		return
	end

	local running_job = mirror_jobs[serial]
	if running_job and vim.fn.jobwait({ running_job }, 0)[1] == -1 then
		vim.notify("Mirroring is already running for " .. (display_name or serial), vim.log.levels.INFO, {
			title = "Mobile Simulator",
		})
		return
	end

	local job_id
	local title = display_name and ("Android - " .. display_name .. " [" .. serial .. "]")
		or ("Android - " .. serial)
	local stderr_lines = {}
	local scrcpy_args = {
		scrcpy,
		"-s",
		serial,
		"--window-title",
		title,
		"--window-width",
		"360",
	}
	-- Do not force a height or stretched rendering. scrcpy computes the matching
	-- height and keeps the device aspect ratio locked while resizing.

	job_id = vim.fn.jobstart(scrcpy_args, {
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
			if mirror_jobs[serial] == job_id then
				mirror_jobs[serial] = nil
			end

			if code ~= 0 then
				local reason = #stderr_lines > 0 and table.concat(stderr_lines, " ") or ("exit code " .. code)
				vim.schedule(function()
					vim.notify("scrcpy gagal: " .. reason, vim.log.levels.ERROR, { title = "Mobile Simulator" })
				end)
			end
		end,
	})

	if job_id <= 0 then
		vim.notify("Failed to start scrcpy", vim.log.levels.ERROR, { title = "Mobile Simulator" })
		return
	end

	mirror_jobs[serial] = job_id
	float_scrcpy_window(title)

	-- jobstart() can succeed even when scrcpy exits immediately. Confirm it stays alive.
	vim.defer_fn(function()
		if mirror_jobs[serial] ~= job_id then
			return
		end

		if vim.fn.jobwait({ job_id }, 0)[1] == -1 then
			vim.notify("Mirroring " .. (display_name or serial), vim.log.levels.INFO, { title = "Mobile Simulator" })
		end
	end, 1000)
end

---Stop scrcpy mirroring for a physical Android device.
---@param serial string
function M.stop_mirroring(serial)
	local job_id = serial and mirror_jobs[serial]
	if job_id then
		vim.fn.jobstop(job_id)
		mirror_jobs[serial] = nil
	end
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
