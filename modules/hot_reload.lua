-- modules/hot_reload.lua — Generic configurable file-polling hot reloader.
-- Zero game-specific values: caller supplies watch entries { path, on_change } and interval.

local M = {}

local function read_text(path)
  if not path then return nil end
  local f = io.open(path, "r")
  if not f then return nil end
  local s = f:read("*a")
  f:close()
  return s
end

function M.new(opts)
  opts = opts or {}
  local watcher = {
    enabled = (opts.enabled == true),
    interval = tonumber(opts.interval) or 1.0,
    timer = 0,
    watches = {},
  }

  function watcher:add(path, on_change, tag)
    if type(path) ~= "string" or path == "" then return false end
    if type(on_change) ~= "function" then return false end
    self.watches[#self.watches + 1] = {
      path = path,
      on_change = on_change,
      tag = tag,
      last_text = read_text(path),
    }
    return true
  end

  function watcher:set_enabled(flag)
    self.enabled = (flag == true)
    self.timer = 0
  end

  function watcher:poll()
    if #self.watches == 0 then return false, 0 end
    local changed = 0
    for _, w in ipairs(self.watches) do
      local text = read_text(w.path)
      if text and text ~= w.last_text then
        local ok = w.on_change(w.path, text, w)
        if ok ~= false then
          w.last_text = text
          changed = changed + 1
        end
      end
    end
    return changed > 0, changed
  end

  function watcher:update(dt)
    if not self.enabled or #self.watches == 0 then return false end
    self.timer = self.timer + (dt or 0)
    if self.timer >= self.interval then
      self.timer = self.timer - self.interval
      return self:poll()
    end
    return false
  end

  if type(opts.watches) == "table" then
    for _, entry in ipairs(opts.watches) do
      if type(entry) == "table" then
        watcher:add(entry.path, entry.on_change, entry.tag)
      end
    end
  end

  return watcher
end

return M
