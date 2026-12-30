# ADM Robustness Principles (`ADM_ROBUSTNESS.md`)

> **Core rule:** A hardcoded limit, a validation check, or an environment difference (missing files, sandboxed OS, malformed pack data) must **never crash or freeze** an ADM adventure game.

Aligned with Pyro core's **`docs/PYRO_ROBUSTNESS.md`**, ADM (`pyro-adventure`) enforces six principles across its runtime and adventure packs:

| # | Principle | Rule for ADM & Packs |
|---|---|---|
| **1** | **Fail-open optional subsystems** | Wrap `pyro.tui`, `pyro.fs`, audio, and `io.open` calls in `pcall`; missing optional pack files should warn/skip rather than crash. |
| **2** | **No hardcoded limits** | Keep thresholds, progression tables, room/walk sizes, and viewport dimensions data-driven via pack config. |
| **3** | **Validate at one boundary** | Validate pack schema and save data on load; clamp coordinates/indices before indexing tables. |
| **4** | **Errors are data** | Return `false, err` instead of calling `error()` in runtime functions (`new_state`, `exec_action`, `save`). |
| **5** | **Avoid runtime `assert`/`error`** | Log recoverable content errors to Debug Output instead of aborting play. |
| **6** | **Bounded loops** | Every `while` loop (`while true`, BFS queue, parent walk) must have an explicit iteration cap or visited guard against malformed pack data. |

## Code Audit Findings & Suggested Fixes
| File:Line | Finding | Severity | Suggested Fix |
|---|---|---|---|
| `modules/rpg.lua:89` | `while true do` level-up loop has no max-iteration cap if malformed pack data defines a cyclic or huge `thresholds` table. | Medium | Add `local max_steps = 1000` (or `while steps < max_steps do`) guard and log a warning if hit. |
| `core/runtime.lua:312` | `if not p then error(err) end` inside `M.new_state` crashes caller on bad `profile_override`. | Medium | Return `nil, err` instead of raising `error(err)` so callers can fall back to `pack.profile`. |
| `core/walk.lua:236` | `while cur and cur ~= 1 do` backtracks `prev[cur]` with no visited/step guard. | Low | Guard with `local steps = 0; while cur and cur ~= 1 and steps <= #nodes do` to prevent infinite loops on corrupted `prev`. |
| `core/save.lua:114,122` | Direct `io.open` without `pcall` wrapper. | Low | Wrap `io.open`/write/read in `pcall` (fail-open on sandboxed or read-only filesystems). |
| `core/runtime.lua:50,65,77,441` | Direct `io.open` calls for pack loading without `pcall`. | Low | Centralize file reading in a single `safe_read_file(path)` helper returning `content, err`. |
| `core/render.lua:17`, `tools/validate.lua:77` | Bounded by `len` / `#queue`, safe for valid inputs. | OK | Keep explicit bounds. |

## See Also
- Pyro core: `docs/PYRO_ROBUSTNESS.md`
- ACM: `docs/ACM_ROBUSTNESS.md`
