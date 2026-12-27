#!/usr/bin/env python3
"""Render KQ4 proof pack 1280x720 screenshots from live core/render.lua calls.

Outputs:
  art/screen_sample/kq4_room.png
  art/screen_sample/kq4_scene.png
"""

import pathlib
import subprocess
from PIL import Image, ImageDraw, ImageFont

ROOT = pathlib.Path("/home/bc/.openclaw/workspace/pyro-adventure")
PACK = ROOT / "packs" / "kq4"
OUT = ROOT / "art" / "screen_sample"
W, H = 1280, 720


def load_font(sz, bold=False):
    p = (
        "/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc"
        if bold
        else "/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc"
    )
    try:
        return ImageFont.truetype(p, sz)
    except Exception:
        return ImageFont.load_default()


def parse_hex(c):
    c = c.lstrip("#")
    r, g, b = int(c[0:2], 16), int(c[2:4], 16), int(c[4:6], 16)
    a = int(c[6:8], 16) if len(c) >= 8 else 255
    return (r, g, b, a)


def render_calls(lua_snippet, out_name):
    res = subprocess.run(
        ["luajit", "-e", lua_snippet],
        cwd=str(ROOT),
        capture_output=True,
        text=True,
        check=True,
    )
    canvas = Image.new("RGBA", (W, H), (8, 10, 14, 255))
    draw = ImageDraw.Draw(canvas)
    font = load_font(22, False)

    calls = 0
    for line in res.stdout.splitlines():
        parts = line.split("\t")
        op = parts[0]
        if op == "IMG":
            path, x, y, w, h = parts[1], int(parts[2]), int(parts[3]), int(parts[4]), int(parts[5])
            full = PACK / path if not pathlib.Path(path).exists() else pathlib.Path(path)
            if full.exists():
                im = Image.open(full).convert("RGBA").resize((w, h), Image.LANCZOS)
                canvas.alpha_composite(im, (x, y))
            calls += 1
        elif op == "RECT":
            x, y, w, h, col = int(parts[1]), int(parts[2]), int(parts[3]), int(parts[4]), parse_hex(parts[5])
            canvas.alpha_composite(Image.new("RGBA", (w, h), col), (x, y))
            calls += 1
        elif op == "TEXT":
            text, x, y = parts[1], int(parts[2]), int(parts[3])
            draw.text((x, y), text, font=font, fill=(238, 232, 220, 255))
            calls += 1

    out_path = OUT / out_name
    out_path.parent.mkdir(parents=True, exist_ok=True)
    canvas.convert("RGB").save(out_path)
    print(f"RENDERED {out_path} ({W}x{H}, {calls} px calls, {out_path.stat().st_size} bytes)")


def main():
    room_lua = """
package.path = "./?.lua;./?/init.lua;" .. package.path
local rt = require("core.runtime")
local prof = require("core.profile").load("sierra")
local render = require("core.render")
local pack = rt.load_pack("packs/kq4", { profile = "sierra" })
local st = rt.new_state(pack, prof)
local first_line = nil
for k in pairs(pack.lines or {}) do first_line = k; break end
if first_line then st.subtitle = { text = rt.text(st, first_line) } end
local px = {
  image = function(p, x, y, w, h) print(string.format("IMG\\t%s\\t%d\\t%d\\t%d\\t%d", p, x, y, w, h)) end,
  rect  = function(x, y, w, h, c) print(string.format("RECT\\t%d\\t%d\\t%d\\t%d\\t%s", x, y, w, h, c)) end,
  text  = function(t, x, y)       print(string.format("TEXT\\t%s\\t%d\\t%d", (t or ""):gsub("[\\r\\n]+", " "), x, y)) end,
}
render.render(st, px)
"""
    scene_lua = """
package.path = "./?.lua;./?/init.lua;" .. package.path
local rt = require("core.runtime")
local prof = require("core.profile").load("sierra")
local render = require("core.render")
local scene = require("core.scene")
local pack = rt.load_pack("packs/kq4", { profile = "sierra" })
local st = rt.new_state(pack, prof)
local sid = nil
for k in pairs(pack.data.scenes or {}) do sid = k; break end
if sid then scene.start(st, sid) end
local px = {
  image = function(p, x, y, w, h) print(string.format("IMG\\t%s\\t%d\\t%d\\t%d\\t%d", p, x, y, w, h)) end,
  rect  = function(x, y, w, h, c) print(string.format("RECT\\t%d\\t%d\\t%d\\t%d\\t%s", x, y, w, h, c)) end,
  text  = function(t, x, y)       print(string.format("TEXT\\t%s\\t%d\\t%d", (t or ""):gsub("[\\r\\n]+", " "), x, y)) end,
}
render.render(st, px)
"""
    render_calls(room_lua, "kq4_room.png")
    render_calls(scene_lua, "kq4_scene.png")


if __name__ == "__main__":
    main()
