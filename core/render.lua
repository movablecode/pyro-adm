-- core/render.lua — Profile-aware declarative frame builder & px renderer (logical 1280x720)

local runtime = require("core.runtime")
local inventory_mod = require("core.inventory")

local M = {}
M.LOGICAL_W = 1280
M.LOGICAL_H = 720

function M.build_frame(st)
  local prof = st.profile or {}
  local res = prof.resolution or { w = M.LOGICAL_W, h = M.LOGICAL_H }
  local frame = {
    mode = st.mode or "room",
    resolution = { w = res.w, h = res.h },
    profile_id = prof.id or "sierra",
    commands = {},
    verb_bar = { visible = (prof.verb_bar == "always"), verbs = prof.verbs or {}, selected = st.selected_verb },
    inventory_bar = {
      visible = not (prof.inventory and prof.inventory.auto_hide),
      style = (prof.inventory and prof.inventory.style) or "grid",
      slots = (prof.inventory and prof.inventory.slots) or 0,
      items = inventory_mod.list(st),
    },
    tooltip = (prof.tooltip_names and st.hover_target and st.hover_target.label) or nil,
    chapter_card = (prof.chapter_cards and st.chapter_card) or nil,
    closeup_panel = prof.closeup_panel == true,
  }

  if st.mode == "scene" and st.scene then
    local sc = st.scene
    local cur_f = sc.frames and sc.frames[sc.frame_index]
    local lid = (sc.lines and sc.lines[sc.line_index]) or sc.prompt
    local full_text = lid and runtime.text(st, lid) or ""
    local shown = full_text
    if sc.text_style and sc.text_style.typewriter > 0 and not sc.typewriter_done then
      shown = full_text:sub(1, math.floor(sc.typed_chars or 0))
    end
    frame.verb_bar.visible = false
    frame.inventory_bar.visible = false
    frame.scene = {
      id = sc.id,
      kind = sc.kind,
      image = cur_f and cur_f.image or nil,
      fade = sc.fade or 0,
      text = shown,
      band = sc.text_style and sc.text_style.band ~= false,
      align = (sc.text_style and sc.text_style.align) or "center",
      choices = sc.choices,
      skippable = sc.skippable,
    }
    if cur_f and cur_f.image then
      frame.commands[#frame.commands + 1] = { op = "image", path = cur_f.image, x = 0, y = 0, w = res.w, h = res.h }
    end
    if shown ~= "" then
      if frame.scene.band then
        frame.commands[#frame.commands + 1] = { op = "rect", x = 0, y = res.h - 140, w = res.w, h = 140, color = "#000000b0" }
      end
      frame.commands[#frame.commands + 1] = { op = "text", text = shown, x = 60, y = res.h - 108, w = res.w - 120, align = frame.scene.align }
    end
    return frame
  end

  if st.mode == "combat" and st.combat then
    local dg = st.pack and st.pack.data and st.pack.data.dungeon
    local cell = (dg and dg.cells and st.pos) and dg.cells[st.pos.cell] or nil
    frame.bg = cell and cell.image or nil
    frame.combat = {
      encounter_id = st.combat.encounter_id,
      turn = st.combat.turn,
      status = st.combat.status,
      enemies = st.combat.enemies,
      party = st.party and st.party.members or {},
      commands = { "attack", "spell", "item", "flee" },
    }
    if frame.bg then
      frame.commands[#frame.commands + 1] = { op = "image", path = frame.bg, x = 0, y = 0, w = res.w, h = res.h }
    end
    frame.commands[#frame.commands + 1] = { op = "rect", x = 40, y = res.h - 190, w = res.w - 80, h = 150, color = "#0b1018d8" }
    local en = st.combat.enemies and st.combat.enemies[1]
    if en then
      local label = tostring(en.id) .. " HP " .. tostring(en.hp) .. "/" .. tostring(en.max_hp or en.hp)
      frame.commands[#frame.commands + 1] = { op = "text", text = label, x = 80, y = res.h - 160 }
    end
    frame.commands[#frame.commands + 1] = { op = "text", text = "[1] Attack  [2] Spell  [3] Item  [4] Flee", x = 80, y = res.h - 100 }
    return frame
  end

  local rooms = (st.pack and st.pack.data and st.pack.data.rooms) or {}
  local room = rooms[st.room_id]
  frame.room_id = st.room_id
  frame.bg = room and room.bg or nil
  if not frame.bg and prof.movement == "grid" and st.pos then
    local dg = st.pack and st.pack.data and st.pack.data.dungeon
    local cell = dg and dg.cells and dg.cells[st.pos.cell]
    frame.bg = cell and cell.image or nil
  end
  frame.subtitle = st.subtitle and st.subtitle.text or nil
  frame.dialogue = st.dialogue

  if frame.bg then
    frame.commands[#frame.commands + 1] = { op = "image", path = frame.bg, x = 0, y = 0, w = res.w, h = res.h }
  end
  if frame.verb_bar.visible then
    frame.commands[#frame.commands + 1] = { op = "rect", x = 0, y = res.h - 72, w = res.w, h = 72, color = "#11161ee0" }
  end
  if frame.subtitle and frame.subtitle ~= "" then
    frame.commands[#frame.commands + 1] = { op = "rect", x = 40, y = res.h - 160, w = res.w - 80, h = 70, color = "#000000b0" }
    frame.commands[#frame.commands + 1] = { op = "text", text = frame.subtitle, x = 60, y = res.h - 140, w = res.w - 120, align = "center" }
  end
  if frame.tooltip then
    frame.commands[#frame.commands + 1] = { op = "tooltip", text = frame.tooltip }
  end
  return frame
end

function M.render(st, px)
  local frame = M.build_frame(st)
  if not px then return frame end
  for _, cmd in ipairs(frame.commands) do
    if cmd.op == "image" and type(px.image) == "function" then
      px.image(cmd.path, cmd.x, cmd.y, cmd.w, cmd.h)
    elseif cmd.op == "rect" and type(px.rect) == "function" then
      px.rect(cmd.x, cmd.y, cmd.w, cmd.h, cmd.color)
    elseif cmd.op == "text" and type(px.text) == "function" then
      px.text(cmd.text, cmd.x, cmd.y)
    end
  end
  return frame
end

return M
