#!/usr/bin/env python3
"""正式世界美术生成器 · B7 场景细节（v1.33.0）

生成 9 张场景物件贴图 + 1 张夜灯叠加光晕，全部透明底、五阶配色、左上受光：
    果园围栏（横/竖）、路灯、畜牧区标牌、草垛、稻草人、
    收获篮、南瓜堆、果园木箱、夜灯光晕。

用法：
    python3 tools/art_generation/gen_scene_decor_b7.py [--preview out.png]
"""
from __future__ import annotations

import argparse
import math
import sys
from pathlib import Path

from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parent))
from gen_facilities_b5 import (  # noqa: E402
    Canvas, hexc, lighten, darken, mix, h01,
    STONE, WOOD, WATER, IRON, ROOF_RED, ROOF_BROWN, CREAM, BRASS,
    RED, GREEN, GOLD, COPPER,
    shade_v, tile_roof, draw_window, draw_door, panel_wall, stone_base,
)

ROOT = Path(__file__).resolve().parent.parent.parent
OUT = ROOT / "art"

STRAW = [hexc("#7a5f25"), hexc("#a17f34"), hexc("#c9a549"), hexc("#e3c66f"), hexc("#f3df9a")]
ORANGE = [hexc("#7a3a18"), hexc("#a6521f"), hexc("#cc6d2a"), hexc("#e58c3e"), hexc("#f4b15f")]
APPLE = [hexc("#6d1f1f"), hexc("#952d2b"), hexc("#bf4038"), hexc("#d96054"), hexc("#ee8a78")]
SACK = [hexc("#8f7a55"), hexc("#b39b72"), hexc("#d1ba8f"), hexc("#e8d6ae"), hexc("#f6ead0")]
SHADOW = hexc("#2f2c24")


def set_a(cv: Canvas, x: int, y: int, c, a: int) -> None:
    if 0 <= x < cv.w and 0 <= y < cv.h:
        cv.px[x, y] = (c[0], c[1], c[2], a)


def ground_shadow(cv: Canvas, cx: int, cy: int, rx: int, ry: int, a: int = 64) -> None:
    for y in range(cy - ry, cy + ry + 1):
        for x in range(cx - rx, cx + rx + 1):
            if ((x - cx) / max(1, rx)) ** 2 + ((y - cy) / max(1, ry)) ** 2 <= 1.0:
                set_a(cv, x, y, SHADOW, a)


def wood_post(cv: Canvas, x: int, y0: int, y1: int, w: int = 4) -> None:
    shade_v(cv, x, y0, x + w, y1, WOOD)
    cv.hline(x, x + w, y0, WOOD[4])
    cv.hline(x + 1, x + w - 1, y0 + 1, WOOD[3])
    cv.hline(x, x + w, y1 - 1, WOOD[0])
    cv.set(x + 1, y1 - 2, WOOD[1])


def gen_fence_h() -> Image.Image:
    cv = Canvas(32, 32)
    ground_shadow(cv, 16, 28, 15, 3, 46)
    # 横栏两道：上亮下暗，端头露出断面
    for y in (10, 19):
        cv.hline(0, 32, y, WOOD[4])
        cv.hline(0, 32, y + 1, WOOD[3])
        cv.hline(0, 32, y + 3, WOOD[2])
        cv.hline(0, 32, y + 4, WOOD[0])
        cv.hline(0, 32, y + 5, WOOD[1])
        for x in range(3, 32, 7):
            cv.set(x, y + 2, WOOD[1])
    # 两根立柱
    wood_post(cv, 3, 5, 29, 5)
    wood_post(cv, 24, 5, 29, 5)
    cv.rect(2, 4, 9, 6, WOOD[3])
    cv.hline(2, 9, 4, WOOD[4])
    cv.rect(23, 4, 30, 6, WOOD[3])
    cv.hline(23, 30, 4, WOOD[4])
    # 斜撑与钉子
    cv.line(8, 24, 24, 12, WOOD[1], 2)
    cv.line(8, 23, 24, 11, WOOD[3], 1)
    for x, y in ((5, 12), (26, 12), (5, 21), (26, 21)):
        cv.set(x, y, IRON[4])
        cv.set(x + 1, y + 1, IRON[1])
    return cv.im


def gen_fence_v() -> Image.Image:
    cv = Canvas(32, 32)
    ground_shadow(cv, 16, 29, 9, 3, 38)
    # 竖向栅栏：两条竖栏 + 上下两根横档，读起来像从侧面看的一段围栏
    for x in (7, 20):
        cv.vline(x, 0, 32, WOOD[4])
        cv.vline(x + 1, 0, 32, WOOD[3])
        cv.vline(x + 2, 0, 32, WOOD[2])
        cv.vline(x + 3, 0, 32, WOOD[1])
        cv.vline(x + 4, 0, 32, WOOD[0])
    for y in (7, 22):
        cv.hline(1, 31, y, WOOD[4])
        cv.hline(1, 31, y + 1, WOOD[3])
        cv.hline(1, 31, y + 3, WOOD[2])
        cv.hline(1, 31, y + 4, WOOD[0])
    wood_post(cv, 13, 12, 31, 6)
    cv.rect(12, 11, 20, 14, WOOD[3])
    cv.hline(12, 20, 11, WOOD[4])
    for x, y in ((9, 8), (25, 8), (15, 23), (9, 24)):
        cv.set(x, y, IRON[4])
    return cv.im


def gen_street_lamp() -> Image.Image:
    cv = Canvas(32, 64)
    ground_shadow(cv, 16, 61, 9, 3, 64)
    # 石头底座 + 铸铁灯杆
    for i, (xa, xb) in enumerate(((9, 23), (11, 21), (13, 19))):
        y = 56 + i * 2
        cv.hline(xa, xb, y, STONE[4] if i == 0 else STONE[3])
        cv.hline(xa, xb, y + 1, STONE[1] if i == 2 else STONE[2])
    cv.vline(9, 56, 59, STONE[0])
    cv.vline(22, 56, 59, STONE[0])
    # 灯杆：左亮右暗
    for y in range(20, 57):
        t = (y - 20) / 36.0
        cv.rect(14, y, 18, y + 1, IRON[3] if t < 0.55 else IRON[2])
        cv.vline(14, y, y + 1, IRON[4])
        cv.vline(15, y, y + 1, IRON[3])
        cv.vline(17, y, y + 1, IRON[0])
    # 杆身装饰环
    for y in (25, 43):
        cv.hline(12, 20, y, IRON[4])
        cv.hline(12, 20, y + 1, IRON[1])
        cv.hline(13, 19, y + 2, IRON[3])
    # 弯臂托架
    cv.line(16, 22, 11, 16, IRON[1], 2)
    cv.line(16, 21, 11, 15, IRON[3], 1)
    cv.line(11, 17, 11, 12, IRON[2], 2)
    # 灯罩顶盖
    cv.rect(6, 9, 26, 12, IRON[1])
    cv.hline(6, 26, 9, IRON[3])
    cv.hline(9, 23, 8, IRON[2])
    cv.hline(12, 20, 7, IRON[4])
    cv.rect(14, 5, 18, 8, IRON[2])
    cv.set(16, 4, GOLD[4])
    cv.set(16, 3, GOLD[2])
    # 玻璃灯箱：上亮下暖
    for y in range(12, 21):
        t = (y - 12) / 8.0
        c = mix(CREAM[4], GOLD[2], t * 0.7)
        for x in range(8, 24):
            if x in (8, 23):
                cv.set(x, y, IRON[1])
            elif x in (12, 16, 20):
                cv.set(x, y, IRON[1])
            elif y == 12 or y == 20:
                cv.set(x, y, IRON[1])
            else:
                cc = c
                if 9 <= x <= 11 and y <= 15:
                    cc = CREAM[4]
                cv.set(x, y, cc)
    cv.hline(7, 25, 21, IRON[0])
    cv.hline(9, 23, 22, IRON[2])
    return cv.im


def gen_livestock_sign() -> Image.Image:
    cv = Canvas(32, 32)
    ground_shadow(cv, 16, 30, 8, 2, 52)
    wood_post(cv, 14, 13, 32, 5)
    # 招牌板
    cv.rect(3, 4, 30, 19, WOOD[0])
    cv.rect(4, 5, 29, 18, CREAM[3])
    cv.hline(4, 29, 5, CREAM[4])
    cv.hline(4, 29, 17, CREAM[1])
    cv.vline(4, 5, 18, CREAM[4])
    cv.vline(28, 5, 18, CREAM[1])
    # 羊头图标
    cx, cy = 13, 11
    for dx, dy in ((-3, -2), (0, -3), (3, -2), (-4, 0), (4, 0), (-2, 2), (2, 2), (0, 3)):
        cv.disc(cx + dx, cy + dy, 2, CREAM[4])
    cv.rect(cx + 2, cy - 1, cx + 6, cy + 3, WOOD[1])
    cv.set(cx + 4, cy, WOOD[0])
    cv.set(cx + 5, cy + 1, WOOD[0])
    cv.set(cx + 3, cy - 2, WOOD[2])
    cv.set(cx - 3, cy - 4, WOOD[1])
    cv.set(cx + 1, cy - 4, WOOD[1])
    # 右箭头
    cv.hline(20, 26, 11, GREEN[0])
    cv.line(23, 7, 27, 11, GREEN[0], 2)
    cv.line(23, 15, 27, 11, GREEN[0], 2)
    # 木纹与钉
    cv.hline(6, 27, 7, WOOD[3])
    cv.hline(6, 28, 16, WOOD[3])
    for px in (6, 26):
        cv.set(px, 6, IRON[1])
        cv.set(px, 16, IRON[1])
    return cv.im


def gen_hay_bale() -> Image.Image:
    cv = Canvas(32, 32)
    ground_shadow(cv, 16, 28, 13, 3, 58)
    x0, y0, x1, y1 = 3, 9, 29, 28
    for y in range(y0, y1):
        for x in range(x0, x1):
            c = STRAW[2]
            if y < y0 + 3:
                c = STRAW[4] if (x + y) % 2 else STRAW[3]
            elif y > y1 - 4:
                c = STRAW[1]
            elif h01(x, y, 63) < 0.22:
                c = STRAW[3]
            elif h01(x, y, 64) < 0.16:
                c = STRAW[1]
            if x == x0 or x == x1 - 1:
                c = STRAW[0]
            cv.set(x, y, c)
    # 顶面亮边与捆扎绳
    cv.hline(x0 + 1, x1 - 1, y0, STRAW[4])
    cv.hline(x0 + 1, x1 - 1, y0 + 1, STRAW[3])
    for bx in (10, 21):
        cv.vline(bx, y0, y1, WOOD[1])
        cv.vline(bx + 1, y0, y1, WOOD[3])
    cv.hline(x0 + 1, x1 - 1, 18, WOOD[1])
    # 散落谷草
    for px, py in ((1, 25), (2, 27), (28, 26), (30, 28), (7, 29), (24, 29)):
        cv.set(px, py, STRAW[3])
    return cv.im


def gen_scarecrow() -> Image.Image:
    cv = Canvas(32, 48)
    ground_shadow(cv, 16, 45, 10, 3, 62)
    # 立柱与横臂
    wood_post(cv, 14, 15, 48, 4)
    cv.rect(2, 20, 30, 24, WOOD[1])
    cv.hline(2, 30, 20, WOOD[3])
    cv.hline(2, 30, 23, WOOD[0])
    # 衣服：红格子外套
    cv.rect(8, 23, 24, 36, RED[2])
    cv.rect(8, 24, 13, 36, RED[3])
    cv.rect(20, 24, 24, 36, RED[1])
    cv.hline(8, 24, 35, RED[0])
    for y in range(25, 35, 4):
        cv.hline(9, 23, y, RED[1])
    for x in range(11, 23, 4):
        cv.vline(x, 24, 35, RED[1])
    # 腰带与补丁
    cv.hline(8, 24, 31, WOOD[1])
    cv.hline(8, 24, 32, GOLD[2])
    cv.rect(18, 25, 22, 29, CREAM[3])
    cv.outline_rect(18, 25, 22, 29, WOOD[1])
    # 袖口稻草
    for i in range(4):
        cv.line(2, 22 + i * 2, 7, 26 + i, STRAW[3] if i % 2 else STRAW[2], 1)
        cv.line(25, 22 + i * 2, 30, 26 + i, STRAW[2] if i % 2 else STRAW[3], 1)
    # 下摆稻草
    for x in range(9, 24, 2):
        cv.line(x, 36, x + (1 if x % 4 else -1), 40 + (x % 3), STRAW[3], 1)
    # 头：麻袋
    cv.disc(16, 15, 7, SACK[2])
    cv.disc(14, 13, 5, SACK[3])
    cv.disc(12, 11, 2, SACK[4])
    cv.ellipse(16, 21, 5, 2, SACK[1])
    # 眼睛与缝线嘴
    cv.rect(12, 13, 15, 16, hexc("#2b2018"))
    cv.rect(18, 13, 21, 16, hexc("#2b2018"))
    cv.set(12, 13, CREAM[4])
    cv.set(18, 13, CREAM[4])
    cv.hline(12, 21, 19, hexc("#5a3d2a"))
    for x in range(12, 22, 3):
        cv.set(x, 18, hexc("#5a3d2a"))
        cv.set(x, 20, hexc("#5a3d2a"))
    # 草帽
    cv.ellipse(16, 8, 13, 3, STRAW[2])
    cv.ellipse(16, 7, 12, 2, STRAW[3])
    cv.hline(4, 29, 9, STRAW[1])
    cv.rect(9, 2, 24, 8, STRAW[2])
    cv.rect(9, 2, 13, 8, STRAW[3])
    cv.rect(20, 2, 24, 8, STRAW[1])
    cv.hline(10, 23, 2, STRAW[4])
    cv.hline(9, 24, 6, RED[1])
    cv.hline(9, 24, 7, RED[2])
    # 补草帽破口
    cv.set(17, 4, STRAW[0])
    cv.set(18, 5, STRAW[0])
    return cv.im


def gen_harvest_basket() -> Image.Image:
    cv = Canvas(32, 32)
    ground_shadow(cv, 16, 28, 12, 3, 56)
    # 篮子提手
    for i in range(11):
        ang = math.pi * (0.08 + 0.84 * i / 10.0)
        x = int(16 + math.cos(ang) * 10)
        y = int(14 - math.sin(ang) * 10)
        cv.set(x, y, WOOD[1])
        cv.set(x, y + 1, WOOD[3])
        cv.set(x + 1, y, WOOD[2])
    # 篮内果蔬：苹果、玉米、绿叶
    cv.disc(10, 14, 3, APPLE[2])
    cv.disc(9, 13, 2, APPLE[3])
    cv.set(10, 11, WOOD[1])
    cv.rect(15, 10, 19, 17, GOLD[2])
    cv.vline(16, 10, 17, GOLD[4])
    cv.vline(18, 10, 17, GOLD[1])
    cv.line(15, 10, 13, 7, GREEN[2], 2)
    cv.disc(22, 13, 3, ORANGE[2])
    cv.disc(21, 12, 2, ORANGE[3])
    cv.set(22, 10, GREEN[1])
    for px, py in ((7, 12), (24, 16), (15, 8)):
        cv.set(px, py, GREEN[3])
    # 篮身：上宽下窄
    for y in range(15, 29):
        t = (y - 15) / 13.0
        half = int(12 - t * 2.5)
        for x in range(16 - half, 16 + half):
            c = WOOD[2]
            if y % 3 == 0:
                c = WOOD[1]
            if (x + y) % 4 == 0:
                c = WOOD[3]
            if x < 10:
                c = lighten(c, 0.12)
            elif x > 22:
                c = darken(c, 0.16)
            cv.set(x, y, c)
    cv.hline(4, 28, 15, WOOD[4])
    cv.hline(4, 28, 16, WOOD[1])
    cv.hline(5, 27, 28, WOOD[0])
    cv.vline(5, 17, 28, WOOD[0])
    cv.vline(27, 17, 28, WOOD[0])
    return cv.im


def gen_pumpkin_pile() -> Image.Image:
    cv = Canvas(32, 32)
    ground_shadow(cv, 16, 28, 14, 3, 58)

    def pumpkin(cx: int, cy: int, rx: int, ry: int, base_i: int = 2) -> None:
        cv.ellipse(cx, cy, rx, ry, ORANGE[base_i])
        for dx in (-rx // 2, 0, rx // 2):
            cv.ellipse(cx + dx, cy, max(1, rx // 3), ry, ORANGE[min(4, base_i)] if dx == 0 else ORANGE[min(4, base_i + 1)])
        cv.ellipse(cx - rx // 3, cy - ry // 3, max(1, rx // 2), max(1, ry // 2), ORANGE[min(4, base_i + 2)])
        cv.ellipse(cx, cy + ry - 2, rx, 2, ORANGE[max(0, base_i - 1)])
        cv.rect(cx - 1, cy - ry - 3, cx + 2, cy - ry + 1, GREEN[1])
        cv.set(cx - 1, cy - ry - 3, GREEN[3])
        cv.set(cx + 1, cy - ry - 2, GREEN[0])

    pumpkin(11, 21, 8, 6, 2)
    pumpkin(22, 22, 7, 5, 1)
    pumpkin(16, 15, 6, 5, 3)
    # 藤叶
    cv.line(25, 16, 29, 12, GREEN[1], 2)
    cv.disc(28, 11, 2, GREEN[3])
    cv.disc(17, 8, 2, GREEN[2])
    cv.set(14, 8, GREEN[4])
    return cv.im


def gen_orchard_crate() -> Image.Image:
    cv = Canvas(32, 32)
    ground_shadow(cv, 16, 28, 13, 3, 56)
    # 木箱框
    cv.rect(4, 12, 28, 29, WOOD[2])
    cv.outline_rect(4, 12, 28, 29, WOOD[0])
    for x in (5, 11, 17, 23):
        cv.vline(x, 13, 28, WOOD[1])
        cv.vline(x + 2, 13, 28, WOOD[3])
    cv.hline(4, 28, 13, WOOD[4])
    cv.hline(4, 28, 20, WOOD[1])
    cv.hline(4, 28, 27, WOOD[0])
    # 箱沿苹果
    for cx, cy in ((8, 11), (13, 10), (18, 10), (23, 11)):
        cv.disc(cx, cy, 3, APPLE[2])
        cv.disc(cx - 1, cy - 1, 2, APPLE[3])
        cv.set(cx, cy - 4, WOOD[1])
        cv.set(cx + 1, cy - 4, GREEN[2])
    # 箱身苹果标
    cv.rect(13, 21, 20, 26, CREAM[3])
    cv.disc(16, 24, 2, APPLE[2])
    cv.set(16, 21, GREEN[1])
    # 铁钉
    for px, py in ((5, 14), (26, 14), (5, 27), (26, 27)):
        cv.set(px, py, IRON[4])
    return cv.im


def gen_light_glow() -> Image.Image:
    """128×128 夜灯叠加光晕：中心暖白，向外二次衰减到全透明。"""
    im = Image.new("RGBA", (128, 128), (0, 0, 0, 0))
    px = im.load()
    for y in range(128):
        for x in range(128):
            dx = (x - 63.5) / 63.5
            dy = (y - 63.5) / 63.5
            r = math.sqrt(dx * dx + dy * dy)
            a = max(0.0, 1.0 - r)
            a = int(round((a * a) * 190))
            if a > 0:
                px[x, y] = (255, 250, 232, a)
    return im


SPECS = {
    "decor_fence_h": (32, 32, gen_fence_h),
    "decor_fence_v": (32, 32, gen_fence_v),
    "decor_street_lamp": (32, 64, gen_street_lamp),
    "decor_livestock_sign": (32, 32, gen_livestock_sign),
    "decor_hay_bale": (32, 32, gen_hay_bale),
    "decor_scarecrow": (32, 48, gen_scarecrow),
    "decor_harvest_basket": (32, 32, gen_harvest_basket),
    "decor_pumpkin_pile": (32, 32, gen_pumpkin_pile),
    "decor_orchard_crate": (32, 32, gen_orchard_crate),
    "decor_light_glow": (128, 128, gen_light_glow),
}


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--preview", default="")
    args = ap.parse_args()
    out = []
    for name, (w, h, fn) in SPECS.items():
        im = fn()
        assert im.size == (w, h), f"{name}: {im.size} != {(w, h)}"
        im.save(OUT / f"{name}.png")
        out.append((name, im))
        print(f"[art] {name}.png {im.size}")
    if args.preview:
        from PIL import ImageDraw
        cols, cell, label_h = 4, 300, 28
        rows = (len(out) + cols - 1) // cols
        sheet = Image.new("RGB", (cols * cell, rows * cell), (240, 236, 222))
        d = ImageDraw.Draw(sheet)
        for i, (name, im) in enumerate(out):
            s = 2 if im.width <= 64 else 1
            big = im.resize((im.width * s, im.height * s), Image.NEAREST)
            x = (i % cols) * cell + (cell - big.width) // 2
            y = (i // cols) * cell + 10 + (cell - label_h - big.height) // 2
            # 棋盘底，方便看透明边
            for yy in range(y, y + big.height, 10):
                for xx in range(x, x + big.width, 10):
                    if ((xx - x) // 10 + (yy - y) // 10) % 2 == 0:
                        d.rectangle([xx, yy, min(xx + 9, x + big.width - 1), min(yy + 9, y + big.height - 1)],
                                    fill=(220, 214, 196))
            sheet.paste(big, (x, y), big)
            d.text(((i % cols) * cell + 10, (i // cols) * cell + cell - 18), name, fill=(40, 40, 40))
        sheet.save(args.preview)
        print(f"[art] preview -> {args.preview}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())