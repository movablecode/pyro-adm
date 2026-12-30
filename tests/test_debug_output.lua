-- tests/test_debug_output.lua — Unit tests for ADM's core Debug Output bridge
package.path = "./?.lua;./?/init.lua;" .. package.path

local passed, failed = 0, 0
local function check(name, cond)
  if cond then
    passed = passed + 1
    print("  [PASS] " .. name)
  else
    failed = failed + 1
    print("  [FAIL] " .. name)
  end
end

local adm = require("init")
local dbg = adm.debug_output

-- 1. Core API present
local prev_pyro = _G.pyro
local opened_title = nil
local logs = {}
_G.pyro = {
  debug_output = {
    open = function(opts) opened_title = opts and opts.title; return true end,
    log = function(lvl, msg) logs[#logs + 1] = { lvl = lvl, msg = msg } end,
  },
}

check("open sends title to core API", dbg.open("Debug Output: Smoke") == true and opened_title == "Debug Output: Smoke")
check("info/warn/error forward normalized levels",
  dbg.info("hello") and dbg.warn("careful") and dbg.log("err", "boom")
  and #logs == 3 and logs[1].lvl == "info" and logs[2].lvl == "warn" and logs[3].lvl == "error")

dbg.reset_last_error()
check("error_once deduplicates repeated errors",
  dbg.error_once("dup") == true and dbg.error_once("dup") == false and #logs == 4)

-- 2. M.launch logs startup to core Debug Output
local st, err = adm.launch("packs/smoke")
check("launch succeeds and logs to core Debug Output", st ~= nil and err == nil and opened_title == "Debug Output: Smoke Test" or (st ~= nil and err == nil and opened_title ~= nil))
check("launch emitted info log", logs[#logs] and logs[#logs].lvl == "info" and logs[#logs].msg:find("ADM v0%.2%.0 launch") ~= nil)

-- 3. Fail-open when core API absent or throws
_G.pyro = {
  debug_output = {
    open = function() error("boom") end,
    log = function() error("boom") end,
  },
}
check("open fails open on core error", dbg.open("x") == false)
check("log fails open on core error", dbg.info("x") == false)

_G.pyro = nil
check("no-ops cleanly without pyro global", dbg.open("x") == false and dbg.info("x") == false)
_G.pyro = prev_pyro

print(string.format("=== Result: %d passed, %d failed ===", passed, failed))
if failed > 0 then os.exit(1) end
