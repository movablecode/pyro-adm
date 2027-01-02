# pyro-adm

Standalone pure-Lua adventure middleware for `pyro.game` (`pyro >= 0.9.34`, the version 0.5.0 was verified on).
Independent sibling plugin to `pyro-acm` — **zero dependency on ACM**.

## Modules
- `modules/debug_output.lua` — Fail-open wrapper over Pyro core `pyro.debug_output`
- `modules/loop.lua` — SCUMM-style 9-slot scheduler with fixed `1/60s` ticks, half-tick rounding, `max_accum`, and room-transition input guard
- `modules/projection.lua` — Flat-floor pinhole camera projection (`z_to_y`, `y_to_z`, `height_px`, `scale`)
- `modules/action_queue.lua` — Category-aware `ActionQueue` (`push`, `push_front`, `cancel_category`, `hold/release`, owner-keyed `pop_lock` / `push_lock` sets, `halt`)
- `modules/actions.lua` — Core actions (`walk` with path smoothing / measured `move_px_per_frame` / `start-loop-stop` / `walk_pairs`, `face`, `wait`, `look`, `talk`, `use`)
- `modules/world.lua` — Room loader, `walk_area` polygon containment/clamping, obstacle push-out, depth/camera scale
- `modules/actor.lua` — Entity + 8-dir (`5 canonical + 3 flip`) v0.3 common motions, variants, rewind, hubs, overrides, `frame_steps`, anchor-flipped bounds
- `modules/hotspot.lua` — Pixel-coordinate hit-testing (shared single source of truth for ADMEX)
- `modules/dialog.lua` — Intent-only script/dialog runner (`say`, `ask`, `choose`, `set_flag`, `require_flag`/`else_text`, `target` facing, `voice_anims`, `manages_speaker_state`)
- `modules/presentation.lua` — Built-in ADM presentation styles (`box_overhead` speech box, `near_speakers` choices, paginated `narration` with configurable speaker IDs, UTF-8 wrapping & auto-advance timing)
- `modules/menu.lua` — Generic radial + expandable vertical list context menu
- `modules/cutscene.lua` — Data-driven cutscene timeline player (panels, SFX text slam, shake, pause, dialogue, `pyro.sound`, APNG/sprite video frames)
- `modules/styles.lua` — Presentation style registry (`register` / `select` / presets `modern` & `classic_scumm` stub / per-role overrides, including `inventory = "drawer"` and `dock = "corner_fan"`)
- `modules/save.lua` — Pure-data snapshot save/load (no coroutine serialization) plus pure-Lua JSON slot file persistence
- `modules/renderer.lua` — `pyro.game` renderer with read-only `capture_snapshot` / `draw_snapshot`, built-in speech/choice/narration drawing, APNG anim support, `preload`, `clear_sprites`, soft shadows, `midground_draw`
- `modules/world_state.lua` — Persistent world-level character registry & door-to-door travel (single-room placement, visible/off-screen transit, optional off-screen autonomy)
- `modules/character_interact.lua` — Character-owned click target, pie menu, look lines, talk resolution, and dynamic `talk_stand`
- `modules/click_dispatch.lua` — Generic click dispatch, context-menu execution, door/talk/look interaction queueing, and pending-interaction cancellation (`inst:configure_click_dispatch(cfg)`)
- `modules/autonomy.lua` — Unified character autonomy manager (`manual`, `idle_roam`, `free` POI roaming, and in-place `wallpaper` tiered idle rotation via `modules/idle.lua`)
- `modules/idle.lua` — Tiered idle clip selector (`plain`, `bored`, `very_bored`, `signature`)
- `modules/state.lua` — Flag/item requirement checks & effect helpers
- `modules/puzzle.lua` — Declarative hotspot/item/talk/on-enter puzzle script runner (including `move`/`moves`)
- `modules/layers.lua` — Z-ordered input/overlay layer dispatcher & system HUD mode
- `modules/inventory.lua` — Drawer inventory UI & item-use lookup (with character-bound menu fallback)
- `modules/dock.lua` — Bottom-right corner dock with fan-out animation, save/load/log/settings/game modals, and data-driven `labels`
- `modules/theme.lua` — Neutral theme token helpers (`resolve`, `mix_hex`, `lighten`, `darken`, `with_alpha`)
- `modules/intro_card.lua` — Character intro card overlay (`wide` / `full` styles, parallax entry, skip, `preview()` without flag mutation)
- `modules/expression_cut.lua` — Side-panel expression cut overlay (slide-in, hold, slide-out, fail-open image loading)
- `modules/modal_play.lua` — Close-up mini-room overlay with outline-free hover (surround dim, soft additive glow, sprite brighten, pointer cursor, debug hit toggle)
- `modules/ending_screen.lua` — Declarative chapter-ending overlay (`restart` / `continue` actions)
- `modules/game_settings.lua` — Game settings parsing, validation, defaults merge, and hot-reload diff/apply
- `modules/hot_reload.lua` — File change detection utility for hot reloading
- `modules/doors.lua` — Door open/close/shake frame state, drawing, and logging
- `modules/dialog_chain.lua` — Chained dialog/talk-node runner
- `modules/slider.lua` — Generic UI slider widget
- `modules/talk_mouth.lua` — Talking mouth animation frame helpers
- `modules/json.lua` — Pure-Lua JSON encoder/decoder
- `modules/text_db.lua` — Localized string table loader and lookup
- `modules/game_loader.lua` — Game pack loader (`game.lua`, manifest, settings, places, scripts, text DB)
- `modules/motion.lua` — Motion loader, subsampling, motion map builder, walk speed measurement, turn steps, clip actions
- `modules/assets.lua` — Sprite/motion preloading, manifest/place/interact apply, hot-reload watcher
- `modules/behavior.lua` — Player idle pool, autonomy/roam wiring, rare idle evaluation & playback
- `modules/input.lua` — Mouse/hover/move/click/keyboard routing to active UI, dialogs, and hotkeys
- `modules/room_builder.lua` — Initial room list and actor definition builder from loaded game pack
- `modules/scene_builder.lua` — Hotspot-to-NPC conversion, room parts, cursor/hover labels, midground/HUD callbacks
- `modules/scene_setup.lua` — `inst.scene.setup` wiring (styles, UI labels, fonts, palette, lifecycle hooks)
- `modules/events.lua` — Cutscene/event playback (`play_event`) and ending-screen continue cleanup
- `modules/boot.lua` — Game pack loading, `adm.new`, subsystem wiring (`new_game`), start/stop, `launch`/`run_game`
- `modules/runtime.lua` — Compatibility facade forwarding to `modules/boot.lua`

## Using ADM as a Dependency
ADM is designed to be installed once as a sibling plugin (e.g. `plugins/installed/adm` or `plugins/local/adm`) and depended on by games.

1. Declare the dependency in your game's `pyro-plugin.moon`:
   ```moon
   dependencies: {
     adm: ">=0.5.0"
   }
   ```
2. Resolve the sibling ADM plugin directory (do not embed a copy of ADM inside the game) and prepend it to `package.path` so ADM's internal `require("modules.*")` calls resolve cleanly:
   ```lua
   local function prepend_path(dir)
     local entry = dir .. "/?.lua;" .. dir .. "/?/init.lua;"
     if not package.path:find(entry, 1, true) then
       package.path = entry .. package.path
     end
   end
   -- Probe ../adm, ../../installed/adm, ../../local/adm, etc.
   prepend_path(adm_dir)
   local adm = dofile(adm_dir .. "/init.lua")
   ```
   When loading `adm` directly from another path, `init.lua` also bootstraps its own directory onto `package.path` automatically via `debug.getinfo`.
3. Launch your game pack via the high-level runtime or the low-level instance API:
   - High-level: `adm.run_game(ROOT_DIR .. "/game.lua", { root_dir = ROOT_DIR, plugin_dir = ROOT_DIR })`
   - Low-level: `local inst = adm.new({ ... })` (compatible with games targeting `>=0.2.0`).

### Dialog Auto-Advance (`dialog_auto_advance`)
Starting in **0.5.0**, non-narration dialog lines auto-advance by default using `presentation.line_duration(text)` (minimum `1.5s`). Earlier versions (e.g. `0.2.0`) left lines open until the player clicked.

To keep dialog lines open until the player clicks/advances, set `dialog_auto_advance = false` at the game level:
- `adm.new({ dialog_auto_advance = false })`
- `inst:load_data({ pack = { dialog_auto_advance = false, ... }, ... })`
- `game.lua`: `dialog_auto_advance = false` (passed through `modules/boot.lua`)

Per-step options always win over the game-level setting:
- `timeout = <seconds>` or `auto_advance = true` forces auto-advance even when `dialog_auto_advance = false`.
- `timeout = false` or `auto_advance = false` keeps a single line open even when `dialog_auto_advance = true`.
- Narration lines never auto-advance.

## Docs
- `docs/direction.md` — Direction library model, "department store" rule, and "selection over replacement" architecture
- `docs/catalog.md` — Selectable presentation styles by role, inputs, and status
- `docs/pie-menu.md` — Radial pie menu operating rules and appearance constraints
- `docs/core-loop.md` — World-tick / draw-tick separation, half-tick rounding, and loading-time clock rule
- `docs/migration-plan.md` — Candidates for migrating reusable mechanisms from game scripts into ADM, plus `classic_scumm` design
- `design/8dir-direction-model.md` — 8-direction motion model
- `design/v0.3-common-motions.md` — v0.3 common motions design

## Presentation Standard
ADM owns all presentation styles inside the library. Games select styles declaratively via `inst.scene.setup { style = "modern", speech = "box_overhead", choices = "near_speakers", actors = { ... } }` and send intent only (`say(actor, text)`, `ask(options, callback)`).
- 원하는 연출이 없으면 게임에 직접 그리지 않고 **ADM 에 새 방식을 추가한다.**
- `set_presenter` / `presenter_draw` 는 옛 게임 호환용 **폐기 예정(deprecated)** 기능이며 권장하지 않는다 (사용 시 경고 1회 출력).

## Character Control API (`lock_pop`, `lock_push`, `halt`)
Player and NPC characters share the exact same queue-lock and halt API on both `ActionQueue` and `Actor` (plus `inst` convenience helpers):

- **Owner-keyed pop-lock** (`lock_pop(owner)`, `unlock_pop(owner)`, `is_pop_locked()`): finishes the currently running action, then pops nothing more from the queue until every owner releases.
- **Owner-keyed push-lock** (`lock_push(owner)`, `unlock_push(owner)`, `is_push_locked(by)`): refuses `push`, `push_front`, `replace_category`, `cancel_category`, `clear`, `halt`, and player click walks from non-owners (`return false, "push_locked"` with one debug log line). Owners pass `by = <owner>`.
- **Combined lock helpers** (`actor:lock(owner, { pop = true, push = true })`, `actor:unlock(owner, opts)`, `actor:is_locked()`, `actor:locks_summary()`).
- **Immediate halt** (`actor:halt(ctx, { clear = false, force = false, by = owner })`): stops the active action immediately and returns the character to `idle`. Queued items stay unless `clear = true`. Actions marked `uninterruptible = true` require `force = true`. Refused while push-locked unless `by` is an owner.
- **Instance helpers**: `lock_character`, `unlock_character`, `lock_characters`, `unlock_characters`, `lock_all`, `unlock_all`, `halt_character`, `is_actor_locked`, `get_active_locks`, `assert_no_locks`, `release_overlay_locks`, `release_all_locks`.
- **Declarative script commands** (supported in `dialog` steps and `puzzle` `on_enter` entries via `apply_halt_spec`, `apply_lock_spec`, `apply_unlock_spec`):
  ```lua
  halt   = "npc_a"
  halt   = { who = "npc_a", clear = true, force = false, by = "scene_1" }
  halts  = { "npc_a", { who = "npc_b", clear = true } }
  lock   = { who = "npc_a", owner = "scene_1", pop = true, push = true }
  lock   = { who = "*", owner = "ending" }
  unlock = { who = "npc_a", owner = "scene_1" }
  ```
- **Overlay participant locks**: `dialog`, `menu`, `modal_play`, `intro_card`, `cutscene`, `dock_modal`, `inventory_drawer`, `transition`, and `ending_screen` automatically lock only their participating characters (uninvolved NPCs stay unlocked and running) and release on close/finish/skip/room change.
- **Unified autonomy**: `autonomy:register_actor(actor, { mode = "idle_roam" | "manual" | "free" | "wallpaper", ... })` works identically for player and NPCs; each actor is governed by its own queue locks rather than a global player-busy list.
- **System HUD**: F10 detail mode (`layers.draw_system_stats`) displays active lock holders (`locks: (none)` or `locks (N): <actor>: pop=... push=...`).

## Changelog
- **0.5.0**
  - Extracted game runtime & loader subsystems into ADM modules: `boot.lua`, `runtime.lua`, `game_loader.lua`, `game_settings.lua`, `json.lua`, `text_db.lua`, `motion.lua`, `assets.lua`, `behavior.lua`, `input.lua`, `room_builder.lua`, `scene_builder.lua`, `scene_setup.lua`, `events.lua`, `doors.lua`, `dialog_chain.lua`, `hot_reload.lua`, `slider.lua`, `talk_mouth.lua`.
  - **Behaviour change**: Dialog auto-advance (`presentation.line_duration(text)`) is now enabled by default for non-narration lines. Added game-level `dialog_auto_advance` option (default `true`) in `adm.new`, `load_data` (`pack.dialog_auto_advance`), and `game.lua` (`modules/boot.lua`); per-step `timeout` / `auto_advance` settings still take precedence.
  - Games now run as thin bootstraps declaring `dependencies: { adm: ">=0.5.0" }` and calling `adm.run_game(...)` against a sibling `installed/adm` or `local/adm` plugin.
  - Added tests for click-stuck recovery, dock quit behavior, lock lifetime, turn-wait-click, slider, and talk-turn.
  - Updated `VERSION` to `"0.5.0"` in `pyro-plugin.moon` and `init.lua`.
- **0.4.1** (local working tree)
  - Added unified `inst:restart_game(restart_opts)` (clears dialog/history/choices, menu, inventory drawer, dock, ending screen, modal play, expression cuts, flags/inventory/counters/logs, pending/hover/idle/transition state, and locks; resets world state and enters `start_room_id`/`start_pos`/`start_dir`).
  - Added `modules/click_dispatch.lua` (`inst:configure_click_dispatch(cfg)`) for generic click dispatch, context-menu opening/execution, door sequences, and pending-interaction helpers. Added `tests/test_restart_and_click_dispatch.lua` with neutral data.
  - Merged owner-keyed queue locks (`lock_pop`, `lock_push`), `halt`, overlay participant locks, unified autonomy (`idle_roam`/`manual`), declarative `halt`/`lock`/`unlock` script commands, and F10 lock HUD readout. Added `tests/test_locks.lua` with neutral data.
  - Merged generic mechanisms into ADM with neutral defaults and data-driven configuration: `world_state`, `character_interact`, `walk_around` standing-actor footprints and depth-offset A* routing, `autonomy` wallpaper tiered idle rotation, `modal_play` outline-free hover (surround dim, soft glow, pointer cursor, debug key toggle), `theme`, `intro_card`, paginated `narration` (configurable speaker IDs via `presentation.set_narration_speakers`), `expression_cut`, `dock` (data-driven `labels`), `ending_screen`, `inventory`, `layers`, `puzzle`, `state`, and JSON file persistence in `save.lua`.
  - Preserved `VERSION = "0.4.1"` and all existing test assertions; added `tests/test_mechanisms.lua` with neutral sample data.
- **0.4.0**
  - Merged game-verified ADM from a test game build while preserving all v0.3.0 features (`variants`, `rewind`, `snap_idle_dir`, v0.3 lowercase `clip_ids`, `design/v0.3-common-motions.md`).
  - Fixed-tick world loop (`1/60s`, half-tick rounding) decoupled from read-only `draw_tick()` snapshots (`capture_snapshot`, `draw_snapshot`, `set_draw_cap`).
  - Loading-time rule: world clock starts on the first `on_frame` turn, plus `inst:reset_world_clock([now])` / `loop:reset_clock()` for room transitions and heavy loads.
  - Added `modules/projection.lua`, `modules/menu.lua`, `modules/cutscene.lua`.
  - Extended `actor.lua` (`hubs`, `set_override`/`clear_override`, `frame_steps`, `override_speed`, anchor-flipped `bounds`), `actions.lua` (path smoothing, measured `move_px_per_frame`, `start`/`loop`/`stop` phases, `walk_pairs`, camera depth walk), `world.lua` (camera scale + obstacle push-out), `dialog.lua` (`manages_speaker_state`), `renderer.lua` (`preload`, `clear_sprites`, shadows, `midground_draw`).
  - Added `docs/core-loop.md` and `docs/migration-plan.md`.
- **0.3.0** — v0.3 common motions (`variants`, `rewind`, `snap_idle_dir`, v0.3 `clip_ids`).
- **0.2.0** — 8-direction motion model (5 canonical + 3 flip).
- **0.1.0** — Initial standalone pure-Lua ADM.

## Sample Pack: `adm-dummy-quest`
Minimal 1-room, 2-actor, 2-hotspot dummy game (`samples/adm-dummy-quest/`) verifying walk/talk/look/use, dialog flow, flags, and save/restore.
- Launch from Pyro Command Palette: **`ADM: Play adm-dummy-quest`** (`adm:dummy`)
- Controls: left-click (smart WALK/TALK/LOOK/USE), right-click (`USE`), `1-4` (select verb), `Space`/`Enter`/click (advance dialog), `F1` (toggle walk-area/hotspot debug overlay).

## Tests
```sh
luajit tests/run_all.lua
```
