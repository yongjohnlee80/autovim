-- config.startup_update — AutoVim's own plugins, updated inside their pins
-- when the first Neovim starts (Johno, 2026-12-29).
--
-- Run through its runner, which makes the sandbox and the pinned lazy.nvim:
--   tests/run-startup-update.sh
-- (it runs `nvim --headless -u NONE -l tests/startup-update.lua`).
--
-- What this suite shows:
--   [0] isolation: every XDG root is the sandbox's, and the module under test
--       is this checkout's file, not an installed config's.
--   [1] which starts check at all: the switch, the update's own Neovim, no
--       UI, a start on a file.
--   [2] another Neovim running means nothing is touched; an unknown answer
--       counts as another.
--   [3] which plugins are pinned, read from real spec files: a custom spec
--       over a stock one, a local folder, a commit, a disabled plugin; and a
--       spec file with no pin is never run.
--   [4] the release chosen inside a pin, from what a real `git ls-remote`
--       prints: an annotated tag's COMMIT, no prerelease, nothing past the pin.
--   [5] what is pending, against real repositories: behind, level, not
--       installed, already tried, and a remote that never answers (stopped at
--       the deadline, the others still read).
--   [6] the update itself, with the REAL lazy.nvim at the pinned revision:
--       a plugin installed at v0.1.0 by lazy.nvim is at v0.1.1 afterwards
--       (not v0.2.0, past its pin), the lock file names that commit, and a
--       second run finds nothing to do. Controls: with another Neovim running,
--       or with no UI, the same call leaves the plugin where it was. And the
--       headless Neovim that installs the update loads no plugin: the fixture
--       plugin writes a line whenever it is loaded, and an ordinary headless
--       Neovim makes it write one.
--   [7] a release lazy.nvim does not reach is asked for once, said once, and
--       not asked for again.

-- ── sandbox, asserted BEFORE the first module load ────────────────────────
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
local sandbox = assert(vim.env.AUTOVIM_TEST_SANDBOX, "run through tests/run-startup-update.sh")
local lazy_src = assert(vim.env.AUTOVIM_LAZY_SOURCE, "AUTOVIM_LAZY_SOURCE: the pinned lazy.nvim (the runner provides it)")
assert(vim.startswith(lazy_src, sandbox .. "/"), "lazy.nvim source escaped the sandbox")
vim.opt.runtimepath:prepend(lazy_src)
vim.opt.runtimepath:prepend(root) -- REQUIRED: ahead of any installed config
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path
vim.env.AUTOVIM_TEST_ROOT = root -- the sandbox's own init reads the module under test from here
for _, k in ipairs({ "GIT_AUTHOR_NAME", "GIT_COMMITTER_NAME" }) do
  vim.env[k] = "suite"
end
for _, k in ipairs({ "GIT_AUTHOR_EMAIL", "GIT_COMMITTER_EMAIL" }) do
  vim.env[k] = "suite@example.invalid"
end

local uv = vim.uv or vim.loop
local pass, fail = 0, 0
local function ok(name, cond, detail)
  if cond then
    pass = pass + 1
    print("  PASS  " .. name)
  else
    fail = fail + 1
    print("  FAIL  " .. name .. (detail ~= nil and ("  — " .. (type(detail) == "string" and detail or vim.inspect(detail))) or ""))
  end
end
local function eq(name, got, want) ok(name, vim.deep_equal(got, want), { got = got, want = want }) end

---Run a command that must succeed; its output, trimmed.
local function sh(cmd, cwd)
  local res = vim.system(cmd, { text = true, cwd = cwd }):wait(120000)
  assert(res.code == 0, table.concat(cmd, " ") .. " → " .. tostring(res.code) .. "\n" .. (res.stderr or ""))
  return vim.trim(res.stdout or "")
end
local function write(path, text)
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  local f = assert(io.open(path, "w"))
  f:write(text)
  f:close()
end
local function read(path)
  local f = io.open(path, "r")
  if not f then return nil end
  local t = f:read("*a")
  f:close()
  return t
end

print("\n[0] isolation")
for _, what in ipairs({ "config", "data", "state", "cache" }) do
  local p = vim.fn.stdpath(what)
  ok("stdpath(" .. what .. ") is inside the sandbox", vim.startswith(p, sandbox .. "/"), p)
end
local M = require("config.startup_update")
eq("the module under test is this checkout's file", debug.getinfo(M.run, "S").source, "@" .. root .. "/lua/config/startup_update.lua")
ok("lazy.nvim's semver is the pinned checkout's",
  vim.startswith(debug.getinfo(require("lazy.manage.semver").range, "S").source, "@" .. lazy_src .. "/"))

-- ── [1] which starts check ────────────────────────────────────────────────
print("\n[1] which starts check at all")
local a_dir, a_file = sandbox .. "/a-dir", sandbox .. "/a-file.txt"
vim.fn.mkdir(a_dir, "p")
write(a_file, "x")
local function wanted(o)
  local yes, why = M.wanted(o)
  return { yes, why }
end
eq("opened on nothing, with a UI", wanted({ env = {}, uis = 1, args = {} }), { true })
eq("opened on a folder", wanted({ env = {}, uis = 1, args = { a_dir } }), { true })
eq("opened on a file", wanted({ env = {}, uis = 1, args = { a_file } }), { false, "opened on a file" })
eq("opened on a folder and a file", wanted({ env = {}, uis = 1, args = { a_dir, a_file } }), { false, "opened on a file" })
eq("opened on a file that is not there yet", wanted({ env = {}, uis = 1, args = { sandbox .. "/new.txt" } }), { false, "opened on a file" })
eq("no UI", wanted({ env = {}, uis = 0, args = {} }), { false, "no UI" })
eq("switched off", wanted({ env = { AUTOVIM_NO_STARTUP_UPDATE = "1" }, uis = 1, args = {} }), { false, "switched off" })
eq("the switch set to anything else is not off", wanted({ env = { AUTOVIM_NO_STARTUP_UPDATE = "0" }, uis = 1, args = {} }), { true })
eq("the update's own Neovim", wanted({ env = { AUTOVIM_STARTUP_UPDATE_CHILD = "1" }, uis = 1, args = {} }), { false, "the update's own Neovim" })
-- the real boundary: this very process is a headless Neovim
eq("this headless run, asked with nothing given, has no UI", wanted(nil), { false, "no UI" })

-- ── [2] another Neovim ────────────────────────────────────────────────────
print("\n[2] another Neovim running")
eq("this process and its terminal UI are not others", M.others({ 10, 11 }, 11, 10), {})
eq("a third is", M.others({ 10, 11, 42 }, 11, 10), { 42 })
eq("this process alone, started by no Neovim", M.others({ 11 }, 11, 1), {})
local real_system = M._system
local function with_pgrep(code, stdout, fn)
  M._system = function(cmd, opts, on_exit)
    if cmd[1] == "pgrep" then
      return { wait = function() return { code = code, stdout = stdout } end }
    end
    return real_system(cmd, opts, on_exit)
  end
  local got = fn()
  M._system = real_system
  return got
end
local me, parent = uv.os_getpid(), uv.os_getppid()
eq("alone: pgrep lists this process and its parent only", with_pgrep(0, me .. "\n" .. parent .. "\n", M.alone), true)
eq("not alone: pgrep lists one more", with_pgrep(0, me .. "\n" .. parent .. "\n999999\n", M.alone), false)
eq("not alone: pgrep answers that there is none (no answer of this process)", with_pgrep(1, "", M.alone), false)
eq("not alone: pgrep fails", with_pgrep(2, "", M.alone), false)
do -- the real pgrep, asked as alone() asks it, lists this process
  local name = vim.fn.fnamemodify(vim.v.progpath, ":t")
  local res = vim.system({ "pgrep", "-x", "-u", tostring(uv.getuid()), name }, { text = true }):wait(5000)
  local listed = false
  for line in (res.stdout or ""):gmatch("[^\n]+") do
    if tonumber(vim.trim(line)) == me then listed = true end
  end
  ok("the real pgrep, by this program's name, lists this process", res.code == 0 and listed, res)
  ok("alone() answers a boolean on the real process list", type(M.alone()) == "boolean")
end

-- ── [3] pinned plugins, from real spec files ──────────────────────────────
print("\n[3] which plugins are pinned")
local cfg, cfg2 = sandbox .. "/cfg", sandbox .. "/cfg2"
local mark = sandbox .. "/ran-a-spec-with-no-pin"
local stock = {
  ["a.lua"] = [[return {
  { "own/alpha", version = "^0.1.0" },
  { "own/beta.nvim", name = "beta", version = "^1.2.0", dependencies = { "own/alpha" } },
}]],
  ["b.lua"] = ([[io.open(%q, "w"):close()
return { { "x/unpinned" } }]]):format(mark),
  ["c.lua"] = [[return {
  { "own/local", version = "^0.1.0", dir = "/somewhere" },
  { "own/dev", version = "^0.1.0", dev = true },
  { "own/off", version = "^0.1.0", enabled = false },
  { "own/bycommit", version = "^0.1.0", commit = "abc" },
  { "own/bytag", version = "^0.1.0", tag = "v0.1.0" },
  { "own/star", version = "*" },
  { "own/unpinned2", version = false },
}]],
  ["broken.lua"] = [[return { { "own/broken", version = "^0.1.0" ]],
}
for name, text in pairs(stock) do
  write(cfg .. "/lua/plugins/" .. name, text)
  write(cfg2 .. "/lua/plugins/" .. name, text)
end
write(cfg .. "/lua/custom/plugins/over.lua", [[return { { "own/alpha", dir = "/a/local/checkout" } }]])
write(cfg .. "/lua/custom/plugins/repin.lua", [[return { { "own/beta.nvim", name = "beta", version = "^1.3.0" } }]])
write(cfg .. "/lua/custom/plugins/other.lua", ([[io.open(%q, "w"):close()
return { { "x/another" } }]]):format(mark))
eq("stock specs alone", M.pinned(cfg2), {
  { name = "alpha", repo = "own/alpha", version = "^0.1.0" },
  { name = "beta", repo = "own/beta.nvim", version = "^1.2.0" },
  { name = "star", repo = "own/star", version = "*" },
})
eq("a custom spec counts over the stock one: a local folder takes a plugin out, a pin is replaced", M.pinned(cfg), {
  { name = "beta", repo = "own/beta.nvim", version = "^1.3.0" },
  { name = "star", repo = "own/star", version = "*" },
})
ok("a spec file with no pin was never run", uv.fs_stat(mark) == nil)
do
  local real = M.pinned(root)
  local names, carets = {}, true
  for _, p in ipairs(real) do
    names[p.name] = p.version
    if not p.version:match("^%^%d+%.%d+%.%d+$") then carets = false end
  end
  ok("this checkout's own specs: auto-core.nvim and auto-agents are pinned", names["auto-core.nvim"] ~= nil and names["auto-agents"] ~= nil, names)
  ok("this checkout's own specs: every pin is a caret", carets and #real >= 7, real)
end

-- ── the fixture plugin: a real repository, a bare remote, real tags ───────
local work, bare = sandbox .. "/work/plug", sandbox .. "/remotes/plug.git"
vim.fn.mkdir(work, "p")
sh({ "git", "init", "-q", "-b", "main", work })
local function commit(text)
  write(work .. "/lua/plug/init.lua", "return " .. vim.inspect(text) .. "\n")
  sh({ "git", "-C", work, "add", "-A" })
  sh({ "git", "-C", work, "commit", "-q", "-m", text })
  return sh({ "git", "-C", work, "rev-parse", "HEAD" })
end
local c010 = commit("one")
sh({ "git", "-C", work, "tag", "v0.1.0" }) -- a lightweight tag
vim.fn.mkdir(vim.fn.fnamemodify(bare, ":h"), "p")
sh({ "git", "clone", "-q", "--bare", work, bare })
sh({ "git", "-C", work, "remote", "add", "origin", bare })

-- The sandbox's own config: lazy.nvim, and the one plugin, pinned.
local config, data = vim.fn.stdpath("config"), vim.fn.stdpath("data")
local loaded_mark = sandbox .. "/plug-was-loaded"
write(config .. "/init.lua", [[
vim.opt.rtp:prepend(vim.env.AUTOVIM_LAZY_SOURCE)
-- as lua/config/lazy.lua does before lazy.nvim's setup; read by its path, so
-- that the checkout's own plugin specs are not on this config's runtimepath
dofile(vim.env.AUTOVIM_TEST_ROOT .. "/lua/config/startup_update.lua").quiet_child()
require("lazy").setup({
  spec = { { import = "plugins" } },
  checker = { enabled = false },
  change_detection = { enabled = false },
  git = { filter = false },
})
]])
write(config .. "/lua/plugins/plug.lua", ([[
return { {
  %q, url = %q, version = %q, lazy = false, -- loaded at every start, and saying so
  config = function()
    local f = assert(io.open(%q, "a"))
    f:write("loaded\n")
    f:close()
  end,
} }
]]):format("fake/plug", bare, "^0.1.0", loaded_mark))
local installed = data .. "/lazy/plug"
local function head() return sh({ "git", "-C", installed, "rev-parse", "HEAD" }) end

print("\n[6a] lazy.nvim installs the plugin at the only release there is")
do
  local res = vim.system({ vim.v.progpath, "--headless", "+Lazy! install", "+qa" }, { text = true }):wait(120000)
  ok("the headless install ended well", res.code == 0, res)
  ok("the plugin is installed by lazy.nvim", uv.fs_stat(installed .. "/.git") ~= nil)
  eq("at v0.1.0", uv.fs_stat(installed .. "/.git") and head(), c010)
  -- the control for [6c]: an ordinary headless Neovim loads the plugin, and the plugin says so
  eq("an ordinary headless Neovim loaded the plugin", read(loaded_mark), "loaded\n")
  vim.fn.delete(loaded_mark)
end

-- Now the remote moves on: a patch release (annotated), a prerelease, a new
-- minor line, and a tag that is no version.
local c011 = commit("two")
sh({ "git", "-C", work, "tag", "-a", "v0.1.1", "-m", "v0.1.1" })
commit("three")
sh({ "git", "-C", work, "tag", "v0.1.2-rc1" })
local c020 = commit("four")
sh({ "git", "-C", work, "tag", "-a", "v0.2.0", "-m", "v0.2.0" })
sh({ "git", "-C", work, "tag", "not-a-version" })
sh({ "git", "-C", work, "push", "-q", "origin", "main", "--tags" })

-- ── [4] the release chosen inside a pin ───────────────────────────────────
print("\n[4] the release chosen inside a pin")
local refs = sh({ "git", "ls-remote", "--tags", bare })
ok("the remote lists an annotated tag twice (its object, and its commit)", refs:find("refs/tags/v0.1.1^{}", 1, true) ~= nil, refs)
ok("the annotated tag's own id is not its commit", not refs:find(c011 .. "\trefs/tags/v0.1.1\n", 1, true))
eq("^0.1.0: the newest patch, by its commit", M.target(refs, "^0.1.0"), { tag = "v0.1.1", commit = c011 })
eq("^0.2.0: the next line", M.target(refs, "^0.2.0"), { tag = "v0.2.0", commit = c020 })
eq("^0.3.0: nothing there", M.target(refs, "^0.3.0"), nil)
eq("a lightweight tag is its commit", M.target(c010 .. "\trefs/tags/v0.1.0\n", "^0.1.0"), { tag = "v0.1.0", commit = c010 })
eq("no tags at all", M.target("", "^0.1.0"), nil)

-- ── [5] what is pending ───────────────────────────────────────────────────
print("\n[5] what is pending")
local lazy_root = data .. "/lazy"
local plug = { name = "plug", repo = "fake/plug", version = "^0.1.0" }
eq("behind its pin's newest release", M.pending({ plug }, lazy_root, { tried = {} }),
  { { name = "plug", from = "v0.1.0", to = "v0.1.1", commit = c011 } })
eq("not installed: lazy.nvim's to install", M.pending({ { name = "absent", version = "^0.1.0" } }, lazy_root, { tried = {} }), {})
eq("already tried, and still not there: not asked again", M.pending({ plug }, lazy_root, { tried = { plug = c011 } }), {})
eq("another target was tried: this one is asked", M.pending({ plug }, lazy_root, { tried = { plug = c010 } }),
  { { name = "plug", from = "v0.1.0", to = "v0.1.1", commit = c011 } })
do -- level with its pin
  local level = sandbox .. "/level-root"
  sh({ "git", "clone", "-q", bare, level .. "/plug" })
  sh({ "git", "-C", level .. "/plug", "checkout", "-q", "--detach", "v0.1.1" })
  eq("level with its pin's newest release", M.pending({ plug }, level, { tried = {} }), {})
end
do -- a remote that never answers is stopped at the deadline, and the others are still read
  sh({ "git", "clone", "-q", bare, lazy_root .. "/slow" })
  sh({ "git", "-C", lazy_root .. "/slow", "checkout", "-q", "--detach", "v0.1.0" })
  local slow_pid
  M._system = function(cmd, opts, on_exit)
    if cmd[4] == "ls-remote" and cmd[3]:sub(-5) == "/slow" then
      local proc = real_system({ "sleep", "30" }, opts, on_exit)
      slow_pid = proc.pid
      return proc
    end
    return real_system(cmd, opts, on_exit)
  end
  local t0 = uv.hrtime()
  local got = M.pending({ plug, { name = "slow", version = "^0.1.0" } }, lazy_root, { tried = {} }, 500)
  local ms = (uv.hrtime() - t0) / 1e6
  M._system = real_system
  eq("the one that answered is read, the one that did not is left as it is", got,
    { { name = "plug", from = "v0.1.0", to = "v0.1.1", commit = c011 } })
  ok("it waited for the deadline and no longer", ms >= 450 and ms < 3000, ms)
  ok("the remote's process was started", type(slow_pid) == "number")
  local gone = vim.wait(3000, function() return slow_pid ~= nil and uv.kill(slow_pid, 0) ~= 0 end, 20)
  ok("and is stopped", gone)
  vim.fn.delete(lazy_root .. "/slow", "rf")
end

-- ── [6] the update, with the real lazy.nvim ───────────────────────────────
print("\n[6b] controls: the same call leaves the plugin where it is")
local notices = {}
M._notify = function(msg, level) notices[#notices + 1] = { msg, level } end
local first = { env = {}, uis = 1, args = {} }
do
  local r = M.run({ wanted = first, alone = false })
  eq("another Neovim is running: nothing is checked", { r.checked, r.skipped }, { false, "another Neovim is running" })
  eq("and the plugin is where it was", head(), c010)
  r = M.run({ wanted = { env = {}, uis = 0, args = {} }, alone = true })
  eq("no UI: nothing is checked", { r.checked, r.skipped }, { false, "no UI" })
  eq("and the plugin is where it was", head(), c010)
  ok("nothing was kept of a start that checked nothing", read(M.state_file()) == nil)
end

print("\n[6c] the first Neovim, opened on nothing: lazy.nvim installs the release inside the pin")
do
  local cmd, env = M.update_command({ "a", "b.nvim" })
  eq("the update is a headless Neovim of this program running lazy.nvim's own update",
    { cmd, env }, { { vim.v.progpath, "--headless", "+Lazy! update a b.nvim", "+qa" }, { AUTOVIM_STARTUP_UPDATE_CHILD = "1" } })
  local r = M.run({ wanted = first, alone = true })
  eq("what was pending", r.pending, { { name = "plug", from = "v0.1.0", to = "v0.1.1", commit = c011 } })
  eq("what was updated, and nothing kept back", { r.updated, r.kept, r.error }, { { "plug v0.1.0 → v0.1.1" }, {} })
  eq("the plugin is at v0.1.1's commit, not v0.2.0's", head(), c011)
  eq("the Neovim that installed it loaded no plugin", read(loaded_mark), nil)
  local lock = read(config .. "/lazy-lock.json") or ""
  ok("lazy.nvim's lock file names that commit", lock:find(c011, 1, true) ~= nil, lock)
  eq("what was tried is kept", vim.json.decode(read(M.state_file()) or "{}"), { tried = { plug = c011 } })
  ok("nothing is said before the start is over", #notices == 0, notices)
  vim.api.nvim_exec_autocmds("VimEnter", {}) -- a script run has no start to finish: end it here
  vim.wait(1000, function() return #notices > 0 end, 10)
  eq("and once it is, the update is said, once", notices, { { "Updated at start: plug v0.1.0 → v0.1.1", vim.log.levels.INFO } })
  notices = {}
  r = M.run({ wanted = first, alone = true })
  eq("a second start finds nothing to do", { r.checked, r.pending, r.updated }, { true, {} })
  eq("and the plugin stays", head(), c011)
end

-- ── [7] a release lazy.nvim does not reach ────────────────────────────────
print("\n[7] a release that is not reached is asked for once")
do
  local c012 = commit("five")
  sh({ "git", "-C", work, "tag", "-a", "v0.1.2", "-m", "v0.1.2" })
  sh({ "git", "-C", work, "push", "-q", "origin", "main", "--tags" })
  local asked = 0
  M._system = function(cmd, opts, on_exit)
    if cmd[2] == "--headless" then -- the update, held back: it ends well and changes nothing
      asked = asked + 1
      return real_system({ "true" }, opts, on_exit)
    end
    return real_system(cmd, opts, on_exit)
  end
  local r = M.run({ wanted = first, alone = true })
  eq("it was asked for", { asked, r.pending }, { 1, { { name = "plug", from = "v0.1.1", to = "v0.1.2", commit = c012 } } })
  eq("it is reported as kept back", { r.updated, r.kept }, { {}, { "plug" } })
  vim.api.nvim_exec_autocmds("VimEnter", {})
  vim.wait(1000, function() return #notices > 0 end, 10)
  eq("and said, once, as a warning", notices, { { "Not updated: plug. Run :Lazy update to see why.", vim.log.levels.WARN } })
  notices = {}
  r = M.run({ wanted = first, alone = true })
  eq("the next start does not ask again", { asked, r.checked, r.pending }, { 1, true, {} })
  M._system = real_system
  -- and the real update still reaches it once nothing holds it back
  local state = M.read_state()
  state.tried = {}
  M.write_state(state)
  r = M.run({ wanted = first, alone = true })
  eq("with nothing holding it back, the real update reaches it", { r.updated, head() }, { { "plug v0.1.1 → v0.1.2" }, c012 })
  eq("and still no plugin was loaded by an update's own Neovim", read(loaded_mark), nil)
end

-- ── [8] the update's own Neovim leaves out lazy.nvim's startup step ───────
print("\n[8] the update's own Neovim loads nothing")
do
  local Loader = require("lazy.core.loader")
  local startup = Loader.startup
  ok("lazy.nvim, at the pinned revision, has the startup step by that name", type(startup) == "function")
  eq("any other Neovim: nothing is changed", { M.quiet_child({}), Loader.startup == startup }, { false, true })
  eq("the update's own: the step is left out", { M.quiet_child({ AUTOVIM_STARTUP_UPDATE_CHILD = "1" }), Loader.startup == startup }, { true, false })
  Loader.startup = startup
end

print(("\n%d passed, %d failed"):format(pass, fail))
os.exit(fail == 0 and 0 or 1)
