--- TCP server implementation using libuv.
local client_manager = require("copy.server.client")

local M = {}

local uv = vim.uv or vim.loop

---@param min_port number
---@param max_port number
---@return number|nil
function M.find_available_port(min_port, max_port)
  if min_port > max_port then
    return nil
  end

  local count = max_port - min_port + 1
  local start = count > 1 and math.random(0, count - 1) or 0
  for offset = 0, count - 1 do
    local port = min_port + ((start + offset) % count)
    local test_server = uv.new_tcp()
    local ok, bind_result, bind_err = pcall(function()
      return test_server:bind("127.0.0.1", port)
    end)
    test_server:close()
    if ok and bind_err == nil and (bind_result == nil or bind_result == true or bind_result == 0) then
      return port
    end
  end

  return nil
end

---@param config table
---@param callbacks table
---@param auth_token string|nil
---@return table|nil, string|nil
function M.create_server(config, callbacks, auth_token)
  local port = M.find_available_port(config.port_range.min, config.port_range.max)
  if not port then
    return nil, "No available ports in range " .. config.port_range.min .. "-" .. config.port_range.max
  end

  local tcp_server = uv.new_tcp()
  if not tcp_server then
    return nil, "Failed to create TCP server"
  end

  local bind_ok, bind_result, bind_err = pcall(function()
    return tcp_server:bind("127.0.0.1", port)
  end)
  if not bind_ok or bind_err ~= nil or (bind_result ~= nil and bind_result ~= true and bind_result ~= 0) then
    tcp_server:close()
    return nil, "Failed to bind to port " .. tostring(port) .. ": " .. tostring(bind_err or "unknown error")
  end

  local server = {
    server = tcp_server,
    port = port,
    auth_token = auth_token,
    clients = {},
    on_message = callbacks.on_message or function() end,
    on_connect = callbacks.on_connect or function() end,
    on_disconnect = callbacks.on_disconnect or function() end,
    on_error = callbacks.on_error or function() end,
  }

  local listen_success, listen_err = tcp_server:listen(128, function(err)
    if err then
      server.on_error("Listen error: " .. err)
      return
    end
    M._handle_new_connection(server)
  end)
  if listen_success ~= nil and listen_success ~= true and listen_success ~= 0 then
    tcp_server:close()
    return nil, "Failed to listen on port " .. tostring(port) .. ": " .. tostring(listen_err or "unknown error")
  end

  return server, nil
end

---@param server table
function M._handle_new_connection(server)
  local client_tcp = uv.new_tcp()
  if not client_tcp then
    server.on_error("Failed to create client TCP handle")
    return
  end

  local accept_success, accept_err = server.server:accept(client_tcp)
  if accept_success ~= true and accept_success ~= 0 then
    server.on_error("Failed to accept connection: " .. tostring(accept_err or "unknown error"))
    client_tcp:close()
    return
  end

  local client = client_manager.create_client(client_tcp)
  server.clients[client.id] = client

  client_tcp:read_start(function(err, data)
    if err then
      server.on_error("Client read error: " .. err)
      M._remove_client(server, client)
      return
    end
    if not data then
      M._remove_client(server, client)
      return
    end

    client_manager.process_data(client, data, function(active_client, message)
      server.on_message(active_client, message)
    end, function(active_client, code, reason)
      server.on_disconnect(active_client, code, reason)
      M._remove_client(server, active_client)
    end, function(active_client, error_msg)
      server.on_error("Client " .. active_client.id .. " error: " .. error_msg)
      M._remove_client(server, active_client)
    end, server.auth_token)
  end)

  server.on_connect(client)
end

---@param server table
---@param client table
function M._remove_client(server, client)
  if server.clients[client.id] then
    server.clients[client.id] = nil
    if not client.tcp_handle:is_closing() then
      client.tcp_handle:close()
    end
  end
end

---@param server table
---@param client_id string
---@param message string
---@param callback function|nil
function M.send_to_client(server, client_id, message, callback)
  local client = server.clients[client_id]
  if not client then
    if callback then
      callback("Client not found: " .. client_id)
    end
    return
  end
  client_manager.send_message(client, message, callback)
end

---@param server table
---@return number
function M.get_client_count(server)
  local count = 0
  for _ in pairs(server.clients) do
    count = count + 1
  end
  return count
end

---@param server table
function M.stop_server(server)
  for _, client in pairs(server.clients) do
    client_manager.close_client(client, 1001, "Server shutting down")
  end
  server.clients = {}
  if server.server and not server.server:is_closing() then
    server.server:close()
  end
end

---@param server table
---@param interval number|nil
---@return table
function M.start_ping_timer(server, interval)
  interval = interval or 30000
  local timer = uv.new_timer()
  timer:start(interval, interval, function()
    for _, client in pairs(server.clients) do
      if client_manager.is_client_alive(client, interval * 2) then
        client_manager.send_ping(client, "ping")
      else
        client_manager.close_client(client, 1006, "Connection timeout")
        server.on_disconnect(client, 1006, "Connection timeout")
        M._remove_client(server, client)
      end
    end
  end)
  return timer
end

return M
