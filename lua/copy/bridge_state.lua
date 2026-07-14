--- Writes the local bridge state consumed by the MCP proxy.
local M = {}

---@return string
function M.path()
  return vim.fn.stdpath("state") .. "/copy.nvim/bridge.json"
end

---@param port number
---@param auth_token string
---@param workspace_folders string[]
---@return boolean
---@return string|nil
function M.write(port, auth_token, workspace_folders)
  local bridge_path = M.path()
  local payload = {
    pid = vim.fn.getpid(),
    port = port,
    authToken = auth_token,
    websocketUrl = "ws://127.0.0.1:" .. tostring(port) .. "/?token=" .. auth_token,
    workspaceFolders = workspace_folders,
  }

  local ok, encoded = pcall(vim.json.encode, payload)
  if not ok then
    return false, "Failed to encode bridge state: " .. tostring(encoded)
  end

  vim.fn.mkdir(vim.fn.fnamemodify(bridge_path, ":h"), "p")
  local write_result = vim.fn.writefile({ encoded }, bridge_path)
  if write_result ~= 0 then
    return false, "Failed to write bridge state: " .. bridge_path
  end

  return true, nil
end

---@return boolean
function M.remove()
  local bridge_path = M.path()
  if vim.fn.filereadable(bridge_path) == 1 then
    return os.remove(bridge_path) == true
  end
  return true
end

return M
