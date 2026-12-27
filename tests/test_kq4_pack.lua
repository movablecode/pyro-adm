-- tests/test_kq4_pack.lua — Verification test for packs/kq4 proof pack
-- Tests: boot, room move, dialogue, scene, save roundtrip, validate.lua
-- Run: luajit tests/test_kq4_pack.lua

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

local pf = io.open("packs/kq4/pack.lua", "rb")
if not pf then
  pending = pending + 1
  print("PENDING: packs/kq4/pack.lua not yet created by agy2")
  print(string.format("ADV kq4 pack tests: %d passed, %d failed, %d pending", pass, fail, pending))
  os.exit(0)
end
pf:close()

local rt = require("core.runtime")
local prof_mod = require("core.profile")
local dlg_mod = require("core.dialogue")
local scene_mod = require("core.scene")
local save_mod = require("core.save")

-- 1. Load & boot packs/kq4 under sierra profile
local pack, perr = rt.load_pack("packs/kq4", { profile = "sierra" })
check("kq4 load_pack succeeds", pack ~= nil, tostring(perr))
if pack then
  check("kq4 pack id == kq4", pack.id == "kq4", tostring(pack.id))
  local prof, prerr = prof_mod.load(pack.profile or "sierra")
  check("kq4 profile loads", prof ~= nil and prof.id == "sierra", tostring(prerr))
  local st = rt.new_state(pack, prof)
  check("kq4 starts in start_room", st.room_id == pack.start_room, tostring(st.room_id))

  -- Room count >= 3
  local room_count = 0
  local other_room = nil
  for rid in pairs(pack.data.rooms or {}) do
    room_count = room_count + 1
    if rid ~= st.room_id and not other_room then other_room = rid end
  end
  check("kq4 has >= 3 rooms", room_count >= 3, tostring(room_count))

  -- 2. Room move once
  if other_room then
    check("kq4 goto_room " .. other_room, rt.goto_room(st, other_room) == true and st.room_id == other_room)
  end

  -- 3. Dialogue once (tree or topic)
  local did_dlg = false
  if pack.data.topics and pack.data.topics[1] then
    local npc = pack.data.topics[1].npc
    local dok = dlg_mod.start(st, npc)
    check("kq4 topic dialogue starts for " .. tostring(npc), dok == true and st.dialogue ~= nil)
    dlg_mod.close(st)
    did_dlg = true
  end
  if not did_dlg and pack.data.dialogue_trees then
    for node_id in pairs(pack.data.dialogue_trees) do
      local dok = dlg_mod.start_tree(st, node_id)
      check("kq4 tree dialogue starts at " .. tostring(node_id), dok == true and st.dialogue ~= nil)
      dlg_mod.close(st)
      did_dlg = true
      break
    end
  end
  check("kq4 performed at least 1 dialogue", did_dlg == true)

  -- 4. Scene once
  local first_scene = nil
  for sid in pairs(pack.data.scenes or {}) do first_scene = sid; break end
  check("kq4 has >= 1 scene", first_scene ~= nil)
  if first_scene then
    check("kq4 scene starts: " .. first_scene, scene_mod.start(st, first_scene) == true and scene_mod.is_active(st))
    scene_mod.advance(st)
    scene_mod.skip(st)
  end

  -- 5. Save roundtrip
  local raw = save_mod.serialize(st)
  local data, derr = save_mod.deserialize(raw)
  check("kq4 save roundtrip", data ~= nil and data.pack_id == "kq4", tostring(derr))
end

-- 6. validate.lua check
local rc = os.execute("luajit tools/validate.lua packs/kq4")
check("validate.lua passes on packs/kq4", rc == 0 or rc == true, "rc=" .. tostring(rc))

print(string.format("ADV kq4 pack tests: %d passed, %d failed, %d pending", pass, fail, pending))
os.exit(fail == 0 and 0 or 1)
