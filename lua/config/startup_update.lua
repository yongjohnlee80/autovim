-- AutoVim's own plugins, updated inside their pins when Neovim starts.
--
-- A plugin spec with a caret pin (`version = "^0.4.0"`) says which releases
-- may be installed, but lazy.nvim installs a newer one only when asked
-- (`:Lazy update`). So a release of auto-agents or AutoDoc reached a machine
-- only after someone typed that, in a Neovim that was already running the
-- old code. This module asks instead, once, before lazy.nvim loads anything
-- (before_lazy, called from config/lazy.lua):
--
--   1. Only in the FIRST Neovim. If another Neovim of this user is running,
--      nothing is checked and nothing is touched: every Neovim shares one
--      plugin folder, and new files under a running session mix old code
--      (already loaded) with new (loaded later).
--   2. Only in a session opened on a folder or on nothing (`nvim`, `nvim .`),
--      with a UI. `nvim file`, a commit message, a headless run, a test: no
--      check.
--   3. Each pinned plugin's own checkout and its remote are read, all at
--      once, and the whole look (the process list, the checkouts, the
--      remotes) has one deadline, CHECK_TIMEOUT_MS. What has not answered by
--      then is stopped and its plugin left as it is, and nothing is said.
--   4. The newest tag inside the pin is chosen as lazy.nvim chooses it (its
--      own semver code). Where the installed commit is another one, a
--      headless Neovim runs `:Lazy update <names>`, which is what `update.sh`
--      has always run: lazy.nvim's own fetch, checkout, build step and lock
--      file. Then this Neovim goes on to load the plugins it finds.
--
-- Three things keep a plugin folder that is being written from being read:
--
--   * A lock (lock_dir) is held for as long as the update runs, and EVERY
--     Neovim that starts, whatever it was opened on, waits for it before
--     lazy.nvim loads anything (wait_unlocked). So a Neovim that starts
--     during an update loads the plugins the update leaves, not half of them.
--   * With the lock held, the process list is read a second time. A Neovim
--     that started before the lock was there is running by then, and the
--     update is given up; one that starts after it waits. No start falls
--     between the two.
--   * The headless Neovim that installs the update loads no plugin at its
--     start (quiet_child): lazy.nvim's startup step is left out in it, so no
--     plugin's setup runs there (auto-agents' would claim the project's crew
--     scope seconds before this Neovim does). lazy.nvim may still load a
--     plugin to run its build step, and with it what it depends on; a load
--     of any other pinned plugin is refused (never_loaded). If that cannot
--     be arranged, that Neovim does nothing and ends, and the update is
--     reported as not made.
--
-- What it costs: one round trip to each plugin's remote at that one start,
-- about a second in all over SSH, and never more than CHECK_TIMEOUT_MS. At
-- any other start, one look for the lock.
--
-- To turn it off: AUTOVIM_NO_STARTUP_UPDATE=1 in the environment (a start
-- still waits for another Neovim's update to end).
--
-- "AutoVim's own plugins" are the ones a stock spec file (lua/plugins/) pins
-- with a caret. One is left alone when its spec names a local folder (`dir`,
-- `dev`), a commit or a tag, is disabled, or has a build step that would
-- load the plugin (a `:command` or a function); and when any file under
-- lua/custom/plugins/ names it, whatever that file says of it: a custom spec
-- is the user's own word on a plugin, and it is not run here to find out.

local M = {}

M.CHECK_TIMEOUT_MS = 2500 -- the whole look: the process list, the checkouts, the remotes
M.UPDATE_TIMEOUT_MS = 180000 -- the headless `:Lazy update`, and a lock's longest life
M.VERIFY_TIMEOUT_MS = 5000 -- reading the checkouts again after an update
M.CHILD_REFUSED = 3 -- the update's own Neovim's exit when it cannot be kept from loading plugins

-- Seams: the tests give these their own.
M._system = function(cmd, opts, on_exit) return vim.system(cmd, opts, on_exit) end
M._notify = function(msg, level) vim.notify(msg, level, { title = "AutoVim" }) end
M._exit = function(code) os.exit(code) end

local uv = vim.uv or vim.loop

local function now_ms() return uv.hrtime() / 1e6 end

---The environment git is run in: as lazy.nvim runs it, so a remote that would
---ask for a password or a passphrase fails instead of asking.
local function git_env()
  return { GIT_TERMINAL_PROMPT = "0", GIT_SSH_COMMAND = "ssh -oBatchMode=yes" }
end

---Whether env is that of the headless Neovim this module starts to install an update.
local function is_child(env) return (env or vim.env).AUTOVIM_STARTUP_UPDATE_CHILD == "1" end

---Whether this start is one that checks at all: not switched off, not the
---headless Neovim this module itself starts, a UI attached, and opened on a
---folder or on nothing.
---@param o? { env?: table<string,string>, uis?: integer, args?: string[] }
---@return boolean ok, string? why
function M.wanted(o)
  o = o or {}
  local env = o.env or vim.env
  if env.AUTOVIM_NO_STARTUP_UPDATE == "1" then return false, "switched off" end
  if is_child(env) then return false, "the update's own Neovim" end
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

---Whether no other Neovim of this user is running, asked within timeout_ms.
---Unknown (no pgrep, an error, no answer in time) counts as not alone: the
---safe answer is to touch nothing.
---@param timeout_ms? integer
---@return boolean
function M.alone(timeout_ms)
  if vim.fn.executable("pgrep") ~= 1 then return false end
  local name = vim.fn.fnamemodify(vim.v.progpath, ":t")
  local ok, res = pcall(function()
    return M._system({ "pgrep", "-x", "-u", tostring(uv.getuid()), name }, { text = true })
      :wait(math.max(1, math.floor(timeout_ms or 2000)))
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

-- ── the lock: a plugin folder being written is not read ───────────────────

---The lock's folder. It holds one file, `holder`: the pid of the Neovim
---whose update is running, and when it took the lock (seconds).
function M.lock_dir() return vim.fn.stdpath("state") .. "/autovim/startup-update.lock" end

---The pid that holds the lock, or nil. A lock whose holder is no longer a
---process, or that is older than an update may run, is nobody's: it is taken
---away here, so a Neovim that died in the middle holds nothing back.
---@return integer?
function M.lock_holder()
  local dir = M.lock_dir()
  local f = io.open(dir .. "/holder", "r")
  if not f then
    if uv.fs_stat(dir) then pcall(vim.fn.delete, dir, "rf") end -- a folder with no holder in it
    return nil
  end
  local pid, at = (f:read("*a") or ""):match("^(%d+) (%d+)")
  f:close()
  pid, at = tonumber(pid), tonumber(at)
  local alive = pid ~= nil and uv.kill(pid, 0) == 0
  local fresh = at ~= nil and (os.time() - at) * 1000 <= M.UPDATE_TIMEOUT_MS + 30000
  if alive and fresh then return pid end
  pcall(vim.fn.delete, dir, "rf")
  return nil
end

---Take the lock for this process: true when it is this process's now. The
---folder is made beside its place with its holder inside and renamed into
---place, so the lock is never seen without its holder, and two Neovims that
---try at once cannot both have it.
---@return boolean
function M.lock()
  if M.lock_holder() then return false end
  local dir = M.lock_dir()
  local tmp = ("%s.%d"):format(dir, uv.os_getpid())
  vim.fn.mkdir(tmp, "p")
  local f = io.open(tmp .. "/holder", "w")
  if not f then return false end
  f:write(("%d %d\n"):format(uv.os_getpid(), os.time()))
  f:close()
  local ok = uv.fs_rename(tmp, dir)
  if not ok then pcall(vim.fn.delete, tmp, "rf") end
  return ok == true and M.lock_holder() == uv.os_getpid()
end

---Give the lock back, if it is this process's.
function M.unlock()
  if M.lock_holder() == uv.os_getpid() then pcall(vim.fn.delete, M.lock_dir(), "rf") end
end

---Wait while another Neovim's update holds the lock, at most as long as an
---update may run. How long it waited, in ms; 0 when the lock was free.
---@return integer
function M.wait_unlocked()
  local holder = M.lock_holder()
  if not holder or holder == uv.os_getpid() then return 0 end
  local t0 = now_ms()
  vim.api.nvim_echo({ { "AutoVim: another Neovim is installing a plugin update; waiting for it …" } }, false, {})
  pcall(vim.cmd, "redraw")
  vim.wait(M.UPDATE_TIMEOUT_MS + 30000, function() return M.lock_holder() == nil end, 100)
  return math.max(1, math.floor(now_ms() - t0))
end

-- ── which plugins ─────────────────────────────────────────────────────────

---Collect the plugins of what a spec file returned into out, by name. A
---plugin's spec is a table whose first item is `owner/repository`; a list of
---specs is a table of such tables; and a spec's `dependencies` and `specs`
---hold more of them. Nothing else of a spec is looked into: its `keys`, for
---one, are tables that begin with a string too (`{ "<leader>/", … }`).
local function collect(node, out)
  if type(node) ~= "table" then return end
  if type(node[1]) ~= "string" then
    for _, v in ipairs(node) do
      collect(v, out)
    end
    return
  end
  local name = node[1]:match("^[%w%._%-]+/([%w%._%-]+)$")
  if not name then return end -- no plugin's spec
  name = type(node.name) == "string" and node.name or name
  local p = out[name] or { name = name }
  p.repo = node[1]
  for _, k in ipairs({ "version", "dir", "dev", "commit", "tag", "enabled", "build" }) do
    if node[k] ~= nil then p[k] = node[k] end
  end
  p.deps = p.deps or {}
  for _, d in ipairs(type(node.dependencies) == "table" and node.dependencies or { node.dependencies }) do
    local dep = type(d) == "table" and (d.name or d[1]) or d
    if type(dep) == "string" then p.deps[#p.deps + 1] = dep:match("([^/]+)$") end
    collect(d, out)
  end
  out[name] = p
  collect(node.specs, out)
end

---Whether a build step would load its plugin: a `:command` (lazy.nvim loads
---the plugin to have the command) or a function (which may require it).
local function build_loads(build)
  if type(build) == "function" then return true end
  if type(build) == "string" then return build:sub(1, 1) == ":" end
  if type(build) == "table" then
    for _, b in ipairs(build) do
      if build_loads(b) then return true end
    end
  end
  return false
end

---Every plugin of the stock spec files that say `version`, by name: what
---its spec says of it (the last one read counts, field by field) and what it
---depends on.
---@param config_dir string
function M._stock(config_dir)
  local found = {}
  for _, f in ipairs(vim.fn.glob(config_dir .. "/lua/plugins/*.lua", false, true)) do
    local text = table.concat(vim.fn.readfile(f), "\n")
    if text:find("version%s*=") then
      local chunk = loadfile(f)
      local ok, spec = pcall(function() return chunk and chunk() end)
      if ok then collect(spec, found) end
    end
  end
  return found
end

---AutoVim's own plugins: the ones a stock spec file pins with a caret, each
---`{ name, repo, version }`, sorted by name. Only the stock files that say
---`version` are run (they are the distribution's own, and lazy.nvim runs
---them a moment later), so a spec file with work of its own at load is not
---run twice. No file under lua/custom/plugins/ is run at all: one that names
---a plugin, by its repository or by its name in quotes, takes that plugin
---out, whatever it says of it.
---@param config_dir string
---@param found? table  the stock specs, when they were read already
---@return { name: string, repo: string, version: string }[]
function M.pinned(config_dir, found)
  found = found or M._stock(config_dir)
  local custom = {}
  for _, f in ipairs(vim.fn.glob(config_dir .. "/lua/custom/plugins/*.lua", false, true)) do
    custom[#custom + 1] = table.concat(vim.fn.readfile(f), "\n")
  end
  local function named_by_the_user(p)
    for _, text in ipairs(custom) do
      for _, q in ipairs({ '"', "'" }) do
        if text:find(q .. p.repo .. q, 1, true) or text:find(q .. p.name .. q, 1, true) or text:find("/" .. p.name .. q, 1, true) then
          return true
        end
      end
    end
    return false
  end
  local out = {}
  for _, p in pairs(found) do
    local caret = type(p.version) == "string" and p.version:match("^%^%d+%.%d+%.%d+$") ~= nil
    local off = p.enabled == false or p.dir ~= nil or p.dev == true or p.commit ~= nil or p.tag ~= nil
    if caret and not off and not build_loads(p.build) and not named_by_the_user(p) then
      out[#out + 1] = { name = p.name, repo = p.repo, version = p.version }
    end
  end
  table.sort(out, function(a, b) return a.name < b.name end)
  return out
end

---The pinned plugins the update's own Neovim must not load, sorted: all of
---them but the ones with a build step and what those depend on. lazy.nvim may
---load a plugin, and with it its dependencies, to run its build step, and an
---update that got as far as the checkout must not lose its build to a
---refusal. So auto-agents is one of these for as long as no pinned plugin
---with a build step depends on it.
---@param config_dir string
---@return string[]
function M.never_loaded(config_dir)
  local found = M._stock(config_dir)
  local allowed = {}
  local function allow(name)
    if allowed[name] then return end
    allowed[name] = true
    for _, d in ipairs((found[name] or {}).deps or {}) do
      allow(d)
    end
  end
  local pinned = M.pinned(config_dir, found)
  for _, p in ipairs(pinned) do
    local build = found[p.name].build
    if build ~= nil and build ~= false then allow(p.name) end
  end
  local out = {}
  for _, p in ipairs(pinned) do
    if not allowed[p.name] then out[#out + 1] = p.name end
  end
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

---Run every command of jobs at once (`{ key = cmd }`) and wait for all of
---them together until deadline (ms, on now_ms's clock): what each printed,
---trimmed, by its key, for the ones that ended well. One that has not ended
---by the deadline is stopped and has no answer.
---@param jobs table<string, string[]>
---@param deadline number
---@return table<string, string>
local function ask_all(jobs, deadline)
  local procs, left, out = {}, 0, {}
  for key, cmd in pairs(jobs) do
    left = left + 1
    local ok, proc = pcall(M._system, cmd, { text = true, env = git_env() }, function(res)
      if res.code == 0 then out[key] = vim.trim(res.stdout or "") end
      procs[key] = nil
      left = left - 1
    end)
    if ok then procs[key] = proc else left = left - 1 end
  end
  vim.wait(math.max(1, math.floor(deadline - now_ms())), function() return left == 0 end, 10)
  for _, proc in pairs(procs) do
    pcall(function() proc:kill(15) end) -- no answer in time: left as it is
  end
  return out
end

---The pinned plugins whose remote has a newer release inside the pin than
---the commit installed, each `{ name, from, to, commit }`. Each plugin's
---checkout and its remote are read at once, and all of it has one deadline:
---a plugin whose checkout or remote has not answered by then is left as it
---is. A plugin that is not installed is lazy.nvim's to install, and one whose
---target was already tried (state.tried) and is still not the commit
---installed is not tried again.
---@param plugins { name: string, version: string }[]
---@param lazy_root string
---@param state { tried: table<string,string> }
---@param deadline? number  on the clock of uv.hrtime, in ms
function M.pending(plugins, lazy_root, state, deadline)
  local jobs, there = {}, {}
  for _, p in ipairs(plugins) do
    local dir = lazy_root .. "/" .. p.name
    if uv.fs_stat(dir .. "/.git") then
      there[#there + 1] = p
      jobs[p.name .. "\thead"] = { "git", "-C", dir, "rev-parse", "HEAD" }
      jobs[p.name .. "\tname"] = { "git", "-C", dir, "describe", "--tags", "--always" }
      jobs[p.name .. "\trefs"] = { "git", "-C", dir, "ls-remote", "--tags", "origin" }
    end
  end
  local got = ask_all(jobs, deadline or (now_ms() + M.CHECK_TIMEOUT_MS))
  local out = {}
  for _, p in ipairs(there) do
    local head, refs = got[p.name .. "\thead"], got[p.name .. "\trefs"]
    local t = head and refs and M.target(refs, p.version)
    if t and t.commit ~= head and state.tried[p.name] ~= t.commit then
      out[#out + 1] = { name = p.name, from = got[p.name .. "\tname"] or head:sub(1, 8), to = t.tag, commit = t.commit }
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

-- ── the update, and the Neovim that makes it ──────────────────────────────

---The command that installs names: a headless Neovim of this same program
---and config running `:Lazy! update`, told by its environment that it is the
---update's own (so it checks nothing itself) and which plugins it must not
---load (never_loaded, read by quiet_child).
---@param names string[]
---@param never? string[]
---@return string[] cmd, table<string,string> env
function M.update_command(names, never)
  return { vim.v.progpath, "--headless", "+Lazy! update " .. table.concat(names, " "), "+qa" },
    { AUTOVIM_STARTUP_UPDATE_CHILD = "1", AUTOVIM_STARTUP_UPDATE_NEVER_LOAD = table.concat(never or {}, " ") }
end

---In the update's own Neovim, before lazy.nvim's setup: leave out lazy.nvim's
---startup step (the one that loads every plugin that is not lazy and sources
---the config's plugin files), and refuse a load of any plugin it was told
---never to load (never_loaded), by whatever way the load is asked for (a
---`require` of one of its modules, another plugin's dependency on it). Specs
---are still read and `:Lazy` still works, which is all an
---update needs. True when both are arranged; false when lazy.nvim has no such
---step or no such loader by those names, and then nothing has been changed.
---@param env? table<string,string>
---@param Loader? table  lazy.nvim's loader (the tests give their own)
---@return boolean
function M.quiet_child(env, Loader)
  env = env or vim.env
  if not is_child(env) then return false end
  if not Loader then
    local ok, L = pcall(require, "lazy.core.loader")
    Loader = ok and L or nil
  end
  if type(Loader) ~= "table" or type(Loader.startup) ~= "function" or type(Loader.load) ~= "function" then return false end
  local deny = {}
  for name in (env.AUTOVIM_STARTUP_UPDATE_NEVER_LOAD or ""):gmatch("%S+") do
    deny[name] = true
  end
  local load = Loader.load
  Loader.startup = function() end
  Loader.load = function(plugins, ...)
    local list = plugins
    if type(plugins) == "string" or (type(plugins) == "table" and plugins.name ~= nil) then list = { plugins } end
    for _, p in ipairs(type(list) == "table" and list or {}) do
      local name = type(p) == "table" and p.name or p
      if deny[name] then error("AutoVim: " .. tostring(name) .. " is not loaded in the Neovim that installs its update", 0) end
    end
    return load(plugins, ...)
  end
  return true
end

---Install pending, waiting for it: true when the headless Neovim ended well.
---That Neovim is started as the head of a process group of its own, and when
---it has not ended in time the whole group is stopped: git and a build step
---it started do not go on writing the plugin folder after this returns.
---@param pending { name: string }[]
---@param never? string[]  the plugins that Neovim must not load
---@return boolean ok, string? err
function M.update(pending, never)
  local names = {}
  for _, p in ipairs(pending) do
    names[#names + 1] = p.name
  end
  local cmd, env = M.update_command(names, never)
  local res
  local ok, proc = pcall(M._system, cmd, { text = true, env = env, detach = true }, function(r) res = r end)
  if not ok then return false, tostring(proc) end
  if not vim.wait(M.UPDATE_TIMEOUT_MS, function() return res ~= nil end, 50) then
    pcall(uv.kill, -proc.pid, "sigkill") -- the group: the headless Neovim and whatever it started
    pcall(function() proc:kill(9) end)
    vim.wait(5000, function() return res ~= nil end, 50)
    return false, "it did not end in time and was stopped"
  end
  if res.code ~= 0 then
    if res.code == M.CHILD_REFUSED then return false, "lazy.nvim could not be kept from loading plugins there" end
    return false, ("exit %d"):format(res.code)
  end
  return true
end

---What `run` did, said once the start is over, through whatever shows notices by then.
local function say_later(done, kept, err)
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
end

---The check and the update. Never raises past its caller's pcall, and
---returns what it did, for the tests and for
---`:lua =vim.g.autovim_startup_update`.
---@param o? { config_dir?: string, lazy_root?: string, wanted?: table, alone?: boolean|fun(ms: integer): boolean }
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
  local deadline = now_ms() + M.CHECK_TIMEOUT_MS
  local function alone()
    if type(o.alone) == "function" then return o.alone(math.floor(deadline - now_ms())) end
    if o.alone ~= nil then return o.alone end
    return M.alone(deadline - now_ms())
  end
  if not alone() then
    report.skipped = "another Neovim is running"
    return report
  end
  local config_dir = o.config_dir or vim.fn.stdpath("config")
  local lazy_root = o.lazy_root or (vim.fn.stdpath("data") .. "/lazy")
  local state = M.read_state()
  local plugins = M.pinned(config_dir)
  local pending = M.pending(plugins, lazy_root, state, deadline)
  report.checked = true
  report.pending = pending
  if #pending == 0 then return report end

  -- The lock first, then the process list again: a Neovim that started
  -- before the lock is running by now and is seen; one that starts after it
  -- waits for the lock (wait_unlocked).
  if not M.lock() then
    report.skipped = "another Neovim's update is running"
    return report
  end
  deadline = now_ms() + M.CHECK_TIMEOUT_MS
  if not alone() then
    M.unlock()
    report.skipped = "another Neovim started meanwhile"
    return report
  end

  local parts = {}
  for _, p in ipairs(pending) do
    parts[#parts + 1] = ("%s %s → %s"):format(p.name, p.from, p.to)
    state.tried[p.name] = p.commit
  end
  M.write_state(state)
  vim.api.nvim_echo({ { "AutoVim: updating " .. table.concat(parts, ", ") .. " …" } }, false, {})
  pcall(vim.cmd, "redraw")

  local ok, err = M.update(pending, M.never_loaded(config_dir))
  local jobs = {}
  for _, p in ipairs(pending) do
    jobs[p.name] = { "git", "-C", lazy_root .. "/" .. p.name, "rev-parse", "HEAD" }
  end
  local heads = ask_all(jobs, now_ms() + M.VERIFY_TIMEOUT_MS)
  M.unlock()
  local done, kept = {}, {}
  for _, p in ipairs(pending) do
    if heads[p.name] == p.commit then
      done[#done + 1] = ("%s %s → %s"):format(p.name, p.from, p.to)
    else
      kept[#kept + 1] = p.name
    end
  end
  report.updated, report.kept, report.error = done, kept, (not ok) and err or nil
  say_later(done, kept, (not ok) and err or nil)
  return report
end

---Everything this module does at a start, called once from config/lazy.lua
---before lazy.nvim's setup, under pcall there: a start goes on whatever
---happens here.
---
---In the update's own Neovim it arranges that no pinned plugin is loaded,
---and when it cannot, ends that Neovim at once with CHILD_REFUSED: an update
---that would run plugins' setups is not made. In every other Neovim it first
---waits for an update another Neovim is making, then checks and updates as
---`run` says.
---@param o? table  as `run` takes
function M.before_lazy(o)
  if is_child((o and o.env) or vim.env) then
    if not M.quiet_child((o and o.env) or vim.env, o and o.loader) then
      M._exit(M.CHILD_REFUSED)
      return { child = true, refused = true }
    end
    return { child = true }
  end
  local waited = M.wait_unlocked()
  local report = M.run(o)
  if waited > 0 then report.waited_ms = waited end
  return report
end

---before_lazy, for config/lazy.lua to call: what it did, or `{ error = … }`
---when it raised. The update's own Neovim does not outlive a failure here:
---whatever went wrong, it must not go on to an ordinary lazy.nvim setup.
---@param o? table  as `run` takes
function M.at_start(o)
  local ok, report = pcall(M.before_lazy, o)
  if ok and type(report) == "table" then return report end
  if is_child((o and o.env) or vim.env) then M._exit(M.CHILD_REFUSED) end
  return { error = tostring(report) }
end

return M
