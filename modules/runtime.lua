-- plugins/local/adm/modules/runtime.lua
-- Thin compatibility facade over the split runtime modules:
--   modules.boot     (new_game, launch, run_game, ending continue, start/stop)
--   modules.assets   (preload, apply_*, hot reload)
--   modules.behavior (idle pools, autonomy roam, rare idle)
--   modules.input    (mouse, hover, wheel, keyboard routing)

local boot_mod = require("modules.boot")

return {
  RELOAD_INTERVAL = boot_mod.RELOAD_INTERVAL,
  ROAM_IDLE_TIMEOUT_S = boot_mod.ROAM_IDLE_TIMEOUT_S,
  new_game = boot_mod.new_game,
  launch = boot_mod.launch,
  run_game = boot_mod.run_game,
}
