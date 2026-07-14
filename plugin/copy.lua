if vim.fn.has("nvim-0.8.0") ~= 1 then
  vim.api.nvim_err_writeln("copy.nvim requires Neovim >= 0.8.0")
  return
end

if vim.g.loaded_copy then
  return
end
vim.g.loaded_copy = 1

if vim.g.copy_auto_setup then
  vim.defer_fn(function()
    require("copy").setup(vim.g.copy_auto_setup)
  end, 0)
end
