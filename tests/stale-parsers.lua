-- utils.stale_parsers — parsers left older than their queries are built again
-- at the next start (2027-01-01: an error at every `:` after an update whose
-- Neovim was closed before its parsers were built).
--
-- Run headless:  nvim --headless -u NONE -l tests/stale-parsers.lua
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
package.path = root .. "/lua/?.lua;" .. package.path

local pass, fail = 0, 0
local function ok(name, cond, got)
  if cond then
    pass = pass + 1
  else
    fail = fail + 1
    io.stdout:write(("  FAIL %s (got %s)\n"):format(name, vim.inspect(got)))
  end
end

local dir = vim.fn.tempname()
vim.fn.mkdir(dir .. "/parser", "p")
vim.fn.mkdir(dir .. "/parser-info", "p")
local function write(path, text)
  local f = assert(io.open(dir .. "/" .. path, "w"))
  f:write(text)
  f:close()
end
local function installed(lang, revision)
  write("parser/" .. lang .. ".so", "")
  if revision then
    write("parser-info/" .. lang .. ".revision", revision)
  end
end

-- a stand-in nvim-treesitter: update() writes the revisions of what "builds"
local asked, refuses, parsers = nil, {}, {
  vim = { install_info = { revision = "new" } },
  lua = { install_info = { revision = "same" } },
  sql = { install_info = { revision = "new" } },
  rust = { install_info = { revision = "new" } },
  plain = { install_info = {} },
}
package.loaded["nvim-treesitter.config"] = { get_install_dir = function(d) return dir .. "/" .. d end }
package.loaded["nvim-treesitter.parsers"] = parsers
package.loaded["nvim-treesitter"] = {
  update = function(langs, opts)
    asked = { langs = langs, opts = opts }
    local function run()
      for _, l in ipairs(langs) do
        if not refuses[l] then
          write("parser-info/" .. l .. ".revision", parsers[l].install_info.revision)
        end
      end
    end
    return { await = function(_, cb) run() cb() end, wait = function() run() end }
  end,
}
local said = {}
vim.notify = function(text, level) said[#said + 1] = { text = text, level = level } end
local S
local has_tools = true
vim.fn.executable = function() return has_tools and 1 or 0 end
local function repair()
  asked, said = nil, {}
  S.repair()
  vim.wait(200, function() return #said >= 2 end, 5)
end

S = require("utils.stale_parsers")
installed("lua", "same\n")
installed("plain")
installed("foreign", "x") -- not one of nvim-treesitter's
ok("[1] nothing is stale: a newline at the end, no revision asked, a parser it doesn't know", #S.stale() == 0, S.stale())
repair()
ok("[2] nothing to do: nothing is built and nothing said", asked == nil and #said == 0, { asked, said })

installed("vim", "old")
installed("sql") -- built, and its revision never written
ok("[3] an old one and one without a revision are stale, and rust, not installed, is not",
  vim.deep_equal(S.stale(), { "sql", "vim" }), S.stale())

has_tools = false
repair()
ok("[4] without the tools nothing is tried, and it says what is missing",
  asked == nil and #said == 1 and said[1].level == vim.log.levels.WARN and said[1].text:find("tree-sitter", 1, true), said)
has_tools = true

refuses.sql = true
repair()
ok("[5] exactly the stale ones are built, few at a time",
  asked and vim.deep_equal(asked.langs, { "sql", "vim" }) and asked.opts.max_jobs <= 4, asked)
ok("[6] one that fails is named, the one that was built is not",
  #said == 2 and said[2].level == vim.log.levels.WARN and said[2].text:find("sql", 1, true) and not said[2].text:find("vim", 1, true), said)

refuses = {}
repair()
ok("[7] the next start builds what was left, and says to restart",
  vim.deep_equal(asked and asked.langs, { "sql" }) and #S.stale() == 0 and said[2] and said[2].text:find("Restart", 1, true), { asked, said })

installed("vim", "old")
ok("[8] a headless run waits, and has none left", #S.wait(10) == 0, S.stale())
package.loaded["nvim-treesitter"].update = function() error("no") end
installed("vim", "old")
ok("[9] a build that raises leaves it stale and raises nothing", vim.deep_equal(S.wait(10), { "vim" }), S.stale())

-- what the user pins is what is wanted, and what nvim-treesitter gave up is left alone: named, either would
-- be said at every start for ever
vim.api.nvim_create_autocmd("User", { pattern = "TSUpdate", callback = function() parsers.vim.install_info.revision = "old" end })
ok("[10] a parser the user has pinned to the revision that is there", #S.stale() == 0, S.stale())
installed("rust", "old")
parsers.rust.tier = 4
ok("[11] one that is no longer supported", #S.stale() == 0, S.stale())
parsers.rust.tier = 1
ok("[12] the same, supported", vim.deep_equal(S.stale(), { "rust" }), S.stale())

package.loaded["nvim-treesitter.config"] = nil
package.preload["nvim-treesitter.config"] = function() error("absent") end
ok("[13] without nvim-treesitter nothing is stale", #S.stale() == 0, S.stale())

vim.fn.delete(dir, "rf")
io.stdout:write(string.format("\n%d passed, %d failed\n", pass, fail))
os.exit(fail > 0 and 1 or 0)
