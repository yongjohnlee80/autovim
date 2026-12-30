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
--      fetch, its checkout and the plugin's build step. It is given the
--      commit chosen, not the pin, so what is installed is that release or
--      nothing. Then this Neovim goes on to load the plugins it finds.
--   5. Each plugin is judged by itself: updated when the second Neovim says
--      its steps are done and its checkout is at the release; failed when a
--      step ended in an error (a build step, say), said as an error; kept
--      back when its steps are done and it is somewhere else; unknown when
--      there is no word on its steps. What the second Neovim printed is kept
--      (log_file).
--
-- That second Neovim is a small program of its own (child_main, started with
-- `--clean -l`): it reads no init.lua, no custom layer, no project's own
-- `.lazy.lua`, and no spec but the pinned plugins it was told to update, each
-- cut down to where it comes from, its pin and its build step. So nothing of
-- the user's runs there, no plugin is loaded (auto-agents' setup would claim
-- the project's crew scope seconds before this Neovim does), no plugin that
-- is merely missing is installed, and lazy.nvim's own files (its lock file,
-- its state) are written in a scratch folder. The real lock file gets the
-- new commit of each plugin, on that plugin's own line and nowhere else.
--
-- A plugin folder that is being written is not read:
--
--   * The lock is the operating system's (flock), on a file beside the
--     plugin folder, so every Neovim that shares the folder shares the lock.
--     It is held by an open file, and given back by the system when the last
--     process that has that file open ends. Nothing is written down that
--     could go stale: no pid, no process group, no time.
--   * The Neovim that updates takes the lock and hands the open file to the
--     second Neovim it starts, which begins only if it holds it (child_main).
--     From then on the writer holds the lock for as long as it lives, also
--     when its starter has died. It keeps the open file to itself: nothing
--     it starts (git, a build step, what a build step leaves running) holds
--     the lock.
--   * With the lock held, the process list is read a second time. A Neovim
--     that started before the lock was taken is running by then, and the
--     update is given up; one that starts after it waits.
--   * EVERY Neovim that starts, whatever it was opened on, waits for the
--     lock before lazy.nvim loads anything (wait_unlocked), and reads the
--     plugin folder only when a look at the lock says "free" (look: the one
--     decision for every reader). A wait that is interrupted, or runs out
--     with the lock still held, has shown nothing, and so has a look that
--     cannot tell (the lock's file cannot be opened, flock fails with an
--     error that names no holder): that Neovim starts WITHOUT plugins and
--     says so (config/lazy.lua), rather than read a folder that may be
--     changing.
--   * What a second Neovim started holds no lock of its own. One that ends
--     as it means to has stopped all of it. For every other end there is the
--     lock's keeper (keeper_main): a third, small process, started with each
--     update and handed the lock too, that lets go when the second Neovim's
--     process group is gone and not before, whatever becomes of the two
--     Neovims. The second Neovim changes nothing until the keeper has told
--     it, through a pipe, that it holds the lock (heard_the_keeper): a
--     keeper that was never started, or was not handed the lock, means an
--     update that never began. The Neovim that started the update waits for
--     that group as well, and past the update's own time starts without
--     plugins itself.
--   * A second Neovim that does not end in its time stops itself and what it
--     started; if it does not, the Neovim that started it stops it, by its
--     own child's pid. The one other time it does so is when its own wait
--     for the update is interrupted (Ctrl-C): the second Neovim is asked to
--     stop, and stopped if it does not. No signal is sent on a number read
--     from a file.
--   * A checkout that comes from another address than the stock one (a
--     fork) is never updated: lazy.nvim's update would delete it and clone
--     the stock plugin in its place.
--
-- How an update went is one record, written by the second Neovim
-- (read_result): each plugin's steps done or failed, where its checkout is,
-- what became of the real lock file. It carries the token its update was
-- started with, so a record another update left is never read for this one.
-- A plugin is called updated only on that record, when the record itself
-- says its checkout is at the commit asked for; a checkout at the release
-- with no record is "unknown".
--
-- What it costs: one round trip to each plugin's remote at that one start,
-- about a second in all over SSH. At any other start, one look for the lock.
--
-- To turn it off: AUTOVIM_NO_STARTUP_UPDATE=1 in the environment (a start
-- still waits for another Neovim's update to end). A Neovim without LuaJIT's
-- ffi cannot take the lock, and makes no update. Nor is one made where the
-- file system gives no locks: no start waits there, since no update can be
-- running under a lock nobody can take. (The lock's file is marked once a
-- lock on it has been seen to work; without the mark, "no locks" is the file
-- system's own answer and not a passing shortage.)
--
-- "AutoVim's own plugins" are the ones a stock spec file (lua/plugins/) pins
-- with a caret. One is left alone when its spec names a local folder (`dir`,
-- `dev`), a commit or a tag, is disabled, or has a build step that would
-- load the plugin (a `:command` or a function); and when any file under
-- lua/custom/plugins/ mentions it, whatever that file says of it and however
-- it writes it: a custom spec is the user's own word on a plugin, and it is
-- not run here to find out. A custom file that cannot be read takes out all
-- of them.

local M = {}

M.CHECK_TIMEOUT_MS = 2500 -- the programs of one look: the process list, git on the checkouts and on the remotes
M.UPDATE_TIMEOUT_MS = 180000 -- how long the second Neovim gives itself
M.STOP_GRACE_MS = 10000 -- how much longer the Neovim that started it waits before it stops it
M.STOP_ASKED_MS = 4000 -- how long an interrupted starter gives the second Neovim it asked to stop
M.STOP_KINDLY_MS = 1500 -- how long a second Neovim asked to stop gives what it started to end by itself
M.GROUP_GRACE_MS = 5000 -- how long, at the least, the group of a second Neovim that has ended is given to be gone
M.KEEPER_POLL_MS = 50 -- how often the lock's keeper asks whether the update's process group is gone
M.KEEPER_GRACE_MS = 3000 -- how long an update's starter waits for the keeper to let go, the group gone
M.KEEPER_WORD_MS = 10000 -- how long a second Neovim waits for the keeper's word before it ends with nothing done
M.KEEPER_GONE_MS = 1000 -- how long a second Neovim whose keeper has ended is given to end by itself before it is stopped
M.ENDED_LOOK_MS = 1000 -- how often, at the most, a group that is still there is read member by member (group_over)
M.READER_WAIT_MS = 210000 -- how long a start waits for another Neovim's update before it starts without plugins
M.VERIFY_TIMEOUT_MS = 5000 -- reading the checkouts again after an update
M.LOCK_FD = 3 -- where the second Neovim finds the lock it is handed
M.WORD_FD = 4 -- where the keeper says that it holds the lock, and where the second Neovim hears it
M.INTERRUPTED = "it was interrupted (Ctrl-C) and stopped" -- how an update ended that its own start interrupted

local uv = vim.uv or vim.loop

-- Seams: the tests give these their own.
M._system = function(cmd, opts, on_exit) return vim.system(cmd, opts, on_exit) end
M._notify = function(msg, level) vim.notify(msg, level, { title = "AutoVim" }) end
M._wait = function(ms, cond, interval) return vim.wait(ms, cond, interval) end
M._spawn = function(path, opts, on_exit) return uv.spawn(path, opts, on_exit) end
M._kill = function(pid, sig) return uv.kill(pid, sig) end
M._open = function(path, mode) return io.open(path, mode) end
---Whether the process group pgid is known to have no member left. Signal 0
---delivers nothing: it asks whether a signal could be sent. Only "there is
---no such group" says gone. "Not permitted" says there is one (a member
---that changed its user, say), and any other answer says nothing, so both
---count as still there. A group's id is given to no other process while
---the group has a member, so "there is one" is true of this very group for
---as long as it lives; once it is gone the id may come to name another,
---and the answer then errs on the side of waiting.
M._group_gone = function(pgid)
  local ok, _, name = uv.kill(-pgid, 0)
  return ok ~= 0 and name == "ESRCH"
end
---One process's line of state, `/proc/<pid>/stat`: its text; or nil and
---"gone" when there is no such process any more; or nil and another word
---when it could not be read. A seam.
---@param pid string
---@return string? text, string? why
M._read_stat = function(pid)
  local fd, _, name = uv.fs_open("/proc/" .. pid .. "/stat", "r", 0)
  if not fd then return nil, (name == "ENOENT" or name == "ESRCH") and "gone" or (name or "unreadable") end
  local text, _, rname = uv.fs_read(fd, 4096, 0)
  uv.fs_close(fd)
  if not text then return nil, (rname == "ESRCH" or rname == "ENOENT") and "gone" or (rname or "unreadable") end
  return text
end
---Whether /proc lists every process to this one, read from the text of
---/proc/self/mountinfo: false when /proc is mounted to hide the processes
---of other users (hidepid, at any value but 0 or off), true when it is
---mounted without that, nil when the text has no line for /proc.
---@param mountinfo string
---@return boolean?
function M.proc_shows_all(mountinfo)
  local found
  for line in mountinfo:gmatch("[^\n]+") do
    -- "id parent major:minor root point options ... - type source options"
    local point, options, kind, more = line:match("^%S+%s+%S+%s+%S+%s+%S+%s+(%S+)%s+(%S+).-%s%-%s(%S+)%s+%S+%s+(%S+)")
    if point == "/proc" and kind == "proc" then
      found = true
      for _, o in ipairs({ options, more }) do
        local hide = ("," .. o .. ","):match(",hidepid=([^,]*),")
        if hide and hide ~= "0" and hide ~= "off" then return false end
      end
    end
  end
  return found
end
---Whether /proc lists every process to this one (proc_shows_all, of the
---mounts as they are now); nil when that cannot be read. A seam.
---@return boolean?
M._proc_shows_all = function()
  local f = io.open("/proc/self/mountinfo", "r")
  if not f then return nil end
  local text = f:read("*a") or ""
  f:close()
  return M.proc_shows_all(text)
end
---The members of process group pgid that the system lists, each with
---whether it has ended: a process that has ended and that nobody has
---collected yet, with no thread left (it runs nothing, and is listed until
---its parent collects it). A process whose first thread has ended while
---another runs shows the same letter and has NOT ended: its thread count
---says so. Nil where the group cannot be read whole: not on Linux (it is
---read from /proc); where /proc hides the processes of other users, or it
---cannot be told whether it does (a member that runs as another user would
---not be listed at all); and when any process there could not be read or
---its line not understood, since that one may be a living member. Only "no
---such process" is passed over.
---@param pgid integer
---@return { pid: integer, ended: boolean }[]?
M._group_members = function(pgid)
  if uv.os_uname().sysname ~= "Linux" then return nil end
  if M._proc_shows_all() ~= true then return nil end
  local dir = uv.fs_scandir("/proc")
  if not dir then return nil end
  local members = {}
  while true do
    local name = uv.fs_scandir_next(dir)
    if not name then break end
    if name:match("^%d+$") then
      local text, why = M._read_stat(name)
      if not text then
        if why ~= "gone" then return nil end
      else
        -- "pid (name) state parent group ... threads ...": a name may hold anything, a ")" too, so
        -- the fields are counted after the last one. The 1st is the state, the 3rd the group, the
        -- 18th the number of threads.
        local f = {}
        for field in (text:match("^.*%)%s+(.*)$") or ""):gmatch("%S+") do
          f[#f + 1] = field
        end
        local state, group, threads = f[1], tonumber(f[3]), tonumber(f[18])
        if not (state and group and threads) then return nil end
        if group == pgid then
          members[#members + 1] = { pid = tonumber(name), ended = (state == "Z" or state == "X") and threads == 1 }
        end
      end
    end
  end
  return members
end
---Start the lock's keeper (update): a seam of its own, apart from _spawn.
M._spawn_keeper = function(path, opts, on_exit) return uv.spawn(path, opts, on_exit) end
---A pipe, as two descriptors (`read`, `write`): the keeper's word goes through it.
M._pipe = function() return uv.pipe() end
---What the system says of an open file (its size, which file it is); nil when it cannot be asked.
M._fstat = function(fd) return uv.fs_fstat(fd) end

local function now_ms() return uv.hrtime() / 1e6 end

local looked = {} ---@type table<integer, { at: number, ended: string? }>  each group's last reading

---Whether nothing of process group pgid can run any more: the group is
---gone (_group_gone), or every member the system still lists has ended and
---only waits to be collected. The second is for where nobody collects: in
---a container whose first process is no init, a second Neovim whose
---starter has died stays listed for ever once it has ended, its group
---with it, and a keeper that waited for the group to be gone would hold
---the lock until the container is started again.
---
---The lock is let go on this, so it is believed only on evidence that
---leaves no room: a reading in which every member has ended and has no
---thread left (_group_members), and the reading before it, a look's time
---earlier (ENDED_LOOK_MS), naming the very same members. One reading can
---miss a process born while it was made, and a worker can start another
---and end; a group that still changes is not over. A group with no member
---listed though the system says it is there, a member that has not ended,
---and a reading that is not whole each show nothing, and the group counts
---as still there. A group is read at most once in ENDED_LOOK_MS: a
---reading is every process of the system.
---@param pgid integer
---@return boolean
function M.group_over(pgid)
  if M._group_gone(pgid) then return true end
  local now = now_ms()
  local last = looked[pgid]
  if last and now - last.at < M.ENDED_LOOK_MS then return false end
  local members = M._group_members(pgid)
  local ended ---@type string?  the members of a group all of which have ended, as one word
  if members and #members > 0 then
    local pids = {}
    for _, m in ipairs(members) do
      if not m.ended then
        pids = nil
        break
      end
      pids[#pids + 1] = m.pid
    end
    if pids then
      table.sort(pids)
      ended = table.concat(pids, ",")
    end
  end
  looked[pgid] = { at = now, ended = ended }
  return ended ~= nil and last ~= nil and last.ended == ended
end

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
  if not M.can_lock() then return false, "this Neovim has no file lock" end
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

---The command that lists this user's processes of this program's name. On
---macOS pgrep leaves out its own ancestors, and the Neovim that asks is one:
---`-a` puts them back. On Linux pgrep leaves out only itself, and `-a` means
---something else there (print the command line too).
---@param name string
---@param uid integer
---@param sysname string  as uname says it
---@return string[]
function M.pgrep_command(name, uid, sysname)
  local cmd = { "pgrep", "-x", "-u", tostring(uid), name }
  if sysname == "Darwin" then table.insert(cmd, 2, "-a") end
  return cmd
end

---Whether no other Neovim of this user is running, asked within timeout_ms.
---Unknown (no pgrep, an error, no answer in time) counts as not alone: the
---safe answer is to touch nothing.
---@param timeout_ms? integer
---@return boolean
function M.alone(timeout_ms)
  if vim.fn.executable("pgrep") ~= 1 then return false end
  local name = vim.fn.fnamemodify(vim.v.progpath, ":t")
  local okp, platform = pcall(require, "utils.platform")
  local sysname = okp and platform.sysname() or uv.os_uname().sysname
  local ok, res = pcall(function()
    return M._system(M.pgrep_command(name, uv.getuid(), sysname), { text = true })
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

-- The lock is the operating system's own (flock) on a file beside the plugin
-- folder. It belongs to an open file, not to a name or a number written
-- down: the system gives it back when the last process that has that file
-- open ends, however it ends. So there is nothing to judge stale, no pid or
-- process group to remember, and no signal to send on an old record.
--
-- The Neovim that updates takes it, and hands the open file itself to the
-- second Neovim it starts (as that one's descriptor LOCK_FD): from its first
-- instruction the writer holds the very lock its starter holds, and keeps it
-- if its starter dies. The lock is free when both are gone.
local ffi_ok, ffi = pcall(require, "ffi")
if ffi_ok then
  pcall(ffi.cdef, [[
    int flock(int fd, int operation);
    int fcntl(int fd, int cmd, ...);
    int getpgrp(void);
  ]])
end
local LOCK_SH, LOCK_EX, LOCK_NB = 1, 2, 4 -- the same on Linux and on macOS
local F_SETFD, FD_CLOEXEC = 2, 1 -- the same on Linux and on macOS
-- The one error of flock that says another process holds the lock ("would
-- block"): 11 on Linux, 35 on macOS and the BSDs. Any other error says
-- nothing about a holder.
local bsd = ffi_ok and (ffi.os == "OSX" or ffi.os == "BSD")
local EWOULDBLOCK = bsd and 35 or 11
local EINTR = 4
-- The errors with which the system says this file cannot be locked at all:
-- EOPNOTSUPP (and ENOTSUP where it is another number), ENOSYS. No process
-- holds a lock on such a file.
local NO_LOCKS = bsd and { [102] = true, [45] = true, [78] = true } or { [95] = true, [38] = true }
-- ENOLCK says two things: a file system with no lock service answers every
-- flock with it, and so does any file system when the system has run out of
-- room for locks, with a lock held all the while. The lock's file tells the
-- two apart (the mark, below).
local ENOLCK = bsd and 77 or 37
-- What the lock's file holds once a lock has been had on it: the mark. A
-- Neovim writes it as soon as it has seen that the file can be locked, and
-- before it takes the lock. So a file with no mark has never been locked,
-- by anyone: ENOLCK on it is the file system's own answer, and there is no
-- holder. On a marked file ENOLCK says nothing.
local MARK = "a lock has been had on this file\n"

---The system's flock, asked once: true, or false and the error's number,
---read at once (the next call into C may change it). A seam, as the ones
---above.
---@param fd integer
---@param op integer
---@return boolean ok, integer? errno
M._flock = function(fd, op)
  local ok, rc, errno = pcall(function()
    local rc = ffi.C.flock(fd, op)
    return rc, ffi.errno()
  end)
  if not ok then return false, -1 end
  if rc == 0 then return true end
  return false, errno
end

---Ask for a lock without waiting: true, or false and why not. "held" is the
---one answer that says another process holds it. Any other is a reason this
---Neovim cannot use the lock here (a file system with no locks answers every
---flock with an error), and says nothing about a holder.
---@param fd integer
---@param op integer
---@return boolean got, string? why, integer? errno
local function flock(fd, op)
  if not ffi_ok then return false, "this Neovim has no file lock" end
  for _ = 1, 5 do
    local got, errno = M._flock(fd, op)
    if got then return true end
    if errno == EWOULDBLOCK then return false, "held", errno end
    if errno ~= EINTR then return false, ("the lock could not be asked for (error %s)"):format(tostring(errno)), errno end
  end
  return false, "the lock could not be asked for (interrupted each time)", EINTR
end

---Open the lock's file to lock it: made if it is not there, for any user
---to read (0644: a lock on it needs no more than a file opened for reading,
---and a file one user's start made must not shut out another's, root's for
---one). A file that is there and that this user may only read is opened
---so: it can be locked all the same, and only its mark cannot be written.
---@param path string
---@return integer? fd, boolean? writable
local function open_lock(path)
  local fd = uv.fs_open(path, "a+", 420) -- 0644
  if fd then return fd, true end
  fd = uv.fs_open(path, "r", 0)
  if fd then return fd, false end
  return nil
end

---Whether the lock's open file carries the mark: true when it does, false
---when the file is known to be empty, and nil when it could not be told
---(the file's size could not be asked). An empty file is given the mark
---when `write` says so, and the answer is of the file afterwards. Only
---false says "never locked": a file whose size cannot be asked may be a
---marked one.
---@param fd integer
---@param write? boolean
---@return boolean?
local function marked(fd, write)
  local st = M._fstat(fd)
  if not st then return nil end
  if st.size > 0 then return true end
  if not write then return false end
  uv.fs_write(fd, MARK, -1)
  st = M._fstat(fd)
  if not st then return nil end
  return st.size > 0
end

---See that an open lock file can be locked, and mark it: true, or false and
---why not. It can when a lock on it is had, or is refused because another
---holds one. The mark is then on this very open file (see MARK), and
---nothing is taken for usable that does not carry it.
---@param fd integer
---@param writable? boolean
---@param path string
---@return boolean usable, string? why
local function usable_and_marked(fd, writable, path)
  local got, why, errno = flock(fd, LOCK_SH + LOCK_NB)
  if not (got or why == "held") then
    if NO_LOCKS[errno] or errno == ENOLCK then return false, ("the file system gives no lock here (error %s)"):format(tostring(errno)) end
    return false, why
  end
  if marked(fd, writable) ~= true then return false, "the lock's file could not be marked (" .. path .. ")" end
  return true
end

---Keep an open file to this process: no program it starts is handed it
---(close-on-exec). A file handed over as a start's own descriptor is open
---in every program that start runs, unless it says otherwise.
---@param fd integer
---@return boolean
local function keep_to_self(fd)
  if not ffi_ok then return false end
  local ok, rc = pcall(function() return ffi.C.fcntl(fd, F_SETFD, ffi.new("int", FD_CLOEXEC)) end)
  return ok and rc == 0
end

---Whether this Neovim can take the system's file lock at all (it is built
---with LuaJIT, whose ffi reaches flock). One that cannot makes no update.
---@return boolean
function M.can_lock()
  return ffi_ok and (pcall(function() return ffi.C.flock end))
end

---The plugin folder every Neovim of this user shares.
function M.lazy_root() return vim.fn.stdpath("data") .. "/lazy" end

---The lock's file: beside the plugin folder it guards, so every Neovim that
---shares that folder finds the same file, wherever its own state is kept.
---It is never removed: a lock is on a file, and a new file would be a new
---lock.
---@param lazy_root? string
function M.lock_file(lazy_root) return (lazy_root or M.lazy_root()) .. ".autovim-update.lock" end

local held ---@type { fd: integer, path: string }?  the lock this process holds

---Take the lock for this process, without waiting: true when it has it,
---else false and why not ("held" when another process holds it).
---@param lazy_root? string
---@return boolean got, string? why
function M.lock(lazy_root)
  if held then return false, "this process holds it already" end
  if not M.can_lock() then return false, "this Neovim has no file lock" end
  local path = M.lock_file(lazy_root)
  local fd, writable = open_lock(path)
  if not fd then return false, "the lock's file could not be opened (" .. path .. ")" end
  -- One open file from here on: it is seen to be lockable and is marked,
  -- and the lock is then taken on that same open file. A file opened anew
  -- for the lock could be another one by then, with no mark.
  local usable, why_not = usable_and_marked(fd, writable, path)
  if not usable then
    uv.fs_close(fd)
    return false, why_not
  end
  local got, why = flock(fd, LOCK_EX + LOCK_NB)
  if not got then
    uv.fs_close(fd)
    return false, why
  end
  -- ... and it is still the file the path names: a lock on a file that was
  -- moved away or replaced meanwhile shuts nobody out, since every other
  -- Neovim opens the path.
  local mine, its = M._fstat(fd), uv.fs_stat(path)
  if not (mine and its and mine.ino == its.ino and mine.dev == its.dev) then
    uv.fs_close(fd)
    return false, "the lock's file was replaced while the lock was taken (" .. path .. ")"
  end
  held = { fd = fd, path = path }
  return true
end

---The descriptor of the lock this process holds, for the Neovim it starts.
---@return integer?
function M.lock_fd() return held and held.fd or nil end

---Let go of the lock: this process's hold on it, no more. The file is
---closed and never unlocked: an unlock would take the lock from a writer
---that still holds it through the same open file.
function M.unlock()
  if not held then return end
  uv.fs_close(held.fd)
  held = nil
end

---What a look at the lock shows, in one of three words. Every decision to
---read the plugin folder is made on this, and on "free" alone:
---
---  "free"     nobody holds it: there is no lock file (nothing was ever
---             locked here); or the lock was had for a moment; or the
---             system says this file cannot be locked at all; or it says
---             ENOLCK of a file that is known to be empty (no mark), which
---             has never been locked
---  "held"     the system says another process holds it
---  "unknown"  it could not be told, and why: this Neovim has no ffi, the
---             file could not be opened, or flock failed with an error that
---             says nothing about a holder (ENOLCK is one, on a marked file
---             and on one whose size cannot be asked). A lock may be held
---             all the same.
---@param lazy_root? string
---@return "free"|"held"|"unknown" state, string? why
function M.look(lazy_root)
  local path = M.lock_file(lazy_root)
  if held and held.path == path then return "free" end
  if not M.can_lock() then return "unknown", "this Neovim has no file lock" end
  local fd, err, name = uv.fs_open(path, "r", 0)
  if not fd then
    if name == "ENOENT" then return "free" end
    return "unknown", "the lock's file could not be opened: " .. path .. " (" .. tostring(name or err) .. ")"
  end
  local got, why, errno = flock(fd, LOCK_SH + LOCK_NB)
  local has_mark = marked(fd)
  uv.fs_close(fd)
  if got then return "free" end
  if why == "held" then return "held" end
  if NO_LOCKS[errno] then return "free" end
  if errno == ENOLCK and has_mark == false then return "free" end
  return "unknown", why
end

---Whether the lock can be used here: true, or false and why not. It can
---when a lock on its file is had, or is refused because another holds one;
---the file is then marked as one that has been locked (see MARK), which is
---what lets a look tell a file system with no locks from a system out of
---room for them. It is asked before anything is looked up (run), so that
---where the lock cannot be used a start makes no update and says why,
---instead of finding a release at every start and never installing it.
---@param lazy_root? string
---@return boolean usable, string? why
function M.lock_usable(lazy_root)
  if not M.can_lock() then return false, "this Neovim has no file lock" end
  local path = M.lock_file(lazy_root)
  local fd, writable = open_lock(path)
  if not fd then return false, "the lock's file could not be opened (" .. path .. ")" end
  local usable, why = usable_and_marked(fd, writable, path)
  uv.fs_close(fd)
  return usable, why
end

---A line cut to `room` screen cells, by cells and not by characters (a wide
---character takes two); nil when there is no room at all.
---@param text string
---@param room integer
---@return string?
function M.fit(text, room)
  if room < 1 then return nil end
  if vim.fn.strdisplaywidth(text) <= room then return text end
  local n = vim.fn.strchars(text)
  while n > 0 and vim.fn.strdisplaywidth(vim.fn.strcharpart(text, 0, n)) > room - 1 do
    n = n - 1
  end
  return vim.fn.strcharpart(text, 0, n) .. "…"
end

---Say one line now, in a start that has drawn nothing yet. The screen is
---drawn first and the words put after it: a redraw after the words wipes
---them, and the start then looks frozen. The line is cut to what the last
---screen line holds (fit), so that no "Press ENTER" follows it, and where
---that line holds nothing it is not said.
---@param text string
---@param hl? string
---@param history? boolean
function M.say_now(text, hl, history)
  pcall(vim.cmd, "redraw")
  local room = tonumber(vim.v.echospace) or 0
  if room < 1 then room = vim.o.columns - 12 end -- not worked out yet (a start with no screen): what a line of this width holds
  local line = M.fit(text, room)
  if line then vim.api.nvim_echo({ { line, hl } }, history == true, {}) end
end

---Wait while another Neovim's update holds the lock: how long it waited
---(ms, 0 when there was nothing to wait for), whether the folder may be
---read (the lock was seen free), and if not, why: "interrupted", "timed
---out", or that it could not be told whether an update is running. A wait
---that did not see the lock free has shown nothing about the plugin folder:
---its caller must not go on to read it (before_lazy says so, and
---config/lazy.lua then starts without plugins).
---
---One way round, the user's own: with AUTOVIM_READ_ON_UNKNOWN_LOCK=1 in the
---environment a look that cannot tell lets the start read all the same (the
---fourth answer says what was not known, and the start says so once it is
---up: why_read_on). It is for an "unknown" that never passes, for one start,
---and it is the user's to see first that no update is running: a look that
---cannot tell cannot see a holder either. A lock that is seen held is
---waited for whatever is set.
---@param lazy_root? string
---@return integer waited_ms, boolean let_go, string? why, string? read_on_unknown
function M.wait_unlocked(lazy_root)
  local state, unknown = M.look(lazy_root)
  if state == "free" then return 0, true end
  local function cannot_tell(why) return "it could not be told whether a plugin update is running (" .. tostring(why) .. ")" end
  if state == "unknown" then
    -- the user's own word, for an "unknown" that never passes: read on all the same
    if vim.env.AUTOVIM_READ_ON_UNKNOWN_LOCK == "1" then return 0, true, nil, cannot_tell(unknown) end
    return 0, false, cannot_tell(unknown)
  end
  local t0 = now_ms()
  M.say_now("AutoVim: waiting for another Neovim's update (Ctrl-C: no plugins)")
  local ok, why = M._wait(M.READER_WAIT_MS, function()
    state, unknown = M.look(lazy_root)
    return state ~= "held"
  end, 100)
  local waited = math.max(1, math.floor(now_ms() - t0))
  if ok and state == "free" then return waited, true end
  if ok then return waited, false, cannot_tell(unknown) end
  return waited, false, why == -2 and "interrupted" or "timed out"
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

---Whether text has name as a word of its own. A letter, a digit, `_`, `.`
---and `-` are a word's characters, so `plug.nvim` and `my-plug` are other
---names; but a `.git` after the name is the end of an address, not of a
---longer name (lazy.nvim takes it off to name a plugin), so `me/plug.git`
---mentions `plug`.
---@param text string
---@param name string
---@return boolean
local function mentions(text, name)
  local from = 1
  while true do
    local s, e = text:find(name, from, true)
    if not s then return false end
    local before, after = text:sub(s - 1, s - 1), text:sub(e + 1, e + 5)
    if s == 1 or not before:match("[%w_%.%-]") then
      if after:sub(1, 4) == ".git" then after = after:sub(5) end
      if not after:sub(1, 1):match("[%w_%.%-]") then return true end
    end
    from = s + 1
  end
end

---AutoVim's own plugins: the ones a stock spec file pins with a caret, each
---as its spec has it (name, repo, version, and build, url, branch and
---submodules where it says them), sorted by name.
---
---No file under lua/custom/plugins/ is run. One that mentions a plugin takes
---it out, whatever it says of it and however it writes it: its repository
---(`owner/name`) anywhere in the file's text, or its name as a word of its
---own (mentions), in quotes of any kind, in long brackets, in a comment, at
---the end of an address. That takes out more than it must (a comment is
---enough), which is the safe side. A custom file that cannot be read takes
---out every plugin: what it says is not known. What this cannot see is a
---name a custom file computes (`"owner/" .. x`). No deletion rests on this
---reading: a checkout that comes from another address than the stock one is
---left alone whatever the text says (pending, child_main).
---@param config_dir string
---@return table[] pinned, string? why_none
function M.pinned(config_dir)
  local found = M._stock(config_dir)
  local custom = {}
  for _, f in ipairs(vim.fn.glob(config_dir .. "/lua/custom/plugins/**/*.lua", false, true)) do
    local okr, lines = pcall(vim.fn.readfile, f)
    if not okr then return {}, "a custom spec file could not be read: " .. f end
    custom[#custom + 1] = table.concat(lines, "\n")
  end
  local function named_by_the_user(p)
    for _, text in ipairs(custom) do
      if text:find(p.repo, 1, true) or mentions(text, p.name) then return true end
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
---
---With `commits`, each spec names the commit chosen for it and no pin:
---lazy.nvim then checks out that commit or fails. Given the pin, it chooses
---again after its own fetch, and where no tag of the remote matches the pin
---by then (the one that did was taken away) it falls back to the branch's
---tip, which is no release at all.
---@param config_dir string
---@param names string[]
---@param commits? table<string,string>
---@return table[]
function M.child_specs(config_dir, names, commits)
  local want, out = {}, {}
  for _, n in ipairs(names) do
    want[n] = true
  end
  for _, p in ipairs(M.pinned(config_dir)) do
    if want[p.name] then
      local spec = { p.repo, name = p.name, url = p.url, branch = p.branch, submodules = p.submodules, build = p.build, lazy = true }
      if commits then spec.commit = commits[p.name] else spec.version = p.version end
      out[#out + 1] = spec
    end
  end
  return out
end

---The address lazy.nvim takes a pinned plugin from, in the update's own
---Neovim: its spec's `url`, or its repository at lazy.nvim's default address.
---@param p { repo: string, url?: string }
---@return string
function M.url_of(p)
  if type(p.url) == "string" then return p.url end
  local ok, Config = pcall(require, "lazy.core.config")
  local format = ok and type(Config.defaults) == "table" and type(Config.defaults.git) == "table" and Config.defaults.git.url_format
  return (type(format) == "string" and format or "https://github.com/%s.git"):format(tostring(p.repo))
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
---
---A checkout whose origin is not the address the update's own Neovim would
---be given (url_of) is not AutoVim's to update, whatever any spec file says:
---lazy.nvim's update DELETES such a checkout and clones the other address in
---its place. Those are the second answer, by name. The same address written
---another way (ssh for https) is another address here, as it is to
---lazy.nvim, and is left alone too.
---@param plugins { name: string, repo: string, version: string, url?: string }[]
---@param lazy_root string
---@param state { tried: table<string,string> }
---@param deadline? number  on the clock of uv.hrtime, in ms
---@return table[] pending, string[] elsewhere
function M.pending(plugins, lazy_root, state, deadline)
  local jobs, there = {}, {}
  for _, p in ipairs(plugins) do
    local dir = lazy_root .. "/" .. p.name
    if uv.fs_stat(dir .. "/.git") then
      there[#there + 1] = p
      jobs[p.name .. "\torigin"] = { "git", "-C", dir, "config", "--get", "remote.origin.url" }
      jobs[p.name .. "\thead"] = { "git", "-C", dir, "rev-parse", "HEAD" }
      jobs[p.name .. "\tname"] = { "git", "-C", dir, "describe", "--tags", "--always" }
      jobs[p.name .. "\trefs"] = { "git", "-C", dir, "ls-remote", "--tags", "origin" }
    end
  end
  local got = ask_all(jobs, deadline or (now_ms() + M.CHECK_TIMEOUT_MS))
  local out, elsewhere = {}, {}
  for _, p in ipairs(there) do
    local origin, head, refs = got[p.name .. "\torigin"], got[p.name .. "\thead"], got[p.name .. "\trefs"]
    if origin ~= nil and origin ~= M.url_of(p) then
      elsewhere[#elsewhere + 1] = p.name
    elseif origin ~= nil then
      local t = head and refs and M.target(refs, p.version)
      if t and t.commit ~= head and state.tried[p.name] ~= t.commit then
        out[#out + 1] = { name = p.name, from = got[p.name .. "\tname"] or head:sub(1, 8), to = t.tag, commit = t.commit }
      end
    end
  end
  return out, elsewhere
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

---Where the update's own Neovim writes how each plugin's update went.
---@param scratch? string
function M.result_file(scratch) return (scratch or M.scratch_dir()) .. "/result.json" end

---Where what the update's own Neovim printed is kept, with how it ended, for
---whoever wants to see why an update was not made. It is that Neovim's
---scratch folder's neighbour: the scratch folder is emptied at each update.
function M.log_file() return vim.fn.stdpath("state") .. "/autovim/startup-update.log" end

local function keep_log(how, out, err)
  local f = io.open(M.log_file(), "w")
  if not f then return end
  f:write(("%s  %s\n--- stdout\n%s\n--- stderr\n%s\n"):format(os.date("!%Y-%m-%dT%H:%M:%SZ"), how, out or "", err or ""))
  f:close()
end

---How an update went, as its own Neovim wrote it, or nil when it left no
---word (it was stopped, or never got that far). This table is the one
---record of an update's outcome, for that Neovim and for this one:
---
---  complete   true once every plugin's steps were read and the real lock
---             file was dealt with; anything else is not an outcome
---  plugins    by name: `state` "done", "failed" (with the `step` of
---             lazy.nvim's that ended in an error and what it `said`) or
---             "left" (its checkout comes from another address: not
---             touched), and the `head` its checkout is at
---  raised     what lazy.nvim's own command raised, when it did
---  lock_file  what became of the real lazy-lock.json (merge_lock's answer)
---  exit       the code that Neovim ended its work with (child_main)
---  token      the token the update was started with: a result that carries
---             another, or none, is not this update's (update)
---  why        for one that is not complete: why not
---@return table?
function M.read_result()
  local f = io.open(M.result_file(), "r")
  if not f then return nil end
  local text = f:read("*a")
  f:close()
  local ok, r = pcall(vim.json.decode, text)
  if not ok or type(r) ~= "table" then return nil end
  return r
end

---Write a result whole: beside its place, then renamed into it.
local function write_result(scratch, r)
  vim.fn.mkdir(scratch, "p")
  local path = M.result_file(scratch)
  local f = io.open(path .. ".new", "w")
  if not f then return false end
  local ok = f:write(vim.json.encode(r)) ~= nil
  ok = (f:close() == true) and ok
  return ok and uv.fs_rename(path .. ".new", path) == true
end

---The command that installs names: a headless Neovim of this same program,
---started `--clean` (no init.lua, no user folder on its runtimepath) to run
---the child script alone, told where the config and the plugins are, where
---to write lazy.nvim's own files, which file is the lock it is handed, which
---process starts it, how long it has, this update's token (its result must
---carry it), and each plugin to update with the commit chosen for it.
---@param config_dir string
---@param lazy_root string
---@param plugins { name: string, commit: string }[]
---@param token string
---@return string[]
function M.update_command(config_dir, lazy_root, plugins, token)
  local cmd = {
    vim.v.progpath, "--clean", "--headless", "-l", M.child_script(),
    config_dir, lazy_root, M.scratch_dir(), M.lock_file(lazy_root), tostring(uv.os_getpid()), tostring(M.UPDATE_TIMEOUT_MS), token,
  }
  for _, p in ipairs(plugins) do
    cmd[#cmd + 1] = p.name
    cmd[#cmd + 1] = tostring(p.commit or "")
  end
  return cmd
end

---The real lazy-lock.json, given the commits plugins are at now: only the
---commit of a plugin the file already has is changed, on that plugin's own
---line, and every other byte of the file stays as it was (a field this does
---not know, on any entry, is kept: nothing is re-encoded).
---
---The file as it stands is checked first, and so is the result before it is
---written: it must be the original with those commits and nothing else.
---The write goes to a file beside it, is checked at each step (write, flush,
---close, size), and only then renamed over the real one. On any doubt the
---real file is left byte for byte as it was.
---
---The answer: "written"; "unchanged" (nothing to change); "declined: …"
---(the file is not one this knows how to change); "error: …" (it could not
---be written).
---@param lockfile string
---@param commits table<string,string>
---@return string
function M.merge_lock(lockfile, commits)
  local f = io.open(lockfile, "rb")
  if not f then return "declined: there is no lock file" end
  local text = f:read("*a") or ""
  f:close()
  -- a lock file that is a link (a dotfiles manager's) is written where it
  -- leads, as lazy.nvim writes it: a rename over the link would leave the
  -- link's target as it was and a plain file in the link's place
  lockfile = uv.fs_realpath(lockfile) or lockfile
  local ok, lock = pcall(vim.json.decode, text)
  if not ok or type(lock) ~= "table" or vim.islist(lock) and #lock > 0 then return "declined: the lock file is no JSON object" end
  local lines = vim.split(text, "\n", { plain = true })
  local at = {} ---@type table<string, integer>  the line each plugin's entry begins and ends on
  for i, line in ipairs(lines) do
    local name = line:match('^%s*"([^"\\]+)"%s*:%s*{.*}%s*,?%s*$')
    if name then at[name] = at[name] and -1 or i end
  end
  local changed = false
  for name, commit in pairs(commits) do
    local e = lock[name]
    if e ~= nil then
      if type(commit) ~= "string" or not commit:match("^%x+$") then return "declined: " .. name .. " is at no commit" end
      if type(e) ~= "table" or type(e.commit) ~= "string" or not e.commit:match("^%x+$") then
        return "declined: " .. name .. "'s entry has no commit"
      end
      if e.commit ~= commit then
        local i = at[name]
        if not i or i < 0 then return "declined: " .. name .. "'s entry is not on a line of its own" end
        local line, n = lines[i]:gsub('("commit"%s*:%s*")' .. e.commit .. '(")', "%1" .. commit .. "%2")
        if n ~= 1 then return "declined: " .. name .. "'s commit is not written once on its line" end
        lines[i] = line
        changed = true
      end
    end
  end
  if not changed then return "unchanged" end
  local new = table.concat(lines, "\n")
  -- the result, read back: the original with those commits and nothing else
  local ok2, lock2 = pcall(vim.json.decode, new)
  if not ok2 or type(lock2) ~= "table" then return "declined: the change would not leave a JSON object" end
  for name, e in pairs(lock) do
    local want = vim.deepcopy(e)
    if type(want) == "table" and commits[name] ~= nil then want.commit = commits[name] end
    if not vim.deep_equal(lock2[name], want) then return "declined: the change would touch more than " .. name .. "'s commit" end
  end
  for name in pairs(lock2) do
    if lock[name] == nil then return "declined: the change would add " .. name end
  end
  local tmp = lockfile .. ".autovim-new"
  local out = M._open(tmp, "wb")
  if not out then return "error: " .. tmp .. " could not be opened" end
  local wrote = out:write(new) ~= nil
  local flushed = out:flush() ~= nil
  local closed = out:close() == true
  local st = uv.fs_stat(tmp)
  if not (wrote and flushed and closed and st and st.size == #new) then
    os.remove(tmp)
    return "error: the new lock file could not be written whole"
  end
  if uv.fs_rename(tmp, lockfile) ~= true then
    os.remove(tmp)
    return "error: the new lock file could not be put in place"
  end
  return "written"
end

---lazy.nvim's way of running a program in a step (`Task:spawn`), made
---strict. lazy.nvim makes a program that ends badly an error of its step
---only where it shows the program's output itself, which a Neovim with no
---screen does not: there a failed `make build` leaves its step done, and
---its plugin would be called updated. In the update's own Neovim a program
---that does not end well is an error of its step, whatever it printed.
---@param spawn fun(self: table, cmd: any, opts?: table): boolean  lazy.nvim's own
---@return fun(self: table, cmd: any, opts?: table): boolean
function M.strict_spawn(spawn)
  return function(self, cmd, opts)
    local ok = spawn(self, cmd, opts)
    if not ok then self:error("a program it ran did not end well: " .. tostring(type(cmd) == "table" and cmd[1] or cmd)) end
    return ok
  end
end

---Whether this process was handed the lock, and has it to itself: for the
---second Neovim and for the lock's keeper, the one check.
---
---Descriptor LOCK_FD must be the lock's own file (the same file on the same
---device), and the lock on it must be had at once, which it is when that
---descriptor is the open file its starter locked (a lock belongs to the
---open file, and both have it), and is not when the file is locked through
---any other. Then the descriptor is kept to this process: git, a build
---step, and whatever a build step leaves running would each be handed the
---open file with the rest of what is open here, and hold the lock for as
---long as they live, a daemon for ever.
---@param lock_path string
---@return boolean
local function handed_the_lock(lock_path)
  local mine, its = uv.fs_fstat(M.LOCK_FD), uv.fs_stat(lock_path)
  local handed = mine ~= nil and its ~= nil and mine.ino == its.ino and mine.dev == its.dev and flock(M.LOCK_FD, LOCK_EX + LOCK_NB)
  if not handed then return false end
  if not keep_to_self(M.LOCK_FD) then return false end
  return true
end

---The keeper's word: what it writes on WORD_FD once it holds the lock for
---a process group, and what that group's leader waits to read there.
---@param pgid integer
---@return string
local function keepers_word(pgid) return ("kept %d\n"):format(pgid) end

---Wait for the keeper's word, as the second Neovim: true only when the
---keeper has said that it holds the lock for this very group. False when
---there is no such descriptor, when it is closed with nothing said (the
---keeper ended, or was never started and the starter is gone or has given
---up), when anything else is said, and when nothing is said in `ms`. The
---descriptor is closed either way: no program started later is handed it.
---@param pgid integer
---@param ms integer
---@return boolean
local function heard_the_keeper(pgid, ms)
  local st = M._fstat(M.WORD_FD)
  if not (st and st.type == "fifo") then return false end -- no pipe was handed over: nobody will say anything
  local pipe = uv.new_pipe(false)
  local opened, rc = pcall(function() return pipe:open(M.WORD_FD) end)
  if not (opened and rc) then
    if not pipe:is_closing() then pipe:close() end
    return false
  end
  local said, over = "", false
  pipe:read_start(function(err, data)
    if err or not data then
      over = true
      return
    end
    said = said .. data
    if said:find("\n", 1, true) then over = true end
  end)
  vim.wait(ms, function() return over end, 10)
  pipe:read_stop()
  pipe:close()
  return said == keepers_word(pgid)
end

---lazy.nvim's `origin` step, as the update's own Neovim runs it. lazy.nvim's
---own passes over a checkout whose origin is the plugin's address, and for
---any other deletes the checkout and clones the address. This one passes
---over the same checkouts and for any other fails: nothing is deleted and
---nothing cloned, and lazy.nvim runs none of that plugin's later steps.
---@return { skip: fun(plugin: table): boolean, run: fun(self: table) }
function M.harmless_origin()
  local Git = require("lazy.manage.git")
  return {
    skip = function(plugin) return not plugin._.installed or plugin._.is_local or Git.get_origin(plugin.dir) == plugin.url end,
    run = function(self) self:error("its checkout does not come from the address its spec gives: it is left as it is") end,
  }
end

---What the update's own Neovim does (startup_update_child.lua calls it with
---its arguments: the config's folder, the plugins' folder, a scratch folder,
---the lock's file, the pid of the Neovim that starts it, how long it has in
---ms, this update's token, then each name with the commit chosen for it). It answers the code it ends with, and writes how the
---update went (read_result):
---
---  0  lazy.nvim's update of the names ran and no step of any ended in an error
---  2  a step did (a build step that failed): the result says whose and which
---  3  none did, and lazy.nvim's command itself raised
---  4  a name is not one of AutoVim's own plugins, a commit is no whole
---     commit id, or an argument is missing: nothing is done
---  5  lazy.nvim could not be asked how the steps went, its origin step could
---     not be replaced, or the result could not be written
---  7  it was not handed the lock, could not keep it to itself, the
---     Neovim that started it is gone already, or the lock's keeper did
---     not say that it holds the lock: nothing is done
---
---It begins only as the holder of the lock (handed_the_lock), and only
---once the lock's keeper has said that it holds the lock too, for this
---process's group (heard_the_keeper). So nothing is written to a plugin
---folder by a process that does not hold the lock, the lock stays held for
---as long as this process lives, whatever becomes of its starter, and no
---program is started before the one process that outlasts them all has the
---lock in its hand. It keeps the open file to itself: no program it starts
---holds the lock. What it starts is the keeper's to outlast (keeper_main):
---that process holds the lock until this one's group is gone. Until the
---keeper's word nothing is changed: no folder, no file, no program.
---
---lazy.nvim is given the cut-down specs of the names and nothing else: no
---project's own spec file (`local_spec`, a `.lazy.lua` in the working folder
---or above it, which lazy.nvim would run), nothing missing installed, and
---its lock file, its state and its package cache in the scratch folder. The
---real lock file gets each plugin's commit here, under the lock
---(merge_lock).
---
---It gives itself `deadline` ms. At the end, in time or not, it stops what
---it started: when it leads a process group of its own (its starter starts
---it so), its last act is to stop that group, itself included. A group's id
---is its leader's pid, so this is the one process that can name that group
---with no doubt. The result is written before that, and is the record of
---how the update went.
---@param a string[]
---@return integer
function M.child_main(a)
  local config_dir, lazy_root, scratch, lock_path = a[1], a[2], a[3], a[4]
  local parent, deadline, token = tonumber(a[5]), tonumber(a[6]), a[7]
  local names, asked = {}, {}
  for i = 8, #a, 2 do
    local name, commit = a[i], a[i + 1]
    if type(commit) ~= "string" or #commit < 40 or not commit:match("^%x+$") then return 4 end -- a whole commit id, nothing else
    names[#names + 1] = name
    asked[name] = commit
  end
  if not (config_dir and lazy_root and scratch and lock_path and parent and deadline and token) or #names == 0 then return 4 end
  local specs = M.child_specs(config_dir, names, asked)
  if #specs ~= #names then return 4 end
  ---Write a result of this update: it carries the token this update was started with.
  local function leave(r)
    r.token = token
    return write_result(scratch, r)
  end
  if not handed_the_lock(lock_path) then return 7 end
  if uv.os_getppid() ~= parent then return 7 end -- its starter is gone before anything was begun
  local me = uv.os_getpid()
  -- The keeper's word, or nothing is begun. A starter that is gone, or
  -- stopped, before it started the keeper, and a keeper that was not handed
  -- the lock, leave this process waiting on a pipe that closes or says
  -- nothing: it ends here, having changed nothing.
  if not heard_the_keeper(me, math.min(M.KEEPER_WORD_MS, deadline)) then return 7 end
  local leads = (pcall(function() return ffi.C.getpgrp end)) and ffi.C.getpgrp() == me
  ---Stop everything this Neovim started: its own process group, itself with it.
  local function stop_all()
    if leads then uv.kill(-me, "sigkill") end
  end
  local timer = uv.new_timer()
  timer:start(deadline, 0, function()
    stop_all()
    vim.schedule(function() os.exit(6) end) -- when it leads no group of its own
  end)
  -- Asked to stop (its starter was interrupted, and signals this process
  -- alone): the programs lazy.nvim started are told to end, in lazy.nvim's
  -- own way (SIGTERM: git takes its lock files away on that), and a moment
  -- later everything is stopped. This process holds the lock until then, so
  -- no start reads a folder that is still being written.
  local told_to_stop = false
  local usr1 = uv.new_signal()
  usr1:start("sigusr1", function()
    if told_to_stop then return end
    told_to_stop = true
    vim.schedule(function()
      pcall(function() require("lazy.manage.process").abort() end)
    end)
    local last = uv.new_timer()
    last:start(M.STOP_KINDLY_MS, 0, function()
      stop_all()
      vim.schedule(function() os.exit(6) end)
    end)
  end)

  pcall(vim.fn.delete, scratch, "rf")
  vim.fn.mkdir(scratch, "p")
  vim.go.loadplugins = true -- `-l` turns it off, and lazy.nvim's setup does nothing without it
  vim.opt.rtp:prepend(lazy_root .. "/lazy.nvim")
  require("lazy").setup({
    spec = specs,
    local_spec = false, -- no `.lazy.lua` of the working folder or of one above it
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
  -- lazy.nvim's own `origin` step reads a checkout's origin once more, later
  -- than the check below, and deletes the checkout and clones again when it
  -- does not find its own address (a `.git/config` it cannot read is no
  -- origin to it). In this Neovim that step deletes nothing: it fails, and
  -- the plugin's other steps are not run. `:Lazy update` in an ordinary
  -- Neovim is lazy.nvim's own, as before.
  if not pcall(function() require("lazy.manage.task.git").origin = M.harmless_origin() end) then
    leave({ complete = false, why = "lazy.nvim's origin step could not be replaced, so nothing was updated", exit = 5 })
    stop_all()
    return 5
  end
  -- … and a program a step runs (a shell build step, git) that does not end
  -- well is an error of that step here (strict_spawn): lazy.nvim's own way
  -- says nothing of it in a Neovim with no screen.
  if not pcall(function()
    local Task = require("lazy.manage.task")
    Task.spawn = M.strict_spawn(Task.spawn)
  end) then
    leave({ complete = false, why = "lazy.nvim's steps could not be made to say when a program fails, so nothing was updated", exit = 5 })
    stop_all()
    return 5
  end
  -- A checkout that comes from another address than the one lazy.nvim was
  -- given here is not updated: lazy.nvim's update deletes such a checkout
  -- and clones its own address in its place (its `origin` step), and the
  -- checkout is the user's (a fork, whatever spec file names it). The
  -- judgement is lazy.nvim's own, by its own reading of both addresses.
  local ask, left = {}, {}
  local oko = pcall(function()
    local Config, Git = require("lazy.core.config"), require("lazy.manage.git")
    for _, name in ipairs(names) do
      local p = Config.plugins[name]
      if p and p.dir and p.url and Git.get_origin(p.dir) == p.url then ask[#ask + 1] = name else left[name] = true end
    end
  end)
  if not oko then
    leave({ complete = false, why = "lazy.nvim could not be asked where the plugins' checkouts come from", exit = 5 })
    stop_all()
    return 5
  end
  -- lazy.nvim's command can raise after every plugin's steps are done (its
  -- own lock file's step asserts on a checkout it cannot name a branch for):
  -- that is said as itself, and each plugin is still judged by its own steps.
  local okc, raised = true, nil
  if #ask > 0 then okc, raised = pcall(vim.cmd, "Lazy! update " .. table.concat(ask, " ")) end
  -- How it went, by plugin: the step of lazy.nvim's that ended in an error (a
  -- fetch, a checkout, a build step) and what it said, or done; and where
  -- its checkout is. A checkout can be at its new release with its build
  -- step failed, so neither this process's end nor the checkout says an
  -- update was made: this does.
  local plugins, any = {}, false
  local okf = pcall(function()
    local Config, Git = require("lazy.core.config"), require("lazy.manage.git")
    for _, name in ipairs(names) do
      local p = Config.plugins[name]
      local o = { state = left[name] and "left" or "done" }
      for _, task in ipairs(p and p._ and p._.tasks or {}) do
        if task:has_errors() then
          local oko, said = pcall(function() return task:output(vim.log.levels.ERROR) end)
          o = { state = "failed", step = tostring(task.name), said = (oko and type(said) == "string") and said:sub(1, 400) or "" }
          any = true
          break
        end
      end
      local info = p and p.dir and Git.info(p.dir) or nil
      o.head = info and info.commit or nil
      plugins[name] = o
    end
  end)
  if not okf then
    leave({ complete = false, why = "lazy.nvim could not be asked how the plugins' steps went", exit = 5 })
    stop_all()
    return 5
  end
  -- the real lock file, under the lock: the commit asked for, for each plugin whose checkout is at
  -- it now. A checkout left alone keeps its line, and so does one that is anywhere else.
  local commits = {}
  for name, o in pairs(plugins) do
    if o.state ~= "left" and o.head == asked[name] then commits[name] = o.head end
  end
  local code = any and 2 or (okc and 0 or 3)
  local wrote = leave({
    complete = true,
    plugins = plugins,
    raised = (not okc) and tostring(raised):sub(1, 600) or nil,
    lock_file = M.merge_lock(config_dir .. "/lazy-lock.json", commits),
    exit = code,
  })
  timer:stop()
  if not wrote then code = 5 end
  stop_all()
  return code
end

---Make the update: start the second Neovim with the lock this process holds
---in its hand (as its descriptor LOCK_FD), wait for it, and read what it
---wrote. It answers that result (read_result's; nil when there is none of
---this update's: a result must carry the token this update was started
---with), how the process ended, in words; when what it started was still
---running at the end of the update's time, that group's id; and whether the
---second Neovim itself was not seen to end.
---
---The update has ended when its process has. A second Neovim that does not
---end within its own time and STOP_GRACE_MS more is stopped with its
---process group. So is one whose starter is interrupted while it waits
---(Ctrl-C): that one is first asked to stop (SIGUSR1, to it alone) and given
---STOP_ASKED_MS, and "interrupted" is what is said of it, not "out of
---time". Every signal goes to this process's own child, by its pid, and
---only while this process has not yet been told of its end: until then it
---is running or not yet collected, and its pid can name nothing else. No
---signal is sent after that, and none ever from a number written down:
---what a second Neovim started is its own to stop (child_main). A stop that
---is not seen to work is no proof that writing has ended; the lock, which
---that Neovim still holds, says so to every start, this one too (run).
---@param pending { name: string }[]
---@param config_dir string
---@param lazy_root string
---@return table? result, string how, integer? left, boolean unstopped
function M.update(pending, config_dir, lazy_root)
  local fd = M.lock_fd()
  if not fd then return nil, "it was not started: the lock is not held" end
  os.remove(M.result_file()) -- an earlier update's result is taken away; and one that stays is not read (the token)
  local token = ("%d-%d"):format(uv.os_getpid(), uv.hrtime())
  local home = vim.fn.fnamemodify(M.scratch_dir(), ":h")
  vim.fn.mkdir(home, "p")
  local argv = M.update_command(config_dir, lazy_root, pending, token)
  local began = now_ms()
  -- The pipe for the keeper's word. The second Neovim is handed its reading
  -- end and the keeper its writing end, and this process keeps neither: so
  -- the second Neovim reads the keeper's word or the pipe's end, and the
  -- pipe ends when the keeper does, or when this process does before it
  -- has started one.
  local okp, word = pcall(M._pipe)
  if not (okp and type(word) == "table" and word.read and word.write) then
    return nil, "it was not started: no pipe could be made for the keeper's word"
  end
  local function shut(which)
    if word[which] then
      pcall(uv.fs_close, word[which])
      word[which] = nil
    end
  end
  local out, err = uv.new_pipe(false), uv.new_pipe(false)
  local printed = { out = {}, err = {} }
  local ended ---@type { code: integer, signal: integer }?
  local handle, pid
  local left_to_end = false -- this function is over, and the process's handle is closed when the process ends
  ---Close what this update opened. A process that has not ended keeps its
  ---handle: closed, nobody would collect the process when it ends, and a
  ---process not collected still counts as a member of its group, which the
  ---keeper would then hold the lock for, for as long as this Neovim lives.
  local function close_all()
    shut("read")
    shut("write")
    for _, h in ipairs({ out, err }) do
      if h and not h:is_closing() then h:close() end
    end
    if handle and not handle:is_closing() then
      if ended ~= nil then
        handle:close()
      else
        left_to_end = true
        handle:unref()
      end
    end
  end
  local started, raised = pcall(function()
    handle, pid = M._spawn(argv[1], {
      args = vim.list_slice(argv, 2),
      stdio = { nil, out, err, fd, word.read }, -- the lock, as its descriptor 3; the keeper's word, on its descriptor 4
      detached = true, -- the head of a process group of its own
      cwd = home,
    }, function(code, signal)
      ended = { code = code, signal = signal }
      if left_to_end and handle and not handle:is_closing() then handle:close() end
    end)
  end)
  shut("read") -- the second Neovim has its end of the pipe, or there is none
  if not started then
    close_all()
    error(raised, 0)
  end
  if not handle then
    close_all()
    keep_log("it could not be started: " .. tostring(pid))
    return nil, "it could not be started"
  end
  out:read_start(function(_, data) printed.out[#printed.out + 1] = data end)
  err:read_start(function(_, data) printed.err[#printed.err + 1] = data end)
  -- The lock's keeper: a small process of its own session, the lock in its
  -- hand, that lets go when the second Neovim's process group is gone and
  -- not before. What that Neovim starts holds no lock (child_main), and
  -- this process and the second Neovim may each be ended at any time: the
  -- keeper is the one holder whose life is the group's. The second Neovim
  -- begins nothing until the keeper has said that it holds the lock
  -- (heard_the_keeper), so with no keeper there is no update, whenever and
  -- however the keeper fails to be.
  local keeper = { ended = false }
  do
    local kargv = M.keeper_command(lazy_root, pid, true)
    local okk, khandle = pcall(M._spawn_keeper, kargv[1], {
      args = vim.list_slice(kargv, 2),
      stdio = { nil, nil, nil, fd, word.write }, -- the lock, and where it says that it holds it
      detached = true, -- a session of its own: it is no member of the group it watches
      cwd = home,
    }, function()
      keeper.ended = true
      if keeper.left_to_end and keeper.handle and not keeper.handle:is_closing() then keeper.handle:close() end
    end)
    if okk and khandle then keeper.handle = khandle end
  end
  shut("write") -- the keeper has its end of the pipe, or the pipe ends here and the second Neovim with it
  -- How the wait ended, when the second Neovim did not end by itself.
  local cause ---@type "no keeper"|"keeper gone"|"interrupted"|"out of time"|nil
  if not keeper.handle then
    if ended == nil then M._kill(-pid, "sigkill") end
    M._wait(5000, function() return ended ~= nil end, 50)
    cause = "no keeper"
  else
    local _, why = M._wait(M.UPDATE_TIMEOUT_MS + M.STOP_GRACE_MS, function() return ended ~= nil or keeper.ended end, 50)
    if ended ~= nil then
      cause = nil
    elseif keeper.ended then
      -- The keeper is gone and the second Neovim is not. A keeper that was
      -- not handed the lock has said nothing, and the second Neovim, which
      -- reads the pipe's end, ends by itself with nothing done: it is given
      -- a moment for that. A keeper ended from outside while an update ran
      -- leaves a second Neovim that goes on: it is stopped, since nothing
      -- may be written with no keeper. This process holds the lock all the
      -- while.
      M._wait(M.KEEPER_GONE_MS, function() return ended ~= nil end, 20)
      if ended == nil then
        M._kill(-pid, "sigkill")
        M._wait(5000, function() return ended ~= nil end, 50)
        cause = "keeper gone"
      end
    elseif why == -2 then
      -- Interrupted (Ctrl-C). The second Neovim is asked to stop, itself alone:
      -- it tells what it started to end and then stops all of it (child_main).
      -- One that does not end on that is stopped as one out of time is.
      M._kill(pid, "sigusr1")
      M._wait(M.STOP_ASKED_MS, function() return ended ~= nil end, 50)
      if ended == nil then
        M._kill(-pid, "sigkill")
        M._wait(5000, function() return ended ~= nil end, 50)
      end
      cause = "interrupted"
    else
      M._kill(-pid, "sigkill")
      M._wait(5000, function() return ended ~= nil end, 50)
      cause = "out of time"
    end
  end
  -- What it printed last; and the last moment at which word of its end is
  -- taken in. It comes before the decision below, so that an end told here
  -- is one whose group is then looked at.
  M._wait(200, function() return false end, 50)
  -- Decided once: whether the second Neovim was seen to end. Everything
  -- below goes by this, and so does the caller. No wait follows for one that
  -- was not, so no later word of its end can make it "ended" with its group
  -- never looked at.
  local unstopped = ended == nil
  local how
  if cause == "no keeper" then
    how = "it was not started: the lock's keeper could not be"
  elseif cause == "keeper gone" then
    how = unstopped and "the lock's keeper ended before it did, and it could not be stopped" or "it was stopped: the lock's keeper ended before it did"
  elseif cause == "interrupted" then
    how = unstopped and (M.INTERRUPTED .. ", and could not be stopped") or M.INTERRUPTED
  elseif cause == "out of time" then
    how = unstopped and "it did not end in time and could not be stopped" or "it did not end in time and was stopped"
  else
    how = ended.signal ~= 0 and ("signal %d"):format(ended.signal) or ("exit %d"):format(ended.code)
  end
  -- What the second Neovim started lives in its process group and holds no
  -- lock (child_main keeps the open file to itself). One that ended as it
  -- means to has stopped its group. One that was ended some other way (it
  -- alone was killed, it crashed) leaves a build step running, which writes:
  -- its group is waited for, to the end of the update's own time, with this
  -- process still holding the lock. No signal is sent: the group's id is not
  -- this process's child's any more.
  local left ---@type integer?
  if not unstopped then
    local bound = math.max(M.GROUP_GRACE_MS, began + M.UPDATE_TIMEOUT_MS + M.STOP_GRACE_MS - now_ms())
    local over = M._wait(math.floor(bound), function() return M.group_over(pid) end, 50)
    if not over and not M._group_gone(pid) then left = pid end
    -- with the group gone the keeper lets go at its next look: a moment, waited for, so that the
    -- lock is free when this is over
    if not left and keeper.handle then M._wait(M.KEEPER_GRACE_MS, function() return keeper.ended end, 20) end
  end
  if keeper.handle and not keeper.handle:is_closing() then
    if keeper.ended then
      keeper.handle:close()
    else -- it goes on by itself, and is collected when it ends
      keeper.left_to_end = true
      keeper.handle:unref()
    end
  end
  close_all()
  local result = M.read_result()
  if type(result) == "table" and result.token ~= token then result = nil end -- another update's, however it came to be there
  if cause == "no keeper" then
    keep_log("it was stopped at once: the lock's keeper could not be started", table.concat(printed.out), table.concat(printed.err))
    return nil, how, left, unstopped
  end
  local record = (type(result) == "table" and result.complete == true) and ("complete, code " .. tostring(result.exit)) or "none that is complete"
  keep_log(how .. (left and "; what it started was still running" or "") .. "; its own record: " .. record, table.concat(printed.out), table.concat(printed.err))
  return result, how, left, unstopped
end

---The command of the lock's keeper: a headless Neovim of this program that
---runs the child script's other part, told the lock's file and the process
---group to watch; and, when it is handed a descriptor to say its word on
---(`says`), told so by a last word of its own. A keeper that is not told
---so touches no descriptor but the lock's: what is open at that number in
---a process that was handed nothing there is its own.
---@param lazy_root string
---@param pgid integer
---@param says? boolean
---@return string[]
function M.keeper_command(lazy_root, pgid, says)
  local cmd = { vim.v.progpath, "--clean", "--headless", "-l", M.child_script(), "keep", M.lock_file(lazy_root), tostring(pgid) }
  if says then cmd[#cmd + 1] = "says" end
  return cmd
end

---Say the keeper's word on the descriptor it was handed for it, once, and
---close that descriptor. The word is written only into a pipe. The
---descriptor is closed whatever it is, and when it could not be asked what
---it is: an end of the pipe left open here would keep the second Neovim
---waiting for a word that is not coming, where it should read the pipe's
---end and stop. So this is called only for a descriptor that was handed
---over (keeper_main, on its starter's word). A reader that is gone already
---makes no difference to the keeping.
---@param fd integer
---@param pgid integer
function M.say_word(fd, pgid)
  local st = M._fstat(fd)
  if st and st.type == "fifo" then pcall(uv.fs_write, fd, keepers_word(pgid), -1) end
  pcall(uv.fs_close, fd)
end

---What the lock's keeper does (startup_update_child.lua calls it for "keep",
---the lock's file, a process group's id): it holds the lock it was handed,
---as the second Neovim does and by the same check, says so on WORD_FD
---when its starter told it that it was handed that descriptor ("says":
---the group's leader begins nothing before it has read the word), and ends,
---letting go, when nothing of that group can run any more (group_over:
---the group is gone, or all that is left of it has ended and was not
---collected). It sends no signal, starts nothing, and has no time limit:
---for as long as a member of the group lives, what an update started may
---be writing. It can be ended from outside (SIGTERM), as any Neovim: that
---lets the lock go whatever still runs. It answers 0; 7 when
---it was not handed the lock, and then it has said nothing; 4 for
---arguments that are none.
---@param a string[]
---@return integer
function M.keeper_main(a)
  local lock_path, pgid = a[2], tonumber(a[3])
  if not (lock_path and pgid and pgid > 1) then return 4 end
  if not handed_the_lock(lock_path) then return 7 end
  if a[4] == "says" then M.say_word(M.WORD_FD, pgid) end
  -- It waits with the loop running (and not asleep in the system): a
  -- signal sent to end it (SIGTERM, at a logout or by hand) is then taken,
  -- and ends it as it ends any Neovim.
  while not M.group_over(pgid) do
    vim.wait(M.KEEPER_POLL_MS, function() return false end, M.KEEPER_POLL_MS)
  end
  return 0
end

---What `run` did, said once the start is over, through whatever shows notices by then.
---@param r table  run's report
local function say_later(r)
  local function say()
    local seen = " Run :Lazy to see the plugins; what the update printed is in " .. M.log_file()
    if #r.updated > 0 then M._notify("Updated at start: " .. table.concat(r.updated, ", "), vim.log.levels.INFO) end
    if #r.failed > 0 then
      local run = {}
      if #(r.to_build or {}) > 0 then run[#run + 1] = ":Lazy build " .. table.concat(r.to_build, " ") .. " (its files are the new release's already)" end
      if #(r.to_update or {}) > 0 then run[#run + 1] = ":Lazy update " .. table.concat(r.to_update, " ") end
      M._notify(
        "The update failed for: " .. table.concat(r.failed, ", ") .. ". It is not tried again at the next start: once what stopped it is put right, run "
          .. table.concat(run, ", and ") .. ". :Lazy shows what it said.",
        vim.log.levels.ERROR
      )
    end
    if #r.unknown > 0 then
      M._notify(
        "It is not known how the update went for: " .. table.concat(r.unknown, ", ") .. (r.error and (" (" .. r.error .. ")") or "") .. "." .. seen,
        vim.log.levels.WARN
      )
    end
    if #r.kept > 0 then
      M._notify("Not updated: " .. table.concat(r.kept, ", ") .. ". Run :Lazy update to see why.", vim.log.levels.WARN)
    end
    if r.interrupted and #r.interrupted > 0 then
      local again, build = {}, {}
      local unbuilt = {}
      for _, name in ipairs(r.unbuilt or {}) do
        unbuilt[name] = true
        build[#build + 1] = name
      end
      for _, name in ipairs(r.interrupted) do
        if not unbuilt[name] then again[#again + 1] = name end
      end
      local said = "The update was stopped (Ctrl-C)."
      if #again > 0 then said = said .. " Tried again at the next start: " .. table.concat(again, ", ") .. "." end
      if #build > 0 then
        said = said .. " Already at its new release, with its build step cut short, and not tried again: "
          .. table.concat(build, ", ") .. " (run :Lazy build " .. table.concat(build, " ") .. ")."
      end
      M._notify(said, vim.log.levels.WARN)
    end
    if r.error and #r.unknown == 0 then M._notify("The update did not end well (" .. r.error .. ")." .. seen, vim.log.levels.WARN) end
  end
  if vim.v.vim_did_enter == 1 then
    vim.schedule(say)
  else
    vim.api.nvim_create_autocmd("VimEnter", { once = true, callback = function() vim.schedule(say) end })
  end
end

---The check and the update. It does not raise, and returns what it did, for
---the tests and for `:lua =vim.g.autovim_startup_update`.
---
---Each pending plugin ends in one of four lists, by the update's own result
---and by where its checkout is found afterwards:
---
---  updated  its steps are done, and its checkout is at the release
---  failed   a step ended in an error (its checkout may be at the release)
---  kept     its steps are done, and its checkout is somewhere else
---  unknown  there is no word on its steps (the update was stopped, left no
---           result, or left one that is not complete), or its checkout
---           could not be read: it is never called updated on its checkout
---           alone
---
---and, for an update this start itself interrupted (Ctrl-C), a fifth:
---
---  interrupted  not finished when it was stopped; its release is not kept
---               as tried, so the next start asks for it again. Those
---               whose checkout is at the release already are in `unbuilt`
---               too: nothing asks for them again, and their build step,
---               cut short, wants running by hand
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
  local lazy_root = o.lazy_root or M.lazy_root()
  -- where the lock cannot be used (a file system with no locks) no update is made, and nothing is looked up
  local usable, why_lock = M.lock_usable(lazy_root)
  if not usable then
    report.skipped = why_lock
    return report
  end
  local state = M.read_state()
  local pinned, why_none = M.pinned(config_dir)
  if why_none then
    report.skipped = why_none
    return report
  end
  local pending, elsewhere = M.pending(pinned, lazy_root, state, deadline)
  report.checked = true
  report.pending = pending
  if #elsewhere > 0 then report.elsewhere = elsewhere end
  if #pending == 0 then return report end

  -- The lock first, then the process list again: a Neovim that started
  -- before the lock is running by now and is seen; one that starts after it
  -- waits for the lock (wait_unlocked).
  local got, why_not = M.lock(lazy_root)
  if not got then
    report.skipped = why_not == "held" and "another Neovim's update is running" or why_not
    return report
  end
  -- From here the lock is this process's, and its hold on it is let go
  -- whatever happens.
  local left_group ---@type integer?  what the update started and left running, when it did
  local still_running = false -- the second Neovim itself was not seen to end
  local ok, err = xpcall(function()
    deadline = now_ms() + M.CHECK_TIMEOUT_MS
    if not alone() then
      report.skipped = "another Neovim started meanwhile"
      return
    end
    local parts = {}
    for _, p in ipairs(pending) do
      parts[#parts + 1] = ("%s %s → %s"):format(p.name, p.from, p.to)
      state.tried[p.name] = p.commit
    end
    M.write_state(state)
    M.say_now("AutoVim (Ctrl-C stops it): updating " .. table.concat(parts, ", "))

    local result, how, left, unstopped = M.update(pending, config_dir, lazy_root)
    left_group, still_running = left, unstopped
    local interrupted = vim.startswith(how, M.INTERRUPTED)
    local jobs = {}
    for _, p in ipairs(pending) do
      jobs[p.name] = { "git", "-C", lazy_root .. "/" .. p.name, "rev-parse", "HEAD" }
    end
    local heads = ask_all(jobs, now_ms() + M.VERIFY_TIMEOUT_MS)
    local complete = type(result) == "table" and result.complete == true and type(result.plugins) == "table"
    local done, kept, broken, unknown, stopped, unbuilt = {}, {}, {}, {}, {}, {}
    local to_build, to_update = {}, {} -- the failed ones: what puts each right, by where its checkout is
    for _, p in ipairs(pending) do
      local r = complete and result.plugins[p.name] or nil
      -- finished: its steps are done, by this update's own record, at the commit asked for, and its
      -- checkout is found there
      local finished = type(r) == "table" and r.state == "done" and r.head == p.commit and heads[p.name] == p.commit
      if finished then
        done[#done + 1] = ("%s %s → %s"):format(p.name, p.from, p.to)
      elseif interrupted then
        -- an update its own start stopped: whatever its steps say, it was cut
        -- short, and its release is not one that was tried and not reached
        stopped[#stopped + 1] = p.name
        state.tried[p.name] = nil
        -- its files are the new release's already: the next start finds nothing to do for it,
        -- and its build step, cut short, is run by nobody
        if heads[p.name] == p.commit then unbuilt[#unbuilt + 1] = p.name end
      elseif type(r) ~= "table" or heads[p.name] == nil then
        unknown[#unknown + 1] = p.name
      elseif r.state == "failed" then
        broken[#broken + 1] = ("%s (%s)"):format(p.name, tostring(r.step))
        local list = heads[p.name] == p.commit and to_build or to_update
        list[#list + 1] = p.name
      elseif r.state == "left" then
        kept[#kept + 1] = p.name .. " (its checkout comes from another address)"
      elseif r.state ~= "done" then
        unknown[#unknown + 1] = p.name
      else
        kept[#kept + 1] = p.name
      end
    end
    report.updated, report.kept, report.failed, report.unknown = done, kept, broken, unknown
    report.to_build, report.to_update = to_build, to_update
    report.ended = how
    if interrupted then
      report.interrupted, report.unbuilt = stopped, unbuilt
      M.write_state(state)
    end
    -- what is to be said of the update as a whole
    local errs = {}
    if interrupted then
      if how ~= M.INTERRUPTED then errs[#errs + 1] = how end -- it could not be stopped
    elseif not complete then
      local said = {
        ["exit 4"] = "it was asked for a plugin that is not one of AutoVim's own",
        ["exit 7"] = "it did nothing: it was not handed the lock, the lock's keeper did not say that it holds the lock, or the Neovim that started it was gone. It is not tried again at the next start: :Lazy update takes the release",
      }
      errs[#errs + 1] = (type(result) == "table" and type(result.why) == "string") and result.why
        or said[how]
        or (how == "exit 0" or how:match("^signal")) and (how .. ", with no word on how each plugin's update went")
        or how
    else
      if type(result.raised) == "string" then
        errs[#errs + 1] = "lazy.nvim raised: " .. vim.trim(result.raised:match("[^\n]*") or ""):sub(1, 200)
      end
      report.lock_file = result.lock_file
      if result.lock_file ~= "written" and result.lock_file ~= "unchanged" then
        errs[#errs + 1] = "lazy-lock.json: " .. tostring(result.lock_file)
      end
    end
    if left then errs[#errs + 1] = "what it started was still running when its time was up" end
    report.error = #errs > 0 and table.concat(errs, "; ") or nil
    say_later(report)
  end, function(e) return tostring(e) end)
  if not ok then report.error = err end
  M.unlock()
  -- This process's hold is let go; the keeper's lasts for as long as the
  -- second Neovim's group does. This start may read the plugin folder only
  -- when that Neovim was seen to end and its group to be gone: no look at the
  -- lock decides it.
  if still_running then
    report.unresolved = "the update could not be stopped"
  elseif left_group then
    report.unresolved = "what the update started is still running"
  elseif not ok then
    -- it raised on the way, and what became of the update is not known: a look decides, as for
    -- any reader, and only "free" lets this start read
    local state, why = M.look(lazy_root)
    if state == "held" then
      report.unresolved = "the update could not be stopped"
    elseif state ~= "free" then
      report.unresolved = "it could not be told whether a plugin update is running (" .. tostring(why) .. ")"
    end
  end
  return report
end

---Everything this module does at a start: first wait for an update another
---Neovim is making, then check and update as `run` says. A report with
---`unresolved` set is a start that must not read the plugin folder: the
---wait was interrupted or ran out with the lock still held, it could not be
---told whether an update is running, this start's own update could not be
---stopped, or what it started is still running.
---@param o? table  as `run` takes
function M.before_lazy(o)
  o = o or {}
  local lock = M.lock_file(o.lazy_root)
  local okw, waited, let_go, why, read_on = pcall(M.wait_unlocked, o.lazy_root)
  if not okw then -- the wait itself failed: nothing is known of the lock
    return { checked = false, lock = lock, unresolved = "it could not be told whether a plugin update is running (" .. tostring(waited) .. ")" }
  end
  if not let_go then return { checked = false, waited_ms = waited, lock = lock, unresolved = why } end
  local report = M.run(o)
  if waited > 0 then report.waited_ms = waited end
  if read_on then report.read_on_unknown = read_on end
  if report.unresolved or read_on then report.lock = lock end
  return report
end

---Why a start has no plugins, in full, for whoever asks after the start
---(config/lazy.lua says it once the editor is up; the line it shows before
---that is one short line). It names the lock's file, and for a look that
---could not tell, the way out when that never passes: never the removal of
---the lock's file, which would take the lock from under an update that
---holds it.
---@param report table  a report with `unresolved` set
---@return string
function M.why_no_plugins(report)
  local why = tostring(report.unresolved)
  local lock = tostring(report.lock or M.lock_file())
  if why == "interrupted" or why == "timed out" then
    return ("AutoVim started without plugins: another Neovim's plugin update was still running (the wait for it %s). Start again when it is done."):format(
      why == "interrupted" and "was interrupted" or "ran out")
  end
  if why == "the update could not be stopped" or why == "what the update started is still running" then
    return "AutoVim started without plugins: " .. why .. ", and may be writing the plugin folder. Start again when it is done; " .. M.log_file()
      .. " has what the update printed."
  end
  return "AutoVim started without plugins: " .. why .. ". An update may be running, or the lock's file may be one this user cannot use"
    .. (why:find(lock, 1, true) and "" or (": " .. lock)) .. ". Do not remove that file: an update that is running holds its lock through it, and a start would then read under it."
    .. " If this does not pass, see that you may read the file. And once no Neovim of yours is running at all (an update and its lock's keeper are Neovims too),"
    .. " one start with AUTOVIM_READ_ON_UNKNOWN_LOCK=1 has plugins all the same: it reads a folder that an update may be changing, if one is running after all."
end

---What is said, once the editor is up, of a start that read the plugin
---folder on the user's own word, without knowing whether an update is
---running (AUTOVIM_READ_ON_UNKNOWN_LOCK=1; `report.read_on_unknown`).
---@param report table
---@return string
function M.why_read_on(report)
  return "AutoVim loaded its plugins without knowing whether a plugin update is running, because AUTOVIM_READ_ON_UNKNOWN_LOCK=1 is set: "
    .. tostring(report.read_on_unknown) .. ". If one is running, this session read a folder that was changing: start again when it is done."
    .. " The variable is for one start, made once no other Neovim of yours is running; the lock's file is " .. tostring(report.lock or M.lock_file()) .. "."
end

---before_lazy, for config/lazy.lua to call before lazy.nvim's setup: what it
---did, or `{ error = … }` when it raised. config/lazy.lua goes on to
---lazy.nvim's setup unless the report says `unresolved`.
---@param o? table  as `run` takes
function M.at_start(o)
  local ok, report = pcall(M.before_lazy, o)
  if ok and type(report) == "table" then return report end
  return { error = tostring(report) }
end

return M
