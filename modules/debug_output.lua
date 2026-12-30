-- modules/debug_output.lua — Thin fail-open wrapper over Pyro's core Debug Output tab
-- Uses ONLY `pyro.debug_output.open({ title = ... })` and `pyro.debug_output.log(level, msg)`.
-- Zero dependency on ACM or custom TUI tabs.

local M = {}

local function normalize_level(level)
  local l = tostring(level or "info"):lower()
  if l == "error" or l == "err" or l == "stderr" then return "error" end
  if l == "warn" or l == "warning" then return "warn" end
  if l == "print" or l == "stdout" then return "print" end
  return "info"
end

function M.new(opts)
  opts = opts or {}
  local dbg = {
    enabled = (opts.debug_output ~= false),
    title = opts.debug_output_title or "Debug Output: ADM",
    entries = {},
    max_entries = opts.debug_output_max_lines or 200,
    opened = false,
  }

  function dbg:open()
    if not self.enabled then return false end
    if pyro and pyro.debug_output and type(pyro.debug_output.open) == "function" then
      local ok, res = pcall(pyro.debug_output.open, { title = self.title })
      if ok then
        self.opened = (res ~= false)
        return self.opened
      end
    end
    return false
  end

  function dbg:log(level, msg)
    if not self.enabled then return false end
    local lvl = normalize_level(level)
    local text = tostring(msg)
    self.entries[#self.entries + 1] = { level = lvl, msg = text }
    if #self.entries > self.max_entries then
      table.remove(self.entries, 1)
    end
    if pyro and pyro.debug_output and type(pyro.debug_output.log) == "function" then
      local ok = pcall(pyro.debug_output.log, lvl, text)
      return ok
    end
    return false
  end

  function dbg:info(msg) return self:log("info", msg) end
  function dbg:warn(msg) return self:log("warn", msg) end
  function dbg:error(msg) return self:log("error", msg) end

  return dbg
end

return M
