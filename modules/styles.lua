-- modules/styles.lua — Presentation style registry for ADM.
-- Enables "selection over replacement": roles (actions, choices, speech, inventory)
-- decouple game data from how interactions are presented.
-- Zero game-specific values.

local menu_mod = require("modules.menu")
local presentation_mod = require("modules.presentation")
local inventory_mod = require("modules.inventory")
local dock_mod = require("modules.dock")

local M = {}

M.ROLES = { "actions", "choices", "speech", "inventory", "loop", "dock" }

local ROLE_SET = {}
for _, r in ipairs(M.ROLES) do ROLE_SET[r] = true end

M.DEFAULT_PRESETS = {
  modern = {
    implemented = true,
    roles = {
      actions = "pie",
      choices = "near_speakers",
      speech = "box_overhead",
      inventory = "popup",
      loop = "realtime_fixed",
    },
  },
  classic_scumm = {
    implemented = false,
    reason = "하단 패널(동사 + 소지품 + 대화) 설계만 있음 (docs/migration-plan.md)",
    roles = {
      actions = "verb_panel",
      choices = "bottom_panel",
      speech = "bottom_panel",
      inventory = "bottom_panel",
      loop = "realtime_fixed",
    },
  },
}

local function make_pie_action_style()
  return {
    implemented = true,
    create = function(opts)
      return menu_mod.new(opts)
    end,
    open = function(handle, data, on_select, opts)
      opts = opts or {}
      return handle:open({
        x = opts.x,
        y = opts.y,
        screen_w = opts.screen_w,
        screen_h = opts.screen_h,
        title = data and data.title or "",
        target = data and data.target or nil,
        items = data and data.items or {},
        on_select = function(item, target)
          if type(on_select) == "function" then
            on_select(item and (item.id or item.action or item.label), item, target)
          end
        end,
        on_close = opts.on_close,
      })
    end,
  }
end

local function make_stub(reason)
  return {
    implemented = false,
    reason = reason or "미구현",
  }
end

function M.new(opts)
  opts = opts or {}
  local reg = {
    registry = {},
    selected = {},
    presets = {},
    active_preset = nil,
  }

  for _, r in ipairs(M.ROLES) do
    reg.registry[r] = {}
  end

  function reg:register(role, name, impl)
    if not ROLE_SET[role] then
      return false, "unknown role: " .. tostring(role)
    end
    if type(name) ~= "string" or name == "" then
      return false, "style name must be a non-empty string"
    end
    if type(impl) ~= "table" then
      return false, "style implementation must be a table"
    end
    if impl.implemented == nil then
      impl.implemented = true
    end
    self.registry[role][name] = impl
    return true
  end

  function reg:register_preset(preset_name, def)
    if type(preset_name) ~= "string" or preset_name == "" then
      return false, "preset name must be a non-empty string"
    end
    if type(def) ~= "table" then
      return false, "preset definition must be a table"
    end
    if def.roles then
      self.presets[preset_name] = {
        implemented = (def.implemented ~= false),
        reason = def.reason,
        roles = def.roles,
      }
    else
      self.presets[preset_name] = {
        implemented = true,
        roles = def,
      }
    end
    return true
  end

  function reg:select(role, name)
    if not ROLE_SET[role] then
      return false, "unknown role: " .. tostring(role)
    end
    local impl = self.registry[role][name]
    if not impl then
      return false, "미등록 방식: " .. role .. "." .. tostring(name)
    end
    if impl.implemented == false then
      local extra = impl.reason and (" (" .. impl.reason .. ")") or ""
      return false, "미구현: " .. role .. "." .. name .. extra
    end
    self.selected[role] = name
    return true, impl
  end

  function reg:select_preset(preset_name, overrides)
    local pdef = self.presets[preset_name]
    if not pdef then
      return false, "unknown preset: " .. tostring(preset_name)
    end
    if pdef.implemented == false then
      local extra = pdef.reason and (" (" .. pdef.reason .. ")") or ""
      return false, "미구현: preset '" .. preset_name .. "'" .. extra
    end
    overrides = overrides or {}
    -- Validate overrides first so selection stays consistent on failure.
    for role, style_name in pairs(overrides) do
      if not ROLE_SET[role] then
        return false, "unknown role in override: " .. tostring(role)
      end
      local impl = self.registry[role][style_name]
      if not impl then
        return false, "미등록 방식: " .. role .. "." .. tostring(style_name)
      end
      if impl.implemented == false then
        local extra = impl.reason and (" (" .. impl.reason .. ")") or ""
        return false, "미구현: " .. role .. "." .. style_name .. extra
      end
    end

    local pending = {}
    for _, role in ipairs(M.ROLES) do
      local target = overrides[role] or (pdef.roles and pdef.roles[role])
      if target then
        local impl = self.registry[role][target]
        if impl and impl.implemented ~= false then
          self.selected[role] = target
        else
          -- Record planned preset slot without crashing modern preset selection.
          self.selected[role] = target
          pending[#pending + 1] = role .. "." .. tostring(target)
        end
      end
    end
    self.active_preset = preset_name
    return true, self:get_all(), pending
  end

  function reg:get(role)
    local name = self.selected[role]
    if not name then return nil end
    local impl = self.registry[role] and self.registry[role][name]
    return impl, name
  end

  function reg:get_name(role)
    return self.selected[role]
  end

  function reg:get_all()
    local copy = {}
    for _, r in ipairs(M.ROLES) do
      copy[r] = self.selected[r]
    end
    return copy
  end

  function reg:list(role)
    local bucket = self.registry[role]
    if not bucket then return {} end
    local out = {}
    for name, impl in pairs(bucket) do
      out[#out + 1] = {
        name = name,
        implemented = (impl.implemented ~= false),
        reason = impl.reason,
      }
    end
    table.sort(out, function(a, b) return a.name < b.name end)
    return out
  end

  -- Register built-in ADM styles.
  reg:register("actions", "pie", make_pie_action_style())
  reg:register("actions", "verb_panel", make_stub("classic_scumm 하단 동사 패널 — docs/migration-plan.md"))

  local near_speakers_impl = {
    implemented = true,
    layout = function(choices, W, H, anchor, draw_opts, g)
      return presentation_mod.compute_near_speakers_layout(choices, W, H, anchor, draw_opts, g)
    end,
    hit = function(px, py, choices, W, H, anchor, draw_opts, g)
      return presentation_mod.hit_choice(px, py, choices, W, H, anchor, draw_opts, g)
    end,
    draw = function(g, W, H, choices, anchor, hovered_index, draw_opts)
      return presentation_mod.draw_near_speakers(g, W, H, choices, anchor, hovered_index, draw_opts)
    end,
  }
  reg:register("choices", "near_speakers", near_speakers_impl)
  reg:register("choices", "bottom_panel", make_stub("classic_scumm 하단 선택지 패널 — docs/migration-plan.md"))
  reg:register("choices", "presenter", {
    implemented = true,
    deprecated = true,
    present = function(ctx, choices, on_done)
      if ctx and ctx.presenter and type(ctx.presenter.choice) == "function" then
        return ctx.presenter.choice(choices, on_done)
      end
      return false, "no presenter.choice registered"
    end,
  })

  local box_overhead_impl = {
    implemented = true,
    layout = function(text, anchor_x, anchor_top_y, W, H, draw_opts, g)
      return presentation_mod.compute_box_overhead_layout(text, anchor_x, anchor_top_y, W, H, draw_opts, g)
    end,
    draw = function(g, W, H, say_data, draw_opts)
      return presentation_mod.draw_box_overhead(g, W, H, say_data, draw_opts)
    end,
    duration = function(text)
      return presentation_mod.line_duration(text)
    end,
  }
  reg:register("speech", "box_overhead", box_overhead_impl)
  reg:register("speech", "overhead", box_overhead_impl)
  reg:register("speech", "box_with_face", make_stub("얼굴 박스 대사 — 예정"))
  reg:register("speech", "bottom_panel", make_stub("classic_scumm 하단 대사 패널 — docs/migration-plan.md"))
  reg:register("speech", "presenter", {
    implemented = true,
    deprecated = true,
    say = function(ctx, speaker, text, say_opts)
      if ctx and ctx.presenter and type(ctx.presenter.say) == "function" then
        return ctx.presenter.say(speaker, text, say_opts)
      end
      return false, "no presenter.say registered"
    end,
    clear = function(ctx)
      if ctx and ctx.presenter and type(ctx.presenter.clear_say) == "function" then
        return ctx.presenter.clear_say()
      end
      return false
    end,
  })

  reg:register("inventory", "popup", make_stub("팝업 소지품 — 예정"))
  reg:register("inventory", "bottom_panel", make_stub("classic_scumm 하단 소지품 패널 — docs/migration-plan.md"))
  reg:register("inventory", "drawer", {
    implemented = true,
    hide_top_line = true,
    create = function(inv_opts)
      return inventory_mod.new(inv_opts)
    end,
    draw = function(g, W, H, snap, inst, load_img)
      if inst and inst.inventory_drawer then
        inst.inventory_drawer:draw(g, W, H, snap, inst, load_img)
      end
    end,
  })

  reg:register("dock", "corner_fan", {
    implemented = true,
    create = function(dock_opts)
      return dock_mod.new(dock_opts)
    end,
    draw = function(g, W, H, snap, inst)
      if inst and inst.dock then
        inst.dock:draw(g, W, H, snap, inst)
      end
    end,
  })

  -- Loop styles: control WHEN and HOW the world advances + what happens each turn.
  reg:register("loop", "realtime_fixed", {
    implemented = true,
    auto_advance = true,
    description = "고정 1/60s 월드틱(반 틱 반올림) + 읽기 전용 그리기틱",
    advance = function(inst, elapsed)
      return inst:world_tick(elapsed)
    end,
    step = function(inst, n_ticks, step_opts)
      local n = math.floor(tonumber(n_ticks) or 1)
      if n < 0 then n = 0 end
      local dt = inst.loop and inst.loop.fixed_dt or (1 / 60)
      local advanced = 0
      for _ = 1, n do
        advanced = advanced + inst:world_tick(dt)
      end
      if step_opts and step_opts.draw then
        inst:draw_tick()
      end
      return advanced
    end,
  })

  reg:register("loop", "step", {
    implemented = true,
    auto_advance = false,
    description = "호출할 때만 정해진 틱만큼 진행, 그리기는 요청 시 (헤드리스/검사/재생용)",
    advance = function(_inst, _elapsed)
      -- Never auto-advance from wall clock.
      return 0
    end,
    step = function(inst, n_ticks, step_opts)
      local advanced = inst.loop:step_ticks(n_ticks)
      if step_opts and step_opts.draw then
        inst:draw_tick()
      end
      return advanced
    end,
  })

  reg:register("loop", "turn_based", make_stub("턴제 루프 — 예정 (docs/catalog.md)"))

  -- Register default presets.
  for pname, pdef in pairs(M.DEFAULT_PRESETS) do
    reg:register_preset(pname, pdef)
  end

  -- Default selection: modern preset (ADM built-in styles).
  reg:select_preset(opts.preset or "modern", opts.overrides)

  return reg
end

return M
