if vim.g.loaded_simulator_mobile == 1 then
	return
end
vim.g.loaded_simulator_mobile = 1

local function run()
	require("simulator-mobile").toggle()
end

vim.api.nvim_create_user_command("SimulatorMobile", run, { desc = "Open Mobile Simulator canvas floating window" })
vim.api.nvim_create_user_command("MobileSimulator", run, { desc = "Open Mobile Simulator canvas floating window" })
