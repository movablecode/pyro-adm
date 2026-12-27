-- core/scene.lua — Fullscreen scene/illustration + narration engine (02-scene-model.md)

local conditions = require("core.conditions")

local M = {}

local function get_scenes(st)
  return (st.pack and st.pack.data and st.pack.data.scenes) or {}
end

local function exec_list(st, actions)
  if not actions or not st._exec_actions then return end
  st._exec_actions(st, actions)
end

local function filter_choices(st, choices)
  if type(choices) ~= "table" then return nil end
  local out = {}
  for _, ch in ipairs(choices) do
    if conditions.eval(ch.cond, st) then
      out[#out + 1] = ch
    end
  end
  return out
end

function M.is_active(st)
  return st ~= nil and st.scene ~= nil
end

function M.current(st)
  return st and st.scene or nil
end

function M.start(st, scene_id)
  local scenes = get_scenes(st)
  local def = scenes[scene_id]
  if not def then
    return false, "unknown_scene:" .. tostring(scene_id)
  end
  local frames = def.frames or {}
  local lines = def.lines or {}
  local style = def.text_style or {}
  local first_frame = frames[1]
  local first_line_id = lines[1] or def.prompt
  local full_len = 0
  if first_line_id and st._get_text then
    full_len = #st._get_text(st, first_line_id)
  end
  local tw = style.typewriter or 0

  st.scene = {
    id = def.id or scene_id,
    kind = def.kind or (st.profile and st.profile.default_scene_kind) or "narration",
    frames = frames,
    frame_index = #frames > 0 and 1 or 0,
    frame_timer = 0,
    fade = (first_frame and first_frame.fade) or 0,
    lines = lines,
    line_index = #lines > 0 and 1 or 0,
    prompt = def.prompt,
    choices = filter_choices(st, def.choices),
    text_style = {
      size = style.size or 22,
      band = style.band ~= false,
      align = style.align or "center",
      typewriter = tw,
    },
    typed_chars = tw > 0 and 0 or full_len,
    typewriter_done = (tw <= 0) or (full_len == 0),
    skippable = def.skippable ~= false,
    show_grade = def.show_grade == true,
    music = def.music,
    ambient = def.ambient,
    chapter_card = def.chapter_card,
    on_end = def.on_end,
    return_room = st.room_id,
  }
  st.mode = "scene"
  return true
end

local function reset_typewriter(st, sc)
  local lid = (sc.lines and sc.lines[sc.line_index]) or sc.prompt
  local full_len = 0
  if lid and st._get_text then
    full_len = #st._get_text(st, lid)
  end
  local tw = sc.text_style and sc.text_style.typewriter or 0
  if tw > 0 and full_len > 0 then
    sc.typed_chars = 0
    sc.typewriter_done = false
  else
    sc.typed_chars = full_len
    sc.typewriter_done = true
  end
end

local function finish_scene(st)
  local sc = st.scene
  if not sc then return false, "no_scene" end
  local on_end = sc.on_end
  local prev_room = sc.return_room
  st.scene = nil
  st.mode = "room"
  if on_end and #on_end > 0 then
    exec_list(st, on_end)
  elseif prev_room then
    st.room_id = prev_room
  end
  return true, "ended"
end

function M.advance(st)
  local sc = st and st.scene
  if not sc then return false, "no_scene" end

  -- If typewriter is still typing, complete the current line first.
  if sc.text_style and sc.text_style.typewriter > 0 and not sc.typewriter_done then
    local lid = (sc.lines and sc.lines[sc.line_index]) or sc.prompt
    if lid and st._get_text then
      sc.typed_chars = #st._get_text(st, lid)
    end
    sc.typewriter_done = true
    return true, "typewriter_completed"
  end

  if sc.kind == "choice" and sc.choices and #sc.choices > 0 then
    return true, "awaiting_choice"
  end

  local more_lines = sc.line_index < #sc.lines
  local more_frames = sc.frame_index < #sc.frames

  if more_lines then
    sc.line_index = sc.line_index + 1
    if more_frames then
      sc.frame_index = sc.frame_index + 1
      sc.frame_timer = 0
      sc.fade = (sc.frames[sc.frame_index] and sc.frames[sc.frame_index].fade) or 0
    end
    reset_typewriter(st, sc)
    return true, "next_line"
  elseif more_frames then
    sc.frame_index = sc.frame_index + 1
    sc.frame_timer = 0
    sc.fade = (sc.frames[sc.frame_index] and sc.frames[sc.frame_index].fade) or 0
    return true, "next_frame"
  end

  return finish_scene(st)
end

function M.tick(st, dt)
  local sc = st and st.scene
  if not sc then return false end
  dt = tonumber(dt) or 0
  if dt <= 0 then return false end

  if sc.fade and sc.fade > 0 then
    sc.fade = math.max(0, sc.fade - dt)
  end

  local tw = sc.text_style and sc.text_style.typewriter or 0
  if tw > 0 and not sc.typewriter_done then
    local lid = (sc.lines and sc.lines[sc.line_index]) or sc.prompt
    local full_len = (lid and st._get_text) and #st._get_text(st, lid) or 0
    sc.typed_chars = math.min(full_len, sc.typed_chars + tw * dt)
    if sc.typed_chars >= full_len then
      sc.typewriter_done = true
    end
  end

  local cur_frame = sc.frames and sc.frames[sc.frame_index]
  local hold = cur_frame and cur_frame.hold or 0
  if hold and hold > 0 and sc.kind ~= "choice" then
    sc.frame_timer = (sc.frame_timer or 0) + dt
    if sc.frame_timer >= hold then
      sc.frame_timer = 0
      M.advance(st)
      return true
    end
  end
  return false
end

function M.pick_choice(st, idx)
  local sc = st and st.scene
  if not sc then return false, "no_scene" end
  if not sc.choices then return false, "no_choices" end
  local ch = sc.choices[idx]
  if not ch then return false, "invalid_choice_index" end
  local on_pick = ch.on_pick
  local on_end = sc.on_end
  st.scene = nil
  st.mode = "room"
  if on_pick then exec_list(st, on_pick) end
  if not st.scene and on_end then
    exec_list(st, on_end)
  end
  return true, "picked"
end

function M.skip(st)
  local sc = st and st.scene
  if not sc then return false, "no_scene" end
  if not sc.skippable then
    return false, "not_skippable"
  end
  return finish_scene(st)
end

return M
