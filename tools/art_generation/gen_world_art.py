#!/usr/bin/env python3
"""正式世界美术生成器 · B1 地形

产出与运行时契约完全一致的地形图集（8 列 × 4 行 × 32px），直接写 art/：

    terrain.png / terrain_spring|summer|autumn|winter.png

设计依据见 docs/development/p6_art_spec_v2.md：
五阶色板、三层细节（低频大形 / 中频质地 / 高频点缀）、周期 64 的低频场。

用法：
    python3 tools/art_generation/gen_world_art.py                # 生成全部地形
    python3 tools/art_generation/gen_world_art.py --preview x.png # 另出一张 4× 对照图
"""
from __future__ import annotations

import argparse
import math
import random
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent.parent
OUT = ROOT / "art"

T = 32
COLS = 8
ROWS = 4

# ------------------------------------------------------------------ 色板
C_GRASS = (0x6D, 0x9C, 0x48)
C_GRASS_L = (0x83, 0xB1, 0x58)
C_GRASS_D = (0x5B, 0x88, 0x40)
C_DIRT = (0x7D, 0x5C, 0x3E)
C_PATH = (0xA9, 0x8E, 0x63)
C_WATER = (0x3D, 0x7E, 0xA6)
C_WATER_L = (0x69, 0xAE, 0xD0)
C_SAND = (0xC9, 0xB1, 0x84)
C_FOREST = (0x4A, 0x6F, 0x36)
C_STONE = (0x8B, 0x8B, 0x83)
C_WOOD = (0x9A, 0x6B, 0x42)

P_DIRT_S = (0x4E, 0x39, 0x27)
P_DIRT_L = (0x97, 0x76, 0x4F)
P_PATH_S = (0x7A, 0x62, 0x42)
P_PATH_L = (0xC0, 0xA9, 0x7C)
P_PATH_H = (0xDC, 0xC7, 0x9B)
P_WATER_H = (0xA6, 0xD6, 0xE8)
P_SAND_L = (0xDE, 0xD0, 0xA4)
P_SAND_S = (0xA0, 0x8A, 0x5F)
P_STONE_S = (0x5D, 0x5D, 0x57)
P_STONE_L = (0xA5, 0xA5, 0x9B)
P_STONE_H = (0xC6, 0xC6, 0xBC)
P_WOOD_S = (0x4F, 0x35, 0x21)

SEASONS = [
    {"key": "spring", "grass": C_GRASS, "grass_l": C_GRASS_L, "grass_d": C_GRASS_D, "forest": C_FOREST},
    {"key": "summer", "grass": (0x5F, 0x94, 0x40), "grass_l": (0x7C, 0xAE, 0x4D),
     "grass_d": (0x4F, 0x7C, 0x37), "forest": (0x3D, 0x66, 0x30)},
    {"key": "autumn", "grass": (0x8E, 0x9A, 0x4B), "grass_l": (0xA9, 0xAE, 0x60),
     "grass_d": (0x76, 0x7D, 0x3A), "forest": (0x6B, 0x6A, 0x34)},
    {"key": "winter", "grass": (0xA7, 0xB4, 0xA6), "grass_l": (0xC8, 0xD2, 0xC6),
     "grass_d": (0x8C, 0x9A, 0x8B), "forest": (0x88, 0x93, 0x7F)},
]


# ------------------------------------------------------------------ 色彩工具
def lerp(a: tuple[int, int, int], b: tuple[int, int, int], t: float) -> tuple[int, int, int]:
    t = max(0.0, min(1.0, t))
    return tuple(int(round(a[i] + (b[i] - a[i]) * t)) for i in range(3))


def lighten(c, f: float):
    return tuple(int(round(v + (255 - v) * f)) for v in c[:3])


def darken(c, f: float):
    return tuple(int(round(v * (1.0 - f))) for v in c[:3])


def jitter(c, rng: random.Random, amt: float = 0.03):
    d = rng.uniform(-amt, amt)
    return lighten(c, d) if d > 0 else darken(c, -d)


TAU = 2.0 * math.pi


def hash01(x: int, y: int, s: int = 0) -> float:
    """世界坐标哈希：同一坐标永远同一值，草叶因此跨 tile 连续分布"""
    n = (x * 374761393 + y * 668265263 + s * 2147483647) & 0xFFFFFFFF
    n = ((n ^ (n >> 13)) * 1274126177) & 0xFFFFFFFF
    return ((n ^ (n >> 16)) & 0xFFFFFF) / float(0xFFFFFF)


def lf(x: int, y: int, salt: float = 0.0) -> float:
    """周期严格 32 的可平铺场：跨 tile 连续，不会出现棋盘格。

    所有谐波的周期都整除 32，因此任意 32 的整数倍平移后取值不变，
    相邻格在 boundary 上自然衔接；频率取 2/3/5/7 让斑驳细碎而非一块一色。
    """
    a = math.sin(TAU * 2.0 * x / T + salt) * math.cos(TAU * 3.0 * y / T + salt * 0.7)
    b = math.sin(TAU * 5.0 * x / T + salt * 1.3) * math.sin(TAU * 4.0 * y / T + salt * 0.5)
    c = math.cos(TAU * 7.0 * x / T + TAU * 6.0 * y / T + salt * 2.1)
    return max(0.0, min(1.0, 0.5 + 0.145 * a + 0.095 * b + 0.065 * c))


def blend(v: float, d, b, l):
    """连续插值：地面只做柔和明暗，不出现硬边色块"""
    t = max(0.0, min(1.0, 0.5 + (v - 0.5) * 0.75))
    return lerp(d, b, t * 2.0) if t < 0.5 else lerp(b, l, (t - 0.5) * 2.0)


class Tile:
    """单个 32×32 格的绘制上下文"""

    def __init__(self, im: Image.Image, cx: int, cy: int, seed: int):
        self.im = im
        self.ox = cx * T
        self.oy = cy * T
        self.rng = random.Random(seed)

    def px(self, x: int, y: int, c):
        if 0 <= self.ox + x < self.im.width and 0 <= self.oy + y < self.im.height:
            self.im.putpixel((self.ox + x, self.oy + y), (c[0], c[1], c[2], 255))

    def rect(self, x: int, y: int, w: int, h: int, c):
        for yy in range(y, y + h):
            for xx in range(x, x + w):
                self.px(xx, yy, c)

    def disc(self, cx: int, cy: int, r: float, c):
        ri = int(math.ceil(r))
        for yy in range(cy - ri, cy + ri + 1):
            for xx in range(cx - ri, cx + ri + 1):
                if (xx - cx) ** 2 + (yy - cy) ** 2 <= r * r:
                    self.px(xx, yy, c)


# ------------------------------------------------------------------ 地表 tile
def tile_grass(t: Tile, variant: int, pal: dict, lift: float = 0.0) -> None:
    base, light, dark = pal["grass"], pal["grass_l"], pal["grass_d"]
    shadow = darken(dark, 0.26)
    hi = lighten(light, 0.22)
    if lift > 0:
        base, light, dark = lighten(base, lift), lighten(light, lift), lighten(dark, lift * 0.5)
        shadow, hi = lighten(shadow, lift * 0.4), lighten(hi, lift * 0.5)
    elif lift < 0:
        k = -lift
        base, light = darken(base, k), darken(light, k * 0.5)
        dark, shadow, hi = darken(dark, k), darken(shadow, k * 0.8), darken(hi, k * 0.5)
    salt = 0.0
    ox, oy = t.ox, t.oy
    for y in range(T):
        for x in range(T):
            c = blend(lf(ox + x, oy + y, salt), dark, base, light)
            if hash01(ox + x, oy + y, 191) < 0.008:
                c = light
            t.px(x, y, c)
    # 草叶：按世界坐标哈希放置，跨 tile 连续，密度全图均匀
    dens = 0.52
    if variant == 5:
        dens = 0.82
    elif variant == 7:
        dens = 0.22
    elif variant == 4:
        dens = 0.40
    step = 4
    for gy in range(0, T, step):
        for gx in range(0, T, step):
            if hash01(ox + gx, oy + gy, 17) > dens:
                continue
            bx = gx + int(hash01(ox + gx, oy + gy, 31) * (step - 1))
            by = gy + int(hash01(ox + gx, oy + gy, 53) * (step - 1)) + 2
            if by >= T:
                by = T - 1
            hgt = 2 if hash01(ox + bx, oy + by, 71) < 0.6 else 3
            lean = 1 if hash01(ox + bx, oy + by, 97) < 0.18 else 0
            for k in range(hgt):
                off = lean if k >= hgt - 1 else 0
                t.px(bx + off, by - k, dark)
            t.px(bx + lean, by - hgt, light if hash01(ox + bx, oy + by, 113) < 0.65 else hi)
            if by + 1 < T:
                t.px(bx, by + 1, shadow)
    if variant == 4:
        for i in range(6):
            fx = t.rng.randrange(3, T - 5)
            fy = t.rng.randrange(4, T - 5)
            t.px(fx, fy + 1, shadow)
            petal = (0xF2, 0xD5, 0x5E) if i % 2 == 0 else (0xE3, 0x90, 0xB4)
            t.px(fx, fy, petal)
            t.px(fx + 1, fy, lighten(petal, 0.18))
            t.px(fx, fy - 1, lighten(petal, 0.32))
            t.px(fx + 1, fy - 1, petal)
    if variant == 7:
        for _ in range(3):
            sx = t.rng.randrange(2, T - 7)
            sy = t.rng.randrange(2, T - 6)
            w, h = t.rng.randrange(3, 7), t.rng.randrange(2, 5)
            for yy in range(h):
                for xx in range(w):
                    if t.rng.random() < 0.86:
                        t.px(sx + xx, sy + yy, jitter(C_DIRT, t.rng, 0.05))
            for xx in range(w):
                t.px(sx + xx, sy - 1, shadow)


def tile_dirt(t: Tile) -> None:
    dk = darken(C_DIRT, 0.16)
    ox, oy = t.ox, t.oy
    for y in range(T):
        for x in range(T):
            t.px(x, y, blend(lf(ox + x, oy + y, 12.5), dk, C_DIRT, P_DIRT_L))
    for _ in range(12):
        ax = t.rng.randrange(0, T - 3)
        ay = t.rng.randrange(1, T - 2)
        for k in range(t.rng.randrange(2, 4)):
            t.px(ax + k, ay - k, dk)
    for _ in range(4):
        sx = t.rng.randrange(1, T - 4)
        sy = t.rng.randrange(1, T - 4)
        c = lerp(C_STONE, C_DIRT, 0.35)
        t.px(sx, sy, lighten(c, 0.18))
        t.px(sx + 1, sy, c)
        t.px(sx, sy + 1, c)
        t.px(sx + 1, sy + 1, darken(c, 0.22))
        t.px(sx + 2, sy + 1, P_DIRT_S)


def tile_path(t: Tile) -> None:
    ox, oy = t.ox, t.oy
    for y in range(T):
        for x in range(T):
            t.px(x, y, blend(lf(ox + x, oy + y, 31.0), darken(C_PATH, 0.14), C_PATH, P_PATH_L))
    for _ in range(5):
        gx = t.rng.randrange(1, T - 8)
        gy = t.rng.randrange(1, T - 6)
        for _k in range(t.rng.randrange(3, 6)):
            px_ = gx + t.rng.randrange(0, 6)
            py_ = gy + t.rng.randrange(0, 5)
            t.px(px_, py_, P_PATH_H)
            t.px(px_ + 1, py_, P_PATH_L)
            t.px(px_, py_ + 1, P_PATH_S)
    for lane in (9, 22):
        lx = 0
        while lx < T:
            seg = t.rng.randrange(3, 8)
            for k in range(seg):
                if lx + k < T:
                    t.px(lx + k, lane, P_PATH_S)
                    if t.rng.random() < 0.5:
                        t.px(lx + k, lane + 1, darken(C_PATH, 0.2))
            lx += seg + t.rng.randrange(1, 4)


def tile_water(t: Tile, base=C_WATER) -> None:
    deep = darken(base, 0.18)
    top = lighten(base, 0.05)
    ox, oy = t.ox, t.oy
    for y in range(T):
        for x in range(T):
            # 纵向缓变（周期 32，跨格连续）+ 细碎明暗
            c = lerp(top, deep, 0.5 + 0.34 * math.sin(TAU * y / T + ox * 0.01))
            v = lf(ox + x, oy + y, 4.0)
            c = lerp(c, lighten(c, 0.06), max(0.0, v - 0.55) * 1.4)
            # 水平波纹：周期 8，跨格对齐
            w = math.sin(TAU * y / 8.0)
            if w > 0.72:
                c = lighten(c, 0.05)
            t.px(x, y, jitter(c, t.rng, 0.010))
    for _ in range(4):
        ry = t.rng.randrange(3, T - 4)
        rx = t.rng.randrange(0, T - 12)
        w = t.rng.randrange(6, 11)
        for k in range(w):
            fade = 1.0 - abs(k / w - 0.5) * 2.0
            if fade < 0.25:
                continue
            yy = ry + (0 if k < w / 2 else 1)
            t.px(rx + k, yy, C_WATER_L if fade > 0.6 else darken(P_WATER_H, 0.25))
            if fade > 0.7:
                t.px(rx + k, yy - 1, darken(C_WATER_L, 0.2))
    for _ in range(2):
        t.px(t.rng.randrange(1, T - 2), t.rng.randrange(1, T - 2), P_WATER_H)


def tile_shore(t: Tile, side: int) -> None:
    tile_water(t)
    ox, oy = t.ox, t.oy
    for y in range(T):
        for x in range(T):
            d = {0: T - 1 - x, 1: y, 2: T - 1 - y, 3: x}[side]
            edge = 3.5 + lf(ox + x, oy + y, 61.0) * 3.5
            if d < edge:
                tt = d / edge
                c = lerp(P_SAND_L, C_SAND, tt * 0.75)
                if d <= 1:
                    c = darken(c, 0.10)
                t.px(x, y, jitter(c, t.rng, 0.05))
                if d >= int(edge) - 2 and t.rng.random() < 0.18:
                    t.px(x, y, P_SAND_S)


def tile_sand(t: Tile) -> None:
    ox, oy = t.ox, t.oy
    for y in range(T):
        for x in range(T):
            t.px(x, y, blend(lf(ox + x, oy + y, 71.0), darken(C_SAND, 0.10), C_SAND, P_SAND_L))
    for _ in range(2):
        ry = t.rng.randrange(5, T - 6)
        rx = t.rng.randrange(0, T - 14)
        for k in range(t.rng.randrange(8, 14)):
            t.px(rx + k, ry + (0 if k % 6 < 3 else 1), P_SAND_L)
    for _ in range(3):
        sx = t.rng.randrange(1, T - 3)
        sy = t.rng.randrange(1, T - 3)
        t.px(sx, sy, P_SAND_S)
        t.px(sx + 1, sy + 1, darken(P_SAND_S, 0.2))


def tile_forest(t: Tile, pal: dict) -> None:
    base = pal["forest"]
    dk, sh, lt = darken(base, 0.20), darken(base, 0.36), lighten(base, 0.14)
    ox, oy = t.ox, t.oy
    for y in range(T):
        for x in range(T):
            t.px(x, y, blend(lf(ox + x, oy + y, 83.0), dk, base, lt))
    for _ in range(2):
        cxp = t.rng.randrange(6, T - 6)
        cyp = t.rng.randrange(6, T - 6)
        t.disc(cxp, cyp, float(t.rng.randrange(2, 4)), dk)
        t.disc(cxp - 1, cyp - 1, 1.5, darken(dk, 0.05))
    for _ in range(6):
        lx = t.rng.randrange(0, T - 3)
        ly = t.rng.randrange(0, T - 3)
        lc = (0x8A, 0x7A, 0x3C) if t.rng.random() > 0.45 else (0x6B, 0x5A, 0x2E)
        t.px(lx, ly, lc)
        t.px(lx + 1, ly, lighten(lc, 0.15))
        t.px(lx, ly + 1, darken(lc, 0.2))
    for _ in range(2):
        bx = t.rng.randrange(1, T - 8)
        by = t.rng.randrange(2, T - 3)
        for k in range(t.rng.randrange(4, 8)):
            t.px(bx + k, by + (1 if k % 4 == 0 else 0), P_WOOD_S)


def tile_stone(t: Tile) -> None:
    ox, oy = t.ox, t.oy
    for gy in range(0, T, 16):
        for gx in range(0, T, 16):
            tint = t.rng.uniform(-0.09, 0.09)
            blk = lighten(C_STONE, tint) if tint > 0 else darken(C_STONE, -tint)
            salt = (gx + gy) * 0.7
            for yy in range(16):
                for xx in range(16):
                    t.px(gx + xx, gy + yy, blend(lf(ox + gx + xx, oy + gy + yy, salt),
                                                  darken(blk, 0.14), blk, P_STONE_L))
            for xx in range(16):
                t.px(gx + xx, gy, darken(P_STONE_H, 0.06))
                t.px(gx + xx, gy + 15, darken(P_STONE_S, 0.10))
            for yy in range(16):
                t.px(gx, gy + yy, lighten(P_STONE_L, 0.06))
                t.px(gx + 15, gy + yy, darken(P_STONE_S, 0.10))
            if t.rng.random() < 0.55:
                cx0 = gx + t.rng.randrange(2, 13)
                cy0 = gy + t.rng.randrange(2, 10)
                for k in range(t.rng.randrange(3, 7)):
                    t.px(cx0 + k, cy0 + k // 3, P_STONE_S)
    for gx in (16, 32, 48):
        for yy in range(T):
            t.px(gx, yy, darken(P_STONE_S, 0.22))
    for gy in (16, 32, 48):
        for xx in range(T):
            t.px(xx, gy, darken(P_STONE_S, 0.22))


def tile_wood(t: Tile) -> None:
    for row in range(4):
        py0 = row * 8
        tint = t.rng.uniform(-0.04, 0.04)
        plank = lighten(C_WOOD, tint) if tint > 0 else darken(C_WOOD, -tint)
        for yy in range(8):
            for xx in range(T):
                v = lf(t.ox + xx, t.oy + py0 + yy, row * 3.1)
                c = plank
                if v > 0.80:
                    c = lighten(plank, 0.07)
                elif v < 0.22:
                    c = lighten(P_WOOD_S, 0.08)
                t.px(xx, py0 + yy, c)
        for xx in range(T):
            t.px(xx, py0, lighten(plank, 0.09))
            t.px(xx, py0 + 7, P_WOOD_S)
        ty = py0 + 3
        tx = 0
        while tx < T:
            seg = t.rng.randrange(4, 10)
            for k in range(seg):
                if tx + k < T:
                    t.px(tx + k, ty, darken(plank, 0.13))
            tx += seg + t.rng.randrange(2, 6)
        if t.rng.random() < 0.6:
            nx = t.rng.randrange(3, T - 3)
            t.px(nx, py0 + 3, P_STONE_L)
            t.px(nx + 1, py0 + 3, P_STONE_S)


def tile_tilled(t: Tile) -> None:
    soil, ridge, furrow = (0x6B, 0x4F, 0x33), (0x8A, 0x6A, 0x45), (0x4A, 0x35, 0x24)
    ox, oy = t.ox, t.oy
    for y in range(T):
        for x in range(T):
            t.px(x, y, blend(lf(ox + x, oy + y, 91.0), darken(soil, 0.12), soil, ridge))
    for base_y in range(0, T, 8):
        for xx in range(T):
            wob = 1 if lf(ox + xx, oy + base_y, 97.0) > 0.72 else 0
            t.px(xx, base_y + wob, lighten(ridge, 0.08))
            if base_y + 1 + wob < T:
                t.px(xx, base_y + 1 + wob, darken(furrow, 0.18))
            if base_y + 2 + wob < T:
                t.px(xx, base_y + 2 + wob, darken(soil, 0.06))
    for _ in range(5):
        sx = t.rng.randrange(1, T - 4)
        sy = t.rng.randrange(1, T - 4)
        t.px(sx, sy, lighten(ridge, 0.10))
        t.px(sx + 1, sy, ridge)
        t.px(sx, sy + 1, furrow)
        t.px(sx + 1, sy + 1, lighten(furrow, 0.08))


# ------------------------------------------------------------------ 图集组装
def build_terrain(pal: dict) -> Image.Image:
    im = Image.new("RGBA", (COLS * T, ROWS * T), (0, 0, 0, 0))
    q = pal["key"]

    def g(cx, cy, variant, lift=0.0, seed=0):
        tile_grass(Tile(im, cx, cy, 1000 + variant * 31 + cx * 11 + cy * 7 + seed), variant, pal, lift)

    # 行 0：草地 ×3 / 泥土 / 土路 / 水面 ×2 / 河滩
    g(0, 0, 1)
    g(1, 0, 2)
    g(2, 0, 3)
    tile_dirt(Tile(im, 3, 0, 2001))
    tile_path(Tile(im, 4, 0, 3001))
    tile_water(Tile(im, 5, 0, 4001))
    tile_water(Tile(im, 6, 0, 4018))
    tile_sand(Tile(im, 7, 0, 5001))

    # 行 1：高草 / 林下 ×2 / 铺石 / 花地 / 泥土2 / 木桥 / 耕地
    g(0, 1, 5)
    tile_forest(Tile(im, 1, 1, 6001), pal)
    tile_forest(Tile(im, 2, 1, 6020), pal)
    tile_stone(Tile(im, 3, 1, 7001))
    g(4, 1, 4)
    tile_dirt(Tile(im, 5, 1, 2058))
    tile_wood(Tile(im, 6, 1, 8001))
    tile_tilled(Tile(im, 7, 1, 9001))

    # 行 2：河岸 东/北/南/西 + 深水 + 水面 ×2 + 路缘
    tile_shore(Tile(im, 0, 2, 4200), 0)
    tile_shore(Tile(im, 1, 2, 4213), 1)
    tile_shore(Tile(im, 2, 2, 4226), 2)
    tile_shore(Tile(im, 3, 2, 4239), 3)
    tile_water(Tile(im, 4, 2, 4060), darken(C_WATER, 0.12))
    tile_water(Tile(im, 5, 2, 4077))
    tile_water(Tile(im, 6, 2, 4094))
    tile_path(Tile(im, 7, 2, 3081))

    # 行 3：草地变体 6 种 + 林下，铺满 8 格
    g(0, 3, 6, 0.05)
    g(1, 3, 7)
    g(2, 3, 2, 0.02)
    tile_forest(Tile(im, 3, 3, 6050), pal)
    g(4, 3, 4, 0.02)
    g(5, 3, 3, -0.03)
    g(6, 3, 1, -0.02)
    g(7, 3, 2, -0.01)
    return im


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--preview", default="")
    args = ap.parse_args()
    OUT.mkdir(parents=True, exist_ok=True)
    sheets = []
    for pal in SEASONS:
        im = build_terrain(pal)
        im.save(OUT / f"terrain_{pal['key']}.png")
        sheets.append((pal["key"], im))
        print(f"[art] terrain_{pal['key']}.png {im.size}")
    # terrain.png 与 spring 同内容（运行时默认季）
    sheets[0][1].save(OUT / "terrain.png")
    print("[art] terrain.png (spring 别名)")
    if args.preview:
        from PIL import ImageDraw, ImageFont
        S = 4
        W, H = COLS * T * S, ROWS * T * S
        canvas = Image.new("RGB", (W * 2 + 60, H * 2 + 60), (247, 244, 236))
        for i, (key, im) in enumerate(sheets):
            big = im.resize((W, H), Image.NEAREST)
            canvas.paste(big, (20 + (i % 2) * (W + 20), 20 + (i // 2) * (H + 20)), big)
        canvas.save(args.preview)
        print(f"[art] preview -> {args.preview}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())