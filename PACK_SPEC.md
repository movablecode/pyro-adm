# pyro-adventure — Pack Author Specification (`v0.1.0`)

A game pack lives under `packs/<pack_id>/` and is loaded by `core/runtime.lua` (`runtime.load_pack(pack_dir)`).

## Directory Layout
```
packs/<pack_id>/
  pack.lua
  data/
    rooms.lua
    exits.lua
    hotspots.lua
    items.lua
    topics.lua
    dialogue_trees.lua
    scenes.lua
  text/ko/lines.lua
  assets/
```

## `pack.lua`
```lua
return {
  id = "smoke",
  title = "Smoke Test Pack",
  version = "0.1.0",
  profile = "sierra", -- sierra | lucasarts | revolution
  start_room = "entry",
  start_clock = { day = 1, hour = 19, minute = 0 },
  modules = {},
  data = {
    rooms = "data.rooms",
    exits = "data.exits",
    hotspots = "data.hotspots",
    items = "data.items",
    topics = "data.topics",
    dialogue_trees = "data.dialogue_trees",
    scenes = "data.scenes",
  },
  lines = "text.ko.lines",
  assets = "assets/",
}
```

## Validation
Run:
```bash
luajit tools/validate.lua packs/<pack_id>
```
Checks profile validity, `start_room`, room reachability, `line_id` existence across hotspots/items/topics/dialogue trees/scenes, and asset file existence.

## Strings & Lua 5.1 Compatibility
- Reference all display text via `line_id` keys in `text/ko/lines.lua`.
- Target Lua 5.1 / LuaJIT (use `["goto"]` for dialogue tree transitions, never bare `goto`).
