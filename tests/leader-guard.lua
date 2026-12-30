-- autovim — leader-guard test suite (ADR-0091 recovery contract)
--
-- Run headless (through tests/run-leader-guard.sh, which enforces the
-- summary sentinel and provides the sandbox):
--   nvim --headless -u NONE -l tests/leader-guard.lua
--
-- What this suite proves, per the binding spec
-- (2026-09-07-autovim-family-which-key-recovery-implementation-requirements):
--   [0] isolation: all four XDG roots sandboxed BEFORE any module load and
--       asserted from inside; runtimepath provenance asserted so the suite
--       cannot pass against the developer's live config or a sibling tree.
--   [1] the failure is real: a fixture loses the actual buffer-local
--       trigger while longer leader bindings remain (the incident shape),
--       and the health predicate calls it BROKEN (registry-only
--       bookkeeping would call it healthy — a control proves the
--       predicate inspects real mappings).
--   [2] in-process recovery: with the guard's repair, `<leader>` opens the
--       which-key popup AND a child action executes exactly once — driven
--       by real input keys in a child Neovim process, no restart.
--   [3] preservation: a user-owned competing leader mapping, disabled
--       buffers, macro recording, and an active popup are never touched.
--   [4] coalescing/idempotence: an event burst produces one deferred
--       check; repair leaves a healthy trigger healthy.
--   [5] negative controls: with the repair core stubbed out, the recovery
--       assertion fails (the suite discriminates); with the health
--       predicate reduced to registry membership, the broken fixture goes
--       undetected (proving real-mapping inspection is load-bearing).
--
-- which-key is loaded from the PINNED stock checkout recorded in
-- lazy-lock.json (3aab2147e74890957785941f0c1ad87d0a44c15a) — no fork, no
-- pin change, no vendored copy. The runner clones it into the sandbox and
-- passes AUTOTVIM_WK_SOURCE. All behavioural checks run inside a CHILD
-- nvim (--embed) so which-key's UI/state machinery is exercised for real.

-- ── sandbox BEFORE the first module load ──────────────────────────────────
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
local sandbox = assert(vim.env.AUTOTVIM_TEST_SANDBOX, "run through tests/run-leader-guard.sh")
vim.env.XDG_CONFIG_HOME = sandbox .. "/config"
vim.env.XDG_DATA_HOME = sandbox .. "/data"
vim.env.XDG_STATE_HOME = sandbox .. "/state"
vim.env.XDG_CACHE_HOME = sandbox .. "/cache"
vim.env.NVIM_LOG_FILE = sandbox .. "/nvim.log"
local wk_source = assert(vim.env.AUTOTVIM_WK_SOURCE, "AUTOTVIM_WK_SOURCE: pinned which-key checkout (runner provides)")
assert(vim.startswith(wk_source, sandbox .. "/"), "which-key source escaped sandbox")

local pass_count, fail_count = 0, 0
local function ok(name, cond, detail)
  if cond then
    pass_count = pass_count + 1
    io.stdout:write("  PASS  " .. name .. "\n")
  else
    fail_count = fail_count + 1
    io.stdout:write("  FAIL  " .. name .. "  " .. tostring(detail or "") .. "\n")
  end
  io.stdout:flush()
end

-- Assert containment of every XDG root the child processes resolve.
local function assert_child_sandbox(lua)
  local code = string.format(
    [[
    local sandbox = %q
    for _, kind in ipairs({ "config", "data", "state", "cache" }) do
      assert(vim.startswith(vim.fn.stdpath(kind), sandbox .. "/"), kind .. " escaped sandbox: " .. vim.fn.stdpath(kind))
    end
  ]],
    sandbox
  )
  lua(code)
end

-- ── the child process ─────────────────────────────────────────────────────
-- One embedded child for the whole suite; a helper resets state between
-- sections. vim.fn.jobstart with rpc gives us nvim_input (real keys) and
-- nvim_exec_lua.

local child = vim.fn.jobstart({ "nvim", "--embed", "--headless", "-u", "NONE", "-i", "NONE" }, { rpc = true })
assert(child > 0, "child nvim did not start")

local function lua_str(code)
  return vim.rpcrequest(child, "nvim_exec_lua", "return (" .. code .. ")", {})
end
local function lua(code)
  return vim.rpcrequest(child, "nvim_exec_lua", code, {})
end
local function input(keys)
  vim.rpcnotify(child, "nvim_input", keys)
end
local function settle(ms)
  vim.wait(ms or 150)
end

local WK_SETUP = [[
  vim.g.mapleader = " "
  vim.g.autovim_test_fired = 0
  vim.o.swapfile = false
  vim.o.timeoutlen = 50
  vim.opt.rtp:prepend(%q)
  require("which-key").setup({ delay = 0, icons = { mappings = false },
    plugins = { marks = false, registers = false, spelling = { enabled = false },
      presets = { operators = false, motions = false, text_objects = false, windows = false, nav = false, z = false, g = false } } })
  -- reset OUR modules so a stubbed adapter from a previous section (or a
  -- stale guard augroup) can never leak into a later one. which-key's own
  -- modules are NEVER reloaded: forcing package.loaded resets there would
  -- desynchronize buf.lua/state.lua's captured module references from the
  -- fresh config, which silently bypasses which-key's disable lists (the
  -- exact desync class this guard exists to be robust against).
  vim.opt.rtp:prepend(%q) -- the autovim checkout: utils.leader_guard resolves here
  package.loaded["utils.wk_compat"] = nil
  package.loaded["utils.leader_guard"] = nil
  vim.keymap.set("n", "<leader>ac", function() vim.g.autovim_test_fired = vim.g.autovim_test_fired + 1 end, { desc = "Action" })
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "abcdef" })
  require("utils.leader_guard").setup()
]]

local function boot_child()
  local code = string.format(WK_SETUP, wk_source, root)
  lua(code)
  settle(200)
end

local function trigger_count()
  return lua_str([[
    (function()
      local n = 0
      for _, m in ipairs(vim.api.nvim_buf_get_keymap(0, "n")) do
        if m.lhs == " " or m.lhs == "<Space>" then n = n + 1 end
      end
      return n
    end)()
  ]])
end

local function popup_open()
  return lua_str("require('which-key.state').state ~= nil")
end

local function fired()
  return lua_str("vim.g.autovim_test_fired")
end

-- Break the current buffer's leader trigger using the incident's confirmed
-- mechanism shape: a temporary competing owner makes the mode's next attach
-- skip installing the trigger; removing the owner leaves the cached mode
-- without a trigger, and BufEnter does NOT reconcile it (recovery defect).
local function break_trigger()
  lua([[
    local B = require("which-key.buf")
    local T = require("which-key.triggers")
    local m = B.get({ mode = "n" })
    T.detach(m)
    vim.keymap.set("n", "<leader>", function() end, { desc = "Temporary owner" })
    T.attach(m)
    vim.keymap.del("n", "<leader>")
    -- leave the broken state cached; this is the persistent-loss shape
  ]])
  settle(100)
end

local function restore_from_broken()
  lua([[
    local B = require("which-key.buf")
    local T = require("which-key.triggers")
    local b = vim.api.nvim_get_current_buf()
    for m in pairs(T.suspended) do
      if m.buf and m.buf.buf == b and m.mode == "n" then T.suspended[m] = nil end
    end
    B.clear({ buf = b, mode = "n" })
    B.get({ buf = b, mode = "n" })
  ]])
  settle(100)
end

-- ── [0] isolation & provenance ────────────────────────────────────────────
do
  io.stdout:write("[0] test isolation\n")
  for _, kind in ipairs({ "config", "data", "state", "cache" }) do
    local p = vim.fn.stdpath(kind)
    ok("host " .. kind .. " root inside sandbox", vim.startswith(p, sandbox .. "/"), p)
  end
  local rtp_ok = vim.startswith(wk_source, sandbox .. "/")
  ok("which-key source inside sandbox", rtp_ok, wk_source)
  local provenance = lua_str([[
    (function()
      for _, p in ipairs(vim.api.nvim_list_runtime_paths()) do
        if p:find("which%-key") then return p end
      end
      return "not on rtp"
    end)()
  ]])
  ok(
    "child resolves which-key from the pinned sandbox copy before boot (not on rtp yet)",
    provenance == "not on rtp",
    provenance
  )
  boot_child()
  local provenance2 = lua_str([[
    (function()
      for _, p in ipairs(vim.api.nvim_list_runtime_paths()) do
        if p:find("which%-key") then return p end
      end
      return "not on rtp"
    end)()
  ]])
  ok("child which-key provenance is the pinned sandbox copy", provenance2 == wk_source, provenance2)
  local guard_path = lua_str([[
    (function()
      local loaded = package.loaded["utils.leader_guard"]
      if loaded == nil then return "not loaded" end
      local info = debug.getinfo(loaded.setup, "S")
      return info and info.source or "no source"
    end)()
  ]])
  ok(
    "child resolves utils.leader_guard from THIS checkout",
    type(guard_path) == "string"
      and guard_path:sub(1, 1) == "@"
      and guard_path:sub(2) == root .. "/lua/utils/leader_guard.lua",
    tostring(guard_path) .. " vs root " .. root
  )
  assert_child_sandbox(lua)
  ok("child XDG roots inside sandbox", true)
end

-- ── [1] the fixture is genuinely broken; the predicate sees it ────────────
do
  io.stdout:write("[1] broken-fixture detection\n")
  boot_child()
  ok("healthy fixture: trigger present", trigger_count() == 1, trigger_count())

  break_trigger()
  local still_mapped = lua_str([[
    (function()
      local m = vim.fn.maparg("<leader>ac", "n", false, true)
      return type(m) == "table" and not vim.tbl_isempty(m) and m.desc == "Action"
    end)()
  ]])
  ok("longer leader bindings still present after break", still_mapped == true)
  ok("fixture broken: actual trigger gone (incident shape)", trigger_count() == 0, trigger_count())

  local health = lua_str([[
    (function()
      local g = require("utils.leader_guard")
      local h = g.check()
      return { healthy = h.healthy, reason = h.reason }
    end)()
  ]])
  ok("health predicate: BROKEN on real-mapping loss", health.healthy == false, vim.json.encode(health))

  -- Control: the trigger registry can claim presence while the actual
  -- mapping is gone (the incident's false-positive shape — external
  -- deletion leaves a stale registry entry). First restore the trigger
  -- so the registry genuinely holds an entry, then delete the mapping
  -- behind which-key's back. A registry-only health predicate would
  -- call this buffer healthy; the guard must not.
  restore_from_broken()
  local registry_claims = lua_str([[
    (function()
      local T = require("which-key.triggers")
      local b = vim.api.nvim_get_current_buf()
      local claimed_before = T.has({ buf = b, mode = "n", keys = "<Space>" })
      -- externally delete the real mapping behind which-key's back
      pcall(vim.keymap.del, "n", " ", { buffer = b })
      local claimed = T.has({ buf = b, mode = "n", keys = "<Space>" })
      return { claimed_before = claimed_before, claimed = claimed, actual = (function()
        for _, m in ipairs(vim.api.nvim_buf_get_keymap(b, "n")) do
          if m.lhs == " " or m.lhs == "<Space>" then return true end
        end
        return false
      end)() }
    end)()
  ]])
  ok(
    "control: registry claims present while real mapping deleted (registry-only predicate would miss it)",
    registry_claims.claimed_before == true and registry_claims.claimed == true and registry_claims.actual == false,
    vim.json.encode(registry_claims)
  )
  local health_after_del = lua_str([[ require("utils.leader_guard").check().healthy ]])
  ok("guard still reports BROKEN where the registry lies", health_after_del == false)

  break_trigger() -- re-break for the recovery-defect proof below

  -- Recovery defect: which-key's own BufEnter handler does NOT reconcile a
  -- lost trigger (state.lua:143 Buf.get returns the cached mode unchanged).
  -- Prove it in a child where the guard's autocmds are NOT installed, so
  -- only which-key's own handlers run.
  local defect_child = vim.fn.jobstart({ "nvim", "--embed", "--headless", "-u", "NONE", "-i", "NONE" }, { rpc = true })
  local function defect_lua(code)
    return vim.rpcrequest(defect_child, "nvim_exec_lua", code, {})
  end
  defect_lua(string.format(WK_SETUP:gsub('require%("utils%.leader_guard"%)%.setup%(%)', ""), wk_source, root))
  vim.wait(200)
  local defect_count = function()
    return vim.rpcrequest(
      defect_child,
      "nvim_exec_lua",
      [[
      return (function()
        local n = 0
        for _, m in ipairs(vim.api.nvim_buf_get_keymap(0, "n")) do
          if m.lhs == " " or m.lhs == "<Space>" then n = n + 1 end
        end
        return n
      end)()
    ]],
      {}
    )
  end
  ok("defect child: trigger present before break", defect_count() == 1, defect_count())
  defect_lua([[
    local B = require("which-key.buf")
    local T = require("which-key.triggers")
    local m = B.get({ mode = "n" })
    T.detach(m)
    vim.keymap.set("n", "<leader>", function() end, { desc = "Temporary owner" })
    T.attach(m)
    vim.keymap.del("n", "<leader>")
  ]])
  vim.wait(100)
  defect_lua([[ vim.api.nvim_exec_autocmds("BufEnter", { buffer = vim.api.nvim_get_current_buf() }) ]])
  vim.wait(150)
  ok("recovery defect reproduced: BufEnter alone does not repair (no guard)", defect_count() == 0, defect_count())
  vim.fn.jobstop(defect_child)

  -- Back in the guarded child: the same BufEnter burst now schedules a
  -- guard check, which repairs the loss in-process.
  lua([[ vim.api.nvim_exec_autocmds("BufEnter", { buffer = vim.api.nvim_get_current_buf() }) ]])
  settle(150)
  ok("guard's scheduled boundary check repaired the loss", trigger_count() == 1, trigger_count())

  restore_from_broken() -- leave clean state for the next section
end

-- ── [2] in-process recovery via real input: popup + action ────────────────
do
  io.stdout:write("[2] popup + action recovery (real input, no restart)\n")
  boot_child()
  input(" ")
  settle(150)
  ok("baseline: <leader> opens popup", popup_open() == true)
  input("ac")
  settle(150)
  ok("baseline: child action fires once", fired() == 1, fired())

  break_trigger()
  input(" ")
  settle(150)
  ok("broken: <leader> does NOT open popup", popup_open() == false)
  ok("broken: action does not fire", fired() == 1, fired())

  -- Explicit operator recovery, in the SAME child process.
  lua([[
    local g = require("utils.leader_guard")
    local rep = g.repair()
    vim.g.autovim_test_repair = rep
  ]])
  local rep = lua_str("vim.g.autovim_test_repair")
  ok("explicit repair reports success", rep.repaired == true and rep.healthy == true, vim.json.encode(rep))

  input(" ")
  settle(150)
  ok("recovered: <leader> opens popup (same process)", popup_open() == true)
  input("ac")
  settle(150)
  ok("recovered: child action fires exactly once more", fired() == 2, fired())
end

-- ── [3] preservation ──────────────────────────────────────────────────────
do
  io.stdout:write("[3] preservation\n")
  boot_child()

  -- A real user-owned GLOBAL mapping on the leader must never be
  -- overwritten by a repair (buffer-local trigger would win over it, but
  -- the guard must still not touch it).
  lua([[
    vim.keymap.set("n", "<leader>", function() vim.g.autovim_user_acted = (vim.g.autovim_user_acted or 0) + 1 end,
      { desc = "User mapping" })
    vim.g.autovim_user_acted = 0
    -- break the buffer-local trigger under the global mapping, then repair:
    -- the repair must refuse (competing mapping present), not overwrite.
    local B = require("which-key.buf")
    local T = require("which-key.triggers")
    local m = B.get({ mode = "n" })
    T.detach(m)
    local rep = require("utils.leader_guard").repair()
    vim.g.autovim_test_user_rep = rep
  ]])
  settle(100)
  local user_map = lua_str([[
    (function()
      for _, m in ipairs(vim.api.nvim_get_keymap("n")) do
        if (m.lhs == " " or m.lhs == "<Space>") and m.desc == "User mapping" then
          return { present = true, desc = m.desc }
        end
      end
      return { present = false }
    end)()
  ]])
  ok(
    "user-owned global leader mapping preserved (not overwritten)",
    user_map.present == true,
    vim.json.encode(user_map)
  )
  local user_rep = lua_str("vim.g.autovim_test_user_rep")
  ok(
    "user-owned mapping: repair stays away, reports healthy-by-intent",
    user_rep.repaired == false and user_rep.healthy == true and user_rep.reason == "competing mapping (user-owned)",
    vim.json.encode(user_rep)
  )
  lua([[
    vim.keymap.del("n", "<leader>")
    require("utils.leader_guard").repair()
  ]])
  settle(100)

  -- Disabled buffer: no trigger there is CORRECT; guard must not "repair".
  lua([[
    -- disable via which-key's own resolved opts (the respected surface)
    local Config = require("which-key.config")
    table.insert(Config.disable.ft, "autovimtest_disabled")
    local b = vim.api.nvim_create_buf(true, false)
    vim.bo[b].filetype = "autovimtest_disabled"
    vim.api.nvim_set_current_buf(b)
    vim.g.autovim_disabled_buf = b
  ]])
  settle(100)
  local dis_health = lua_str([[
    (function()
      local g = require("utils.leader_guard")
      local h = g.check(vim.g.autovim_disabled_buf)
      return { healthy = h.healthy, reason = h.reason }
    end)()
  ]])
  ok("disabled buffer: absence reported healthy, no repair", dis_health.healthy == true, vim.json.encode(dis_health))
  ok("disabled buffer: no trigger installed", trigger_count() == 0, trigger_count())
  lua([[
    vim.api.nvim_set_current_buf(1)
    local Config = require("which-key.config")
    for i, ft in ipairs(Config.disable.ft) do
      if ft == "autovimtest_disabled" then table.remove(Config.disable.ft, i) break end
    end
    vim.api.nvim_buf_delete(vim.g.autovim_disabled_buf, { force = true })
  ]])

  -- Macro recording: guard must not repair mid-macro.
  lua([[
    vim.api.nvim_set_current_buf(1)
    vim.fn.setreg("q", "")
    vim.cmd.normal("qq")
  ]])
  settle(50)
  local macro_active = lua_str([[ (vim.fn.reg_recording() ~= "") ]])
  break_trigger()
  local rep_macro = lua_str([[
    (function()
      local g = require("utils.leader_guard")
      local rep = g.repair()
      return { repaired = rep.repaired, healthy = rep.healthy, reason = rep.reason }
    end)()
  ]])
  ok("macro recording active", macro_active == true)
  ok("no repair during macro recording", rep_macro.repaired == false, vim.json.encode(rep_macro))
  lua([[ vim.cmd.normal("q") ]])
  -- which-key puts its own trigger back a moment after a recording ends. A repair asked for just
  -- then finds the trigger there and has nothing to rebuild, which is right, and is not what this
  -- cell is about. So that moment is let pass, and the trigger is broken once more with nothing
  -- recording: the repair below is then the one thing that can bring it back.
  vim.wait(1000, function()
    return lua_str([[ require("utils.leader_guard").check().healthy ]]) == true
  end, 20)
  settle(150)
  break_trigger()
  local rep_after = lua_str([[
    (function()
      local rep = require("utils.leader_guard").repair()
      return { repaired = rep.repaired, healthy = rep.healthy, reason = rep.reason }
    end)()
  ]])
  ok("repair proceeds after recording ends", rep_after.repaired == true and rep_after.healthy == true, vim.json.encode(rep_after))
end

-- ── [4] coalescing & idempotence ──────────────────────────────────────────
do
  io.stdout:write("[4] coalescing and idempotence\n")
  boot_child()
  -- A burst of boundary events: still exactly one trigger, no churn.
  lua([[
    for _ = 1, 20 do
      vim.api.nvim_exec_autocmds("WinEnter", {})
      vim.api.nvim_exec_autocmds("BufEnter", { buffer = 0 })
    end
  ]])
  settle(150)
  ok("event burst leaves healthy trigger (coalesced, no churn)", trigger_count() == 1, trigger_count())
  ok("no stuck pending flag", lua_str([[ require("utils.leader_guard")._state().check_pending ]]) == false)
  -- Idempotent repair on a healthy buffer: no change, no error.
  local rep4 = lua_str([[
    (function()
      local g = require("utils.leader_guard")
      local rep = g.repair()
      return { repaired = rep.repaired, healthy = rep.healthy, reason = rep.reason }
    end)()
  ]])
  ok("repair on healthy buffer is a no-op", rep4.repaired == false and rep4.healthy == true, vim.json.encode(rep4))
end

-- ── [5] negative controls (the suite must discriminate) ────────────────────
do
  io.stdout:write("[5] negative controls\n")
  boot_child()
  break_trigger()

  -- Control A: stub out the repair core; the guard must then FAIL to
  -- recover, proving the [2] assertions test the real recovery path.
  -- A fresh child is booted afterwards so the stub never leaks.
  lua([[ vim.g.autovim_leader_guard = 0 ]]) -- disable boundary machinery first
  lua([[
    local compat = require("utils.wk_compat")
    compat.rebuild_mode = function(buf, mode) return false, "stubbed" end
    local g = require("utils.leader_guard")
    local rep = g.repair()
    vim.g.autovim_test_negctl = rep
  ]])
  local ctl = lua_str("vim.g.autovim_test_negctl")
  ok(
    "control A: with repair stubbed, recovery fails (suite discriminates)",
    ctl.repaired == false and ctl.healthy == false,
    vim.json.encode(ctl)
  )

  -- Fresh child: real modules restored.
  boot_child()
  break_trigger()

  -- Control C: the registry-only predicate variant. Under the detached
  -- break shape the registry is honest (no entry), so a registry-only
  -- health check here reports the buffer healthy by ABSENCE of a claim —
  -- the point is it cannot distinguish; the real predicate inspects
  -- mappings. Show the complementary external-deletion shape too: the
  -- registry claims presence while the trigger is really gone.
  local reg_only = lua_str([[
    (function()
      local T = require("which-key.triggers")
      local b = vim.api.nvim_get_current_buf()
      local claimed = T.has({ buf = b, mode = "n", keys = "<Space>" })
      -- external-deletion shape on a healthy trigger: registry lies
      local b2_claimed, b2_actual
      local B = require("which-key.buf")
      B.clear({ buf = b, mode = "n" })
      B.get({ buf = b, mode = "n" })
      vim.wait(50, function() return false end, 10)
      pcall(vim.keymap.del, "n", " ", { buffer = b })
      b2_claimed = T.has({ buf = b, mode = "n", keys = "<Space>" })
      for _, m in ipairs(vim.api.nvim_buf_get_keymap(b, "n")) do
        if m.lhs == " " or m.lhs == "<Space>" then b2_actual = true end
      end
      return { claimed = claimed, b2_claimed = b2_claimed, b2_actual = b2_actual }
    end)()
  ]])
  settle(100)
  ok(
    "control C: registry claims present while trigger really gone (external-deletion shape)",
    reg_only.b2_claimed == true and reg_only.b2_actual ~= true,
    vim.json.encode(reg_only)
  )

  -- Real recovery still works after all of the above (same child).
  local rep5 = lua_str([[
    (function()
      local rep = require("utils.leader_guard").repair()
      return { repaired = rep.repaired, healthy = rep.healthy }
    end)()
  ]])
  ok(
    "control D: real repair still recovers after controls",
    rep5.repaired == true and rep5.healthy == true,
    vim.json.encode(rep5)
  )
end

-- ── [6] the blocked-repair deadlock (2026-09-10) ──────────────────────────
-- The guard stood down for "which-key interaction or macro active" — one string
-- covering a user recording a macro AND a which-key State object orphaned with
-- no window. The orphan never ends by itself, so the guard reported BROKEN on
-- every idle tick and refused to rebuild: escape needed hand-typed Lua.
--
-- Section [3] already pins that a REAL macro recording is respected. This
-- section pins the other half: the orphan is reaped, the causes are told apart
-- by name, and the operator has a forced way through.
do
  boot_child()
  restore_from_broken()

  -- Construct an orphaned State: set, no window, aged past which-key's timing.
  -- `interaction_reason` reads only `.started` and `View.valid()`, so a minimal
  -- object is the honest fixture — and its shape is asserted, not assumed.
  local function orphan_state(age_ms)
    return lua_str(string.format(
      [[
      (function()
        local uv = vim.uv or vim.loop
        local S = require("which-key.state")
        S.state = { mode = require("which-key.buf").get({ mode = "n" }), node = nil,
                    filter = {}, started = uv.hrtime() / 1e6 - %d, show = false }
        local V = require("which-key.view")
        return { set = S.state ~= nil, window = V.valid() == true }
      end)()
    ]],
      age_ms
    ))
  end

  local fresh = orphan_state(0)
  ok("[6] fixture: State set with no window", fresh.set == true and fresh.window == false, vim.json.encode(fresh))
  local live = lua_str([[
    (function() local c, d = require("utils.wk_compat").interaction_reason(); return { cause = c, detail = d } end)()
  ]])
  ok("[6] *** a young stateless-window interaction is LIVE (not reaped) ***", live.cause == "state-live", vim.json.encode(live))

  orphan_state(30000)
  local orphaned = lua_str([[
    (function() local c, d = require("utils.wk_compat").interaction_reason(); return { cause = c, detail = d } end)()
  ]])
  ok(
    "[6] *** the same object, aged, is ORPHANED ***",
    orphaned.cause == "state-orphaned" and tostring(orphaned.detail):find("no window") ~= nil,
    vim.json.encode(orphaned)
  )
  ok("[6] *** and an orphan is not an active interaction ***",
    lua_str([[require("utils.wk_compat").interaction_active()]]) == false)

  -- AN UNOBSERVABLE WINDOW IS NOT AN ABSENT ONE. The first version of the
  -- validity hardening collapsed "could not ask" into "no window", so a
  -- `View.valid()` that raised sent every aged State to the age classifier and
  -- let the AUTOMATIC path reap it without popup absence ever being
  -- established — a blind instrument reporting the class it cannot see as the
  -- one that gets acted on (lector, PR #18 r1). Three surfaces, one demand:
  -- never throw, never become auto-reapable.
  for _, broken in ipairs({
    { name = "a throwing valid()", code = [[V.valid = function() error("boom") end]] },
    { name = "a non-function valid", code = [[V.valid = "nope"]] },
    { name = "a missing view module", code = [[package.loaded["which-key.view"] = 42]] },
  }) do
    orphan_state(30000)
    local blind = lua_str(string.format(
      [[
      (function()
        local V = require("which-key.view")
        local real_valid, real_mod = V.valid, package.loaded["which-key.view"]
        %s
        local okc, cause, detail = pcall(require("utils.wk_compat").interaction_reason)
        local active = require("utils.wk_compat").interaction_active()
        package.loaded["which-key.view"] = real_mod
        V.valid = real_valid
        return { threw = not okc, cause = okc and cause or tostring(cause), detail = detail, active = active }
      end)()
    ]],
      broken.code
    ))
    ok(
      ("[6] *** %s does not throw ***"):format(broken.name),
      blind.threw == false,
      vim.json.encode(blind)
    )
    ok(
      ("[6] *** %s is UNKNOWN, never auto-reapable ***"):format(broken.name),
      blind.cause == "state-live" and blind.active == true,
      vim.json.encode(blind)
    )
  end
  lua([[require("utils.wk_compat").reap_state()]])

  -- And the automatic path stands down on that unknown, rather than reaping.
  break_trigger()
  orphan_state(30000)
  local blind_repair = lua_str([[
    (function()
      local V = require("which-key.view")
      local real = V.valid
      V.valid = function() error("boom") end
      local rep = require("utils.leader_guard").repair()
      V.valid = real
      return { repaired = rep.repaired, reason = rep.reason,
               state = require("which-key.state").state ~= nil }
    end)()
  ]])
  ok(
    "[6] *** automatic repair does NOT reap a state whose window it cannot see ***",
    blind_repair.repaired == false and blind_repair.state == true
      and tostring(blind_repair.reason):find("window validity unavailable", 1, true) ~= nil,
    vim.json.encode(blind_repair)
  )
  -- The operator still gets through: force does not depend on the observation.
  local blind_forced = lua_str([[
    (function()
      local V = require("which-key.view")
      local real = V.valid
      V.valid = function() error("boom") end
      local rep = require("utils.leader_guard").repair(nil, { force = true })
      V.valid = real
      return { healthy = rep.healthy, state = require("which-key.state").state ~= nil }
    end)()
  ]])
  ok(
    "[6] *** but the forced path still clears it ***",
    blind_forced.healthy == true and blind_forced.state == false,
    vim.json.encode(blind_forced)
  )

  -- THE DEADLOCK: trigger genuinely gone AND an orphaned State latched.
  break_trigger()
  orphan_state(30000)
  ok("[6] fixture: trigger really gone", trigger_count() == 0, trigger_count())
  local deadlocked = lua_str([[
    (function()
      local rep = require("utils.leader_guard").repair()
      return { repaired = rep.repaired, healthy = rep.healthy, reason = rep.reason, cleared = rep.cleared }
    end)()
  ]])
  ok(
    "[6] *** the orphan is reaped and the trigger repaired, unattended ***",
    deadlocked.repaired == true and deadlocked.healthy == true,
    vim.json.encode(deadlocked)
  )
  ok(
    "[6] *** and the report says what it cleared ***",
    tostring(deadlocked.cleared):find("orphaned which%-key state") ~= nil,
    vim.json.encode(deadlocked)
  )
  ok("[6] the reaped State is gone, not merely ignored", popup_open() == false)

  -- DISCRIMINATING CONTROL: restore the old one-string predicate and the very
  -- same fixture must go back to refusing. Without this, the assertions above
  -- would pass on a guard that repairs unconditionally.
  break_trigger()
  orphan_state(30000)
  local old_behaviour = lua_str([[
    (function()
      local compat = require("utils.wk_compat")
      local real = compat.interaction_reason
      compat.interaction_reason = function()
        -- the pre-fix semantics: State.state ~= nil means "active", full stop
        local S = require("which-key.state")
        if S.state ~= nil then return "popup-open" end
        return nil
      end
      local rep = require("utils.leader_guard").repair()
      compat.interaction_reason = real
      return { repaired = rep.repaired, healthy = rep.healthy, reason = rep.reason }
    end)()
  ]])
  ok(
    "[6] *** control: the pre-fix predicate deadlocks on this exact fixture ***",
    old_behaviour.repaired == false and old_behaviour.healthy == false,
    vim.json.encode(old_behaviour)
  )
  lua([[require("utils.wk_compat").reap_state()]])
  restore_from_broken()

  -- Differentiated diagnosis: a recording names its register and the way out.
  lua([[
    vim.api.nvim_set_current_buf(1)
    vim.fn.setreg("z", "")
    vim.cmd.normal("qz")
  ]])
  settle(50)
  break_trigger()
  local macro_rep = lua_str([[
    (function()
      local rep = require("utils.leader_guard").repair()
      return { repaired = rep.repaired, reason = rep.reason }
    end)()
  ]])
  ok(
    "[6] *** a macro recording is named by register, not lumped in ***",
    macro_rep.repaired == false
      and tostring(macro_rep.reason):find("macro recording %(register z%)") ~= nil,
    vim.json.encode(macro_rep)
  )
  ok(
    "[6] *** and the notice says how to get out of it ***",
    tostring(macro_rep.reason):find("AutovimLeaderRepair!", 1, true) ~= nil,
    vim.json.encode(macro_rep)
  )

  -- FORCE, with the recording still latched. This is the load-bearing case:
  -- while a recording is open, which-key's own `Triggers.schedule` refuses to
  -- re-attach, so a rebuild that does not close the macro cannot stick.
  local forced = lua_str([[
    (function()
      local rep = require("utils.leader_guard").repair(nil, { force = true })
      return { repaired = rep.repaired, healthy = rep.healthy, cleared = rep.cleared,
               recording = vim.fn.reg_recording() }
    end)()
  ]])
  settle(100)
  ok(
    "[6] *** forced repair closes the recording and recovers ***",
    forced.healthy == true and forced.recording == "",
    vim.json.encode(forced)
  )
  ok(
    "[6] *** and reports the macro it closed ***",
    tostring(forced.cleared):find("macro recording %(register z%)") ~= nil,
    vim.json.encode(forced)
  )

  -- RepairLeaderKey: reachable three ways, all of them without a mapping.
  local surfaces = lua_str([[
    (function()
      local cmds = vim.api.nvim_get_commands({})
      return {
        module = type(require("utils.leader_guard").RepairLeaderKey) == "function",
        global = type(_G.RepairLeaderKey) == "function",
        command = cmds["RepairLeaderKey"] ~= nil,
        bang_check = cmds["AutovimLeaderCheck"] and cmds["AutovimLeaderCheck"].bang == true,
        bang_repair = cmds["AutovimLeaderRepair"] and cmds["AutovimLeaderRepair"].bang == true,
      }
    end)()
  ]])
  ok("[6] *** RepairLeaderKey exists as a module method ***", surfaces.module == true, vim.json.encode(surfaces))
  ok("[6] *** …as :lua RepairLeaderKey() ***", surfaces.global == true, vim.json.encode(surfaces))
  ok("[6] *** …and as :RepairLeaderKey ***", surfaces.command == true, vim.json.encode(surfaces))
  ok(
    "[6] the repair commands take a bang",
    surfaces.bang_check == true and surfaces.bang_repair == true,
    vim.json.encode(surfaces)
  )

  -- The whole incident state at once — latched recording AND orphaned state AND
  -- a missing trigger — cleared by the one call the operator has to remember.
  restore_from_broken()
  lua([[
    vim.api.nvim_set_current_buf(1)
    vim.fn.setreg("q", "")
    vim.cmd.normal("qq")
  ]])
  settle(50)
  break_trigger()
  orphan_state(30000)
  local rlk = lua_str([[
    (function()
      local rep = _G.RepairLeaderKey()
      return { healthy = rep.healthy, recording = vim.fn.reg_recording(),
               state = require("which-key.state").state ~= nil, cleared = rep.cleared }
    end)()
  ]])
  settle(100)
  ok(
    "[6] *** RepairLeaderKey recovers the full incident state in one call ***",
    rlk.healthy == true and rlk.recording == "" and rlk.state == false,
    vim.json.encode(rlk)
  )

  -- And a real action fires again afterwards, through actual input keys — the
  -- only proof that the popup path works, not just that a mapping exists.
  local before = fired()
  input(" ac")
  settle(300)
  ok("[6] *** a leader action fires after RepairLeaderKey ***", fired() == before + 1,
    ("%s -> %s"):format(tostring(before), tostring(fired())))

  -- THE ADVERTISED SURFACE, DRIVEN. Everything above reaches the recovery
  -- through Lua; the cell that mentions `:RepairLeaderKey` only proves the Ex
  -- command is REGISTERED. Registration is not execution — a command whose
  -- callback was wired to the wrong function, or which dropped the force flag,
  -- would pass that cell and fail the operator in the incident. ADR-0091's
  -- amendment authorizes the synthetic `q` at exactly this boundary, so this is
  -- where it gets pinned (lector, PR #18 r0).
  restore_from_broken()
  lua([[
    vim.api.nvim_set_current_buf(1)
    vim.fn.setreg("w", "")
    vim.cmd.normal("qw")
  ]])
  settle(50)
  break_trigger()
  orphan_state(30000)
  local pre_cmd = lua_str([[
    (function()
      return { recording = vim.fn.reg_recording(), state = require("which-key.state").state ~= nil }
    end)()
  ]])
  ok(
    "[6] fixture: recording latched and state orphaned before the Ex command",
    pre_cmd.recording == "w" and pre_cmd.state == true and trigger_count() == 0,
    vim.json.encode(pre_cmd) .. " triggers=" .. tostring(trigger_count())
  )
  local via_cmd = lua_str([[
    (function()
      vim.cmd("RepairLeaderKey")
      return {
        recording = vim.fn.reg_recording(),
        state = require("which-key.state").state ~= nil,
        healthy = require("utils.leader_guard").check().healthy,
      }
    end)()
  ]])
  settle(150)
  ok(
    "[6] *** :RepairLeaderKey (the Ex command itself) recovers the trigger ***",
    via_cmd.healthy == true,
    vim.json.encode(via_cmd)
  )
  ok(
    "[6] *** …closing the latched recording, which only the forced path may do ***",
    via_cmd.recording == "",
    vim.json.encode(via_cmd)
  )
  ok("[6] *** …and reaping the orphaned state ***", via_cmd.state == false, vim.json.encode(via_cmd))
  -- The POPUP, not just the action. `<leader>ac` is a real global mapping, so it
  -- fires whether or not the which-key trigger exists — a mutation that wired
  -- `:RepairLeaderKey` to a non-forced repair left the trigger missing and the
  -- action cell still passed. Only a bare `<leader>` that brings up the window
  -- observes the thing this whole change repairs.
  local before_cmd = fired()
  input(" ac")
  settle(300)
  ok(
    "[6] a leader action fires after the Ex command too",
    fired() == before_cmd + 1,
    ("%s -> %s"):format(tostring(before_cmd), tostring(fired()))
  )
  input(" ")
  settle(300)
  local popup = lua_str([[
    (function()
      local V = require("which-key.view")
      return { window = V.valid() == true, triggers = (function()
        local n = 0
        for _, m in ipairs(vim.api.nvim_buf_get_keymap(0, "n")) do
          if (m.desc or ""):find("which-key-trigger", 1, true) then n = n + 1 end
        end
        return n
      end)() }
    end)()
  ]])
  input("<Esc>")
  settle(100)
  ok(
    "[6] *** bare <leader> opens the popup after the Ex command (the trigger is real) ***",
    popup.window == true and popup.triggers > 0,
    vim.json.encode(popup)
  )
end

-- ── [7] the rebuild reason is the real one ────────────────────────────────
-- `rebuild_mode` returned `with_internals(...) or false, "which-key internals
-- unavailable"`. `f() or false` truncates f() to one value, so the inner reason
-- was dropped and that literal was the reason for EVERY outcome — including
-- success, and including causes that prove the internals WERE available. Every
-- "repair failed: which-key internals unavailable" in the wild was unattributed.
do
  boot_child()
  restore_from_broken()

  local success = lua_str([[
    (function()
      local repaired, reason = require("utils.wk_compat").rebuild_mode(vim.api.nvim_get_current_buf(), "n")
      return { repaired = repaired, reason = reason }
    end)()
  ]])
  ok(
    "[7] *** a successful rebuild reports no failure reason ***",
    success.repaired == true and (success.reason == nil or success.reason == vim.NIL),
    vim.json.encode(success)
  )

  -- BUFFER-LOCAL, deliberately. A global `<leader>` mapping loses to the
  -- buffer-local which-key trigger under Vim's own resolution order, so with a
  -- healthy trigger in place `has_competing_mapping` correctly reports false
  -- and the rebuild proceeds — the first version of this cell asserted a
  -- refusal that the design does not (and should not) produce. The real
  -- "user owns leader here" shape is a buffer-local mapping.
  local competing = lua_str([[
    (function()
      vim.keymap.set("n", "<leader>", "<cmd>echo 'mine'<cr>", { buffer = 0, desc = "User owned" })
      local compat = require("utils.wk_compat")
      local buf = vim.api.nvim_get_current_buf()
      local owned = compat.has_competing_mapping(buf, "n", " ")
      local repaired, reason = compat.rebuild_mode(buf, "n")
      vim.keymap.del("n", "<leader>", { buffer = 0 })
      return { repaired = repaired, reason = reason, owned = owned }
    end)()
  ]])
  ok("[7] fixture: the user's mapping really owns leader", competing.owned == true, vim.json.encode(competing))
  ok(
    "[7] *** a competing mapping is named as the cause, not the internals ***",
    competing.repaired == false and competing.reason == "competing mapping present",
    vim.json.encode(competing)
  )

  local invalid = lua_str([[
    (function()
      local b = vim.api.nvim_create_buf(false, true)
      vim.api.nvim_buf_delete(b, { force = true })
      local repaired, reason = require("utils.wk_compat").rebuild_mode(b, "n")
      return { repaired = repaired, reason = reason }
    end)()
  ]])
  ok(
    "[7] an invalid buffer is named as the cause",
    invalid.repaired == false and invalid.reason == "buffer invalid",
    vim.json.encode(invalid)
  )

  -- The string is still used where it is TRUE: internals genuinely absent.
  local absent = lua_str([[
    (function()
      local compat = require("utils.wk_compat")
      local real = compat.available
      compat.available = function() return false end
      local repaired, reason = compat.rebuild_mode(vim.api.nvim_get_current_buf(), "n")
      compat.available = real
      return { repaired = repaired, reason = reason }
    end)()
  ]])
  ok(
    "[7] *** and it still reports unavailable internals when they ARE unavailable ***",
    absent.repaired == false and absent.reason == "which-key internals unavailable",
    vim.json.encode(absent)
  )
end

-- ── teardown & summary ────────────────────────────────────────────────────
vim.fn.jobstop(child)
io.stdout:write(string.format("%d passed, %d failed\n", pass_count, fail_count))
if fail_count > 0 then
  os.exit(1)
end
os.exit(0)
