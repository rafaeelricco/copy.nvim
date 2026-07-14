--- JSON-RPC WebSocket server for copy.nvim bridge.
local copy_main = require("copy")
local editor = require("copy.editor")
local logger = require("copy.logger")
local tcp_server = require("copy.server.tcp")

local M = {}

M.state = {
  server = nil,
  port = nil,
  auth_token = nil,
  handlers = {},
  ping_timer = nil,
}

---@param config table
---@param auth_token string|nil
---@return boolean, number|string
function M.start(config, auth_token)
  if M.state.server then
    return false, "Server already running"
  end

  M.state.auth_token = auth_token
  M.register_handlers()

  local server, error_msg = tcp_server.create_server(config, {
    on_message = function(client, message)
      M._handle_message(client, message)
    end,
    on_connect = function(client)
      logger.debug("server", "WebSocket client connected:", client.id)
    end,
    on_disconnect = function(client, code, reason)
      logger.debug("server", "WebSocket client disconnected:", client.id, code, reason or "")
    end,
    on_error = function(error)
      logger.error("server", error)
    end,
  }, auth_token)

  if not server then
    return false, error_msg or "Unknown server creation error"
  end

  M.state.server = server
  M.state.port = server.port
  M.state.ping_timer = tcp_server.start_ping_timer(server, 30000)
  return true, server.port
end

---@return boolean, string|nil
function M.stop()
  if not M.state.server then
    return false, "Server not running"
  end

  if M.state.ping_timer then
    M.state.ping_timer:stop()
    M.state.ping_timer:close()
  end
  M.state.ping_timer = nil

  tcp_server.stop_server(M.state.server)
  M.state.server = nil
  M.state.port = nil
  M.state.auth_token = nil
  return true, nil
end

---@param client table
---@param message string
function M._handle_message(client, message)
  local success, parsed = pcall(vim.json.decode, message)
  if not success then
    M.send_response(client, nil, nil, {
      code = -32700,
      message = "Parse error",
      data = "Invalid JSON",
    })
    return
  end

  if type(parsed) ~= "table" or parsed.jsonrpc ~= "2.0" or type(parsed.method) ~= "string" then
    M.send_response(client, type(parsed) == "table" and parsed.id or nil, nil, {
      code = -32600,
      message = "Invalid Request",
      data = "Not a valid JSON-RPC 2.0 request",
    })
    return
  end

  if parsed.id ~= nil then
    M._handle_request(client, parsed)
  else
    M._handle_notification(client, parsed)
  end
end

---@param client table
---@param request table
function M._handle_request(client, request)
  local handler = M.state.handlers[request.method]
  if not handler then
    M.send_response(client, request.id, nil, {
      code = -32601,
      message = "Method not found",
      data = "Unknown method: " .. tostring(request.method),
    })
    return
  end

  local success, result, error_data = pcall(handler, client, request.params or {})
  if not success then
    M.send_response(client, request.id, nil, {
      code = -32603,
      message = "Internal error",
      data = tostring(result),
    })
    return
  end

  M.send_response(client, request.id, error_data and nil or result, error_data)
end

---@param client table
---@param notification table
function M._handle_notification(client, notification)
  local handler = M.state.handlers[notification.method]
  if handler then
    pcall(handler, client, notification.params or {})
  end
end

function M.register_handlers()
  M.state.handlers = {
    initialize = function()
      return {
        protocolVersion = "2025-06-18",
        capabilities = {
          methods = {
            "get_current_selection",
            "get_current_buffer",
            "get_open_buffers",
            "get_diagnostics",
            "get_workspace_folders",
          },
        },
        serverInfo = {
          name = "copy-neovim",
          version = copy_main.version:string(),
        },
      }
    end,
    get_current_selection = function()
      return editor.get_current_selection()
    end,
    get_current_buffer = function()
      return editor.get_current_buffer()
    end,
    get_open_buffers = function()
      return editor.get_open_buffers()
    end,
    get_diagnostics = function()
      return editor.get_diagnostics()
    end,
    get_workspace_folders = function()
      return editor.get_workspace_folders()
    end,
  }
end

---@param client table
---@param id number|string|nil
---@param result any|nil
---@param error_data table|nil
---@return boolean
function M.send_response(client, id, result, error_data)
  if not M.state.server then
    return false
  end

  local response = {
    jsonrpc = "2.0",
    id = id,
  }
  if error_data then
    response.error = error_data
  else
    response.result = result
  end

  tcp_server.send_to_client(M.state.server, client.id, vim.json.encode(response))
  return true
end

---@return table
function M.get_status()
  if not M.state.server then
    return { running = false, port = nil, client_count = 0 }
  end
  return {
    running = true,
    port = M.state.port,
    client_count = tcp_server.get_client_count(M.state.server),
  }
end

return M
