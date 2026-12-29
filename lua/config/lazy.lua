local lazypath = vim.fn.stdpath("data") .. "/lazy/lazy.nvim"
if not (vim.uv or vim.loop).fs_stat(lazypath) then
  local lazyrepo = "https://github.com/folke/lazy.nvim.git"
  local out = vim.fn.system({ "git", "clone", "--filter=blob:none", "--branch=stable", lazyrepo, lazypath })
  if vim.v.shell_error ~= 0 then
    vim.api.nvim_echo({
      { "Failed to clone lazy.nvim:\n", "ErrorMsg" },
      { out, "WarningMsg" },
      { "\nPress any key to exit..." },
    }, true, {})
    vim.fn.getchar()
    os.exit(1)
  end
end
vim.opt.rtp:prepend(lazypath)

-- AutoVim's own plugins, updated inside their pins before anything is loaded:
-- only in the first Neovim, and only when it is opened on a folder or on
-- nothing (see config.startup_update; AUTOVIM_NO_STARTUP_UPDATE=1 turns it
-- off). Every start first waits for an update another Neovim is making. It
-- never stops a start: what it did, or why not, is kept in
-- vim.g.autovim_startup_update.
--
-- One case starts differently. When another Neovim is still writing the
-- plugin folder and this one could not wait it out (the wait was interrupted
-- with Ctrl-C, or ran out, or it could not be told whether an update is
-- running, or this start's own update, or what it started, still runs),
-- the report says `unresolved`. Loading plugins then would read a folder
-- that may be changing, so this Neovim starts without any, says so, and
-- leaves lazy.nvim alone: an editor with no plugins, for this one session.
-- Why is in vim.g.autovim_startup_update.unresolved.
do
  local ok, report = pcall(function() return require("config.startup_update").at_start() end)
  vim.g.autovim_startup_update = ok and report or { error = tostring(report) }
  if ok and type(report) == "table" and report.unresolved then
    -- one short line: a longer one stops the start at "Press ENTER"
    local update = require("config.startup_update")
    local why = tostring(report.unresolved)
    local own = why == "the update could not be stopped" or why == "what the update started is still running"
    local another = why == "interrupted" or why == "timed out"
    update.say_now(
      own and "AutoVim: started WITHOUT plugins: its own update still runs"
        or another and "AutoVim: started WITHOUT plugins: another Neovim updates them"
        or "AutoVim: started WITHOUT plugins (:messages says why)",
      "WarningMsg",
      true
    )
    -- For a look that could not tell, the whole of it once the editor is up:
    -- the lock's file and the way out, which no short line holds (it is
    -- longer than a line, and is to be read). For the other two the short
    -- line has said it, and nothing more stops the start.
    if not own and not another then
      vim.api.nvim_create_autocmd("VimEnter", {
        once = true,
        callback = function()
          vim.schedule(function() vim.notify(update.why_no_plugins(report), vim.log.levels.WARN) end)
        end,
      })
    end
    return
  end
  -- A start that read the plugin folder on the user's own word, without
  -- knowing whether an update is running, says so once the editor is up.
  if ok and type(report) == "table" and report.read_on_unknown then
    vim.api.nvim_create_autocmd("VimEnter", {
      once = true,
      callback = function()
        vim.schedule(function() vim.notify(require("config.startup_update").why_read_on(report), vim.log.levels.WARN) end)
      end,
    })
  end
end

-- User-owned plugin overrides (NvChad-style). When the user has
-- placed any spec files under `lua/custom/plugins/`, lazy.nvim
-- imports them AFTER the stock specs above, so its by-name spec
-- merging applies: a user spec sharing the repo name of a stock
-- one merges its `opts` / `keys` / `enabled` / `dependencies` on
-- top. New plugins added by the user just slot in.
--
-- The `lua/custom/` tree is gitignored (see `.gitignore`); the
-- installer scaffolds it from `docs/custom-example/` on fresh
-- install. `update.sh` / `git pull` never touches it because git
-- doesn't track that subtree.
local _config_dir = vim.fn.stdpath("config")
local _has_custom_plugins =
  vim.fn.isdirectory(_config_dir .. "/lua/custom/plugins") == 1

require("lazy").setup({
  spec = {
    -- add LazyVim and import its plugins
    { "LazyVim/LazyVim", import = "lazyvim.plugins" },
    -- import/override with your plugins
    { import = "plugins" },
    -- user-owned overrides (optional; absent until user opts in)
    _has_custom_plugins and { import = "custom.plugins" } or nil,
  },
  defaults = {
    -- By default, only LazyVim plugins will be lazy-loaded. Your custom plugins will load during startup.
    -- If you know what you're doing, you can set this to `true` to have all your custom plugins lazy-loaded by default.
    lazy = false,
    -- It's recommended to leave version=false for now, since a lot the plugin that support versioning,
    -- have outdated releases, which may break your Neovim install.
    version = false, -- always use the latest git commit
    -- version = "*", -- try installing the latest stable version for plugins that support semver
  },
  install = { colorscheme = { "tokyonight", "habamax" } },
  checker = {
    enabled = true, -- check for plugin updates periodically
    notify = false, -- notify on update
  }, -- automatically check for plugin updates
  performance = {
    rtp = {
      -- disable some rtp plugins
      disabled_plugins = {
        "gzip",
        -- "matchit",
        -- "matchparen",
        "netrwPlugin",
        "tarPlugin",
        "tohtml",
        "tutor",
        "zipPlugin",
      },
    },
  },
})
