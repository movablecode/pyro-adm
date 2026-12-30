# ADM 8방향 모션 방향 모델 메모 (v0.2.0)

2026-12-30. 근거: [23-sprite-spec-v0.2.md](file:///home/bc/.openclaw/workspace-bc-l3m/blueprint/drascula/23-sprite-spec-v0.2.md).

## 방향 체계
캐릭터 기본 모션은 **8방향** = 생성 원본 5방향 + 좌우 반전(flip) 3방향. 원본은 화면 왼쪽 기준이다.

| 생성 원본 | 방향 ID | flip 결과 |
|---|---|---|
| 정면 | `front` | - |
| 전면 반측면 | `front_left` | `front_right` |
| 측면 | `left` | `right` |
| 후면 반측면 | `back_left` | `back_right` |
| 후면 | `back` | - |

## 클립 ID 규칙
- `M_<STATE>_<DIR>` (DIR 대문자, 예: `M_WALK_FRONT_LEFT`, `M_WALK_BACK_RIGHT`).
- `parse_clip_id`는 밑줄(`_`)을 포함한 방향 ID를 파싱해 FLF `link_to` 전환을 지원한다.

## `dir_from_delta(dx, dy, fallback)`
화면 좌표계(`+x` 오른쪽, `+y` 아래=`front`, `-y` 위=`back`) 기준 45° 8분면(±22.5° 경계):
- `0°` (`-22.5..22.5`) → `right`
- `45°` (`22.5..67.5`) → `front_right`
- `90°` (`67.5..112.5`) → `front`
- `135°` (`112.5..157.5`) → `front_left`
- `±180°` → `left`
- `-135°` (`-157.5..-112.5`) → `back_left`
- `-90°` (`-112.5..-67.5`) → `back`
- `-45°` (`-67.5..-22.5`) → `back_right`

## `resolve_motion(state, dir)` 폴백 체인
반환값: `(clip_id, motion_or_sprite_table, flip_x)`.

1. `self.motions[M_<STATE>_<DIR>]` 정확 일치 (`flip_x = m.flip_x == true`)
2. derived 방향(`front_right`/`right`/`back_right`)이면 canonical 클립 조회 (`allow_flip ~= false`이고 `flip_gives`가 있으면 대상 방향과 일치할 때 `flip_x = true`)
3. 같은 state의 레거시 키(`M_<STATE>_L/R/UP/DOWN`)
4. 같은 state의 canonical 기본 방향(`front`, 없으면 `DOWN`)
5. 정적 `self.sprites` 테이블 (8방향 키 → 레거시 키 → canonical+flip → `front`/`DOWN`)
6. 단일 정적 `self.sprite`

## `allow_flip` / `flip_gives`
스프라이트 JSON v0.2 규격과 동일하게 `motions`와 `sprites` 테이블 엔트리에서 `allow_flip`(기본 `true`) 및 `flip_gives`(결과 방향 문자열)를 해석한다. `renderer.lua`는 반환된 `flip_x`를 `pyro.game.sprite(..., { sx = s, sy = s, flip_x = flip_x })`로 전달한다.

## 하위호환
기존 4방향 방향명(`L`, `R`, `UP`, `DOWN`)은 자동 매핑된다:
- `L` → `left`
- `R` → `right`
- `UP` → `back`
- `DOWN` → `front`
