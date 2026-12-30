-- init.lua — pyro-adventure middleware plugin entry (Lua 5.1 / LuaJIT)

local runtime = require("core.runtime")
local profile_mod = require("core.profile")
local render_mod = require("core.render")
local input_mod = require("core.input")
local dialogue_mod = require("core.dialogue")
local inventory_mod = require("core.inventory")
local scene_mod = require("core.scene")
local save_mod = require("core.save")
local debug_output = require("core.debug_output")

local M = {}
M.VERSION = "0.2.0"
M.list_packs = runtime.list_packs
M.runtime = runtime
M.profile = profile_mod
M.render = render_mod
M.input = input_mod
M.dialogue = dialogue_mod
M.inventory = inventory_mod
M.scene = scene_mod
M.save = save_mod
M.debug_output = debug_output

local active_state = nil

function M.reload()
  if active_state then
    local ok, err = runtime.reload(active_state)
    if ok then
      debug_output.info("ADM reload OK")
    else
      debug_output.error("ADM reload failed: " .. tostring(err))
    end
    return ok, err
  end
  return false, "no_active_state"
end

function M.launch(pack_dir, profile_override)
  pack_dir = pack_dir or "packs/smoke"
  local pack, err = runtime.load_pack(pack_dir, { profile = profile_override })
  if not pack then
    debug_output.open("Debug Output: pyro-adventure")
    debug_output.error("ADM load_pack failed (" .. tostring(pack_dir) .. "): " .. tostring(err))
    return nil, err
  end
  local st = runtime.new_state(pack, profile_override)
  active_state = st
  debug_output.reset_last_error()
  debug_output.open("Debug Output: " .. (pack.title or "pyro-adventure"))
  debug_output.info(string.format(
    "ADM v%s launch: title=%q pack=%s profile=%s %dx%d",
    M.VERSION,
    tostring(pack.title or "pyro-adventure"),
    tostring(pack_dir),
    tostring(st.profile and st.profile.id or "default"),
    st.profile and st.profile.resolution and st.profile.resolution.w or 0,
    st.profile and st.profile.resolution and st.profile.resolution.h or 0
  ))
  return st, nil
end

function M.state()
  return active_state
end

function M.open_launcher(pack_dir, profile_override)
  local packs = runtime.list_packs("packs")
  pack_dir = pack_dir or (packs[1] and packs[1].dir) or "packs/smoke"
  if pyro and pyro.game and type(pyro.game.open) == "function" then
    local st, err = M.launch(pack_dir, profile_override)
    if not st then return nil, err end
    return pyro.game.open({
      title = st.pack.title or "pyro-adventure",
      width = st.profile.resolution.w,
      height = st.profile.resolution.h,
      on_click = function(x, y, btn)
        local ok, err = pcall(input_mod.handle_click, st, x, y, btn)
        if not ok then debug_output.error("on_click: " .. tostring(err)) end
      end,
      on_hover = function(x, y)
        local ok, err = pcall(input_mod.hover, st, x, y)
        if not ok then debug_output.error_once("on_hover: " .. tostring(err)) end
      end,
      on_tick = function(dt)
        local ok, err = pcall(scene_mod.tick, st, dt)
        if not ok then debug_output.error_once("on_tick: " .. tostring(err)) end
      end,
      on_render = function(px)
        local ok, err = pcall(render_mod.render, st, px)
        if not ok then debug_output.error_once("on_render: " .. tostring(err)) end
      end,
    })
  end
  return M.launch(pack_dir, profile_override)
end

if pyro and type(pyro.command) == "function" then
  pyro.command("adv:play", M.open_launcher, "Adventure: Play / Launch Pack")
end

return M
