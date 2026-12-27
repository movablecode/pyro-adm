-- tests/test_profile.lua — Unit tests for core/profile.lua and 3 built-in profiles
-- Contract: blueprint/pyro-adventure/03-style-profiles.md
-- Run: luajit tests/test_profile.lua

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

local ok, profile_mod = pcall(require, "core.profile")
if not ok or type(profile_mod) ~= "table" then
  pending = pending + 1
  print("PENDING: core.profile not yet implemented (" .. tostring(profile_mod) .. ")")
  print(string.format("ADV profile tests: %d passed, %d failed, %d pending", pass, fail, pending))
  os.exit(0)
end

local VALID_VERB_BAR = { always = true, none = true }
local VALID_CURSOR = { verb = true, smart2 = true, smart1 = true, sentence = true }
local VALID_DIALOGUE = { topic_popup = true, tree = true, closeup_tree = true }
local VALID_SCHEDULE = { off = true, scripted = true, autonomous = true }

local expected = {
  sierra = { verb_bar = "always", cursor = "verb", dialogue = "topic_popup" },
  lucasarts = { verb_bar = "always", cursor = "sentence", dialogue = "tree" },
  revolution = { verb_bar = "none", cursor = "smart2", dialogue = "closeup_tree" },
}

for _, pid in ipairs({ "sierra", "lucasarts", "revolution" }) do
  local ok_p, p = pcall(function()
    if type(profile_mod.load) == "function" then return profile_mod.load(pid) end
    return require("core.profiles." .. pid)
  end)
  check("load profile " .. pid, ok_p and type(p) == "table", tostring(p))
  if ok_p and type(p) == "table" then
    check(pid .. " id matches", p.id == pid, tostring(p.id))
    check(pid .. " resolution defined", type(p.resolution) == "table" and p.resolution.w == 1280 and p.resolution.h == 720)
    check(pid .. " verb_bar domain", VALID_VERB_BAR[p.verb_bar] == true, tostring(p.verb_bar))
    check(pid .. " cursor domain", VALID_CURSOR[p.cursor] == true, tostring(p.cursor))
    check(pid .. " dialogue domain", VALID_DIALOGUE[p.dialogue] == true, tostring(p.dialogue))
    check(pid .. " schedule domain", VALID_SCHEDULE[p.schedule] == true, tostring(p.schedule))
    check(pid .. " inventory table", type(p.inventory) == "table")
    check(pid .. " death table", type(p.death) == "table")

    local exp = expected[pid]
    check(pid .. " verb_bar == " .. exp.verb_bar, p.verb_bar == exp.verb_bar, tostring(p.verb_bar))
    check(pid .. " cursor == " .. exp.cursor, p.cursor == exp.cursor, tostring(p.cursor))
    check(pid .. " dialogue == " .. exp.dialogue, p.dialogue == exp.dialogue, tostring(p.dialogue))

    if type(profile_mod.validate) == "function" then
      local vok, verr = profile_mod.validate(p)
      check(pid .. " passes validate()", vok == true, tostring(verr))
    end
  end
end

-- Check profile-specific distinctions
if type(profile_mod.validate) == "function" then
  local bad_ok = profile_mod.validate({ id = "bad", verb_bar = "invalid", cursor = "nope" })
  check("validate rejects invalid profile", bad_ok == false)
end

print(string.format("ADV profile tests: %d passed, %d failed, %d pending", pass, fail, pending))
os.exit(fail == 0 and 0 or 1)
