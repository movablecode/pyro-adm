# pyro-adventure (`v0.1.0`) — 사용 매뉴얼

> 시에라(Sierra) / 루카스아츠(LucasArts) / 레볼루션(Revolution) / 1인칭 던전 RPG(`first_person_rpg`) 스타일을 단일 데이터 규격으로 구동하는 **pyro** 플러그인 미들웨어입니다.

---

## 1. 시스템 요구 사항
- **호스트**: `pyro` **v0.8.9 이상** (WebP 이미지 디코딩 및 동적 조명 지원)
- **권장 해상도**: `1280 × 720` (16:9 논리 좌표계)
- **권한**: `fs: true` (팩 데이터/세이브 읽기·쓰기)
- **오프라인 검증**: `luajit` (Lua 5.1 호환)

---

## 2. 설치 방법
1. `dist/adventure-v0.1.0.tar.gz` 압축을 `pyro` 플러그인 폴더에 풉니다.
   ```bash
   tar -xzf adventure-v0.1.0.tar.gz -C ~/.config/pyro/plugins/
   ```
2. `pyro` 명령 팔레트에서 **`Adventure: Play / Launch Pack`** (`adv:play`)를 실행합니다.

---

## 3. 포함된 팩
| 팩 ID | 경로 | 프로파일 | 설명 |
|---|---|---|---|
| `_template` | `packs/_template/` | `sierra` | 새 게임 제작용 최소 템플릿 |
| `smoke` | `packs/smoke/` | `sierra` (4프로파일 교차 테스트) | 방 2개·핫스팟 2개·대화·씬 스모크 팩 |
| `rpg_smoke` | `packs/rpg_smoke/` | `first_person_rpg` | 3셀 던전·턴제 전투 스모크 팩 |
| `kq4` | `packs/kq4/` | `sierra` | 두 번째 게임 증명 팩 (KQ4 SCI0 추출 배경 + ko 재집필 문장) |

---

## 4. 개발자 / 팩 저자 명령
```bash
# 팩 스키마 · 참조 · 에셋 · 도달성 검증
luajit tools/validate.lua packs/kq4

# 미참조 line_id / 에셋 감사
luajit tools/audit.lua packs/kq4

# 시뮬레이션 스모크
luajit tools/sim.lua

# 전체 테스트 스위트 실행
for t in tests/test_*.lua; do luajit "$t"; done

# 릴리즈 tarball 빌드 + 단독 require 스모크
bash tools/release.sh
```

---

## 5. 핫 리로드
게임 실행 중 데이터(`data/*.lua`, `text/ko/lines.lua`, `hooks.lua`)를 수정한 뒤 `init.reload()` 또는 `runtime.reload(st)`를 호출하면 진행 상태(`flags`, `vars`, `inventory`, `pos`, `party`, `clock`)를 유지한 채 데이터를 다시 읽습니다.


## Robust Code Checklist & Audit

ADM (`pyro-adventure`) follows Pyro's cross-system **`docs/PYRO_ROBUSTNESS.md`** principles (full doc: **`docs/ADM_ROBUSTNESS.md`**): *no hardcoded limit, validation check, or environment difference should crash or freeze the game.*

### Checklist (for ADM & adventure packs)
- [ ] **Fail-open optional features:** Wrap `pyro.tui`, `pyro.fs`, audio, and `io.open` calls in `pcall`; missing optional pack files should warn/skip rather than crash.
- [ ] **No hardcoded limits:** Keep thresholds, progression tables, room/walk sizes, and viewport dimensions data-driven via pack config.
- [ ] **Validate at one boundary:** Validate pack schema and save data on load; clamp coordinates/indices before indexing tables.
- [ ] **Errors are data:** Return `false, err` instead of calling `error()` in runtime functions (`new_state`, `exec_action`, `save`).
- [ ] **Avoid runtime `assert`/`error`:** Log recoverable content errors to Debug Output instead of aborting play.
- [ ] **Bounded loops:** Every `while` loop (`while true`, BFS queue, parent walk) must have an explicit iteration cap or visited guard against malformed pack data.

### Code Audit Findings & Suggested Fixes
| File:Line | Finding | Severity | Suggested Fix |
|---|---|---|---|
| `modules/rpg.lua:89` | `while true do` level-up loop has no max-iteration cap if malformed pack data defines a cyclic or huge `thresholds` table. | Medium | Add `local max_steps = 1000` (or `while steps < max_steps do`) guard and log a warning if hit. |
| `core/runtime.lua:312` | `if not p then error(err) end` inside `M.new_state` crashes caller on bad `profile_override`. | Medium | Return `nil, err` instead of raising `error(err)` so callers can fall back to `pack.profile`. |
| `core/walk.lua:236` | `while cur and cur ~= 1 do` backtracks `prev[cur]` with no visited/step guard. | Low | Guard with `local steps = 0; while cur and cur ~= 1 and steps <= #nodes do` to prevent infinite loops on corrupted `prev`. |
| `core/save.lua:114,122` | Direct `io.open` without `pcall` wrapper. | Low | Wrap `io.open`/write/read in `pcall` (fail-open on sandboxed or read-only filesystems). |
| `core/runtime.lua:50,65,77,441` | Direct `io.open` calls for pack loading without `pcall`. | Low | Centralize file reading in a single `safe_read_file(path)` helper returning `content, err`. |
| `core/render.lua:17`, `tools/validate.lua:77` | Bounded by `len` / `#queue`, safe for valid inputs. | OK | Keep explicit bounds. |
