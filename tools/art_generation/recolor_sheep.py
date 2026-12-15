#!/usr/bin/env python3
"""B4 动物 · 羊的体积修正（不重绘轮廓）

原版羊的结构、五官、卷毛弧线都是对的，问题只在"没有体积"：整身一个
(247,243,231) 平色，和白底几乎同色，卷毛细线又密，远看就成了线轴。
重画两版都不如原图可读，于是改为在原图上做两件事：

1. 按"光来自左上"给羊毛做四档连续渐变，背脊最亮、腹下压暗；
2. 补一条与鸡 / 牛 / 猪 一致的浅灰接地影。

轮廓、五官、卷毛一笔不动。

用法：
    python3 tools/art_generation/recolor_sheep.py [--preview out.png]
"""
from __future__ import annotations

import argparse
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent.parent
TARGET = ROOT / "art" / "animal_sheep.png"

WOOL_MAIN = (247, 243, 231)
RAMP = [
    (255, 253, 244),
    (247, 242, 229),
    (236, 229, 213),
    (222, 214, 196),
]
SHADOW = (201, 197, 189)


def lerp(a, b, t):
    return tuple(int(round(a[i] + (b[i] - a[i]) * t)) for i in range(3))


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--preview", default="")
    args = ap.parse_args()

    im = Image.open(TARGET).convert("RGBA")
    px = im.load()
    w, h = im.size

    # 眼睛：原版是 5×5 白框套深色十字，远看像雪花；收成 2×2 亮瞳 + 1 px 高光
    face_dark = (86, 75, 66)
    whites = [(x, y) for y in range(im.height) for x in range(im.width)
              if px[x, y][3] > 0 and px[x, y][:3] == (255, 255, 255)]
    for x, y in whites:
        px[x, y] = (*face_dark, 255)
    for x, y in [(36, 13), (37, 13), (36, 14), (37, 14)]:
        px[x, y] = (250, 248, 242, 255)
    px[36, 13] = (255, 255, 255, 255)
    px[37, 14] = (214, 208, 196, 255)

    # 接地影：先铺在最底层，只填原本透明的像素
    for y in range(26, h):
        for x in range(4, w - 2):
            d = ((x - 24.0) / 17.0) ** 2 + ((y - 29.5) / 2.0) ** 2
            if d <= 1.0 and px[x, y][3] == 0:
                px[x, y] = (*SHADOW, 255)

    for y in range(h):
        for x in range(w):
            r, g, b, a = px[x, y]
            if a == 0:
                continue
            if (r, g, b) != WOOL_MAIN:
                continue
            # 光照：纵向为主、横向为辅
            t = 0.66 * ((y - 6) / 20.0) + 0.34 * ((x - 2) / 44.0)
            t = min(max(t, 0.0), 1.0) * (len(RAMP) - 1)
            i = int(t)
            f = t - i
            if i >= len(RAMP) - 1:
                c = RAMP[-1]
            else:
                c = lerp(RAMP[i], RAMP[i + 1], f)
            px[x, y] = (*c, 255)

    TARGET.write_bytes(b"")
    im.save(TARGET)
    print(f"[art] animal_sheep.png recolored {im.size}")

    if args.preview:
        s = 8
        big = im.resize((w * s, h * s), Image.NEAREST)
        canvas = Image.new("RGB", (big.width + 20, big.height + 20), (247, 244, 236))
        canvas.paste(big, (10, 10), big)
        canvas.save(args.preview)
        print(f"[art] preview -> {args.preview}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())