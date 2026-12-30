# pyro-adventure (`v0.2.0`)

Multi-style adventure & first-person dungeon RPG middleware plugin for **pyro** supporting **Sierra**, **LucasArts**, **Revolution**, and **First-Person RPG** (`first_person_rpg`) style profiles over a shared declarative data format and fullscreen scene/narration model.

## Layout
- `pyro-plugin.moon` / `init.lua` — pyro plugin entry (`adv:play`, pack launcher, `M.reload`)
- `core/` — pure Lua 5.1 / LuaJIT runtime (`conditions`, `profile`, `runtime`, `dialogue`, `inventory`, `scene`, `save`, `input`, `render`)
- `core/profiles/` — `sierra.lua`, `lucasarts.lua`, `revolution.lua`, `first_person_rpg.lua`
- `modules/` — optional extensions (`dungeon.lua`, `rpg.lua`, `combat.lua`)
- `packs/` — built-in example/template packs (`_template/`, `smoke/`, `rpg_smoke/`)
- `tools/` — `validate.lua`, `audit.lua`, `sim.lua`, `release.sh`
- `tests/` — LuaJIT unit & cross-profile integration tests

## External Game Packs (Dependencies)
Game packs such as `adventure-pack-kq4` ship as separate pyro plugins declaring:
```moon
dependencies: {
  adventure: ">=0.2.0"
}
```
`runtime.list_packs()` automatically discovers both bundled `packs/*` and sibling plugin directories (`plugins/installed/*`, `plugins/local/*`) containing `pack.lua`.

## Quick Start
```bash
luajit tools/validate.lua packs/smoke
luajit tools/audit.lua packs/smoke
luajit tools/sim.lua
for t in tests/test_*.lua; do luajit "$t"; done
bash tools/release.sh
```
See [MANUAL.md](MANUAL.md) and [PACK_SPEC.md](PACK_SPEC.md).

## Robust Code
ADM follows Pyro's **`docs/PYRO_ROBUSTNESS.md`** reliability principles (fail-open optional features, data-driven limits, boundary validation, errors as data, bounded loops). See **`docs/ADM_ROBUSTNESS.md`** and the **Robust Code Checklist & Audit** section in `MANUAL.md`.
