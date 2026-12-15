#!/usr/bin/env python3
"""修 crops.png 的第六阶段（成熟+）

背景：data/crops.json 里玉米 / 番茄 / 南瓜是 6 阶段作物，stage_index 的最大值
是 5，因此成熟时渲染的是图集 row 5。而原图 row 5 画成了一株比 row 4 更小的
芽，导致植株长到"结果"之后突然缩水。

本脚本把这三列的 row 5 换成 row 4 的成熟形态（并略微提亮，表示更饱满），
其余列与行一律不动。

用法：
    python3 tools/art_generation/fix_crop_maturity.py [--preview out.png]
"""
from __future__ import annotations

import argparse
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent.parent
OUT = ROOT / "art" / "crops.png"
T = 32
# data/crops.json 中 stages 数为 6 的作物列号
SIX_STAGE_COLS = (1, 4, 6)


def boost(im: Image.Image, amount: float = 0.06) -> Image.Image:
    px = im.load()
    out = im.copy()
    op = out.load()
    for y in range(im.height):
        for x in range(im.width):
            r, g, b, a = px[x, y]
            if a == 0:
                continue
            op[x, y] = (
                min(255, int(r + (255 - r) * amount)),
                min(255, int(g + (255 - g) * amount)),
                min(255, int(b + (255 - b) * amount)),
                a,
            )
    return out


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--preview", default="")
    args = ap.parse_args()
    src = Image.open(OUT).convert("RGBA")
    before = src.copy()
    dst = src.copy()
    changed = []
    for col in SIX_STAGE_COLS:
        mature = src.crop((col * T, 4 * T, col * T + T, 5 * T))
        new_row = boost(mature, 0.06)
        dst.paste(new_row, (col * T, 5 * T))
        changed.append(col)
    dst.save(OUT)
    print(f"[art] crops.png row5 已替换列 {changed}")

    if args.preview:
        from PIL import ImageDraw, ImageFont
        f = ImageFont.truetype("/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc", 18)
        S = 5
        cells = []
        for col in SIX_STAGE_COLS:
            for row, tag in ((3, "row3 中期"), (4, "row4 结果"), (5, "row5 成熟")):
                old = before.crop((col * T, row * T, col * T + T, row * T + T))
                new = dst.crop((col * T, row * T, col * T + T, row * T + T))
                cells.append((tag, old, new))
        cw, ch = T * S, T * S
        canvas = Image.new("RGB", (len(SIX_STAGE_COLS) * (cw * 2 + 30) + 40, ch * 3 + 120), (247, 244, 236))
        d = ImageDraw.Draw(canvas)
        d.text((20, 14), "6 阶段作物成熟态修复：左=改前  右=改后", font=f, fill=(60, 55, 45))
        for i, col in enumerate(SIX_STAGE_COLS):
            x0 = 20 + i * (cw * 2 + 30)
            for j, row in enumerate((3, 4, 5)):
                y0 = 60 + j * (ch + 6)
                old = before.crop((col * T, row * T, col * T + T, row * T + T)).resize((cw, ch), Image.NEAREST)
                new = dst.crop((col * T, row * T, col * T + T, row * T + T)).resize((cw, ch), Image.NEAREST)
                canvas.paste(old, (x0, y0), old)
                canvas.paste(new, (x0 + cw + 10, y0), new)
        canvas.save(args.preview)
        print(f"[art] preview -> {args.preview}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())