#!/usr/bin/env python3
"""正式世界美术生成器 · B5 水肥与加工设施

替换 data/buildings.json 里最后 10 个仍在用 art/water_placeholders/ 的设施：
水泵 / 水箱 / 洒水器 / 管道 / 水阀 / 播种机 / 收割机 / 磨坊 / 果酱作坊 / 干燥机。
尺寸严格等于 buildings.json 的 size × 32，透明背景，五阶配色，左上受光、右下压暗。
原占位图保留不动，供 artgen 预览生成器与回归测试做基线。

用法：
    python3 tools/art_generation/gen_facilities_b5.py [--preview out.png]
"""
from __future__ import annotations

import argparse
import math
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent.parent
OUT = ROOT / "art"


def hexc(s: str):
    s = s.lstrip("#")
    return (int(s[0:2], 16), int(s[2:4], 16), int(s[4:6], 16))


def lighten(c, f: float):
    return tuple(int(round(v + (255 - v) * f)) for v in c[:3])


def darken(c, f: float):
    return tuple(int(round(v * (1.0 - f))) for v in c[:3])


def mix(a, b, t: float):
    return tuple(int(round(a[i] + (b[i] - a[i]) * t)) for i in range(3))


def h01(x: int, y: int, s: int = 0) -> float:
    n = (x * 374761393 + y * 668265263 + s * 2147483647) & 0xFFFFFFFF
    n = ((n ^ (n >> 13)) * 1274126177) & 0xFFFFFFFF
    return ((n ^ (n >> 16)) & 0xFFFFFF) / float(0xFFFFFF)


# P6 五阶色板（与 p6_art_spec_v2 一致）
STONE = [hexc("#55554f"), hexc("#737369"), hexc("#8b8b83"), hexc("#a5a59b"), hexc("#c6c6bc")]
WOOD = [hexc("#4f3521"), hexc("#6b4a2c"), hexc("#9a6b42"), hexc("#b98a5c"), hexc("#d3aa7c")]
WATER = [hexc("#1e4a66"), hexc("#2b6188"), hexc("#3d7ea6"), hexc("#5fa5c8"), hexc("#a6d6e8")]
IRON = [hexc("#3e474d"), hexc("#59646b"), hexc("#7b878e"), hexc("#a2adb2"), hexc("#cfd6d8")]
ROOF_RED = [hexc("#6f2f28"), hexc("#8f3d33"), hexc("#b8564a"), hexc("#d07a68"), hexc("#e6a18f")]
ROOF_BROWN = [hexc("#4a3322"), hexc("#65462e"), hexc("#845c3a"), hexc("#a6784a"), hexc("#c79a63")]
CREAM = [hexc("#b09a76"), hexc("#cdb78f"), hexc("#e8d8b4"), hexc("#f3e7c8"), hexc("#fbf3dc")]
BRASS = [hexc("#6b521f"), hexc("#947326"), hexc("#c49a33"), hexc("#e2bd55"), hexc("#f5de8d")]
RED = [hexc("#6d2a24"), hexc("#92372f"), hexc("#be4f43"), hexc("#d67363"), hexc("#eba391")]
GREEN = [hexc("#2f4a26"), hexc("#426634"), hexc("#5c8446"), hexc("#7ba45d"), hexc("#a3c480")]
GOLD = [hexc("#7a5c1e"), hexc("#a67f2b"), hexc("#d0a63b"), hexc("#e9c85e"), hexc("#f7e596")]
COPPER = [hexc("#6a3c24"), hexc("#915431"), hexc("#b86f43"), hexc("#d38e62"), hexc("#eab58b")]


class Canvas:
    def __init__(self, w: int, h: int):
        self.w, self.h = w, h
        self.im = Image.new("RGBA", (w, h), (0, 0, 0, 0))
        self.px = self.im.load()

    def set(self, x: int, y: int, c, a: int = 255) -> None:
        if 0 <= x < self.w and 0 <= y < self.h:
            self.px[x, y] = (c[0], c[1], c[2], a)

    def rect(self, x0: int, y0: int, x1: int, y1: int, c) -> None:
        for y in range(y0, y1):
            for x in range(x0, x1):
                self.set(x, y, c)

    def hline(self, x0: int, x1: int, y: int, c) -> None:
        for x in range(x0, x1):
            self.set(x, y, c)

    def vline(self, x: int, y0: int, y1: int, c) -> None:
        for y in range(y0, y1):
            self.set(x, y, c)

    def outline_rect(self, x0: int, y0: int, x1: int, y1: int, c) -> None:
        self.hline(x0, x1, y0, c)
        self.hline(x0, x1, y1 - 1, c)
        self.vline(x0, y0, y1, c)
        self.vline(x1 - 1, y0, y1, c)

    def disc(self, cx: int, cy: int, r: int, c) -> None:
        for y in range(cy - r, cy + r + 1):
            for x in range(cx - r, cx + r + 1):
                if (x - cx) ** 2 + (y - cy) ** 2 <= r * r:
                    self.set(x, y, c)

    def ellipse(self, cx: int, cy: int, rx: int, ry: int, c) -> None:
        for y in range(cy - ry, cy + ry + 1):
            for x in range(cx - rx, cx + rx + 1):
                if ((x - cx) / max(1, rx)) ** 2 + ((y - cy) / max(1, ry)) ** 2 <= 1.0:
                    self.set(x, y, c)

    def line(self, x0: int, y0: int, x1: int, y1: int, c, width: int = 1) -> None:
        dx, dy = abs(x1 - x0), abs(y1 - y0)
        sx = 1 if x0 < x1 else -1
        sy = 1 if y0 < y1 else -1
        err = dx - dy
        while True:
            for oy in range(width):
                for ox in range(width):
                    self.set(x0 + ox, y0 + oy, c)
            if x0 == x1 and y0 == y1:
                break
            e2 = 2 * err
            if e2 > -dy:
                err -= dy
                x0 += sx
            if e2 < dx:
                err += dx
                y0 += sy


def shade_v(cv: Canvas, x0: int, y0: int, x1: int, y1: int, pal, outline: bool = True) -> None:
    """竖向圆柱/墙体的五阶受光：左亮右暗，顶部受光，底部压暗。"""
    w = max(1, x1 - x0)
    for y in range(y0, y1):
        for x in range(x0, x1):
            t = (x - x0) / float(max(1, w - 1))
            if t < 0.12:
                c = pal[4]
            elif t < 0.34:
                c = pal[3]
            elif t < 0.68:
                c = pal[2]
            elif t < 0.90:
                c = pal[1]
            else:
                c = pal[0]
            if y == y0:
                c = lighten(c, 0.12)
            elif y == y1 - 1:
                c = darken(c, 0.18)
            if h01(x, y, 17) < 0.03 and pal[2] == c:
                c = lighten(c, 0.05)
            cv.set(x, y, c)
    if outline:
        cv.hline(x0, x1, y0, pal[0])
        cv.hline(x0, x1, y1 - 1, pal[0])
        cv.vline(x0, y0, y1, pal[0])
        cv.vline(x1 - 1, y0, y1, pal[0])
        cv.vline(x0 + 1, y0 + 1, y1 - 1, pal[3])


def tile_roof(cv: Canvas, x0: int, y0: int, x1: int, y1: int, pal, ridge_w: int = 0) -> None:
    """梯形瓦顶：上窄下宽，瓦片错缝，左侧受光、右侧压暗。"""
    span_h = max(1, y1 - y0)
    top_half = max(1, (x1 - x0) // 2 - ridge_w)
    for row_i, y in enumerate(range(y0, y1)):
        t = row_i / float(max(1, span_h - 1))
        half = int(top_half + ((x1 - x0) // 2 - top_half) * t)
        cx = (x0 + x1) // 2
        xa, xb = cx - half, cx + half
        tile_row = row_i // 3
        for x in range(xa, xb + 1):
            col = (x + (3 if tile_row % 2 else 0)) // 6
            base = mix(pal[2], pal[3], 0.35 + ((col + tile_row) % 3 - 1) * 0.18)
            if row_i % 3 == 0:
                base = pal[1]
            if x > cx:
                base = darken(base, 0.12)
            if x == xa or x == xb:
                base = pal[0]
            cv.set(x, y, base)
    cx0 = (x0 + x1) // 2
    cv.hline(cx0 - top_half, cx0 + top_half + 1, y0, pal[4])


def draw_window(cv: Canvas, x: int, y: int, w: int, h: int, trim, frame=True) -> None:
    if frame:
        cv.rect(x - 1, y - 1, x + w + 1, y + h + 1, trim)
        cv.hline(x - 1, x + w + 1, y - 1, lighten(trim, 0.16))
    for yy in range(y, y + h):
        t = (yy - y) / max(1.0, float(h - 1))
        c = mix(WATER[2], WATER[4], t * 0.55)
        for xx in range(x, x + w):
            cc = c
            if xx - x < 2 and yy - y < 2:
                cc = WATER[4]
            elif (xx + yy) % 5 == 0 and (yy - y) < h // 2:
                cc = lighten(c, 0.18)
            cv.set(xx, yy, cc)
    cv.vline(x + w // 2, y, y + h, trim)
    cv.hline(x, x + w, y + h // 2, trim)
    cv.hline(x - 2, x + w + 2, y + h + 1, lighten(trim, 0.14))
    cv.hline(x - 2, x + w + 2, y + h + 2, darken(trim, 0.24))


def draw_door(cv: Canvas, x: int, y: int, w: int, h: int, wood, trim) -> None:
    cv.rect(x - 1, y - 1, x + w + 1, y + h, trim)
    cv.hline(x - 1, x + w + 1, y - 1, lighten(trim, 0.16))
    for yy in range(y, y + h):
        for xx in range(x, x + w):
            c = wood[2]
            if (xx - x) % 4 == 0:
                c = wood[0]
            elif (xx - x) % 4 == 1:
                c = wood[3]
            if yy - y < 2:
                c = wood[3]
            cv.set(xx, yy, c)
    cv.rect(x + w - 3, y + h // 2, x + w - 1, y + h // 2 + 2, BRASS[3])
    cv.set(x + w - 3, y + h // 2, BRASS[4])


def panel_wall(cv: Canvas, x0: int, y0: int, x1: int, y1: int, pal, timber=None, beam_xs=None) -> None:
    """板墙/灰泥墙：低频明暗 + 中频木纹/钉眼 + 顶部檐影"""
    for y in range(y0, y1):
        for x in range(x0, x1):
            c = pal[2]
            n = h01(x // 4, y // 4, 23)
            if n < 0.22:
                c = pal[1]
            elif n > 0.80:
                c = pal[3]
            if h01(x, y, 29) < 0.04:
                c = pal[1]
            if y - y0 < 4:
                c = darken(c, 0.16 * (1.0 - (y - y0) / 4.0))
            if x - x0 < 2:
                c = lighten(c, 0.10)
            elif x1 - x <= 2:
                c = darken(c, 0.12)
            if y1 - y <= 3:
                c = darken(c, 0.12)
            cv.set(x, y, c)
    cv.hline(x0, x1, y0, darken(pal[2], 0.28))
    cv.vline(x0, y0, y1, pal[4])
    cv.vline(x1 - 1, y0, y1, pal[0])
    if timber is not None:
        if beam_xs:
            for bx in beam_xs:
                cv.rect(bx, y0, bx + 2, y1, timber[1])
                cv.vline(bx, y0, y1, timber[3])
                cv.vline(bx + 2, y0, y1, timber[0])
        cv.hline(x0, x1, y0 + 3, timber[2])
        cv.hline(x0, x1, y0 + 4, timber[0])
        cv.hline(x0, x1, y1 - 5, timber[2])
        cv.hline(x0, x1, y1 - 4, timber[0])


def stone_base(cv: Canvas, x0: int, y0: int, x1: int, y1: int) -> None:
    for y in range(y0, y1):
        for x in range(x0, x1):
            blk = (x - x0) // 6
            c = mix(STONE[2], STONE[3], ((blk * 5 + (y - y0)) % 3) * 0.3)
            if (x - x0) % 6 == 0:
                c = STONE[1]
            if y == y0:
                c = lighten(c, 0.18)
            if y == y1 - 1:
                c = STONE[0]
            cv.set(x, y, c)
    cv.hline(x0, x1, y1 - 1, STONE[0])


def steam(cv: Canvas, x: int, y: int, h: int = 4, c=None) -> None:
    c = c or (235, 240, 240)
    for i in range(h):
        xx = x + (1 if i % 2 else 0)
        cv.set(xx, y - i, c, 150 if i < h - 1 else 110)


# ---------------------------------------------------------------- 32×32 设施

def gen_water_pump() -> Image.Image:
    cv = Canvas(32, 32)
    # 石基座
    stone_base(cv, 7, 25, 27, 30)
    cv.rect(6, 24, 28, 26, STONE[3])
    cv.hline(6, 28, 24, STONE[4])
    # 泵体（铁青五阶）
    shade_v(cv, 13, 10, 21, 25, WATER)
    cv.rect(11, 9, 23, 12, WATER[1])
    cv.hline(11, 23, 9, WATER[3])
    cv.hline(11, 23, 11, WATER[0])
    cv.rect(15, 13, 19, 15, WATER[4])  # 高光窗
    cv.rect(15, 14, 19, 15, WATER[3])
    # 手摇柄：支点 + 杠杆 + 握把
    cv.disc(13, 8, 2, IRON[2])
    cv.disc(13, 8, 1, IRON[4])
    cv.line(12, 8, 3, 4, IRON[0], 2)
    cv.line(12, 7, 3, 3, IRON[3], 1)
    cv.rect(2, 2, 5, 5, WOOD[2])
    cv.set(2, 2, WOOD[4])
    cv.set(3, 4, WOOD[0])
    # 出水口与水流
    cv.rect(20, 15, 28, 19, WATER[1])
    cv.hline(20, 28, 15, WATER[3])
    cv.hline(20, 28, 18, WATER[0])
    cv.vline(27, 16, 19, WATER[0])
    cv.rect(25, 19, 28, 21, WATER[2])
    for i, xx in enumerate((26, 27, 25, 26)):
        cv.set(xx, 22 + i, WATER[4] if i % 2 == 0 else WATER[3])
    # 地面水洼
    cv.hline(23, 30, 28, WATER[2])
    cv.hline(24, 29, 29, WATER[1])
    cv.set(25, 28, WATER[4])
    return cv.im


def gen_water_tank() -> Image.Image:
    cv = Canvas(64, 64)
    # 木架腿
    for px in (17, 43):
        shade_v(cv, px, 44, px + 5, 60, WOOD)
    cv.line(21, 48, 43, 57, WOOD[1], 2)
    cv.line(43, 48, 21, 57, WOOD[1], 2)
    cv.hline(14, 50, 47, WOOD[3])
    cv.hline(14, 50, 48, WOOD[0])
    # 支架上横梁
    cv.rect(13, 45, 51, 48, WOOD[1])
    cv.hline(13, 51, 45, WOOD[3])
    # 圆柱水箱
    shade_v(cv, 15, 18, 50, 47, IRON)
    cv.ellipse(32, 18, 17, 5, IRON[3])
    cv.ellipse(32, 17, 16, 4, IRON[4])
    cv.ellipse(32, 18, 12, 3, IRON[2])
    cv.ellipse(32, 17, 11, 2, IRON[1])
    cv.rect(28, 15, 36, 17, IRON[0])
    cv.hline(29, 35, 15, IRON[3])
    # 涂装水位窗
    for y in range(26, 40):
        for x in range(23, 30):
            c = WATER[3] if y < 36 else WATER[2]
            if x == 24:
                c = WATER[4]
            if y == 39:
                c = WATER[0]
            cv.set(x, y, c)
    cv.outline_rect(22, 25, 31, 41, IRON[1])
    cv.set(24, 27, WATER[4])
    cv.hline(23, 30, 37, WATER[4])
    # 铁箍与铆钉
    for yy in (24, 34, 44):
        cv.hline(15, 50, yy, IRON[0])
        cv.hline(15, 50, yy + 1, IRON[3])
        for xx in (18, 26, 34, 42, 48):
            cv.set(xx, yy + 1, IRON[4])
    # 顶部检修盖
    cv.rect(37, 11, 43, 14, IRON[1])
    cv.hline(37, 43, 11, IRON[4])
    cv.vline(44, 11, 14, IRON[0])
    # 出水管 + 红阀 + 水桶
    cv.rect(49, 39, 58, 43, IRON[2])
    cv.hline(49, 58, 39, IRON[4])
    cv.hline(49, 58, 42, IRON[0])
    cv.disc(55, 37, 4, RED[1])
    cv.disc(55, 37, 3, RED[3])
    cv.disc(55, 37, 1, IRON[4])
    cv.rect(57, 43, 59, 47, WATER[3])
    cv.set(58, 46, WATER[4])
    # 木桶
    shade_v(cv, 49, 48, 59, 59, WOOD)
    cv.ellipse(54, 48, 5, 2, WOOD[3])
    cv.ellipse(54, 48, 4, 1, WOOD[1])
    cv.hline(49, 59, 52, IRON[1])
    cv.hline(49, 59, 56, IRON[1])
    cv.hline(50, 58, 52, WATER[4])
    return cv.im


def gen_water_sprinkler() -> Image.Image:
    cv = Canvas(32, 32)
    # 三脚架
    cv.line(16, 15, 7, 29, IRON[1], 2)
    cv.line(7, 28, 15, 15, IRON[3], 1)
    cv.line(16, 15, 25, 29, IRON[1], 2)
    cv.line(25, 28, 17, 15, IRON[2], 1)
    cv.line(16, 15, 16, 29, IRON[0], 2)
    cv.line(15, 15, 15, 28, IRON[2], 1)
    cv.rect(6, 28, 10, 30, STONE[1])
    cv.rect(23, 28, 27, 30, STONE[1])
    cv.rect(14, 28, 18, 30, STONE[1])
    # 立管与喷头座
    shade_v(cv, 14, 11, 19, 16, BRASS)
    cv.rect(12, 9, 21, 12, BRASS[1])
    cv.hline(12, 21, 9, BRASS[3])
    cv.hline(12, 21, 11, BRASS[0])
    cv.disc(16, 8, 2, BRASS[3])
    cv.set(16, 8, BRASS[4])
    # 旋转喷臂（三嘴）
    cv.line(10, 7, 23, 6, BRASS[1], 2)
    cv.line(10, 6, 23, 5, BRASS[3], 1)
    cv.rect(8, 6, 11, 9, IRON[2])
    cv.rect(22, 4, 25, 7, IRON[2])
    cv.set(9, 6, IRON[4])
    cv.set(23, 4, IRON[4])
    # 水弧（稀疏高频点缀）
    drops = [(3, 4), (5, 2), (8, 1), (11, 2), (14, 2), (17, 2), (20, 1), (24, 1),
             (27, 3), (29, 5), (18, 12), (14, 10), (26, 10), (29, 8)]
    for i, (x, y) in enumerate(drops):
        cv.set(x, y, WATER[4] if i % 3 == 0 else WATER[3])
        if i % 4 == 0:
            cv.set(x + 1, y + 1, WATER[2])
    # 地面湿痕
    cv.hline(2, 11, 30, WATER[2])
    cv.set(4, 30, WATER[4])
    cv.hline(21, 30, 30, WATER[2])
    cv.set(27, 30, WATER[4])
    return cv.im


def gen_water_pipe() -> Image.Image:
    cv = Canvas(32, 32)
    # 横向贯穿管道，左右满幅便于邻接
    for y in range(15, 24):
        t = (y - 15) / 8.0
        if y == 15:
            c = IRON[1]
        elif y == 16:
            c = IRON[4]
        elif y == 17:
            c = IRON[3]
        elif y <= 19:
            c = IRON[2]
        elif y <= 21:
            c = IRON[1]
        else:
            c = IRON[0]
        cv.hline(0, 32, y, c)
    cv.hline(0, 32, 15, IRON[0])
    cv.hline(0, 32, 23, IRON[0])
    # 金属高光条与锈点
    cv.hline(2, 30, 16, IRON[4])
    for xx in range(3, 30, 5):
        cv.set(xx, 18, IRON[3])
    # 法兰箍
    for fx in (5, 20):
        cv.rect(fx, 12, fx + 5, 26, IRON[1])
        cv.hline(fx, fx + 5, 12, IRON[3])
        cv.vline(fx, 12, 26, IRON[3])
        cv.vline(fx + 4, 12, 26, IRON[0])
        cv.rect(fx + 1, 14, fx + 4, 16, IRON[2])
        cv.set(fx + 2, 21, IRON[4])
        cv.set(fx + 2, 22, IRON[0])
    # 中段观察窗与漏水
    cv.rect(12, 17, 17, 21, WATER[1])
    cv.rect(13, 18, 16, 21, WATER[3])
    cv.set(13, 18, WATER[4])
    cv.set(15, 20, WATER[4])
    # 管身支撑枕木
    cv.rect(8, 24, 16, 28, WOOD[1])
    cv.hline(8, 16, 24, WOOD[3])
    cv.hline(8, 16, 27, WOOD[0])
    cv.rect(21, 24, 28, 28, WOOD[1])
    cv.hline(21, 28, 24, WOOD[3])
    cv.hline(21, 28, 27, WOOD[0])
    # 水滴与水洼
    cv.set(12, 24, WATER[4])
    cv.set(13, 25, WATER[3])
    cv.hline(10, 16, 28, WATER[2])
    cv.set(12, 28, WATER[4])
    return cv.im


def gen_water_valve() -> Image.Image:
    cv = Canvas(32, 32)
    # 横向管道
    for y in range(16, 24):
        if y == 16:
            c = IRON[0]
        elif y == 17:
            c = IRON[4]
        elif y in (18, 19):
            c = IRON[3]
        elif y in (20, 21):
            c = IRON[1]
        else:
            c = IRON[0]
        cv.hline(0, 32, y, c)
    cv.hline(0, 32, 16, IRON[0])
    cv.hline(0, 32, 23, IRON[0])
    # 法兰
    for fx in (2, 25):
        cv.rect(fx, 13, fx + 5, 27, IRON[1])
        cv.hline(fx, fx + 5, 13, IRON[4])
        cv.vline(fx, 13, 27, IRON[3])
        cv.vline(fx + 4, 13, 27, IRON[0])
        for yy in (16, 23):
            cv.set(fx + 2, yy, IRON[4])
    # 阀体
    cv.rect(11, 13, 21, 27, IRON[1])
    cv.hline(11, 21, 13, IRON[3])
    cv.vline(11, 13, 27, IRON[4])
    cv.vline(20, 13, 27, IRON[0])
    # 阀杆
    cv.rect(15, 5, 18, 14, BRASS[1])
    cv.vline(15, 5, 14, BRASS[4])
    cv.vline(17, 5, 14, BRASS[0])
    cv.rect(13, 11, 19, 14, IRON[1])
    cv.hline(13, 19, 11, IRON[3])
    # 红色手轮（有辐条）
    cv.disc(16, 6, 6, RED[0])
    cv.disc(16, 6, 5, RED[2])
    cv.disc(16, 6, 4, RED[1])
    for ang in range(0, 360, 45):
        dx = int(round(math.cos(math.radians(ang)) * 5))
        dy = int(round(math.sin(math.radians(ang)) * 5))
        cv.line(16, 6, 16 + dx, 6 + dy, RED[1], 1)
    cv.disc(16, 6, 4, RED[2])
    cv.disc(16, 6, 2, RED[3])
    cv.disc(16, 6, 1, BRASS[3])
    cv.set(14, 4, RED[4])
    # 高光弧
    cv.set(12, 3, RED[4])
    cv.set(10, 6, RED[3])
    # 一点水珠
    cv.set(24, 25, WATER[4])
    cv.set(24, 26, WATER[3])
    return cv.im


def gen_seed_drill() -> Image.Image:
    cv = Canvas(32, 32)
    # 车架与牵引杆
    cv.line(2, 21, 10, 18, IRON[1], 2)
    cv.line(2, 20, 10, 17, IRON[3], 1)
    cv.rect(5, 20, 9, 23, IRON[2])
    # 种箱（红漆木箱）
    panel_wall(cv, 9, 10, 24, 21, RED, timber=None)
    cv.hline(9, 24, 10, RED[4])
    cv.hline(9, 24, 20, RED[0])
    cv.rect(11, 12, 22, 15, GOLD[2])  # 种子窗口
    cv.rect(12, 12, 21, 14, GOLD[3])
    for xx in range(12, 21, 2):
        cv.set(xx, 13, GOLD[4])
    cv.vline(16, 10, 21, RED[0])
    cv.vline(17, 10, 21, RED[1])
    cv.hline(9, 24, 18, RED[0])
    # 后轮（大）
    cv.disc(10, 25, 5, IRON[0])
    cv.disc(10, 25, 4, IRON[2])
    cv.disc(10, 25, 2, IRON[1])
    cv.disc(10, 25, 1, BRASS[3])
    cv.set(8, 22, IRON[4])
    # 前小轮
    cv.disc(23, 26, 3, IRON[0])
    cv.disc(23, 26, 2, IRON[2])
    cv.set(23, 26, BRASS[3])
    # 下种管与开沟盘
    cv.rect(25, 18, 28, 25, IRON[1])
    cv.hline(25, 28, 18, IRON[3])
    cv.vline(27, 18, 25, IRON[0])
    cv.set(26, 20, GOLD[4])
    cv.set(26, 22, GOLD[3])
    cv.disc(28, 27, 2, IRON[2])
    cv.set(27, 26, IRON[4])
    # 已播种子点与土沟
    cv.hline(18, 32, 29, hexc("#4e3927"))
    for xx in (19, 22, 25, 28, 31):
        cv.set(xx, 28, GOLD[4])
    return cv.im


def gen_harvester() -> Image.Image:
    cv = Canvas(32, 32)
    # 割台（前部，朝右）
    cv.rect(20, 17, 31, 25, GOLD[1])
    cv.hline(20, 31, 17, GOLD[3])
    cv.hline(20, 31, 24, GOLD[0])
    cv.rect(23, 15, 29, 18, GOLD[2])
    cv.hline(23, 29, 15, GOLD[4])
    # 拨禾轮
    cv.disc(26, 17, 4, IRON[1])
    cv.disc(26, 17, 3, GOLD[2])
    cv.disc(26, 17, 1, IRON[4])
    for ang in (0, 60, 120, 180, 240, 300):
        dx = int(round(math.cos(math.radians(ang)) * 4))
        dy = int(round(math.sin(math.radians(ang)) * 4))
        cv.line(26, 17, 26 + dx, 17 + dy, GOLD[4], 1)
    cv.set(24, 14, GOLD[4])
    # 机身
    shade_v(cv, 7, 13, 22, 23, GREEN)
    cv.hline(7, 22, 13, GREEN[4])
    cv.hline(7, 22, 22, GREEN[0])
    cv.hline(9, 20, 18, GREEN[0])
    cv.hline(9, 20, 19, GREEN[3])
    # 驾驶室
    cv.rect(15, 8, 22, 15, GREEN[1])
    cv.hline(15, 22, 8, GREEN[3])
    cv.vline(15, 8, 15, GREEN[2])
    cv.rect(17, 10, 21, 14, WATER[3])
    cv.vline(17, 10, 14, WATER[4])
    cv.vline(19, 10, 14, IRON[1])
    cv.hline(17, 21, 12, IRON[1])
    # 排气管
    cv.rect(12, 6, 14, 13, IRON[1])
    cv.vline(12, 6, 13, IRON[3])
    cv.hline(11, 15, 6, IRON[0])
    cv.set(13, 4, (220, 224, 220), 160)
    # 大后轮
    cv.disc(10, 24, 6, IRON[0])
    cv.disc(10, 24, 5, IRON[1])
    cv.disc(10, 24, 3, IRON[2])
    cv.disc(10, 24, 1, BRASS[3])
    cv.set(7, 21, IRON[4])
    # 前小轮
    cv.disc(23, 25, 4, IRON[0])
    cv.disc(23, 25, 3, IRON[1])
    cv.disc(23, 25, 1, BRASS[3])
    cv.set(21, 23, IRON[4])
    # 粮仓盖与麦穗
    cv.rect(8, 11, 14, 13, GOLD[2])
    cv.hline(8, 14, 11, GOLD[4])
    cv.set(31, 26, GOLD[4])
    cv.set(30, 27, GOLD[3])
    return cv.im


# ---------------------------------------------------------------- 64×64 设施

def gen_mill() -> Image.Image:
    cv = Canvas(64, 64)
    # 屋顶
    tile_roof(cv, 7, 4, 57, 25, ROOF_BROWN, ridge_w=6)
    cv.hline(16, 48, 4, ROOF_BROWN[4])
    cv.hline(16, 48, 5, ROOF_BROWN[1])
    cv.hline(16, 48, 6, ROOF_BROWN[0])
    # 墙体（奶油灰泥 + 木梁）
    panel_wall(cv, 10, 25, 54, 55, CREAM, timber=WOOD, beam_xs=[10, 30, 51])
    # 石基
    stone_base(cv, 8, 55, 56, 61)
    # 窗
    draw_window(cv, 16, 31, 10, 10, WOOD[1])
    draw_window(cv, 38, 31, 10, 10, WOOD[1])
    # 门
    draw_door(cv, 25, 39, 14, 16, WOOD, WOOD[1])
    # 阁楼小窗 + 滑轮梁
    cv.rect(28, 18, 36, 23, WOOD[1])
    cv.rect(29, 19, 35, 22, WATER[2])
    cv.hline(29, 35, 19, WATER[4])
    cv.vline(32, 19, 22, WOOD[0])
    cv.hline(25, 39, 17, WOOD[0])
    cv.hline(25, 39, 16, WOOD[3])
    cv.rect(35, 17, 38, 26, WOOD[1])
    cv.vline(35, 17, 26, WOOD[3])
    cv.set(37, 23, IRON[0])
    # 右侧招牌：面粉袋图案
    cv.rect(43, 17, 55, 27, CREAM[3])
    cv.outline_rect(43, 17, 55, 27, WOOD[0])
    cv.rect(46, 20, 52, 25, CREAM[4])
    cv.hline(46, 52, 20, WOOD[2])
    cv.vline(49, 20, 25, WOOD[1])
    cv.set(48, 22, WOOD[2])
    cv.set(50, 22, WOOD[2])
    cv.hline(43, 55, 17, CREAM[4])
    # 门口麻袋
    for i, sx in enumerate((42, 48)):
        sy = 51 - i * 2
        cv.rect(sx, sy, sx + 7, sy + 10, CREAM[2])
        cv.hline(sx, sx + 7, sy, CREAM[4])
        cv.hline(sx, sx + 7, sy + 9, CREAM[0])
        cv.vline(sx + 3, sy, sy + 10, CREAM[1])
        cv.rect(sx + 2, sy - 2, sx + 5, sy, CREAM[1])
        cv.set(sx + 3, sy + 5, GOLD[2])
    # 左侧石磨盘与木架
    cv.disc(6, 47, 7, STONE[0])
    cv.disc(6, 47, 6, STONE[2])
    cv.disc(6, 47, 1, STONE[0])
    cv.disc(5, 46, 4, STONE[3])
    cv.set(4, 44, STONE[4])
    cv.rect(5, 52, 8, 58, WOOD[1])
    cv.vline(5, 52, 58, WOOD[3])
    # 右侧出粉布袋/风管
    cv.rect(52, 43, 59, 48, WOOD[1])
    cv.hline(52, 59, 43, WOOD[3])
    cv.hline(52, 59, 47, WOOD[0])
    cv.rect(54, 48, 58, 52, CREAM[4])
    cv.set(55, 50, CREAM[2])
    cv.set(57, 53, GOLD[3])
    # 墙角受光
    cv.vline(10, 25, 55, CREAM[4])
    return cv.im


def gen_jam_workshop() -> Image.Image:
    cv = Canvas(64, 64)
    # 屋顶
    tile_roof(cv, 8, 5, 56, 24, ROOF_RED, ridge_w=7)
    cv.hline(17, 47, 5, ROOF_RED[4])
    cv.hline(17, 47, 6, ROOF_RED[1])
    cv.hline(17, 47, 7, ROOF_RED[0])
    # 烟囱
    cv.rect(43, 2, 49, 13, hexc("#9a5f4a"))
    for yy in range(2, 13):
        if yy % 3 == 0:
            cv.hline(43, 49, yy, hexc("#6e4233"))
    cv.hline(43, 49, 2, hexc("#c07e66"))
    cv.vline(43, 2, 13, hexc("#b0725c"))
    cv.vline(48, 2, 13, hexc("#5a3529"))
    steam(cv, 46, 2, 2)
    # 墙体
    panel_wall(cv, 10, 24, 54, 55, CREAM, timber=WOOD, beam_xs=[10, 51])
    stone_base(cv, 8, 55, 56, 61)
    # 窗（窗内果酱罐）
    draw_window(cv, 14, 31, 12, 11, WOOD[1])
    cv.rect(16, 35, 19, 40, RED[2])
    cv.hline(16, 19, 35, RED[4])
    cv.rect(21, 34, 24, 40, hexc("#b7772f"))
    cv.hline(21, 24, 34, GOLD[4])
    # 门
    draw_door(cv, 28, 39, 13, 16, WOOD, WOOD[1])
    # 招牌：果酱罐
    cv.rect(39, 15, 53, 27, CREAM[4])
    cv.outline_rect(39, 15, 53, 27, WOOD[0])
    cv.hline(39, 53, 15, CREAM[4])
    cv.rect(43, 19, 49, 25, RED[2])
    cv.rect(44, 18, 48, 20, GOLD[2])
    cv.hline(43, 49, 19, GOLD[4])
    cv.vline(44, 20, 25, RED[4])
    cv.set(46, 22, RED[0])
    cv.set(45, 24, RED[0])
    cv.set(52, 2, RED[4])
    cv.set(51, 6, RED[2])
    # 门口木桶与铜锅
    shade_v(cv, 8, 46, 17, 58, WOOD)
    cv.ellipse(12, 46, 4, 2, WOOD[3])
    cv.ellipse(12, 46, 3, 1, RED[2])
    cv.hline(8, 17, 50, IRON[1])
    cv.hline(8, 17, 55, IRON[1])
    # 铜锅 + 蒸汽
    cv.disc(47, 51, 6, COPPER[1])
    cv.disc(47, 51, 5, COPPER[2])
    cv.disc(46, 50, 3, COPPER[3])
    cv.set(45, 48, COPPER[4])
    cv.hline(40, 54, 46, COPPER[0])
    cv.hline(41, 53, 45, COPPER[3])
    for xx in (42, 46, 50):
        cv.rect(xx, 56, xx + 1, 58, IRON[2])
        cv.set(xx, 57, IRON[4])
    steam(cv, 46, 43, 4, (238, 220, 214))
    steam(cv, 49, 44, 3, (238, 220, 214))
    # 右侧果筐（红果 + 绿叶）
    cv.rect(51, 44, 62, 55, WOOD[2])
    cv.hline(51, 62, 44, WOOD[4])
    cv.hline(51, 62, 54, WOOD[0])
    for xx in range(53, 61, 3):
        cv.vline(xx, 45, 54, WOOD[1])
    for i, (fx, fy) in enumerate(((53, 41), (56, 40), (59, 41), (54, 43), (58, 43))):
        cv.disc(fx, fy, 2, RED[2])
        cv.set(fx - 1, fy - 1, RED[4])
        cv.set(fx + 1, fy + 1, RED[0])
        cv.set(fx + 1, fy - 2, GREEN[2])
    cv.rect(53, 55, 60, 58, hexc("#4e3927"))
    # 左墙高光
    cv.vline(10, 24, 55, CREAM[4])
    return cv.im


def gen_dryer() -> Image.Image:
    cv = Canvas(64, 64)
    # 单坡木棚屋顶（左高右低）
    for row_i in range(22):
        y = 4 + row_i
        x0 = 6 + row_i // 2
        x1 = 58 - row_i // 3
        for x in range(x0, x1):
            col = (x + (row_i // 3 % 2) * 4) // 7
            c = mix(ROOF_BROWN[2], ROOF_BROWN[3], 0.3 + ((col + row_i // 3) % 3 - 1) * 0.16)
            if row_i % 3 == 0:
                c = ROOF_BROWN[1]
            if x > (x0 + x1) // 2:
                c = darken(c, 0.10)
            if x == x0 or x == x1 - 1:
                c = ROOF_BROWN[0]
            cv.set(x, y, c)
    cv.hline(6, 60, 4, ROOF_BROWN[4])
    cv.hline(6, 60, 25, ROOF_BROWN[0])
    cv.hline(7, 59, 26, ROOF_BROWN[2])
    cv.hline(7, 59, 27, ROOF_BROWN[0])
    # 棚内暗背景
    cv.rect(12, 28, 53, 56, hexc("#2e2a22"))
    cv.rect(13, 29, 52, 55, hexc("#3b3428"))
    # 立柱
    for px in (9, 50):
        shade_v(cv, px, 28, px + 6, 60, WOOD)
    # 石基
    stone_base(cv, 8, 58, 57, 63)
    # 三层晾架
    shelves = [(31, 37), (40, 46), (49, 55)]
    for si, (sy0, sy1) in enumerate(shelves):
        # 架板
        cv.rect(14, sy1 - 2, 51, sy1, WOOD[1])
        cv.hline(14, 51, sy1 - 2, WOOD[3])
        cv.hline(14, 51, sy1 - 1, WOOD[0])
        # 竹筛 + 果干/草束
        for i in range(15, 50, 6):
            xx = i + (si * 2) % 3
            if si == 0:
                # 橙色果干片
                cv.rect(xx, sy0, xx + 4, sy1 - 3, hexc("#d9822f"))
                cv.set(xx, sy0, GOLD[4])
                cv.set(xx + 2, sy0 + 2, hexc("#b53a2f"))
                cv.set(xx + 3, sy0 + 3, hexc("#8f2c25"))
            elif si == 1:
                # 绿色香草束
                cv.rect(xx, sy0, xx + 4, sy1 - 3, GREEN[2])
                cv.set(xx + 1, sy0, GREEN[4])
                cv.set(xx + 2, sy0 + 1, GREEN[3])
                cv.set(xx + 1, sy0 + 3, GREEN[0])
                cv.set(xx + 3, sy0 + 2, GREEN[1])
            else:
                # 红色莓果串
                for k in range(3):
                    cv.disc(xx + 1, sy0 + 2 + k * 2, 1, RED[2])
                    cv.set(xx, sy0 + 1 + k * 2, RED[4])
    # 侧边挂着的干燥草捆
    cv.rect(45, 21, 49, 25, GREEN[2])
    cv.vline(47, 21, 25, WOOD[0])
    cv.set(46, 21, GREEN[4])
    cv.set(48, 23, GREEN[0])
    cv.vline(47, 25, 28, WOOD[1])
    # 招牌：太阳（烘干）
    cv.disc(19, 16, 5, GOLD[1])
    cv.disc(19, 16, 4, GOLD[3])
    cv.disc(19, 16, 2, GOLD[4])
    for ang in range(0, 360, 45):
        dx = int(round(math.cos(math.radians(ang)) * 8))
        dy = int(round(math.sin(math.radians(ang)) * 8))
        cv.line(19, 16, 19 + dx, 16 + dy, GOLD[2], 1)
        cv.set(19 + dx, 16 + dy, GOLD[4])
    # 右下干柴与陶罐
    shade_v(cv, 52, 48, 61, 60, COPPER)
    cv.ellipse(56, 48, 5, 2, COPPER[3])
    cv.ellipse(56, 48, 4, 1, COPPER[1])
    cv.hline(52, 61, 53, COPPER[0])
    for i in range(3):
        cv.rect(8, 55 - i * 2, 15, 57 - i * 2, WOOD[2])
        cv.hline(8, 15, 55 - i * 2, WOOD[4])
        cv.hline(8, 15, 56 - i * 2, WOOD[0])
    # 微风拂动的烟/热气
    steam(cv, 30, 11, 3, (232, 226, 208))
    return cv.im


SPECS = {
    "water_pump": (32, 32, gen_water_pump, "art/water_placeholders/water_pump_placeholder.png"),
    "water_tank": (64, 64, gen_water_tank, "art/water_placeholders/water_tank_placeholder.png"),
    "water_sprinkler": (32, 32, gen_water_sprinkler, "art/water_placeholders/water_sprinkler_placeholder.png"),
    "water_pipe": (32, 32, gen_water_pipe, "art/water_placeholders/water_pipe_placeholder.png"),
    "water_valve": (32, 32, gen_water_valve, "art/water_placeholders/water_valve_placeholder.png"),
    "seed_drill": (32, 32, gen_seed_drill, "art/water_placeholders/seed_drill_placeholder.png"),
    "harvester": (32, 32, gen_harvester, "art/water_placeholders/harvester_placeholder.png"),
    "mill": (64, 64, gen_mill, "art/water_placeholders/mill_placeholder.png"),
    "jam_workshop": (64, 64, gen_jam_workshop, "art/water_placeholders/jam_workshop_placeholder.png"),
    "dryer": (64, 64, gen_dryer, "art/water_placeholders/dryer_placeholder.png"),
}


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--preview", default="")
    args = ap.parse_args()
    out = []
    for bid, (w, h, fn, _old) in SPECS.items():
        im = fn()
        assert im.size == (w, h), f"{bid}: {im.size} != {(w, h)}"
        path = OUT / f"building_{bid}.png"
        im.save(path)
        out.append((bid, im))
        print(f"[art] building_{bid}.png {im.size}")

    if args.preview:
        cols, cell, label_h = 5, 160, 24
        rows = (len(out) + cols - 1) // cols
        sheet = Image.new("RGB", (cols * cell, rows * cell + label_h), (247, 244, 236))
        from PIL import ImageDraw
        d = ImageDraw.Draw(sheet)
        for i, (bid, im) in enumerate(out):
            scale = 2 if im.width <= 32 else 1
            big = im.resize((im.width * scale, im.height * scale), Image.NEAREST)
            x = (i % cols) * cell + (cell - big.width) // 2
            y = (i // cols) * cell + 8 + (cell - 16 - big.height) // 2
            sheet.paste(big, (x, y), big)
            d.text(((i % cols) * cell + 8, (i // cols) * cell + cell - 14), bid, fill=(40, 40, 40))
        sheet.save(args.preview)
        print(f"[art] preview -> {args.preview}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())