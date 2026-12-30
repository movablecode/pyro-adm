-- core/debug_output.lua — Thin fail-open bridge to Pyro's core Debug Output tab
-- Uses `pyro.debug_output.open({ title = ... })` and `pyro.debug_output.log(level, msg)`
-- (Pyro v0.9.13+). Silently no-ops on older Pyro builds or headless test runs.

local M = {}

local CORE_LEVEL_MAP = {
  info  = "info",
  warn  = "warn",
  err   = "error",
  error = "error",
  print = "print",
}

local last_err = nil

function M.open(title)
  if pyro and pyro.debug_output and type(pyro.debug_output.open) == "function" then
    local ok, res = pcall(pyro.debug_output.open, { title = title or "Debug Output: pyro-adventure" })
    return ok and res ~= false
  end
  return false
end

function M.log(level, msg)
  if pyro and pyro.debug_output and type(pyro.debug_output.log) == "function" then
    local core_lvl = CORE_LEVEL_MAP[tostring(level or "info"):lower()] or "info"
    local ok = pcall(pyro.debug_output.log, core_lvl, tostring(msg))
    return ok
  end
  return false
end

function M.info(msg)  return M.log("info", msg) end
function M.warn(msg)  return M.log("warn", msg) end
function M.error(msg) return M.log("error", msg) end

function M.error_once(msg)
  local s = tostring(msg)
  if s ~= last_err then
    last_err = s
    return M.log("error", s)
  end
  return false
end

function M.reset_last_error()
  last_err = nil
end

return M
