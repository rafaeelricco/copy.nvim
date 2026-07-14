describe("send selection", function()
  local copy
  local test_file
  local test_root
  local original_cwd

  before_each(function()
    for key in pairs(package.loaded) do
      if key:match("^copy") then
        package.loaded[key] = nil
      end
    end

    original_cwd = vim.fn.getcwd()
    copy = require("copy")
    test_root = vim.fn.tempname()
    vim.fn.mkdir(test_root .. "/docs/guides", "p")
    test_file = test_root .. "/docs/guides/onboarding-manager.md"
    vim.fn.writefile({ "one", "two", "three" }, test_file)
    vim.cmd("cd " .. vim.fn.fnameescape(test_root))
    vim.cmd("edit " .. vim.fn.fnameescape(test_file))
    vim.fn.setreg('"', "")
  end)

  after_each(function()
    pcall(vim.keymap.del, "x", "<leader>as")
    for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
      if vim.api.nvim_buf_is_loaded(bufnr) then
        pcall(vim.api.nvim_buf_delete, bufnr, { force = true })
      end
    end
    vim.cmd("enew!")
    vim.cmd("cd " .. vim.fn.fnameescape(original_cwd))
    vim.fn.delete(test_root, "rf")
  end)

  it("copies the ranged selection reference from the command path", function()
    copy.setup({ auto_start = false, send = { register = '"' } })

    vim.cmd("1,2CopySendSelection")

    assert.equals("@docs/guides/onboarding-manager.md#L1-2", vim.fn.getreg('"'))
  end)

  it("does not copy stale context without an explicit range", function()
    copy.setup({ auto_start = false, send = { register = '"' } })
    vim.fn.setreg('"', "old")

    vim.cmd("CopySendSelection")

    assert.equals("old", vim.fn.getreg('"'))
  end)

  it("registers the default visual keymap", function()
    copy.setup({ auto_start = false, send = { register = '"' } })

    local mapping = vim.fn.maparg("<leader>as", "x", false, true)

    assert.equals("Copy selected range as @file#L ref", mapping.desc)
  end)

  it("removes the owned visual keymap when disabled", function()
    copy.setup({ auto_start = false, send = { register = '"' } })
    copy.setup({ auto_start = false, send = { keymap = false, register = '"' } })

    assert.equals("", vim.fn.maparg("<leader>as", "x"))
  end)
end)
