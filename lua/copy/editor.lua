--- Editor context methods exposed through the local bridge.
local M = {}

---@param bufnr number
---@param name string
---@return any
local function get_buf_option(bufnr, name)
  local ok, value = pcall(vim.api.nvim_get_option_value, name, { buf = bufnr })
  if ok then
    return value
  end
  return vim.api.nvim_buf_get_option(bufnr, name)
end

---@param uri string
---@return string
local function uri_to_path(uri)
  if vim.uri_to_fname then
    local ok, path = pcall(vim.uri_to_fname, uri)
    if ok then
      return path
    end
  end
  if uri:sub(1, 7) == "file://" then
    return uri:sub(8)
  end
  return uri
end

---@param paths string[]
---@return string[]
function M._dedupe_paths(paths)
  local seen = {}
  local result = {}
  for _, path in ipairs(paths) do
    if type(path) == "string" and path ~= "" and not seen[path] then
      seen[path] = true
      table.insert(result, path)
    end
  end
  return result
end

---@return table[]
local function get_lsp_clients()
  if vim.lsp then
    if vim.lsp.get_clients then
      return vim.lsp.get_clients()
    elseif vim.lsp.get_active_clients then
      return vim.lsp.get_active_clients()
    end
  end
  return {}
end

---@return string[]
function M.get_workspace_folders()
  local folders = { vim.fn.getcwd() }

  for _, client in pairs(get_lsp_clients()) do
    if client.config and client.config.workspace_folders then
      for _, workspace in ipairs(client.config.workspace_folders) do
        local path = workspace.name or workspace.uri
        if path then
          table.insert(folders, uri_to_path(path))
        end
      end
    end
  end

  return M._dedupe_paths(folders)
end

---@param bufnr number
---@return string
local function buffer_text(bufnr)
  return table.concat(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), "\n")
end

---@return table
function M.get_current_buffer()
  local bufnr = vim.api.nvim_get_current_buf()
  return {
    bufnr = bufnr,
    file_path = vim.api.nvim_buf_get_name(bufnr),
    filetype = get_buf_option(bufnr, "filetype"),
    modified = get_buf_option(bufnr, "modified"),
    text = buffer_text(bufnr),
  }
end

---@return table[]
function M.get_open_buffers()
  local buffers = {}

  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(bufnr) and get_buf_option(bufnr, "buflisted") then
      table.insert(buffers, {
        bufnr = bufnr,
        file_path = vim.api.nvim_buf_get_name(bufnr),
        filetype = get_buf_option(bufnr, "filetype"),
        modified = get_buf_option(bufnr, "modified"),
      })
    end
  end

  return buffers
end

---@param bufnr number
---@param start_pos number[]
---@param end_pos number[]
---@return number, number, number, number
local function normalize_range(bufnr, start_pos, end_pos)
  local start_line = start_pos[1]
  local start_col = start_pos[2]
  local end_line = end_pos[1]
  local end_col = end_pos[2]

  if start_line > end_line or (start_line == end_line and start_col > end_col) then
    start_line, end_line = end_line, start_line
    start_col, end_col = end_col, start_col
  end

  local mode = vim.fn.mode()
  if mode == "V" then
    start_col = 0
    local line = vim.api.nvim_buf_get_lines(bufnr, end_line - 1, end_line, false)[1] or ""
    end_col = #line
  end

  return start_line, start_col, end_line, end_col
end

---@param path string
---@return string
local function absolute_path(path)
  return vim.fn.fnamemodify(path, ":p")
end

---@param path string
---@return string
local function real_path(path)
  local uv = vim.uv or vim.loop
  local resolved = uv.fs_realpath(path)
  if resolved then
    return resolved
  end
  return vim.fn.resolve(absolute_path(path))
end

---@param path string
---@return string
local function normalize_slashes(path)
  return (path:gsub("\\", "/"))
end

---@return boolean
local function is_windows()
  return vim.fn.has("win32") == 1 or vim.fn.has("win64") == 1
end

---@param path string
---@return string
local function path_for_compare(path)
  local normalized = normalize_slashes(path)
  if is_windows() then
    return normalized:lower()
  end
  return normalized
end

---Return path of file relative to cwd, or nil if outside. Always uses `/`.
---@param cwd_path string already-resolved absolute cwd
---@param absolute_file_path string already-resolved absolute file path
---@return string|nil
function M._relative_under_cwd(cwd_path, absolute_file_path)
  local cwd_norm = normalize_slashes(cwd_path)
  local file_norm = normalize_slashes(absolute_file_path)
  local cwd_prefix = path_for_compare(cwd_norm)
  if cwd_prefix:sub(-1) ~= "/" then
    cwd_prefix = cwd_prefix .. "/"
  end

  local file_compare = path_for_compare(file_norm)
  if file_compare:sub(1, #cwd_prefix) ~= cwd_prefix then
    return nil
  end

  local display_prefix = cwd_norm
  if display_prefix:sub(-1) ~= "/" then
    display_prefix = display_prefix .. "/"
  end
  return file_norm:sub(#display_prefix + 1)
end

---@param cwd string
---@param file_path string
---@return string|nil
local function cwd_relative_path(cwd, file_path)
  return M._relative_under_cwd(real_path(cwd), real_path(file_path))
end

---@param start_line number
---@param end_line number
---@return string
local function line_suffix(start_line, end_line)
  if start_line == end_line then
    return "#L" .. tostring(start_line)
  end
  return "#L" .. tostring(start_line) .. "-" .. tostring(end_line)
end

---@param opts table
---@return table|nil, string|nil
function M.get_selection_reference(opts)
  opts = opts or {}

  if not opts.range or opts.range == 0 then
    return nil, "CopySendSelection requires an explicit line range"
  end

  local bufnr = opts.bufnr or vim.api.nvim_get_current_buf()
  local file_path = vim.api.nvim_buf_get_name(bufnr)
  if file_path == "" then
    return nil, "Cannot copy an unnamed buffer as a file reference"
  end

  if get_buf_option(bufnr, "modified") then
    return nil, "Save the buffer before copying a file reference"
  end

  file_path = absolute_path(file_path)
  if vim.fn.filereadable(file_path) ~= 1 then
    return nil, "Save the buffer before copying a file reference"
  end

  local line1 = tonumber(opts.line1)
  local line2 = tonumber(opts.line2)
  if not line1 or not line2 then
    return nil, "CopySendSelection requires valid line numbers"
  end

  local start_line = math.min(line1, line2)
  local end_line = math.max(line1, line2)
  local line_count = vim.api.nvim_buf_line_count(bufnr)
  if start_line < 1 or end_line > line_count then
    return nil, "CopySendSelection range is outside the current buffer"
  end

  local relative_path = cwd_relative_path(vim.fn.getcwd(), file_path)
  if not relative_path then
    return nil, "Cannot copy files outside the current working directory"
  end

  return {
    reference = "@" .. relative_path .. line_suffix(start_line, end_line),
    file_path = file_path,
    relative_path = relative_path,
    start = { line = start_line },
    ["end"] = { line = end_line },
  }, nil
end

---@return table
function M.get_current_selection()
  local bufnr = vim.api.nvim_get_current_buf()
  local start_pos = vim.api.nvim_buf_get_mark(bufnr, "<")
  local end_pos = vim.api.nvim_buf_get_mark(bufnr, ">")

  if start_pos[1] == 0 or end_pos[1] == 0 then
    return {
      text = "",
      file_path = vim.api.nvim_buf_get_name(bufnr),
      start = vim.NIL,
      ["end"] = vim.NIL,
      mode = vim.fn.mode(),
    }
  end

  local start_line, start_col, end_line, end_col = normalize_range(bufnr, start_pos, end_pos)
  local text = vim.api.nvim_buf_get_text(bufnr, start_line - 1, start_col, end_line - 1, end_col + 1, {})

  return {
    text = table.concat(text, "\n"),
    file_path = vim.api.nvim_buf_get_name(bufnr),
    start = { line = start_line, column = start_col + 1 },
    ["end"] = { line = end_line, column = end_col + 1 },
    mode = vim.fn.mode(),
  }
end

---@param severity number
---@return string
local function severity_name(severity)
  local names = {
    [vim.diagnostic.severity.ERROR] = "ERROR",
    [vim.diagnostic.severity.WARN] = "WARN",
    [vim.diagnostic.severity.INFO] = "INFO",
    [vim.diagnostic.severity.HINT] = "HINT",
  }
  return names[severity] or tostring(severity)
end

---@return table[]
function M.get_diagnostics()
  local diagnostics = {}

  for _, diagnostic in ipairs(vim.diagnostic.get()) do
    local bufnr = diagnostic.bufnr or 0
    table.insert(diagnostics, {
      bufnr = bufnr,
      file_path = vim.api.nvim_buf_get_name(bufnr),
      message = diagnostic.message,
      source = diagnostic.source,
      code = diagnostic.code,
      severity = severity_name(diagnostic.severity),
      start = {
        line = (diagnostic.lnum or 0) + 1,
        column = (diagnostic.col or 0) + 1,
      },
      ["end"] = {
        line = (diagnostic.end_lnum or diagnostic.lnum or 0) + 1,
        column = (diagnostic.end_col or diagnostic.col or 0) + 1,
      },
    })
  end

  return diagnostics
end

return M
