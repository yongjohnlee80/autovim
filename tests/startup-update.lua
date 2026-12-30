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
--       spec file mentions, however it is written (quotes, long brackets, a
--       comment, a file in a folder below); a custom file that cannot be
--       read takes out all of them; no custom spec file, and no stock one
--       without a pin, is ever run. And what the update's own Neovim is given
--       of them: where a plugin comes from, its pin and its build step,
--       nothing that loads it.
--   [4] the release chosen inside a pin, from what a real `git ls-remote`
--       prints: an annotated tag's COMMIT, no prerelease, nothing past the pin.
--   [5] what is pending, against real repositories: behind, level, not
--       installed, already tried; a remote that never answers and a checkout
--       that never answers are both stopped at ONE deadline, the others read.
--   [6] the update itself, with the REAL lazy.nvim at the pinned revision and
--       the REAL second Neovim this module starts: a plugin installed at
--       v0.1.0 by lazy.nvim is at v0.1.1 afterwards (not v0.2.0, past its
--       pin); the real lock file has that commit and every other line of it
--       as before; the lock is held when it is started, handed to it as its
--       descriptor 3, and free after. That Neovim loads no plugin (the
--       fixture plugin says when its setup runs and when a file of its own
--       is sourced, and an ordinary headless Neovim makes it say both), reads
--       no custom spec, reads no project's own `.lazy.lua` though a trusted
--       one is above its working folder (an ordinary Neovim started there
--       reads it), and installs nothing that is merely missing. Controls:
--       with another Neovim running, with one that starts between the check
--       and the update, with another process holding the lock, or with no
--       UI, the same call leaves the plugin where it was.
--   [7] a release that is not reached is asked for once, said once, and not
--       asked for again.
--   [8] what goes wrong: a name that is no pinned plugin; the real second
--       Neovim with no lock in its hand, with another open file of the
--       lock's, or with its starter gone (it does nothing); a pinned plugin
--       that is not installed; a failure after the lock is taken; a second
--       Neovim that cannot run.
--   [8b] a build step that fails: the plugin is reported as failed, with
--       the step, not as updated, though its checkout is at the release.
--   [8c] lazy.nvim's own command raising after the plugins' steps: said as
--       itself, each plugin still judged by its own steps.
--   [8d] a checkout at the release is no proof: stopped at its time, ended
--       with no record, or with one that is not complete, the plugin is
--       "unknown", never updated.
--   [9] the lock, with REAL processes: beside the plugin folder, whatever
--       the state folder; taken by one process only; free at once when its
--       holder is killed; a wait that runs out or is interrupted says so, and
--       a REAL second Neovim then starts without plugins, as the real
--       lua/config/lazy.lua does; one that can wait goes on when the lock is
--       let go.
--   [9b] a REAL starter that takes the lock, starts a writer and is killed:
--       the writer holds the lock still, and a REAL second Neovim waits for
--       the writer.
--   [8e] a fork: a checkout whose origin is another address than its spec's
--       is not pending for the first Neovim, and the REAL second Neovim,
--       asked all the same, leaves it (its commit, its origin, its line in
--       the real lock file).
--   [10] who may stop what: an update that does not end is stopped by one
--       signal to the group of the process just started; one that cannot be
--       stopped keeps the lock, and the start is told so; one that ends is
--       sent no signal; the REAL second Neovim stops what a build step left
--       running, and stops itself at its own time; a process its build step
--       put outside its group goes on, and does not hold the lock. A wait
--       for this start's own update that is interrupted (Ctrl-C) is not its
--       time run out: the second Neovim is asked to stop, the REAL one tells
--       what lazy.nvim started to end and then stops all of it, and the
--       release is not kept as tried.
--   [11] the real lock file: one plugin's commit changed on its own line and
--       every other byte kept; a file it does not know how to change, and a
--       write that does not end well, leave it byte for byte as it was.

-- A cell that raises is a failed cell, not the suite's end. The file runs
-- itself once more under a guard: when a line of it raises (a cell that goes
-- on with what an earlier, failed cell left it), that is counted and said
-- with its line, and the suite still ends with its summary. A run that gets
-- to its last line ends the process there, so the lines below the guarded
-- call are reached only after a raise.
if not _G.AUTOVIM_SUITE then
  _G.AUTOVIM_SUITE = { pass = 0, fail = 0 }
  local _, raised = xpcall(dofile, debug.traceback, debug.getinfo(1, "S").source:sub(2))
  local n = _G.AUTOVIM_SUITE
  print("  FAIL  the suite itself raised, and the cells after that line did not run  — " .. tostring(raised))
  print(("\n%d passed, %d failed"):format(n.pass, n.fail + 1))
  os.exit(1)
end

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

local count = _G.AUTOVIM_SUITE
local function ok(name, cond, detail)
  if cond then
    count.pass = count.pass + 1
    print("  PASS  " .. name)
  else
    count.fail = count.fail + 1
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
-- flock's errors, by their numbers on this system
local bsd = jit.os == "OSX" or jit.os == "BSD"
local EIO, EINTR, ENOLCK, EOPNOTSUPP = 5, 4, bsd and 77 or 37, bsd and 102 or 95
local function there(path) return uv.fs_stat(path) ~= nil end -- one value: fs_stat answers three for a path that is not there
---A process that has ended: its pid names nobody.
local function ended_pid()
  local p = vim.system({ "true" })
  local pid = p.pid
  p:wait(5000)
  vim.wait(2000, function() return gone(pid) end, 20)
  return pid
end
print("\n[0] isolation")
for _, what in ipairs({ "config", "data", "state", "cache" }) do
  local p = vim.fn.stdpath(what)
  ok("stdpath(" .. what .. ") is inside the sandbox", vim.startswith(p, sandbox .. "/"), p)
end
local M = require("config.startup_update")
---Whether a look at the lock says another process holds it.
local function locked(lazy_root) return (M.look(lazy_root)) == "held" end
eq("the module under test is this checkout's file", debug.getinfo(M.run, "S").source, "@" .. root .. "/lua/config/startup_update.lua")
ok("lazy.nvim's semver is the pinned checkout's",
  vim.startswith(debug.getinfo(require("lazy.manage.semver").range, "S").source, "@" .. lazy_src .. "/"))
eq("the update's own Neovim runs this checkout's script, the module's neighbour",
  { M.child_script(), there(M.child_script()) }, { root .. "/lua/config/startup_update_child.lua", true })
local real_system = M._system
local real_child_script = M.child_script
local me, parent = uv.os_getpid(), uv.os_getppid()
---The real lock file of a config, read: {} when it is not there or is no JSON (half written).
local function real_lock(config_dir)
  local okd, v = pcall(vim.json.decode, read(config_dir .. "/lazy-lock.json") or "{}")
  return (okd and type(v) == "table") and v or {}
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
do -- a Neovim that cannot take the system's file lock makes no update
  ok("this Neovim can take the system's file lock", M.can_lock() == true)
  local can = M.can_lock
  M.can_lock = function() return false end
  eq("a Neovim that cannot take the file lock", wanted({ env = {}, uis = 1, args = {} }), { false, "this Neovim has no file lock" })
  M.can_lock = can
end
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
eq("on Linux pgrep is asked for this user's processes of the program's exact name",
  M.pgrep_command("nvim", 1000, "Linux"), { "pgrep", "-x", "-u", "1000", "nvim" })
eq("on macOS it is told to count its own ancestors too (-a): the Neovim that asks is one, and is left out without it",
  M.pgrep_command("nvim", 501, "Darwin"), { "pgrep", "-a", "-x", "-u", "501", "nvim" })
do -- alone() asks as the system it runs on wants
  local platform = require("utils.platform")
  local asked
  platform.probe.sysname = function() return "Darwin" end
  M._system = function(cmd, opts, on_exit)
    if cmd[1] == "pgrep" then
      asked = cmd
      return { wait = function() return { code = 0, stdout = me .. "\n" } end }
    end
    return real_system(cmd, opts, on_exit)
  end
  local got = M.alone()
  M._system = real_system
  platform.reset_probes()
  eq("alone() asks the process list as its own system wants it asked: on macOS with -a", { got, asked }, { true, { "pgrep", "-a", "-x", "-u", tostring(uv.getuid()), vim.fn.fnamemodify(vim.v.progpath, ":t") } })
end
do -- the real pgrep, asked as alone() asks it, lists this process
  local name = vim.fn.fnamemodify(vim.v.progpath, ":t")
  local res = vim.system(M.pgrep_command(name, uv.getuid(), uv.os_uname().sysname), { text = true }):wait(5000)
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

do -- a program a step runs, in the update's own Neovim: its bad end is that step's error
  local step_errors = {}
  local strict = M.strict_spawn(function(_, cmd) return cmd ~= "fails" end)
  local task = { error = function(_, msg) step_errors[#step_errors + 1] = msg end }
  eq("a program that ends well is no error of its step, and one that does not is, by its name",
    { strict(task, "works"), strict(task, "fails"), strict(task, { "works-too", "-x" }), step_errors }, { true, false, true, { "a program it ran did not end well: fails" } })
end
-- a notice is one line of the screen: cut by cells, and not said where there is no room
eq("a line that fits is said whole", M.fit("AutoVim: waiting", 40), "AutoVim: waiting")
eq("one that does not is cut to the cells there are, the last of them saying so", M.fit("AutoVim: waiting for another", 12), "AutoVim: wa…")
eq("by cells and not by characters: a wide character takes two", { M.fit("日本語日本語", 5), vim.fn.strdisplaywidth(M.fit("日本語日本語", 5)) <= 5 }, { "日本…", true })
eq("one cell holds the mark alone, and no room at all holds nothing", { M.fit("abc", 1), M.fit("abc", 0) }, { "…" })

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
eq("given the commit chosen for each, the specs name that commit and no pin: lazy.nvim has nothing to choose again",
  M.child_specs(cfg2, { "alpha", "luabuild" }, { alpha = "aaa111", luabuild = "bbb222" }), {
    { "own/alpha", name = "alpha", commit = "aaa111", lazy = true },
    { "own/luabuild", name = "luabuild", commit = "bbb222", build = "build.lua", lazy = true },
  })
do -- a mention is a mention, however it is written; and a custom file that cannot be read takes out every plugin
  local cfg3, cfg4 = sandbox .. "/cfg3", sandbox .. "/cfg4"
  for name, text in pairs(stock) do
    write(cfg3 .. "/lua/plugins/" .. name, text)
    write(cfg4 .. "/lua/plugins/" .. name, text)
  end
  write(cfg3 .. "/lua/custom/plugins/brackets.lua", ("io.open(%q, \"a\"):close()\nreturn { { [[own/gamma]], enabled = false } }\n"):format(mark))
  write(cfg3 .. "/lua/custom/plugins/renamed.lua", ("io.open(%q, \"a\"):close()\nreturn { { [[own/beta.nvim]], enabled = false } }\n"):format(mark))
  write(cfg3 .. "/lua/custom/plugins/level.lua", ("io.open(%q, \"a\"):close()\nreturn { { [==[own/inspecs]==], enabled = false } }\n"):format(mark))
  write(cfg3 .. "/lua/custom/plugins/sub/deep.lua", ("io.open(%q, \"a\"):close()\n-- nested is looked after by hand here\nreturn {}\n"):format(mark))
  write(cfg3 .. "/lua/custom/plugins/near.lua", ("io.open(%q, \"a\"):close()\nreturn { { \"x/luabuilder\" }, { \"x/not-alpha-at-all\" } }\n"):format(mark))
  local left = {}
  for _, p in ipairs(M.pinned(cfg3)) do
    left[#left + 1] = p.name
  end
  eq("a plugin named in long brackets, at any level, by its repository where it goes by another name, or only in a comment of a file in a folder below, is left alone; a longer name that holds its name is no mention",
    left, { "alpha", "luabuild", "shbuild" })
  vim.fn.mkdir(cfg4 .. "/lua/custom/plugins/unreadable.lua", "p") -- a folder by a spec file's name: it cannot be read as one
  local none, why = M.pinned(cfg4)
  ok("a custom spec file that cannot be read takes out every plugin, and says which file",
    vim.deep_equal(none, {}) and type(why) == "string" and why:find("unreadable.lua", 1, true) ~= nil, { none, why })
  ok("and still no custom spec file was run", not there(mark))
end
do -- a fork named by its address: `.git` after a name ends an address, it makes no longer name
  local cfg5 = sandbox .. "/cfg5"
  for name, text in pairs(stock) do
    write(cfg5 .. "/lua/plugins/" .. name, text)
  end
  write(cfg5 .. "/lua/custom/plugins/forks.lua", ("io.open(%q, \"a\"):close()\n"):format(mark) .. [=[return {
  { url = "https://github.com/me/alpha.git" },
  { "git@github.com:me/luabuild.git" },
  { "https://github.com/me/nested.git", name = computed },
  { url = "https://github.com/me/inspecs" },
  { "x/shbuild.github.io" },
}
]=])
  local left = {}
  for _, p in ipairs(M.pinned(cfg5)) do
    left[#left + 1] = p.name
  end
  eq("a fork named by its address, with `.git` after its name or without, by `url` or as the spec's first item, is left alone; a name that goes on after `.git` is another name",
    left, { "beta", "gamma", "shbuild" })
  ok("and that custom spec file was not run either", not there(mark))
end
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
local M = dofile(vim.env.AUTOVIM_TEST_ROOT .. "/lua/config/startup_update.lua")
if vim.env.AUTOVIM_TEST_READER_WAIT_MS then M.READER_WAIT_MS = tonumber(vim.env.AUTOVIM_TEST_READER_WAIT_MS) end
if vim.env.AUTOVIM_TEST_FLOCK_ERRNO then -- every flock of this Neovim fails with that error
  local errno = tonumber(vim.env.AUTOVIM_TEST_FLOCK_ERRNO)
  M._flock = function() return false, errno end
end
if vim.env.AUTOVIM_TEST_EARLIER_MESSAGE then -- something was said before the check, as a start may
  vim.api.nvim_echo({ { "an earlier message of this start" } }, true, {})
end
local report = M.at_start()
if type(report) == "table" and report.unresolved then -- as lua/config/lazy.lua: this session has no plugins
  local f = assert(io.open(vim.env.AUTOVIM_TEST_SANDBOX .. "/started-without-plugins", "a"))
  f:write(tostring(report.unresolved) .. "\n")
  f:close()
  return
end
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
local plug = { name = "plug", repo = "fake/plug", version = "^0.1.0", url = bare }
local behind = { { name = "plug", from = "v0.1.0", to = "v0.1.1", commit = c011 } }
eq("behind its pin's newest release", M.pending({ plug }, lazy_root, { tried = {} }), behind)
eq("and its checkout comes from the address its spec gives", select(2, M.pending({ plug }, lazy_root, { tried = {} })), {})
eq("the address a plugin is taken from: its spec's own when it gives one", M.url_of({ repo = "own/gamma", url = "https://example.invalid/gamma.git" }), "https://example.invalid/gamma.git")
eq("else its repository at lazy.nvim's default address", M.url_of({ repo = "own/alpha" }), "https://github.com/own/alpha.git")
do -- a checkout from another address: not AutoVim's to update, with a newer release there or not
  local got, elsewhere = M.pending({ { name = "plug", repo = "fake/plug", version = "^0.1.0" } }, lazy_root, { tried = {} })
  eq("a checkout whose origin is not the address its spec gives is not pending, and is named as from elsewhere", { got, elsewhere }, { {}, { "plug" } })
end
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
    { plug, { name = "slowremote", version = "^0.1.0", url = bare }, { name = "slowlocal", version = "^0.1.0", url = bare } },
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

-- ── helpers for the update and its lock ───────────────────────────────────
local notices = {}
M._notify = function(msg, level) notices[#notices + 1] = { msg, level } end
local first = { env = {}, uis = 1, args = {} }
local real_spawn, real_update_command, real_kill, real_wait, real_open = M._spawn, M.update_command, M._kill, M._wait, M._open
local spawns = 0 -- how many times a second Neovim (or its stand-in) was started
M._spawn = function(path, opts, on_exit)
  spawns = spawns + 1
  return real_spawn(path, opts, on_exit)
end
---The notices said once the start is over (a script run has no start to finish: it is ended here).
local function said()
  vim.api.nvim_exec_autocmds("VimEnter", {})
  vim.wait(300, function() return false end, 20)
  local got = notices
  notices = {}
  return got
end
---A process that has ended: its pid names nobody.
local function ended_pid()
  local p = vim.system({ "true" })
  local pid = p.pid
  p:wait(5000)
  vim.wait(2000, function() return gone(pid) end, 20)
  return pid
end
---A stand-in for the second Neovim: `sh -c script`, started as the real one is (the lock in its
---hand as descriptor 3, the head of a process group of its own).
local function stand_in(script)
  M.update_command = function(_, _, _, token) return { "sh", "-c", (script:gsub("@TOKEN@", tostring(token))) } end
end
---What a stand-in runs to leave a result as the real one does: with the token of the update it
---stands in for, unless the result says another.
local function leaves(result)
  local r = vim.tbl_extend("keep", result, { token = "@TOKEN@" })
  return ("mkdir -p %s && printf '%%s' %s > %s"):format(
    vim.fn.shellescape(M.scratch_dir()), vim.fn.shellescape(vim.json.encode(r)), vim.fn.shellescape(M.result_file()))
end
local plug_done = { complete = true, plugins = { plug = { state = "done" } }, lock_file = "unchanged", exit = 0 }
---A release of the fixture plugin: a commit, an annotated tag, pushed. Its commit.
local function release(tag)
  local c = commit("release " .. tag)
  sh({ "git", "-C", work, "tag", "-a", tag, "-m", tag })
  sh({ "git", "-C", work, "push", "-q", "origin", "main", "--tags" })
  return c
end
local function untried()
  local state = M.read_state()
  state.tried = {}
  M.write_state(state)
end

-- A second process that takes the lock through this module and holds it: what another Neovim's
-- update is, to this one. It says "held" or "busy" in a file, then stays until it is stopped.
local holder_script = sandbox .. "/holder.lua"
write(holder_script, [[
package.path = arg[1] .. "/lua/?.lua;" .. arg[1] .. "/lua/?/init.lua;" .. package.path
local M = require("config.startup_update")
local got = M.lock(arg[2])
local f = assert(io.open(arg[3], "w"))
f:write(got and "held" or "busy")
f:close()
if not got then os.exit(3) end
vim.wait(120000, function() return false end, 100)
os.exit(0)
]])
local holders = 0
---@param env? table<string,string>
local function holder(env)
  holders = holders + 1
  local says = sandbox .. "/holder-" .. holders .. ".says"
  local proc = vim.system({ vim.v.progpath, "--clean", "--headless", "-l", holder_script, root, lazy_root, says }, { text = true, env = env })
  vim.wait(20000, function() return read(says) ~= nil end, 20)
  return { proc = proc, pid = proc.pid, said = read(says) }
end
local function stop(h)
  uv.kill(h.pid, "sigkill")
  vim.wait(5000, function() return gone(h.pid) end, 20)
end

-- ── [6] the update, with the real lazy.nvim ───────────────────────────────
print("\n[6b] controls: the same call leaves the plugin where it is")
do
  local r = M.run({ wanted = first, alone = false })
  eq("another Neovim is running: nothing is checked", { r.checked, r.skipped }, { false, "another Neovim is running" })
  eq("and the plugin is where it was", head(), c010)
  r = M.run({ wanted = { env = {}, uis = 0, args = {} }, alone = true })
  eq("no UI: nothing is checked", { r.checked, r.skipped }, { false, "no UI" })
  eq("and the plugin is where it was", head(), c010)
  -- a Neovim that starts between the check and the update: seen at the second look, under the lock
  local looks, locked_at_second = 0, nil
  r = M.run({ wanted = first, alone = function()
    looks = looks + 1
    if looks == 2 then locked_at_second = M.lock_fd() ~= nil end
    return looks == 1
  end })
  eq("another Neovim started meanwhile: it was looked for twice, the second time with the lock held, and the update given up",
    { looks, locked_at_second, r.checked, r.pending, r.skipped }, { 2, true, true, behind, "another Neovim started meanwhile" })
  eq("the lock was let go", { M.lock_fd(), locked(lazy_root) }, { nil, false })
  eq("and the plugin is where it was", head(), c010)
  -- another Neovim's update is running: a real second process holds the lock
  local h = holder()
  eq("a second process took the lock", h.said, "held")
  r = M.run({ wanted = first, alone = true })
  eq("another Neovim's update is running: this one makes none", { r.checked, r.skipped }, { true, "another Neovim's update is running" })
  eq("and the other's lock is left to it", locked(lazy_root), true)
  stop(h)
  eq("and the plugin is where it was", head(), c010)
  -- the file can be locked (the shared ask is answered), and the exclusive ask then fails with an
  -- error that names no holder: the reason is that error, and no other Neovim is blamed for it
  local flock_was = M._flock
  M._flock = function(fd, op)
    if bit.band(op, 2) ~= 0 then return false, EIO end -- LOCK_EX
    return flock_was(fd, op)
  end
  local had, why_not = M.lock(lazy_root)
  r = M.run({ wanted = first, alone = true })
  M._flock = flock_was
  ok("a lock that cannot be asked for, with nobody holding it: it is not had, the reason is the error, and no other Neovim's update is named",
    had == false and type(why_not) == "string" and why_not:find("(error " .. EIO .. ")", 1, true) ~= nil
      and r.checked == true and r.skipped == why_not and M.lock_fd() == nil, { had, why_not, r })
  eq("and the lock is free, and the plugin is where it was", { locked(lazy_root), head() }, { false, c010 })
  eq("in none of these was a second Neovim started", spawns, 0)
  ok("nothing was kept of a start that made no update", read(M.state_file()) == nil)
end

print("\n[6c] the first Neovim, opened on nothing: a second, small Neovim installs the release inside the pin")
local local_spec, local_mark = sandbox .. "/.lazy.lua", sandbox .. "/local-spec-was-read"
do
  eq("the update is a headless Neovim of this program, started clean to run the module's script alone, told the lock's file, its starter, its time, its token, and each plugin with the commit chosen for it",
    M.update_command("/cfg", "/lazy", { { name = "a", commit = "aaa111" }, { name = "b.nvim", commit = "bbb222" } }, "the-token"),
    { vim.v.progpath, "--clean", "--headless", "-l", M.child_script(), "/cfg", "/lazy", M.scratch_dir(),
      "/lazy.autovim-update.lock", tostring(me), tostring(M.UPDATE_TIMEOUT_MS), "the-token", "a", "aaa111", "b.nvim", "bbb222" })
  -- the user's own layer: a spec file that says when it is run, with a plugin that is not installed
  -- and whose build step is a command (lazy.nvim loads a plugin to run one). It comes from a
  -- repository of its own: an address that ends in the pinned plugin's name would be a mention of it.
  local extra_remote = sandbox .. "/remotes/extra.git"
  sh({ "git", "clone", "-q", "--bare", bare, extra_remote })
  write(config .. "/lua/custom/plugins/extra.lua", ([[
io.open(%q, "a"):close()
return { { "fake/extra", url = %q, build = ":ExtraBuild", lazy = false } }
]]):format(custom_mark, extra_remote))
  -- a project's own spec file, trusted, in a folder above the one the second Neovim works in: it
  -- says when it is read, and would move the plugin's pin to the next line
  write(local_spec, ([[
io.open(%q, "a"):close()
return { { "fake/plug", version = "^0.2.0" } }
]]):format(local_mark))
  local trusted = vim.secure.trust({ action = "allow", path = local_spec })
  ok("the project's own spec file is trusted", trusted == true, trusted)
  local ctl = vim.system({ vim.v.progpath, "--headless", "+qa" }, { text = true, cwd = sandbox .. "/work" }):wait(120000)
  ok("the control: an ordinary Neovim started below that folder reads the project's own spec file",
    ctl.code == 0 and there(local_mark), { ctl.code, ctl.stderr })
  vim.fn.delete(local_mark)
  vim.fn.delete(loaded_mark)
  vim.fn.delete(sourced_mark)
  vim.fn.delete(custom_mark)
  eq("and left the plugin where it was", head(), c010)
  -- That ordinary Neovim installed the user's missing plugin, as lazy.nvim does at a start. It is
  -- taken away again, so that it is missing when the second Neovim runs: that one must not install it.
  ok("the control installed the user's own missing plugin, as an ordinary start does", there(lazy_root .. "/extra"))
  vim.fn.delete(lazy_root .. "/extra", "rf")

  local before = vim.json.decode((assert(read(config .. "/lazy-lock.json"), "the install left no lock file")))
  local at_start
  M._spawn = function(path, opts, on_exit)
    spawns = spawns + 1
    at_start = { M.lock_fd() ~= nil, opts.detached, opts.stdio[4] == M.lock_fd(), opts.stdio[1] == nil, vim.startswith(sandbox, opts.cwd) or vim.startswith(opts.cwd, sandbox),
      type(opts.stdio[5]) == "number" and (uv.fs_fstat(opts.stdio[5]) or {}).type == "fifo" }
    return real_spawn(path, opts, on_exit)
  end
  local r = M.run({ wanted = first, alone = true })
  eq("what was pending", r.pending, behind)
  ok("what was updated, and nothing kept back, failed or unknown",
    vim.deep_equal({ r.updated, r.kept, r.failed, r.unknown, r.error }, { { "plug v0.1.0 → v0.1.1" }, {}, {}, {} }), { r = r, log = read(M.log_file()) })
  eq("the plugin is at v0.1.1's commit, not v0.2.0's", head(), c011)
  eq("when it was started this process held the lock, and it was started as the head of a process group of its own, the lock in its hand as descriptor 3, with no input, in a folder of the sandbox, and one end of a pipe as descriptor 4",
    at_start, { true, true, true, true, true, true })
  eq("the lock is free afterwards", { M.lock_fd(), locked(lazy_root) }, { nil, false })
  eq("the Neovim that installed it loaded no plugin: no setup ran, and no file of the plugin's own was sourced",
    { read(loaded_mark), read(sourced_mark) }, {})
  ok("it read no custom spec", not there(custom_mark))
  ok("it read no project's own spec file, though a trusted one is above its working folder", not there(local_mark))
  ok("and installed nothing that was merely missing", not there(lazy_root .. "/extra"))
  local after = real_lock(config)
  eq("the real lock file has the plugin's new commit", { after.plug, r.lock_file }, { { branch = before.plug.branch, commit = c011 }, "written" })
  before.plug.commit = c011
  eq("and every other line of it as before", after, before)
  ok("that Neovim's own lock file is in the scratch folder", there(M.scratch_dir() .. "/lazy-lock.json"))
  local rec = M.read_result() or {}
  eq("its own record of the update: complete, the plugin's steps done, its checkout at the release, the real lock file written, code 0",
    { rec.complete, rec.plugins, rec.lock_file, rec.exit, rec.raised },
    { true, { plug = { state = "done", head = c011 } }, "written", 0 })
  ok("its last act was to stop its own process group, itself included; what it printed is kept, with how it ended and what its record says",
    r.ended == "signal 9" and (read(M.log_file()) or ""):match("^%S+  signal 9; its own record: complete, code 0\n%-%-%- stdout\n") ~= nil,
    { r.ended, read(M.log_file()) })
  eq("what was tried is kept", vim.json.decode(read(M.state_file()) or "{}"), { tried = { plug = c011 } })
  eq("and once the start is over, the update is said, once", said(), { { "Updated at start: plug v0.1.0 → v0.1.1", vim.log.levels.INFO } })
  r = M.run({ wanted = first, alone = true })
  eq("a second start finds nothing to do", { r.checked, r.pending, r.updated }, { true, {} })
  eq("and the plugin stays", head(), c011)
  vim.fn.delete(config .. "/lua/custom", "rf")
end

-- ── [7] a release lazy.nvim does not reach ────────────────────────────────
print("\n[7] a release that is not reached is asked for once")
local c012
do
  c012 = release("v0.1.2")
  local n = spawns
  -- the update, held back: its record says its steps are done, and even that its checkout is at the
  -- commit asked for, and the checkout is found where it was
  stand_in(leaves({ complete = true, plugins = { plug = { state = "done", head = c012 } }, lock_file = "unchanged", exit = 0 }))
  local r = M.run({ wanted = first, alone = true })
  eq("it was asked for", { spawns - n, r.pending }, { 1, { { name = "plug", from = "v0.1.1", to = "v0.1.2", commit = c012 } } })
  eq("it is reported as kept back", { r.updated, r.kept, r.failed, r.unknown, r.error }, { {}, { "plug" }, {}, {} })
  eq("and the lock is free", locked(lazy_root), false)
  eq("and said, once, as a warning", said(), { { "Not updated: plug. Run :Lazy update to see why.", vim.log.levels.WARN } })
  r = M.run({ wanted = first, alone = true })
  eq("the next start does not ask again", { spawns - n, r.checked, r.pending }, { 1, true, {} })
  M.update_command = real_update_command
end

-- ── [8] what goes wrong ───────────────────────────────────────────────────
print("\n[8] what goes wrong leaves the plugins as they were and the lock free")
do
  -- the real second Neovim, asked for a name that is none of AutoVim's own
  local one = { { name = "plug", commit = c012 } }
  local res = vim.system(M.update_command(config, lazy_root, { one[1], { name = "nothere", commit = c012 } }, "a-token"), { text = true }):wait(120000)
  eq("a name that is no pinned plugin: the update's Neovim ends with 4 and does nothing", { res.code, head() }, { 4, c011 })
  res = vim.system(M.update_command(config, lazy_root, { { name = "plug", commit = "main" } }, "a-token"), { text = true }):wait(120000)
  eq("a commit that is no whole commit id (a branch's name): it ends with 4 and does nothing", { res.code, head() }, { 4, c011 })

  -- the real second Neovim with no lock in its hand: it begins nothing
  os.remove(M.result_file())
  res = vim.system(M.update_command(config, lazy_root, one, "a-token"), { text = true }):wait(120000)
  eq("started with no lock in its hand: it ends with 7, writes no result and does nothing", { res.code, M.read_result(), head() }, { 7, nil, c011 })
  -- … and with another open file of the lock's in its hand, while the lock is held through this
  -- process's own: that file is the lock's, and the lock is not had through it
  ok("this process takes the lock", M.lock(lazy_root))
  do
    local other = assert(uv.fs_open(M.lock_file(lazy_root), "a+", 384))
    local argv, code = M.update_command(config, lazy_root, one, "a-token"), nil
    local handle = real_spawn(argv[1], { args = vim.list_slice(argv, 2), stdio = { nil, nil, nil, other } }, function(c) code = c end)
    vim.wait(120000, function() return code ~= nil end, 20)
    if handle and not handle:is_closing() then handle:close() end
    uv.fs_close(other)
    eq("handed another open file of the lock's: it ends with 7 and does nothing", { code, M.read_result(), head() }, { 7, nil, c011 })
  end
  M.unlock()
  do -- … and with some other file in its hand, which is no lock at all
    local stranger = assert(uv.fs_open(sandbox .. "/not-the-lock", "a+", 384))
    local argv, code = M.update_command(config, lazy_root, one, "a-token"), nil
    local handle = real_spawn(argv[1], { args = vim.list_slice(argv, 2), stdio = { nil, nil, nil, stranger } }, function(c) code = c end)
    vim.wait(120000, function() return code ~= nil end, 20)
    if handle and not handle:is_closing() then handle:close() end
    uv.fs_close(stranger)
    eq("handed a file that is not the lock's: it ends with 7 and does nothing", { code, M.read_result(), head() }, { 7, nil, c011 })
  end
  do -- … and with the lock itself in its hand, and no word from the lock's keeper: it begins nothing
    local note = M.scratch_dir() .. "/left-as-it-was"
    write(note, "as it was\n")
    ---The real second Neovim, started with the lock this process holds as its descriptor 3. On its
    ---descriptor 4: nothing (`pipe` false), or the reading end of a pipe into which `say` is written
    ---(when there is something to say), and whose other end is then closed unless `keep_open`.
    ---`say` may be a function of the second Neovim's pid; `fd` is what it is handed as descriptor 3
    ---(the lock this process holds, unless another is given).
    ---What became of it ({ its code, its result, the checkout, the note in its scratch folder }), and how long it took.
    local function begun_with(pipe, say, keep_open, time, fd)
      ok("this process takes the lock", M.lock(lazy_root))
      os.remove(M.result_file())
      local argv, code = M.update_command(config, lazy_root, one, "a-token"), nil
      if time then argv[11] = tostring(time) end
      local p = pipe and assert(uv.pipe()) or {}
      local stdio = { nil, nil, nil, fd or M.lock_fd() }
      if p.read then stdio[5] = p.read end -- (set apart: a list that ends in nil has no sure length)
      local t = now_ms()
      local handle, pid = real_spawn(argv[1], { args = vim.list_slice(argv, 2), stdio = stdio, detached = true }, function(c) code = c end)
      if p.read then uv.fs_close(p.read) end
      if say then uv.fs_write(p.write, type(say) == "function" and say(pid) or say, -1) end
      if p.write and not keep_open then
        uv.fs_close(p.write)
        p.write = nil
      end
      vim.wait(120000, function() return code ~= nil end, 20)
      local took = now_ms() - t
      if p.write then uv.fs_close(p.write) end
      if handle and not handle:is_closing() then handle:close() end
      M.unlock()
      return { code, M.read_result(), head(), read(note) }, took
    end
    local nothing = { 7, nil, c011, "as it was\n" }
    eq("the lock in its hand and no pipe at all: it ends with 7 and has changed nothing, its own scratch folder included", (begun_with(false)), nothing)
    eq("a pipe that ends with nothing said (no keeper was started, or it ended): 7, and nothing changed", (begun_with(true)), nothing)
    eq("a pipe on which a keeper says it holds the lock for another group: 7, and nothing changed", (begun_with(true, "kept 1\n")), nothing)
    eq("a pipe on which something else is said: 7, and nothing changed", (begun_with(true, "go\n")), nothing)
    local silent, took = begun_with(true, nil, true, 700)
    eq("a pipe on which nothing is said and which stays open: 7, and nothing changed", silent, nothing)
    ok("after the time it is given for the word (its own time, where that is the shorter), and no longer", took >= 650 and took < 9000, took)
    -- … and the word alone begins nothing: the keeper's very word for its own group, and in its hand
    -- another open file of the lock's, through which the lock is not had
    local another = assert(uv.fs_open(M.lock_file(lazy_root), "a+", 384))
    eq("the keeper's very word, and another open file of the lock's in its hand in place of the lock: 7, and nothing changed",
      (begun_with(true, function(pid) return ("kept %d\n"):format(pid) end, false, nil, another)), nothing)
    uv.fs_close(another)
  end

  -- its starter gone before it began (it is told a pid that is not its parent's)
  untried()
  local dead = ended_pid()
  M.update_command = function(c, l, plugins, token)
    local cmd = real_update_command(c, l, plugins, token)
    cmd[10] = tostring(dead)
    return cmd
  end
  local r = M.run({ wanted = first, alone = true })
  M.update_command = real_update_command
  eq("its starter gone before it began: it does nothing, and nothing is known of the plugin",
    { r.updated, r.kept, r.failed, r.unknown, r.error, r.ended, head() },
    { {}, {}, {}, { "plug" }, "it did nothing: it was not handed the lock, the lock's keeper did not say that it holds the lock, or the Neovim that started it was gone. It is not tried again at the next start: :Lazy update takes the release", "exit 7", c011 })
  eq("that is said as not known, never as an update",
    said(), { { "It is not known how the update went for: plug (it did nothing: it was not handed the lock, the lock's keeper did not say that it holds the lock, or the Neovim that started it was gone. It is not tried again at the next start: :Lazy update takes the release)."
      .. " Run :Lazy to see the plugins; what the update printed is in " .. M.log_file(), vim.log.levels.WARN } })

  -- a pinned plugin that is not installed is lazy.nvim's to install at an ordinary start: the
  -- real second Neovim, the lock in its hand, asked for it, installs nothing
  write(config .. "/lua/plugins/ghost.lua", ('return { { "fake/ghost", url = %q, version = "^0.1.0", lazy = true } }\n'):format(bare))
  eq("a pinned plugin that is not installed is one of AutoVim's own", M.child_specs(config, { "ghost" }),
    { { "fake/ghost", name = "ghost", url = bare, version = "^0.1.0", lazy = true } })
  ok("this process takes the lock", M.lock(lazy_root))
  local result = M.update({ { name = "ghost", commit = c012 } }, config, lazy_root)
  M.unlock()
  ok("and the update's Neovim, asked for it, leaves its record and installs nothing",
    type(result) == "table" and not there(lazy_root .. "/ghost"), { result, there(lazy_root .. "/ghost") })
  vim.fn.delete(config .. "/lua/plugins/ghost.lua")

  -- a failure after the lock is taken: the lock is let go, and the start goes on
  untried()
  M._spawn = function() error("the update could not be started", 0) end
  local okr
  okr, r = pcall(M.run, { wanted = first, alone = true })
  M._spawn = function(path, opts, on_exit)
    spawns = spawns + 1
    return real_spawn(path, opts, on_exit)
  end
  eq("a failure after the lock is taken does not reach the caller, and is reported",
    { okr, type(r) == "table" and r.error }, { true, "the update could not be started" })
  eq("the lock was let go", { M.lock_fd(), locked(lazy_root) }, { nil, false })
  eq("and the plugin is where it was", head(), c011)
  said()

  -- a second Neovim that cannot run its script (it is not there)
  untried()
  M.child_script = function() return sandbox .. "/no-such-script.lua" end
  r = M.run({ wanted = first, alone = true })
  M.child_script = real_child_script
  ok("the update's Neovim cannot run: nothing is known of the plugin, and its end is reported",
    vim.deep_equal({ r.updated, r.kept, r.failed, r.unknown }, { {}, {}, {}, { "plug" } }) and type(r.error) == "string" and r.error:match("^exit %d+$") ~= nil, r)
  eq("the lock is free, the plugin where it was, and no plugin was loaded on the way",
    { locked(lazy_root), head(), read(loaded_mark), read(sourced_mark) }, { false, c011 })
  said()

  -- and with nothing in its way, the real update reaches the release
  untried()
  r = M.run({ wanted = first, alone = true })
  eq("with nothing in its way, the real update reaches it", { r.updated, r.unknown, head() }, { { "plug v0.1.1 → v0.1.2" }, {}, c012 })
  eq("and still no plugin was loaded by an update's own Neovim", { read(loaded_mark), read(sourced_mark) }, {})
  said()
end

-- ── [8b] a step of one plugin's update that fails ─────────────────────────
print("\n[8b] a plugin whose build step fails is reported as failed, not as updated")
local build_mark = sandbox .. "/build-ran"
do
  -- a release whose build step (a build.lua, which lazy.nvim runs without loading the plugin) says
  -- it ran and then fails
  write(work .. "/build.lua", ([[
local f = assert(io.open(%q, "a"))
f:write("six\n")
f:close()
error("the build step of six fails on purpose")
]]):format(build_mark))
  local c013 = release("v0.1.3")
  local r = M.run({ wanted = first, alone = true })
  eq("it was asked for", r.pending, { { name = "plug", from = "v0.1.2", to = "v0.1.3", commit = c013 } })
  eq("the build step ran, in the update's own Neovim", read(build_mark), "six\n")
  local rec = M.read_result() or {}
  local p = type(rec.plugins) == "table" and rec.plugins.plug or {}
  ok("that Neovim's record: complete, code 2, and for the plugin a failed step, which one, what it said, and where its checkout is",
    rec.complete == true and rec.exit == 2 and p.state == "failed" and p.step == "build"
      and tostring(p.said):find("fails on purpose", 1, true) ~= nil and p.head == c013, rec)
  eq("the checkout is at the release all the same: the build step runs after it", head(), c013)
  eq("the plugin is reported as failed, with the step, and not as updated, kept back or unknown",
    { r.updated, r.kept, r.failed, r.unknown, r.error }, { {}, {}, { "plug (build)" }, {} })
  eq("the lock file says where the checkout is", { (real_lock(config).plug or {}).commit, r.lock_file }, { c013, "written" })
  eq("the lock is free, and no plugin was loaded", { locked(lazy_root), read(loaded_mark), read(sourced_mark) }, { false })
  eq("and it is said, once, as an error", said(),
    { { "The update failed for: plug (build). It is not tried again at the next start: once what stopped it is put right, run"
      .. " :Lazy build plug (its files are the new release's already). :Lazy shows what it said.", vim.log.levels.ERROR } })

  -- the next release's build step ends well: that one is an update
  write(work .. "/build.lua", ([[
local f = assert(io.open(%q, "a"))
f:write("seven\n")
f:close()
]]):format(build_mark))
  local c014 = release("v0.1.4")
  r = M.run({ wanted = first, alone = true })
  eq("a build step that ends well: the plugin is reported as updated, and nothing as failed",
    { r.updated, r.kept, r.failed, r.unknown, r.error, head(), read(build_mark) },
    { { "plug v0.1.3 → v0.1.4" }, {}, {}, {}, nil, c014, "six\nseven\n" })
  eq("and it is said as an update", said(), { { "Updated at start: plug v0.1.3 → v0.1.4", vim.log.levels.INFO } })
end

-- ── [8c] lazy.nvim's own command raises ───────────────────────────────────
print("\n[8c] lazy.nvim raising after the plugins' steps is said as itself, and each plugin still judged by its own")
do
  -- its lock file's step asserts on a checkout it can name no branch for (here lazy.nvim's own,
  -- its HEAD detached and its remote's default branch unknown)
  local lz = lazy_root .. "/lazy.nvim"
  sh({ "git", "-C", lz, "checkout", "-q", "--detach", lazy_head })
  pcall(sh, { "git", "-C", lz, "remote", "set-head", "origin", "--delete" })
  local c015 = release("v0.1.5")
  local r = M.run({ wanted = first, alone = true })
  sh({ "git", "-C", lz, "checkout", "-q", "-B", "stable", lazy_head })
  local rec = M.read_result() or {}
  ok("that Neovim's record: complete, code 3, the plugin's steps done, and what was raised kept",
    rec.complete == true and rec.exit == 3 and type(rec.plugins) == "table" and vim.deep_equal(rec.plugins.plug, { state = "done", head = c015 })
      and type(rec.raised) == "string" and rec.raised:find("assertion failed", 1, true) ~= nil,
    { rec = rec, log = read(M.log_file()) })
  ok("the plugin, whose own steps all ended well, is reported as updated, and what was raised as the update's error",
    vim.deep_equal({ r.updated, r.kept, r.failed, r.unknown, head() }, { { "plug v0.1.4 → v0.1.5" }, {}, {}, {}, c015 })
      and type(r.error) == "string" and r.error:match("^lazy%.nvim raised: .*assertion failed") ~= nil, r)
  eq("the real lock file has its commit", (real_lock(config).plug or {}).commit, c015)
  eq("and the lock is free", locked(lazy_root), false)
  local got = said()
  ok("both are said: the update, and that it did not end well, with where what it printed is kept",
    #got == 2 and vim.deep_equal(got[1], { "Updated at start: plug v0.1.4 → v0.1.5", vim.log.levels.INFO })
      and got[2][2] == vim.log.levels.WARN and got[2][1]:find("lazy.nvim raised: ", 1, true) ~= nil
      and got[2][1]:find(M.log_file(), 1, true) ~= nil, got)
end

-- ── [8d] a checkout at the release is no proof of an update ───────────────
print("\n[8d] a plugin whose checkout moved, with no word on its steps, is not called updated")
do
  local limit, grace = M.UPDATE_TIMEOUT_MS, M.STOP_GRACE_MS
  -- the build never ends: the checkout is at the release when the update is stopped
  local c016 = release("v0.1.6")
  stand_in(("git -C %s fetch -q --tags origin && git -C %s checkout -q --detach v0.1.6; sleep 30"):format(
    vim.fn.shellescape(installed), vim.fn.shellescape(installed)))
  M.UPDATE_TIMEOUT_MS, M.STOP_GRACE_MS = 2500, 500
  local r = M.run({ wanted = first, alone = true })
  M.UPDATE_TIMEOUT_MS, M.STOP_GRACE_MS = limit, grace
  eq("stopped at its time, its checkout at the release: nothing is known of the plugin, and it is not called updated",
    { head(), r.updated, r.kept, r.failed, r.unknown, r.error },
    { c016, {}, {}, {}, { "plug" }, "it did not end in time and was stopped" })
  eq("the lock is free once it is stopped, and this start goes on", { locked(lazy_root), r.unresolved }, { false })
  eq("it is said as not known, and no update is said", said(),
    { { "It is not known how the update went for: plug (it did not end in time and was stopped)."
      .. " Run :Lazy to see the plugins; what the update printed is in " .. M.log_file(), vim.log.levels.WARN } })
  -- it ends well and leaves no word: the same
  local c017 = release("v0.1.7")
  stand_in(("git -C %s fetch -q --tags origin && git -C %s checkout -q --detach v0.1.7"):format(
    vim.fn.shellescape(installed), vim.fn.shellescape(installed)))
  r = M.run({ wanted = first, alone = true })
  eq("ended well with no record, its checkout at the release: not known either",
    { head(), r.updated, r.unknown, r.error }, { c017, {}, { "plug" }, "exit 0, with no word on how each plugin's update went" })
  said()
  -- a record that is not complete is no record; nor is one of an earlier update
  local c018 = release("v0.1.8")
  stand_in(leaves({ complete = false, plugins = { plug = { state = "done" } }, why = "it did not get that far" }))
  r = M.run({ wanted = first, alone = true })
  eq("a record that is not complete: not known, and its reason said", { r.updated, r.unknown, r.error }, { {}, { "plug" }, "it did not get that far" })
  said()
  untried()
  stand_in(leaves(plug_done))
  r = M.run({ wanted = first, alone = true })
  eq("the stand-in's record is there", (M.read_result() or {}).complete, true)
  said()
  -- a real lock file that could not be written is said, with the reason the second Neovim gave
  untried()
  stand_in(leaves({ complete = true, plugins = { plug = { state = "done" } }, lock_file = "error: the new lock file could not be written whole", exit = 0 }))
  r = M.run({ wanted = first, alone = true })
  eq("the real lock file not written: said with its reason, beside what became of the plugin",
    { r.kept, r.lock_file, r.error },
    { { "plug" }, "error: the new lock file could not be written whole", "lazy-lock.json: error: the new lock file could not be written whole" })
  local got = said()
  ok("and it is said once the start is over", #got == 2 and got[2][2] == vim.log.levels.WARN and got[2][1]:find("lazy-lock.json: error: ", 1, true) ~= nil, got)
  -- a plugin the second Neovim left alone: said as not updated, with why
  untried()
  stand_in(leaves({ complete = true, plugins = { plug = { state = "left" } }, lock_file = "unchanged", exit = 0 }))
  r = M.run({ wanted = first, alone = true })
  eq("a plugin the second Neovim left alone, its checkout being from another address, is said as not updated, with that reason",
    { r.updated, r.kept, r.unknown, r.error }, { {}, { "plug (its checkout comes from another address)" }, {} })
  said()
  untried()
  stand_in("exit 0")
  r = M.run({ wanted = first, alone = true })
  eq("an earlier update's record is not this one's", { M.read_result(), r.unknown }, { nil, { "plug" } })
  said()
  -- … nor one that could not be taken away and is still there: a result carries the token of the
  -- update it is of, and this one's is another
  untried()
  stand_in(leaves(vim.tbl_extend("force", plug_done, { token = "an-earlier-update" })))
  r = M.run({ wanted = first, alone = true })
  eq("a complete record that carries another update's token is there, and is not this update's: nothing is known of the plugin",
    { (M.read_result() or {}).complete, r.updated, r.kept, r.unknown }, { true, {}, {}, { "plug" } })
  said()
  -- a record's own word on the checkout is checked: done, at another commit than the one asked
  -- for, with the checkout found at the release, is no update
  untried()
  stand_in(("git -C %s fetch -q --tags origin && git -C %s checkout -q --detach v0.1.8; "):format(vim.fn.shellescape(installed), vim.fn.shellescape(installed))
    .. leaves({ complete = true, plugins = { plug = { state = "done", head = c017 } }, lock_file = "unchanged", exit = 0 }))
  r = M.run({ wanted = first, alone = true })
  eq("a record that says the checkout is at another commit than the one asked for, the checkout found at the release: not called updated",
    { head(), r.updated, r.kept, r.unknown }, { c018, {}, { "plug" }, {} })
  sh({ "git", "-C", installed, "checkout", "-q", "--detach", "v0.1.7" })
  said()
  M.update_command = real_update_command
  -- and the real update still reaches it
  untried()
  r = M.run({ wanted = first, alone = true })
  eq("the real update reaches the release", { r.updated, r.unknown, head() }, { { "plug v0.1.7 → v0.1.8" }, {}, c018 })
  said()
end

-- ── [8e] a fork's checkout ────────────────────────────────────────────────
print("\n[8e] a checkout that comes from another address is left alone, whatever the spec files say")
do
  -- The user's fork: the installed checkout's origin is another repository, with a commit of the
  -- user's own in it, and that repository has a newer release inside the pin. No custom spec file
  -- mentions the plugin (a name a spec computes is not seen), so by the text it is AutoVim's own.
  local fork = sandbox .. "/remotes/fork.git"
  sh({ "git", "clone", "-q", "--bare", bare, fork })
  local was = head()
  sh({ "git", "-C", installed, "remote", "set-url", "origin", fork })
  sh({ "git", "-C", installed, "commit", "-q", "--allow-empty", "-m", "the user's own" })
  write(installed .. "/the-users-own-note.txt", "not committed\n")
  local mine = head()
  sh({ "git", "-C", fork, "tag", "v0.1.50", was }) -- a newer release inside the pin, on the fork's own remote
  local lock_before = read(config .. "/lazy-lock.json")
  untried()
  local n = spawns
  local r = M.run({ wanted = first, alone = true })
  eq("the first Neovim sees where the checkout comes from: nothing is pending, the plugin is named, and no second Neovim is started",
    { r.pending, r.elsewhere, spawns }, { {}, { "plug" }, n })
  -- the second Neovim's own judgement, asked for that plugin all the same
  ok("this process takes the lock", M.lock(lazy_root))
  local result, how = M.update({ { name = "plug", commit = mine } }, config, lazy_root) -- asked for the very commit it is at
  M.unlock()
  local rec = type(result) == "table" and result or {}
  eq("the REAL second Neovim, asked to update it, leaves it, and its record says so",
    { how, rec.complete, type(rec.plugins) == "table" and type(rec.plugins.plug) == "table" and rec.plugins.plug.state, rec.lock_file },
    { "signal 9", true, "left", "unchanged" }) -- its last act is to stop its own group, itself included
  eq("the checkout is the user's still: its commit, a file not committed, its origin, and its line in the real lock file",
    { head(), read(installed .. "/the-users-own-note.txt"), sh({ "git", "-C", installed, "config", "--get", "remote.origin.url" }), read(config .. "/lazy-lock.json") },
    { mine, "not committed\n", fork, lock_before })
  -- put back
  vim.fn.delete(installed .. "/the-users-own-note.txt")
  sh({ "git", "-C", installed, "remote", "set-url", "origin", bare })
  sh({ "git", "-C", installed, "checkout", "-q", "--detach", was })
  said()
  -- lazy.nvim's own origin step reads a checkout's origin again, later, and deletes the checkout
  -- when it does not find its own address. The one the second Neovim runs deletes nothing.
  local step, step_said = M.harmless_origin(), {}
  local own = { name = "plug", dir = installed, url = bare, _ = { installed = true } }
  local other = { name = "plug", dir = installed, url = "https://example.invalid/another.git", _ = { installed = true } }
  eq("the origin step of the second Neovim passes over a checkout at its own address, and not one from another", { step.skip(own), step.skip(other) }, { true, false })
  uv.fs_chmod(installed .. "/.git/config", 0)
  local unread = step.skip(own)
  uv.fs_chmod(installed .. "/.git/config", 420)
  ok("nor one whose origin cannot be read just then", uv.getuid() == 0 or unread == false, unread)
  step.run({ plugin = other, error = function(_, msg) step_said[#step_said + 1] = msg end })
  eq("for those it fails, and nothing is deleted or cloned: the checkout, its commit and its origin are as they were",
    { #step_said, head(), sh({ "git", "-C", installed, "config", "--get", "remote.origin.url" }) }, { 1, was, bare })
end

-- ── [9] the lock ──────────────────────────────────────────────────────────
print("\n[9] a plugin folder being written is not read")
---Start a real, ordinary second Neovim; `ended` is set when it ends.
local noplugins_mark = sandbox .. "/started-without-plugins"
local function second_neovim(env)
  local s = { ended = nil }
  s.proc = vim.system({ vim.v.progpath, "--headless", "+qa" }, { text = true, env = env }, function(res) s.ended = res end)
  return s
end
do
  eq("the lock's file is beside the plugin folder it guards, whatever folder this Neovim keeps its state in",
    { M.lock_file("/a/b/lazy"), M.lock_file(), vim.startswith(M.lock_file(), vim.fn.stdpath("state")) },
    { "/a/b/lazy.autovim-update.lock", data .. "/lazy.autovim-update.lock", false })
  eq("free to begin with", locked(lazy_root), false)
  eq("taken by this process", { M.lock(lazy_root), M.lock_fd() ~= nil }, { true, true })
  eq("not taken twice", M.lock(lazy_root), false)
  eq("no other process holds it, and nothing waits on its own lock", { locked(lazy_root), (M.wait_unlocked(lazy_root)) }, { false, 0 })
  local h = holder()
  eq("a second process cannot take it", h.said, "busy")
  vim.wait(5000, function() return gone(h.pid) end, 20)
  M.unlock()
  eq("let go", { M.lock_fd(), locked(lazy_root) }, { nil, false })
  ok("its file stays: a lock is on a file, and a new file would be another lock", there(M.lock_file(lazy_root)))

  ok("the lock's file is marked, once a lock on it was seen to work", (uv.fs_stat(M.lock_file(lazy_root)) or {}).size > 0)
  eq("and any user may read it (0644): a lock on it needs no more, and one user's start must not shut out another's",
    bit.band((uv.fs_stat(M.lock_file(lazy_root)) or { mode = 0 }).mode, 292), 292)
  -- a lock file this user may read and not write: another user's start made it (root's, with this home)
  uv.fs_chmod(M.lock_file(lazy_root), 292)
  eq("a lock file this user may only read: a look says free, and the lock is taken and let go as on its own",
    { (M.look(lazy_root)), M.lock(lazy_root), M.lock_fd() ~= nil }, { "free", true, true })
  M.unlock()
  uv.fs_chmod(M.lock_file(lazy_root), 420)
  -- a file the system says cannot be locked at all ("operation not supported"): that is no holder
  local real_flock = M._flock
  M._flock = function() return false, EOPNOTSUPP end
  eq("where the system says the file cannot be locked at all, nobody holds the lock, and no start waits",
    { (M.look(lazy_root)), (M.wait_unlocked(lazy_root)) }, { "free", 0 })
  local had, why_not = M.lock(lazy_root)
  ok("the lock is not had there, and the reason is not that it is held",
    had == false and type(why_not) == "string" and why_not ~= "held" and why_not:find(tostring(EOPNOTSUPP), 1, true) ~= nil, { had, why_not })
  local n0 = spawns
  local r0 = M.before_lazy({ wanted = first, alone = true })
  ok("a start there makes no update, looks nothing up, says why, and is not told to start without plugins",
    r0.checked == false and type(r0.skipped) == "string" and r0.skipped:find("no lock here", 1, true) ~= nil and r0.unresolved == nil and spawns == n0, r0)
  -- "no locks" (ENOLCK) is two things. Of a file that was never locked it is the file system's own
  -- answer: there is no holder, and no mark is made. Of a file that was, it says nothing (below).
  local never = sandbox .. "/never-locked/lazy"
  write(M.lock_file(never), "")
  M._flock = function() return false, ENOLCK end
  local usable, why_unusable = M.lock_usable(never)
  eq("ENOLCK of a lock file that was never locked: free, no update there, and the file is left unmarked",
    { (M.look(never)), usable, type(why_unusable) == "string" and why_unusable:find("no lock here", 1, true) ~= nil, uv.fs_stat(M.lock_file(never)).size },
    { "free", false, true, 0 })
  -- … and only of a file KNOWN to be empty. One whose size cannot be asked may be a marked one.
  local real_fstat = M._fstat
  M._fstat = function() return nil, "EIO" end
  eq("ENOLCK of a lock file whose size cannot be asked: it cannot be told, since the file may be a marked one", (M.look(never)), "unknown")
  M._fstat = real_fstat
  local asks = 0
  M._flock = function(fd, op)
    asks = asks + 1
    if asks < 3 then return false, EINTR end
    return real_flock(fd, op)
  end
  eq("a lock whose asking was interrupted is asked for again", { M.lock(lazy_root), asks >= 3 }, { true, true })
  M.unlock()
  M._flock = real_flock
  -- a lock file that cannot be seen to carry the mark is not used: nothing is locked that a look
  -- could take for a file never locked
  M._fstat = function() return nil, "EIO" end
  local unmarked = "the lock's file could not be marked (" .. M.lock_file(lazy_root) .. ")"
  eq("a lock file whose size cannot be asked: the lock cannot be used there, and is not taken",
    { { M.lock_usable(lazy_root) }, { M.lock(lazy_root) }, M.lock_fd() }, { { false, unmarked }, { false, unmarked } })
  M._fstat = real_fstat
  do -- The lock's file replaced while the lock is taken (moved away, and a new one made in its place):
    -- the lock would be on a file that no other Neovim opens. It is not had.
    local file, moved = M.lock_file(lazy_root), M.lock_file(lazy_root) .. ".moved-away"
    local replaced = false
    M._flock = function(fd, op)
      local got, errno = real_flock(fd, op)
      if not replaced and bit.band(op, 1) ~= 0 then -- after the shared ask (LOCK_SH), by which the file is seen to be lockable
        replaced = true
        assert(os.rename(file, moved))
        write(file, "")
      end
      return got, errno
    end
    local got_it, why_replaced = M.lock(lazy_root)
    M._flock = real_flock
    ok("a lock file replaced while the lock is taken: the lock is not had, and it says why",
      replaced and got_it == false and type(why_replaced) == "string" and why_replaced:find("was replaced", 1, true) ~= nil and M.lock_fd() == nil,
      { replaced, got_it, why_replaced })
    eq("the file now at the path is as it was made, with no mark and no lock on it: the mark went to the file that was locked",
      { uv.fs_stat(file).size, (uv.fs_stat(moved) or { size = 0 }).size > 0, (M.look(lazy_root)) }, { 0, true, "free" })
    os.remove(moved)
    eq("the next taking marks the file that is there, and has the lock on it", { M.lock(lazy_root), uv.fs_stat(file).size > 0 }, { true, true })
    M.unlock()
  end

  -- another process holds it
  h = holder()
  eq("a second process takes it", h.said, "held")
  eq("then it is held by another, and cannot be taken: the system says it is held", { locked(lazy_root), M.lock(lazy_root) }, { true, false, "held" })
  eq("a look at it says held", (M.look(lazy_root)), "held")

  -- A look that cannot tell admits nobody: with the lock HELD, each of these looks answers
  -- "unknown", and a start is told not to read the plugin folder, at once.
  local function cannot_tell(name)
    local state, why = M.look(lazy_root)
    local n1 = spawns
    local rb = M.before_lazy({ wanted = first, alone = true })
    ok(name .. ": the look says unknown, with why, and the start is told not to read the plugin folder, and which file the lock's is",
      state == "unknown" and type(why) == "string" and rb.checked == false and type(rb.unresolved) == "string"
        and rb.unresolved:find("could not be told", 1, true) ~= nil and rb.lock == M.lock_file(lazy_root) and spawns == n1, { state, why, rb })
  end
  local flock_as_it_is, can_lock_as_it_is, look_as_it_is, fstat_as_it_is = M._flock, M.can_lock, M.look, M._fstat
  M._flock = function() return false, EIO end -- an error that says nothing about a holder
  cannot_tell("flock fails with an error that says nothing")
  -- the user's own word for an "unknown" that never passes: read on all the same
  vim.env.AUTOVIM_READ_ON_UNKNOWN_LOCK = "1"
  local _, read_on, no_why, what_was_not_known = M.wait_unlocked(lazy_root)
  local with_word = M.before_lazy({ wanted = first, alone = false })
  vim.env.AUTOVIM_READ_ON_UNKNOWN_LOCK = nil
  ok("with AUTOVIM_READ_ON_UNKNOWN_LOCK=1 a look that cannot tell lets the start read, and the report says what was not known",
    read_on == true and no_why == nil and type(what_was_not_known) == "string" and with_word.unresolved == nil
      and type(with_word.read_on_unknown) == "string" and with_word.read_on_unknown:find("could not be told", 1, true) ~= nil,
    { read_on, no_why, what_was_not_known, with_word })
  do
    local warned = M.why_read_on(with_word)
    ok("such a start's report names the lock's file, and what it says once it is up: that it read without knowing, by which variable, and that the folder may have been changing",
      with_word.lock == M.lock_file(lazy_root) and warned:find("AUTOVIM_READ_ON_UNKNOWN_LOCK=1", 1, true) ~= nil
        and warned:find("without knowing whether a plugin update is running", 1, true) ~= nil and warned:find("read a folder that was changing", 1, true) ~= nil
        and warned:find(M.lock_file(lazy_root), 1, true) ~= nil, { with_word.lock, warned })
  end
  M._flock = function() return false, ENOLCK end -- the system out of room for locks, the lock held all the while
  cannot_tell("flock says ENOLCK of a file that has been locked before")
  M._fstat = function() return nil, "EIO" end -- … and its size cannot be asked either: that is not "no mark"
  cannot_tell("flock says ENOLCK of a held, marked file whose size cannot be asked")
  M._fstat = fstat_as_it_is
  M._flock = flock_as_it_is
  M.can_lock = function() return false end
  cannot_tell("this Neovim has no file lock of its own")
  M.can_lock = can_lock_as_it_is
  if uv.getuid() ~= 0 then -- (root opens what it likes)
    uv.fs_chmod(M.lock_file(lazy_root), 0)
    cannot_tell("the lock's file cannot be opened")
    uv.fs_chmod(M.lock_file(lazy_root), 384)
  end
  do -- a lock that is HELD is waited for, whatever the user's word: the variable is for "unknown" alone
    local bound_was = M.READER_WAIT_MS
    M.READER_WAIT_MS = 300
    vim.env.AUTOVIM_READ_ON_UNKNOWN_LOCK = "1"
    local _, let_in, held_why = M.wait_unlocked(lazy_root)
    vim.env.AUTOVIM_READ_ON_UNKNOWN_LOCK = nil
    M.READER_WAIT_MS = bound_was
    eq("with that word set, a held lock is still waited for, and a wait that runs out still shows nothing", { let_in, held_why }, { false, "timed out" })
  end
  do -- the whole reason, said once the editor is up: it names the lock's file and the way out
    local file = "/x/lazy.autovim-update.lock"
    local whole = M.why_no_plugins({ unresolved = "it could not be told whether a plugin update is running (the lock's file could not be opened: " .. file .. " (EACCES))", lock = file })
    ok("why a start has no plugins, for a look that could not tell: the lock's file, that it is not to be removed, and the variable that reads on, for one start with no other Neovim running",
      whole:find(file, 1, true) ~= nil and whole:find("Do not remove that file", 1, true) ~= nil and whole:find("or remove it", 1, true) == nil
        and whole:find("AUTOVIM_READ_ON_UNKNOWN_LOCK=1", 1, true) ~= nil and whole:find("once no Neovim of yours is running at all", 1, true) ~= nil, whole)
    local function times(text, part) return select(2, text:gsub(vim.pesc(part), "")) end
    local no_path = M.why_no_plugins({ unresolved = "it could not be told whether a plugin update is running (the lock could not be asked for (error 5))", lock = file })
    eq("it names the lock's file once, whether or not the reason does", { times(whole, file), times(no_path, file) }, { 1, 1 })
    ok("for a wait that ran out it says another Neovim's update was running, and for this start's own update, that",
      M.why_no_plugins({ unresolved = "timed out" }):find("another Neovim's plugin update was still running", 1, true) ~= nil
        and M.why_no_plugins({ unresolved = "the update could not be stopped" }):find("the update could not be stopped", 1, true) ~= nil)
  end
  M.look = function() error("the look itself failed") end
  local raised = M.before_lazy({ wanted = first, alone = true })
  M.look = look_as_it_is
  ok("a wait that raises has shown nothing either: the start is told not to read the plugin folder",
    raised.checked == false and type(raised.unresolved) == "string" and raised.unresolved:find("the look itself failed", 1, true) ~= nil, raised)
  -- … and REAL readers, started with the lock held, that cannot tell: none loads the plugin
  vim.fn.delete(loaded_mark)
  vim.fn.delete(noplugins_mark)
  local blind = second_neovim({ AUTOVIM_TEST_FLOCK_ERRNO = "5" })
  vim.wait(60000, function() return blind.ended ~= nil end, 50)
  ok("a REAL second Neovim whose flock fails with an error that says nothing, the lock held: it starts without plugins, at once",
    blind.ended ~= nil and blind.ended.code == 0 and read(loaded_mark) == nil and (read(noplugins_mark) or ""):find("could not be told", 1, true) ~= nil,
    { blind.ended, read(loaded_mark), read(noplugins_mark) })
  vim.fn.delete(noplugins_mark)
  if uv.getuid() ~= 0 then
    uv.fs_chmod(M.lock_file(lazy_root), 0)
    blind = second_neovim()
    vim.wait(60000, function() return blind.ended ~= nil end, 50)
    uv.fs_chmod(M.lock_file(lazy_root), 384)
    ok("a REAL second Neovim that cannot open the lock's file, the lock held: it starts without plugins",
      blind.ended ~= nil and blind.ended.code == 0 and read(loaded_mark) == nil and (read(noplugins_mark) or ""):find("could not be told", 1, true) ~= nil,
      { blind.ended, read(loaded_mark), read(noplugins_mark) })
    vim.fn.delete(noplugins_mark)
  end
  stop(h)
  eq("when its holder is killed the lock is free at once: nothing is left to judge stale", { locked(lazy_root), (M.look(lazy_root)) }, { false, "free" })
  -- the control: with the lock free and nothing in the way of a look, a REAL second Neovim loads the plugin
  local free_reader = second_neovim()
  vim.wait(60000, function() return free_reader.ended ~= nil end, 50)
  eq("the control: a REAL second Neovim started with the lock free loads the plugin, and is not told otherwise",
    { free_reader.ended and free_reader.ended.code, read(loaded_mark), read(noplugins_mark) }, { 0, "loaded\n" })
  vim.fn.delete(loaded_mark)
  vim.fn.delete(sourced_mark)
  -- … one that keeps its own state somewhere else: the lock is the plugin folder's, not the state's
  h = holder({ XDG_STATE_HOME = sandbox .. "/another-state" })
  eq("a process with another state folder takes the same lock", { h.said, locked(lazy_root), M.lock(lazy_root) }, { "held", true, false, "held" })

  -- a wait that does not see the lock let go has shown nothing
  local bound = M.READER_WAIT_MS
  M.READER_WAIT_MS = 400
  local waited, let_go, why = M.wait_unlocked(lazy_root)
  ok("a wait that runs out with the lock still held says so", waited >= 350 and waited < 5000 and let_go == false and why == "timed out", { waited, let_go, why })
  local n = spawns
  local r = M.before_lazy({ wanted = first, alone = true })
  ok("and the start is told not to read the plugin folder: nothing is checked, nothing started",
    r.unresolved == "timed out" and r.checked == false and spawns == n, r)
  M._wait = function() return false, -2 end -- Ctrl-C
  waited, let_go, why = M.wait_unlocked(lazy_root)
  M._wait = real_wait
  eq("an interrupted wait says so too", { let_go, why }, { false, "interrupted" })
  M.READER_WAIT_MS = bound
  -- a REAL second Neovim that cannot wait it out starts without plugins
  vim.fn.delete(loaded_mark)
  vim.fn.delete(sourced_mark)
  local s = second_neovim({ AUTOVIM_TEST_READER_WAIT_MS = "500" })
  vim.wait(60000, function() return s.ended ~= nil end, 50)
  eq("a REAL second Neovim whose wait runs out ends well, having started without plugins: none loaded, none sourced",
    { s.ended and s.ended.code, read(noplugins_mark), read(loaded_mark), read(sourced_mark) }, { 0, "timed out\n" })
  vim.fn.delete(noplugins_mark)
  -- the real lua/config/lazy.lua, with the lock held and its wait run out: lazy.nvim is left alone
  local says = sandbox .. "/real-lazy-lua.says"
  local res = vim.system({
    vim.v.progpath, "--headless", "-u", "NONE",
    "--cmd", "set rtp^=" .. root,
    "--cmd", "lua require('config.startup_update').READER_WAIT_MS = 500",
    "-c", "lua require('config.lazy')",
    "-c", ("lua local f = io.open(%q, 'w'); f:write(vim.inspect({ unresolved = (vim.g.autovim_startup_update or {}).unresolved, lazy_set_up = package.loaded['lazy.core.config'] ~= nil and require('lazy.core.config').options.root ~= nil })); f:close()"):format(says),
    "+qa",
  }, { text = true }):wait(120000)
  ok("the real lua/config/lazy.lua, its wait run out: it says the start is without plugins and never sets lazy.nvim up",
    res.code == 0 and (read(says) or ""):find('unresolved = "timed out"', 1, true) ~= nil and (read(says) or ""):find("lazy_set_up = false", 1, true) ~= nil
      and ((res.stdout or "") .. (res.stderr or "")):find("started WITHOUT plugins", 1, true) ~= nil,
    { res.code, read(says), res.stderr })

  -- … and in a REAL terminal, where the editor comes up and stays: after a wait that ran out the one
  -- short line has said it, and nothing more stops the start ("Press ENTER"). The whole reason is
  -- said once the editor is up only where a look could not tell: there it is needed, and is to be read.
  do
    local back_to = vim.api.nvim_get_current_buf()
    ---The real lua/config/lazy.lua in a terminal of its own, with `setup` run first. Its screen when
    ---`shown` is first on it (nil when it never is), and its screen two seconds later. A screen is
    ---read as one run of text: a line that the terminal broke is whole again.
    local function real_start(setup, shown)
      local buf = vim.api.nvim_create_buf(false, true)
      vim.api.nvim_set_current_buf(buf)
      local job = vim.fn.jobstart({ vim.v.progpath, "-u", "NONE", "--cmd", "set rtp^=" .. root, "--cmd", "lua " .. setup, "-c", "lua require('config.lazy')" }, { term = true })
      local function screen() return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "") end
      local at_first
      vim.wait(30000, function()
        local now = screen()
        if now:find(shown, 1, true) then at_first = now end
        return at_first ~= nil
      end, 50)
      vim.wait(2000, function() return false end, 100)
      local later = screen()
      vim.fn.jobstop(job)
      vim.fn.jobwait({ job }, 10000)
      vim.api.nvim_set_current_buf(back_to)
      vim.api.nvim_buf_delete(buf, { force = true })
      return at_first, later
    end
    local at_first, later = real_start("require('config.startup_update').READER_WAIT_MS = 500", "started WITHOUT plugins")
    ok("the real lua/config/lazy.lua in a real terminal, its wait run out: the short line is said, and two seconds into the session nothing has stopped it at \"Press ENTER\" and no longer reason was put on the screen",
      at_first ~= nil and at_first:find("another Neovim updates them", 1, true) ~= nil and later:find("Press ENTER", 1, true) == nil and later:find("Do not remove", 1, true) == nil,
      { at_first, later })
    at_first, later = real_start("require('config.startup_update')._flock = function() return false, 5 end", "Do not remove")
    ok("the same where a look cannot tell: once the editor is up the whole reason is on the screen, with what not to do with the lock's file",
      at_first ~= nil and at_first:find("Do not remove", 1, true) ~= nil, { at_first, later })
  end

  -- a REAL second Neovim started while another process holds the lock: it waits, and goes on when
  -- the lock is let go
  s = second_neovim()
  vim.wait(2500, function() return s.ended ~= nil end, 50)
  eq("a REAL second Neovim started now has, after 2.5 s, neither ended nor loaded the plugin", { s.ended == nil, read(loaded_mark) }, { true, nil })
  stop(h)
  vim.wait(60000, function() return s.ended ~= nil end, 50)
  eq("when the lock's holder ends it goes on, loads the plugin and ends well", { s.ended and s.ended.code, read(loaded_mark), read(noplugins_mark) }, { 0, "loaded\n" })
  ok("it said that it was waiting",
    s.ended ~= nil and ((s.ended.stdout or "") .. (s.ended.stderr or "")):find("waiting for another Neovim's update", 1, true) ~= nil, s.ended)
  if s.ended == nil then s.proc:kill(9) end
  vim.fn.delete(loaded_mark)
  vim.fn.delete(sourced_mark)

  -- The same start in a REAL terminal (Neovim's own terminal emulator holds its screen). A start
  -- with no screen prints the notice whatever is drawn after it; one with a screen shows it only
  -- if nothing wipes it, and a start that waits and shows nothing looks frozen.
  h = holder()
  local term_buf, back = vim.api.nvim_create_buf(false, true), vim.api.nvim_get_current_buf()
  vim.api.nvim_set_current_buf(term_buf)
  -- Something is on the message line before the notice, as it is at many a start (a terminal that
  -- does not answer Neovim's questions gets a warning, for one): a redraw after the notice then
  -- wipes both, and one before it leaves the notice alone on the line.
  local term_job = vim.fn.jobstart({ vim.v.progpath, "+qa" }, { term = true, env = { AUTOVIM_TEST_EARLIER_MESSAGE = "1" } })
  local function screen() return table.concat(vim.api.nvim_buf_get_lines(term_buf, 0, -1, false), "\n") end
  local notice = "waiting for another Neovim's update"
  local seen = vim.wait(30000, function() return screen():find(notice, 1, true) ~= nil end, 100)
  vim.wait(1500, function() return false end, 100)
  ok("in a real terminal the notice is on the screen while the start waits, and it stays there", seen and screen():find(notice, 1, true) ~= nil, screen())
  ok("with no \"Press ENTER\" after it, and what was said earlier gone from the line", screen():find("Press ENTER", 1, true) == nil and screen():find("an earlier message", 1, true) == nil, screen())
  ok("with the key that ends the wait in it", screen():find("Ctrl-C", 1, true) ~= nil, screen())
  stop(h)
  local term_ended = vim.fn.jobwait({ term_job }, 60000)
  eq("and that Neovim goes on when the lock is let go, loads the plugin and ends well", { term_ended[1], read(loaded_mark) }, { 0, "loaded\n" })
  vim.api.nvim_set_current_buf(back)
  vim.api.nvim_buf_delete(term_buf, { force = true })
  vim.fn.delete(loaded_mark)
  vim.fn.delete(sourced_mark)

  -- … and in a NARROW one, where the whole notice does not fit: it is cut to the cells there are,
  -- and no "Press ENTER" stops the start
  h = holder()
  local narrow_buf = vim.api.nvim_create_buf(false, true)
  vim.cmd("botright 30vsplit") -- a window 30 cells wide: a terminal is as wide as the window it is in
  vim.api.nvim_set_current_buf(narrow_buf)
  local narrow_job = vim.fn.jobstart({ vim.v.progpath, "+qa" }, { term = true, env = { AUTOVIM_TEST_EARLIER_MESSAGE = "1" } })
  local narrow_width = vim.api.nvim_win_get_width(0)
  local function narrow() return table.concat(vim.api.nvim_buf_get_lines(narrow_buf, 0, -1, false), "\n") end
  local cut_seen = vim.wait(30000, function() return narrow():find("AutoVim: wai", 1, true) ~= nil end, 100)
  vim.wait(1500, function() return false end, 100)
  ok("in a terminal 30 cells wide the notice is on the screen, cut short, with no \"Press ENTER\"",
    narrow_width == 30 and cut_seen and narrow():find("AutoVim: wai", 1, true) ~= nil and narrow():find("…", 1, true) ~= nil
      and narrow():find("no plugins", 1, true) == nil and narrow():find("Press ENTER", 1, true) == nil, { narrow_width, narrow() })
  stop(h)
  local narrow_ended = vim.fn.jobwait({ narrow_job }, 60000)
  eq("and that Neovim goes on when the lock is let go, and ends well", { narrow_ended[1], read(loaded_mark) }, { 0, "loaded\n" })
  vim.cmd("close") -- the narrow window
  vim.api.nvim_buf_delete(narrow_buf, { force = true })
  vim.fn.delete(loaded_mark)
  vim.fn.delete(sourced_mark)
end

print("\n[9b] the writer holds the lock its starter took, and keeps it when its starter dies")
do
  -- A REAL Neovim that takes the lock and starts a writer, as this module does, and is then killed
  -- while the writer runs. The writer is a stand-in (a shell that stays), started by M.update with
  -- the lock in its hand.
  local starter_script, writer_pid_file = sandbox .. "/starter.lua", sandbox .. "/writer.pid"
  write(starter_script, [[
package.path = arg[1] .. "/lua/?.lua;" .. arg[1] .. "/lua/?/init.lua;" .. package.path
local M = require("config.startup_update")
M.update_command = function() return { "sh", "-c", arg[3] } end
assert(M.lock(arg[2]), "the starter could not take the lock")
M.update({ { name = "plug" } }, "/no-config", arg[2])
os.exit(0)
]])
  local starter = vim.system({ vim.v.progpath, "--clean", "--headless", "-l", starter_script, root, lazy_root,
    "echo $$ > " .. vim.fn.shellescape(writer_pid_file) .. "; sleep 120" }, { text = true })
  vim.wait(20000, function() return tonumber(vim.trim(read(writer_pid_file) or "")) ~= nil end, 20)
  local writer = tonumber(vim.trim(read(writer_pid_file) or ""))
  ok("a starter took the lock and started its writer", type(writer) == "number" and locked(lazy_root), { writer, starter.pid })
  uv.kill(starter.pid, "sigkill") -- the starter dies, at once, the writer running
  vim.wait(5000, function() return gone(starter.pid) end, 20)
  eq("the starter is gone and its writer runs: the lock is held still, and cannot be taken",
    { gone(starter.pid), writer ~= nil and not gone(writer), locked(lazy_root), M.lock(lazy_root) }, { true, true, true, false, "held" })
  local s = second_neovim()
  vim.wait(2500, function() return s.ended ~= nil end, 50)
  eq("a REAL second Neovim started now has, after 2.5 s, neither ended nor loaded the plugin", { s.ended == nil, read(loaded_mark) }, { true, nil })
  if writer then uv.kill(-writer, "sigkill") end -- the writer ends
  vim.wait(60000, function() return s.ended ~= nil end, 50)
  eq("when the writer ends the lock is free, and the second Neovim goes on, loads the plugin and ends well",
    { locked(lazy_root), s.ended and s.ended.code, read(loaded_mark) }, { false, 0, "loaded\n" })
  if s.ended == nil then s.proc:kill(9) end
  vim.fn.delete(loaded_mark)
  vim.fn.delete(sourced_mark)

  -- The lock's keeper: the one holder whose life is the life of what an update started.
  eq("the keeper is a headless Neovim of this program, started clean, told the lock's file and the process group it watches",
    M.keeper_command("/lazy", 4242), { vim.v.progpath, "--clean", "--headless", "-l", M.child_script(), "keep", "/lazy.autovim-update.lock", "4242" })
  eq("and told by one more word when it is handed a descriptor to say its word on",
    M.keeper_command("/lazy", 4242, true), { vim.v.progpath, "--clean", "--headless", "-l", M.child_script(), "keep", "/lazy.autovim-update.lock", "4242", "says" })
  local kres = vim.system(M.keeper_command(lazy_root, me), { text = true }):wait(60000)
  eq("a keeper that is handed no lock ends with 7, at once: it holds nothing", kres.code, 7)
  kres = vim.system({ vim.v.progpath, "--clean", "--headless", "-l", M.child_script(), "keep", M.lock_file(lazy_root), "0" }, { text = true }):wait(60000)
  eq("and one told no process group ends with 4", kres.code, 4)
  do -- its word: handed the lock and a pipe, it says on the pipe that it holds the lock for that group
    local sleeper, sleeper_pid = uv.spawn("sleep", { args = { "60" }, detached = true }, function() end)
    ok("this process takes the lock", M.lock(lazy_root))
    local p = assert(uv.pipe())
    local kargv, kcode = M.keeper_command(lazy_root, sleeper_pid, true), nil
    local kh = real_spawn(kargv[1], { args = vim.list_slice(kargv, 2), stdio = { nil, nil, nil, M.lock_fd(), p.write }, detached = true }, function(c) kcode = c end)
    uv.fs_close(p.write)
    M.unlock() -- from here the keeper alone holds the lock
    local word, over = "", false
    local rp = uv.new_pipe(false)
    rp:open(p.read)
    rp:read_start(function(_, data)
      if data then word = word .. data else over = true end
    end)
    vim.wait(20000, function() return over end, 20)
    rp:close()
    eq("a keeper handed the lock and a pipe says there, once, that it holds the lock for that group, closes its end of the pipe, and goes on holding",
      { word, over, kcode, (M.look(lazy_root)) }, { ("kept %d\n"):format(sleeper_pid), true, nil, "held" })
    uv.kill(-sleeper_pid, "sigkill")
    vim.wait(10000, function() return kcode ~= nil end, 20)
    eq("and when that group is gone it ends, and the lock is free", { kcode, (M.look(lazy_root)) }, { 0, "free" })
    for _, h in ipairs({ sleeper, kh }) do
      if h and not h:is_closing() then h:close() end
    end
    -- a keeper handed another open file of the lock's, and not the lock: it holds nothing, so it says nothing
    do
      local watched, watched_pid = uv.spawn("sleep", { args = { "60" }, detached = true }, function() end)
      ok("this process takes the lock", M.lock(lazy_root))
      local another = assert(uv.fs_open(M.lock_file(lazy_root), "a+", 384))
      local p2 = assert(uv.pipe())
      local argv2, code2 = M.keeper_command(lazy_root, watched_pid, true), nil
      local h2 = real_spawn(argv2[1], { args = vim.list_slice(argv2, 2), stdio = { nil, nil, nil, another, p2.write }, detached = true }, function(c) code2 = c end)
      uv.fs_close(p2.write)
      uv.fs_close(another)
      local said2, over2 = "", false
      local rp2 = uv.new_pipe(false)
      rp2:open(p2.read)
      rp2:read_start(function(_, data)
        if data then said2 = said2 .. data else over2 = true end
      end)
      vim.wait(20000, function() return over2 and code2 ~= nil end, 20)
      rp2:close()
      M.unlock()
      eq("a keeper handed another open file of the lock's in place of the lock: it ends with 7, and its end of the pipe closes with nothing said",
        { said2, over2, code2 }, { "", true, 7 })
      uv.kill(-watched_pid, "sigkill")
      vim.wait(5000, function() return code2 ~= nil end, 20)
      for _, h in ipairs({ watched, h2 }) do
        if h and not h:is_closing() then h:close() end
      end
    end
    -- what is open on that descriptor and is no pipe is not written to: a keeper says its word to
    -- the one it was started to tell, and into no file that happens to be open there
    local bystander = sandbox .. "/open-where-the-word-goes"
    local bfd = assert(uv.fs_open(bystander, "w", 420))
    ok("this process takes the lock", M.lock(lazy_root))
    kargv, kcode = M.keeper_command(lazy_root, ended_pid(), true), nil -- a group that is gone already: it ends at once
    kh = real_spawn(kargv[1], { args = vim.list_slice(kargv, 2), stdio = { nil, nil, nil, M.lock_fd(), bfd }, detached = true }, function(c) kcode = c end)
    vim.wait(20000, function() return kcode ~= nil end, 20)
    uv.fs_close(bfd)
    M.unlock()
    if kh and not kh:is_closing() then kh:close() end
    eq("a keeper with a file that is no pipe where its word would go: it keeps and ends as ever, and writes nothing into that file", { kcode, read(bystander) }, { 0, "" })
  end
  do -- A group of which only ended processes are left, which nobody collects (a container whose first
    -- process is no init): the system says the group is there, and nothing of it can run any more.
    local gone_as_it_is, members_as_it_is, look_ms = M._group_gone, M._group_members, M.ENDED_LOOK_MS
    local readings = 0
    M._group_gone = function() return false end -- the system says each of these groups is there
    M.ENDED_LOOK_MS = 0 -- for the rule itself: every asking is a reading
    local function listed(...)
      local answers, n = { ... }, 0
      M._group_members = function()
        readings = readings + 1
        n = math.min(n + 1, #answers)
        return answers[n] or nil
      end
    end
    local ended, other, living = { pid = 11, ended = true }, { pid = 13, ended = true }, { pid = 12, ended = false }
    listed({ ended, other })
    eq("a group that is there, every member of it ended: over once two readings name the same members, and not at the first",
      { M.group_over(900001), M.group_over(900001), readings }, { false, true, 2 })
    listed({ ended, living })
    eq("one with a member that has not ended is not over, however often it is read", { M.group_over(900002), M.group_over(900002) }, { false, false })
    listed({ ended }, { ended, other }, { ended, other })
    eq("ended members that are not the same from one reading to the next (a worker started another and ended): not over until two readings agree",
      { M.group_over(900003), M.group_over(900003), M.group_over(900003) }, { false, false, true })
    listed({ ended }, { ended, living }, { ended })
    eq("all ended, then a living member, then all ended: the two readings that agree are not one after the other, and it is not over",
      { M.group_over(900007), M.group_over(900007), M.group_over(900007) }, { false, false, false })
    listed({})
    eq("a group that is there with no member listed has shown nothing: not over", { M.group_over(900004), M.group_over(900004) }, { false, false })
    listed(false)
    eq("and where the group cannot be read whole, only a group that is gone is over", { M.group_over(900005), M.group_over(900005) }, { false, false })
    listed({ ended }, false, { ended })
    eq("a reading that is not whole between two that agree: not over", { M.group_over(900008), M.group_over(900008), M.group_over(900008) }, { false, false, false })
    M.ENDED_LOOK_MS = look_ms
    listed({ ended })
    readings = 0
    local first_asked, asked_again = M.group_over(900006), M.group_over(900006)
    eq("a group is read member by member no more than once in its time, however often it is asked about", { first_asked, asked_again, readings }, { false, false, 1 })
    M._group_gone, M._group_members = gone_as_it_is, members_as_it_is
    ---Ask twice about a group, a look's time apart (a short one, for this process alone).
    local function asked_twice(pgid)
      M.ENDED_LOOK_MS = 50
      local first = M.group_over(pgid)
      vim.wait(150, function() return false end, 50)
      local second = M.group_over(pgid)
      M.ENDED_LOOK_MS = look_ms
      return first, second
    end
    ---A keeper started with the lock this process holds, for a group; this process then lets go.
    local function keeper_for(pgid)
      ok("this process takes the lock", M.lock(lazy_root))
      local argv, k = M.keeper_command(lazy_root, pgid), {}
      k.handle, k.pid = real_spawn(argv[1], { args = vim.list_slice(argv, 2), stdio = { nil, nil, nil, M.lock_fd() }, detached = true }, function(c) k.code = c end)
      M.unlock()
      return k
    end
    local function done_with(k)
      if k.code == nil and k.pid then uv.kill(k.pid, "sigkill") end
      if k.handle and not k.handle:is_closing() then k.handle:close() end
    end
    if uv.os_uname().sysname == "Linux" then
      -- a REAL one: a process that leads a session of its own and ends, under a parent that collects nothing
      local zfile = sandbox .. "/ended-and-not-collected.pid"
      vim.fn.delete(zfile)
      -- (the sandbox's path has nothing in it that a shell reads: it is written as it is, inside the quotes)
      local uncollecting = vim.system({ "sh", "-c", "setsid sh -c 'echo $$ > " .. zfile .. "' & exec sleep 120" })
      vim.wait(10000, function() return tonumber(vim.trim(read(zfile) or "")) ~= nil end, 20)
      local z = tonumber(vim.trim(read(zfile) or ""))
      local function its_members() return z and M._group_members(z) or nil end
      vim.wait(5000, function()
        local m = its_members() or {}
        return #m == 1 and m[1].ended
      end, 20)
      local first, second = asked_twice(z or 1)
      eq("a REAL group whose one member has ended and is not collected: the system says the group is there, its member is listed as ended, and it is over at the second reading",
        { z and M._group_gone(z), its_members(), first, second }, { false, { { pid = z, ended = true } }, false, true })
      -- the keeper lets go for such a group, the lock in its hand
      local k = keeper_for(z or 1)
      vim.wait(15000, function() return k.code ~= nil end, 20)
      eq("a keeper whose group has only that ended member left lets go, though the system says the group is there",
        { k.code, z and M._group_gone(z), (M.look(lazy_root)) }, { 0, false, "free" })
      done_with(k)
      uncollecting:kill(9)
      -- the control: an ended member beside a living one. The group's leader lives and collects nothing.
      local lh, leader = uv.spawn("sh", { args = { "-c", "sleep 0.2 & exec sleep 120" }, detached = true }, function() end)
      vim.wait(5000, function()
        local m = M._group_members(leader) or {}
        return #m == 2 and (m[1].ended or m[2].ended)
      end, 20)
      local both = M._group_members(leader) or {}
      first, second = asked_twice(leader)
      eq("the control: a REAL group with an ended member and a living one is not over",
        { #both, #both == 2 and (both[1].ended ~= both[2].ended), first, second }, { 2, true, false, false })
      -- A reading must be whole. The living member's line cannot be read, or is not understood:
      -- there is then no reading at all, where leaving that member out would show ended members only.
      local read_stat = M._read_stat
      M._read_stat = function(pid)
        if tonumber(pid) == leader then return nil, "EIO" end
        return read_stat(pid)
      end
      local unread = M._group_members(leader)
      first, second = asked_twice(leader)
      M._read_stat = function(pid)
        if tonumber(pid) == leader then return "not a line of state" end
        return read_stat(pid)
      end
      local not_understood = M._group_members(leader)
      M._read_stat = function(pid)
        if tonumber(pid) == leader then return nil, "gone" end
        return read_stat(pid)
      end
      local without = M._group_members(leader) or {}
      M._read_stat = read_stat
      eq("a living member whose line cannot be read: no reading, and the group is not over; nor when its line is not understood",
        { unread, first, second, not_understood }, { nil, false, false, nil })
      eq("only a process that is no longer there is passed over", { #without, without[1] and without[1].ended }, { 1, true })
      -- … and /proc must list every process. Where it is mounted to hide the processes of other
      -- users, a member that runs as another user is not listed at all, and nothing fails to be read.
      local shows_all = M._proc_shows_all
      M._proc_shows_all = function() return false end
      local hidden = M._group_members(leader)
      M._proc_shows_all = function() return nil end
      local untold = M._group_members(leader)
      M._proc_shows_all = shows_all
      eq("where /proc hides processes, or it cannot be told whether it does, there is no reading; here it shows them all",
        { hidden, untold, M._proc_shows_all() }, { nil, nil, true })
      local plain = "26 30 0:24 / /proc rw,nosuid,nodev,noexec,relatime shared:12 - proc proc rw\n"
      eq("how /proc is mounted, read from the mounts: plain, hidepid=0 and hidepid=off show all; hidepid=2, hidepid=invisible and hidepid=1 do not; one mount that hides among two is enough; no /proc, no answer",
        { M.proc_shows_all(plain), M.proc_shows_all(plain:gsub("proc rw\n", "proc rw,hidepid=0\n")), M.proc_shows_all(plain:gsub("proc rw\n", "proc rw,hidepid=off\n")),
          M.proc_shows_all(plain:gsub("proc rw\n", "proc rw,hidepid=2\n")), M.proc_shows_all(plain:gsub("proc rw\n", "proc rw,hidepid=invisible\n")),
          M.proc_shows_all(plain:gsub("relatime", "relatime,hidepid=1")), M.proc_shows_all(plain .. plain:gsub("proc rw\n", "proc rw,hidepid=2,gid=5\n")),
          M.proc_shows_all("21 26 0:20 / /sys rw,nosuid shared:7 - sysfs sysfs rw\n") },
        { true, true, true, false, false, false, false })
      uv.kill(-leader, "sigkill")
      if lh and not lh:is_closing() then lh:close() end
      -- A process whose FIRST thread has ended while another runs: the system shows the same letter
      -- as for an ended process, and the other thread writes. It has not ended, and no lock is let go for it.
      if vim.fn.executable("python3") == 1 then
        local prog, its_pid, late = sandbox .. "/main-thread-ends.py", sandbox .. "/main-thread-ended.pid", sandbox .. "/written-after-the-main-thread-ended"
        write(prog, [[
import ctypes, os, sys, threading, time

def late():
    time.sleep(float(sys.argv[3]))
    with open(sys.argv[1], "w") as f:
        f.write("late\n")
    os._exit(0)

threading.Thread(target=late).start()
with open(sys.argv[2] + ".new", "w") as f:
    f.write(str(os.getpid()))
os.rename(sys.argv[2] + ".new", sys.argv[2])
ctypes.CDLL(None).pthread_exit(None)
]])
        vim.fn.delete(its_pid)
        vim.fn.delete(late)
        local holds = vim.system({ "sh", "-c", "setsid python3 " .. prog .. " " .. late .. " " .. its_pid .. " 5 & exec sleep 120" })
        vim.wait(10000, function() return tonumber(vim.trim(read(its_pid) or "")) ~= nil end, 20)
        local t = tonumber(vim.trim(read(its_pid) or "")) or 1
        local function letter() return ((M._read_stat(tostring(t))) or ""):match("^.*%)%s+(%S)") end
        vim.wait(3000, function() return letter() == "Z" end, 20)
        local shown, members = letter(), M._group_members(t)
        first, second = asked_twice(t)
        eq("a REAL process whose first thread has ended while another runs: the system shows Z for it, it has not ended, and its group is not over",
          { shown, members, first, second, read(late) }, { "Z", { { pid = t, ended = false } }, false, false })
        local kt = keeper_for(t)
        vim.wait(20000, function() return kt.code ~= nil end, 20)
        eq("a keeper for that group holds the lock until that thread has written and the process is gone: when it lets go, the write is there",
          { kt.code, read(late), (M.look(lazy_root)) }, { 0, "late\n", "free" })
        done_with(kt)
        holds:kill(9)
      end
    end
    do -- the keeper's word is written into a pipe alone, and its descriptor is closed whatever it could ask
      ---Everything a pipe's reading end gives, and whether its end was reached (5 s at the most).
      local function all_of(fd)
        local said, over = "", false
        local rp = uv.new_pipe(false)
        rp:open(fd)
        rp:read_start(function(_, data)
          if data then said = said .. data else over = true end
        end)
        vim.wait(5000, function() return over end, 20)
        rp:close()
        return said, over
      end
      local p1 = assert(uv.pipe())
      M.say_word(p1.write, 4242)
      eq("the keeper's word on a pipe: the word, once, and the pipe's end", { all_of(p1.read) }, { "kept 4242\n", true })
      local p2, fstat_as_it_is = assert(uv.pipe()), M._fstat
      M._fstat = function() return nil, "EIO" end
      M.say_word(p2.write, 4242)
      M._fstat = fstat_as_it_is
      eq("a keeper that cannot ask what its descriptor is says nothing there and still closes it: the reader has the pipe's end at once, and does not wait",
        { all_of(p2.read) }, { "", true })
    end
  end
  do -- The keeper can be ended from outside (at a logout, or by hand): it takes the signal. This one
    -- is handed the lock and nothing to say its word on, and is not told to say it: it then touches
    -- no descriptor but the lock's (what is open at that number in such a process is Neovim's own).
    local sleeper, sleeper_pid = uv.spawn("sleep", { args = { "60" }, detached = true }, function() end)
    ok("this process takes the lock", M.lock(lazy_root))
    local kargv, kended = M.keeper_command(lazy_root, sleeper_pid), nil
    local kh, kpid = real_spawn(kargv[1], { args = vim.list_slice(kargv, 2), stdio = { nil, nil, nil, M.lock_fd() }, detached = true }, function(c, sgn) kended = { c, sgn } end)
    M.unlock()
    vim.wait(1500, function() return false end, 50) -- it is up, and keeping
    local kept_before = { kended, (M.look(lazy_root)) }
    uv.kill(kpid, "sigterm")
    vim.wait(8000, function() return kended ~= nil end, 20)
    eq("a keeper told to end (SIGTERM) ends, its group still there, and the lock is then free",
      { kept_before, kended ~= nil, gone(sleeper_pid), (M.look(lazy_root)) }, { { nil, "held" }, true, false, "free" })
    if kended == nil then uv.kill(kpid, "sigkill") end
    uv.kill(-sleeper_pid, "sigkill")
    for _, h in ipairs({ sleeper, kh }) do
      if h and not h:is_closing() then h:close() end
    end
  end
  -- which groups are gone: only one the system says is not there
  local my_group = tonumber(sh({ "ps", "-o", "pgid=", "-p", tostring(me) }))
  eq("a group with a member is not gone, and one that is not there is", { M._group_gone(my_group), M._group_gone(ended_pid()) }, { false, true })
  if uv.getuid() ~= 0 then
    local anothers -- a process group of another user's: it cannot be asked about
    for line in sh({ "ps", "-eo", "pgid=,uid=" }):gmatch("[^\n]+") do
      local pgid, uid = line:match("^%s*(%d+)%s+(%d+)%s*$")
      if tonumber(uid) == 0 and tonumber(pgid) > 1 then
        anothers = tonumber(pgid)
        break
      end
    end
    ok("a group that may not be asked about is not gone: it is there", anothers ~= nil and M._group_gone(anothers) == false, anothers)
  end
  -- A start whose update's Neovim ended with a writer of its own still running, past the update's
  -- time: that start has no plugins, and its user quits it. The lock outlives it: it is the
  -- keeper's, for as long as that writer lives, and a reader started then is let in after the write.
  local quitter, late_file, quit_said = sandbox .. "/quitter.lua", sandbox .. "/written-after-the-editor-quit", sandbox .. "/quitter.said"
  write(quitter, [[
package.path = arg[1] .. "/lua/?.lua;" .. arg[1] .. "/lua/?/init.lua;" .. package.path
local M = require("config.startup_update")
M.UPDATE_TIMEOUT_MS, M.STOP_GRACE_MS, M.GROUP_GRACE_MS = 300, 200, 300
M.update_command = function() return { "sh", "-c", arg[3] } end
assert(M.lock(arg[2]), "the starter could not take the lock")
local _, how, left = M.update({ { name = "plug" } }, "/no-config", arg[2])
M.unlock()
local f = assert(io.open(arg[4], "w"))
f:write(tostring(how) .. ", left running: " .. tostring(left ~= nil) .. "\n")
f:close()
os.exit(0)
]])
  vim.fn.delete(late_file)
  local quit = vim.system({ vim.v.progpath, "--clean", "--headless", "-l", quitter, root, lazy_root,
    "(sleep 5; echo late > " .. vim.fn.shellescape(late_file) .. ") 3>&- > /dev/null 2>&1 & exit 0", quit_said }, { text = true }):wait(60000)
  eq("a start whose update left a writer running past its time, and which was then quit", { quit.code, read(quit_said) }, { 0, "exit 0, left running: true\n" })
  eq("the lock outlives that start, the writer not yet done: it is the keeper's", { read(late_file), (M.look(lazy_root)) }, { nil, "held" })
  local reader = second_neovim()
  vim.wait(60000, function() return reader.ended ~= nil end, 50)
  eq("a REAL second Neovim started then is let in only after that writer has written and gone, and loads the plugin",
    { reader.ended and reader.ended.code, read(late_file), read(loaded_mark), read(noplugins_mark) }, { 0, "late\n", "loaded\n" })
  ok("and then the lock is free", vim.wait(3000, function() return (M.look(lazy_root)) == "free" end, 20))
  vim.fn.delete(loaded_mark)
  vim.fn.delete(sourced_mark)
end

-- ── [10] what an update started, and who may stop it ──────────────────────
print("\n[10] nothing an update started goes on writing after it, and no signal is sent on a number")
do
  local limit, grace = M.UPDATE_TIMEOUT_MS, M.STOP_GRACE_MS
  local child_file = sandbox .. "/update-child.pid"
  local signals = {} -- every signal this module sent
  M._kill = function(pid, sig)
    signals[#signals + 1] = { pid, sig }
    return real_kill(pid, sig)
  end
  local started -- the pid of what was started last
  M._spawn = function(path, opts, on_exit)
    spawns = spawns + 1
    local handle, pid = real_spawn(path, opts, on_exit)
    started = pid
    return handle, pid
  end

  -- a stand-in that starts a process of its own and then hangs, as a build step would
  stand_in("sleep 60 & echo $! > " .. child_file .. "; sleep 60")
  M.UPDATE_TIMEOUT_MS, M.STOP_GRACE_MS = 400, 200
  ok("this process takes the lock", M.lock(lazy_root))
  local t0 = now_ms()
  local result, how = M.update({ { name = "plug" } }, config, lazy_root)
  local ms = now_ms() - t0
  eq("an update that does not end is stopped, and nothing is its result", { result, how }, { nil, "it did not end in time and was stopped" })
  ok("after its time and the grace, and no longer", ms >= 550 and ms < 8000, ms)
  local grandchild = tonumber(vim.trim(read(child_file) or ""))
  ok("the stand-in had started a process of its own", type(started) == "number" and type(grandchild) == "number", { started, grandchild })
  ok("both are stopped", vim.wait(3000, function() return started and grandchild and gone(started) and gone(grandchild) end, 20))
  eq("by one signal, to the group of the process this module had just started", signals, { { started and -started, "sigkill" } })
  eq("and with it gone the lock is this process's alone", locked(lazy_root), false)
  M.unlock()

  -- a stop that is not seen to work is no proof that writing has ended: the lock says so
  signals = {}
  local flock_before = M._flock
  M._kill = function(pid, sig) -- a signal that does nothing; and from then on no look at the lock tells anything
    signals[#signals + 1] = { pid, sig }
    M._flock = function() return false, EIO end
  end
  stand_in("sleep 60")
  release("v0.1.9") -- something to update: this cell goes through run
  local r = M.run({ wanted = first, alone = true })
  M._flock = flock_before
  M._kill = function(pid, sig)
    signals[#signals + 1] = { pid, sig }
    return real_kill(pid, sig)
  end
  eq("an update that could not be stopped: nothing is known of the plugin, and this start is told not to read the plugin folder, with no look at the lock deciding it",
    { r.unknown, r.error, r.unresolved }, { { "plug" }, "it did not end in time and could not be stopped", "the update could not be stopped" })
  eq("the lock is held still, by the one that could not be stopped", { M.lock_fd(), locked(lazy_root) }, { nil, true })
  real_kill(-started, "sigkill")
  ok("and is free when that one is gone", vim.wait(5000, function() return not locked(lazy_root) end, 20))
  ok("and that one is collected by this process, which had given up waiting for it: no ended process stays listed for as long as this Neovim lives",
    vim.wait(5000, function() return gone(started) end, 20), started)
  eq("the plugin is where it was", head(), sh({ "git", "-C", work, "rev-parse", "v0.1.8^{commit}" }))
  said()
  M.UPDATE_TIMEOUT_MS, M.STOP_GRACE_MS = limit, grace

  -- the update's own code failing with the second Neovim started: what became of the update is
  -- not known, a look at the lock decides as for any reader, and it says held
  stand_in("sleep 60")
  M._wait = function() error("the wait broke") end
  untried()
  r = M.run({ wanted = first, alone = true })
  M._wait = real_wait
  eq("a failure on the way with the second Neovim running: it is reported, and this start is told not to read the plugin folder",
    { type(r.error) == "string" and r.error:find("the wait broke", 1, true) ~= nil, r.unresolved, M.lock_fd() }, { true, "the update could not be stopped" })
  if started then real_kill(-started, "sigkill") end
  ok("and the lock is free when that one is gone", vim.wait(5000, function() return (M.look(lazy_root)) == "free" end, 20))
  said()

  -- with no keeper there is no update: what was started is stopped at once, and nothing is waited for
  local real_spawn_keeper, ran_without = M._spawn_keeper, sandbox .. "/ran-without-a-keeper"
  M._spawn_keeper = function() return nil, "no keeper today" end
  M.UPDATE_TIMEOUT_MS, M.STOP_GRACE_MS = 400, 200
  signals = {}
  stand_in("sleep 2; echo ran > " .. ran_without .. "; sleep 60")
  ok("this process takes the lock", M.lock(lazy_root))
  local unkept, unkept_how = M.update({ { name = "plug" } }, config, lazy_root)
  M.unlock()
  M._spawn_keeper = real_spawn_keeper
  M.UPDATE_TIMEOUT_MS, M.STOP_GRACE_MS = limit, grace
  vim.wait(3000, function() return false end, 100)
  eq("a keeper that cannot be started: the update is stopped at once, by its own pid, and has done nothing",
    { unkept, unkept_how, signals, read(ran_without) }, { nil, "it was not started: the lock's keeper could not be", { { started and -started, "sigkill" } } })

  -- A second Neovim that ended without stopping what it started (it alone was ended, say, in the
  -- middle of a build): what it started holds no lock, so its group is waited for, with this
  -- process's own hold kept, and no signal is sent (the group's id is no child's of this process).
  local late = sandbox .. "/written-after-the-leader-ended"
  signals = {}
  vim.fn.delete(late)
  stand_in("(sleep 2; echo late > " .. late .. ") 3>&- > /dev/null 2>&1 & " .. leaves(plug_done) .. "; exit 0")
  ok("this process takes the lock", M.lock(lazy_root))
  t0 = now_ms()
  local left
  result, how, left = M.update({ { name = "plug" } }, config, lazy_root)
  ms = now_ms() - t0
  eq("an update that ended, with a writer of its own still running: it is waited for, and has written before the update is called over",
    { type(result) == "table" and result.complete, how, left, read(late) }, { true, "exit 0", nil, "late\n" })
  ok("for as long as that writer ran, with this process holding the lock, and no signal sent", ms >= 1500 and ms < 20000 and M.lock_fd() ~= nil and #signals == 0, { ms, signals })
  M.unlock()
  -- one that outlives the update's time: this start keeps the lock for it and is told not to read
  -- the folder; the lock is let go when that writer is gone
  local group_grace = M.GROUP_GRACE_MS
  M.UPDATE_TIMEOUT_MS, M.STOP_GRACE_MS, M.GROUP_GRACE_MS = 300, 200, 300
  signals = {}
  vim.fn.delete(child_file)
  stand_in("sleep 60 3>&- > /dev/null 2>&1 & echo $! > " .. child_file .. "; " .. leaves(plug_done) .. "; exit 0")
  untried()
  t0 = now_ms()
  r = M.run({ wanted = first, alone = true })
  ms = now_ms() - t0
  M.UPDATE_TIMEOUT_MS, M.STOP_GRACE_MS, M.GROUP_GRACE_MS = limit, grace, group_grace
  grandchild = tonumber(vim.trim(read(child_file) or ""))
  eq("an update that ended with a writer of its own that outlives its time: this start is told not to read the plugin folder, and sent no signal",
    { r.unresolved, r.ended, signals }, { "what the update started is still running", "exit 0", {} })
  ok("it was waited for no longer than the update's own time", ms < 15000, ms)
  local kept = holder()
  eq("the lock is held for that writer, and not by this process: another process cannot take it", { M.lock_fd(), (M.look(lazy_root)), kept.said }, { nil, "held", "busy" })
  vim.wait(5000, function() return gone(kept.pid) end, 20)
  if grandchild then real_kill(grandchild, "sigkill") end
  ok("and is let go when that writer is gone", vim.wait(8000, function() return (M.look(lazy_root)) == "free" end, 20), { (M.look(lazy_root)), grandchild })
  said()

  -- A stop that is not seen to work, and then the second Neovim's end after all, told only while
  -- its last output is taken in: it alone has ended, and a worker of its own writes later. Its end
  -- is known by then, so its group is looked at, the worker is found, and this start does not read.
  local late_end = sandbox .. "/written-after-a-late-end"
  vim.fn.delete(late_end)
  signals = {}
  M._kill = function(pid, sig) signals[#signals + 1] = { pid, sig } end -- a signal that does nothing
  local stop_waited = false
  M._wait = function(ms, cond, interval)
    if ms == 5000 and not stop_waited then -- the stop is not seen to work (and is not waited for long)
      stop_waited = true
      return real_wait(100, cond, interval)
    end
    if ms == 200 and stop_waited then real_kill(started, "sigkill") end -- the leader alone ends, while its last output is taken in
    return real_wait(ms, cond, interval)
  end
  M.UPDATE_TIMEOUT_MS, M.STOP_GRACE_MS, M.GROUP_GRACE_MS = 400, 200, 300
  stand_in("(sleep 4; echo late > " .. late_end .. ") 3>&- > /dev/null 2>&1 & sleep 60")
  untried()
  r = M.run({ wanted = first, alone = true })
  M._wait = real_wait
  M._kill = function(pid, sig)
    signals[#signals + 1] = { pid, sig }
    return real_kill(pid, sig)
  end
  M.UPDATE_TIMEOUT_MS, M.STOP_GRACE_MS, M.GROUP_GRACE_MS = limit, grace, group_grace
  eq("a second Neovim whose end is told only as its last output is taken in, a worker of its own still to write: its group is looked at, and this start is told not to read the plugin folder",
    { r.unresolved, read(late_end), M.lock_fd() }, { "what the update started is still running" })
  eq("the lock is held for that worker", (M.look(lazy_root)), "held")
  real_kill(-started, "sigkill")
  ok("and is free when the worker is gone", vim.wait(8000, function() return (M.look(lazy_root)) == "free" end, 20), (M.look(lazy_root)))
  said()

  -- A second Neovim that has ended, its group still there to the system with only ended members
  -- left (nobody collects them): the update is over, and this start goes on.
  do
    local gone_as_it_is, members_as_it_is, look_ms = M._group_gone, M._group_members, M.ENDED_LOOK_MS
    M._group_gone = function() return false end
    M._group_members = function() return { { pid = started or 1, ended = true } } end
    M.UPDATE_TIMEOUT_MS, M.STOP_GRACE_MS, M.GROUP_GRACE_MS, M.ENDED_LOOK_MS = 400, 200, 300, 50
    stand_in(leaves(plug_done) .. "; exit 0")
    ok("this process takes the lock", M.lock(lazy_root))
    result, how, left = M.update({ { name = "plug" } }, config, lazy_root)
    M.unlock()
    M._group_gone, M._group_members, M.ENDED_LOOK_MS = gone_as_it_is, members_as_it_is, look_ms
    M.UPDATE_TIMEOUT_MS, M.STOP_GRACE_MS, M.GROUP_GRACE_MS = limit, grace, group_grace
    eq("an update whose group is still there with only ended members left: it is over, and nothing of it is taken for running",
      { type(result) == "table" and result.complete, how, left }, { true, "exit 0", nil })
    ok("and the lock is free: the keeper sees the group gone", vim.wait(5000, function() return (M.look(lazy_root)) == "free" end, 20), (M.look(lazy_root)))
  end

  -- The second Neovim has ended well, and a worker of its build is a process whose first thread has
  -- ended while another is still to write (the system shows such a process as it shows an ended
  -- one). This start does not read the folder, the lock is held, and it is let go after the write.
  if uv.os_uname().sysname == "Linux" and there(sandbox .. "/main-thread-ends.py") then
    local late, its_pid, look_ms = sandbox .. "/written-by-a-thread-of-the-build", sandbox .. "/build-worker.pid", M.ENDED_LOOK_MS
    vim.fn.delete(late)
    vim.fn.delete(its_pid)
    M.UPDATE_TIMEOUT_MS, M.STOP_GRACE_MS, M.GROUP_GRACE_MS, M.ENDED_LOOK_MS = 400, 200, 600, 50
    stand_in("python3 " .. sandbox .. "/main-thread-ends.py " .. late .. " " .. its_pid .. " 6 3>&- 4>&- > /dev/null 2>&1 & " .. leaves(plug_done) .. "; exit 0")
    untried()
    r = M.run({ wanted = first, alone = true })
    M.UPDATE_TIMEOUT_MS, M.STOP_GRACE_MS, M.GROUP_GRACE_MS, M.ENDED_LOOK_MS = limit, grace, group_grace, look_ms
    local worker = tonumber(vim.trim(read(its_pid) or ""))
    eq("an update that ended well with a worker whose first thread has ended and whose other thread is still to write: this start is told not to read the plugin folder, and the lock is held",
      { r.ended, r.unresolved, read(late), M.lock_fd(), (M.look(lazy_root)) }, { "exit 0", "what the update started is still running", nil, nil, "held" })
    ok("the worker is such a process: the system shows Z for it, and it has more than one thread",
      worker ~= nil and ((M._read_stat(tostring(worker))) or ""):match("^.*%)%s+(%S)") == "Z", { worker, worker and M._read_stat(tostring(worker)) })
    ok("the lock is let go only after that thread has written", vim.wait(20000, function() return (M.look(lazy_root)) == "free" end, 20) and read(late) == "late\n",
      { (M.look(lazy_root)), read(late) })
    said()
  end

  -- A keeper ended from outside while an update runs: nothing may be written with no keeper, so the
  -- update is stopped, by this process's own child's pid.
  do
    local keeper_pid
    local spawn_keeper = M._spawn_keeper
    M._spawn_keeper = function(path, opts, on_exit)
      local handle, pid = spawn_keeper(path, opts, on_exit)
      keeper_pid = pid
      return handle, pid
    end
    local long_wait = true
    M._wait = function(ms, cond, interval)
      if long_wait then
        long_wait = false
        real_wait(1500, function() return false end, 50) -- the keeper holds the lock by now
        real_kill(keeper_pid, "sigkill")
      end
      return real_wait(ms, cond, interval)
    end
    local gone_ms = M.KEEPER_GONE_MS
    M.KEEPER_GONE_MS = 300
    M.UPDATE_TIMEOUT_MS, M.STOP_GRACE_MS = 6000, 500 -- long after the keeper is ended: it is not its time that stops this update
    signals = {}
    stand_in("sleep 60")
    ok("this process takes the lock", M.lock(lazy_root))
    t0 = now_ms()
    result, how, left = M.update({ { name = "plug" } }, config, lazy_root)
    ms = now_ms() - t0
    M._wait, M._spawn_keeper, M.KEEPER_GONE_MS = real_wait, spawn_keeper, gone_ms
    M.UPDATE_TIMEOUT_MS, M.STOP_GRACE_MS = limit, grace
    eq("a keeper ended from outside while the update runs: the update is stopped, by its own pid, and nothing of it is left running",
      { result, how, left, signals }, { nil, "it was stopped: the lock's keeper ended before it did", nil, { { started and -started, "sigkill" } } })
    ok("as soon as the keeper is seen to have ended, and not at the end of the update's own time", ms >= 1500 and ms < 5000, ms)
    M.unlock()
    eq("and the lock is free", (M.look(lazy_root)), "free")
  end
  -- With no pipe for the keeper's word there is no update, and nothing is started.
  do
    local pipe_as_it_is, n_before = M._pipe, spawns
    M._pipe = function() return nil, "no pipe today" end
    ok("this process takes the lock", M.lock(lazy_root))
    local asked, no_pipe, no_pipe_how = pcall(M.update, { { name = "plug" } }, config, lazy_root)
    M.unlock()
    M._pipe = pipe_as_it_is
    eq("with no pipe for the keeper's word there is no update, nothing is started, and nothing is raised",
      { asked, no_pipe, no_pipe_how, spawns - n_before }, { true, nil, "it was not started: no pipe could be made for the keeper's word", 0 })
  end
  M.update_command = real_update_command

  -- The keeper's word, through the REAL second Neovim: it changes nothing until the lock's keeper
  -- has said that it holds the lock. A keeper started late, a keeper that was not handed the lock,
  -- and a starter gone before it started one, each leave an update that never began.
  do
    local note = M.scratch_dir() .. "/left-as-it-was"
    write(note, "as it was\n")
    local lock_was, head_was = read(config .. "/lazy-lock.json"), head()
    local function begun() return { head(), read(config .. "/lazy-lock.json") == lock_was, read(note), M.read_result() } end
    local nothing = { head_was, true, "as it was\n" }
    local spawn_keeper = M._spawn_keeper
    -- the keeper started late: this process was held up between the two starts
    M.UPDATE_TIMEOUT_MS = 800 -- the second Neovim's own time, which is the longest it waits for the word
    M._spawn_keeper = function(path, opts, on_exit)
      real_wait(3000, function() return false end, 50)
      return spawn_keeper(path, opts, on_exit)
    end
    signals = {}
    untried()
    r = M.run({ wanted = first, alone = true })
    M._spawn_keeper = spawn_keeper
    M.UPDATE_TIMEOUT_MS = limit
    eq("a keeper started late: the second Neovim waited for its word no longer than its own time, ended with 7, and had begun nothing",
      { r.ended, r.unknown, r.unresolved, signals, begun() }, { "exit 7", { "plug" }, nil, {}, nothing })
    ok("and that is said of it, with the lock free", type(r.error) == "string" and r.error:find("the lock's keeper did not say that it holds the lock", 1, true) ~= nil
      and (M.look(lazy_root)) == "free", { r.error, (M.look(lazy_root)) })
    said()
    -- a keeper that is started and was not handed the lock (it is told another file): it says nothing and ends
    M._spawn_keeper = function(path, opts, on_exit)
      opts.args[#opts.args - 2] = sandbox .. "/not-the-lock" -- (… "keep", the lock's file, the group, "says")
      return spawn_keeper(path, opts, on_exit)
    end
    signals = {}
    untried()
    t0 = now_ms()
    r = M.run({ wanted = first, alone = true })
    ms = now_ms() - t0
    M._spawn_keeper = spawn_keeper
    eq("a keeper that was not handed the lock: the second Neovim read the end of the pipe, ended with 7, and had begun nothing",
      { r.ended, r.unknown, r.unresolved, signals, begun() }, { "exit 7", { "plug" }, nil, {}, nothing })
    ok("at once, and not after the time it would wait for a word; and the lock is free", ms < M.KEEPER_WORD_MS - 1000 and (M.look(lazy_root)) == "free", { ms, (M.look(lazy_root)) })
    said()
    -- the starter gone, the second Neovim started and no keeper yet: a REAL starter, which ends
    -- where it would start the keeper, once the second Neovim has been running for a while
    local leaver, second_pid, was_running = sandbox .. "/starter-that-leaves.lua", sandbox .. "/second-neovim.pid", sandbox .. "/second-neovim-was-running"
    write(leaver, [[
package.path = arg[1] .. "/lua/?.lua;" .. arg[1] .. "/lua/?/init.lua;" .. package.path
local M = require("config.startup_update")
local uv = vim.uv or vim.loop
local spawn, second = M._spawn, nil
M._spawn = function(path, opts, on_exit)
  local handle, pid = spawn(path, opts, on_exit)
  second = pid
  local f = assert(io.open(arg[5], "w"))
  f:write(tostring(pid))
  f:close()
  return handle, pid
end
M._spawn_keeper = function()
  vim.wait(2000, function() return false end, 50) -- the second Neovim is up, and waits for the word
  if second and uv.kill(second, 0) == 0 then io.open(arg[6], "w"):close() end
  os.exit(0)
end
assert(M.lock(arg[2]), "the starter could not take the lock")
M.update({ { name = "plug", commit = arg[4] } }, arg[3], arg[2])
os.exit(3)
]])
    vim.fn.delete(second_pid)
    vim.fn.delete(was_running)
    local pending_commit = sh({ "git", "-C", work, "rev-parse", "v0.1.9^{commit}" })
    t0 = now_ms()
    local left_alone = vim.system({ vim.v.progpath, "--clean", "--headless", "-l", leaver, root, lazy_root, config, pending_commit, second_pid, was_running }, { text = true }):wait(60000)
    local orphan = tonumber(vim.trim(read(second_pid) or ""))
    ok("a starter that ends before it has started a keeper, its second Neovim running by then", left_alone.code == 0 and type(orphan) == "number" and there(was_running),
      { left_alone.code, left_alone.stderr, orphan, there(was_running) })
    ok("that second Neovim ends by itself, at the pipe's end and not after the time it would wait for a word",
      orphan ~= nil and vim.wait(5000, function() return gone(orphan) end, 20) and now_ms() - t0 < M.KEEPER_WORD_MS, { orphan, now_ms() - t0 })
    eq("and it had begun nothing, and the lock is free", { begun(), (M.look(lazy_root)) }, { nothing, "free" })
  end

  -- the REAL second Neovim stops what it started, itself: a build step that leaves a process running
  write(work .. "/build.lua", ([[
os.execute("sleep 120 > /dev/null 2>&1 & echo $! > " .. %q)
]]):format(child_file))
  vim.fn.delete(child_file)
  local c0110 = release("v0.1.10")
  signals = {}
  untried()
  r = M.run({ wanted = first, alone = true })
  grandchild = tonumber(vim.trim(read(child_file) or ""))
  eq("a real update whose build step left a process running: the plugin is updated",
    { r.updated, r.unknown, r.error, head() }, { { "plug v0.1.8 → v0.1.10" }, {}, nil, c0110 })
  ok("that process is stopped, by the second Neovim itself as its last act, and this process sent no signal",
    type(grandchild) == "number" and vim.wait(3000, function() return gone(grandchild) end, 20) and #signals == 0, { grandchild, signals, r.ended })
  said()

  -- the REAL second Neovim keeps the lock to itself: a build step that puts a process outside its
  -- group (a daemon). That process is not stopped, and it was not handed the lock's open file, so
  -- the lock is free when the update has ended and no later start waits for a daemon.
  write(work .. "/build.lua", ([[
local _, pid = vim.uv.spawn("sleep", { args = { "120" }, detached = true }, function() end)
local f = assert(io.open(%q, "w"))
f:write(tostring(pid))
f:close()
]]):format(child_file))
  vim.fn.delete(child_file)
  local c0111 = release("v0.1.11")
  signals = {}
  untried()
  r = M.run({ wanted = first, alone = true })
  grandchild = tonumber(vim.trim(read(child_file) or ""))
  eq("a real update whose build step put a process outside its group: the plugin is updated",
    { r.updated, r.unknown, r.error, head() }, { { "plug v0.1.10 → v0.1.11" }, {}, nil, c0111 })
  ok("that process goes on: it is not this update's to stop, and no signal was sent",
    type(grandchild) == "number" and not gone(grandchild) and #signals == 0, { grandchild, signals, r.ended })
  ok("and it does not hold the lock: the second Neovim kept the open file to itself", not locked(lazy_root))
  if grandchild then
    real_kill(grandchild, "sigkill")
    vim.wait(3000, function() return gone(grandchild) end, 20)
  end
  ok("the lock is free with that process gone too", not locked(lazy_root))
  said()

  -- the REAL second Neovim gives itself its time: a build step that never ends
  write(work .. "/build.lua", [[
vim.wait(120000, function() return false end, 50)
]])
  local c0112 = release("v0.1.12")
  signals = {}
  M.UPDATE_TIMEOUT_MS, M.STOP_GRACE_MS = 6000, 60000 -- its own time, long before its starter would stop it
  untried()
  t0 = now_ms()
  r = M.run({ wanted = first, alone = true })
  ms = now_ms() - t0
  M.UPDATE_TIMEOUT_MS, M.STOP_GRACE_MS = limit, grace
  eq("a real update whose build step never ends stops itself at its own time: nothing is known of the plugin",
    { r.updated, r.unknown, r.ended, r.unresolved, locked(lazy_root) }, { {}, { "plug" }, "signal 9", nil, false })
  ok("long before its starter would have stopped it, and its starter sent no signal", ms < 45000 and #signals == 0, { ms, signals })
  ok("its checkout is at the release all the same: that is no proof of an update", head() == c0112, { head(), c0112 })
  said()

  -- This start's own wait for its update, interrupted (Ctrl-C), is not its time run out.
  ---The starter's wait for the update is interrupted once `ready` says so; its later waits are real.
  local function interrupt_when(ready)
    local long_wait = true
    M._wait = function(ms, cond, interval)
      if not long_wait then return real_wait(ms, cond, interval) end
      long_wait = false
      real_wait(20000, ready, 20)
      return false, -2
    end
  end
  -- a stand-in that ends when it is asked to
  release("v0.1.13")
  vim.fn.delete(child_file)
  stand_in("trap 'kill $c; exit 0' USR1; sleep 60 3>&- & c=$!; echo $c > " .. child_file .. "; wait")
  interrupt_when(function() return read(child_file) ~= nil end)
  signals = {}
  untried()
  local ri = M.run({ wanted = first, alone = true })
  M._wait = real_wait
  eq("this start's own update, interrupted: the second Neovim is asked to stop, itself alone, and no other signal is sent",
    signals, { { started, "sigusr1" } })
  eq("it is said as interrupted, not as out of time: the plugin is not updated, failed, kept back or unknown, and nothing is an error",
    { ri.ended, ri.interrupted, ri.updated, ri.failed, ri.kept, ri.unknown, ri.error, ri.unresolved }, { M.INTERRUPTED, { "plug" }, {}, {}, {}, {} })
  eq("its release is not kept as tried: the next start asks for it again", M.read_state().tried.plug, nil)
  local got = said()
  ok("and that is said, once, as a warning: its files were not changed, so it is tried again at the next start",
    #got == 1 and got[1][2] == vim.log.levels.WARN and got[1][1]:find("Tried again at the next start: plug.", 1, true) ~= nil
      and got[1][1]:find(":Lazy build", 1, true) == nil and vim.deep_equal(ri.unbuilt, {}), { got, ri.unbuilt })
  grandchild = tonumber(vim.trim(read(child_file) or ""))
  if grandchild then
    real_kill(grandchild, "sigkill")
    vim.wait(3000, function() return gone(grandchild) end, 20)
  end
  -- one that does not end when asked is stopped as one out of time is, and is interrupted all the same
  local asked_ms = M.STOP_ASKED_MS
  M.STOP_ASKED_MS = 300
  vim.fn.delete(child_file)
  stand_in("trap '' USR1; echo ready > " .. child_file .. "; sleep 60")
  interrupt_when(function() return read(child_file) ~= nil end)
  signals = {}
  ri = M.run({ wanted = first, alone = true })
  M._wait, M.STOP_ASKED_MS = real_wait, asked_ms
  eq("one that does not end when asked is then stopped with its group, by its own pid", signals, { { started, "sigusr1" }, { started and -started, "sigkill" } })
  eq("and is said as interrupted, with the lock free",
    { ri.ended, ri.interrupted, M.read_state().tried.plug, ri.unresolved, locked(lazy_root) }, { M.INTERRUPTED, { "plug" }, nil, nil, false })
  said()
  M.update_command = real_update_command
  -- the REAL second Neovim, asked to stop: the program lazy.nvim started for a build step is told
  -- to end first (lazy.nvim's own way), and then everything is stopped, by that Neovim itself
  local told, began = sandbox .. "/build-was-told-to-end", sandbox .. "/build-began"
  write(work .. "/build.lua", ([[
local proc = require("lazy.manage.process").spawn("sh", { args = { "-c", "trap 'echo told > %s; exit 1' TERM; echo began > %s; sleep 60 & wait" } })
proc:wait()
error("the build step was told to end")
]]):format(told, began))
  release("v0.1.14")
  interrupt_when(function() return read(began) ~= nil end)
  signals = {}
  untried()
  t0 = now_ms()
  ri = M.run({ wanted = first, alone = true })
  ms = now_ms() - t0
  M._wait = real_wait
  eq("a real update, interrupted: the second Neovim is asked to stop, and this process sends no other signal", signals, { { started, "sigusr1" } })
  eq("the program lazy.nvim had started was told to end, before everything was stopped", read(told), "told\n")
  eq("it is said as interrupted, its release is not kept as tried, and the lock is free",
    { ri.ended, ri.interrupted, M.read_state().tried.plug, ri.unresolved, locked(lazy_root) }, { M.INTERRUPTED, { "plug" }, nil, nil, false })
  ok("within the time the second Neovim is given to stop", ms < 30000, ms)
  got = said()
  ok("its files are the new release's already and its build step was cut short: it is named as one to build by hand, and not as tried again",
    vim.deep_equal(ri.unbuilt, { "plug" }) and #got == 1 and got[1][1]:find("run :Lazy build plug", 1, true) ~= nil
      and got[1][1]:find("Tried again", 1, true) == nil, { ri.unbuilt, got })
  local following = M.run({ wanted = first, alone = true })
  eq("and the following start finds nothing to do for it, as the notice said", { following.checked, following.pending }, { true, {} })
  -- … and a build step that no telling ends (it waits inside that Neovim): the second Neovim
  -- stops everything itself a moment after it was asked, and its starter has nothing more to do
  local began2 = sandbox .. "/build-began-2"
  write(work .. "/build.lua", ([[
local f = assert(io.open(%q, "w"))
f:write("began\n")
f:close()
vim.wait(120000, function() return false end, 50)
]]):format(began2))
  release("v0.1.15")
  interrupt_when(function() return read(began2) ~= nil end)
  signals = {}
  untried()
  t0 = now_ms()
  ri = M.run({ wanted = first, alone = true })
  ms = now_ms() - t0
  M._wait = real_wait
  eq("a real update whose build step nothing ends, interrupted: asked once, it stops itself and what it started, and no other signal is sent",
    { signals, ri.ended, ri.interrupted, ri.unresolved, locked(lazy_root) }, { { { started, "sigusr1" } }, M.INTERRUPTED, { "plug" }, nil, false })
  said()
  -- The REAL second Neovim, ended alone in the middle of a build (something else killed it): its
  -- build step's own program writes three seconds later. This start waits for it, holding the lock,
  -- and sends nothing; a reader is let in only after that write.
  local began3, late3 = sandbox .. "/build-began-3", sandbox .. "/written-by-an-orphaned-build"
  write(work .. "/build.lua", ([[
os.execute("(sleep 3; echo late > %s) > /dev/null 2>&1 &")
local f = assert(io.open(%q, "w"))
f:write("began\n")
f:close()
vim.wait(120000, function() return false end, 50)
]]):format(late3, began3))
  release("v0.1.16")
  do
    local long_wait = true
    M._wait = function(ms, cond, interval)
      if long_wait then
        long_wait = false
        real_wait(20000, function() return read(began3) ~= nil end, 20)
        real_kill(started, "sigkill") -- the leader alone, as another program would
      end
      return real_wait(ms, cond, interval)
    end
  end
  signals = {}
  untried()
  t0 = now_ms()
  ri = M.run({ wanted = first, alone = true })
  ms = now_ms() - t0
  M._wait = real_wait
  eq("a REAL second Neovim ended alone mid-build: the build's own program has written before this start goes on, and a look then says free",
    { read(late3), (M.look(lazy_root)), ri.unresolved, ri.unknown, signals }, { "late\n", "free", nil, { "plug" }, {} })
  ok("it was waited for, and no longer than it ran", ms >= 2500 and ms < 60000, ms)
  said()
  write(work .. "/build.lua", "-- nothing to build\n")

  -- A build step that is a PROGRAM (a shell command, as `make build` is). lazy.nvim says nothing
  -- of a program that ends badly in a Neovim with no screen; here it is that step's error.
  local function config_with_build(name, build)
    local dir = sandbox .. "/" .. name
    write(dir .. "/lua/plugins/plug.lua", ("return { { %q, url = %q, version = %q, build = %q } }\n"):format("fake/plug", bare, "^0.1.0", build))
    write(dir .. "/lazy-lock.json", '{\n  "plug": { "branch": "main", "commit": "' .. head() .. '" }\n}\n')
    return dir
  end
  local c0117 = release("v0.1.17")
  untried()
  ri = M.run({ wanted = first, alone = true, config_dir = config_with_build("cfg-build-fails", "exit 3") })
  eq("a real update whose build step is a program that fails and says nothing: the plugin is reported as failed at its build, and not as updated",
    { ri.updated, ri.failed, ri.unknown, ri.to_build, head() }, { {}, { "plug (build)" }, {}, { "plug" }, c0117 })
  got = said()
  ok("it is said as an error that names what to run, since nothing tries it again",
    #got == 1 and got[1][2] == vim.log.levels.ERROR and got[1][1]:find("not tried again", 1, true) ~= nil and got[1][1]:find(":Lazy build plug", 1, true) ~= nil, got)
  eq("and the following start finds nothing to do for it", M.run({ wanted = first, alone = true }).pending, {})
  -- … and one interrupted in such a step
  local began_sh = sandbox .. "/shell-build-began"
  release("v0.1.18")
  interrupt_when(function() return read(began_sh) ~= nil end)
  signals = {}
  untried()
  ri = M.run({ wanted = first, alone = true, config_dir = config_with_build("cfg-build-waits", "echo began > " .. began_sh .. "; sleep 60") })
  M._wait = real_wait
  eq("a real update interrupted in a build step that is a program: asked once, it is interrupted, not updated, and one to build by hand",
    { signals, ri.ended, ri.interrupted, ri.unbuilt, ri.updated }, { { { started, "sigusr1" } }, M.INTERRUPTED, { "plug" }, { "plug" }, {} })
  said()

  -- The release chosen is the one installed. The second Neovim is given its commit, not the pin:
  -- with the pin it chooses again after its own fetch, and where no tag matches by then it takes
  -- the branch's tip, which is no release.
  local cfg_solo = sandbox .. "/cfg-solo"
  write(cfg_solo .. "/lua/plugins/plug.lua", ('return { { "fake/plug", url = %q, version = "^0.3.0" } }\n'):format(bare))
  write(cfg_solo .. "/lazy-lock.json", '{\n  "plug": { "branch": "main", "commit": "' .. head() .. '" }\n}\n')
  local step_in_force = sandbox .. "/origin-step-in-force"
  write(work .. "/build.lua", ('local f = assert(io.open(%q, "w"))\nf:write(debug.getinfo(require("lazy.manage.task.git").origin.run, "S").source)\nf:close()\n'):format(step_in_force))
  local c030 = release("v0.3.0") -- the one release inside that pin
  local tip = commit("not released") -- and the branch goes on past it
  sh({ "git", "-C", work, "push", "-q", "origin", "main" })
  sh({ "git", "-C", bare, "tag", "-d", "v0.3.0" }) -- the tag is taken away before the second Neovim fetches
  sh({ "git", "-C", work, "tag", "-d", "v0.3.0" })
  ok("this process takes the lock", M.lock(lazy_root))
  local chosen = M.update({ { name = "plug", commit = c030 } }, cfg_solo, lazy_root)
  M.unlock()
  local at = type(chosen) == "table" and type(chosen.plugins) == "table" and chosen.plugins.plug or {}
  eq("the release chosen, its tag taken away before the fetch: its commit is what is checked out, and not the branch's tip",
    { head(), head() ~= tip, at.state, at.head, (real_lock(cfg_solo).plug or {}).commit }, { c030, true, "done", c030, c030 })
  ok("in that Neovim lazy.nvim's origin step is this module's, which deletes nothing (the build step read which it is)",
    (read(step_in_force) or ""):find("lua/config/startup_update.lua", 1, true) ~= nil, read(step_in_force))
  -- a commit that is not there at all: nothing is checked out in its place, and the lock file's
  -- line, which says another commit here, is not given the one the checkout is at
  write(cfg_solo .. "/lazy-lock.json", '{\n  "plug": { "branch": "main", "commit": "' .. c012 .. '" }\n}\n')
  ok("this process takes the lock", M.lock(lazy_root))
  chosen = M.update({ { name = "plug", commit = ("0"):rep(40) } }, cfg_solo, lazy_root)
  M.unlock()
  eq("a commit that the remote does not have: the checkout stays where it was, and the lock file's line as it was",
    { head(), (real_lock(cfg_solo).plug or {}).commit }, { c030, c012 })
  M._kill = real_kill
end

-- ── [11] the real lock file ───────────────────────────────────────────────
print("\n[11] the real lock file gets one plugin's commit, and nothing else of it changes")
do
  local lf = sandbox .. "/a-lazy-lock.json"
  local as_lazy = '{\n  "LazyVim": { "branch": "main", "commit": "aaa111" },\n  "plug": { "branch": "main", "commit": "0ddba11" },\n  "zeta.nvim": { "branch": "dev", "commit": "ccc333" }\n}\n'
  write(lf, as_lazy)
  eq("a plugin's commit is changed", M.merge_lock(lf, { plug = "feedbee", absent = "abc123" }), "written")
  eq("every other byte as it was, and no plugin added", read(lf), (as_lazy:gsub("0ddba11", "feedbee")))
  local once = read(lf)
  eq("nothing to change: nothing is written, and that is said as unchanged", { M.merge_lock(lf, { plug = "feedbee" }), read(lf) }, { "unchanged", once })
  -- what this does not know is kept, on the entry it changes and on the others
  local odd = '{\n  "LazyVim": { "branch": "main", "commit": "aaa111", "pinned": true },\n  "plug": { "commit": "0ddba11", "branch": "main", "note": "kept" },\n  "tail": {"commit":"ddd444"}\n}\n'
  write(lf, odd)
  eq("fields and spellings it does not know are kept, byte for byte", { M.merge_lock(lf, { plug = "feedbee", tail = "ddd444" }), read(lf) },
    { "written", (odd:gsub("0ddba11", "feedbee")) })
  -- a lock file that is a link (a dotfiles manager's) is written where it leads, as lazy.nvim writes it
  local target, link = sandbox .. "/dotfiles/lazy-lock.json", sandbox .. "/linked-lazy-lock.json"
  write(target, as_lazy)
  uv.fs_symlink(target, link)
  eq("a lock file that is a link: the file it leads to gets the commit, and the link stays a link",
    { M.merge_lock(link, { plug = "feedbee" }), (uv.fs_lstat(link) or {}).type, read(target), there(link .. ".autovim-new") },
    { "written", "link", (as_lazy:gsub("0ddba11", "feedbee")), false })
  -- a file it does not know how to change is left as it is, and that is said
  for name, c in pairs({
    ["a plugin's entry with no commit"] = { '{\n  "plug": { "branch": "main" },\n  "zeta": { "branch": "dev", "commit": "ccc333" }\n}\n', { plug = "feedbee" } },
    ["a commit that is no commit"] = { '{\n  "plug": { "branch": "main", "commit": "not hex" }\n}\n', { plug = "feedbee" } },
    ["an entry spread over lines"] = { '{\n  "plug": {\n    "branch": "main",\n    "commit": "0ddba11"\n  }\n}\n', { plug = "feedbee" } },
    ["two entries on one line"] = { '{ "plug": { "branch": "main", "commit": "0ddba11" }, "zeta": { "branch": "dev", "commit": "ccc333" } }\n', { plug = "feedbee" } },
    ["no JSON"] = { "not json", { plug = "feedbee" } },
    ["a commit to write that is no commit"] = { as_lazy, { plug = "main; rm -rf" } },
  }) do
    write(lf, c[1])
    local okm, answer = pcall(M.merge_lock, lf, c[2])
    ok(name .. ": declined, and the file left byte for byte", okm and vim.startswith(tostring(answer), "declined: ") and read(lf) == c[1], { answer, read(lf) })
  end
  eq("a lock file that is not there is not made, and that is said",
    { M.merge_lock(sandbox .. "/no-lock.json", { plug = "feedbee" }), there(sandbox .. "/no-lock.json") }, { "declined: there is no lock file", false })
  -- a write that does not end well never reaches the real file
  write(lf, as_lazy)
  for name, broken in pairs({
    ["a close that fails"] = function(f) return { write = function(_, s) return f:write(s) end, flush = function() return f:flush() end,
      close = function() f:close() return nil, "No space left on device" end } end,
    ["a write that fails"] = function(f) return { write = function() return nil, "No space left on device" end, flush = function() return f:flush() end,
      close = function() return f:close() end } end,
    ["a write cut short"] = function(f) return { write = function(_, s) return f:write(s:sub(1, #s - 9)) end, flush = function() return f:flush() end,
      close = function() return f:close() end } end,
  }) do
    M._open = function(path, mode)
      local f = real_open(path, mode)
      return f and broken(f)
    end
    local okm, answer = pcall(M.merge_lock, lf, { plug = "feedbee" })
    M._open = real_open
    ok(name .. ": said as an error, the real file byte for byte as it was, and nothing left beside it",
      okm and vim.startswith(tostring(answer), "error: ") and read(lf) == as_lazy and not there(lf .. ".autovim-new"), { answer, read(lf) })
  end
  M._open = function() return nil end
  eq("a file beside it that cannot be opened: an error, the real file as it was", { vim.startswith(M.merge_lock(lf, { plug = "feedbee" }), "error: "), read(lf) }, { true, as_lazy })
  M._open = real_open
end

print("\n[12] at the suite's end")
ok("no project's own spec file was read by any second Neovim of this suite", not there(local_mark))
eq("and no process of this suite holds the lock", { M.lock_fd(), locked(lazy_root) }, { nil, false })

print(("\n%d passed, %d failed"):format(count.pass, count.fail))
os.exit(count.fail == 0 and 0 or 1)
