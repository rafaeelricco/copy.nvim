--- Utility helpers for the WebSocket transport.
local M = {}

local ok_bit, bit_module = pcall(require, "bit")
local bit = ok_bit and bit_module or bit32

local BASE64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

---@param data string
---@return string
function M.base64_encode(data)
  local result = {}
  for index = 1, #data, 3 do
    local b1 = data:byte(index) or 0
    local b2 = data:byte(index + 1) or 0
    local b3 = data:byte(index + 2) or 0
    local n = bit.bor(bit.lshift(b1, 16), bit.lshift(b2, 8), b3)

    local c1 = bit.rshift(n, 18) + 1
    local c2 = bit.band(bit.rshift(n, 12), 0x3f) + 1
    local c3 = bit.band(bit.rshift(n, 6), 0x3f) + 1
    local c4 = bit.band(n, 0x3f) + 1

    table.insert(result, BASE64:sub(c1, c1))
    table.insert(result, BASE64:sub(c2, c2))
    table.insert(result, index + 1 <= #data and BASE64:sub(c3, c3) or "=")
    table.insert(result, index + 2 <= #data and BASE64:sub(c4, c4) or "=")
  end
  return table.concat(result)
end

---@param value number
---@return string
local function uint32_to_bytes(value)
  return string.char(
    bit.band(bit.rshift(value, 24), 0xff),
    bit.band(bit.rshift(value, 16), 0xff),
    bit.band(bit.rshift(value, 8), 0xff),
    bit.band(value, 0xff)
  )
end

---@param data string
---@return string
function M.sha1(data)
  local bytes = { data:byte(1, #data) }
  local bit_len = #data * 8
  table.insert(bytes, 0x80)
  while (#bytes % 64) ~= 56 do
    table.insert(bytes, 0)
  end
  for _ = 1, 4 do
    table.insert(bytes, 0)
  end
  table.insert(bytes, bit.band(bit.rshift(bit_len, 24), 0xff))
  table.insert(bytes, bit.band(bit.rshift(bit_len, 16), 0xff))
  table.insert(bytes, bit.band(bit.rshift(bit_len, 8), 0xff))
  table.insert(bytes, bit.band(bit_len, 0xff))

  local h0 = 0x67452301
  local h1 = 0xefcdab89
  local h2 = 0x98badcfe
  local h3 = 0x10325476
  local h4 = 0xc3d2e1f0

  local function rol(value, amount)
    return bit.bor(bit.lshift(value, amount), bit.rshift(value, 32 - amount))
  end

  for chunk = 1, #bytes, 64 do
    local w = {}
    for index = 0, 15 do
      local offset = chunk + index * 4
      w[index] = bit.bor(
        bit.lshift(bytes[offset], 24),
        bit.lshift(bytes[offset + 1], 16),
        bit.lshift(bytes[offset + 2], 8),
        bytes[offset + 3]
      )
    end
    for index = 16, 79 do
      w[index] = rol(bit.bxor(w[index - 3], w[index - 8], w[index - 14], w[index - 16]), 1)
    end

    local a = h0
    local b = h1
    local c = h2
    local d = h3
    local e = h4

    for index = 0, 79 do
      local f
      local k
      if index < 20 then
        f = bit.bor(bit.band(b, c), bit.band(bit.bnot(b), d))
        k = 0x5a827999
      elseif index < 40 then
        f = bit.bxor(b, c, d)
        k = 0x6ed9eba1
      elseif index < 60 then
        f = bit.bor(bit.band(b, c), bit.band(b, d), bit.band(c, d))
        k = 0x8f1bbcdc
      else
        f = bit.bxor(b, c, d)
        k = 0xca62c1d6
      end

      local temp = bit.band(rol(a, 5) + f + e + k + w[index], 0xffffffff)
      e = d
      d = c
      c = rol(b, 30)
      b = a
      a = temp
    end

    h0 = bit.band(h0 + a, 0xffffffff)
    h1 = bit.band(h1 + b, 0xffffffff)
    h2 = bit.band(h2 + c, 0xffffffff)
    h3 = bit.band(h3 + d, 0xffffffff)
    h4 = bit.band(h4 + e, 0xffffffff)
  end

  return uint32_to_bytes(h0) .. uint32_to_bytes(h1) .. uint32_to_bytes(h2) .. uint32_to_bytes(h3) .. uint32_to_bytes(h4)
end

---@param key string
---@return string
function M.generate_accept_key(key)
  return M.base64_encode(M.sha1(key .. "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"))
end

---@param request string
---@return table
function M.parse_http_headers(request)
  local headers = {}
  for line in request:gmatch("([^\r\n]+)") do
    local name, value = line:match("^([^:]+):%s*(.+)$")
    if name and value then
      headers[name:lower()] = value
    end
  end
  return headers
end

---@param bytes string
---@return number
function M.bytes_to_uint16(bytes)
  local b1, b2 = bytes:byte(1, 2)
  return b1 * 256 + b2
end

---@param bytes string
---@return number
function M.bytes_to_uint64(bytes)
  local value = 0
  for index = 1, #bytes do
    value = value * 256 + bytes:byte(index)
  end
  return value
end

---@param value number
---@return string
function M.uint16_to_bytes(value)
  return string.char(bit.band(bit.rshift(value, 8), 0xff), bit.band(value, 0xff))
end

---@param value number
---@return string
function M.uint64_to_bytes(value)
  local bytes = {}
  for index = 7, 0, -1 do
    table.insert(bytes, string.char(bit.band(math.floor(value / (2 ^ (index * 8))), 0xff)))
  end
  return table.concat(bytes)
end

---@param payload string
---@param mask string
---@return string
function M.apply_mask(payload, mask)
  local result = {}
  for index = 1, #payload do
    local mask_byte = mask:byte(((index - 1) % 4) + 1)
    result[index] = string.char(bit.bxor(payload:byte(index), mask_byte))
  end
  return table.concat(result)
end

---@param payload string
---@return boolean
function M.is_valid_utf8(payload)
  if vim and vim.str_utfindex then
    return pcall(vim.str_utfindex, payload)
  end
  return true
end

return M
