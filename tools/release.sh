#!/usr/bin/env bash
set -euo pipefail

# pyro-adventure v0.1.0 release packager & smoke verifier
# Usage: bash tools/release.sh [--skip-tests]

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="0.1.0"
PKG_NAME="adventure-v${VERSION}"
DIST_DIR="${REPO_ROOT}/dist"
TARBALL="${DIST_DIR}/${PKG_NAME}.tar.gz"
SHA_FILE="${TARBALL}.sha256"
REPORT_FILE="${REPO_ROOT}/art/qc/a3_tarball_report.txt"

SKIP_TESTS=0
for arg in "$@"; do
  case "$arg" in
    --skip-tests) SKIP_TESTS=1 ;;
    *) echo "Unknown option: $arg" >&2; exit 2 ;;
  esac
done

mkdir -p "${DIST_DIR}" "${REPO_ROOT}/art/qc"
WORKDIR="$(mktemp -d -t adventure-release-XXXXXX)"
trap 'rm -rf "${WORKDIR}"' EXIT

PKG_DIR="${WORKDIR}/pkg/adventure"
SMOKE_DIR="${WORKDIR}/smoke"
mkdir -p "${PKG_DIR}" "${SMOKE_DIR}"

echo "[1/5] Lua compile/syntax check..."
LUA_COUNT=0
while IFS= read -r -d '' f; do
  luajit -e "local c,e=loadfile([=[${f}]=]); if not c then io.stderr:write(e..'\n'); os.exit(1) end"
  LUA_COUNT=$((LUA_COUNT + 1))
done < <(find "${REPO_ROOT}/init.lua" "${REPO_ROOT}/core" "${REPO_ROOT}/modules" "${REPO_ROOT}/tools" -name '*.lua' -type f -print0 | sort -z)
echo "  OK: ${LUA_COUNT} lua files compiled cleanly."

if [[ "${SKIP_TESTS}" -eq 0 ]]; then
  echo "[2/5] Running validate gates + full test suite..."
  (
    cd "${REPO_ROOT}"
    for p in packs/_template packs/smoke packs/rpg_smoke packs/kq4; do
      if [[ -d "$p" ]]; then
        luajit tools/validate.lua "$p"
      fi
    done
    for t in tests/test_*.lua; do
      echo "  -> $t"
      luajit "$t"
    done
    echo "  -> tools/sim.lua"
    luajit tools/sim.lua
  )
else
  echo "[2/5] Skipping tests (--skip-tests)."
fi

echo "[3/5] Assembling release package..."
for item in init.lua pyro-plugin.moon MANUAL.md CHANGELOG.md README.md PACK_SPEC.md core modules tools packs; do
  if [[ -e "${REPO_ROOT}/${item}" ]]; then
    cp -a "${REPO_ROOT}/${item}" "${PKG_DIR}/"
  fi
done

echo "[4/5] Creating tarball ${TARBALL}..."
tar -czf "${TARBALL}" -C "${WORKDIR}/pkg" adventure
sha256sum "${TARBALL}" > "${SHA_FILE}"

TAR_BYTES="$(stat -c%s "${TARBALL}")"
FILE_COUNT="$(tar -tzf "${TARBALL}" | grep -v '/$' | wc -l)"
{
  echo "pyro-adventure Release Tarball Report"
  echo "====================================="
  echo "Version: ${VERSION}"
  echo "Tarball: ${TARBALL}"
  echo "Size: ${TAR_BYTES} bytes ($(awk -v b="${TAR_BYTES}" 'BEGIN{printf "%.2f MiB", b/1048576}'))"
  echo "SHA256: $(cut -d' ' -f1 "${SHA_FILE}")"
  echo "Total files: ${FILE_COUNT}"
} > "${REPORT_FILE}"

echo "[5/5] Smoke-testing extracted tarball under mock pyro..."
tar -xzf "${TARBALL}" -C "${SMOKE_DIR}"
(
  cd "${SMOKE_DIR}/adventure"
  luajit -e '
    package.path = "./?.lua;./?/init.lua;" .. package.path
    _G.pyro = { command = function() end, game = { open = function(cfg) return cfg end } }
    local m = require("init")
    assert(m.VERSION == "0.1.0", "bad version: " .. tostring(m.VERSION))
    local packs = m.list_packs("packs")
    assert(#packs >= 4, "expected >=4 packs, got " .. tostring(#packs))
    local st, err = m.launch("packs/kq4")
    assert(st and st.pack.id == "kq4", err)
    print("TARBALL_SMOKE=OK version=" .. m.VERSION .. " packs=" .. #packs .. " kq4_room=" .. tostring(st.room_id))
  '
)
echo "Done: ${TARBALL} (${TAR_BYTES} bytes, ${FILE_COUNT} files)"
