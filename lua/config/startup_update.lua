-- AutoVim's own plugins, updated inside their pins when Neovim starts.
--
-- A plugin spec with a caret pin (`version = "^0.4.0"`) says which releases
-- may be installed, but lazy.nvim installs a newer one only when asked
-- (`:Lazy update`). So a release of auto-agents or AutoDoc reached a machine
-- only after someone typed that, in a Neovim that was already running the
-- old code. This module asks instead, once, before lazy.nvim loads anything:
--
--   1. Only in the FIRST Neovim. If another Neovim of this user is running,
--      nothing is checked and nothing is touched: every Neovim shares one
--      plugin folder, and new files under a running session mix old code
--      (already loaded) with new (loaded later).
--   2. Only in a session opened on a folder or on nothing (`nvim`, `nvim .`),
--      with a UI. `nvim file`, a commit message, a headless run, a test: no
--      check, no delay.
--   3. Each pinned plugin's remote is asked for its tags, all at once, with
--      one deadline for all of them (CHECK_TIMEOUT_MS). Offline, slow or
--      refused: that plugin is left as it is, and nothing is said.
--   4. The newest tag inside the pin is chosen as lazy.nvim chooses it (its
--      own semver code). Where the installed commit is another one, a
--      headless Neovim runs `:Lazy update <names>`, which is what `update.sh`
--      has always run: lazy.nvim's own fetch, checkout, build step and lock
--      file. Then this Neovim goes on to load the plugins it finds.
--   5. That headless Neovim loads nothing (quiet_child): no plugin's setup
--      runs in it, so it claims no crew scope, opens no socket and starts no
--      server in the seconds before this Neovim does those things itself.
--
-- What it costs: one round trip to each plugin's remote at that start,
-- about a second in all over SSH. Nothing at any other start.
--
-- To turn it off: AUTOVIM_NO_STARTUP_UPDATE=1 in the environment.
--
-- A plugin is left alone when its spec has no version pin, or names a local
-- folder (`dir`, `dev`), a commit or a tag, or is disabled; a spec under
-- lua/custom/plugins/ counts over the stock one, as it does for lazy.nvim.

local M = {}

M.CHECK_TIMEOUT_MS = 2500 -- every remote together
M.UPDATE_TIMEOUT_MS = 180000 -- the headless `:Lazy update`

-- Seams: the tests give these their own.
M._system = function(cmd, opts, on_exit) return vim.system(cmd, opts, on_exit) end
M._notify = function(msg, level) vim.notify(msg, level, { title = "AutoVim" }) end

local uv = vim.uv or vim.loop

---The environment git is run in: as lazy.nvim runs it, so a remote that would
---ask for a password or a passphrase fails instead of asking.
local function git_env()
  return { GIT_TERMINAL_PROMPT = "0", GIT_SSH_COMMAND = "ssh -oBatchMode=yes" }
end

---Whether this start is one that checks at all: not switched off, not the
---headless Neovim this module itself starts, a UI attached, and opened on a
---folder or on nothing.
---@param o? { env?: table<string,string>, uis?: integer, args?: string[] }
---@return boolean ok, string? why
function M.wanted(o)
  o = o or {}
  local env = o.env or vim.env
  if env.AUTOVIM_NO_STARTUP_UPDATE == "1" then return false, "switched off" end
  if env.AUTOVIM_STARTUP_UPDATE_CHILD == "1" then return false, "the update's own Neovim" end
  local uis = o.uis or #vim.api.nvim_list_uis()
  if uis == 0 then return false, "no UI" end
  local args = o.args or vim.fn.argv()
  for _, a in ipairs(args) do
    if vim.fn.isdirectory(a) ~= 1 then return false, "opened on a file" end
  end
  return true
end

---The other Neovims among pids: every one but this process and its parent
---(the terminal UI of this very session is a Neovim process too).
---@param pids integer[]
---@param self integer
---@param parent integer
---@return integer[]
function M.others(pids, self, parent)
  local out = {}
  for _, p in ipairs(pids) do
    if p ~= self and p ~= parent then out[#out + 1] = p end
  end
  return out
end

---Whether no other Neovim of this user is running. Unknown (no pgrep, an
---error) counts as not alone: the safe answer is to touch nothing.
---@return boolean
function M.alone()
  if vim.fn.executable("pgrep") ~= 1 then return false end
  local name = vim.fn.fnamemodify(vim.v.progpath, ":t")
  local ok, res = pcall(function()
    return M._system({ "pgrep", "-x", "-u", tostring(uv.getuid()), name }, { text = true }):wait(2000)
  end)
  -- pgrep answers 0 with pids, 1 with none: this process is one, so 1 is no answer
  if not ok or not res or res.code ~= 0 then return false end
  local pids = {}
  for line in (res.stdout or ""):gmatch("[^\n]+") do
    pids[#pids + 1] = tonumber(vim.trim(line))
  end
  if #pids == 0 then return false end
  return #M.others(pids, uv.os_getpid(), uv.os_getppid()) == 0
end

---Collect the pinned plugins of a spec tree into out, by name: the last
---spec read for a name counts, field by field, as lazy.nvim merges them.
local function collect(node, out)
  if type(node) ~= "table" then return end
  if type(node[1]) == "string" and node[1]:find("/", 1, true) then
    local name = node.name or node[1]:match("([^/]+)$")
    local p = out[name] or { name = name }
    p.repo = node[1]
    for _, k in ipairs({ "version", "dir", "dev", "commit", "tag", "enabled" }) do
      if node[k] ~= nil then p[k] = node[k] end
    end
    out[name] = p
  end
  for _, v in pairs(node) do
    if type(v) == "table" then collect(v, out) end
  end
end

---The plugins this config pins with a version, each `{ name, repo, version }`,
---sorted by name. Only spec files that say `version` are run (and, under
---lua/custom/plugins/, those that name a plugin already found), so a spec
---file with work of its own to do at load is not run twice.
---@param config_dir string
---@return { name: string, repo: string, version: string }[]
function M.pinned(config_dir)
  local found = {}
  local function read(dir, only_known)
    for _, f in ipairs(vim.fn.glob(dir .. "/*.lua", false, true)) do
      local text = table.concat(vim.fn.readfile(f), "\n")
      local relevant = text:find("version%s*=") ~= nil
      if not relevant and only_known then
        for _, p in pairs(found) do -- a spec over a stock one names its repository
          if text:find('"' .. p.repo .. '"', 1, true) or text:find("'" .. p.repo .. "'", 1, true) then
            relevant = true
            break
          end
        end
      end
      if relevant then
        local chunk = loadfile(f)
        local ok, spec = pcall(function() return chunk and chunk() end)
        if ok then collect(spec, found) end
      end
    end
  end
  read(config_dir .. "/lua/plugins", false)
  read(config_dir .. "/lua/custom/plugins", true)
  local out = {}
  for _, p in pairs(found) do
    local off = p.enabled == false or p.dir ~= nil or p.dev == true or p.commit ~= nil or p.tag ~= nil
    if type(p.version) == "string" and not off then
      out[#out + 1] = { name = p.name, repo = p.repo, version = p.version }
    end
  end
  table.sort(out, function(a, b) return a.name < b.name end)
  return out
end

---The newest tag inside a pin among a remote's tags, and its commit:
---`refs` is what `git ls-remote --tags` printed. An annotated tag is listed
---twice, and its commit is the line that ends `^{}`. The choice is
---lazy.nvim's own (its semver module), so this never asks for an update
---lazy.nvim would not make.
---@param refs string
---@param pin string
---@return { tag: string, commit: string }?
function M.target(refs, pin)
  local Semver = require("lazy.manage.semver")
  local commit = {} ---@type table<string,string>
  for line in refs:gmatch("[^\n]+") do
    local sha, tag = line:match("^(%x+)%s+refs/tags/(.+)$")
    if sha then
      local peeled = tag:match("^(.*)%^{}$")
      if peeled then
        commit[peeled] = sha -- the commit an annotated tag names
      elseif not commit[tag] then
        commit[tag] = sha
      end
    end
  end
  local range = Semver.range(pin)
  local versions = {}
  for tag in pairs(commit) do
    local v = Semver.version(tag)
    if v and range:matches(v) then
      v.tag = tag
      versions[#versions + 1] = v
    end
  end
  local last = Semver.last(versions)
  if not last then return nil end
  return { tag = last.tag, commit = commit[last.tag] }
end

---What git prints for args in dir, trimmed; nil when it fails.
local function git(dir, args)
  local cmd = { "git", "-C", dir }
  vim.list_extend(cmd, args)
  local ok, res = pcall(function() return M._system(cmd, { text = true, env = git_env() }):wait(5000) end)
  if not ok or not res or res.code ~= 0 then return nil end
  return vim.trim(res.stdout or "")
end

---The pinned plugins whose remote has a newer release inside the pin than
---the commit installed, each `{ name, from, to, commit }`. Every remote is
---asked at once, and all of them have timeout_ms together: one that has not
---answered by then is stopped and its plugin left as it is. A plugin that is
---not installed is lazy.nvim's to install, and one whose target was already
---tried (state.tried) and is still not the commit installed is not tried
---again.
---@param plugins { name: string, version: string }[]
---@param lazy_root string
---@param state { tried: table<string,string> }
---@param timeout_ms? integer
function M.pending(plugins, lazy_root, state, timeout_ms)
  local jobs, left = {}, 0
  for _, p in ipairs(plugins) do
    local dir = lazy_root .. "/" .. p.name
    local head = (uv.fs_stat(dir .. "/.git") ~= nil) and git(dir, { "rev-parse", "HEAD" }) or nil
    if head then
      local job = { plugin = p, dir = dir, head = head }
      left = left + 1
      job.proc = M._system({ "git", "-C", dir, "ls-remote", "--tags", "origin" }, { text = true, env = git_env() }, function(res)
        job.res = res
        left = left - 1
      end)
      jobs[#jobs + 1] = job
    end
  end
  vim.wait(timeout_ms or M.CHECK_TIMEOUT_MS, function() return left == 0 end, 10)
  local out = {}
  for _, job in ipairs(jobs) do
    if not job.res then
      pcall(function() job.proc:kill(15) end) -- no answer in time: left as it is
    elseif job.res.code == 0 then
      local t = M.target(job.res.stdout or "", job.plugin.version)
      if t and t.commit ~= job.head and state.tried[job.plugin.name] ~= t.commit then
        out[#out + 1] = {
          name = job.plugin.name,
          from = git(job.dir, { "describe", "--tags", "--always" }) or job.head:sub(1, 8),
          to = t.tag,
          commit = t.commit,
        }
      end
    end
  end
  return out
end

---Where what was tried is kept, so a target lazy.nvim does not reach (a
---plugin held back some other way) is asked for once, not at every start.
function M.state_file() return vim.fn.stdpath("state") .. "/autovim/startup-update.json" end

---@return { tried: table<string,string> }
function M.read_state()
  local f = io.open(M.state_file(), "r")
  if not f then return { tried = {} } end
  local text = f:read("*a")
  f:close()
  local ok, s = pcall(vim.json.decode, text)
  if not ok or type(s) ~= "table" or type(s.tried) ~= "table" then return { tried = {} } end
  return s
end

function M.write_state(state)
  local path = M.state_file()
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  local f = io.open(path .. ".tmp", "w")
  if not f then return end
  f:write(vim.json.encode(state))
  f:close()
  uv.fs_rename(path .. ".tmp", path)
end

---The command that installs names: a headless Neovim of this same program
---and config running `:Lazy! update`, told by its environment that it is the
---update's own (so it checks nothing itself).
---@param names string[]
---@return string[] cmd, table<string,string> env
function M.update_command(names)
  return { vim.v.progpath, "--headless", "+Lazy! update " .. table.concat(names, " "), "+qa" },
    { AUTOVIM_STARTUP_UPDATE_CHILD = "1" }
end

---In the update's own Neovim, leave out lazy.nvim's startup step, the one that
---loads every plugin that is not lazy and sources the config's plugin files:
---specs are still read and `:Lazy` still works, which is all an update needs.
---Called before lazy.nvim's setup. True when this is that Neovim and the step
---was found; if lazy.nvim ever names it otherwise, the update's Neovim loads
---its plugins as any headless one does, which is what update.sh's does.
---@param env? table<string,string>
---@return boolean
function M.quiet_child(env)
  if (env or vim.env).AUTOVIM_STARTUP_UPDATE_CHILD ~= "1" then return false end
  local ok, Loader = pcall(require, "lazy.core.loader")
  if not ok or type(Loader.startup) ~= "function" then return false end
  Loader.startup = function() end
  return true
end

---Install pending, waiting for it: true when the headless Neovim ended well.
---@return boolean ok, string? err
function M.update(pending)
  local names = {}
  for _, p in ipairs(pending) do
    names[#names + 1] = p.name
  end
  local cmd, env = M.update_command(names)
  local ok, res = pcall(function() return M._system(cmd, { text = true, env = env }):wait(M.UPDATE_TIMEOUT_MS) end)
  if not ok then return false, tostring(res) end
  if res.code ~= 0 then return false, ("exit %d"):format(res.code) end
  return true
end

---The whole of it, called once from config/lazy.lua before lazy.nvim's
---setup. Never raises: a start goes on whatever happens here. Returns what
---it did, for the tests and for `:lua =vim.g.autovim_startup_update`.
---@param o? { config_dir?: string, lazy_root?: string, wanted?: table, alone?: boolean }
function M.run(o)
  o = o or {}
  local report = { checked = false }
  local want, why = M.wanted(o.wanted)
  if not want then
    report.skipped = why
    return report
  end
  if vim.fn.executable("git") ~= 1 then
    report.skipped = "no git"
    return report
  end
  local alone = o.alone
  if alone == nil then alone = M.alone() end
  if not alone then
    report.skipped = "another Neovim is running"
    return report
  end
  local config_dir = o.config_dir or vim.fn.stdpath("config")
  local lazy_root = o.lazy_root or (vim.fn.stdpath("data") .. "/lazy")
  local state = M.read_state()
  local pending = M.pending(M.pinned(config_dir), lazy_root, state)
  report.checked = true
  report.pending = pending
  if #pending == 0 then return report end

  local parts = {}
  for _, p in ipairs(pending) do
    parts[#parts + 1] = ("%s %s → %s"):format(p.name, p.from, p.to)
    state.tried[p.name] = p.commit
  end
  M.write_state(state)
  vim.api.nvim_echo({ { "AutoVim: updating " .. table.concat(parts, ", ") .. " …" } }, false, {})
  vim.cmd("redraw")

  local ok, err = M.update(pending)
  local done, kept = {}, {}
  for _, p in ipairs(pending) do
    local head = git(lazy_root .. "/" .. p.name, { "rev-parse", "HEAD" })
    if head == p.commit then
      done[#done + 1] = ("%s %s → %s"):format(p.name, p.from, p.to)
    else
      kept[#kept + 1] = p.name
    end
  end
  report.updated, report.kept, report.error = done, kept, (not ok) and err or nil
  -- said once the start is over, through whatever shows notices by then
  local function say()
    if #done > 0 then M._notify("Updated at start: " .. table.concat(done, ", "), vim.log.levels.INFO) end
    if #kept > 0 then
      M._notify(
        "Not updated: " .. table.concat(kept, ", ") .. (err and (" (" .. err .. ")") or "") .. ". Run :Lazy update to see why.",
        vim.log.levels.WARN
      )
    end
  end
  if vim.v.vim_did_enter == 1 then
    vim.schedule(say)
  else
    vim.api.nvim_create_autocmd("VimEnter", { once = true, callback = function() vim.schedule(say) end })
  end
  return report
end

return M
