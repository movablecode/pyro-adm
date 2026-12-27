-- tools/sim.lua — Single-pass smoke simulation log for pyro-adventure
-- Run: luajit tools/sim.lua [pack_dir]

package.path = "./?.lua;./?/init.lua;" .. package.path

local pack_dir = arg[1] or "packs/smoke"
local ok_rt, rt = pcall(require, "core.runtime")
if not ok_rt then
  print("SIM PENDING: core.runtime not yet implemented (" .. tostring(rt) .. ")")
  os.exit(0)
end

local prof_mod = require("core.profile")
local dlg_mod = require("core.dialogue")
local scene_mod = require("core.scene")
local save_mod = require("core.save")

print("SIM START: " .. pack_dir)
for _, pid in ipairs({ "sierra", "lucasarts", "revolution" }) do
  local pack, perr = rt.load_pack(pack_dir, { profile = pid })
  if not pack then
    print(string.format("  [%s] load_pack FAIL: %s", pid, tostring(perr)))
  else
    local prof = prof_mod.load(pid)
    local st = rt.new_state(pack, prof)
    local events = { "boot@" .. tostring(st.room_id) }

    for rid in pairs(pack.data.rooms or {}) do
      if rid ~= st.room_id then
        rt.goto_room(st, rid)
        events[#events + 1] = "goto@" .. rid
        break
      end
    end

    if pack.data.topics and pack.data.topics[1] then
      local npc = pack.data.topics[1].npc
      if dlg_mod.start(st, npc) then
        events[#events + 1] = "dlg(" .. tostring(st.dialogue.mode) .. ")@" .. tostring(npc)
        dlg_mod.close(st)
      end
    end

    for sid in pairs(pack.data.scenes or {}) do
      if scene_mod.start(st, sid) then
        events[#events + 1] = "scene@" .. sid
        scene_mod.skip(st)
        break
      end
    end

    local raw = save_mod.serialize(st)
    local data = save_mod.deserialize(raw)
    events[#events + 1] = "save(v" .. tostring(data and data.version) .. ")"

    print(string.format("  [%s] %s", pid, table.concat(events, " -> ")))
  end
end
-- Optional RPG combat sequence when packs/rpg_smoke exists
local rf = io.open("packs/rpg_smoke/pack.lua", "rb")
if rf then
  rf:close()
  local ok_rpg, rpg_mod = pcall(require, "modules.rpg")
  local ok_cb, cb_mod = pcall(require, "modules.combat")
  local ok_dg, dg_mod = pcall(require, "modules.dungeon")
  if ok_rpg and ok_cb and ok_dg then
    local rpack = rt.load_pack("packs/rpg_smoke", { profile = "first_person_rpg" })
    if rpack then
      local rprof = prof_mod.load("first_person_rpg")
      local rst = rt.new_state(rpack, rprof)
      dg_mod.init(rst)
      rpg_mod.init(rst)
      local enc = rpack.data.encounters and rpack.data.encounters[1]
      local log = { "cell@" .. tostring(rst.pos and rst.pos.cell) }
      if dg_mod.move(rst, "forward") then
        log[#log + 1] = "move@" .. tostring(rst.pos and rst.pos.cell)
      end
      if enc and cb_mod.start(rst, enc.id, { seed = 7 }) then
        local member = rpg_mod.get_member(rst)
        local _, status = cb_mod.command(rst, { type = "attack", actor = member and member.id, target = 1 })
        log[#log + 1] = "combat(" .. tostring(enc.id) .. ")->" .. tostring(status)
      end
      print("  [first_person_rpg] " .. table.concat(log, " -> "))
    else
      print("  [first_person_rpg] load_pack SKIP (profile validation pending)")
    end
  end
end

print("SIM DONE")
