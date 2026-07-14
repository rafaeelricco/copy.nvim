--- WebSocket client connection management.
local frame = require("copy.server.frame")
local handshake = require("copy.server.handshake")
local logger = require("copy.logger")

local M = {}

---@param tcp_handle table
---@return table
function M.create_client(tcp_handle)
  return {
    id = tostring(tcp_handle):gsub("^[%w_]+:%s*", "client_"),
    tcp_handle = tcp_handle,
    state = "connecting",
    buffer = "",
    handshake_complete = false,
    last_ping = 0,
    last_pong = (vim.uv or vim.loop).now(),
  }
end

---@param client table
---@param data string
---@param on_message function
---@param on_close function
---@param on_error function
---@param auth_token string|nil
function M.process_data(client, data, on_message, on_close, on_error, auth_token)
  client.buffer = client.buffer .. data

  if not client.handshake_complete then
    local complete, request, remaining = handshake.extract_http_request(client.buffer)
    if not complete then
      return
    end

    local success, response = handshake.process_handshake(request, auth_token)
    client.tcp_handle:write(response, function(err)
      if err then
        on_error(client, "Failed to send handshake response: " .. err)
        return
      end

      if success then
        client.handshake_complete = true
        client.state = "connected"
        client.buffer = remaining
        logger.debug("client", "WebSocket connection established:", client.id)
        if #client.buffer > 0 then
          M.process_data(client, "", on_message, on_close, on_error, auth_token)
        end
      else
        client.state = "closing"
        if not client.tcp_handle:is_closing() then
          client.tcp_handle:close()
        end
      end
    end)
    return
  end

  while #client.buffer >= 2 do
    local parsed_frame, bytes_consumed = frame.parse_frame(client.buffer)
    if not parsed_frame then
      break
    end

    client.buffer = client.buffer:sub(bytes_consumed + 1)
    if parsed_frame.opcode == frame.OPCODE.TEXT or parsed_frame.opcode == frame.OPCODE.BINARY then
      vim.schedule(function()
        on_message(client, parsed_frame.payload)
      end)
    elseif parsed_frame.opcode == frame.OPCODE.CLOSE then
      client.state = "closing"
      client.tcp_handle:write(frame.create_close_frame(1000, ""))
      vim.schedule(function()
        on_close(client, 1000, "")
      end)
    elseif parsed_frame.opcode == frame.OPCODE.PING then
      client.tcp_handle:write(frame.create_pong_frame(parsed_frame.payload))
    elseif parsed_frame.opcode == frame.OPCODE.PONG then
      client.last_pong = (vim.uv or vim.loop).now()
    else
      on_error(client, "Unsupported WebSocket opcode: " .. tostring(parsed_frame.opcode))
    end
  end
end

---@param client table
---@param message string
---@param callback function|nil
function M.send_message(client, message, callback)
  if client.state ~= "connected" then
    if callback then
      callback("Client not connected")
    end
    return
  end
  client.tcp_handle:write(frame.create_text_frame(message), callback)
end

---@param client table
---@param data string|nil
function M.send_ping(client, data)
  if client.state == "connected" then
    client.tcp_handle:write(frame.create_ping_frame(data or ""))
    client.last_ping = (vim.uv or vim.loop).now()
  end
end

---@param client table
---@param code number|nil
---@param reason string|nil
function M.close_client(client, code, reason)
  if client.state == "closed" or client.state == "closing" then
    return
  end

  client.state = "closing"
  if client.handshake_complete then
    client.tcp_handle:write(frame.create_close_frame(code or 1000, reason or ""), function()
      client.state = "closed"
      if not client.tcp_handle:is_closing() then
        client.tcp_handle:close()
      end
    end)
  elseif not client.tcp_handle:is_closing() then
    client.state = "closed"
    client.tcp_handle:close()
  end
end

---@param client table
---@param timeout number
---@return boolean
function M.is_client_alive(client, timeout)
  return client.state == "connected" and ((vim.uv or vim.loop).now() - client.last_pong) < timeout
end

return M
