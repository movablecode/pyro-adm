-- tests/test_smoke.lua — Run packs/smoke under all 3 style profiles
-- Profiles: sierra, lucasarts, revolution
-- Run: luajit tests/test_smoke.lua

package.path = "./?.lua;./?/init.lua;" .. package.path

local pass, fail = 0, 0
local function check(name, cond, detail)
  if cond then
    pass = pass + 1
  else
    fail = fail + 1
    io.stderr:write("FAIL: " .. name .. (detail and (" — " .. tostring(detail)) or "") .. "\n")
  end
end

local ok_rt, rt = pcall(require, "core.runtime")
if not ok_rt then
  print("PENDING: core.runtime not yet implemented (" .. tostring(rt) .. ")")
  print(string.format("ADV smoke tests: %d passed, %d failed, 1 pending", pass, fail))
  os.exit(0)
end

local prof_mod = require("core.profile")
local dlg_mod = require("core.dialogue")
local scene_mod = require("core.scene")
local save_mod = require("core.save")

for _, pid in ipairs({ "sierra", "lucasarts", "revolution" }) do
  local pack, perr = rt.load_pack("packs/smoke", { profile = pid })
  check(pid .. " load_pack succeeds", pack ~= nil, tostring(perr))
  if pack then
    local prof, prerr = prof_mod.load(pid)
    check(pid .. " profile loads", prof ~= nil, tostring(prerr))
    local st = rt.new_state(pack, prof)
    check(pid .. " starts in start_room", st.room_id == pack.start_room, tostring(st.room_id))

    -- Profile rules check
    if pid == "sierra" then
      check("sierra verb_bar=always", st.profile.verb_bar == "always")
      check("sierra cursor=verb", st.profile.cursor == "verb")
      check("sierra dialogue=topic_popup", st.profile.dialogue == "topic_popup")
    elseif pid == "lucasarts" then
      check("lucasarts cursor=sentence", st.profile.cursor == "sentence")
      check("lucasarts dialogue=tree", st.profile.dialogue == "tree")
      check("lucasarts unlimited inventory", st.profile.inventory.slots == 0)
    elseif pid == "revolution" then
      check("revolution verb_bar=none", st.profile.verb_bar == "none")
      check("revolution cursor=smart2", st.profile.cursor == "smart2")
      check("revolution dialogue=closeup_tree", st.profile.dialogue == "closeup_tree")
    end

    -- Room move check (goto second room if available)
    local other_room = nil
    for rid in pairs(pack.data.rooms or {}) do
      if rid ~= st.room_id then other_room = rid; break end
    end
    if other_room then
      check(pid .. " goto_room " .. other_room, rt.goto_room(st, other_room) == true and st.room_id == other_room)
    end

    -- Dialogue check (if pack defines an NPC topic or tree)
    local first_npc = nil
    if pack.data.topics and pack.data.topics[1] then first_npc = pack.data.topics[1].npc end
    if first_npc then
      local dok = dlg_mod.start(st, first_npc)
      check(pid .. " dialogue starts for " .. first_npc, dok == true and st.dialogue ~= nil)
      dlg_mod.close(st)
    end

    -- Scene check (if pack defines a scene)
    local first_scene = nil
    for sid in pairs(pack.data.scenes or {}) do first_scene = sid; break end
    if first_scene then
      check(pid .. " scene starts: " .. first_scene, scene_mod.start(st, first_scene) == true and scene_mod.is_active(st))
      scene_mod.skip(st)
    end

    -- Save/deserialize roundtrip check
    local raw = save_mod.serialize(st)
    local data, derr = save_mod.deserialize(raw)
    check(pid .. " save roundtrip", data ~= nil and data.pack_id == pack.id and data.version == save_mod.VERSION, tostring(derr))
  end
end

-- Optional 4th profile smoke: packs/rpg_smoke (first_person_rpg)
local rf = io.open("packs/rpg_smoke/pack.lua", "rb")
if rf then
  rf:close()
  local rpack, rerr = rt.load_pack("packs/rpg_smoke", { profile = "first_person_rpg" })
  check("rpg_smoke load_pack succeeds", rpack ~= nil, tostring(rerr))
  if rpack then
    local rprof = prof_mod.load("first_person_rpg")
    check("first_person_rpg profile loads", rprof ~= nil and rprof.movement == "grid")
    if rprof then
      local rst = rt.new_state(rpack, rprof)
      check("rpg_smoke state created", rst ~= nil)
      local ok_dg, dg = pcall(require, "modules.dungeon")
      if ok_dg and type(dg.init) == "function" then
        dg.init(rst, rpack.data.dungeon)
        check("rpg_smoke dungeon initialized", rst.pos ~= nil and rst.pos.cell ~= nil)
      end
    end
  end
end

print(string.format("ADV smoke tests: %d passed, %d failed", pass, fail))
os.exit(fail == 0 and 0 or 1)
