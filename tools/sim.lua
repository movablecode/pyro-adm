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
print("SIM DONE")
