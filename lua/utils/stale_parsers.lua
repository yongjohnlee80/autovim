-- Parsers that are older than the queries beside them, built again.
--
-- nvim-treesitter's queries are links into its checkout, so they are new the
-- moment the plugin is updated. Its parsers are built afterwards, in the
-- background: `:Lazy update` has long said it is done. A Neovim that is closed
-- before the end, or a headless `+Lazy! sync +qa`, leaves old parsers beside new
-- queries, and nothing builds them later: the next update looks at the plugin,
-- which is new. What is seen is an error at each use ("Query error … Impossible
-- pattern", "Invalid node type"): with the `vim` parser, at every `:` in the
-- command line.
--
-- So each start compares what is installed with what the checkout asks for, by
-- the revision nvim-treesitter itself writes down, and builds what differs.

local M = {}

-- Each job is a C compiler; nvim-treesitter's own default is 100 at once.
local JOBS = 2

local function read(path)
  local f = io.open(path, "r")
  if not f then
    return nil
  end
  local text = f:read("*a")
  f:close()
  return vim.trim(text)
end

-- The installed languages whose parser is not of the revision the checkout asks for.
function M.stale()
  local ok, config = pcall(require, "nvim-treesitter.config")
  local ok_parsers, parsers = pcall(require, "nvim-treesitter.parsers")
  if not (ok and ok_parsers and config.get_install_dir) then
    return {}
  end
  -- The user's own changes to the table (a parser pinned to a revision, say), as update() applies them.
  pcall(vim.api.nvim_exec_autocmds, "User", { pattern = "TSUpdate" })
  local built, info = config.get_install_dir("parser"), config.get_install_dir("parser-info")
  local langs = {}
  for name in vim.fs.dir(built) do
    local lang = name:match("^(.+)%.so$")
    local want = lang and parsers[lang] and vim.tbl_get(parsers[lang], "install_info", "revision")
    -- update() leaves out tier 4, the unsupported ones
    if want and parsers[lang].tier ~= 4 and read(vim.fs.joinpath(info, lang .. ".revision")) ~= want then
      langs[#langs + 1] = lang
    end
  end
  table.sort(langs)
  return langs
end

-- In the background, once the UI is up. Says nothing when there is nothing to do.
function M.repair()
  local langs = M.stale()
  if #langs == 0 then
    return
  end
  local function say(text, level)
    vim.schedule(function()
      vim.notify(text, level, { title = "Treesitter parsers" })
    end)
  end
  local names = table.concat(langs, ", ")
  for _, tool in ipairs({ "tree-sitter", "curl", "tar" }) do
    if vim.fn.executable(tool) == 0 then
      return say(("Older than their queries: %s. Building them needs `%s`."):format(names, tool), vim.log.levels.WARN)
    end
  end
  say("Building again, older than their queries: " .. names, vim.log.levels.INFO)
  require("nvim-treesitter").update(langs, { max_jobs = JOBS }):await(function()
    vim.schedule(function()
      local left = M.stale()
      if #left > 0 then
        say(("Not built: %s. `:TSUpdate` tries again, `:TSLog` says why."):format(table.concat(left, ", ")), vim.log.levels.WARN)
      else
        -- a parser this Neovim has used already stays the old one until it ends
        say("Built. Restart Neovim if highlighting or the command line still shows an error.", vim.log.levels.INFO)
      end
    end)
  end)
end

-- For a headless run (update.sh): returns when they are built, or after the given time.
function M.wait(ms)
  local langs = M.stale()
  if #langs > 0 then
    pcall(function()
      require("nvim-treesitter").update(langs, { max_jobs = JOBS }):wait(ms or 300000)
    end)
  end
  return M.stale()
end

return M
