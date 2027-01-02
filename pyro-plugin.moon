{
  name: "adm"
  version: "0.5.0"
  description: "ADM — Standalone pure-Lua adventure middleware for pyro.game (world/draw fixed-tick loop, room/walk-area, camera projection, actors/8-dir v0.3 common motions, variants, rewind, hotspots, ActionQueue, dialog, menu, cutscene, save)"
  author: "movablecode"
  min_pyro: "0.9.34"
  entry: "init.lua"
  vm: "main"
  standalone: true

  permissions: {
    fs: true
  }
}
