--- Tiered idle choice: plain idle is the norm, the rest get rarer tier by tier.
--- All times are seconds of "quiet" (no player input, no dialog).
local M = {}

M.DEFAULTS = {
  -- order matters: rarest first
  { name = "sigh", after = 120, gap = 360 },
  { name = "signature", after = 180, gap = 300 },
  { name = "very_bored", after = 100, gap = 120 },
  { name = "bored", after = 40, gap = 45 },
}
M.MIN_SPACING = 30 -- never two special idles closer than this

--- pools = { plain = {front={},back={}}, bored = {...}, very_bored = {...}, signature = {...} }
function M.new(pools, tiers)
  local s = { pools = pools or {}, tiers = tiers or M.DEFAULTS, quiet = 0, clock = 0, last = {}, last_any = nil, last_clip = nil }

  function s:update(dt) self.clock = self.clock + dt; self.quiet = self.quiet + dt end
  function s:touch() self.quiet = 0 end

  --- side = "front"|"back"; rand() -> [0,1). Returns clip id (or nil), tier name.
  function s:pick(side, rand)
    local function choose(name)
      local pool = self.pools[name] and self.pools[name][side]
      if not pool or #pool == 0 then return nil end
      local i = 1 + math.floor((rand and rand() or math.random()) * #pool)
      if i > #pool then i = #pool end
      if pool[i] == self.last_clip and #pool > 1 then i = (i % #pool) + 1 end
      return pool[i]
    end
    if not self.last_any or self.clock - self.last_any >= M.MIN_SPACING then
      for _, t in ipairs(self.tiers) do
        local waited = not self.last[t.name] or self.clock - self.last[t.name] >= t.gap
        if self.quiet >= t.after and waited then
          local clip = choose(t.name)
          if clip then
            self.last[t.name], self.last_any, self.last_clip = self.clock, self.clock, clip
            return clip, t.name
          end
        end
      end
    end
    local clip = choose("plain")
    self.last_clip = clip
    return clip, "plain"
  end

  return s
end

return M
