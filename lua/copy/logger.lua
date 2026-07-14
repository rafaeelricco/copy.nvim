--- Small logger used by the copy.nvim bridge.
local M = {}

local levels = {
  trace = 5,
  debug = 4,
  info = 3,
  warn = 2,
  error = 1,
}

M.state = {
  level = "info",
}

---@param config table
function M.setup(config)
  M.state.level = config.log_level or "info"
end

---@param level string
---@return boolean
local function should_log(level)
  return (levels[level] or 0) <= (levels[M.state.level] or levels.info)
end

---@param level string
---@param scope string
---@param ... any
local function log(level, scope, ...)
  if not should_log(level) then
    return
  end

  local parts = { "[copy.nvim:" .. scope .. "]" }
  for _, value in ipairs({ ... }) do
    table.insert(parts, tostring(value))
  end

  local notify_level = vim.log.levels.INFO
  if level == "error" then
    notify_level = vim.log.levels.ERROR
  elseif level == "warn" then
    notify_level = vim.log.levels.WARN
  elseif level == "debug" or level == "trace" then
    notify_level = vim.log.levels.DEBUG
  end

  vim.notify(table.concat(parts, " "), notify_level)
end

function M.trace(scope, ...)
  log("trace", scope, ...)
end

function M.debug(scope, ...)
  log("debug", scope, ...)
end

function M.info(scope, ...)
  log("info", scope, ...)
end

function M.warn(scope, ...)
  log("warn", scope, ...)
end

function M.error(scope, ...)
  log("error", scope, ...)
end

return M
