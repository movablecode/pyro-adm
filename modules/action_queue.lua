-- modules/action_queue.lua — Category-aware deterministic ActionQueue for ADM actors
-- Supports push (tail), push_front (urgent), cancel_category, hold/release, and tick update.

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

function M.new(opts)
  opts = opts or {}
  local q = {
    max_len = opts.max_len or 64,
    groups = {},       -- queued groups (array of action arrays)
    active = nil,      -- currently running group
    holds = {},        -- global hold ref set
    cat_holds = {},    -- category -> ref set
    next_id = 1,
  }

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

  function q:push(bundle)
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

  function q:push_front(bundle, ctx)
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
    if ctx then
      self:_start_next(ctx)
    end
    return true
  end

  function q:cancel_category(cat, ctx)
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

  function q:replace_category(cat, bundle, ctx)
    self:cancel_category(cat, ctx)
    return self:push(bundle)
  end

  function q:clear(ctx, opts2)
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
      if #self.groups > 0 then
        self:_start_next(ctx)
      end
    end
    return self.active and "running" or "idle"
  end

  return q
end

return M
