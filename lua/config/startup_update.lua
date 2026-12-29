-- AutoVim's own plugins, updated inside their pins when Neovim starts.
--
-- A plugin spec with a caret pin (`version = "^0.4.0"`) says which releases
-- may be installed, but lazy.nvim installs a newer one only when asked
-- (`:Lazy update`). So a release of auto-agents or AutoDoc reached a machine
-- only after someone typed that, in a Neovim that was already running the
-- old code. This module asks instead, once, before lazy.nvim loads anything
-- (at_start, called from config/lazy.lua):
--
--   1. Only in the FIRST Neovim. If another Neovim of this user is running,
--      nothing is checked and nothing is touched: every Neovim shares one
--      plugin folder, and new files under a running session mix old code
--      (already loaded) with new (loaded later).
--   2. Only in a session opened on a folder or on nothing (`nvim`, `nvim .`),
--      with a UI. `nvim file`, a commit message, a headless run, a test: no
--      check.
--   3. Each pinned plugin's own checkout and its remote are read, all at
--      once. The programs this starts (the process list, git on the
--      checkouts, git on the remotes) have one deadline between them,
--      CHECK_TIMEOUT_MS; what has not answered by then is stopped and its
--      plugin left as it is, and nothing is said. Reading the stock spec
--      files and choosing a release are done here, in Lua, and are not under
--      that deadline; taking the lock starts a second look at the process
--      list with a deadline of its own.
--   4. The newest tag inside the pin is chosen as lazy.nvim chooses it (its
--      own semver code). Where the installed commit is another one, a second,
--      headless Neovim installs it with lazy.nvim's own `:Lazy update`: its
--      fetch, its checkout and the plugin's build step. Then this Neovim goes
--      on to load the plugins it finds.
--   5. Each plugin is judged by itself: updated when its checkout is at the
--      release and no step of lazy.nvim's ended in an error for it; failed
--      when one did (a build step, say), and that is said as an error; kept
--      back otherwise. What the second Neovim printed is kept (log_file).
--
-- That second Neovim is a small program of its own (child_main, started with
-- `--clean -l`): it reads no init.lua, no custom layer and no spec but the
-- pinned plugins it was told to update, each cut down to where it comes from,
-- its pin and its build step. So nothing of the user's runs there, no plugin
-- is loaded (auto-agents' setup would claim the project's crew scope seconds
-- before this Neovim does), no plugin that is merely missing is installed,
-- and lazy.nvim's own files (its lock file, its state) are written in a
-- scratch folder. The real lock file gets the new commit of each plugin that
-- was updated, in lazy.nvim's own format.
--
-- A plugin folder that is being written is not read:
--
--   * A lock (lock_dir) is held for as long as the update runs, and EVERY
--     Neovim that starts, whatever it was opened on, waits for it before
--     lazy.nvim loads anything (wait_unlocked).
--   * With the lock held, the process list is read a second time. A Neovim
--     that started before the lock was there is running by then, and the
--     update is given up; one that starts after it waits. An update is made
--     only by a Neovim that found no other one under the lock.
--   * The lock names the Neovim that took it AND the process group that
--     writes (the headless Neovim, git, a build step). It is held while
--     either lives: a Neovim that died in the middle leaves the lock to the
--     writer it started. A lock older than an update may run is taken away
--     only after its writer, if it still runs, has been stopped; a process
--     group that merely has the writer's old id is not the writer, and is
--     left alone.
--   * The lock is put in its place whole, by one rename, and each taking of
--     it has a file of its own name: two processes cannot both take it, and
--     one that judged an old lock dead cannot take away a newer one.
--   * Whatever goes wrong after the lock is taken, it is given back, and a
--     writer that was started is stopped first. A process that stood still
--     for longer than a lock lasts, and lost it, writes nothing.
--
-- What it costs: one round trip to each plugin's remote at that one start,
-- about a second in all over SSH. At any other start, one look for the lock.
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

M.CHECK_TIMEOUT_MS = 2500 -- the programs of one look: the process list, git on the checkouts and on the remotes
M.UPDATE_TIMEOUT_MS = 180000 -- the headless Neovim that installs an update
M.LOCK_SLACK_MS = 30000 -- how much older than that a lock may be before it is nobody's
M.VERIFY_TIMEOUT_MS = 5000 -- reading the checkouts again after an update

-- Seams: the tests give these their own.
M._system = function(cmd, opts, on_exit) return vim.system(cmd, opts, on_exit) end
M._notify = function(msg, level) vim.notify(msg, level, { title = "AutoVim" }) end

local uv = vim.uv or vim.loop

local function now_ms() return uv.hrtime() / 1e6 end

---The environment git is run in: as lazy.nvim runs it, so a remote that would
---ask for a password or a passphrase fails instead of asking.
local function git_env()
  return { GIT_TERMINAL_PROMPT = "0", GIT_SSH_COMMAND = "ssh -oBatchMode=yes" }
end

---Whether this start is one that checks at all: not switched off, a UI
---attached, and opened on a folder or on nothing.
---@param o? { env?: table<string,string>, uis?: integer, args?: string[] }
---@return boolean ok, string? why
function M.wanted(o)
  o = o or {}
  local env = o.env or vim.env
  if env.AUTOVIM_NO_STARTUP_UPDATE == "1" then return false, "switched off" end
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

---The lock's folder. A lock is this folder with one file in it, named for
---the one taking of the lock it stands for (`gen.<pid>.<time>.<number>`) and
---holding one line: the pid of the Neovim that took it, when (seconds), and
---the process group that writes for it (0 until one is started).
---
---A lock is put there whole, by one rename of a folder made beside it with
---its file already in it (lock): the rename fails when a lock is there (a
---folder with a file in it) and takes the place of a folder left empty, so
---only one process can do it and a lock is never seen half made. It is taken
---away by removing THAT file by its name and then the folder if it is empty:
---a process that judged an old lock dead cannot take away a newer one, whose
---file has another name, and cannot remove a folder that holds one.
function M.lock_dir() return vim.fn.stdpath("state") .. "/autovim/startup-update.lock" end

local mine -- the name of the file of the lock this process holds, if it holds one

local function alive(pid) return pid ~= nil and pid > 0 and uv.kill(pid, 0) == 0 end
local function group_alive(pgid) return pgid ~= nil and pgid > 0 and uv.kill(-pgid, 0) == 0 end

---Stop a process group, and wait for it to be gone.
local function stop_group(pgid)
  if not group_alive(pgid) then return end
  pcall(uv.kill, -pgid, "sigkill")
  vim.wait(5000, function() return not group_alive(pgid) end, 20)
end

---Whether the process group a lock names as its writer is still the one that
---was started for it, and not another that was given the same id since. A
---group's id is its first process's pid, and is given to no other process
---while the group has a member: so a group whose first process is gone is the
---one that was started, and one whose first process runs is it when that
---process is the update's own Neovim (it runs startup_update_child.lua).
---@param pgid integer
local function is_writer(pgid)
  if not alive(pgid) then return true end
  local ok, res = pcall(function()
    return vim.system({ "ps", "-o", "command=", "-p", tostring(pgid) }, { text = true }):wait(2000)
  end)
  return ok and res ~= nil and res.code == 0 and (res.stdout or ""):find("startup_update_child.lua", 1, true) ~= nil
end

---What the lock says, or nil when there is none: its file's name, and the
---pid, time and writer of its line. A folder with no lock's file in it is no
---lock (what is left of one taken away): it is cleared.
---@return { name: string, pid: integer?, at: integer?, writer: integer?, text: string }?
local function read_lock()
  local dir = M.lock_dir()
  local names = {}
  local scan = uv.fs_scandir(dir) -- nil, and no message, when there is no such folder
  if not scan then return nil end
  while true do
    local name = uv.fs_scandir_next(scan)
    if not name then break end
    names[#names + 1] = name
  end
  table.sort(names)
  for _, name in ipairs(names) do
    if name:match("^gen%.%d+%.%d+%.%d+$") then
      local f = io.open(dir .. "/" .. name, "r")
      if f then
        local text = f:read("*a") or ""
        f:close()
        local pid, at, writer = text:match("^(%d+) (%d+) (%d+)")
        return { name = name, pid = tonumber(pid), at = tonumber(at), writer = tonumber(writer), text = text }
      end
    end
  end
  for _, name in ipairs(names) do -- a line that was being written when its lock was taken away
    if name:match("^gen%.%d+%.%d+%.%d+%.new$") then os.remove(dir .. "/" .. name) end
  end
  uv.fs_rmdir(dir) -- only an empty folder goes: a lock put there meanwhile stays
  return nil
end

---Take away the lock whose file is `name`, and no other.
---@param name string
function M._reclaim(name)
  local dir = M.lock_dir()
  os.remove(dir .. "/" .. name .. ".new")
  os.remove(dir .. "/" .. name)
  uv.fs_rmdir(dir) -- fails, rightly, when a newer lock's file is in it
end

---Who holds the lock: the pid of the Neovim that took it, or, when that one
---is gone and its writer still runs, the writer's group; nil when it is free.
---
---A lock is held while it is fresh and either of the two lives. One whose
---Neovim and writer are both gone is taken away here. So is one older than an
---update may run, but only after its writer, if it still runs, has been
---stopped: a reader is let in when nothing is writing, never before. A
---group that was given the writer's id since (is_writer) is not the writer,
---which is gone then, and is left alone.
---@return integer?
function M.lock_holder()
  local h = read_lock()
  if not h then return nil end
  local fresh = h.at ~= nil and (os.time() - h.at) * 1000 <= M.UPDATE_TIMEOUT_MS + M.LOCK_SLACK_MS
  if fresh then
    if alive(h.pid) then return h.pid end
    if group_alive(h.writer) then return h.writer end
  elseif group_alive(h.writer) and is_writer(h.writer) then
    stop_group(h.writer)
  end
  M._reclaim(h.name)
  return nil
end

---Write a lock's file whole: beside it first, then renamed over it.
local function write_line(name, pid, at, writer)
  local path = M.lock_dir() .. "/" .. name
  local f = io.open(path .. ".new", "w")
  if not f then return false end
  f:write(("%d %d %d\n"):format(pid, at, writer))
  f:close()
  return uv.fs_rename(path .. ".new", path) == true
end

---Take the lock for this process: true when it is this process's now.
---
---The lock is made beside its place, whole (a folder of this process's own,
---its file in it), and put there by one rename. A rename of a folder onto
---another fails unless that one is empty, so it fails when a lock is there,
---succeeds for one process only, and no other process ever sees a lock's
---folder without its file.
---@return boolean
function M.lock()
  if M.lock_holder() then return false end
  local dir = M.lock_dir()
  local parent = vim.fn.fnamemodify(dir, ":h")
  vim.fn.mkdir(parent, "p")
  local stamp = math.floor(uv.hrtime() % 1e9)
  local name = ("gen.%d.%d.%d"):format(uv.os_getpid(), os.time(), stamp)
  local making = ("%s.making.%d.%d"):format(dir, uv.os_getpid(), stamp)
  -- what a process that died while making one left behind
  local scan = uv.fs_scandir(parent)
  while scan do
    local n = uv.fs_scandir_next(scan)
    if not n then break end
    local old = parent .. "/" .. n
    local st = n:match("^startup%-update%.lock%.making%.%d+%.%d+$") and uv.fs_stat(old)
    if st and os.time() - st.mtime.sec > 60 then pcall(vim.fn.delete, old, "rf") end
  end
  if not uv.fs_mkdir(making, 448) then return false end -- 0700
  local f = io.open(making .. "/" .. name, "w")
  local written = f ~= nil and f:write(("%d %d %d\n"):format(uv.os_getpid(), os.time(), 0)) ~= nil
  if f then f:close() end
  if not written or not uv.fs_rename(making, dir) then
    pcall(vim.fn.delete, making, "rf")
    return false
  end
  mine = name
  return true
end

---Whether the lock is this process's still: it is not once it grew older
---than an update may run and another process took it away.
---@return boolean
function M.holds()
  local h = read_lock()
  return h ~= nil and mine ~= nil and h.name == mine
end

---Say, in a lock this process holds, which process group writes for it.
---@param pgid integer
function M.set_writer(pgid)
  local h = read_lock()
  if not h or h.name ~= mine then return end
  write_line(h.name, h.pid, h.at or os.time(), pgid)
end

---Give the lock back, if it is this process's.
function M.unlock()
  local h = read_lock()
  if h and mine ~= nil and h.name == mine then M._reclaim(h.name) end
  mine = nil
end

---Wait while another Neovim's update holds the lock. How long it waited, in
---ms; 0 when the lock was free. It ends when the lock is given back, when
---its Neovim and its writer are both gone, or when the lock is older than an
---update may run and its writer has been stopped (lock_holder).
---@return integer
function M.wait_unlocked()
  local h = read_lock()
  if not h or h.name == mine or not M.lock_holder() then return 0 end
  local t0 = now_ms()
  vim.api.nvim_echo({ { "AutoVim: another Neovim is installing a plugin update; waiting for it …" } }, false, {})
  pcall(vim.cmd, "redraw")
  vim.wait(M.UPDATE_TIMEOUT_MS + 2 * M.LOCK_SLACK_MS, function() return M.lock_holder() == nil end, 100)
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
  for _, k in ipairs({ "version", "dir", "dev", "commit", "tag", "enabled", "build", "url", "branch", "submodules" }) do
    if node[k] ~= nil then p[k] = node[k] end
  end
  for _, d in ipairs(type(node.dependencies) == "table" and node.dependencies or {}) do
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
---its spec says of it (the last one read counts, field by field). Only those
---files are run (they are the distribution's own, and lazy.nvim runs them a
---moment later), so a spec file with work of its own at load is not run
---twice.
---@param config_dir string
function M._stock(config_dir)
  local found = {}
  for _, f in ipairs(vim.fn.glob(config_dir .. "/lua/plugins/*.lua", false, true)) do
    local okr, lines = pcall(vim.fn.readfile, f)
    if okr and table.concat(lines, "\n"):find("version%s*=") then
      local chunk = loadfile(f)
      local ok, spec = pcall(function() return chunk and chunk() end)
      if ok then collect(spec, found) end
    end
  end
  return found
end

---AutoVim's own plugins: the ones a stock spec file pins with a caret, each
---as its spec has it (name, repo, version, and build, url, branch and
---submodules where it says them), sorted by name. No file under
---lua/custom/plugins/ is run: one that names a plugin, by its repository or
---by its name in quotes, takes that plugin out, whatever it says of it.
---@param config_dir string
---@return table[]
function M.pinned(config_dir)
  local found = M._stock(config_dir)
  local custom = {}
  for _, f in ipairs(vim.fn.glob(config_dir .. "/lua/custom/plugins/*.lua", false, true)) do
    local okr, lines = pcall(vim.fn.readfile, f)
    if okr then custom[#custom + 1] = table.concat(lines, "\n") end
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
      out[#out + 1] = {
        name = p.name, repo = p.repo, version = p.version,
        build = p.build, url = p.url, branch = p.branch, submodules = p.submodules,
      }
    end
  end
  table.sort(out, function(a, b) return a.name < b.name end)
  return out
end

---The specs the update's own Neovim gives lazy.nvim for names: each pinned
---plugin of that name cut down to where it comes from, its pin and its build
---step, and marked lazy. Nothing in them loads a plugin or runs a setup: no
---`config`, `opts`, `init`, `keys` or `dependencies` is carried over.
---@param config_dir string
---@param names string[]
---@return table[]
function M.child_specs(config_dir, names)
  local want, out = {}, {}
  for _, n in ipairs(names) do
    want[n] = true
  end
  for _, p in ipairs(M.pinned(config_dir)) do
    if want[p.name] then
      out[#out + 1] = {
        p.repo, name = p.name, url = p.url, branch = p.branch, submodules = p.submodules,
        version = p.version, build = p.build, lazy = true,
      }
    end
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

---The file the update's own Neovim runs: this module's neighbour.
function M.child_script()
  return vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/startup_update_child.lua"
end

---The folder lazy.nvim's own files are written in by the update's Neovim.
function M.scratch_dir() return vim.fn.stdpath("state") .. "/autovim/startup-update.d" end

---Where the update's own Neovim writes what failed, by plugin (child_main).
---@param scratch? string
function M.result_file(scratch) return (scratch or M.scratch_dir()) .. "/result.json" end

---Where what the update's own Neovim printed is kept, with how it ended, for
---whoever wants to see why an update was not made. It is that Neovim's
---scratch folder's neighbour: the scratch folder is emptied at each update.
function M.log_file() return vim.fn.stdpath("state") .. "/autovim/startup-update.log" end

local function keep_log(how, res)
  local f = io.open(M.log_file(), "w")
  if not f then return end
  f:write(("%s  %s\n--- stdout\n%s\n--- stderr\n%s\n"):format(os.date("!%Y-%m-%dT%H:%M:%SZ"), how, res and res.stdout or "", res and res.stderr or ""))
  f:close()
end

---What the update's own Neovim said failed: plugin name → `{ step, said }`;
---nil when it left no answer (it was stopped, or did not get that far). And
---what lazy.nvim's command raised, when it did.
---@return table<string, { step: string, said: string }>?, string?
function M.read_result()
  local f = io.open(M.result_file(), "r")
  if not f then return nil end
  local text = f:read("*a")
  f:close()
  local ok, r = pcall(vim.json.decode, text)
  if not ok or type(r) ~= "table" or type(r.failed) ~= "table" then return nil end
  return r.failed, type(r.raised) == "string" and r.raised or nil
end

---The command that installs names: a headless Neovim of this same program,
---started `--clean` (no init.lua, no user folder on its runtimepath) to run
---the child script alone, told where the config and the plugins are, where
---to write lazy.nvim's own files, and which plugins to update.
---@param config_dir string
---@param lazy_root string
---@param names string[]
---@return string[]
function M.update_command(config_dir, lazy_root, names)
  local cmd = { vim.v.progpath, "--clean", "--headless", "-l", M.child_script(), config_dir, lazy_root, M.scratch_dir() }
  vim.list_extend(cmd, names)
  return cmd
end

---What the update's own Neovim does (startup_update_child.lua calls it with
---its arguments: the config's folder, the plugins' folder, a scratch folder,
---then the names), answering its exit code: 0 when lazy.nvim's update of the
---names ran and no step of any of them ended in an error; 2 when one did (a
---build step that failed), and the result file says whose and which; 3 when
---none did and lazy.nvim's command itself raised; 4 when a name is not one of
---AutoVim's own plugins, and then nothing is done; 5 when lazy.nvim could not
---be asked how the plugins' steps went, or the answer could not be written.
---
---lazy.nvim is given the cut-down specs of the names and nothing else, is
---told to install nothing that is missing, and writes its lock file, its
---state and its package cache in the scratch folder: a lock file written
---here would hold these plugins alone.
---@param a string[]
---@return integer
function M.child_main(a)
  local config_dir, lazy_root, scratch = a[1], a[2], a[3]
  local names = {}
  for i = 4, #a do
    names[#names + 1] = a[i]
  end
  if not (config_dir and lazy_root and scratch) or #names == 0 then return 4 end
  local specs = M.child_specs(config_dir, names)
  if #specs ~= #names then return 4 end
  pcall(vim.fn.delete, scratch, "rf")
  vim.fn.mkdir(scratch, "p")
  vim.go.loadplugins = true -- `-l` turns it off, and lazy.nvim's setup does nothing without it
  vim.opt.rtp:prepend(lazy_root .. "/lazy.nvim")
  require("lazy").setup({
    spec = specs,
    root = lazy_root,
    lockfile = scratch .. "/lazy-lock.json",
    state = scratch .. "/state.json",
    pkg = { enabled = false, cache = scratch .. "/pkg-cache.lua" },
    rocks = { enabled = false },
    readme = { enabled = false },
    install = { missing = false },
    checker = { enabled = false },
    change_detection = { enabled = false },
    performance = { cache = { enabled = false }, reset_packpath = false, rtp = { reset = false } },
  })
  -- lazy.nvim's command can raise after every plugin's steps are done (its
  -- own lock file's step asserts on a checkout it cannot name a branch for):
  -- that is said as itself, and each plugin is still judged by its own steps.
  local okc, raised = pcall(vim.cmd, "Lazy! update " .. table.concat(names, " "))
  -- What failed, by plugin: the step of lazy.nvim's that ended in an error (a
  -- fetch, a checkout, a build step) and what it said. A plugin's checkout
  -- can be at its new release with its build step failed, so the process's
  -- end and the checkout alone do not say an update was made.
  local failed, any = {}, false
  local okf = pcall(function()
    local Config = require("lazy.core.config")
    for _, name in ipairs(names) do
      local p = Config.plugins[name]
      for _, task in ipairs(p and p._ and p._.tasks or {}) do
        if task:has_errors() then
          local oko, said = pcall(function() return task:output(vim.log.levels.ERROR) end)
          failed[name] = { step = tostring(task.name), said = (oko and type(said) == "string") and said:sub(1, 400) or "" }
          any = true
          break
        end
      end
    end
  end)
  if not okf then return 5 end -- lazy.nvim could not be asked: nothing is known of any plugin
  local f = io.open(M.result_file(scratch), "w")
  if not f then return 5 end
  f:write(vim.json.encode({ failed = any and failed or vim.empty_dict(), raised = (not okc) and tostring(raised):sub(1, 600) or nil }))
  f:close()
  if any then return 2 end
  return okc and 0 or 3
end

---Install pending, waiting for it: true when the update's Neovim ended well.
---It is started as the head of a process group of its own, the lock is told
---that group writes, and when it has not ended in time the whole group is
---stopped: git and a build step it started do not go on writing the plugin
---folder after this returns.
---@param pending { name: string }[]
---@param config_dir string
---@param lazy_root string
---@return boolean ok, string? err
function M.update(pending, config_dir, lazy_root)
  local names = {}
  for _, p in ipairs(pending) do
    names[#names + 1] = p.name
  end
  local res
  os.remove(M.result_file()) -- an answer is this update's, or there is none
  local proc = M._system(M.update_command(config_dir, lazy_root, names), { text = true, detach = true }, function(r) res = r end)
  M.set_writer(proc.pid)
  -- It has ended when its process has: vim.system answers only once its output is closed too,
  -- and a process it left behind may hold that open long after it is gone.
  local function ended() return res ~= nil or (proc.is_closing ~= nil and proc:is_closing()) end
  local done = vim.wait(M.UPDATE_TIMEOUT_MS, ended, 50)
  if not done then
    pcall(uv.kill, -proc.pid, "sigkill") -- the group: the headless Neovim and whatever it started
    pcall(function() proc:kill(9) end)
    vim.wait(5000, function() return res ~= nil end, 50)
    stop_group(proc.pid)
    keep_log("stopped: it did not end in time", res)
    return false, "it did not end in time and was stopped"
  end
  stop_group(proc.pid) -- nothing it started outlives it, and its output is closed with what held it
  vim.wait(5000, function() return res ~= nil end, 20)
  if not res then -- a process that left its group (a daemon) still holds the output
    keep_log("ended, and its output was never closed", nil)
    return false, "it ended, and how it ended could not be read", (M.read_result())
  end
  keep_log(("exit %d"):format(res.code), res)
  local failed, raised = M.read_result()
  if res.code == 2 then return false, "a step of the update failed", failed end
  if res.code == 3 and failed then
    return false, "lazy.nvim raised: " .. vim.trim((raised or ""):match("[^\n]*") or ""):sub(1, 200), failed
  end
  if res.code ~= 0 then return false, ("exit %d"):format(res.code), failed end
  if not failed then return false, "it did not say how each plugin's update went" end
  return true, nil, failed
end

---Write the new commit of each updated plugin into lazy.nvim's lock file, in
---the format lazy.nvim writes it in. A plugin the lock file does not have is
---not added, and a lock file that cannot be read whole is left as it is.
---@param lockfile string
---@param commits table<string,string>  plugin name → its commit now
---@return boolean changed
function M.merge_lock(lockfile, commits)
  local f = io.open(lockfile, "r")
  if not f then return false end
  local text = f:read("*a")
  f:close()
  local ok, lock = pcall(vim.json.decode, text)
  if not ok or type(lock) ~= "table" then return false end
  local changed = false
  for name, commit in pairs(commits) do
    if type(lock[name]) == "table" and lock[name].commit ~= commit then
      lock[name].commit = commit
      changed = true
    end
  end
  if not changed then return false end
  local names = vim.tbl_keys(lock)
  table.sort(names)
  local lines = {}
  for _, name in ipairs(names) do
    local e = lock[name]
    if type(e) ~= "table" or type(e.branch) ~= "string" or type(e.commit) ~= "string" then return false end
    lines[#lines + 1] = ([[  %q: { "branch": %q, "commit": %q }]]):format(name, e.branch, e.commit)
  end
  local out = io.open(lockfile .. ".new", "wb")
  if not out then return false end
  out:write("{\n" .. table.concat(lines, ",\n") .. "\n}\n")
  out:close()
  return uv.fs_rename(lockfile .. ".new", lockfile) == true
end

---What `run` did, said once the start is over, through whatever shows notices by then.
local function say_later(done, kept, err, broken)
  local function say()
    if #done > 0 then M._notify("Updated at start: " .. table.concat(done, ", "), vim.log.levels.INFO) end
    if broken and #broken > 0 then
      M._notify("The update failed for: " .. table.concat(broken, ", ") .. ". Run :Lazy to see what it said.", vim.log.levels.ERROR)
    end
    if #kept > 0 then
      M._notify(
        "Not updated: " .. table.concat(kept, ", ") .. (err and (" (" .. err .. ")") or "") .. ". Run :Lazy update to see why.",
        vim.log.levels.WARN
      )
    elseif err then
      M._notify("The update did not end well (" .. err .. "). Run :Lazy to see the plugins; what it printed is in " .. M.log_file(), vim.log.levels.WARN)
    end
  end
  if vim.v.vim_did_enter == 1 then
    vim.schedule(say)
  else
    vim.api.nvim_create_autocmd("VimEnter", { once = true, callback = function() vim.schedule(say) end })
  end
end

---The check and the update. It does not raise, and returns what it did, for
---the tests and for `:lua =vim.g.autovim_startup_update`.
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
  local pending = M.pending(M.pinned(config_dir), lazy_root, state, deadline)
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
  -- From here the lock is this process's, and is given back whatever
  -- happens: a writer that was started is stopped first (update does that
  -- itself when it returns; lock_holder's writer is whatever is left).
  local ok, err = xpcall(function()
    deadline = now_ms() + M.CHECK_TIMEOUT_MS
    if not alone() then
      report.skipped = "another Neovim started meanwhile"
      return
    end
    if not M.holds() then -- this process stood still for longer than a lock lasts (a suspended machine)
      report.skipped = "the lock was lost"
      return
    end
    local parts = {}
    for _, p in ipairs(pending) do
      parts[#parts + 1] = ("%s %s → %s"):format(p.name, p.from, p.to)
      state.tried[p.name] = p.commit
    end
    M.write_state(state)
    vim.api.nvim_echo({ { "AutoVim: updating " .. table.concat(parts, ", ") .. " …" } }, false, {})
    pcall(vim.cmd, "redraw")

    local made, why_not, failed = M.update(pending, config_dir, lazy_root)
    failed = failed or {}
    local jobs = {}
    for _, p in ipairs(pending) do
      jobs[p.name] = { "git", "-C", lazy_root .. "/" .. p.name, "rev-parse", "HEAD" }
    end
    local heads = ask_all(jobs, now_ms() + M.VERIFY_TIMEOUT_MS)
    -- Each plugin by itself: updated when its checkout is at the release AND
    -- no step of its update failed; failed when a step did (its checkout may
    -- be at the release all the same: a build step runs after it); kept back
    -- otherwise. The lock file says where a checkout is, whichever it was.
    local done, kept, broken, commits = {}, {}, {}, {}
    for _, p in ipairs(pending) do
      local at_release = heads[p.name] == p.commit
      if at_release then commits[p.name] = p.commit end
      if failed[p.name] then
        broken[#broken + 1] = ("%s (%s)"):format(p.name, tostring(failed[p.name].step))
      elseif at_release then
        done[#done + 1] = ("%s %s → %s"):format(p.name, p.from, p.to)
      else
        kept[#kept + 1] = p.name
      end
    end
    M.merge_lock(config_dir .. "/lazy-lock.json", commits)
    report.updated, report.kept, report.failed = done, kept, broken
    -- a failure that is told plugin by plugin is not said a second time as the whole update's
    report.error = (not made and #broken == 0) and why_not or nil
    say_later(done, kept, report.error, broken)
  end, function(e) return tostring(e) end)
  local h = read_lock()
  if h and mine ~= nil and h.name == mine then stop_group(h.writer) end
  M.unlock()
  if not ok then report.error = err end
  return report
end

---Everything this module does at a start: first wait for an update another
---Neovim is making, then check and update as `run` says.
---@param o? table  as `run` takes
function M.before_lazy(o)
  local waited = M.wait_unlocked()
  local report = M.run(o)
  if waited > 0 then report.waited_ms = waited end
  return report
end

---before_lazy, for config/lazy.lua to call before lazy.nvim's setup: what it
---did, or `{ error = … }` when it raised. A start goes on whatever happens
---here.
---@param o? table  as `run` takes
function M.at_start(o)
  local ok, report = pcall(M.before_lazy, o)
  if ok and type(report) == "table" then return report end
  return { error = tostring(report) }
end

return M
