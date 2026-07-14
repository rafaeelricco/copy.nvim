--- WebSocket frame encoding and decoding.
local utils = require("copy.server.utils")

local M = {}

M.OPCODE = {
  CONTINUATION = 0x0,
  TEXT = 0x1,
  BINARY = 0x2,
  CLOSE = 0x8,
  PING = 0x9,
  PONG = 0xa,
}

---@param data string
---@return table|nil, number
function M.parse_frame(data)
  if type(data) ~= "string" or #data < 2 then
    return nil, 0
  end

  local pos = 1
  local byte1 = data:byte(pos)
  local byte2 = data:byte(pos + 1)
  pos = pos + 2

  local fin = math.floor(byte1 / 128) == 1
  local opcode = byte1 % 16
  local masked = math.floor(byte2 / 128) == 1
  local payload_len = byte2 % 128
  local valid_opcodes = {
    [M.OPCODE.CONTINUATION] = true,
    [M.OPCODE.TEXT] = true,
    [M.OPCODE.BINARY] = true,
    [M.OPCODE.CLOSE] = true,
    [M.OPCODE.PING] = true,
    [M.OPCODE.PONG] = true,
  }

  if not valid_opcodes[opcode] then
    return nil, 0
  end

  local actual_payload_len = payload_len
  if payload_len == 126 then
    if #data < pos + 1 then
      return nil, 0
    end
    actual_payload_len = utils.bytes_to_uint16(data:sub(pos, pos + 1))
    pos = pos + 2
  elseif payload_len == 127 then
    if #data < pos + 7 then
      return nil, 0
    end
    actual_payload_len = utils.bytes_to_uint64(data:sub(pos, pos + 7))
    pos = pos + 8
    if actual_payload_len > 100 * 1024 * 1024 then
      return nil, 0
    end
  end

  local mask = nil
  if masked then
    if #data < pos + 3 then
      return nil, 0
    end
    mask = data:sub(pos, pos + 3)
    pos = pos + 4
  end

  if #data < pos + actual_payload_len - 1 then
    return nil, 0
  end

  local payload = data:sub(pos, pos + actual_payload_len - 1)
  pos = pos + actual_payload_len
  if masked and mask then
    payload = utils.apply_mask(payload, mask)
  end

  if opcode == M.OPCODE.TEXT and not utils.is_valid_utf8(payload) then
    return nil, 0
  end

  return {
    fin = fin,
    opcode = opcode,
    masked = masked,
    payload_length = actual_payload_len,
    mask = mask,
    payload = payload,
  }, pos - 1
end

---@param opcode number
---@param payload string
---@param fin boolean|nil
---@param masked boolean|nil
---@return string
function M.create_frame(opcode, payload, fin, masked)
  fin = fin ~= false
  masked = masked == true

  local frame_data = {}
  local first_byte = opcode
  if fin then
    first_byte = first_byte + 128
  end
  table.insert(frame_data, string.char(first_byte))

  local payload_len = #payload
  local second_byte = masked and 128 or 0
  if payload_len < 126 then
    table.insert(frame_data, string.char(second_byte + payload_len))
  elseif payload_len < 65536 then
    table.insert(frame_data, string.char(second_byte + 126))
    table.insert(frame_data, utils.uint16_to_bytes(payload_len))
  else
    table.insert(frame_data, string.char(second_byte + 127))
    table.insert(frame_data, utils.uint64_to_bytes(payload_len))
  end

  if masked then
    local mask = string.char(math.random(0, 255), math.random(0, 255), math.random(0, 255), math.random(0, 255))
    table.insert(frame_data, mask)
    payload = utils.apply_mask(payload, mask)
  end

  table.insert(frame_data, payload)
  return table.concat(frame_data)
end

---@param text string
---@return string
function M.create_text_frame(text)
  return M.create_frame(M.OPCODE.TEXT, text, true, false)
end

---@param code number|nil
---@param reason string|nil
---@return string
function M.create_close_frame(code, reason)
  return M.create_frame(M.OPCODE.CLOSE, utils.uint16_to_bytes(code or 1000) .. (reason or ""), true, false)
end

---@param data string|nil
---@return string
function M.create_ping_frame(data)
  return M.create_frame(M.OPCODE.PING, data or "", true, false)
end

---@param data string|nil
---@return string
function M.create_pong_frame(data)
  return M.create_frame(M.OPCODE.PONG, data or "", true, false)
end

return M
