--- WebSocket handshake handling.
local utils = require("copy.server.utils")

local M = {}

---@param request string
---@return string|nil
function M.extract_query_token(request)
  local first_line = request:match("^([^\r\n]+)")
  if not first_line then
    return nil
  end
  local path = first_line:match("^GET%s+(%S+)%s+HTTP/")
  if not path then
    return nil
  end
  return path:match("[?&]token=([^&%s]+)")
end

---@param request string
---@return string|nil, string|nil, string|nil
function M.parse_request_line(request)
  local first_line = request:match("^([^\r\n]+)")
  if not first_line then
    return nil, nil, nil
  end
  return first_line:match("^(%S+)%s+(%S+)%s+(%S+)$")
end

---@param request string
---@return boolean
function M.is_websocket_endpoint(request)
  local method, path, version = M.parse_request_line(request)
  return method == "GET" and path ~= nil and version ~= nil and version:match("^HTTP/1%.1") ~= nil
end

---@param request string
---@param expected_auth_token string|nil
---@return boolean, table|string
function M.validate_upgrade_request(request, expected_auth_token)
  local headers = utils.parse_http_headers(request)
  if not headers["upgrade"] or headers["upgrade"]:lower() ~= "websocket" then
    return false, "Missing or invalid Upgrade header"
  end
  if not headers["connection"] or not headers["connection"]:lower():find("upgrade") then
    return false, "Missing or invalid Connection header"
  end
  if not headers["sec-websocket-key"] or #headers["sec-websocket-key"] ~= 24 then
    return false, "Missing or invalid Sec-WebSocket-Key header"
  end
  if headers["sec-websocket-version"] ~= "13" then
    return false, "Missing or unsupported Sec-WebSocket-Version header"
  end

  if expected_auth_token then
    local token = M.extract_query_token(request)
    if not token then
      return false, "Missing token query parameter"
    end
    if token ~= expected_auth_token then
      return false, "Invalid authentication token"
    end
  end

  return true, headers
end

---@param code number
---@param message string
---@return string
function M.create_error_response(code, message)
  local status_text = {
    [400] = "Bad Request",
    [404] = "Not Found",
    [500] = "Internal Server Error",
  }
  return table.concat({
    "HTTP/1.1 " .. tostring(code) .. " " .. (status_text[code] or "Error"),
    "Content-Type: text/plain",
    "Content-Length: " .. tostring(#message),
    "Connection: close",
    "",
    message,
  }, "\r\n")
end

---@param client_key string
---@return string
function M.create_handshake_response(client_key)
  return table.concat({
    "HTTP/1.1 101 Switching Protocols",
    "Upgrade: websocket",
    "Connection: Upgrade",
    "Sec-WebSocket-Accept: " .. utils.generate_accept_key(client_key),
    "",
    "",
  }, "\r\n")
end

---@param request string
---@param expected_auth_token string|nil
---@return boolean, string, table|nil
function M.process_handshake(request, expected_auth_token)
  if not M.is_websocket_endpoint(request) then
    return false, M.create_error_response(404, "WebSocket endpoint not found"), nil
  end

  local valid, headers_or_error = M.validate_upgrade_request(request, expected_auth_token)
  if not valid then
    return false, M.create_error_response(400, "Bad WebSocket upgrade request: " .. tostring(headers_or_error)), nil
  end

  local headers = headers_or_error
  return true, M.create_handshake_response(headers["sec-websocket-key"]), headers
end

---@param buffer string
---@return boolean, string|nil, string
function M.extract_http_request(buffer)
  local header_end = buffer:find("\r\n\r\n")
  if not header_end then
    return false, nil, buffer
  end

  return true, buffer:sub(1, header_end + 3), buffer:sub(header_end + 4)
end

return M
