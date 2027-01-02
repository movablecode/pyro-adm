-- modules/game_settings.lua — Generic game-wide tuning settings loader & validator for ADM.
-- Zero game-specific IDs, paths, or localized strings.
--
-- Rules:
--   - One JSON file per game (typically <game_root>/game_settings.json).
--   - Keys starting with "_" (e.g. "_help", "_note") are treated as comments and ignored.
--   - Missing file or missing key silently falls back to ADM defaults.
--   - Unknown group/key, wrong type, out-of-range value, or broken JSON emits a warning
--     via the provided logger (`dbg:warn` or function) and falls back to the default so
--     the game always starts cleanly.
--   - Each schema entry marks `hot_reload = true | false` so callers know which keys can
--     be safely applied at runtime without restarting.

local save_mod = require("modules.save")

local M = {}

M.SCHEMA = {
  walk = {
    fast_factor_min      = { type = "number",  default = 1.6,   min = 1.0,  max = 5.0,   hot_reload = true  },
    fast_factor_max      = { type = "number",  default = 3.0,   min = 1.0,  max = 5.0,   hot_reload = true  },
    fast_factor_default  = { type = "number",  default = 1.6,   min = 1.0,  max = 5.0,   hot_reload = true  },
    fast_factor_step     = { type = "number",  default = 0.1,   min = 0.05, max = 1.0,   hot_reload = true  },
    double_click_s       = { type = "number",  default = 0.35,  min = 0.05, max = 2.0,   hot_reload = true  },
    double_click_px      = { type = "number",  default = 12,    min = 1,    max = 128,   hot_reload = true  },
  },
  idle = {
    roam_idle_timeout_s  = { type = "number",  default = 3.0,   min = 0.5,  max = 300.0, hot_reload = true  },
    min_spacing_s        = { type = "number",  default = 30,    min = 0,    max = 600,   hot_reload = true  },
    bored_after_s        = { type = "number",  default = 40,    min = 1,    max = 3600,  hot_reload = true  },
    bored_gap_s          = { type = "number",  default = 45,    min = 0,    max = 3600,  hot_reload = true  },
    very_bored_after_s   = { type = "number",  default = 100,   min = 1,    max = 3600,  hot_reload = true  },
    very_bored_gap_s     = { type = "number",  default = 120,   min = 0,    max = 3600,  hot_reload = true  },
    signature_after_s    = { type = "number",  default = 180,   min = 1,    max = 3600,  hot_reload = true  },
    signature_gap_s      = { type = "number",  default = 300,   min = 0,    max = 3600,  hot_reload = true  },
    sigh_after_s         = { type = "number",  default = 120,   min = 1,    max = 3600,  hot_reload = true  },
    sigh_gap_s           = { type = "number",  default = 360,   min = 0,    max = 3600,  hot_reload = true  },
    player_walk_chance   = { type = "number",  default = 0.35,  min = 0.0,  max = 1.0,   hot_reload = true  },
    roam_min_margin_px   = { type = "number",  default = 80,    min = 0,    max = 400,   hot_reload = true  },
    plain_min_s          = { type = "number",  default = 6.0,   min = 0.5,  max = 120.0, hot_reload = true  },
    plain_max_s          = { type = "number",  default = 10.0,  min = 0.5,  max = 120.0, hot_reload = true  },
  },
  npc = {
    object_cooldown_s    = { type = "number",  default = 300,   min = 0,    max = 3600,  hot_reload = true  },
    room_line_cooldown_s = { type = "number",  default = 60,    min = 0,    max = 3600,  hot_reload = true  },
    min_actor_sep_px     = { type = "number",  default = 84,    min = 0,    max = 400,   hot_reload = true  },
    player_path_clear_px = { type = "number",  default = 72,    min = 0,    max = 400,   hot_reload = true  },
    roam_min_s           = { type = "number",  default = 28,    min = 1,    max = 600,   hot_reload = true  },
    roam_max_s           = { type = "number",  default = 52,    min = 1,    max = 600,   hot_reload = true  },
    dwell_min_s          = { type = "number",  default = 14,    min = 1,    max = 600,   hot_reload = true  },
    dwell_max_s          = { type = "number",  default = 26,    min = 1,    max = 600,   hot_reload = true  },
    speak_chance         = { type = "number",  default = 0.65,  min = 0.0,  max = 1.0,   hot_reload = true  },
    line_duration_s      = { type = "number",  default = 3.2,   min = 0.5,  max = 30.0,  hot_reload = true  },
  },
  dialog = {
    min_line_duration_s  = { type = "number",  default = 1.5,   min = 0.2,  max = 30.0,  hot_reload = true  },
    speech_max_width_px  = { type = "integer", default = 440,   min = 120,  max = 1200,  hot_reload = true  },
    speech_margin_px     = { type = "integer", default = 16,    min = 0,    max = 200,   hot_reload = true  },
    speech_scale         = { type = "integer", default = 1,     min = 1,    max = 4,     hot_reload = true  },
    narration_width_px   = { type = "integer", default = 960,   min = 240,  max = 1280,  hot_reload = true  },
    narration_margin_px  = { type = "integer", default = 24,    min = 0,    max = 200,   hot_reload = true  },
    narration_scale      = { type = "integer", default = 2,     min = 1,    max = 4,     hot_reload = true  },
    narration_max_lines  = { type = "integer", default = 4,     min = 1,    max = 12,    hot_reload = true  },
    narration_cps        = { type = "number",  default = 35,    min = 1,    max = 500,   hot_reload = true  },
    turn_before_talk     = { type = "boolean", default = true,                           hot_reload = true  },
    turn_before_talk_max_wait_s = { type = "number", default = 2.5, min = 0.0, max = 10.0, hot_reload = true },
  },
  expression_cut = {
    enter_s              = { type = "number",  default = 0.16,  min = 0.01, max = 5.0,   hot_reload = true  },
    hold_s               = { type = "number",  default = 1.85,  min = 0.05, max = 30.0,  hot_reload = true  },
    exit_s               = { type = "number",  default = 0.18,  min = 0.01, max = 5.0,   hot_reload = true  },
  },
  intro_card = {
    lead_s               = { type = "number",  default = 0.40,  min = 0.0,  max = 5.0,   hot_reload = true  },
    dim_in_s             = { type = "number",  default = 0.10,  min = 0.01, max = 5.0,   hot_reload = true  },
    enter_s              = { type = "number",  default = 0.20,  min = 0.01, max = 5.0,   hot_reload = true  },
    hold_s               = { type = "number",  default = 2.80,  min = 0.1,  max = 30.0,  hot_reload = true  },
    exit_s               = { type = "number",  default = 0.15,  min = 0.01, max = 5.0,   hot_reload = true  },
    dim_max_alpha        = { type = "number",  default = 0.72,  min = 0.0,  max = 1.0,   hot_reload = true  },
  },
  modal = {
    panel_w              = { type = "integer", default = 1120,  min = 320,  max = 1280,  hot_reload = true  },
    panel_h              = { type = "integer", default = 630,   min = 240,  max = 720,   hot_reload = true  },
    highlight_s          = { type = "number",  default = 0.22,  min = 0.01, max = 5.0,   hot_reload = true  },
  },
  ui = {
    menu_radius_px       = { type = "integer", default = 74,    min = 24,   max = 240,   hot_reload = true  },
    menu_margin_px       = { type = "integer", default = 14,    min = 0,    max = 120,   hot_reload = true  },
    menu_btn_min_w_px    = { type = "integer", default = 84,    min = 32,   max = 320,   hot_reload = true  },
    menu_btn_max_w_px    = { type = "integer", default = 120,   min = 48,   max = 480,   hot_reload = true  },
    menu_btn_h_px        = { type = "integer", default = 36,    min = 16,   max = 120,   hot_reload = true  },
    menu_panel_min_w_px  = { type = "integer", default = 144,   min = 64,   max = 480,   hot_reload = true  },
    menu_panel_row_h_px  = { type = "integer", default = 32,    min = 16,   max = 96,    hot_reload = true  },
    menu_panel_gap_px    = { type = "integer", default = 8,     min = 0,    max = 64,    hot_reload = true  },
    dock_stagger_s       = { type = "number",  default = 0.04,  min = 0.0,  max = 1.0,   hot_reload = true  },
    dock_slide_dur_s     = { type = "number",  default = 0.14,  min = 0.01, max = 2.0,   hot_reload = true  },
    toast_duration_s     = { type = "number",  default = 1.8,   min = 0.2,  max = 15.0,  hot_reload = true  },
  },
  doors = {
    two_step_turn_speed  = { type = "number",  default = 2,     min = 0.25, max = 10.0,  hot_reload = true  },
    open_start_frame     = { type = "integer", default = 19,    min = 1,    max = 500,   hot_reload = false },
    open_end_frame       = { type = "integer", default = 39,    min = 1,    max = 500,   hot_reload = false },
    close_start_frame    = { type = "integer", default = 34,    min = 1,    max = 500,   hot_reload = false },
    close_end_frame      = { type = "integer", default = 53,    min = 1,    max = 500,   hot_reload = false },
    max_frame            = { type = "integer", default = 8,     min = 1,    max = 120,   hot_reload = false },
    fade_out_s           = { type = "number",  default = 0.25,  min = 0.0,  max = 5.0,   hot_reload = true  },
    fade_in_s            = { type = "number",  default = 0.25,  min = 0.0,  max = 5.0,   hot_reload = true  },
  },
  camera = {
    dt_clamp_s           = { type = "number",  default = 0.05,  min = 0.005, max = 0.5,  hot_reload = true  },
    fixed_dt_s           = { type = "number",  default = 1 / 60, min = 1 / 240, max = 0.1, hot_reload = false },
    max_accum_s          = { type = "number",  default = 0.25,  min = 0.01, max = 2.0,   hot_reload = true  },
    reload_interval_s    = { type = "number",  default = 1.0,   min = 0.1,  max = 60.0,  hot_reload = true  },
    turn_max_frames      = { type = "integer", default = 27,    min = 1,    max = 240,   hot_reload = false },
    turn_fps             = { type = "number",  default = 30,    min = 1,    max = 120,   hot_reload = false },
  },
  safety = {
    stuck_lock_release_s = { type = "number",  default = 4.0,   min = 0.5,  max = 60.0,  hot_reload = true  },
  },
}

M.GROUP_ORDER = {
  "walk",
  "idle",
  "npc",
  "dialog",
  "expression_cut",
  "intro_card",
  "modal",
  "ui",
  "doors",
  "camera",
  "safety",
}

local function make_warn(logger)
  return function(msg)
    if type(logger) == "function" then
      pcall(logger, msg)
    elseif type(logger) == "table" and type(logger.warn) == "function" then
      pcall(logger.warn, logger, msg)
    end
  end
end

local function is_comment_key(k)
  return type(k) == "string" and k:sub(1, 1) == "_"
end

local function is_finite_number(v)
  return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

--- Return a fresh copy of all ADM default settings.
function M.defaults()
  local out = {}
  for group, fields in pairs(M.SCHEMA) do
    local g = {}
    for k, spec in pairs(fields) do
      g[k] = spec.default
    end
    out[group] = g
  end
  return out
end

--- Validate a decoded table against M.SCHEMA.
--- Returns: validated_table, warnings_list
function M.validate(raw, logger)
  local out = M.defaults()
  local warnings = {}
  local emit = make_warn(logger)

  local function warn(msg)
    warnings[#warnings + 1] = msg
    emit("[game_settings] " .. msg)
  end

  if raw == nil then
    return out, warnings
  end
  if type(raw) ~= "table" then
    warn(string.format("root must be a JSON object, got %s; using defaults", type(raw)))
    return out, warnings
  end

  local groups = {}
  for gk in pairs(raw) do
    groups[#groups + 1] = gk
  end
  table.sort(groups, function(a, b) return tostring(a) < tostring(b) end)

  for _, gk in ipairs(groups) do
    if not is_comment_key(gk) then
      local gschema = M.SCHEMA[gk]
      local gval = raw[gk]
      if not gschema then
        warn(string.format("unknown group '%s' ignored", tostring(gk)))
      elseif type(gval) ~= "table" then
        warn(string.format("group '%s' must be an object, got %s; using defaults", gk, type(gval)))
      else
        local keys = {}
        for k in pairs(gval) do
          keys[#keys + 1] = k
        end
        table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)

        for _, k in ipairs(keys) do
          if not is_comment_key(k) then
            local spec = gschema[k]
            local v = gval[k]
            local path = gk .. "." .. tostring(k)
            if not spec then
              warn(string.format("unknown key '%s' ignored", path))
            elseif spec.type == "boolean" then
              if type(v) ~= "boolean" then
                warn(string.format("'%s' expected boolean, got %s; using default %s", path, type(v), tostring(spec.default)))
              else
                out[gk][k] = v
              end
            elseif spec.type == "integer" then
              if not is_finite_number(v) then
                warn(string.format("'%s' expected integer, got %s; using default %s", path, type(v), tostring(spec.default)))
              elseif math.floor(v) ~= v then
                warn(string.format("'%s' expected integer, got %s; using default %s", path, tostring(v), tostring(spec.default)))
              elseif (spec.min ~= nil and v < spec.min) or (spec.max ~= nil and v > spec.max) then
                warn(string.format("'%s' value %s out of range [%s, %s]; using default %s",
                  path, tostring(v), tostring(spec.min), tostring(spec.max), tostring(spec.default)))
              else
                out[gk][k] = v
              end
            elseif spec.type == "number" then
              if not is_finite_number(v) then
                warn(string.format("'%s' expected number, got %s; using default %s", path, type(v), tostring(spec.default)))
              elseif (spec.min ~= nil and v < spec.min) or (spec.max ~= nil and v > spec.max) then
                warn(string.format("'%s' value %s out of range [%s, %s]; using default %s",
                  path, tostring(v), tostring(spec.min), tostring(spec.max), tostring(spec.default)))
              else
                out[gk][k] = v
              end
            end
          end
        end
      end
    end
  end

  -- Cross-field sanity checks (min <= max)
  local function check_pair(gk, min_k, max_k)
    if out[gk][min_k] > out[gk][max_k] then
      warn(string.format("'%s.%s' (%s) > '%s.%s' (%s); using defaults for pair",
        gk, min_k, tostring(out[gk][min_k]), gk, max_k, tostring(out[gk][max_k])))
      out[gk][min_k] = M.SCHEMA[gk][min_k].default
      out[gk][max_k] = M.SCHEMA[gk][max_k].default
    end
  end
  check_pair("walk", "fast_factor_min", "fast_factor_max")
  if out.walk.fast_factor_default < out.walk.fast_factor_min then
    warn(string.format("'walk.fast_factor_default' (%s) < 'walk.fast_factor_min' (%s); clamping to min",
      tostring(out.walk.fast_factor_default), tostring(out.walk.fast_factor_min)))
    out.walk.fast_factor_default = out.walk.fast_factor_min
  elseif out.walk.fast_factor_default > out.walk.fast_factor_max then
    warn(string.format("'walk.fast_factor_default' (%s) > 'walk.fast_factor_max' (%s); clamping to max",
      tostring(out.walk.fast_factor_default), tostring(out.walk.fast_factor_max)))
    out.walk.fast_factor_default = out.walk.fast_factor_max
  end
  check_pair("idle", "plain_min_s", "plain_max_s")
  check_pair("npc", "roam_min_s", "roam_max_s")
  check_pair("npc", "dwell_min_s", "dwell_max_s")

  return out, warnings
end

--- Parse a JSON string and validate against M.SCHEMA.
--- Returns: settings, warnings, ok_parse
function M.load_text(text, logger, decode_fn)
  local emit = make_warn(logger)
  local warnings = {}
  if type(text) ~= "string" or text:match("^%s*$") then
    local msg = "settings file is empty; using defaults"
    warnings[#warnings + 1] = msg
    emit("[game_settings] " .. msg)
    return M.defaults(), warnings, false
  end
  local decoder = (type(decode_fn) == "function") and decode_fn or save_mod.decode_json
  local ok, raw, err = pcall(decoder, text)
  if not ok then
    local msg = "failed to parse JSON (" .. tostring(raw) .. "); using defaults"
    warnings[#warnings + 1] = msg
    emit("[game_settings] " .. msg)
    return M.defaults(), warnings, false
  end
  if raw == nil then
    local msg = "failed to parse JSON (" .. tostring(err or "invalid syntax") .. "); using defaults"
    warnings[#warnings + 1] = msg
    emit("[game_settings] " .. msg)
    return M.defaults(), warnings, false
  end
  local settings, vwarnings = M.validate(raw, logger)
  return settings, vwarnings, true
end

--- Load and validate a JSON file at `path`.
--- Missing file silently returns ADM defaults (exists = false).
--- Broken JSON or invalid values warn and fall back to defaults (never throws).
--- Returns: settings, warnings, exists, raw_text
function M.load_file(path, logger, decode_fn)
  if type(path) ~= "string" or path == "" then
    return M.defaults(), {}, false, nil
  end
  local f = io.open(path, "r")
  if not f then
    return M.defaults(), {}, false, nil
  end
  local text = f:read("*a")
  f:close()
  local settings, warnings = M.load_text(text, logger, decode_fn)
  return settings, warnings, true, text
end

--- Return true if `group.key` is safe to hot reload.
function M.is_hot_reloadable(group, key)
  local g = M.SCHEMA[group]
  local spec = g and g[key]
  return spec ~= nil and spec.hot_reload == true
end

--- Return a sorted list of "group.key" strings that changed between `prev` and `next_s`.
function M.diff(prev, next_s)
  local changed = {}
  local restart_needed = {}
  for _, gk in ipairs(M.GROUP_ORDER) do
    local gschema = M.SCHEMA[gk]
    local keys = {}
    for k in pairs(gschema) do keys[#keys + 1] = k end
    table.sort(keys)
    for _, k in ipairs(keys) do
      local old_v = prev and prev[gk] and prev[gk][k]
      local new_v = next_s and next_s[gk] and next_s[gk][k]
      if old_v ~= new_v then
        local path = gk .. "." .. k
        changed[#changed + 1] = path
        if not gschema[k].hot_reload then
          restart_needed[#restart_needed + 1] = path
        end
      end
    end
  end
  return changed, restart_needed
end

--- Apply hot-reloadable settings to live ADM module globals and instance fields.
function M.apply(inst, settings, modules_tbl)
  if type(settings) ~= "table" then return end
  local mods = modules_tbl or {}

  -- Module-level shared defaults (safe to hot reload)
  if mods.idle and settings.idle then
    mods.idle.MIN_SPACING = settings.idle.min_spacing_s
    if type(mods.idle.DEFAULTS) == "table" then
      for _, t in ipairs(mods.idle.DEFAULTS) do
        if t.name == "bored" then
          t.after = settings.idle.bored_after_s
          t.gap = settings.idle.bored_gap_s
        elseif t.name == "very_bored" then
          t.after = settings.idle.very_bored_after_s
          t.gap = settings.idle.very_bored_gap_s
        elseif t.name == "signature" then
          t.after = settings.idle.signature_after_s
          t.gap = settings.idle.signature_gap_s
        elseif t.name == "sigh" then
          t.after = settings.idle.sigh_after_s
          t.gap = settings.idle.sigh_gap_s
        end
      end
    end
  end

  if mods.autonomy and settings.npc then
    mods.autonomy.OBJECT_COOLDOWN_S = settings.npc.object_cooldown_s
    mods.autonomy.ROOM_LINE_COOLDOWN_S = settings.npc.room_line_cooldown_s
    mods.autonomy.MIN_ACTOR_SEP_PX = settings.npc.min_actor_sep_px
    mods.autonomy.PLAYER_PATH_CLEAR_PX = settings.npc.player_path_clear_px
    mods.autonomy.DEFAULT_ROAM_MIN_S = settings.npc.roam_min_s
    mods.autonomy.DEFAULT_ROAM_MAX_S = settings.npc.roam_max_s
    mods.autonomy.DEFAULT_DWELL_MIN_S = settings.npc.dwell_min_s
    mods.autonomy.DEFAULT_DWELL_MAX_S = settings.npc.dwell_max_s
    mods.autonomy.DEFAULT_SPEAK_CHANCE = settings.npc.speak_chance
    mods.autonomy.DEFAULT_LINE_DURATION = settings.npc.line_duration_s
  end

  if mods.presentation and settings.dialog then
    mods.presentation.MIN_LINE_DURATION = settings.dialog.min_line_duration_s
    mods.presentation.SPEECH_MAX_WIDTH = settings.dialog.speech_max_width_px
    mods.presentation.SPEECH_MARGIN = settings.dialog.speech_margin_px
    mods.presentation.SPEECH_SCALE = settings.dialog.speech_scale
    mods.presentation.NARRATION_WIDTH = settings.dialog.narration_width_px
    mods.presentation.NARRATION_MARGIN = settings.dialog.narration_margin_px
    mods.presentation.NARRATION_SCALE = settings.dialog.narration_scale
    mods.presentation.NARRATION_MAX_LINES = settings.dialog.narration_max_lines
    mods.presentation.NARRATION_CPS = settings.dialog.narration_cps
  end

  if mods.dialog_chain and settings.dialog then
    mods.dialog_chain.TURN_BEFORE_TALK = settings.dialog.turn_before_talk
    mods.dialog_chain.TURN_MAX_WAIT_S = settings.dialog.turn_before_talk_max_wait_s
  end

  if mods.intro_card and settings.intro_card then
    mods.intro_card.LEAD_S = settings.intro_card.lead_s
    mods.intro_card.DIM_IN_S = settings.intro_card.dim_in_s
    mods.intro_card.ENTER_S = settings.intro_card.enter_s
    mods.intro_card.HOLD_S = settings.intro_card.hold_s
    mods.intro_card.EXIT_S = settings.intro_card.exit_s
    mods.intro_card.DIM_MAX_ALPHA = settings.intro_card.dim_max_alpha
    mods.intro_card.TOTAL_S = settings.intro_card.lead_s + settings.intro_card.enter_s + settings.intro_card.hold_s + settings.intro_card.exit_s
  end

  if mods.expression_cut and settings.expression_cut then
    mods.expression_cut.ENTER_S = settings.expression_cut.enter_s
    mods.expression_cut.HOLD_S = settings.expression_cut.hold_s
    mods.expression_cut.EXIT_S = settings.expression_cut.exit_s
    mods.expression_cut.TOTAL_S = settings.expression_cut.enter_s + settings.expression_cut.hold_s + settings.expression_cut.exit_s
  end

  if mods.modal_play and settings.modal then
    mods.modal_play.DEFAULT_PANEL_W = settings.modal.panel_w
    mods.modal_play.DEFAULT_PANEL_H = settings.modal.panel_h
    mods.modal_play.DEFAULT_HIGHLIGHT_S = settings.modal.highlight_s
  end

  if not inst then return end
  inst.game_settings = settings

  if inst.loop and settings.camera then
    inst.loop.dt_clamp = settings.camera.dt_clamp_s
    inst.loop.max_accum = settings.camera.max_accum_s
  end

  if settings.safety and settings.safety.stuck_lock_release_s ~= nil then
    inst.stuck_lock_release_s = settings.safety.stuck_lock_release_s
  end

  if inst.expression_cut and settings.expression_cut then
    inst.expression_cut.enter_s = settings.expression_cut.enter_s
    inst.expression_cut.hold_s = settings.expression_cut.hold_s
    inst.expression_cut.exit_s = settings.expression_cut.exit_s
  end

  if inst.intro_card and settings.intro_card then
    inst.intro_card.lead_s = settings.intro_card.lead_s
  end

  if inst.menu and settings.ui then
    inst.menu.radius = settings.ui.menu_radius_px
    inst.menu.margin = settings.ui.menu_margin_px
    inst.menu.btn_min_w = settings.ui.menu_btn_min_w_px
    inst.menu.btn_max_w = settings.ui.menu_btn_max_w_px
    inst.menu.btn_h = settings.ui.menu_btn_h_px
    inst.menu.panel_min_w = settings.ui.menu_panel_min_w_px
    inst.menu.panel_row_h = settings.ui.menu_panel_row_h_px
    inst.menu.panel_gap = settings.ui.menu_panel_gap_px
  end

  if inst.dock and settings.ui then
    inst.dock.stagger_s = settings.ui.dock_stagger_s
    inst.dock.slide_dur_s = settings.ui.dock_slide_dur_s
  end

  if inst._click_cfg and settings.walk then
    inst._click_cfg.fast_walk_factor_min = settings.walk.fast_factor_min
    inst._click_cfg.fast_walk_factor_max = settings.walk.fast_factor_max
    inst._click_cfg.fast_walk_factor_default = settings.walk.fast_factor_default
    inst._click_cfg.fast_walk_factor_step = settings.walk.fast_factor_step
    inst._click_cfg.fast_walk_factor = settings.walk.fast_factor_default
    inst._click_cfg.fast_walk_window_s = settings.walk.double_click_s
    inst._click_cfg.fast_walk_px = settings.walk.double_click_px
  end

  if inst.dock and settings.walk and type(inst.dock.sync_fast_walk_range) == "function" then
    inst.dock:sync_fast_walk_range(
      settings.walk.fast_factor_min,
      settings.walk.fast_factor_max,
      settings.walk.fast_factor_step,
      settings.walk.fast_factor_default
    )
  end

  if inst._click_cfg and settings.doors then
    inst._click_cfg.two_step_turn_speed = settings.doors.two_step_turn_speed
  end

  if inst._doors_cfg and settings.doors then
    inst._doors_cfg.two_step_turn_speed = settings.doors.two_step_turn_speed
  end

  if inst.rooms and settings.doors then
    for _, room in pairs(inst.rooms) do
      for _, ex in ipairs((room and room.exits) or {}) do
        if ex then
          ex.fade_out = settings.doors.fade_out_s
          ex.fade_in = settings.doors.fade_in_s
        end
      end
    end
  end
end

return M
