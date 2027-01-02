-- modules/action_queue.lua — Category-aware deterministic ActionQueue for ADM actors
-- Supports push (tail), push_front (urgent), cancel_category, hold/release,
-- owner-keyed pop_lock / push_lock sets, halt (immediate stop), and tick update.

local M = {}

local function normalize_bundle(bundle)
  if type(bundle) ~= "table" then return nil, "invalid_bundle" end
  -- Single action object -> wrap into 1-element group
  if type(bundle.update) == "function" or type(bundle.kind) == "string" then
    return { bundle }
  end
  if #bundle == 0 then
    return nil, "empty_bundle"
  end
  return bundle
end

local function sorted_keys(tbl)
  local out = {}
  for k, v in pairs(tbl or {}) do
    if v then out[#out + 1] = tostring(k) end
  end
  table.sort(out)
  return out
end

function M.new(opts)
  opts = opts or {}
  local q = {
    max_len = opts.max_len or 64,
    actor_id = opts.actor_id,
    dbg = opts.dbg,
    groups = {},       -- queued groups (array of action arrays)
    active = nil,      -- currently running group
    holds = {},        -- global hold ref set
    cat_holds = {},    -- category -> ref set
    pop_locks = {},    -- owner -> true (finish current action, then take nothing more)
    push_locks = {},   -- owner -> true (only lock holder(s) may push/replace/cancel/clear/halt)
    next_id = 1,
    refused_count = 0, -- debug counter of refused push operations
  }

  function q:_log_refusal(op, by, ctx)
    self.refused_count = (self.refused_count or 0) + 1
    local owners = table.concat(sorted_keys(self.push_locks), ",")
    local msg = string.format(
      "[queue] refused %s on %s (by=%s): push_locked by [%s]",
      tostring(op), tostring(self.actor_id or "?"), tostring(by or "none"), owners
    )
    local dbg = (ctx and ctx.dbg) or self.dbg
    if dbg and type(dbg.info) == "function" then
      dbg:info(msg)
    elseif type(dbg) == "function" then
      dbg(msg)
    end
  end

  function q:_refuse_push(op, by, ctx)
    self:_log_refusal(op, by, ctx)
    return false, "push_locked"
  end

  -- Owner-keyed pop-lock: finish current action, then take nothing more from the queue.
  function q:lock_pop(owner)
    local key = owner or "default"
    self.pop_locks[key] = true
    return true
  end

  function q:unlock_pop(owner)
    local key = owner or "default"
    self.pop_locks[key] = nil
    return true
  end

  function q:is_pop_locked()
    return next(self.pop_locks) ~= nil
  end

  -- Owner-keyed push-lock: nobody can add/remove/halt commands except lock holders (pass by=<owner>).
  function q:lock_push(owner)
    local key = owner or "default"
    self.push_locks[key] = true
    return true
  end

  function q:unlock_push(owner)
    local key = owner or "default"
    self.push_locks[key] = nil
    return true
  end

  function q:is_push_locked(by)
    if next(self.push_locks) == nil then return false end
    if by ~= nil and self.push_locks[by] then return false end
    return true
  end

  function q:has_any_lock()
    return next(self.pop_locks) ~= nil or next(self.push_locks) ~= nil
  end

  function q:locks_summary()
    return {
      pop = sorted_keys(self.pop_locks),
      push = sorted_keys(self.push_locks),
    }
  end

  function q:clear_all_locks()
    self.pop_locks = {}
    self.push_locks = {}
  end

  function q:is_held(cat)
    if next(self.holds) ~= nil then return true end
    if cat and self.cat_holds[cat] and next(self.cat_holds[cat]) ~= nil then
      return true
    end
    return false
  end

  function q:hold(by_id)
    self.holds[by_id or "default"] = true
  end

  function q:release(by_id)
    self.holds[by_id or "default"] = nil
  end

  function q:hold_category(cat, by_id)
    if not cat then return end
    self.cat_holds[cat] = self.cat_holds[cat] or {}
    self.cat_holds[cat][by_id or "default"] = true
  end

  function q:release_category(cat, by_id)
    if not cat or not self.cat_holds[cat] then return end
    self.cat_holds[cat][by_id or "default"] = nil
  end

  function q:push(bundle, opts2)
    local by = opts2 and opts2.by
    local ctx = opts2 and opts2.ctx
    if self:is_push_locked(by) then
      return self:_refuse_push("push", by, ctx)
    end
    local grp, err = normalize_bundle(bundle)
    if not grp then return false, err end
    if #self.groups >= self.max_len then
      return false, "queue_full"
    end
    for _, act in ipairs(grp) do
      if not act.id then
        act.id = self.next_id
        self.next_id = self.next_id + 1
      end
      act.category = act.category or "body"
      act.state = "queued"
    end
    self.groups[#self.groups + 1] = grp
    return true
  end

  function q:push_front(bundle, ctx, opts2)
    local by = opts2 and opts2.by
    if self:is_push_locked(by) then
      return self:_refuse_push("push_front", by, ctx)
    end
    local grp, err = normalize_bundle(bundle)
    if not grp then return false, err end
    for _, act in ipairs(grp) do
      if not act.id then
        act.id = self.next_id
        self.next_id = self.next_id + 1
      end
      act.category = act.category or "body"
      act.state = "queued"
    end
    if self.active then
      table.insert(self.groups, 1, self.active)
      self.active = nil
    end
    table.insert(self.groups, 1, grp)
    if ctx and not self:is_pop_locked() then
      self:_start_next(ctx)
    end
    return true
  end

  function q:cancel_category(cat, ctx, opts2)
    local by = opts2 and opts2.by
    if self:is_push_locked(by) then
      return self:_refuse_push("cancel_category", by, ctx)
    end
    local cancelled = 0
    if self.active then
      for i = #self.active, 1, -1 do
        local a = self.active[i]
        if a.category == cat and not a.uninterruptible then
          if a.cancel then a:cancel(ctx) end
          a.state = "cancelled"
          table.remove(self.active, i)
          cancelled = cancelled + 1
        end
      end
      if #self.active == 0 then self.active = nil end
    end
    for g = #self.groups, 1, -1 do
      local grp = self.groups[g]
      for i = #grp, 1, -1 do
        local a = grp[i]
        if a.category == cat and not a.uninterruptible then
          a.state = "cancelled"
          table.remove(grp, i)
          cancelled = cancelled + 1
        end
      end
      if #grp == 0 then
        table.remove(self.groups, g)
      end
    end
    return cancelled
  end

  function q:replace_category(cat, bundle, ctx, opts2)
    local by = opts2 and opts2.by
    if self:is_push_locked(by) then
      return self:_refuse_push("replace_category", by, ctx)
    end
    self:cancel_category(cat, ctx, opts2)
    return self:push(bundle, { by = by, ctx = ctx })
  end

  -- Immediate stop of current action(s). Queued items stay unless opts2.clear == true.
  -- Actions marked uninterruptible require opts2.force == true.
  -- Refused while push-locked unless opts2.by is a lock owner.
  function q:halt(ctx, opts2)
    local by = opts2 and opts2.by
    if self:is_push_locked(by) then
      return self:_refuse_push("halt", by, ctx)
    end
    local force = opts2 and opts2.force
    local clear_queue = opts2 and opts2.clear
    local stopped = 0
    if self.active then
      for i = #self.active, 1, -1 do
        local a = self.active[i]
        if force or not a.uninterruptible then
          if a.cancel then a:cancel(ctx) end
          a.state = "cancelled"
          table.remove(self.active, i)
          stopped = stopped + 1
        end
      end
      if #self.active == 0 then self.active = nil end
    end
    if clear_queue then
      for g = #self.groups, 1, -1 do
        local grp = self.groups[g]
        for i = #grp, 1, -1 do
          local a = grp[i]
          if force or not a.uninterruptible then
            a.state = "cancelled"
            table.remove(grp, i)
          end
        end
        if #grp == 0 then
          table.remove(self.groups, g)
        end
      end
    end
    return true, stopped
  end

  function q:clear(ctx, opts2)
    local by = opts2 and opts2.by
    if self:is_push_locked(by) then
      return self:_refuse_push("clear", by, ctx)
    end
    local force = opts2 and opts2.force
    if self.active then
      for _, a in ipairs(self.active) do
        if force or not a.uninterruptible then
          if a.cancel then a:cancel(ctx) end
          a.state = "cancelled"
        end
      end
      self.active = nil
    end
    self.groups = {}
    return true
  end

  function q:is_idle()
    return self.active == nil and #self.groups == 0
  end

  function q:current_kinds()
    local out = {}
    if self.active then
      for _, a in ipairs(self.active) do
        out[#out + 1] = a.kind or "action"
      end
    end
    return out
  end

  function q:_start_next(ctx)
    local guard = 0
    while not self.active and #self.groups > 0 and guard < 16 do
      guard = guard + 1
      local grp = table.remove(self.groups, 1)
      self.active = grp
      for _, a in ipairs(grp) do
        if a.state == "queued" then
          a.state = "running"
          a.elapsed = 0
          if a.start then
            local status = a:start(ctx)
            if status == "done" or status == "failed" then
              a.state = status
            end
          end
        end
      end
      -- Prune instantly finished actions
      for i = #grp, 1, -1 do
        local st = grp[i].state
        if st == "done" or st == "failed" or st == "cancelled" then
          table.remove(grp, i)
        end
      end
      if #grp == 0 then
        self.active = nil
      end
    end
  end

  function q:update(dt, ctx)
    if self:is_held() then
      return "held"
    end
    if not self.active then
      if self:is_pop_locked() then
        return "pop_locked"
      end
      self:_start_next(ctx)
    end
    if not self.active then
      return "idle"
    end

    local grp = self.active
    local running_left = 0
    for _, a in ipairs(grp) do
      if a.state == "running" and not self:is_held(a.category) then
        a.elapsed = (a.elapsed or 0) + dt
        local status = "running"
        if a.update then
          status = a:update(dt, ctx) or "running"
        end
        if a.timeout and a.elapsed > a.timeout and status == "running" then
          status = "done"
        end
        if status == "done" or status == "failed" or status == "cancelled" then
          a.state = status
          if a.finish then a:finish(ctx, status) end
        else
          running_left = running_left + 1
        end
      elseif a.state == "running" then
        running_left = running_left + 1
      end
    end

    if running_left == 0 then
      self.active = nil
      if #self.groups > 0 and not self:is_pop_locked() then
        self:_start_next(ctx)
      end
    end
    if self.active then return "running" end
    if self:is_pop_locked() then return "pop_locked" end
    return "idle"
  end

  return q
end

return M
