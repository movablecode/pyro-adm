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

## Optional Modules (`modules/` — A2)
Enable modules in `pack.lua` via `modules = { dungeon = true, rpg = true, combat = true }`:
- `data/dungeon.lua` (`modules/dungeon.lua`): grid `{ w, h }`, `start_cell`, `start_facing`, `cells[id] = { x, y, image, walls={n,e,s,w}, exits={ dir={cell, locked} } }`.
- `data/party.lua` & `data/progression.lua` (`modules/rpg.lua`): `members = { { id, name, hp, max_hp, mp, max_mp, str, dex, def, level, xp, spells, equipment } }`, level-up `thresholds` and `growth`.
- `data/spells.lua` & `data/encounters.lua` (`modules/combat.lua`): turn-based commands (`attack`/`spell`/`item`/`flee`), seeded deterministic RNG, `on_win`/`on_lose` actions.

## Audit & Hot Reload
```bash
luajit tools/audit.lua packs/<pack_id>
```
Reports unused `line_id` keys and unreferenced files under `assets/`.
Call `runtime.reload(st)` to reload pack `data`, `lines`, and `hooks` while preserving runtime state (`flags`, `vars`, `inventory`, `pos`, `party`, `clock`).

## External Plugin Packs & Dependencies (`v0.2.0`)
Instead of bundling full games inside `adventure`, distribute each game as a separate pyro plugin package (e.g. `adventure-pack-kq4`):
- Place `pack.lua`, `data/`, `text/`, `assets/` at the plugin root.
- Declare `dependencies: { adventure: ">=0.2.0" }` in `pyro-plugin.moon` so pyro installs `adventure` automatically first.
- `core/runtime.lua` (`M.list_packs`) scans both:
  1. Built-in packs under `<adventure_root>/packs/*`
  2. Sibling installed/local plugins (`plugins/installed/*`, `plugins/local/*`) containing `pack.lua`
- Directory listing prefers `pyro.fs.list_dir` and falls back to `io.popen` for headless LuaJIT tests.
