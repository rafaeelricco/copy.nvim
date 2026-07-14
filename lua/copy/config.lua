--- Manages configuration for the copy.nvim bridge.
local M = {}

M.defaults = {
  port_range = { min = 10000, max = 65535 },
  auto_start = true,
  log_level = "info",
  send = {
    keymap = "<leader>as",
    register = "+",
  },
}

---@param config table
---@return boolean
function M.validate(config)
  assert(
    type(config.port_range) == "table"
      and type(config.port_range.min) == "number"
      and type(config.port_range.max) == "number"
      and config.port_range.min > 0
      and config.port_range.max <= 65535
      and config.port_range.min <= config.port_range.max,
    "Invalid port range"
  )

  assert(type(config.auto_start) == "boolean", "auto_start must be a boolean")
  assert(type(config.send) == "table", "send must be a table")
  assert(config.send.keymap == false or type(config.send.keymap) == "string", "send.keymap must be a string or false")
  assert(
    type(config.send.register) == "string" and config.send.register ~= "",
    "send.register must be a non-empty string"
  )

  local valid_log_levels = { "trace", "debug", "info", "warn", "error" }
  local is_valid_log_level = false
  for _, level in ipairs(valid_log_levels) do
    if config.log_level == level then
      is_valid_log_level = true
      break
    end
  end
  assert(is_valid_log_level, "log_level must be one of: " .. table.concat(valid_log_levels, ", "))

  return true
end

---@param user_config table|nil
---@return table
function M.apply(user_config)
  local config = vim.deepcopy(M.defaults)

  if user_config then
    for key, value in pairs(user_config) do
      if M.defaults[key] ~= nil then
        if type(M.defaults[key]) == "table" and type(value) == "table" then
          config[key] = vim.tbl_deep_extend("force", config[key], value)
        else
          config[key] = value
        end
      end
    end
  end

  M.validate(config)
  return config
end

return M
