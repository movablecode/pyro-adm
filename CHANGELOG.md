# Changelog — pyro-adventure

## v0.2.0 — External Pack Discovery & Dependency Model
- **번들 KQ4 팩 이관**: `packs/kq4/` 및 `tests/test_kq4_pack.lua` 를 별도 플러그인 패키지(`adventure-pack-kq4`)로 분리.
- **팩 스캔 확장 (`core/runtime.lua`)**: `M.list_packs()` 가 자기 플러그인 `packs/*` 뿐 아니라 형제 플러그인(`plugins/installed/*`, `plugins/local/*`) 중 `pack.lua` 를 보유한 외부 팩(`adventure-pack-*`)을 자동 탐색 (`pyro.fs.list_dir` 우선, `io.popen` 폴백).
- **의존성 문서**: `README.md`, `PACK_SPEC.md` 에 외부 팩 및 `dependencies` 규격 추가.

## v0.1.0 — A3 (KQ4 증명 팩 + 릴리즈 준비)
- **KQ4 증명 팩 (`packs/kq4/`)**: SCI0 추출 PIC 배경(1280×720 업스케일 WebP)과 `kq4/ko/out` 실존 문장 발췌(출처 파일·번호 주석 기록)로 두 번째 게임이 같은 코어에서 구동됨을 증명.
- **런처/검증**: `M.list_packs("packs")` 목록에 `kq4` 포함 및 `M.launch("packs/kq4")` 정상 부팅 확인.
- **릴리즈 패키징**: `tools/release.sh` (컴파일 검사 → validate 게이트 → 전 테스트 → `dist/adventure-v0.1.0.tar.gz` + SHA256 → tarball 단독 `require("init")` 스모크).
- **문서**: `MANUAL.md`, `CHANGELOG.md`, `README.md`, `PACK_SPEC.md` 갱신.

## A2 (`d8140a4`, `295e2de`) — 확장 모듈 + 팩 시스템
- 1인칭 던전 RPG 모듈 추가: `modules/dungeon.lua`, `modules/rpg.lua`, `modules/combat.lua`, 프로파일 `core/profiles/first_person_rpg.lua`, 팩 `packs/rpg_smoke/`.
- `core/runtime.lua`: `M.reload(st)` 핫 리로드, `M.list_packs()`.
- `core/save.lua`: `pos`, `visited_cells`, `party` 영속화.
- `core/render.lua`: `combat` 모드 및 그리드 던전 셀 배경 지원.
- `tools/audit.lua` 추가, `tools/sim.lua` 확장.

## A1 (`263b763`) — 미들웨어 코어 + 프로파일 + 스모크 팩
- 플러그인 골격(`pyro-plugin.moon`, `init.lua`), 순수 Lua 5.1 코어 9종(`conditions`, `profile`, `runtime`, `dialogue`, `inventory`, `scene`, `save`, `input`, `render`).
- 프로파일 3종(`sierra`, `lucasarts`, `revolution`), `packs/_template/`, `packs/smoke/`.
- `tools/validate.lua`, `PACK_SPEC.md`, `README.md`, 7개 테스트 스위트(`159 passed, 0 failed`).
