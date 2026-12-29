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
--   [1] which starts check at all: the switch, no UI, a start on a file.
--   [2] another Neovim running means nothing is touched; an unknown answer
--       counts as another.
--   [3] which plugins are AutoVim's own, read from real spec files: a caret
--       pin in a stock spec, less a local folder, a commit, a disabled
--       plugin, a build step that loads the plugin, and any plugin a custom
--       spec names; no custom spec file, and no stock one without a pin, is
--       ever run. And what the update's own Neovim is given of them: where a
--       plugin comes from, its pin and its build step, nothing that loads it.
--   [4] the release chosen inside a pin, from what a real `git ls-remote`
--       prints: an annotated tag's COMMIT, no prerelease, nothing past the pin.
--   [5] what is pending, against real repositories: behind, level, not
--       installed, already tried; a remote that never answers and a checkout
--       that never answers are both stopped at ONE deadline, the others read.
--   [6] the update itself, with the REAL lazy.nvim at the pinned revision and
--       the REAL second Neovim this module starts: a plugin installed at
--       v0.1.0 by lazy.nvim is at v0.1.1 afterwards (not v0.2.0, past its
--       pin); the real lock file has that commit and every other line of it
--       as before; the lock is held while it runs, names the writing process
--       group, and is free after. That Neovim loads no plugin (the fixture
--       plugin writes a line whenever it is loaded, and an ordinary headless
--       Neovim makes it write one), reads no custom spec (a custom spec file
--       there leaves a mark when it is run) and installs nothing that is
--       merely missing (that spec's plugin, with a `:command` build step).
--       Controls: with another Neovim running, with one that starts between
--       the check and the update, with another's update running, or with no
--       UI, the same call leaves the plugin where it was.
--   [7] a release that is not reached is asked for once, said once, and not
--       asked for again.
--   [8] what goes wrong: a name that is no pinned plugin (the real second
--       Neovim ends with 4 and does nothing), a second Neovim that cannot be
--       started, and a failure after the lock is taken, which gives it back.
--   [8b] a build step that fails: the plugin is reported as failed, with
--       the step, not as updated, though its checkout is at the release.
--   [8c] lazy.nvim's own command raising after the plugins' steps: said as
--       itself, each plugin still judged by its own steps.
--   [9] the lock: taken once; a newer lock is not taken away by one who
--       judged an older one dead; held while its Neovim OR its writer lives (a
--       REAL second Neovim waits on a lock whose Neovim is dead and whose
--       writer still runs, and goes on when the writer ends); a lock older
--       than an update may run is taken away only after its writer is
--       stopped; and a REAL second Neovim started while this process holds
--       it loads no plugin until it is given back.
--   [10] an update that does not end in time is stopped with everything it
--       started, and one that ends leaves nothing it started running.
--   [11] the real lock file: one plugin's commit changed, in lazy.nvim's own
--       format, nothing added, nothing touched when it cannot be read.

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
---A process that has ended: its pid names nobody.
local function ended_pid()
  local p = vim.system({ "true" })
  local pid = p.pid
  p:wait(5000)
  vim.wait(2000, function() return gone(pid) end, 20)
  return pid
end
---A process group that stays: its head's pid (which is the group's id).
local function sleeper()
  return vim.system({ "sleep", "60" }, { detach = true }).pid
end
---A process group that stays and whose head looks like the update's own Neovim, as a lock's writer
---does (its command line names the update's script): its head's pid. The shell stays as the head:
---it has a command left to run after the sleep.
local function writer_like()
  return vim.system({ "sh", "-c", "sleep 60; :", "startup_update_child.lua" }, { detach = true }).pid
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
eq("the update's own Neovim runs this checkout's script, the module's neighbour",
  { M.child_script(), there(M.child_script()) }, { root .. "/lua/config/startup_update_child.lua", true })
local real_system = M._system
local real_child_script = M.child_script
local me, parent = uv.os_getpid(), uv.os_getppid()
---The line of the lock that is there, or nil: the text of its one file.
local function lock_line()
  local names = there(M.lock_dir()) and vim.fn.readdir(M.lock_dir()) or {}
  for _, name in ipairs(names) do
    if name:match("^gen%.") and not name:match("%.new$") then return read(M.lock_dir() .. "/" .. name), name end
  end
  return nil
end
---The real lock file of a config, read: {} when it is not there or is no JSON (half written).
local function lock_file(config_dir)
  local okd, v = pcall(vim.json.decode, read(config_dir .. "/lazy-lock.json") or "{}")
  return (okd and type(v) == "table") and v or {}
end
---Put a lock there as another process would have left it; its file's name.
local fakes = 0
local function fake_lock(pid, at, writer)
  fakes = fakes + 1
  local name = ("gen.%d.%d.%d"):format(pid, at, fakes)
  write(M.lock_dir() .. "/" .. name, ("%d %d %d\n"):format(pid, at, writer or 0))
  return name
end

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
  { "own/alpha", version = "^0.1.0", lazy = false, opts = { x = 1 }, config = function() end, init = function() end,
    keys = { { "<leader>/", "<cmd>A<cr>" }, { "own/keyish", "<cmd>B<cr>", version = "^7.0.0" } } },
  { "own/beta.nvim", name = "beta", version = "^1.2.0", dependencies = { "own/alpha" } },
  { "own/gamma", version = "^0.3.0", url = "https://example.invalid/gamma.git", branch = "stable", submodules = false },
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
local gamma = { name = "gamma", repo = "own/gamma", version = "^0.3.0", url = "https://example.invalid/gamma.git", branch = "stable", submodules = false }
eq("stock specs alone: a caret pin, with no local folder, commit, tag or loading build step; a spec's keys are no plugins", M.pinned(cfg2), {
  { name = "alpha", repo = "own/alpha", version = "^0.1.0" },
  { name = "beta", repo = "own/beta.nvim", version = "^1.2.0" },
  gamma,
  { name = "inspecs", repo = "own/inspecs", version = "^3.0.0" },
  { name = "luabuild", repo = "own/luabuild", version = "^0.1.0", build = "build.lua" },
  { name = "nested", repo = "own/nested", version = "^2.0.0" },
  { name = "shbuild", repo = "own/shbuild", version = "^0.1.0", build = "make build" },
})
eq("a plugin a custom spec names is left alone, whatever the spec says of it", M.pinned(cfg), {
  gamma,
  { name = "inspecs", repo = "own/inspecs", version = "^3.0.0" },
  { name = "luabuild", repo = "own/luabuild", version = "^0.1.0", build = "build.lua" },
  { name = "nested", repo = "own/nested", version = "^2.0.0" },
})
ok("no custom spec file was run, and no stock one without a pin", not there(mark))
eq("what the update's own Neovim is given: where each comes from, its pin, its build step, marked lazy; no setup, no keys, nothing it depends on",
  M.child_specs(cfg2, { "luabuild", "alpha", "gamma", "nothere", "cmdbuild" }), {
    { "own/alpha", name = "alpha", version = "^0.1.0", lazy = true },
    { "own/gamma", name = "gamma", version = "^0.3.0", url = "https://example.invalid/gamma.git", branch = "stable", submodules = false, lazy = true },
    { "own/luabuild", name = "luabuild", version = "^0.1.0", build = "build.lua", lazy = true },
  })
eq("and nothing of a plugin the user's own spec names", M.child_specs(cfg, { "alpha", "beta", "shbuild" }), {})
do
  local real = M.pinned(root)
  local names, carets = {}, true
  for _, p in ipairs(real) do
    names[p.name] = p.version
    if not p.version:match("^%^%d+%.%d+%.%d+$") then carets = false end
  end
  ok("this checkout's own specs: auto-core.nvim and auto-agents are pinned", names["auto-core.nvim"] ~= nil and names["auto-agents"] ~= nil, names)
  ok("this checkout's own specs: every pin is a caret", carets and #real >= 7, real)
  local agents = M.child_specs(root, { "auto-agents" })
  eq("this checkout's auto-agents, as the update's Neovim is given it: no setup of it can run there",
    agents, { { "yongjohnlee80/auto-agents", name = "auto-agents", version = names["auto-agents"], lazy = true } })
end

-- ── the fixture plugin: a real repository, a bare remote, real tags ───────
local work, bare = sandbox .. "/work/plug", sandbox .. "/remotes/plug.git"
vim.fn.mkdir(work, "p")
sh({ "git", "init", "-q", "-b", "main", work })
-- The plugin says when a file of its own is sourced: that is what loading it does, whatever its
-- spec says (the update's own Neovim is given a spec with no `config` in it).
local sourced_mark = sandbox .. "/plug-own-file-was-sourced"
local function commit(text)
  write(work .. "/plugin/mark.lua", ('local f = io.open(%q, "a")\nif f then\n  f:write("sourced\\n")\n  f:close()\nend\n'):format(sourced_mark))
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

-- The sandbox's own config, for an ORDINARY Neovim: lazy.nvim, the one
-- plugin, pinned, and the custom layer's specs when there are any. Its init
-- calls the module as lua/config/lazy.lua does, before lazy.nvim's setup; it
-- reads the module by its path, so that the checkout's own plugin specs are
-- not on this config's runtimepath. The update's own Neovim never reads it.
local config, data = vim.fn.stdpath("config"), vim.fn.stdpath("data")
local loaded_mark = sandbox .. "/plug-was-loaded"
local custom_mark = sandbox .. "/custom-spec-was-read"
write(config .. "/init.lua", [[
vim.opt.rtp:prepend(vim.env.AUTOVIM_LAZY_SOURCE)
dofile(vim.env.AUTOVIM_TEST_ROOT .. "/lua/config/startup_update.lua").at_start()
local custom = vim.fn.isdirectory(vim.fn.stdpath("config") .. "/lua/custom/plugins") == 1
require("lazy").setup({
  spec = { { import = "plugins" }, custom and { import = "custom.plugins" } or nil },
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
local lazy_root = data .. "/lazy"
local function head() return sh({ "git", "-C", installed, "rev-parse", "HEAD" }) end
-- lazy.nvim itself where the update's Neovim looks for it: in the plugins' folder
sh({ "git", "clone", "-q", "--no-hardlinks", lazy_src, lazy_root .. "/lazy.nvim" })
-- on a branch, as a bootstrap's clone is (`--branch=stable`): lazy.nvim names a checkout's branch in
-- the lock file it writes, and raises for one it can name none for ([8c])
local lazy_head = sh({ "git", "-C", lazy_src, "rev-parse", "HEAD" })
sh({ "git", "-C", lazy_root .. "/lazy.nvim", "checkout", "-q", "-B", "stable", lazy_head })

print("\n[6a] lazy.nvim installs the plugin at the only release there is")
do
  local res = vim.system({ vim.v.progpath, "--headless", "+Lazy! install", "+qa" }, { text = true }):wait(120000)
  ok("the headless install ended well", res.code == 0, res)
  ok("the plugin is installed by lazy.nvim", there(installed .. "/.git"))
  eq("at v0.1.0", there(installed .. "/.git") and head(), c010)
  -- the control for [6c] and [9]: an ordinary headless Neovim loads the plugin, and the plugin says so
  eq("an ordinary headless Neovim loaded the plugin: its setup ran, and its own file was sourced",
    { read(loaded_mark), read(sourced_mark) }, { "loaded\n", "sourced\n" })
  vim.fn.delete(loaded_mark)
  vim.fn.delete(sourced_mark)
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
local function is_update(cmd) return cmd[2] == "--clean" and cmd[4] == "-l" end
---What a stand-in for the update's own Neovim runs to say, as the real one does, that no plugin's
---update failed.
local function says_none_failed()
  return ("mkdir -p %s && printf '{\"failed\":{}}' > %s"):format(vim.fn.shellescape(M.scratch_dir()), vim.fn.shellescape(M.result_file()))
end
local updates = 0 -- how many times the update's Neovim was started
M._system = function(cmd, opts, on_exit)
  if is_update(cmd) then updates = updates + 1 end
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
  -- this process stood still for longer than a lock lasts, and another took its lock away: seen
  -- before anything is written, and the release is not marked as tried
  r = M.run({ wanted = first, alone = function()
    if M.holds() then vim.fn.delete(M.lock_dir(), "rf") end -- as the other process does, once the lock is old
    return true
  end })
  eq("its lock taken away meanwhile: the update is given up", { r.checked, r.pending, r.skipped, r.updated }, { true, behind, "the lock was lost" })
  eq("and the plugin is where it was, the release still to be tried", { head(), M.read_state().tried }, { c010, {} })
  -- another Neovim's update is running: its lock is held by a process that is alive
  fake_lock(parent, os.time())
  r = M.run({ wanted = first, alone = true })
  eq("another Neovim's update is running: this one makes none", { r.checked, r.skipped }, { true, "another Neovim's update is running" })
  eq("and the other's lock is left to it", M.lock_holder(), parent)
  vim.fn.delete(M.lock_dir(), "rf")
  eq("and the plugin is where it was", head(), c010)
  eq("in none of these was the update's Neovim started", updates, 0)
  ok("nothing was kept of a start that made no update", read(M.state_file()) == nil)
end

print("\n[6c] the first Neovim, opened on nothing: a second, small Neovim installs the release inside the pin")
do
  eq("the update is a headless Neovim of this program, started clean to run the module's script alone",
    M.update_command("/cfg", "/lazy", { "a", "b.nvim" }),
    { vim.v.progpath, "--clean", "--headless", "-l", M.child_script(), "/cfg", "/lazy", M.scratch_dir(), "a", "b.nvim" })
  -- the user's own layer: a spec file that says when it is run, with a plugin that is not installed
  -- and whose build step is a command (lazy.nvim loads a plugin to run one)
  write(config .. "/lua/custom/plugins/extra.lua", ([[
io.open(%q, "a"):close()
return { { "fake/extra", url = %q, build = ":ExtraBuild", lazy = false } }
]]):format(custom_mark, bare))
  local before = vim.json.decode((assert(read(config .. "/lazy-lock.json"), "the install left no lock file")))
  local at_start, writer_seen, child_pid
  M._system = function(c, opts, on_exit)
    if is_update(c) then
      at_start = { M.lock_holder(), opts.detach }
      local proc = real_system(c, opts, on_exit)
      child_pid = proc.pid
      return proc
    end
    if child_pid and c[4] == "rev-parse" then writer_seen = lock_line() end -- read again after the update, the lock still held
    return real_system(c, opts, on_exit)
  end
  local r = M.run({ wanted = first, alone = true })
  M._system = real_system
  eq("what was pending", r.pending, behind)
  ok("what was updated, and nothing kept back or failed",
    vim.deep_equal({ r.updated, r.kept, r.failed, r.error }, { { "plug v0.1.0 → v0.1.1" }, {}, {} }), { r = r, log = read(M.log_file()) })
  ok("what its Neovim printed is kept, with how it ended", (read(M.log_file()) or ""):match("^%S+  exit 0\n%-%-%- stdout\n") ~= nil, read(M.log_file()))
  eq("the plugin is at v0.1.1's commit, not v0.2.0's", head(), c011)
  eq("when it was started this process held the lock, and it was started as the head of a process group of its own", at_start, { me, true })
  ok("and the lock then named that group as the one that writes",
    type(child_pid) == "number" and (writer_seen or ""):match("^" .. me .. " %d+ " .. child_pid .. "\n$") ~= nil, { child_pid, writer_seen })
  eq("the lock is free afterwards", M.lock_holder(), nil)
  eq("the Neovim that installed it loaded no plugin: no setup ran, and no file of the plugin's own was sourced",
    { read(loaded_mark), read(sourced_mark) }, {})
  ok("it read no custom spec", not there(custom_mark))
  ok("and installed nothing that was merely missing", not there(lazy_root .. "/extra"))
  local after = lock_file(config)
  eq("the real lock file has the plugin's new commit", after.plug, { branch = before.plug.branch, commit = c011 })
  before.plug.commit = c011
  eq("and every other line of it as before", after, before)
  ok("that Neovim's own lock file is in the scratch folder", there(M.scratch_dir() .. "/lazy-lock.json"))
  eq("what was tried is kept", vim.json.decode(read(M.state_file()) or "{}"), { tried = { plug = c011 } })
  ok("nothing is said before the start is over", #notices == 0, notices)
  vim.api.nvim_exec_autocmds("VimEnter", {}) -- a script run has no start to finish: end it here
  vim.wait(1000, function() return #notices > 0 end, 10)
  eq("and once it is, the update is said, once", notices, { { "Updated at start: plug v0.1.0 → v0.1.1", vim.log.levels.INFO } })
  notices = {}
  r = M.run({ wanted = first, alone = true })
  eq("a second start finds nothing to do", { r.checked, r.pending, r.updated }, { true, {} })
  eq("and the plugin stays", head(), c011)
  vim.fn.delete(config .. "/lua/custom", "rf")
end

-- ── [7] a release lazy.nvim does not reach ────────────────────────────────
print("\n[7] a release that is not reached is asked for once")
local c012
local function untried()
  local state = M.read_state()
  state.tried = {}
  M.write_state(state)
end
do
  c012 = commit("five")
  sh({ "git", "-C", work, "tag", "-a", "v0.1.2", "-m", "v0.1.2" })
  sh({ "git", "-C", work, "push", "-q", "origin", "main", "--tags" })
  local asked = 0
  M._system = function(cmd, opts, on_exit)
    if is_update(cmd) then -- the update, held back: it ends well and changes nothing
      asked = asked + 1
      return real_system({ "sh", "-c", says_none_failed() }, opts, on_exit)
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

-- ── [8] what goes wrong ───────────────────────────────────────────────────
print("\n[8] what goes wrong leaves the plugins as they were and the lock free")
do
  -- the real second Neovim, asked for a name that is none of AutoVim's own
  local cmd = M.update_command(config, lazy_root, { "plug", "nothere" })
  local res = vim.system(cmd, { text = true }):wait(120000)
  eq("a name that is no pinned plugin: the update's Neovim ends with 4 and does nothing", { res.code, head() }, { 4, c011 })

  -- a pinned plugin that is not installed is lazy.nvim's to install at an ordinary start: the
  -- update's Neovim, asked for it, installs nothing
  write(config .. "/lua/plugins/ghost.lua", ('return { { "fake/ghost", url = %q, version = "^0.1.0", lazy = true } }\n'):format(bare))
  eq("a pinned plugin that is not installed is one of AutoVim's own", M.child_specs(config, { "ghost" }),
    { { "fake/ghost", name = "ghost", url = bare, version = "^0.1.0", lazy = true } })
  res = vim.system(M.update_command(config, lazy_root, { "ghost" }), { text = true }):wait(120000)
  ok("and the update's Neovim, asked for it, ends and installs nothing",
    (res.code == 0 or res.code == 2) and not there(lazy_root .. "/ghost"), { res.code, there(lazy_root .. "/ghost"), read(M.result_file()) })
  vim.fn.delete(config .. "/lua/plugins/ghost.lua")

  -- a failure after the lock is taken: the lock is given back, and the start goes on
  untried()
  M._system = function(c, opts, on_exit)
    if is_update(c) then error("the update could not be started", 0) end
    return real_system(c, opts, on_exit)
  end
  local okr, r = pcall(M.run, { wanted = first, alone = true })
  M._system = real_system
  eq("a failure after the lock is taken does not reach the caller, and is reported",
    { okr, type(r) == "table" and r.error }, { true, "the update could not be started" })
  eq("the lock was given back", { M.lock_holder() == nil, there(M.lock_dir()) }, { true, false })
  eq("and the plugin is where it was", head(), c011)

  -- a second Neovim that cannot be started as it should (its script is not there)
  untried()
  M.child_script = function() return sandbox .. "/no-such-script.lua" end
  r = M.run({ wanted = first, alone = true })
  M.child_script = real_child_script
  ok("the update's Neovim cannot run: the update is reported as not made, with its exit",
    vim.deep_equal({ r.updated, r.kept }, { {}, { "plug" } }) and type(r.error) == "string" and r.error:match("^exit %d+$") ~= nil, r)
  eq("the lock is free, and the plugin where it was", { M.lock_holder() == nil, head() }, { true, c011 })
  eq("and no plugin was loaded on the way", { read(loaded_mark), read(sourced_mark) }, {})
  vim.api.nvim_exec_autocmds("VimEnter", {})
  vim.wait(1000, function() return #notices > 0 end, 10)
  notices = {}

  -- and with nothing in its way, the real update reaches the release
  untried()
  r = M.run({ wanted = first, alone = true })
  eq("with nothing in its way, the real update reaches it", { r.updated, head() }, { { "plug v0.1.1 → v0.1.2" }, c012 })
  eq("and still no plugin was loaded by an update's own Neovim", { read(loaded_mark), read(sourced_mark) }, {})
  vim.api.nvim_exec_autocmds("VimEnter", {})
  vim.wait(1000, function() return #notices > 0 end, 10)
  notices = {}
end

-- ── [8b] a step of one plugin's update that fails ─────────────────────────
print("\n[8b] a plugin whose build step fails is reported as failed, not as updated")
do
  local build_mark = sandbox .. "/build-ran"
  -- a release whose build step (a build.lua, which lazy.nvim runs without loading the plugin) says
  -- it ran and then fails
  write(work .. "/build.lua", ([[
local f = assert(io.open(%q, "a"))
f:write("six\n")
f:close()
error("the build step of six fails on purpose")
]]):format(build_mark))
  local c013 = commit("six")
  sh({ "git", "-C", work, "tag", "-a", "v0.1.3", "-m", "v0.1.3" })
  sh({ "git", "-C", work, "push", "-q", "origin", "main", "--tags" })
  local code
  M._system = function(c, opts, on_exit)
    if is_update(c) then
      return real_system(c, opts, function(res)
        code = res.code
        on_exit(res)
      end)
    end
    return real_system(c, opts, on_exit)
  end
  local r = M.run({ wanted = first, alone = true })
  M._system = real_system
  eq("it was asked for", r.pending, { { name = "plug", from = "v0.1.2", to = "v0.1.3", commit = c013 } })
  eq("the build step ran, in the update's own Neovim", read(build_mark), "six\n")
  eq("that Neovim ended saying a step failed", code, 2)
  local said = M.read_result() or {}
  ok("and said which plugin's, which step, and what the step said",
    type(said.plug) == "table" and said.plug.step == "build" and tostring(said.plug.said):find("fails on purpose", 1, true) ~= nil, said)
  eq("the checkout is at the release all the same: the build step runs after it", head(), c013)
  eq("the plugin is reported as failed, with the step, and not as updated or kept back",
    { r.updated, r.kept, r.failed, r.error }, { {}, {}, { "plug (build)" } })
  eq("the lock file says where the checkout is", (lock_file(config).plug or {}).commit, c013)
  eq("the lock is free, and no plugin was loaded", { M.lock_holder(), read(loaded_mark), read(sourced_mark) }, {})
  vim.api.nvim_exec_autocmds("VimEnter", {})
  vim.wait(1000, function() return #notices > 0 end, 10)
  eq("and it is said, once, as an error", notices,
    { { "The update failed for: plug (build). Run :Lazy to see what it said.", vim.log.levels.ERROR } })
  notices = {}

  -- the next release's build step ends well: that one is an update
  write(work .. "/build.lua", ([[
local f = assert(io.open(%q, "a"))
f:write("seven\n")
f:close()
]]):format(build_mark))
  local c014 = commit("seven")
  sh({ "git", "-C", work, "tag", "-a", "v0.1.4", "-m", "v0.1.4" })
  sh({ "git", "-C", work, "push", "-q", "origin", "main", "--tags" })
  r = M.run({ wanted = first, alone = true })
  eq("a build step that ends well: the plugin is reported as updated, and nothing as failed",
    { r.updated, r.kept, r.failed, r.error, head(), read(build_mark) },
    { { "plug v0.1.3 → v0.1.4" }, {}, {}, nil, c014, "six\nseven\n" })
  eq("its Neovim said that nothing failed", M.read_result(), {})
  vim.api.nvim_exec_autocmds("VimEnter", {})
  vim.wait(1000, function() return #notices > 0 end, 10)
  eq("and it is said as an update", notices, { { "Updated at start: plug v0.1.3 → v0.1.4", vim.log.levels.INFO } })
  notices = {}

  -- [8c] lazy.nvim's own command raises once every plugin's steps are done: its lock file's step
  -- asserts on a checkout it can name no branch for (here lazy.nvim's own, its HEAD detached and
  -- its remote's default branch unknown). The plugin is still judged by its own steps.
  print("\n[8c] lazy.nvim raising after the plugins' steps is said as itself, and each plugin still judged by its own")
  local lz = lazy_root .. "/lazy.nvim"
  sh({ "git", "-C", lz, "checkout", "-q", "--detach", lazy_head })
  pcall(sh, { "git", "-C", lz, "remote", "set-head", "origin", "--delete" })
  local c015 = commit("eight")
  sh({ "git", "-C", work, "tag", "-a", "v0.1.5", "-m", "v0.1.5" })
  sh({ "git", "-C", work, "push", "-q", "origin", "main", "--tags" })
  M._system = function(c, opts, on_exit)
    if is_update(c) then
      return real_system(c, opts, function(res)
        code = res.code
        on_exit(res)
      end)
    end
    return real_system(c, opts, on_exit)
  end
  code = nil
  r = M.run({ wanted = first, alone = true })
  M._system = real_system
  sh({ "git", "-C", lz, "checkout", "-q", "-B", "stable", lazy_head })
  local failed_then, raised_then = M.read_result()
  ok("that Neovim ended saying its command raised, with no plugin's step failed, and kept what was raised",
    code == 3 and vim.deep_equal(failed_then, {}) and type(raised_then) == "string" and raised_then:find("assertion failed", 1, true) ~= nil,
    { code = code, failed = failed_then, raised = raised_then, log = read(M.log_file()) })
  ok("the plugin, whose own steps all ended well, is reported as updated, and what was raised as the update's error",
    vim.deep_equal({ r.updated, r.kept, r.failed, head() }, { { "plug v0.1.4 → v0.1.5" }, {}, {}, c015 })
      and type(r.error) == "string" and r.error:match("^lazy%.nvim raised: .*assertion failed") ~= nil, r)
  eq("the real lock file has its commit", (lock_file(config).plug or {}).commit, c015)
  eq("and the lock is free", M.lock_holder(), nil)
  vim.api.nvim_exec_autocmds("VimEnter", {})
  vim.wait(1000, function() return #notices > 1 end, 10)
  ok("both are said: the update, and that it did not end well, with where what it printed is kept",
    #notices == 2 and vim.deep_equal(notices[1], { "Updated at start: plug v0.1.4 → v0.1.5", vim.log.levels.INFO })
      and notices[2][2] == vim.log.levels.WARN and notices[2][1]:find("lazy.nvim raised: ", 1, true) ~= nil
      and notices[2][1]:find(M.log_file(), 1, true) ~= nil, notices)
  notices = {}
end

-- ── [9] the lock ──────────────────────────────────────────────────────────
print("\n[9] a plugin folder being written is not read")
---Start a real, ordinary second Neovim; `ended` is set when it ends.
local function second_neovim()
  local s = { ended = nil }
  s.proc = vim.system({ vim.v.progpath, "--headless", "+qa" }, { text = true }, function(res) s.ended = res end)
  return s
end
do
  eq("free to begin with", M.lock_holder(), nil)
  eq("taken by this process", { M.lock(), M.lock_holder() }, { true, me })
  eq("not taken twice", M.lock(), false)
  eq("nothing waits on its own lock", M.wait_unlocked(), 0)
  M.set_writer(424242)
  ok("it can be told which process group writes for it", (lock_line() or ""):match("^" .. me .. " %d+ 424242\n$") ~= nil, { lock_line() })
  M.unlock()
  eq("given back, and its folder gone", { M.lock_holder() == nil, there(M.lock_dir()) }, { true, false })

  local dead = ended_pid()
  ok("a pid that has ended names nobody", gone(dead), dead)
  fake_lock(dead, os.time())
  eq("a dead holder's lock, with no writer, is nobody's and is taken away", { M.lock_holder() == nil, there(M.lock_dir()) }, { true, false })
  fake_lock(dead, os.time(), ended_pid())
  eq("so is one whose writer has ended too", { M.lock_holder() == nil, there(M.lock_dir()) }, { true, false })
  fake_lock(parent, os.time() - 100000)
  eq("a lock older than an update may run is nobody's, and is taken away", { M.lock_holder() == nil, there(M.lock_dir()) }, { true, false })
  -- what is left of a lock taken away: an empty folder, or one with a line that was being written
  vim.fn.mkdir(M.lock_dir(), "p")
  eq("a folder with no file in it is no lock, and a look clears it", { M.lock_holder(), there(M.lock_dir()) }, { nil, false })
  write(M.lock_dir() .. "/gen.1.2.3.new", "1 2 3\n")
  eq("nor is one with only a line that was being written", { M.lock_holder(), there(M.lock_dir()) }, { nil, false })
  -- the taking itself, with no look before it (as when two processes both found it free): one
  -- rename, which takes the place of a folder left empty and fails on a lock
  local look = M.lock_holder
  M.lock_holder = function() return nil end
  vim.fn.mkdir(M.lock_dir(), "p")
  eq("the lock is put in the place of a folder left empty", { M.lock(), look() }, { true, me })
  M.unlock()
  local theirs = fake_lock(parent, os.time())
  local their_line = lock_line()
  eq("and is not put where a lock is: the other's stays as it was", { M.lock(), M.holds(), { lock_line() } }, { false, false, { their_line, theirs } })
  M.lock_holder = look
  local left = vim.fn.glob(M.lock_dir() .. ".making.*", false, true)
  eq("nothing is left of the try", left, {})
  eq("a live holder's fresh lock is its own, and cannot be taken", { M.lock_holder(), M.lock() }, { parent, false })
  M.unlock()
  eq("nor given back by another", M.lock_holder(), parent)
  vim.fn.delete(M.lock_dir(), "rf")

  -- what a process that died while making a lock left beside its place: cleared once it is old
  local old_try, new_try = M.lock_dir() .. ".making.1.1", M.lock_dir() .. ".making.2.2"
  write(old_try .. "/gen.1.1.1", "1 1 0\n")
  write(new_try .. "/gen.2.2.2", "2 2 0\n")
  uv.fs_utime(old_try, os.time() - 3600, os.time() - 3600)
  eq("this process holds the lock only while it has it", { M.holds(), M.lock(), M.holds() }, { false, true, true })
  eq("an old try's folder is cleared at the next taking, a new one left to its maker", { there(old_try), there(new_try) }, { false, true })
  M.unlock()
  eq("and not after it gave it back", M.holds(), false)
  vim.fn.delete(new_try, "rf")

  -- two processes that both judged an old lock dead: the second to act must not take away the
  -- fresh lock the first has put in its place since
  local old = fake_lock(dead, os.time())
  M._reclaim(old) -- the first takes the old lock away …
  local fresh = fake_lock(parent, os.time()) -- … and a fresh one is there, held by a live process
  M._reclaim(old) -- the second, still holding the old lock's name, acts now
  eq("a lock taken since is not taken away by one who judged the old one dead", { M.lock_holder(), (select(2, lock_line())) }, { parent, fresh })
  vim.fn.delete(M.lock_dir(), "rf")

  -- an old lock whose writer still runs: the writer is stopped BEFORE the lock is taken away
  local hung = writer_like()
  vim.wait(500, function() return false end, 50) -- its shell has started its sleep
  fake_lock(dead, os.time() - 100000, hung)
  eq("an old lock whose writer still runs: nobody's", M.lock_holder(), nil)
  ok("and its writer was stopped first", gone(hung), hung)
  ok("the lock is gone", not there(M.lock_dir()))

  -- the same, the writer's first process gone and one it started still running: the group's id
  -- can have been given to no other, so it is the writer's, and is stopped
  local child_file = sandbox .. "/orphan.pid"
  local head = vim.system({ "sh", "-c", "sleep 60 & echo $! > " .. child_file .. "; exit 0" }, { detach = true })
  local group = head.pid
  head:wait(5000)
  local orphan = tonumber(vim.trim(read(child_file) or ""))
  ok("a group whose first process has ended and whose member runs", type(orphan) == "number" and gone(group) and not gone(orphan), { group, orphan })
  fake_lock(dead, os.time() - 100000, group)
  eq("an old lock whose writer's first process is gone: nobody's", M.lock_holder(), nil)
  ok("and what was left of the writer was stopped first", orphan ~= nil and vim.wait(3000, function() return gone(orphan) end, 20), orphan)

  -- an old lock whose writer's id now names ANOTHER group, started since: that one is no writer
  -- of this lock's, and is left alone
  local stranger = sleeper()
  fake_lock(dead, os.time() - 100000, stranger)
  eq("an old lock whose writer's id is another group's now: nobody's, and taken away", { M.lock_holder(), there(M.lock_dir()) }, { nil, false })
  ok("and that group was not stopped", not gone(stranger), stranger)
  uv.kill(-stranger, "sigkill")

  -- the Neovim that took the lock has died, and the writer it started still runs: the lock holds
  local writer = sleeper()
  fake_lock(dead, os.time(), writer)
  eq("a lock whose Neovim is dead and whose writer runs is held, by the writer", M.lock_holder(), writer)
  eq("and cannot be taken", M.lock(), false)
  vim.fn.delete(loaded_mark)
  local s = second_neovim()
  vim.wait(2500, function() return s.ended ~= nil end, 50)
  eq("a REAL second Neovim started now has, after 2.5 s, neither ended nor loaded the plugin", { s.ended == nil, read(loaded_mark) }, { true, nil })
  uv.kill(-writer, "sigkill") -- the writer ends
  vim.wait(60000, function() return s.ended ~= nil end, 50)
  eq("when the writer ends it goes on, loads the plugin and ends well", { s.ended and s.ended.code, read(loaded_mark) }, { 0, "loaded\n" })
  ok("and the dead Neovim's lock is gone", not there(M.lock_dir()))
  if s.ended == nil then s.proc:kill(9) end

  -- a REAL second Neovim, started while this process holds the lock
  vim.fn.delete(loaded_mark)
  ok("this process takes the lock", M.lock())
  s = second_neovim()
  vim.wait(2500, function() return s.ended ~= nil end, 50)
  eq("with the lock held for 2.5 s, the second Neovim has neither ended nor loaded the plugin", { s.ended == nil, read(loaded_mark) }, { true, nil })
  M.unlock()
  vim.wait(60000, function() return s.ended ~= nil end, 50)
  eq("with the lock given back, it goes on, loads the plugin and ends well", { s.ended and s.ended.code, read(loaded_mark) }, { 0, "loaded\n" })
  ok("it said that it was waiting",
    s.ended ~= nil and ((s.ended.stdout or "") .. (s.ended.stderr or "")):find("another Neovim is installing a plugin update", 1, true) ~= nil, s.ended)
  if s.ended == nil then s.proc:kill(9) end
  vim.fn.delete(loaded_mark)
end

-- ── [10] an update that does not end, and one that leaves something behind ─
print("\n[10] nothing an update started goes on writing after it")
do
  local child_file = sandbox .. "/update-child.pid"
  local group_pid
  local function stand_in(script)
    M._system = function(cmd, opts, on_exit)
      if is_update(cmd) then
        local proc = real_system({ "sh", "-c", script }, opts, on_exit)
        group_pid = proc.pid
        return proc
      end
      return real_system(cmd, opts, on_exit)
    end
  end
  -- a stand-in that starts a process of its own and then hangs, as a build step would
  stand_in("sleep 30 & echo $! > " .. child_file .. "; sleep 30")
  local limit = M.UPDATE_TIMEOUT_MS
  M.UPDATE_TIMEOUT_MS = 600
  ok("this process takes the lock", M.lock())
  local t0 = now_ms()
  local done, err = M.update({ { name = "plug" } }, config, lazy_root)
  local ms = now_ms() - t0
  M.UPDATE_TIMEOUT_MS = limit
  eq("an update that does not end is reported as not made, and why", { done, err }, { false, "it did not end in time and was stopped" })
  ok("after its time and no longer", ms >= 550 and ms < 8000, ms)
  local grandchild = tonumber(vim.trim(read(child_file) or ""))
  ok("the stand-in had started a process of its own", type(group_pid) == "number" and type(grandchild) == "number", { group_pid, grandchild })
  ok("both are stopped", vim.wait(3000, function() return group_pid and grandchild and gone(group_pid) and gone(grandchild) end, 20))
  ok("the lock named the group while it ran", (lock_line() or ""):match(" " .. tostring(group_pid) .. "\n$") ~= nil, { lock_line() })

  -- a stand-in that ends well and leaves a process of its own behind, with an output of its own
  -- (as a program that goes on in the background has)
  vim.fn.delete(child_file)
  stand_in("sleep 30 > /dev/null 2>&1 & echo $! > " .. child_file .. "; " .. says_none_failed() .. "; exit 0")
  local failed
  t0 = now_ms()
  done, err, failed = M.update({ { name = "plug" } }, config, lazy_root)
  ms = now_ms() - t0
  grandchild = tonumber(vim.trim(read(child_file) or ""))
  eq("an update that ends well, saying no plugin's failed, is reported so", { done, err, failed }, { true, nil, {} })
  ok("and what it left running is stopped before this returns, long before that would have ended by itself",
    type(grandchild) == "number" and gone(grandchild) and ms < 15000, { grandchild, ms })

  -- the same, the process left behind holding the update's own output open: the update has ended
  -- when its process has, and is not waited for until what it left lets go of its output
  vim.fn.delete(child_file)
  stand_in("sleep 30 & echo $! > " .. child_file .. "; " .. says_none_failed() .. "; exit 0")
  t0 = now_ms()
  done, err, failed = M.update({ { name = "plug" } }, config, lazy_root)
  ms = now_ms() - t0
  grandchild = tonumber(vim.trim(read(child_file) or ""))
  eq("an update whose process has ended is reported, with what it left holding its output", { done, err, failed }, { true, nil, {} })
  ok("it was not waited for until that let go, and that was stopped",
    type(grandchild) == "number" and gone(grandchild) and ms < 15000, { grandchild, ms })

  -- and one that left the update's process group (a daemon, here by setsid) and holds the output:
  -- it is not this module's to stop, and the update is not waited for until it lets go
  if vim.fn.executable("setsid") == 1 then
    vim.fn.delete(child_file)
    stand_in("setsid sleep 30 & echo $! > " .. child_file .. "; " .. says_none_failed() .. "; exit 0")
    t0 = now_ms()
    done, err, failed = M.update({ { name = "plug" } }, config, lazy_root)
    ms = now_ms() - t0
    eq("an update that left a process outside its group holding its output: its end could not be read, what its plugins' steps said could",
      { done, err, failed }, { false, "it ended, and how it ended could not be read", {} })
    ok("and it was not waited for until that process let go", ms < 15000, ms)
    local daemon = tonumber(vim.trim(read(child_file) or ""))
    if daemon then pcall(uv.kill, daemon, "sigkill") end
    vim.wait(3000, function() return daemon == nil or gone(daemon) end, 20)
  end

  -- one that ends well and says nothing of its plugins is not taken for an update; nor is what an
  -- earlier one said taken for its answer
  stand_in("exit 0")
  done, err, failed = M.update({ { name = "plug" } }, config, lazy_root)
  eq("an update that ends well without saying how each plugin's went is not reported as made",
    { done, err, failed }, { false, "it did not say how each plugin's update went" })
  -- one that says a plugin's step failed, and ends as the real one does then
  stand_in(("mkdir -p %s && printf '%s' > %s; exit 2"):format(vim.fn.shellescape(M.scratch_dir()),
    '{"failed":{"plug":{"step":"git.checkout","said":"no"}}}', vim.fn.shellescape(M.result_file())))
  done, err, failed = M.update({ { name = "plug" } }, config, lazy_root)
  M._system = real_system
  eq("an update that says a plugin's step failed is reported as not made, with what it said",
    { done, err, failed }, { false, "a step of the update failed", { plug = { step = "git.checkout", said = "no" } } })
  M.unlock()
end

-- ── [11] the real lock file ───────────────────────────────────────────────
print("\n[11] the real lock file gets one plugin's commit, as lazy.nvim writes it")
do
  local lf = sandbox .. "/a-lazy-lock.json"
  local as_lazy = '{\n  "LazyVim": { "branch": "main", "commit": "aaa" },\n  "plug": { "branch": "main", "commit": "old" },\n  "zeta.nvim": { "branch": "dev", "commit": "ccc" }\n}\n'
  write(lf, as_lazy)
  eq("a plugin's commit is changed", M.merge_lock(lf, { plug = "new", absent = "zzz" }), true)
  eq("in lazy.nvim's own format, every other line as it was, and no plugin added",
    read(lf), (as_lazy:gsub('"old"', '"new"')))
  local once = read(lf)
  eq("nothing to change: nothing is written", { M.merge_lock(lf, { plug = "new" }), read(lf) }, { false, once })
  write(lf, "not json")
  eq("a lock file that cannot be read is left as it is", { M.merge_lock(lf, { plug = "x" }), read(lf) }, { false, "not json" })
  write(lf, '{\n  "odd": { "commit": "aaa" },\n  "plug": { "branch": "main", "commit": "old" }\n}\n')
  local odd = read(lf)
  eq("so is one with a line this does not know how to write", { M.merge_lock(lf, { plug = "new" }), read(lf) }, { false, odd })
  eq("and one that is not there is not made", { M.merge_lock(sandbox .. "/no-lock.json", { plug = "x" }), there(sandbox .. "/no-lock.json") }, { false, false })
end

print(("\n%d passed, %d failed"):format(pass, fail))
os.exit(fail == 0 and 0 or 1)
