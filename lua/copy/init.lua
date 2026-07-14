--- copy.nvim entrypoint: LLM ref copy + optional agent bridge.
local M = {}

local bridge_state = require("copy.bridge_state")
local config_module = require("copy.config")
local editor = require("copy.editor")
local logger = require("copy.logger")
local send = require("copy.send")

M.version = {
  major = 0,
  minor = 1,
  patch = 0,
  prerelease = nil,
  string = function(self)
    local version = string.format("%d.%d.%d", self.major, self.minor, self.patch)
    if self.prerelease then
      version = version .. "-" .. self.prerelease
    end
    return version
  end,
}

M.state = {
  config = vim.deepcopy(config_module.defaults),
  server = nil,
  port = nil,
  auth_token = nil,
  initialized = false,
  send_keymap = nil,
}

local random_initialized = false

---@return string
local function generate_auth_token()
  if not random_initialized then
    math.randomseed(os.time() + vim.fn.getpid() + ((vim.uv or vim.loop).hrtime() % 1000000))
    random_initialized = true
  end

  return ("xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx"):gsub("[xy]", function(char)
    local value = char == "x" and math.random(0, 15) or math.random(8, 11)
    return string.format("%x", value)
  end)
end

---@param opts table|nil
---@return table
function M.setup(opts)
  M.state.config = config_module.apply(opts or {})
  logger.setup(M.state.config)
  M._create_commands()
  M._setup_keymaps()

  if M.state.config.auto_start then
    M.start(false)
  end

  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = vim.api.nvim_create_augroup("CopyBridgeShutdown", { clear = true }),
    callback = function()
      if M.state.server then
        M.stop()
      end
    end,
    desc = "Automatically stop copy.nvim bridge when exiting Neovim",
  })

  M.state.initialized = true
  return M
end

---@param show_startup_notification boolean|nil
---@return boolean, number|string
function M.start(show_startup_notification)
  if show_startup_notification == nil then
    show_startup_notification = true
  end

  if M.state.server then
    return false, "Already running"
  end

  local server = require("copy.server.init")
  local auth_token = generate_auth_token()
  local success, result = server.start(M.state.config, auth_token)
  if not success then
    logger.error("init", "Failed to start copy.nvim bridge:", result)
    return false, result
  end

  M.state.server = server
  M.state.port = tonumber(result)
  M.state.auth_token = auth_token

  local write_success, write_error = bridge_state.write(M.state.port, auth_token, editor.get_workspace_folders())
  if not write_success then
    server.stop()
    M.state.server = nil
    M.state.port = nil
    M.state.auth_token = nil
    logger.error("init", write_error)
    return false, write_error
  end

  if show_startup_notification then
    logger.info("init", "copy.nvim bridge started on port " .. tostring(M.state.port))
  end

  return true, M.state.port
end

---@return boolean, string|nil
function M.stop()
  if not M.state.server then
    return false, "Not running"
  end

  bridge_state.remove()
  local success, error = M.state.server.stop()
  if not success then
    logger.error("init", "Failed to stop copy.nvim bridge:", error)
    return false, error
  end

  M.state.server = nil
  M.state.port = nil
  M.state.auth_token = nil
  logger.info("init", "copy.nvim bridge stopped")
  return true, nil
end

function M._create_commands()
  vim.api.nvim_create_user_command("CopyBridgeStart", function()
    M.start()
  end, { desc = "Start copy.nvim bridge" })

  vim.api.nvim_create_user_command("CopyBridgeStop", function()
    M.stop()
  end, { desc = "Stop copy.nvim bridge" })

  vim.api.nvim_create_user_command("CopyBridgeStatus", function()
    if M.state.server and M.state.port then
      logger.info("command", "copy.nvim bridge is running on port " .. tostring(M.state.port))
    else
      logger.info("command", "copy.nvim bridge is not running")
    end
  end, { desc = "Show copy.nvim bridge status" })

  vim.api.nvim_create_user_command("CopySendSelection", function(opts)
    send.selection({
      bufnr = vim.api.nvim_get_current_buf(),
      line1 = opts.line1,
      line2 = opts.line2,
      range = opts.range,
      register = M.state.config.send.register,
    })
  end, { range = true, desc = "Copy selected range as @file#L ref" })
end

local send_keymap_desc = "Copy selected range as @file#L ref"

---@param lhs string|nil
local function delete_owned_send_keymap(lhs)
  if not lhs then
    return
  end

  local existing = vim.fn.maparg(lhs, "x", false, true)
  if type(existing) == "table" and existing.desc == send_keymap_desc then
    pcall(vim.keymap.del, "x", lhs)
  end
end

function M._setup_keymaps()
  delete_owned_send_keymap(M.state.send_keymap)
  M.state.send_keymap = nil

  local keymap = M.state.config.send.keymap
  if keymap == false then
    return
  end

  local existing = vim.fn.maparg(keymap, "x", false, true)
  if type(existing) == "table" and existing.lhs and existing.lhs ~= "" and existing.desc ~= send_keymap_desc then
    logger.warn("keymap", keymap .. " is already mapped; skipping CopySendSelection mapping")
    return
  end

  vim.keymap.set("x", keymap, ":CopySendSelection<CR>", {
    desc = send_keymap_desc,
    silent = true,
  })
  M.state.send_keymap = keymap
end

---@return boolean
function M.is_running()
  return M.state.server ~= nil
end

---@return number|nil
function M.get_port()
  return M.state.port
end

---@return table
function M.get_version()
  return {
    version = M.version:string(),
    major = M.version.major,
    minor = M.version.minor,
    patch = M.version.patch,
    prerelease = M.version.prerelease,
  }
end

return M
