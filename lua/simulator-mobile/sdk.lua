local M = {}

---@return string
function M.get_sdk_path()
	local env_sdk = vim.env.ANDROID_HOME or vim.env.ANDROID_SDK_ROOT
	if env_sdk and vim.uv.fs_stat(env_sdk) then
		return env_sdk
	end

	local default_home = vim.fn.expand("~/Android/Sdk")
	if vim.uv.fs_stat(default_home) then
		return default_home
	end

	return default_home
end

---@return string
function M.get_emulator_bin()
	local sdk = M.get_sdk_path()
	local emu_path = sdk .. "/emulator/emulator"
	if vim.uv.fs_stat(emu_path) then
		return emu_path
	end

	local in_path = vim.fn.exepath("emulator")
	if in_path ~= "" then
		return in_path
	end

	return "emulator"
end

---@return string
function M.get_adb_bin()
	local sdk = M.get_sdk_path()
	local adb_path = sdk .. "/platform-tools/adb"
	if vim.uv.fs_stat(adb_path) then
		return adb_path
	end

	local in_path = vim.fn.exepath("adb")
	if in_path ~= "" then
		return in_path
	end

	return "adb"
end

---List all AVD names configured on the machine
---@return string[]
function M.list_avds()
	local emu_bin = M.get_emulator_bin()
	local obj = vim.system({ emu_bin, "-list-avds" }, { text = true }):wait()
	if obj.code ~= 0 or not obj.stdout then
		return {}
	end

	local avds = {}
	for line in obj.stdout:gmatch("[^\r\n]+") do
		local trimmed = vim.trim(line)
		if trimmed ~= "" then
			table.insert(avds, trimmed)
		end
	end
	return avds
end

---List physical Android devices connected through ADB.
---@return table[]
function M.list_connected_devices()
	local adb = M.get_adb_bin()
	local obj = vim.system({ adb, "devices", "-l" }, { text = true }):wait()
	if obj.code ~= 0 or not obj.stdout then
		return {}
	end

	local devices = {}
	for line in obj.stdout:gmatch("[^\r\n]+") do
		local serial, status, details = line:match("^(%S+)%s+(%S+)(.*)$")
		if serial and status and not serial:match("^emulator%-%d+$") then
			local model = details:match("model:(%S+)")
			if model then
				model = model:gsub("_", " ")
			end

			table.insert(devices, {
				kind = "device",
				serial = serial,
				name = model or serial,
				model = model,
				status = status,
			})
		end
	end

	return devices
end

---Return AVDs and physical Android devices as one UI-ready target list.
---@return table[]
function M.list_targets()
	local targets = {}

	for _, avd_name in ipairs(M.list_avds()) do
		table.insert(targets, {
			kind = "avd",
			name = avd_name,
			status = "offline",
		})
	end

	for _, device in ipairs(M.list_connected_devices()) do
		table.insert(targets, device)
	end

	return targets
end

---List running emulator instances
---@return table<string, { serial: string, state: string, avd_name: string }>
function M.get_running_emulators()
	local adb = M.get_adb_bin()
	local obj = vim.system({ adb, "devices" }, { text = true }):wait()
	if obj.code ~= 0 or not obj.stdout then
		return {}
	end

	local running = {}
	for line in obj.stdout:gmatch("[^\r\n]+") do
		local serial, state = line:match("^(emulator%-%d+)%s+(%w+)")
		if serial and state == "device" then
			-- Get AVD name for this running instance
			local name_obj = vim.system({ adb, "-s", serial, "emu", "avd", "name" }, { text = true }):wait()
			local avd_name = ""
			if name_obj.code == 0 and name_obj.stdout then
				avd_name = vim.trim(name_obj.stdout:match("([^\r\n]+)") or "")
				avd_name = avd_name:gsub("^OK$", ""):gsub("%s+", "")
			end

			-- Fallback check via getprop
			if avd_name == "" then
				local prop_obj = vim.system({ adb, "-s", serial, "shell", "getprop", "ro.boot.hardware.sku" }, { text = true }):wait()
				if prop_obj.code == 0 and prop_obj.stdout then
					avd_name = vim.trim(prop_obj.stdout)
				end
			end

			running[serial] = {
				serial = serial,
				state = state,
				avd_name = avd_name,
			}
		end
	end

	return running
end

return M
