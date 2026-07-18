describe("editor context", function()
  local editor
  local ns
  local test_file
  local test_root
  local original_cwd

  before_each(function()
    package.loaded["copy.editor"] = nil
    editor = require("copy.editor")
    ns = vim.api.nvim_create_namespace("copy-nvim-test")
    original_cwd = vim.fn.getcwd()
    test_root = vim.fn.tempname()
    vim.fn.mkdir(test_root .. "/docs/guides", "p")
    local raw_test_file = test_root .. "/docs/guides/onboarding-manager.md"
    vim.fn.writefile({ "local value = 1", "print(value)", "return value" }, raw_test_file)
    test_file = vim.fn.resolve(raw_test_file)
    vim.cmd("cd " .. vim.fn.fnameescape(test_root))
    vim.cmd("edit " .. vim.fn.fnameescape(test_file))
  end)

  after_each(function()
    vim.diagnostic.reset(ns)
    for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
      if vim.api.nvim_buf_is_loaded(bufnr) then
        pcall(vim.api.nvim_buf_delete, bufnr, { force = true })
      end
    end
    vim.cmd("enew!")
    vim.cmd("cd " .. vim.fn.fnameescape(original_cwd))
    vim.fn.delete(test_root, "rf")
  end)

  it("returns current selection text with file path and line range", function()
    vim.fn.setpos("'<", { 0, 1, 1, 0 })
    vim.fn.setpos("'>", { 0, 1, 5, 0 })

    local result = editor.get_current_selection()

    assert.equals("local", result.text)
    assert.equals(test_file, result.file_path)
    assert.equals(1, result.start.line)
    assert.equals(1, result.start.column)
    assert.equals(1, result["end"].line)
    assert.equals(5, result["end"].column)
  end)

  it("returns current buffer text and metadata", function()
    vim.bo.filetype = "lua"
    local result = editor.get_current_buffer()

    assert.equals(test_file, result.file_path)
    assert.equals("lua", result.filetype)
    assert.equals("local value = 1\nprint(value)\nreturn value", result.text)
    assert.is_false(result.modified)
  end)

  it("returns loaded listed buffers without full text", function()
    local result = editor.get_open_buffers()

    assert.is_table(result)
    assert.is_not_nil(result[1])
    assert.equals(nil, result[1].text)
  end)

  it("normalizes diagnostics to 1-based line and column positions", function()
    vim.diagnostic.set(ns, 0, {
      {
        lnum = 0,
        col = 6,
        end_lnum = 0,
        end_col = 11,
        severity = vim.diagnostic.severity.WARN,
        message = "test diagnostic",
        source = "copy-test",
      },
    })

    local result = editor.get_diagnostics()

    assert.equals("WARN", result[1].severity)
    assert.equals(1, result[1].start.line)
    assert.equals(7, result[1].start.column)
    assert.equals("test diagnostic", result[1].message)
  end)

  it("dedupes workspace folders", function()
    local result = editor._dedupe_paths({ "/a", "/b", "/a", "", "/c" })

    assert.equals(3, #result)
    assert.equals("/a", result[1])
    assert.equals("/b", result[2])
    assert.equals("/c", result[3])
  end)

  it("formats a multiline selection reference relative to cwd", function()
    local result = editor.get_selection_reference({ bufnr = 0, line1 = 1, line2 = 2, range = 2 })

    assert.equals("@docs/guides/onboarding-manager.md#L1-2", result.reference)
    assert.equals("docs/guides/onboarding-manager.md", result.relative_path)
    assert.equals(1, result.start.line)
    assert.equals(2, result["end"].line)
  end)

  it("formats a single-line selection reference", function()
    local result = editor.get_selection_reference({ bufnr = 0, line1 = 2, line2 = 2, range = 1 })

    assert.equals("@docs/guides/onboarding-manager.md#L2", result.reference)
  end)

  it("normalizes reversed selection reference ranges", function()
    local result = editor.get_selection_reference({ bufnr = 0, line1 = 3, line2 = 1, range = 2 })

    assert.equals("@docs/guides/onboarding-manager.md#L1-3", result.reference)
  end)

  it("rejects selection references without an explicit range", function()
    local result, err = editor.get_selection_reference({ bufnr = 0, line1 = 1, line2 = 1, range = 0 })

    assert.is_nil(result)
    assert.is_string(err)
  end)

  it("rejects unnamed buffers for selection references", function()
    vim.cmd("enew!")
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "unsaved" })
    vim.bo.modified = false

    local result, err = editor.get_selection_reference({ bufnr = 0, line1 = 1, line2 = 1, range = 1 })

    assert.is_nil(result)
    assert.is_string(err)
  end)

  it("rejects modified buffers for selection references", function()
    vim.api.nvim_buf_set_lines(0, 0, 1, false, { "changed" })

    local result, err = editor.get_selection_reference({ bufnr = 0, line1 = 1, line2 = 1, range = 1 })

    assert.is_nil(result)
    assert.is_string(err)
  end)

  it("rejects files outside cwd for selection references", function()
    local outside_root = vim.fn.tempname()
    vim.fn.mkdir(outside_root, "p")
    local outside_file = outside_root .. "/outside.md"
    vim.fn.writefile({ "outside" }, outside_file)
    vim.cmd("edit " .. vim.fn.fnameescape(outside_file))

    local result, err = editor.get_selection_reference({ bufnr = 0, line1 = 1, line2 = 1, range = 1 })

    assert.is_nil(result)
    assert.is_string(err)
    vim.fn.delete(outside_root, "rf")
  end)

  it("treats backslash paths as under cwd and emits forward slashes", function()
    local rel = editor._relative_under_cwd("C:\\proj", "C:\\proj\\docs\\guides\\a.md")
    assert.equals("docs/guides/a.md", rel)
  end)

  it("rejects paths outside cwd when separators differ", function()
    local rel = editor._relative_under_cwd("C:\\proj", "C:\\other\\a.md")
    assert.is_nil(rel)
  end)

  it("matches drive letter case on Windows only", function()
    local rel = editor._relative_under_cwd("C:/proj", "c:/proj/a.md")
    if vim.fn.has("win32") == 1 or vim.fn.has("win64") == 1 then
      assert.equals("a.md", rel)
    else
      assert.is_nil(rel)
    end
  end)
end)
