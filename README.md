# pyro-adventure (`v0.2.0`)

Multi-style adventure & first-person dungeon RPG middleware plugin for **pyro** supporting **Sierra**, **LucasArts**, **Revolution**, and **First-Person RPG** (`first_person_rpg`) style profiles over a shared declarative data format and fullscreen scene/narration model.

## Layout
- `pyro-plugin.moon` / `init.lua` — pyro plugin entry (`adv:play`, pack launcher, `M.reload`)
- `core/` — pure Lua 5.1 / LuaJIT runtime (`conditions`, `profile`, `runtime`, `dialogue`, `inventory`, `scene`, `save`, `input`, `render`)
- `core/profiles/` — `sierra.lua`, `lucasarts.lua`, `revolution.lua`, `first_person_rpg.lua`
- `modules/` — optional extensions (`dungeon.lua`, `rpg.lua`, `combat.lua`)
- `packs/` — `_template/`, `smoke/`, `rpg_smoke/`
- `tools/` — `validate.lua`, `audit.lua`, `sim.lua`
- `tests/` — LuaJIT unit & cross-profile integration tests

## Run Validator, Audit, Sim & Tests
```bash
luajit tools/validate.lua packs/smoke
luajit tools/validate.lua packs/rpg_smoke
luajit tools/audit.lua packs/smoke
luajit tools/sim.lua
for t in tests/test_*.lua; do luajit "$t"; done
```
