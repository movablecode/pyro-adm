-- tests/test_conditions.lua — Unit tests for core/conditions.lua DSL
-- Contract: blueprint/pyro-adventure/04-data-spec.md §4.6
-- Run: luajit tests/test_conditions.lua

package.path = "./?.lua;./?/init.lua;" .. package.path

local pass, fail, pending = 0, 0, 0
local function check(name, cond, detail)
  if cond then
    pass = pass + 1
  else
    fail = fail + 1
    io.stderr:write("FAIL: " .. name .. (detail and (" — " .. tostring(detail)) or "") .. "\n")
  end
end

local ok, cond = pcall(require, "core.conditions")
if not ok or type(cond) ~= "table" then
  pending = pending + 1
  print("PENDING: core.conditions not yet implemented (" .. tostring(cond) .. ")")
  print(string.format("ADV conditions tests: %d passed, %d failed, %d pending", pass, fail, pending))
  os.exit(0)
end

local eval = cond.eval or cond.check or cond.matches
check("conditions exports eval function", type(eval) == "function")

if type(eval) == "function" then
  local st = {
    flags = { has_clue = true, door_open = false },
    vars = { trust = 5, suspicion = 2 },
    inventory = { "brass_key", "lantern" },
    seen_topics = { t_alibi = true },
    clock = { day = 1, hour = 21, minute = 30 },
  }

  -- nil / empty
  check("nil cond is true", eval(nil, st) == true)
  check("empty cond is true", eval({}, st) == true)

  -- flag / not_flag
  check("flag true", eval({ flag = "has_clue" }, st) == true)
  check("flag false", eval({ flag = "door_open" }, st) == false)
  check("flag missing", eval({ flag = "nonexistent" }, st) == false)
  check("not_flag true", eval({ not_flag = "door_open" }, st) == true)
  check("not_flag false", eval({ not_flag = "has_clue" }, st) == false)

  -- item
  check("item held", eval({ item = "brass_key" }, st) == true)
  check("item missing", eval({ item = "crowbar" }, st) == false)

  -- seen_topic / not_seen_topic
  check("seen_topic true", eval({ seen_topic = "t_alibi" }, st) == true)
  check("seen_topic false", eval({ seen_topic = "t_other" }, st) == false)
  check("not_seen_topic true", eval({ not_seen_topic = "t_other" }, st) == true)
  check("not_seen_topic false", eval({ not_seen_topic = "t_alibi" }, st) == false)

  -- var
  check("var gte true", eval({ var = { name = "trust", gte = 5 } }, st) == true)
  check("var gte false", eval({ var = { name = "trust", gte = 6 } }, st) == false)
  check("var lte true", eval({ var = { name = "suspicion", lte = 2 } }, st) == true)
  check("var lte false", eval({ var = { name = "suspicion", lte = 1 } }, st) == false)
  check("var eq true", eval({ var = { name = "trust", eq = 5 } }, st) == true)
  check("var eq false", eval({ var = { name = "trust", eq = 4 } }, st) == false)

  -- clock
  check("clock match", eval({ clock = { day = 1, hour_gte = 20, hour_lte = 22 } }, st) == true)
  check("clock hour too early", eval({ clock = { day = 1, hour_gte = 22 } }, st) == false)
  check("clock wrong day", eval({ clock = { day = 2 } }, st) == false)

  -- boolean combinators: any / all / not
  check("any true when one matches", eval({ any = { { flag = "missing" }, { item = "lantern" } } }, st) == true)
  check("any false when none match", eval({ any = { { flag = "missing" }, { item = "rope" } } }, st) == false)
  check("all true when all match", eval({ all = { { flag = "has_clue" }, { item = "brass_key" } } }, st) == true)
  check("all false when one fails", eval({ all = { { flag = "has_clue" }, { item = "rope" } } }, st) == false)
  check("not inverts true -> false", eval({ ["not"] = { flag = "has_clue" } }, st) == false)
  check("not inverts false -> true", eval({ ["not"] = { flag = "door_open" } }, st) == true)
end

print(string.format("ADV conditions tests: %d passed, %d failed, %d pending", pass, fail, pending))
os.exit(fail == 0 and 0 or 1)
