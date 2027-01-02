-- plugins/local/adm/modules/events.lua
-- Wires cutscene playback, play_event, and ending-screen continue cleanup
-- onto an ADM game instance. Contains ZERO game-specific values.

local motion_mod = require("modules.motion")

local M = {}

function M.attach_cutscene(inst, opts)
  opts = opts or {}
  local cutscene_mod = opts.cutscene_mod
  local asset_base = opts.asset_base
  local sound = opts.sound
  local default_event_id = opts.default_event_id

  inst._cutscene_sprites = {}
  inst.cutscene = cutscene_mod.new({
    asset_base = asset_base,
    sound = sound,
    dbg = inst.dbg,
    inst = inst,
    on_step = function(idx, step)
      if type(step) ~= "table" then return end
      if type(step.expression_cut) == "string" and step.expression_cut ~= "" and inst.trigger_expression_cut then
        inst:trigger_expression_cut(step.expression_cut, { who = step.who, source = "cutscene:" .. tostring(step.id or idx) })
      end
      if type(step.act) == "string" and step.act ~= "" and inst.act then
        inst:act(step.who or inst.player_id, step.act, { blocking = false, skippable = true })
      elseif type(step.act) == "table" and inst.act then
        inst:act(step.act.who or step.act.actor or inst.player_id, step.act.clip or step.act.clip_id or step.act.motion, step.act)
      end
    end,
    on_line = function(entry)
      if inst.dialog and type(inst.dialog.history) == "table" and entry then
        inst.dialog.history[#inst.dialog.history + 1] = entry
      end
    end,
    on_finish = function()
      inst.idle_input_timer = 0
      if inst.autonomy and inst.autonomy.touch_input then inst.autonomy:touch_input(inst.player_id) end
      if inst.update_hover_cursor then inst:update_hover_cursor() end
    end,
  })

  function inst:play_event(event_id, play_opts)
    play_opts = play_opts or {}
    local id = event_id or default_event_id
    if not id then return false, "no_default_event" end
    local evs = (self.events_data and self.events_data.events) or {}
    local spec = evs[id]
    if not spec then
      if self.dbg then self.dbg:warn("[event] missing event: " .. tostring(id)) end
      return false, "missing_event:" .. tostring(id)
    end
    if self.menu and self.menu:is_open() then self.menu:close() end
    self:stop_player_for_menu()
    self.idle_input_timer = 0
    if self.dialog and type(self.dialog.cancel) == "function" then
      self.dialog:cancel({ clear_npc = true, clear_mouths = true })
    elseif self.dialog and self.dialog.active then
      self.dialog:finish()
    end
    self.hovered_choice = nil
    local user_on_finish = play_opts.on_finish
    local self_ref = self
    return self.cutscene:start(spec, {
      on_finish = function(skipped, finished_id)
        self_ref:apply_effects(spec)
        self_ref.idle_input_timer = 0
        if self_ref.update_hover_cursor then self_ref:update_hover_cursor() end
        if type(user_on_finish) == "function" then
          user_on_finish(skipped, finished_id)
        end
      end,
    })
  end
end

function M.attach_ending_continue(inst)
  function inst:on_ending_continue()
    self.active_talk_npc = nil
    self.pending_interact = nil
    self._active_act_blocking = false
    self._active_act_action = nil
    if self.dialog and type(self.dialog.cancel) == "function" then
      self.dialog:cancel({ clear_npc = true, clear_mouths = true })
    elseif self.dialog and self.dialog.active then
      self.dialog:finish()
    end
    if self.menu and type(self.menu.is_open) == "function" and self.menu:is_open() and type(self.menu.close) == "function" then
      self.menu:close()
    end
    for _, act in pairs(self.actors or {}) do
      if act.queue and type(act.queue.cancel_category) == "function" then
        act.queue:cancel_category("mouth", self)
      end
      if act.override_clip or act.override_hold_end then
        if type(act.clear_override) == "function" then
          act:clear_override()
        else
          act.override_clip = nil
          act.override_flip_x = nil
          act.override_speed = nil
          act.override_hold_end = false
        end
        if type(act.set_state) == "function" then
          act:set_state("idle", motion_mod.dir_to_hub(act.dir, "front_left"))
        end
      end
      if act.visible == false then
        act.visible = true
      end
    end
    local pl = self:player()
    if pl then
      pl:set_state("idle", motion_mod.dir_to_hub(pl.dir, "front_left"))
    end
    if type(self.update_hover_cursor) == "function" then
      self:update_hover_cursor()
    end
    return true
  end
end

return M
