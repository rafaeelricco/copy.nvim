--- Commands that prepare editor context for LLM/agent paste.
local M = {}

local editor = require("copy.editor")
local logger = require("copy.logger")

---@param opts table|nil
---@return boolean, table|string
function M.selection(opts)
  opts = opts or {}

  local result, err = editor.get_selection_reference(opts)
  if not result then
    logger.warn("send", err)
    return false, err
  end

  local register = opts.register or "+"
  local ok, setreg_err = pcall(vim.fn.setreg, register, result.reference)
  if not ok then
    logger.error("send", "Failed to copy selection reference:", setreg_err)
    return false, tostring(setreg_err)
  end

  logger.info("send", "Copied selection reference: " .. result.reference)
  return true, result
end

return M
