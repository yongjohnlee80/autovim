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
--   [3] which plugins are AutoVim's own, read from real spec files: a caret
--       pin in a stock spec, less a local folder, a commit, a disabled
--       plugin, a build step that loads the plugin, and any plugin a custom
--       spec names; no custom spec file, and no stock one without a pin, is
--       ever run.
--   [4] the release chosen inside a pin, from what a real `git ls-remote`
--       prints: an annotated tag's COMMIT, no prerelease, nothing past the pin.
--   [5] what is pending, against real repositories: behind, level, not
--       installed, already tried; a remote that never answers and a checkout
--       that never answers are both stopped at ONE deadline, the others read.
--   [6] the update itself, with the REAL lazy.nvim at the pinned revision:
--       a plugin installed at v0.1.0 by lazy.nvim is at v0.1.1 afterwards
--       (not v0.2.0, past its pin), the lock file names that commit, the lock
--       is held while it runs and free after, and a second run finds nothing
--       to do. Controls: with another Neovim running, with one that starts
--       between the check and the update, with another's update running, or
--       with no UI, the same call leaves the plugin where it was. And the
--       headless Neovim that installs the update loads no plugin: the fixture
--       plugin writes a line whenever it is loaded, and an ordinary headless
--       Neovim makes it write one.
--   [7] a release that is not reached is asked for once, said once, and not
--       asked for again.
--   [8] the update's own Neovim: lazy.nvim's startup step left out, a load of
--       a pinned plugin refused, and when neither can be arranged it does
--       nothing and the update is reported as not made (a real run with a
--       lazy.nvim that lacks the step).
--   [9] the lock: taken once, a dead holder's and an old one are nobody's;
--       a REAL second Neovim started while it is held loads no plugin until
--       it is given back.
--   [10] an update that does not end in time is stopped with everything it
--       started.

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
local function now_ms() return uv.hrtime() / 1e6 end
local function gone(pid) return uv.kill(pid, 0) ~= 0 end
local function there(path) return uv.fs_stat(path) ~= nil end -- one value: fs_stat answers three for a path that is not there

print("\n[0] isolation")
for _, what in ipairs({ "config", "data", "state", "cache" }) do
  local p = vim.fn.stdpath(what)
  ok("stdpath(" .. what .. ") is inside the sandbox", vim.startswith(p, sandbox .. "/"), p)
end
local M = require("config.startup_update")
eq("the module under test is this checkout's file", debug.getinfo(M.run, "S").source, "@" .. root .. "/lua/config/startup_update.lua")
ok("lazy.nvim's semver is the pinned checkout's",
  vim.startswith(debug.getinfo(require("lazy.manage.semver").range, "S").source, "@" .. lazy_src .. "/"))
local real_system = M._system
local me, parent = uv.os_getpid(), uv.os_getppid()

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
do -- a process list that does not answer in time is no answer
  M._system = function(cmd, opts, on_exit)
    if cmd[1] == "pgrep" then return real_system({ "sleep", "30" }, opts, on_exit) end
    return real_system(cmd, opts, on_exit)
  end
  local t0 = now_ms()
  local got = M.alone(300)
  local ms = now_ms() - t0
  M._system = real_system
  eq("not alone: the process list does not answer in the time it is given", got, false)
  ok("and it was given no longer", ms < 2500, ms)
end

-- ── [3] AutoVim's own plugins, from real spec files ───────────────────────
print("\n[3] which plugins are AutoVim's own")
local cfg, cfg2 = sandbox .. "/cfg", sandbox .. "/cfg2"
local mark = sandbox .. "/ran-a-spec-that-is-not-run"
local stock = {
  ["a.lua"] = [[return {
  -- a spec's keys are tables that begin with a string too, some with a slash in it: no plugins
  { "own/alpha", version = "^0.1.0", keys = { { "<leader>/", "<cmd>A<cr>" }, { "own/keyish", "<cmd>B<cr>", version = "^7.0.0" } } },
  { "own/beta.nvim", name = "beta", version = "^1.2.0", dependencies = { "own/alpha" } },
  { "own/gamma", version = "^0.3.0" },
  -- a plugin given as another's dependency, with its own spec there, and one under `specs`
  { "x/host", dependencies = { { "own/nested", version = "^2.0.0" } }, specs = { { "own/inspecs", version = "^3.0.0" } } },
}]],
  ["b.lua"] = ([[io.open(%q, "a"):close()
return { { "x/unpinned" } }]]):format(mark),
  ["c.lua"] = [[return {
  { "own/local", version = "^0.1.0", dir = "/somewhere" },
  { "own/dev", version = "^0.1.0", dev = true },
  { "own/off", version = "^0.1.0", enabled = false },
  { "own/bycommit", version = "^0.1.0", commit = "abc" },
  { "own/bytag", version = "^0.1.0", tag = "v0.1.0" },
  { "third/star", version = "*" },
  { "third/exact", version = "1.2.3" },
  { "own/unpinned2", version = false },
  { "own/luabuild", version = "^0.1.0", build = "build.lua", dependencies = { "own/alpha", { "own/gamma" } } },
  { "own/shbuild", version = "^0.1.0", build = "make build" },
  { "own/cmdbuild", version = "^0.1.0", build = ":Build" },
  { "own/fnbuild", version = "^0.1.0", build = function() end },
  { "own/tblbuild", version = "^0.1.0", build = { "make", ":Build" } },
}]],
  ["broken.lua"] = [[return { { "own/broken", version = "^0.1.0" ]],
}
for name, text in pairs(stock) do
  write(cfg .. "/lua/plugins/" .. name, text)
  write(cfg2 .. "/lua/plugins/" .. name, text)
end
-- custom specs: each would leave the mark if it were ever run
write(cfg .. "/lua/custom/plugins/over.lua", ([[io.open(%q, "a"):close()
return { { "own/alpha", dir = "/a/local/checkout" } }]]):format(mark))
write(cfg .. "/lua/custom/plugins/repin.lua", ([[io.open(%q, "a"):close()
return { { 'own/beta.nvim', name = "beta", version = "^1.3.0" } }]]):format(mark))
write(cfg .. "/lua/custom/plugins/fork.lua", ([[io.open(%q, "a"):close()
return { { "someone/shbuild", dir = "/x" } }]]):format(mark))
write(cfg .. "/lua/custom/plugins/other.lua", ([[io.open(%q, "a"):close()
return { { "x/another", version = "^9.9.9" } }]]):format(mark))
eq("stock specs alone: a caret pin, with no local folder, commit, tag or loading build step; a spec's keys are no plugins", M.pinned(cfg2), {
  { name = "alpha", repo = "own/alpha", version = "^0.1.0" },
  { name = "beta", repo = "own/beta.nvim", version = "^1.2.0" },
  { name = "gamma", repo = "own/gamma", version = "^0.3.0" },
  { name = "inspecs", repo = "own/inspecs", version = "^3.0.0" },
  { name = "luabuild", repo = "own/luabuild", version = "^0.1.0" },
  { name = "nested", repo = "own/nested", version = "^2.0.0" },
  { name = "shbuild", repo = "own/shbuild", version = "^0.1.0" },
})
eq("a plugin a custom spec names is left alone, whatever the spec says of it", M.pinned(cfg), {
  { name = "gamma", repo = "own/gamma", version = "^0.3.0" },
  { name = "inspecs", repo = "own/inspecs", version = "^3.0.0" },
  { name = "luabuild", repo = "own/luabuild", version = "^0.1.0" },
  { name = "nested", repo = "own/nested", version = "^2.0.0" },
})
ok("no custom spec file was run, and no stock one without a pin", uv.fs_stat(mark) == nil)
-- what the update's own Neovim must not load: every pinned plugin but one with a build step, and
-- what that one depends on (alpha and gamma, for luabuild)
eq("never loaded there: the pinned plugins that no build step needs", M.never_loaded(cfg2), { "beta", "inspecs", "nested" })
eq("and with alpha, beta and shbuild the user's own: what is left that no build step needs", M.never_loaded(cfg), { "inspecs", "nested" })
do
  local real = M.pinned(root)
  local names, carets = {}, true
  for _, p in ipairs(real) do
    names[p.name] = p.version
    if not p.version:match("^%^%d+%.%d+%.%d+$") then carets = false end
  end
  ok("this checkout's own specs: auto-core.nvim and auto-agents are pinned", names["auto-core.nvim"] ~= nil and names["auto-agents"] ~= nil, names)
  ok("this checkout's own specs: every pin is a caret", carets and #real >= 7, real)
  local never = M.never_loaded(root)
  ok("this checkout's own specs: auto-agents is never loaded by an update's Neovim; AutoDoc, which has a build step, and auto-core, which it depends on, may be",
    vim.tbl_contains(never, "auto-agents") and not vim.tbl_contains(never, "autodoc") and not vim.tbl_contains(never, "auto-core.nvim"), never)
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

-- The sandbox's own config: lazy.nvim, and the one plugin, pinned. Its init
-- calls the module as lua/config/lazy.lua does, before lazy.nvim's setup; it
-- reads the module by its path, so that the checkout's own plugin specs are
-- not on this config's runtimepath. AUTOVIM_TEST_NO_STEP stands a lazy.nvim
-- without the startup step in front of the module, for [8].
local config, data = vim.fn.stdpath("config"), vim.fn.stdpath("data")
local loaded_mark = sandbox .. "/plug-was-loaded"
write(config .. "/init.lua", [[
vim.opt.rtp:prepend(vim.env.AUTOVIM_LAZY_SOURCE)
if vim.env.AUTOVIM_TEST_NO_STEP == "1" then package.loaded["lazy.core.loader"] = { load = function() end } end
dofile(vim.env.AUTOVIM_TEST_ROOT .. "/lua/config/startup_update.lua").at_start()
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
  -- the control for [6c] and [9]: an ordinary headless Neovim loads the plugin, and the plugin says so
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
local behind = { { name = "plug", from = "v0.1.0", to = "v0.1.1", commit = c011 } }
eq("behind its pin's newest release", M.pending({ plug }, lazy_root, { tried = {} }), behind)
eq("not installed: lazy.nvim's to install", M.pending({ { name = "absent", version = "^0.1.0" } }, lazy_root, { tried = {} }), {})
eq("already tried, and still not there: not asked again", M.pending({ plug }, lazy_root, { tried = { plug = c011 } }), {})
eq("another target was tried: this one is asked", M.pending({ plug }, lazy_root, { tried = { plug = c010 } }), behind)
do -- level with its pin
  local level = sandbox .. "/level-root"
  sh({ "git", "clone", "-q", bare, level .. "/plug" })
  sh({ "git", "-C", level .. "/plug", "checkout", "-q", "--detach", "v0.1.1" })
  eq("level with its pin's newest release", M.pending({ plug }, level, { tried = {} }), {})
end
do -- a remote, and a checkout, that never answer: both stopped at the one deadline, the others still read
  for _, name in ipairs({ "slowremote", "slowlocal" }) do
    sh({ "git", "clone", "-q", bare, lazy_root .. "/" .. name })
    sh({ "git", "-C", lazy_root .. "/" .. name, "checkout", "-q", "--detach", "v0.1.0" })
  end
  local slow = {}
  M._system = function(cmd, opts, on_exit)
    local remote = cmd[4] == "ls-remote" and cmd[3]:sub(-11) == "/slowremote"
    local checkout = cmd[4] == "rev-parse" and cmd[3]:sub(-10) == "/slowlocal"
    if remote or checkout then
      local proc = real_system({ "sleep", "30" }, opts, on_exit)
      slow[#slow + 1] = proc.pid
      return proc
    end
    return real_system(cmd, opts, on_exit)
  end
  local t0 = now_ms()
  local got = M.pending(
    { plug, { name = "slowremote", version = "^0.1.0" }, { name = "slowlocal", version = "^0.1.0" } },
    lazy_root, { tried = {} }, now_ms() + 500)
  local ms = now_ms() - t0
  M._system = real_system
  eq("the one that answered is read; the two that did not are left as they are", got, behind)
  ok("the whole look took its one deadline and no longer", ms >= 450 and ms < 2500, ms)
  eq("both slow reads were started", #slow, 2)
  ok("and both are stopped", vim.wait(3000, function() return #slow == 2 and gone(slow[1]) and gone(slow[2]) end, 20))
  vim.fn.delete(lazy_root .. "/slowremote", "rf")
  vim.fn.delete(lazy_root .. "/slowlocal", "rf")
end

-- ── [6] the update, with the real lazy.nvim ───────────────────────────────
print("\n[6b] controls: the same call leaves the plugin where it is")
local notices = {}
M._notify = function(msg, level) notices[#notices + 1] = { msg, level } end
local first = { env = {}, uis = 1, args = {} }
local updates = 0 -- how many times the update's Neovim was started
M._system = function(cmd, opts, on_exit)
  if cmd[2] == "--headless" then updates = updates + 1 end
  return real_system(cmd, opts, on_exit)
end
do
  local r = M.run({ wanted = first, alone = false })
  eq("another Neovim is running: nothing is checked", { r.checked, r.skipped }, { false, "another Neovim is running" })
  eq("and the plugin is where it was", head(), c010)
  r = M.run({ wanted = { env = {}, uis = 0, args = {} }, alone = true })
  eq("no UI: nothing is checked", { r.checked, r.skipped }, { false, "no UI" })
  eq("and the plugin is where it was", head(), c010)
  -- a Neovim that starts between the check and the update: seen at the second look, under the lock
  local looks = 0
  r = M.run({ wanted = first, alone = function() looks = looks + 1 return looks == 1 end })
  eq("another Neovim started meanwhile: it was looked for twice, and the update given up",
    { looks, r.checked, r.pending, r.skipped }, { 2, true, behind, "another Neovim started meanwhile" })
  eq("the lock was given back", M.lock_holder(), nil)
  eq("and the plugin is where it was", head(), c010)
  -- another Neovim's update is running: its lock is held by a process that is alive
  write(M.lock_dir() .. "/holder", ("%d %d\n"):format(parent, os.time()))
  r = M.run({ wanted = first, alone = true })
  eq("another Neovim's update is running: this one makes none", { r.checked, r.skipped }, { true, "another Neovim's update is running" })
  eq("and the other's lock is left to it", M.lock_holder(), parent)
  vim.fn.delete(M.lock_dir(), "rf")
  eq("and the plugin is where it was", head(), c010)
  eq("in none of these was the update's Neovim started", updates, 0)
  ok("nothing was kept of a start that made no update", read(M.state_file()) == nil)
end

print("\n[6c] the first Neovim, opened on nothing: lazy.nvim installs the release inside the pin")
do
  local cmd, env = M.update_command({ "a", "b.nvim" }, { "a", "b.nvim", "c" })
  eq("the update is a headless Neovim of this program running lazy.nvim's own update, told which plugins it must not load",
    { cmd, env }, {
      { vim.v.progpath, "--headless", "+Lazy! update a b.nvim", "+qa" },
      { AUTOVIM_STARTUP_UPDATE_CHILD = "1", AUTOVIM_STARTUP_UPDATE_NEVER_LOAD = "a b.nvim c" },
    })
  local held_during
  M._system = function(c, opts, on_exit)
    if c[2] == "--headless" then held_during = { M.lock_holder(), opts.detach, opts.env.AUTOVIM_STARTUP_UPDATE_NEVER_LOAD } end
    return real_system(c, opts, on_exit)
  end
  local r = M.run({ wanted = first, alone = true })
  M._system = real_system
  eq("what was pending", r.pending, behind)
  eq("what was updated, and nothing kept back", { r.updated, r.kept, r.error }, { { "plug v0.1.0 → v0.1.1" }, {} })
  eq("the plugin is at v0.1.1's commit, not v0.2.0's", head(), c011)
  eq("while it ran this process held the lock, and it ran as the head of its own process group, told what it must not load",
    held_during, { me, true, "plug" })
  eq("and the lock is free afterwards", M.lock_holder(), nil)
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
local c012
do
  c012 = commit("five")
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
  eq("and the lock is free", M.lock_holder(), nil)
  vim.api.nvim_exec_autocmds("VimEnter", {})
  vim.wait(1000, function() return #notices > 0 end, 10)
  eq("and said, once, as a warning", notices, { { "Not updated: plug. Run :Lazy update to see why.", vim.log.levels.WARN } })
  notices = {}
  r = M.run({ wanted = first, alone = true })
  eq("the next start does not ask again", { asked, r.checked, r.pending }, { 1, true, {} })
  M._system = real_system
end

-- ── [8] the update's own Neovim ───────────────────────────────────────────
print("\n[8] the update's own Neovim loads none of the pinned plugins, or does nothing")
do
  local real = require("lazy.core.loader")
  ok("lazy.nvim, at the pinned revision, has the startup step and the loader by those names",
    type(real.startup) == "function" and type(real.load) == "function")
  local child = { AUTOVIM_STARTUP_UPDATE_CHILD = "1", AUTOVIM_STARTUP_UPDATE_NEVER_LOAD = "a b.nvim" }
  local started, loads = 0, {}
  local function loader()
    return { startup = function() started = started + 1 end, load = function(p, reason) loads[#loads + 1] = { p, reason } end }
  end
  local L = loader()
  local startup, load = L.startup, L.load
  eq("any other Neovim: nothing is changed", { M.quiet_child({}, L), L.startup == startup, L.load == load }, { false, true, true })
  eq("the update's own: both are replaced", { M.quiet_child(child, L), L.startup == startup, L.load == load }, { true, false, false })
  L.startup()
  eq("the startup step does nothing there", started, 0)
  local function refused(arg) return (pcall(L.load, arg, "why")) == false end
  eq("a load of a plugin it must not load is refused: by name, as a plugin, in a list",
    { refused("a"), refused({ name = "b.nvim" }), refused({ "c", { name = "a" } }) }, { true, true, true })
  eq("and nothing of those reached lazy.nvim's loader", loads, {})
  L.load("c", "why")
  L.load({ { name = "d" }, "e" }, "why")
  eq("any other plugin is loaded as asked", loads, { { "c", "why" }, { { { name = "d" }, "e" }, "why" } })
  for what, lacking in pairs({
    ["no startup step"] = { load = function() end },
    ["no loader"] = { startup = function() end },
    ["a loader that is no table"] = 42,
  }) do
    local before = vim.deepcopy(lacking)
    eq("a lazy.nvim with " .. what .. ": not arranged, and nothing changed",
      { M.quiet_child(child, lacking), vim.deep_equal(lacking, before) }, { false, true })
  end
  -- before_lazy in the update's own Neovim: it goes on when it is arranged, and ends at once when it is not
  local exits = {}
  M._exit = function(code) exits[#exits + 1] = code end
  eq("arranged: the update's Neovim goes on", { M.before_lazy({ env = child, loader = loader() }), exits }, { { child = true }, {} })
  eq("not arranged: it ends, with the code that says so",
    { M.before_lazy({ env = child, loader = { load = function() end } }), exits }, { { child = true, refused = true }, { M.CHILD_REFUSED } })
  exits = {}
  eq("at_start, when the module itself fails there: it ends too",
    { M.at_start({ env = child, loader = setmetatable({}, { __index = function() error("broken", 0) end }) }), exits },
    { { error = "broken" }, { M.CHILD_REFUSED } })
  M._exit = function(code) os.exit(code) end

  -- the real thing: an update whose Neovim finds a lazy.nvim without the startup step
  local state = M.read_state()
  state.tried = {}
  M.write_state(state)
  vim.env.AUTOVIM_TEST_NO_STEP = "1"
  local r = M.run({ wanted = first, alone = true })
  vim.env.AUTOVIM_TEST_NO_STEP = nil
  eq("with a lazy.nvim that lacks the step, the update is not made, and says why",
    { r.updated, r.kept, r.error }, { {}, { "plug" }, "lazy.nvim could not be kept from loading plugins there" })
  eq("the plugin is where it was", head(), c011)
  eq("and no plugin was loaded there", read(loaded_mark), nil)
  vim.api.nvim_exec_autocmds("VimEnter", {})
  vim.wait(1000, function() return #notices > 0 end, 10)
  eq("it is said, once, with the reason",
    notices, { { "Not updated: plug (lazy.nvim could not be kept from loading plugins there). Run :Lazy update to see why.", vim.log.levels.WARN } })
  notices = {}
  -- and with the step there again, the real update reaches the release
  state = M.read_state()
  state.tried = {}
  M.write_state(state)
  r = M.run({ wanted = first, alone = true })
  eq("with nothing in its way, the real update reaches it", { r.updated, head() }, { { "plug v0.1.1 → v0.1.2" }, c012 })
  eq("and still no plugin was loaded by an update's own Neovim", read(loaded_mark), nil)
  notices = {}
end

-- ── [9] the lock ──────────────────────────────────────────────────────────
print("\n[9] a plugin folder being written is not read")
do
  eq("free to begin with", M.lock_holder(), nil)
  eq("taken by this process", { M.lock(), M.lock_holder() }, { true, me })
  eq("not taken twice", M.lock(), false)
  eq("nothing waits on its own lock", M.wait_unlocked(), 0)
  M.unlock()
  eq("given back, and its folder gone", { M.lock_holder() == nil, there(M.lock_dir()) }, { true, false })
  -- a holder that is no longer a process (a pid just ended)
  local p = vim.system({ "true" })
  local dead_pid = p.pid
  p:wait(5000)
  vim.wait(2000, function() return gone(dead_pid) end, 20)
  write(M.lock_dir() .. "/holder", ("%d %d\n"):format(dead_pid, os.time()))
  ok("the holder written is a process that has ended", gone(dead_pid), dead_pid)
  eq("a dead holder's lock is nobody's, and is taken away", { M.lock_holder() == nil, there(M.lock_dir()) }, { true, false })
  write(M.lock_dir() .. "/holder", ("%d %d\n"):format(parent, os.time() - 100000))
  eq("a lock older than an update may run is nobody's, and is taken away", { M.lock_holder() == nil, there(M.lock_dir()) }, { true, false })
  vim.fn.mkdir(M.lock_dir(), "p")
  eq("a lock with no holder in it is nobody's, and is taken away", { M.lock_holder() == nil, there(M.lock_dir()) }, { true, false })
  write(M.lock_dir() .. "/holder", ("%d %d\n"):format(parent, os.time()))
  eq("a live holder's fresh lock is its own, and cannot be taken", { M.lock_holder(), M.lock() }, { parent, false })
  M.unlock()
  eq("nor given back by another", M.lock_holder(), parent)
  vim.fn.delete(M.lock_dir(), "rf")

  -- a REAL second Neovim, started while the lock is held: it loads nothing until the lock is given back
  vim.fn.delete(loaded_mark)
  ok("this process takes the lock", M.lock())
  local ended
  local second = vim.system({ vim.v.progpath, "--headless", "+qa" }, { text = true }, function(res) ended = res end)
  vim.wait(2500, function() return ended ~= nil end, 50)
  eq("with the lock held for 2.5 s, the second Neovim has neither ended nor loaded the plugin",
    { ended == nil, read(loaded_mark) }, { true, nil })
  M.unlock()
  vim.wait(60000, function() return ended ~= nil end, 50)
  eq("with the lock given back, it goes on, loads the plugin and ends well",
    { ended and ended.code, read(loaded_mark) }, { 0, "loaded\n" })
  ok("it said that it was waiting", ended ~= nil and ((ended.stdout or "") .. (ended.stderr or "")):find("another Neovim is installing a plugin update", 1, true) ~= nil,
    ended)
  if ended == nil then second:kill(9) end
  vim.fn.delete(loaded_mark)
end

-- ── [10] an update that does not end ──────────────────────────────────────
print("\n[10] an update that does not end in time is stopped with everything it started")
do
  local child_file = sandbox .. "/update-child.pid"
  local group_pid
  M._system = function(cmd, opts, on_exit)
    if cmd[2] == "--headless" then
      -- a stand-in that starts a process of its own and then hangs, as a build step would
      local proc = real_system({ "sh", "-c", "sleep 30 & echo $! > " .. child_file .. "; sleep 30" }, opts, on_exit)
      group_pid = proc.pid
      return proc
    end
    return real_system(cmd, opts, on_exit)
  end
  local limit = M.UPDATE_TIMEOUT_MS
  M.UPDATE_TIMEOUT_MS = 600
  local t0 = now_ms()
  local done, err = M.update({ { name = "plug" } }, { "plug" })
  local ms = now_ms() - t0
  M.UPDATE_TIMEOUT_MS = limit
  M._system = real_system
  eq("it is reported as not made, and why", { done, err }, { false, "it did not end in time and was stopped" })
  ok("after its time and no longer", ms >= 550 and ms < 8000, ms)
  local grandchild = tonumber(vim.trim(read(child_file) or ""))
  ok("the stand-in had started a process of its own", type(group_pid) == "number" and type(grandchild) == "number", { group_pid, grandchild })
  ok("both are stopped", vim.wait(3000, function() return group_pid and grandchild and gone(group_pid) and gone(grandchild) end, 20))
end

print(("\n%d passed, %d failed"):format(pass, fail))
os.exit(fail == 0 and 0 or 1)
