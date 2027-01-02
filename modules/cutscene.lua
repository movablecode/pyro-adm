-- modules/cutscene.lua — Generic data-driven cutscene timeline player for ADM.
-- Zero game-specific strings, paths, or coordinates.
-- Supports: panels (slam/slide), sfx text images (scale slam), screen shake,
-- explicit pause/freeze, speech bubble + face icon (with fallback image),
-- pyro.sound SFX & music start/stop (fail-open when no audio device exists).
-- Fixed 60 Hz tick semantics; blocks world input while active.

local presentation_mod = require("modules.presentation")

local M = {}

local DEFAULT_FIXED_DT = 1 / 60

local function file_exists(path)
  if type(path) ~= "string" or path == "" then return false end
  local f = io.open(path, "rb")
  if f then
    f:close()
    return true
  end
  return false
end

local function is_abs_path(p)
  if type(p) ~= "string" then return false end
  return p:match("^/") ~= nil or p:match("^%a:[/\\]") ~= nil
end

local function join_path(base, rel)
  if not rel or rel == "" then return nil end
  if is_abs_path(rel) then return rel end
  if not base or base == "" then return rel end
  if base:sub(-1) == "/" or base:sub(-1) == "\\" then
    return base .. rel
  end
  return base .. "/" .. rel
end

local function ease_out_cubic(t)
  if t <= 0 then return 0 end
  if t >= 1 then return 1 end
  local inv = 1 - t
  return 1 - inv * inv * inv
end

local function ease_out_back(t)
  if t <= 0 then return 0 end
  if t >= 1 then return 1 end
  local c1 = 1.70158
  local c3 = c1 + 1
  local u = t - 1
  return 1 + c3 * u * u * u + c1 * u * u
end

local function utf8_chars(s)
  local out = {}
  if type(s) ~= "string" then return out end
  local len = #s
  local i = 1
  while i <= len do
    local b1 = s:byte(i)
    local n, cp
    if b1 < 0x80 then
      n, cp = 1, b1
    elseif b1 >= 0xC0 and b1 < 0xE0 and i + 1 <= len then
      n, cp = 2, (b1 - 0xC0) * 64 + (s:byte(i + 1) - 0x80)
    elseif b1 >= 0xE0 and b1 < 0xF0 and i + 2 <= len then
      n, cp = 3, (b1 - 0xE0) * 4096 + (s:byte(i + 1) - 0x80) * 64 + (s:byte(i + 2) - 0x80)
    elseif b1 >= 0xF0 and i + 3 <= len then
      n, cp = 4, (b1 - 0xF0) * 262144 + (s:byte(i + 1) - 0x80) * 4096 + (s:byte(i + 2) - 0x80) * 64 + (s:byte(i + 3) - 0x80)
    else
      n, cp = 1, b1
    end
    out[#out + 1] = { str = s:sub(i, i + n - 1), cp = cp }
    i = i + n
  end
  return out
end

local function default_text_width(text, scale, g)
  local sc = math.max(1, math.min(8, math.floor(tonumber(scale) or 1)))
  if g and type(g.text_width) == "function" then
    local ok, w = pcall(g.text_width, tostring(text or ""), { scale = sc })
    if ok and type(w) == "number" then return w end
  end
  local w = 0
  for _, c in ipairs(utf8_chars(tostring(text or ""))) do
    if c.cp < 0x80 then
      if c.cp >= 0x20 and c.cp <= 0x7E then w = w + 8 * sc end
    else
      w = w + 16 * sc
    end
  end
  return w
end

local function wrap_text(text, max_px, scale, g)
  local s = tostring(text or "")
  if s == "" then return { "" } end
  local sc = scale or 1
  local limit = math.max(40, tonumber(max_px) or 480)
  if default_text_width(s, sc, g) <= limit then return { s } end

  local lines = {}
  local chars = utf8_chars(s)
  local cur = ""
  local cur_w = 0
  local last_space_idx = nil
  local last_space_prefix = nil
  local i = 1
  while i <= #chars do
    local ch = chars[i]
    local cw = default_text_width(ch.str, sc, g)
    if cur ~= "" and cur_w + cw > limit then
      if last_space_idx and last_space_prefix and last_space_prefix ~= "" then
        lines[#lines + 1] = last_space_prefix
        cur = ""
        cur_w = 0
        i = last_space_idx + 1
        while i <= #chars and chars[i].str == " " do i = i + 1 end
        last_space_idx = nil
        last_space_prefix = nil
      else
        lines[#lines + 1] = cur
        cur = ch.str
        cur_w = cw
        i = i + 1
      end
    else
      cur = cur .. ch.str
      cur_w = cur_w + cw
      if ch.str == " " then
        last_space_idx = i
        last_space_prefix = cur:gsub("%s+$", "")
      end
      i = i + 1
    end
  end
  if cur ~= "" then lines[#lines + 1] = cur end
  return lines
end

local function default_draw_outlined_text(g, x, y, text, color, scale, outline_color)
  local sc = math.max(1, math.floor(tonumber(scale) or 1))
  local out = outline_color or "#0B0D14"
  g.text(x - 1, y, text, out, { scale = sc })
  g.text(x + 1, y, text, out, { scale = sc })
  g.text(x, y - 1, text, out, { scale = sc })
  g.text(x, y + 1, text, out, { scale = sc })
  g.text(x, y, text, color or "#FFFFFF", { scale = sc })
end

function M.new(opts)
  opts = opts or {}
  local c = {
    asset_base = opts.asset_base or nil,
    sound_base = opts.sound_base or nil,
    sound = opts.sound, -- optional injected mock; otherwise pyro.sound
    fixed_dt = opts.fixed_dt or DEFAULT_FIXED_DT,
    on_finish = opts.on_finish,
    on_step = opts.on_step,
    on_line = opts.on_line,
    dbg = opts.dbg,
    font_scale = opts.font_scale or nil,
    font_line_h = opts.font_line_h or nil,
    video_load_sprite = opts.video_load_sprite,
    video_free_sprite = opts.video_free_sprite,
    inst = opts.inst,

    active = false,
    id = nil,
    title = nil,
    steps = nil,
    step_index = 0,
    step_time = 0,
    total_time = 0,
    tick_count = 0,
    accum = 0,

    panels = {},
    sfx_text = nil,
    dialogue = nil,
    narration = nil,
    video = nil,
    last_video_stats = nil,
    bg_dim = nil,
    shake = { amp = 0, duration = 0, t = 0, ox = 0, oy = 0 },
    pause_remaining = 0,

    loaded_sounds = {},
    music_id = nil,
    music_playing = false,
    history = {},
    skipped = false,
    finished_count = 0,
  }

  local function get_sound()
    if c.sound ~= nil then return c.sound end
    if pyro and type(pyro.sound) == "table" then return pyro.sound end
    return nil
  end

  local function log_info(msg)
    if c.dbg and type(c.dbg.info) == "function" then
      pcall(c.dbg.info, c.dbg, msg)
    end
  end

  function c:resolve_image(rel, fallback_rel)
    local primary = join_path(self.asset_base, rel)
    if primary and file_exists(primary) then
      return primary
    end
    if fallback_rel and fallback_rel ~= "" then
      local fb = join_path(self.asset_base, fallback_rel)
      if fb and file_exists(fb) then
        return fb
      end
      return fb or fallback_rel
    end
    return primary or rel
  end

  local function ensure_sound_loaded(spec)
    local snd = get_sound()
    if not snd or type(spec) ~= "table" or not spec.id then return nil end
    if c.loaded_sounds[spec.id] then return snd end
    if spec.path and type(snd.load) == "function" then
      local p = spec.path
      if c.sound_base and not is_abs_path(p) then
        p = join_path(c.sound_base, p)
      end
      local ok, loaded = pcall(snd.load, spec.id, p)
      if ok and loaded then
        c.loaded_sounds[spec.id] = true
      end
    end
    return snd
  end

  local function play_sfx(spec)
    if type(spec) ~= "table" or not spec.id then return false end
    local snd = ensure_sound_loaded(spec)
    if not snd or type(snd.play) ~= "function" then return false end
    if type(snd.available) == "function" then
      local ok_a, avail = pcall(snd.available)
      if ok_a and avail == false then return false end
    end
    local ok, res = pcall(snd.play, spec.id, {
      volume = spec.volume or 1.0,
      fade = spec.fade or 0.0,
      loop = (spec.loop == true),
      channel = spec.channel or "sfx",
    })
    return ok and (res == true)
  end

  local function start_music(spec)
    if type(spec) ~= "table" or not spec.id then return false end
    local snd = ensure_sound_loaded(spec)
    if not snd then return false end
    c.music_id = spec.id
    c.music_playing = true
    if type(snd.available) == "function" then
      local ok_a, avail = pcall(snd.available)
      if ok_a and avail == false then return false end
    end
    if type(snd.music) == "function" then
      local ok, res = pcall(snd.music, spec.id, {
        volume = spec.volume or 0.65,
        fade = spec.fade or 0.0,
        loop = (spec.loop ~= false),
        channel = "music",
      })
      return ok and (res == true)
    end
    return false
  end

  local function stop_music(which)
    local snd = get_sound()
    local target = (type(which) == "string" and which ~= "") and which or "music"
    c.music_playing = false
    c.music_id = nil
    if snd and type(snd.stop) == "function" then
      pcall(snd.stop, target)
      return true
    end
    return false
  end

  local function trigger_shake(spec)
    if type(spec) == "number" then
      c.shake = { amp = spec, duration = 0.28, t = 0, ox = 0, oy = 0 }
    elseif type(spec) == "table" then
      c.shake = {
        amp = tonumber(spec.amp) or 8,
        duration = tonumber(spec.duration) or 0.28,
        t = 0,
        ox = 0,
        oy = 0,
      }
    end
  end

  local function free_video_sprite(sp)
    if not sp then return false end
    if type(c.video_free_sprite) == "function" then
      pcall(c.video_free_sprite, sp)
      return true
    end
    if pyro and pyro.game and type(pyro.game.free_sprite) == "function" then
      pcall(pyro.game.free_sprite, sp)
      return true
    end
    return false
  end

  local function load_video_sprite(path, fallback_load_img)
    if not path then return nil end
    if type(c.video_load_sprite) == "function" then
      local ok, sp, sw, sh = pcall(c.video_load_sprite, path)
      if ok and sp then return sp, sw, sh, true end
      return nil
    end
    if pyro and pyro.game and type(pyro.game.load_sprite) == "function" then
      local ok, sp, sw, sh = pcall(pyro.game.load_sprite, path)
      if ok and sp then return sp, sw, sh, true end
      return nil
    end
    if type(fallback_load_img) == "function" then
      local sp, sw, sh = fallback_load_img(path)
      if sp then return sp, sw, sh, false end
    end
    return nil
  end

  local function free_video_anim(h)
    if not h then return false end
    if pyro and pyro.game and type(pyro.game.free_anim) == "function" then
      pcall(pyro.game.free_anim, h)
      return true
    end
    if pyro and pyro.game and type(pyro.game.free_sprite) == "function" then
      pcall(pyro.game.free_sprite, h)
      return true
    end
    return false
  end

  local function load_video_anim(path)
    if not path then return nil end
    if pyro and pyro.game and type(pyro.game.load_anim) == "function" then
      local ok, h, sw, sh, fc, delays = pcall(pyro.game.load_anim, path)
      if ok and h then return h, sw, sh, fc, delays end
    end
    return nil
  end

  local function free_video()
    local v = c.video
    if not v then return 0 end
    local freed_now = 0
    if v.anim_handle then
      if free_video_anim(v.anim_handle) then
        freed_now = freed_now + 1
      end
      v.anim_handle = nil
    end
    for idx, entry in pairs(v.sprites) do
      if entry and entry.owned and entry.sp then
        if free_video_sprite(entry.sp) then
          freed_now = freed_now + 1
        end
      end
      v.sprites[idx] = nil
    end
    v.frees_total = v.frees_total + freed_now
    c.last_video_stats = {
      dir = v.dir,
      apng = v.apng_path,
      count = v.count,
      fps = v.fps,
      elapsed = v.elapsed,
      cur_target_idx = v.cur_target_idx,
      last_shown_idx = v.last_shown_idx,
      finished_playback = v.finished_playback,
      loads_total = v.loads_total,
      frees_total = v.frees_total,
      max_loads_single_draw = v.max_loads_single_draw,
    }
    c.video = nil
    return freed_now
  end

  local function init_video_step(step)
    local vd = step.video
    local dir = tostring(vd.dir or "")
    local pattern = tostring(vd.pattern or "f_%03d.png")
    local count = math.max(1, math.floor(tonumber(vd.count) or 1))
    local fps = math.max(1, tonumber(vd.fps) or 24)
    local vw = tonumber(vd.w) or 854
    local vh = tonumber(vd.h) or 480
    local start_index = math.floor(tonumber(vd.start_index) or 1)
    local prefetch_ahead = math.max(1, math.floor(tonumber(vd.prefetch_ahead) or 6))
    local max_loads_per_draw = math.max(1, math.floor(tonumber(vd.max_loads_per_draw) or 3))
    -- close by itself this long after the last frame (seconds); false keeps the last frame until a click
    local auto_close = vd.auto_close
    if auto_close == nil then auto_close = 1.2 end

    local raw_lines = step.lines or vd.lines or {}
    local lines = {}
    if type(raw_lines) == "table" then
      for _, ln in ipairs(raw_lines) do
        if type(ln) == "table" then
          lines[#lines + 1] = {
            at = tonumber(ln.at) or 0,
            who = ln.who or ln.speaker or "",
            speaker = ln.who or ln.speaker or "",
            text = ln.text or "",
            color = ln.color or "#FFFFFF",
          }
        end
      end
      table.sort(lines, function(a, b) return a.at < b.at end)
    end

    local paths = {}
    for i = 1, count do
      local fname = string.format(pattern, start_index + i - 1)
      paths[i] = join_path(c.asset_base, join_path(dir, fname))
    end

    local apng_path = nil
    if type(vd.apng) == "string" and vd.apng ~= "" then
      apng_path = join_path(c.asset_base, vd.apng)
    end

    c.video = {
      dir = dir,
      apng_path = apng_path,
      anim_handle = nil,
      anim_failed = false,
      pattern = pattern,
      count = count,
      fps = fps,
      w = vw,
      h = vh,
      start_index = start_index,
      duration = math.max(0, (count - 1) / fps),
      prefetch_ahead = prefetch_ahead,
      auto_close = auto_close,
      max_loads_per_draw = max_loads_per_draw,
      lines = lines,
      paths = paths,
      sprites = {},
      failed = {},
      elapsed = 0,
      cur_target_idx = 1,
      last_shown_idx = nil,
      finished_playback = false,
      loads_total = 0,
      loads_last_draw = 0,
      max_loads_single_draw = 0,
      frees_total = 0,
    }
    if step.bg_dim == nil then
      c.bg_dim = "#08080EE0"
    end
  end

  local function apply_step(step)
    c.step_time = 0
    if c.video then
      free_video()
    end
    c.narration = nil
    if step.clear_panels then
      c.panels = {}
    end
    if step.clear_sfx_text then
      c.sfx_text = nil
    end
    if step.clear_dialogue then
      c.dialogue = nil
    end
    if step.bg_dim ~= nil then
      c.bg_dim = (step.bg_dim == false) and nil or step.bg_dim
    end

    -- Audio controls
    if step.music_stop then
      stop_music(step.music_stop)
    end
    if step.music_start then
      start_music(step.music_start)
    end
    if step.sfx then
      if step.sfx.id then
        play_sfx(step.sfx)
      else
        for _, s in ipairs(step.sfx) do
          play_sfx(s)
        end
      end
    end

    -- Panels (slam / slide / none)
    if type(step.panels) == "table" then
      for _, p in ipairs(step.panels) do
        local resolved = c:resolve_image(p.image, p.fallback_image)
        local entry = {
          id = p.id or tostring(#c.panels + 1),
          image = resolved,
          x = tonumber(p.x) or 0,
          y = tonumber(p.y) or 0,
          w = tonumber(p.w) or 0,
          h = tonumber(p.h) or 0,
          enter = tostring(p.enter or "none"):lower(),
          from = tostring(p.from or "left"):lower(),
          delay = tonumber(p.delay) or 0,
          duration = math.max(0.01, tonumber(p.duration) or 0.24),
          t = 0,
          cur_x = tonumber(p.x) or 0,
          cur_y = tonumber(p.y) or 0,
          scale = 1.0,
          alpha = 1.0,
        }
        -- Replace existing panel with same id if any
        local replaced = false
        for i, existing in ipairs(c.panels) do
          if existing.id == entry.id then
            c.panels[i] = entry
            replaced = true
            break
          end
        end
        if not replaced then
          c.panels[#c.panels + 1] = entry
        end
      end
    end

    -- Impact SFX text image (zoom slam)
    if type(step.sfx_text) == "table" then
      local st = step.sfx_text
      c.sfx_text = {
        image = c:resolve_image(st.image, st.fallback_image),
        x = tonumber(st.x) or 640,
        y = tonumber(st.y) or 360,
        start_scale = tonumber(st.start_scale) or 2.6,
        end_scale = tonumber(st.end_scale) or 1.0,
        scale = tonumber(st.start_scale) or 2.6,
        duration = math.max(0.01, tonumber(st.duration) or 0.2),
        t = 0,
      }
      if st.shake then
        trigger_shake(st.shake)
      end
    end

    if step.shake then
      trigger_shake(step.shake)
    end

    -- Explicit freeze / pause duration
    if step.pause and tonumber(step.pause) and tonumber(step.pause) > 0 then
      c.pause_remaining = tonumber(step.pause)
    else
      c.pause_remaining = 0
    end

    -- Dialogue (narration box or speech bubble + optional face icon)
    if type(step.dialogue) == "table" then
      local dl = step.dialogue
      local spk = dl.speaker or dl.who or ""
      local is_nar = presentation_mod.is_narration(spk) or (dl.narration == true)
      if is_nar then
        local base_sc = math.max(presentation_mod.NARRATION_SCALE, math.floor(tonumber(c.font_scale) or presentation_mod.NARRATION_SCALE))
        local nar_layout = presentation_mod.compute_narration_layout(1280, 720, {
          width = dl.w or dl.width,
          scale = base_sc,
          line_h = c.font_line_h,
          max_lines = dl.max_lines,
        })
        local g_metrics = pyro and pyro.game
        local pages = presentation_mod.paginate_narration(dl.text or "", nar_layout.inner_w, base_sc, nar_layout.max_lines, g_metrics)
        c.dialogue = {
          speaker = spk,
          text = dl.text or "",
          is_narration = true,
          color = dl.color or presentation_mod.NARRATION_TEXT_COLOR,
          bg_color = dl.bg_color or presentation_mod.NARRATION_BG,
        }
        c.narration = {
          pages = pages,
          page_index = 1,
          revealed_chars = 0,
          reveal_accum = 0,
          cps = tonumber(dl.cps) or presentation_mod.NARRATION_CPS,
          page_complete = (pages[1].char_count == 0),
          scale = base_sc,
          line_h = c.font_line_h,
          color = dl.color or presentation_mod.NARRATION_TEXT_COLOR,
          bg_color = dl.bg_color or presentation_mod.NARRATION_BG,
          width = nar_layout.box_w,
          text = dl.text or "",
        }
        if type(c.on_line) == "function" then
          c.on_line({ speaker = spk, speaker_name = "", text = dl.text or "", is_narration = true, color = c.dialogue.color })
        end
      else
        local face_path = nil
        if dl.face or dl.fallback_face then
          face_path = c:resolve_image(dl.face, dl.fallback_face)
        end
        c.dialogue = {
          speaker = spk,
          text = dl.text or "",
          color = dl.color or "#FFFFFF",
          face = face_path,
          face_size = tonumber(dl.face_size) or (dl.large_face and 220 or 116),
          large_face = (dl.large_face == true),
          x = dl.x,
          y = dl.y,
          w = dl.w,
          -- "speech" = look like in-game speech; anything else = comic bubble (the default)
          style = dl.style, explicit_bubble = (dl.bubble_bg ~= nil),
          bubble_bg = dl.bubble_bg or "#FFFDF7F2",
          bubble_border = dl.bubble_border or "#14121C",
          text_color = dl.text_color or "#1A1824",
        }
        if type(c.on_line) == "function" then
          c.on_line({ speaker = spk, speaker_name = spk, text = dl.text or "", is_narration = false, color = c.dialogue.color })
        end
      end
    end

    -- Video (FMV image sequence, modal, incremental load, hold last frame until click)
    if type(step.video) == "table" then
      c.panels = {}
      c.sfx_text = nil
      c.dialogue = nil
      c.narration = nil
      init_video_step(step)
    end

    c.history[#c.history + 1] = {
      index = c.step_index,
      id = step.id or tostring(c.step_index),
      tick = c.tick_count,
      time = c.total_time,
    }
    log_info(string.format("[cutscene] step %d (%s)", c.step_index, tostring(step.id or "")))
    if type(c.on_step) == "function" then
      pcall(c.on_step, c.step_index, step)
    end
  end

  function c:is_active()
    return self.active == true
  end

  function c:current_step()
    if not self.active or not self.steps then return nil end
    return self.steps[self.step_index]
  end

  function c:start(spec, start_opts)
    start_opts = start_opts or {}
    if type(spec) ~= "table" then
      return false, "invalid_cutscene_spec"
    end
    -- Allow standalone video element: { video = { ... }, lines = { ... }, ... }
    if type(spec.steps) ~= "table" and type(spec.video) == "table" then
      spec = {
        id = spec.id or "video",
        title = spec.title or spec.id or "video",
        set_flags = spec.set_flags,
        clear_flags = spec.clear_flags,
        give_items = spec.give_items,
        take_items = spec.take_items,
        effects = spec.effects,
        steps = { spec },
      }
    end
    if type(spec.steps) ~= "table" or #spec.steps == 0 then
      return false, "invalid_cutscene_spec"
    end
    if self.video then
      free_video()
    end
    self.active = true
    self.id = spec.id or "cutscene"
    self.title = spec.title or self.id
    self.steps = spec.steps
    self.step_index = 0
    self.step_time = 0
    self.total_time = 0
    self.tick_count = 0
    self.accum = 0
    self.panels = {}
    self.sfx_text = nil
    self.dialogue = nil
    self.narration = nil
    self.bg_dim = nil
    self.shake = { amp = 0, duration = 0, t = 0, ox = 0, oy = 0 }
    self.pause_remaining = 0
    self.history = {}
    self.skipped = false
    if self._locked_ids then
      local prev_inst = self._lock_inst or self.inst
      if prev_inst then
        for _, id in ipairs(self._locked_ids) do
          if type(prev_inst.unlock_character) == "function" then
            prev_inst:unlock_character(id, "cutscene")
          end
        end
      end
      self._locked_ids = nil
      self._lock_inst = nil
    end
    self._call_on_finish = start_opts.on_finish or self.on_finish
    local inst_ref = start_opts.inst or self.inst
    self._lock_inst = inst_ref
    self._locked_ids = {}
    if inst_ref and inst_ref.actors then
      local list = spec.participants
      if type(list) == "table" and #list > 0 then
        for _, id in ipairs(list) do
          if inst_ref.actors[id] then
            inst_ref:lock_character(id, "cutscene")
            self._locked_ids[#self._locked_ids + 1] = id
          end
        end
      elseif inst_ref.player_id and inst_ref.actors[inst_ref.player_id] then
        inst_ref:lock_character(inst_ref.player_id, "cutscene")
        self._locked_ids[#self._locked_ids + 1] = inst_ref.player_id
      end
    end
    log_info("[cutscene] start: " .. tostring(self.id))
    return self:advance()
  end

  function c:finish(was_skipped)
    if not self.active and not self._locked_ids then return false end
    stop_music("music")
    if self.video then
      free_video()
    end
    local inst_ref = self._lock_inst or self.inst
    if inst_ref and self._locked_ids then
      for _, id in ipairs(self._locked_ids) do
        if type(inst_ref.unlock_character) == "function" then
          inst_ref:unlock_character(id, "cutscene")
        end
      end
    end
    self._locked_ids = nil
    self._lock_inst = nil
    local cb = self._call_on_finish
    local finished_id = self.id
    self.active = false
    self.steps = nil
    self.step_index = 0
    self.step_time = 0
    self.panels = {}
    self.sfx_text = nil
    self.dialogue = nil
    self.narration = nil
    self.bg_dim = nil
    self.shake = { amp = 0, duration = 0, t = 0, ox = 0, oy = 0 }
    self.pause_remaining = 0
    self.skipped = (was_skipped == true)
    self.finished_count = self.finished_count + 1
    self._call_on_finish = nil
    log_info(string.format("[cutscene] finish: %s (skipped=%s)", tostring(finished_id), tostring(self.skipped)))
    if type(cb) == "function" then
      pcall(cb, self.skipped, finished_id)
    end
    return true
  end

  function c:skip()
    if not self.active then return false end
    return self:finish(true)
  end

  function c:cancel()
    if not self.active and not self._locked_ids then return false end
    self._call_on_finish = nil
    return self:finish(true)
  end

  function c:advance()
    if not self.active or not self.steps then return false end
    -- Narration: first click/Space completes current page; second advances page or step.
    if self.narration and self.narration.pages then
      local nar = self.narration
      local page = nar.pages[nar.page_index]
      if page and not nar.page_complete and nar.revealed_chars < page.char_count then
        nar.revealed_chars = page.char_count
        nar.reveal_accum = page.char_count
        nar.page_complete = true
        return true
      end
      if nar.page_index < #nar.pages then
        nar.page_index = nar.page_index + 1
        local next_page = nar.pages[nar.page_index]
        nar.revealed_chars = 0
        nar.reveal_accum = 0
        nar.page_complete = (not next_page or next_page.char_count == 0)
        return true
      end
    end
    self.step_index = self.step_index + 1
    local step = self.steps[self.step_index]
    if not step then
      self:finish(false)
      return false
    end
    apply_step(step)
    return true
  end

  function c:on_mouse(_x, _y, _button, pressed)
    if not self.active then return false end
    if pressed then
      if self.video then
        if self.steps and self.step_index < #self.steps then
          self:advance()
        else
          self:skip()
        end
      else
        self:advance()
      end
    end
    return true
  end

  function c:on_key(key, _mods, pressed)
    if not self.active then return false end
    if pressed then
      local k = tostring(key or ""):lower()
      if k == "escape" or k == "esc" then
        self:skip()
      elseif k == "space" or k == "enter" or k == "return" then
        if self.video then
          self:skip()
        else
          self:advance()
        end
      end
    end
    return true
  end

  local function tick_one(dt)
    c.tick_count = c.tick_count + 1
    c.total_time = c.total_time + dt
    c.step_time = c.step_time + dt

    -- Pause/freeze keeps visuals frozen while decrementing pause timer
    if c.pause_remaining > 0 then
      c.pause_remaining = math.max(0, c.pause_remaining - dt)
      c.shake.ox = 0
      c.shake.oy = 0
    else
      -- Update panels
      for _, p in ipairs(c.panels) do
        p.t = p.t + dt
        local lt = p.t - p.delay
        if lt <= 0 then
          if p.enter == "slam" then
            p.scale = 1.9
            p.alpha = 0
          elseif p.enter == "slide" then
            p.alpha = 0
          end
        else
          local u = math.min(1, lt / p.duration)
          p.alpha = 1
          if p.enter == "slam" then
            local e = ease_out_cubic(u)
            p.scale = 1.85 + (1.0 - 1.85) * e
            p.cur_x = p.x
            p.cur_y = p.y
          elseif p.enter == "slide" then
            local e = ease_out_back(u)
            local dist = 520
            local dx, dy = 0, 0
            if p.from == "left" then dx = -dist * (1 - e)
            elseif p.from == "right" then dx = dist * (1 - e)
            elseif p.from == "top" then dy = -dist * (1 - e)
            elseif p.from == "bottom" then dy = dist * (1 - e)
            end
            p.cur_x = p.x + dx
            p.cur_y = p.y + dy
            p.scale = 1.0
          else
            p.cur_x = p.x
            p.cur_y = p.y
            p.scale = 1.0
          end
        end
      end

      -- Update sfx text image zoom slam
      if c.sfx_text then
        local st = c.sfx_text
        st.t = st.t + dt
        local u = math.min(1, st.t / st.duration)
        local e = ease_out_cubic(u)
        st.scale = st.start_scale + (st.end_scale - st.start_scale) * e
      end

      -- Update screen shake
      local sh = c.shake
      if sh.amp > 0 and sh.t < sh.duration then
        sh.t = sh.t + dt
        local decay = math.max(0, 1 - sh.t / math.max(0.01, sh.duration))
        local wave_x = math.sin(c.tick_count * 1.9)
        local wave_y = math.cos(c.tick_count * 2.5)
        sh.ox = math.floor(wave_x * sh.amp * decay + 0.5)
        sh.oy = math.floor(wave_y * sh.amp * decay * 0.75 + 0.5)
      else
        sh.ox = 0
        sh.oy = 0
      end
    end

    -- Update video frame target from elapsed world time (holds last frame until click)
    if c.video then
      local v = c.video
      v.elapsed = c.step_time
      local target = math.floor(v.elapsed * v.fps) + 1
      if target < 1 then target = 1 end
      if target >= v.count then
        target = v.count
        v.finished_playback = true
      end
      v.cur_target_idx = target
    end

    -- Update narration typewriter reveal (never auto-advances)
    if c.narration and c.narration.pages then
      local nar = c.narration
      local page = nar.pages[nar.page_index]
      if page and not nar.page_complete then
        nar.reveal_accum = (nar.reveal_accum or 0) + dt * (nar.cps or presentation_mod.NARRATION_CPS)
        nar.revealed_chars = math.min(page.char_count, math.floor(nar.reveal_accum))
        if nar.revealed_chars >= page.char_count then
          nar.page_complete = true
        end
      end
    end

    local v = c.video
    if v and v.finished_playback and v.auto_close ~= false
      and c.step_time >= v.count / v.fps + (tonumber(v.auto_close) or 1.2) then
      c:advance()
      return
    end

    -- Auto-advance when step duration expires (unless video or narration step)
    local step = c.steps and c.steps[c.step_index]
    if step and not c.video and not c.narration and step.duration and tonumber(step.duration) and tonumber(step.duration) > 0 then
      if c.step_time >= tonumber(step.duration) then
        c:advance()
      end
    end
  end

  -- Advance directly by one or more fixed ticks (called from ADM fixed-dt loop)
  function c:update(dt)
    if not self.active then return end
    local d = tonumber(dt) or self.fixed_dt
    if d <= 0 then return end
    self.accum = self.accum + d
    local fdt = self.fixed_dt
    local eps = 1e-9
    while self.active and (self.accum + eps >= fdt) do
      self.accum = self.accum - fdt
      if self.accum < 0 then self.accum = 0 end
      tick_one(fdt)
    end
  end

  -- Draw cutscene overlay using pyro.game primitives & sprite loader
  function c:draw(g, W, H, load_img)
    if self._adm_defer_draw then return end
    if not self.active or not g then return end
    local w_scr = W or 1280
    local h_scr = H or 720
    local ox = self.shake.ox or 0
    local oy = self.shake.oy or 0
    local base_sc = math.max(1, math.min(8, math.floor(tonumber(self.font_scale) or 1)))
    local custom_lh = tonumber(self.font_line_h)
    local function line_h_for(sc)
      if custom_lh and custom_lh > 0 then
        return math.max(1, math.floor(custom_lh * sc + 0.5))
      end
      return 16 * sc
    end

    if self.bg_dim then
      g.fill(0, 0, w_scr, h_scr, self.bg_dim)
    end

    -- Video (FMV: prefer lazy APNG via load_anim when available; fallback to image sequence)
    if self.video then
      local v = self.video
      v.loads_last_draw = 0
      local vx = math.floor((w_scr - v.w) * 0.5 + ox + 0.5)
      local vy = math.floor((h_scr - v.h) * 0.5 + oy + 0.5)

      local use_apng = false
      if v.apng_path and not v.anim_failed and (pyro and pyro.game and type(pyro.game.load_anim) == "function") then
        if not v.anim_handle then
          local ah, sw, sh, fc = load_video_anim(v.apng_path)
          if ah then
            v.anim_handle = ah
            v.loads_last_draw = 1
            v.loads_total = v.loads_total + 1
            if v.loads_last_draw > v.max_loads_single_draw then
              v.max_loads_single_draw = v.loads_last_draw
            end
            if fc and fc > 0 then v.count = fc end
            if sw and sw > 0 then v.w = sw end
            if sh and sh > 0 then v.h = sh end
          else
            v.anim_failed = true
          end
        end
        if v.anim_handle then
          use_apng = true
          local fi = math.max(1, math.min(v.count, v.cur_target_idx or 1))
          v.last_shown_idx = fi
          vx = math.floor((w_scr - v.w) * 0.5 + ox + 0.5)
          vy = math.floor((h_scr - v.h) * 0.5 + oy + 0.5)
          g.sprite(v.anim_handle, vx, vy, { frame = fi - 1 })
        end
      end

      if not use_apng then
        local first_want = v.cur_target_idx
        local last_want = math.min(v.count, first_want + v.prefetch_ahead)
        for i = first_want, last_want do
          if v.loads_last_draw >= v.max_loads_per_draw then break end
          if not v.sprites[i] and not v.failed[i] then
            local sp, sw, sh, owned = load_video_sprite(v.paths[i], load_img)
            if sp then
              v.sprites[i] = { sp = sp, w = sw, h = sh, owned = owned, path = v.paths[i] }
              v.loads_last_draw = v.loads_last_draw + 1
              v.loads_total = v.loads_total + 1
            else
              v.failed[i] = true
            end
          end
        end
        if v.loads_last_draw > v.max_loads_single_draw then
          v.max_loads_single_draw = v.loads_last_draw
        end

        -- Choose newest loaded frame <= cur_target_idx (fallback to last shown frame)
        local draw_idx = nil
        for i = v.cur_target_idx, 1, -1 do
          if v.sprites[i] then
            draw_idx = i
            break
          end
        end
        if not draw_idx and v.last_shown_idx and v.sprites[v.last_shown_idx] then
          draw_idx = v.last_shown_idx
        end
        if draw_idx then
          v.last_shown_idx = draw_idx
        end

        -- Free old already-played frames well behind the active playhead
        if draw_idx then
          for i, entry in pairs(v.sprites) do
            if i < draw_idx - 1 then
              if entry and entry.owned and entry.sp then
                if free_video_sprite(entry.sp) then
                  v.frees_total = v.frees_total + 1
                end
              end
              v.sprites[i] = nil
            end
          end
        end

        if draw_idx and v.sprites[draw_idx] then
          g.sprite(v.sprites[draw_idx].sp, vx, vy)
        else
          g.fill(vx, vy, v.w, v.h, "#000000")
        end
      end

      -- Subtitles inside the lower edge of the video frame (in-game speech style)
      local active_line = nil
      for _, ln in ipairs(v.lines) do
        if v.elapsed >= ln.at then
          active_line = ln
        else
          break
        end
      end
      if active_line and active_line.text ~= "" then
        local so = self.speech_opts or {}
        local sc = math.max(2, base_sc)
        local lh = line_h_for(sc) + 4
        local max_sub_w = math.floor(v.w * 0.88)
        local lines = wrap_text(active_line.text, max_sub_w, sc, g)
        local widest = 0
        for _, ln in ipairs(lines) do widest = math.max(widest, default_text_width(ln, sc, g)) end
        local bw, bh = widest + 40, #lines * lh + 16
        local bx = math.floor(vx + (v.w - bw) * 0.5 + 0.5)
        local by = vy + v.h - bh - 16
        g.fill(bx, by, bw, bh, so.bg_color or "#0B0D1473")
        for i, ln in ipairs(lines) do
          local tx = math.floor(vx + (v.w - default_text_width(ln, sc, g)) * 0.5 + 0.5)
          default_draw_outlined_text(g, tx, by + 10 + (i - 1) * lh, ln, active_line.color or "#FFFFFF", sc, so.outline_color or "#0B0D14")
        end
      end

      -- Minimal skip hint in bottom-right corner
      local hint = v.finished_playback and "[Click / Space / Esc: Close]" or "[Click / Space / Esc: Skip]"
      local hint_sc = (custom_lh and custom_lh > 0) and math.min(base_sc, 2) or 1
      local hint_lh = line_h_for(hint_sc)
      local hw = default_text_width(hint, hint_sc, g)
      default_draw_outlined_text(g, w_scr - hw - 14, h_scr - hint_lh - 10, hint, "#E0E4F0", hint_sc, "#0B0D14")
      return
    end

    -- Panels
    for _, p in ipairs(self.panels) do
      if p.alpha > 0 and p.image and load_img then
        local sp, sw, sh = load_img(p.image)
        if sp then
          local draw_w = (p.w and p.w > 0) and p.w or (sw or 0)
          local draw_h = (p.h and p.h > 0) and p.h or (sh or 0)
          local sx = (sw and sw > 0) and (draw_w / sw) or 1.0
          local sy = (sh and sh > 0) and (draw_h / sh) or 1.0
          sx = sx * p.scale
          sy = sy * p.scale
          local final_w = (sw or draw_w) * sx
          local final_h = (sh or draw_h) * sy
          local dx = p.cur_x + (draw_w - final_w) * 0.5 + ox
          local dy = p.cur_y + (draw_h - final_h) * 0.5 + oy
          g.sprite(sp, math.floor(dx + 0.5), math.floor(dy + 0.5), { sx = sx, sy = sy })
        end
      end
    end

    -- SFX text image (zoom slam)
    if self.sfx_text and self.sfx_text.image and load_img then
      local st = self.sfx_text
      local sp, sw, sh = load_img(st.image)
      if sp then
        local dw = (sw or 200) * st.scale
        local dh = (sh or 100) * st.scale
        local dx = math.floor(st.x - dw * 0.5 + ox + 0.5)
        local dy = math.floor(st.y - dh * 0.5 + oy + 0.5)
        g.sprite(sp, dx, dy, { sx = st.scale, sy = st.scale })
      end
    end

    -- Dialogue (narration box or speech bubble + optional face icon)
    if self.dialogue then
      local dl = self.dialogue
      if dl.is_narration and self.narration then
        local so = self.speech_opts or {}
        local nar_opts = {
          scale = math.max(presentation_mod.NARRATION_SCALE, base_sc),
          line_h = custom_lh,
          bg_color = dl.bg_color or presentation_mod.NARRATION_BG,
          color = dl.color or presentation_mod.NARRATION_TEXT_COLOR,
          outline_color = so.outline_color or presentation_mod.OUTLINE_COLOR,
        }
        presentation_mod.draw_narration(g, w_scr, h_scr, self.narration, nar_opts)
        return
      end
      local fsize = dl.face_size or 116
      local face_sp, fsw, fsh = nil, 0, 0
      if dl.face and load_img then
        face_sp, fsw, fsh = load_img(dl.face)
      end

      if dl.large_face then
        -- Dramatic centered large face + punchline bubble below/beside
        if face_sp then
          local sc = (fsw and fsw > 0) and (fsize / fsw) or 1.0
          local fx = math.floor((w_scr - fsize) * 0.5 + ox + 0.5)
          local fy = math.floor(h_scr * 0.20 + oy + 0.5)
          g.fill(fx - 6, fy - 6, fsize + 12, fsize + 12, "#0E0C16")
          g.sprite(face_sp, fx, fy, { sx = sc, sy = sc })
        end
        local punch_sc = (custom_lh and custom_lh > 0) and math.max(base_sc, 2) or 2
        local lh = line_h_for(punch_sc) + 4
        local bw = dl.w or 560
        local bx = math.floor((w_scr - bw) * 0.5 + ox + 0.5)
        local by = math.floor(h_scr * 0.20 + fsize + 26 + oy + 0.5)
        local lines = wrap_text(dl.text, bw - 48, punch_sc, g)
        local bh = math.max(76, #lines * lh + 32)
        g.fill(bx + 6, by + 6, bw, bh, "#0B0D14AA")
        g.fill(bx, by, bw, bh, dl.bubble_bg)
        g.rect(bx, by, bw, bh, dl.bubble_border)
        g.rect(bx + 1, by + 1, bw - 2, bh - 2, dl.bubble_border)
        for i, ln in ipairs(lines) do
          local tw = default_text_width(ln, punch_sc, g)
          local tx = bx + math.floor((bw - tw) * 0.5 + 0.5)
          local ty = by + 16 + (i - 1) * lh
          g.text(tx, ty, ln, dl.text_color, { scale = punch_sc })
        end
      elseif (dl.style or self.dialogue_style) == "speech" and not dl.explicit_bubble then
        -- Same look as in-game speech: dim box that fits the text, speaker-coloured outlined lines
        local so = self.speech_opts or {}
        local sc = math.max(2, base_sc)
        local lh = line_h_for(sc) + 4
        local lines = wrap_text(dl.text, math.floor(w_scr * 0.72), sc, g)
        local widest = 0
        for _, ln in ipairs(lines) do widest = math.max(widest, default_text_width(ln, sc, g)) end
        local bw, bh = widest + 40, #lines * lh + 16
        local bx = math.floor((w_scr - bw) / 2 + 0.5)
        local by = dl.y or (h_scr - bh - 48)
        g.fill(bx, by, bw, bh, so.bg_color or "#0B0D1473")
        for i, ln in ipairs(lines) do
          local tx = math.floor((w_scr - default_text_width(ln, sc, g)) / 2 + 0.5)
          default_draw_outlined_text(g, tx, by + 10 + (i - 1) * lh, ln, dl.color, sc, so.outline_color or "#0B0D14")
        end
      else
        -- Comic speech bubble with face icon on the left (default)
        local bw = dl.w or 860
        local bx = dl.x or math.floor((w_scr - bw) * 0.5 + 0.5)
        local by = dl.y or (h_scr - 168)
        local pad = 16
        local text_x = bx + pad
        if face_sp then
          text_x = bx + fsize + pad * 2
        end
        local txt_sc = base_sc
        local lh = line_h_for(txt_sc)
        local row_step = (custom_lh and custom_lh > 0) and (lh + 4) or 24
        local has_speaker = (dl.speaker and dl.speaker ~= "")
        local body_offset_y = has_speaker and (14 + lh + 6) or 16
        local max_text_w = (bx + bw - pad) - text_x
        local lines = wrap_text(dl.text, max_text_w, txt_sc, g)
        local bh = math.max(fsize + 20, body_offset_y + #lines * row_step + 14)
        bx = bx + ox
        by = by + oy

        g.fill(bx + 5, by + 5, bw, bh, "#0B0D1488")
        g.fill(bx, by, bw, bh, dl.bubble_bg)
        g.rect(bx, by, bw, bh, dl.bubble_border)
        g.rect(bx + 1, by + 1, bw - 2, bh - 2, dl.bubble_border)
        g.rect(bx + 2, by + 2, bw - 4, bh - 4, dl.bubble_border)

        if face_sp then
          local sc = (fsw and fsw > 0) and (fsize / fsw) or 1.0
          local fx = bx + pad
          local fy = by + math.floor((bh - fsize) * 0.5 + 0.5)
          g.sprite(face_sp, fx, fy, { sx = sc, sy = sc })
        end

        if has_speaker then
          default_draw_outlined_text(g, text_x, by + 14, dl.speaker, dl.color or "#FF9ECF", txt_sc, "#14121C")
        end
        for i, ln in ipairs(lines) do
          g.text(text_x, by + body_offset_y + (i - 1) * row_step, ln, dl.text_color, { scale = txt_sc })
        end
      end
    end

    -- Minimal control hint in bottom-right corner
    local hint = "[Click / Space: Next | Esc: Skip]"
    local hint_sc = (custom_lh and custom_lh > 0) and math.min(base_sc, 2) or 1
    local hint_lh = line_h_for(hint_sc)
    local hw = default_text_width(hint, hint_sc, g)
    default_draw_outlined_text(g, w_scr - hw - 14, h_scr - hint_lh - 10, hint, "#E0E4F0", hint_sc, "#0B0D14")
  end

  return c
end

return M
