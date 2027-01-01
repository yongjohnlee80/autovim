-- Parsers left older than their queries by an update that was cut short are built
-- again at the next start (utils/stale_parsers.lua). `init` alone: LazyVim's own
-- `build` and `config` for the plugin stay as they are.
return {
  {
    "nvim-treesitter/nvim-treesitter",
    init = function()
      vim.api.nvim_create_autocmd("User", {
        group = vim.api.nvim_create_augroup("AutovimStaleParsers", { clear = true }),
        pattern = "VeryLazy",
        once = true,
        callback = function()
          if #vim.api.nvim_list_uis() == 0 then
            return -- headless: nobody waits for a build, and quitting would cut it short
          end
          vim.defer_fn(function()
            require("utils.stale_parsers").repair()
          end, 500)
        end,
      })
    end,
  },
}
