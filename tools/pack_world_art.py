#!/usr/bin/env python3
"""室外世界图集打包器（v3）

把 assets/packs/core/native 下的 16x16 像素素材合成为游戏运行时使用的
32px 网格图集，输出到 art/：

    terrain.png / terrain_spring|summer|autumn|winter.png   8 x 4
    soil.png                                                6 x 3
    crops.png                                               8 x 6
    objects.png                                             6 x 4

布局与 scripts/world/farm_world.gd 中的常量严格一致，因此换图不需要改代码。
素材包本身不入库（授权禁止再分发原始素材），只提交合成后的游戏图集。

用法：
    python tools/pack_world_art.py [--preview out.png]

依赖：Pillow
"""
from __future__ import annotations

import argparse
import math
import sys
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
CORE = ROOT / "assets" / "packs" / "core" / "native"
OUT = ROOT / "art"

T = 32          # 输出瓦片
OBJ = 64        # 物件大格
S = 2           # 16px 地表素材放大倍数

_missing: list[str] = []


# ------------------------------------------------------------------ 基础工具
def load(cat: str, name: str) -> Image.Image | None:
    p = CORE / cat / f"{name}.png"
    if not p.exists():
        _missing.append(f"{cat}/{name}.png")
        return None
    return Image.open(p).convert("RGBA")


def scaled(im: Image.Image | None, f: int) -> Image.Image | None:
    if im is None:
        return None
    return im.resize((im.width * f, im.height * f), Image.NEAREST)


def tint(im: Image.Image, mul: tuple[float, float, float], add: int = 0) -> Image.Image:
    """整体乘色 + 提亮，保留 alpha。"""
    out = im.copy()
    px = out.load()
    for y in range(out.height):
        for x in range(out.width):
            r, g, b, a = px[x, y]
            if a == 0:
                continue
            px[x, y] = (
                min(255, int(r * mul[0]) + add),
                min(255, int(g * mul[1]) + add),
                min(255, int(b * mul[2]) + add),
                a,
            )
    return out


def desaturate(im: Image.Image, amount: float) -> Image.Image:
    out = im.copy()
    px = out.load()
    for y in range(out.height):
        for x in range(out.width):
            r, g, b, a = px[x, y]
            if a == 0:
                continue
            lum = int(0.299 * r + 0.587 * g + 0.114 * b)
            px[x, y] = (
                int(r + (lum - r) * amount),
                int(g + (lum - g) * amount),
                int(b + (lum - b) * amount),
                a,
            )
    return out


def canvas(w: int, h: int) -> Image.Image:
    return Image.new("RGBA", (w, h), (0, 0, 0, 0))


def put(cell: Image.Image, im: Image.Image | None, cx: int, cy: int,
        size: int = T, anchor: str = "fill") -> None:
    """把素材放到 cell 的第 (cx,cy) 格。anchor=bottom 时按原尺寸底部居中放进 64px 大格。"""
    if im is None:
        return
    if anchor == "bottom":
        box = OBJ if size == OBJ else T
        x = cx * box + (box - im.width) // 2
        y = cy * box + (box - im.height)
        cell.alpha_composite(im, (x, y))
        return
    if im.width != size or im.height != size:
        im = im.resize((size, size), Image.NEAREST)
    cell.alpha_composite(im, (cx * T, cy * T))


def tiled(dst: Image.Image, im: Image.Image | None, cx: int, cy: int, rep: int = 1) -> None:
    """把 32px 瓦片按 rep x rep 平铺进一块格子区域（用于拼大图）。"""
    if im is None:
        return
    for j in range(rep):
        for i in range(rep):
            dst.alpha_composite(im, ((cx + i) * T, (cy + j) * T))


# ------------------------------------------------------------------ 地表
GRASS_SPRING = ("grass_1", "grass_2", "grass_3")


def grass_set(season: str) -> list[Image.Image | None]:
    base = [scaled(load("ground", n), S) for n in GRASS_SPRING]
    if season == "spring":
        return base
    if season == "summer":
        return [tint(i, (0.93, 0.97, 0.87)) if i else None for i in base]
    if season == "autumn":
        aut = scaled(load("ground", "grass_autumn"), S)
        return [tint(i, (1.22, 1.02, 0.62)) if i else None for i in base[:2]] + [aut]
    # winter：压暗饱和度 + 提亮，像覆了薄霜
    out = []
    for i in base:
        if i is None:
            out.append(None)
            continue
        w = desaturate(i, 0.65)
        w = tint(w, (0.96, 1.0, 1.04))
        w = tint(w, (1, 1, 1), add=26)
        out.append(w)
    return out


def wood_tile() -> Image.Image:
    im = canvas(T, T)
    px = im.load()
    planks = [(0, 10), (10, 21), (21, 32)]
    for idx, (y0, y1) in enumerate(planks):
        base = (176, 124, 74) if idx % 2 == 0 else (164, 113, 66)
        for y in range(y0, y1):
            for x in range(T):
                shade = -6 if (x + y) % 7 == 0 else 0
                px[x, y] = (max(0, base[0] + shade), max(0, base[1] + shade), max(0, base[2] + shade), 255)
        for x in range(T):
            px[x, y0] = (126, 86, 50, 255)
        for x in (6, 22):
            if y0 + 3 < y1:
                px[x, y0 + 3] = (96, 66, 40, 255)
    return im


def speckle(im: Image.Image, color: tuple[int, int, int], n: int, seed: int) -> None:
    import random
    rng = random.Random(seed)
    px = im.load()
    for _ in range(n):
        x = rng.randrange(im.width)
        y = rng.randrange(im.height)
        if px[x, y][3] > 0:
            px[x, y] = (*color, 255)


def flower_grass(base: Image.Image, count: int, seed: int) -> Image.Image:
    """在草皮上点几朵小花，密度远低于素材包的花地瓦片，避免整屏撒彩点。"""
    im = base.copy()
    px = im.load()
    cols = [(240, 224, 140), (238, 150, 196), (150, 200, 240)]
    for i in range(count):
        fx = int(_hash01(i, 1, seed) * (T - 6)) + 3
        fy = int(_hash01(i, 2, seed) * (T - 8)) + 4
        c = cols[i % len(cols)]
        px[fx, fy + 1] = (96, 140, 60, 255)
        px[fx - 1, fy] = (*c, 255)
        px[fx + 1, fy] = (*c, 255)
        px[fx, fy - 1] = (*c, 255)
        px[fx, fy] = (min(255, c[0] + 10), min(255, c[1] + 10), min(255, c[2] + 6), 255)
    return im


def well_sprite() -> Image.Image:
    im = canvas(32, 32)
    px = im.load()
    stone = [(146, 140, 128), (168, 161, 146), (120, 114, 104)]
    # 井台
    for y in range(21, 31):
        for x in range(4, 28):
            if (x - 16) ** 2 / 144.0 + (y - 26) ** 2 / 26.0 > 1.0:
                continue
            px[x, y] = (*stone[(x + y) % 3], 255)
    # 井口
    for y in range(18, 27):
        for x in range(8, 24):
            if (x - 16) ** 2 / 64.0 + (y - 22) ** 2 / 20.0 > 1.0:
                continue
            px[x, y] = (44, 60, 78, 255)
    for y in range(19, 25):
        for x in range(10, 22):
            if (x - 16) ** 2 / 36.0 + (y - 22) ** 2 / 14.0 > 1.0:
                continue
            px[x, y] = (86, 138, 176, 255)
    # 立柱
    for y in range(6, 22):
        for x in (5, 6, 25, 26):
            px[x, y] = (122, 86, 52, 255)
    # 小屋顶
    for i, y in enumerate(range(1, 8)):
        for x in range(2 + i, 30 - i):
            px[x, y] = (150, 66, 56, 255) if y > 2 else (176, 92, 74, 255)
    for x in range(2, 30):
        px[x, 8] = (104, 46, 40, 255)
    return im


def shore_tile(side: str) -> Image.Image:
    """河岸过渡瓦片：整块水面 + 一侧沙岸，边界带一点起伏和湿沙线。

    side 表示「陆地在哪一侧」：e/n/s/w。
    """
    water = scaled(load("water", "water_1"), S)
    sand = scaled(load("ground", "sand"), S)
    out = canvas(T, T)
    if water is None or sand is None:
        return out
    sand = tint(sand, (0.97, 0.93, 0.84))
    wp = water.load()
    sp = sand.load()
    op = out.load()
    for y in range(T):
        for x in range(T):
            if side in ("e", "w"):
                t = y / float(T - 1)
                edge = 16 + 3.2 * math.sin(t * math.pi * 2.1) + 1.5 * math.sin(t * math.pi * 5.3)
                d = (T - x) if side == "e" else x
            else:
                t = x / float(T - 1)
                edge = 16 + 3.2 * math.sin(t * math.pi * 2.1) + 1.5 * math.sin(t * math.pi * 5.3)
                d = (T - y) if side == "s" else y
            if d < edge - 1.6:
                op[x, y] = sp[x, y]
            elif d < edge + 1.2:
                # 湿沙：压暗一点，形成水线
                c = sp[x, y]
                op[x, y] = (int(c[0] * 0.82), int(c[1] * 0.80), int(c[2] * 0.78), 255)
            else:
                op[x, y] = wp[x, y]
    return out


def build_terrain(season: str) -> Image.Image:
    im = canvas(T * 8, T * 4)
    g = grass_set(season)
    dirt1 = scaled(load("ground", "dirt_1"), S)
    dirt2 = scaled(load("ground", "dirt_2"), S)
    path = scaled(load("ground", "path_gravel"), S)
    sand = scaled(load("ground", "sand"), S)
    water = [scaled(load("water", f"water_{i}"), S) for i in (1, 2, 3)]
    shore = {k: scaled(load("water", f"water_edge_{k}"), S) for k in ("e", "n", "s", "w")}
    flowers = scaled(load("ground", "grass_flowers_white"), S)
    dark = scaled(load("ground", "grass_dark"), S)
    autumn = scaled(load("ground", "grass_autumn"), S)

    forest_tint = (0.80, 0.88, 0.72) if season != "autumn" else (1.15, 0.98, 0.62)
    forest_a = tint(dark, forest_tint) if dark else None
    forest_b = tint(autumn, forest_tint) if (autumn and season == "autumn") else (
        tint(dark, tuple(c * 0.9 for c in forest_tint)) if dark else None)

    # 行 0：草地 x3 / 泥土 / 土路 / 水面 x2 / 河滩
    put(im, g[0], 0, 0)
    put(im, g[1], 1, 0)
    put(im, g[2], 2, 0)
    put(im, dirt1, 3, 0)
    put(im, path, 4, 0)
    put(im, water[0], 5, 0)
    put(im, water[1], 6, 0)
    put(im, tint(sand, (0.97, 0.92, 0.82)) if sand else None, 7, 0)

    # 行 1：高草 / 林下 x2 / 铺石 / 花地 / 泥土 2 / 木桥 / 耕地预览
    put(im, tint(g[0], (1.06, 1.04, 1.0)) if g[0] else None, 0, 1)
    put(im, forest_a, 1, 1)
    put(im, forest_b, 2, 1)
    put(im, tint(path, (0.82, 0.84, 0.86)) if path else None, 3, 1)
    put(im, flowers if flowers else g[0], 4, 1)
    put(im, dirt2, 5, 1)
    put(im, wood_tile(), 6, 1)
    put(im, scaled(load("soil", "soil_tilled_dry"), S), 7, 1)

    # 行 2：河岸 东/北/南/西 + 深水 + 水面 x2 + 路缘
    put(im, shore_tile("e"), 0, 2)
    put(im, shore_tile("n"), 1, 2)
    put(im, shore_tile("s"), 2, 2)
    put(im, shore_tile("w"), 3, 2)
    put(im, water[2], 4, 2)
    put(im, water[0], 5, 2)
    put(im, water[1], 6, 2)
    put(im, path, 7, 2)

    # 行 3：扩展草地变体
    bright = tint(g[0], (1.10, 1.08, 0.98), add=8) if g[0] else None
    soft = tint(g[2], (0.97, 1.0, 1.02)) if g[2] else None
    sparse = scaled(load("ground", "grass_flowers_blue"), S)
    put(im, bright, 0, 3)
    put(im, g[1], 1, 3)
    put(im, soft, 2, 3)
    put(im, tint(dark, (0.86, 0.92, 0.78)) if dark else None, 3, 3)
    put(im, flower_grass(g[1], 3, 41) if g[1] else None, 4, 3)
    put(im, flower_grass(g[2], 1, 77) if g[2] else None, 5, 3)
    put(im, tint(g[0], (0.94, 1.0, 0.94)) if g[0] else None, 6, 3)
    put(im, g[2], 7, 3)

    if season == "winter":
        im = desaturate(im, 0.18)
        im = tint(im, (1.02, 1.04, 1.08), add=10)
    return im


# ------------------------------------------------------------------ 土壤
def _hash01(x: int, y: int, seed: int) -> float:
    v = (x * 374761393 + y * 668265263 + seed * 2654435761) & 0xFFFFFFFF
    v = (v ^ (v >> 13)) * 1274126177 & 0xFFFFFFFF
    return ((v >> 9) % 1024) / 1024.0


def soil_tile(row: int, wet: int) -> Image.Image:
    """程序化翻耕土：低对比噪点 + 断续犁沟，不会拼成地板缝。"""
    base = {0: (150, 116, 78), 1: (126, 82, 60), 2: (128, 92, 60)}[row]
    damp = 1.0 - 0.035 * wet
    im = canvas(T, T)
    px = im.load()
    for y in range(T):
        for x in range(T):
            n = (_hash01(x, y, row * 17 + 3) - 0.5) * 9
            r = int(base[0] * damp + n)
            g = int(base[1] * damp + n)
            b = int(base[2] * damp + n * 0.8)
            px[x, y] = (max(0, min(255, r)), max(0, min(255, g)), max(0, min(255, b)), 255)
    # 断续犁沟：每条 9px 一段，留 3px 缺口，相邻行错开
    for i, fy in enumerate(range(1, T - 1, 9)):
        off = (i * 5) % 9
        for x in range(T):
            if (x + off) % 12 < 9:
                d = 0.86 - 0.05 * wet
                c = px[x, fy]
                px[x, fy] = (int(c[0] * d), int(c[1] * d), int(c[2] * d), 255)
                c2 = px[x, fy + 1]
                px[x, fy + 1] = (int(c2[0] * (d + 0.05)), int(c2[1] * (d + 0.05)), int(c2[2] * (d + 0.05)), 255)
    # 土块高光
    for k in range(46):
        x = int(_hash01(k, 1, row + 11) * T) % T
        y = int(_hash01(k, 2, row + 23) * T) % T
        c = px[x, y]
        px[x, y] = (min(255, c[0] + 16), min(255, c[1] + 13), min(255, c[2] + 9), 255)
    # 湿土压深
    if wet >= 3:
        for y in range(T):
            for x in range(T):
                c = px[x, y]
                px[x, y] = (int(c[0] * 0.94), int(c[1] * 0.94), int(c[2] * 0.96), 255)
    return im


def build_soil() -> Image.Image:
    im = canvas(T * 6, T * 3)
    for row in range(3):
        for col in range(6):
            put(im, soil_tile(row, col), col, row)
    return im


# ------------------------------------------------------------------ 作物
CROP_PACK = ["wheat", "corn", None, "carrot", "tomato", "strawberry", "pumpkin", None]


def potato_stage(stage: int) -> Image.Image:
    """16px 马铃薯：低矮叶丛 + 土面块茎。stage 0-3"""
    im = canvas(16, 16)
    px = im.load()
    leaf = (74, 132, 62)
    leaf_l = (104, 165, 78)
    dark = (52, 100, 46)
    sizes = [(4, 5), (4, 5), (5, 5), (6, 5)]
    spread, height = sizes[stage]
    cy = 13
    for i in range(-spread, spread + 1):
        x = 8 + i
        for y in range(cy - height - (1 if abs(i) < 2 else 0), cy):
            if 0 <= x < 16 and 0 <= y < 16:
                px[x, y] = leaf if (x + y) % 3 else leaf_l
    if stage >= 1:
        for dx, dy in ((-2, -2), (2, -2), (-1, -3), (1, -3)):
            x, y = 8 + dx, cy - height + dy
            if 0 <= x < 16 and 0 <= y < 16:
                px[x, y] = dark
    if stage == 3:
        for x, y in ((5, 14), (9, 14), (11, 13), (4, 12)):
            px[x, y] = (176, 132, 84)
            px[x, y - 1] = (146, 104, 62)
    return im


def lettuce_stage(stage: int) -> Image.Image:
    im = canvas(16, 16)
    px = im.load()
    outer = (128, 182, 86)
    inner = (172, 214, 120)
    edge = (92, 142, 62)
    r = [3.8, 4.6, 5.4, 6.2][stage]
    cx, cy = 8, 10
    for y in range(16):
        for x in range(16):
            d = ((x - cx) ** 2 + ((y - cy) * 1.2) ** 2) ** 0.5
            if d <= r:
                px[x, y] = inner if d < r - 1.4 else outer
            elif d <= r + 0.6:
                px[x, y] = edge
    if stage >= 2:
        px[8, 8] = inner
        px[7, 9] = edge
    return im


def _fit(im: Image.Image, box: int = 32, ratio: float = 0.82) -> Image.Image:
    """把 16px 作物压进 32px 格子并留出四周土壤，避免整片田像贴满贴纸。"""
    size = max(1, int(box * ratio))
    small = im.resize((size, size), Image.NEAREST)
    out = canvas(box, box)
    out.alpha_composite(small, ((box - size) // 2, box - size))
    return out


def build_crops() -> Image.Image:
    im = canvas(T * 8, T * 6)
    for art, name in enumerate(CROP_PACK):
        if name:
            stages = [scaled(load("crops", f"{name}_stage{i}"), S) for i in (1, 2, 3, 4)]
        else:
            gen = potato_stage if art == 2 else lettuce_stage
            stages = [scaled(gen(i), S) for i in range(4)]
        stages = [_fit(s, T, 0.82) if s else None for s in stages]
        # 6 行：0 幼苗（更小），1-4 对应素材 1-4 阶段，5 成熟
        row0 = _fit(stages[0], T, 0.78) if stages[0] else None
        rows = [row0, stages[0], stages[1], stages[2], stages[3], stages[3]]
        for row, tile in enumerate(rows):
            put(im, tile, art, row)
    return im


# ------------------------------------------------------------------ 物件
def build_objects() -> Image.Image:
    im = canvas(OBJ * 6, OBJ * 4)

    big = 3   # 树/石/道具：48px
    small = 2  # 花草：32px

    def obj(cat: str, name: str, cx: int, cy: int, scale: int, mul=None, add=0) -> None:
        img = scaled(load(cat, name), scale)
        if img is not None and (mul or add):
            img = tint(img, mul or (1, 1, 1), add)
        put(im, img, cx, cy, size=OBJ, anchor="bottom")

    # 行 0：大树 / 苹果树 / 灌木 / 大石 / 碎石 / 树桩
    obj("nature", "tree_oak", 0, 0, big)
    obj("nature", "tree_apple", 1, 0, big)
    obj("nature", "bush", 2, 0, big)
    obj("nature", "rock", 3, 0, small, mul=(1.06, 1.04, 1.0))
    obj("nature", "rock", 4, 0, small)
    obj("nature", "stump", 5, 0, small)

    # 行 1：秋树 / 橙树 / 浆果丛 / 苔石 / 开花灌木 / 原木
    obj("nature", "tree_autumn", 0, 1, big)
    obj("nature", "tree_orange", 1, 1, big)
    obj("nature", "berry_bush", 2, 1, big)
    obj("nature", "rock", 3, 1, small, mul=(0.86, 0.96, 0.82))
    obj("nature", "bush", 4, 1, big, mul=(1.12, 1.0, 1.06))
    obj("nature", "log", 5, 1, small)

    # 行 2：水井 / 稻草人 / 木桶 / 木箱 / 干草堆 / 路牌
    put(im, well_sprite(), 0, 2, size=OBJ, anchor="bottom")
    obj("props", "scarecrow", 1, 2, small)
    obj("props", "barrel", 2, 2, small)
    obj("props", "crate", 3, 2, small)
    obj("props", "haystack", 4, 2, small)
    obj("props", "signpost", 5, 2, small)

    # 行 3：地面花草装饰（DECOR_VARIANTS 用 18-21）
    obj("nature", "flower_red", 0, 3, small)
    obj("nature", "flower_blue", 1, 3, small)
    obj("nature", "flower_pink", 2, 3, small)
    obj("nature", "flower_yellow", 3, 3, small)
    obj("nature", "mushroom", 4, 3, small)
    obj("nature", "lily_pad", 5, 3, small)
    return im


# ------------------------------------------------------------------ 建筑
def _hex(c: str, a: int = 255) -> tuple[int, int, int, int]:
    c = c.lstrip("#")
    return (int(c[0:2], 16), int(c[2:4], 16), int(c[4:6], 16), a)


def _roof(im, w: int, top: int, eave: int, base: str, style: str = "shingle") -> None:
    from PIL import ImageDraw
    d = ImageDraw.Draw(im)
    h = eave - top
    col = _hex(base)
    rows = max(6, h // 2)
    for i in range(rows):
        y0 = top + i * 2
        k = i / float(rows)
        inset = int((1.0 - k) * (w * 0.16))
        shade = 0.82 + 0.24 * k
        c = (min(255, int(col[0] * shade)), min(255, int(col[1] * shade)),
             min(255, int(col[2] * shade)), 255)
        d.rectangle([inset, y0, w - 1 - inset, y0 + 1], fill=c)
        if style == "shingle" and i % 2 == 1:
            step = 10
            for x in range(inset + 4, w - inset - 4, step):
                d.point((x, y0 + 1), fill=(max(0, c[0] - 26), max(0, c[1] - 26), max(0, c[2] - 26), 255))
    # 屋脊
    d.rectangle([int(w * 0.16) - 2, top - 2, w - int(w * 0.16) + 1, top + 1],
                fill=(min(255, int(col[0] * 1.05)), min(255, int(col[1] * 1.05)),
                      min(255, int(col[2] * 1.05)), 255))
    # 檐口 + 投影
    d.rectangle([0, eave - 3, w - 1, eave], fill=(max(0, int(col[0] * 0.65)), max(0, int(col[1] * 0.65)),
                                                   max(0, int(col[2] * 0.65)), 255))
    d.rectangle([0, eave + 1, w - 1, eave + 4], fill=(40, 30, 24, 60))


def _wall(im, w: int, top: int, bottom: int, wall: str, trim: str, plaster: bool = True) -> None:
    from PIL import ImageDraw
    d = ImageDraw.Draw(im)
    wall_c = _hex(wall)
    trim_c = _hex(trim)
    d.rectangle([6, top, w - 7, bottom], fill=wall_c)
    if plaster:
        for y in range(top + 4, bottom - 2, 6):
            d.line([7, y, w - 8, y], fill=(wall_c[0] - 10, wall_c[1] - 10, wall_c[2] - 10, 255))
    else:
        for x in range(10, w - 10, 8):
            d.line([x, top + 2, x, bottom - 1], fill=(wall_c[0] - 26, wall_c[1] - 20, wall_c[2] - 16, 255))
    # 木构框架
    for x0 in (6, w - 14):
        d.rectangle([x0, top, x0 + 7, bottom], fill=trim_c)
    d.rectangle([6, top, w - 7, top + 3], fill=trim_c)
    d.rectangle([6, bottom - 3, w - 7, bottom], fill=(trim_c[0] - 18, trim_c[1] - 14, trim_c[2] - 10, 255))
    # 斜撑
    d.line([14, top + 8, 46, bottom - 8], fill=(trim_c[0] - 12, trim_c[1] - 10, trim_c[2] - 8, 180))
    d.line([w - 15, top + 8, w - 47, bottom - 8], fill=(trim_c[0] - 12, trim_c[1] - 10, trim_c[2] - 8, 180))


def _window(im, x: int, y: int, w: int = 20, h: int = 18, shutters: bool = True, trim: str = "#f6efdc") -> None:
    from PIL import ImageDraw
    d = ImageDraw.Draw(im)
    if shutters:
        d.rectangle([x - 5, y, x - 1, y + h - 1], fill=_hex("#7d5a3a"))
        d.rectangle([x + w, y, x + w + 4, y + h - 1], fill=_hex("#7d5a3a"))
    d.rectangle([x, y, x + w - 1, y + h - 1], fill=_hex(trim))
    d.rectangle([x + 2, y + 2, x + w - 3, y + h - 3], fill=_hex("#93c4dc"))
    d.rectangle([x + 3, y + 3, x + w - 4, y + 6], fill=_hex("#c9e6f2"))
    d.line([x + w // 2, y + 2, x + w // 2, y + h - 3], fill=_hex(trim))
    d.line([x + 2, y + h // 2, x + w - 3, y + h // 2], fill=_hex(trim))
    d.rectangle([x - 1, y + h, x + w, y + h + 2], fill=_hex("#8a6a48"))


def _door(im, x: int, y: int, w: int, h: int, color: str, frame: str = "#6b4a2e") -> None:
    from PIL import ImageDraw
    d = ImageDraw.Draw(im)
    d.rectangle([x - 2, y - 2, x + w + 1, y + h - 1], fill=_hex(frame))
    d.rectangle([x, y, x + w - 1, y + h - 1], fill=_hex(color))
    d.rectangle([x + 3, y + 3, x + w - 4, y + h // 2 - 2], fill=_hex("#9a6b45"))
    d.rectangle([x + 3, y + h // 2 + 2, x + w - 4, y + h - 5], fill=_hex("#9a6b45"))
    d.point((x + w - 5, y + h // 2), fill=_hex("#f0d47a"))
    d.point((x + w - 4, y + h // 2), fill=_hex("#c9a54e"))


def _shadow(im, w: int, h: int) -> None:
    from PIL import ImageDraw
    d = ImageDraw.Draw(im)
    d.rectangle([10, h - 6, w - 11, h - 2], fill=(0, 0, 0, 46))
    d.rectangle([18, h - 2, w - 19, h - 1], fill=(0, 0, 0, 30))


def _foundation(im, w: int, top: int, bottom: int) -> None:
    from PIL import ImageDraw
    d = ImageDraw.Draw(im)
    d.rectangle([6, top, w - 7, bottom], fill=_hex("#a8a094"))
    x = 8
    i = 0
    while x < w - 10:
        bw = 12 if i % 2 == 0 else 15
        d.rectangle([x, top + 1, x + bw - 2, bottom - 2], fill=_hex("#bcb3a4"))
        d.line([x + bw - 1, top + 1, x + bw - 1, bottom - 2], fill=_hex("#8a8378"))
        x += bw
        i += 1


def draw_house(w: int, h: int, *, roof: str = "#b8564a", wall: str = "#efdfba",
               trim: str = "#8a5f3c", door: str = "#8a5a36", chimney: bool = False,
               awning: bool = False, sign: str = "", barn_door: bool = False,
               plaster: bool = True) -> Image.Image:
    from PIL import ImageDraw
    im = canvas(w, h)
    d = ImageDraw.Draw(im)
    _shadow(im, w, h)
    wall_top = int(h * 0.36)
    wall_bottom = h - 8
    _foundation(im, w, wall_bottom - 4, h - 2)
    _wall(im, w, wall_top, wall_bottom - 4, wall, trim, plaster)
    _roof(im, w, max(2, int(h * 0.06)), wall_top + 2, roof)
    if chimney:
        d.rectangle([w - 40, 2, w - 24, wall_top - 4], fill=_hex("#a9705a"))
        d.rectangle([w - 42, 0, w - 22, 3], fill=_hex("#7d4f3f"))
        for y in range(6, wall_top - 6, 6):
            d.line([w - 39, y, w - 25, y], fill=_hex("#8c5a48"))
    if barn_door:
        dw, dh = int(w * 0.36), int(h * 0.34)
        x = (w - dw) // 2
        y = wall_bottom - dh - 2
        d.rectangle([x - 3, y - 3, x + dw + 2, wall_bottom - 1], fill=_hex("#5f3f27"))
        d.rectangle([x, y, x + dw - 1, wall_bottom - 2], fill=_hex("#a97245"))
        for k in range(1, 4):
            xx = x + k * dw // 4
            d.line([xx, y + 1, xx, wall_bottom - 3], fill=_hex("#8a5a34"))
        d.line([x + 2, y + 2, x + dw - 3, wall_bottom - 3], fill=_hex("#c08b5a"))
        d.line([x + dw - 3, y + 2, x + 2, wall_bottom - 3], fill=_hex("#c08b5a"))
    else:
        dw, dh = 20, int(h * 0.28)
        _door(im, (w - dw) // 2, wall_bottom - dh - 2, dw, dh, door)
        win_y = wall_top + int((wall_bottom - wall_top) * 0.28)
        _window(im, int(w * 0.18), win_y)
        _window(im, int(w * 0.66), win_y)
    if awning:
        ax0, ax1 = int(w * 0.1), int(w * 0.9)
        ay = wall_top + 6
        for i, x in enumerate(range(ax0, ax1, 10)):
            c = "#c1503f" if i % 2 == 0 else "#f3e7cc"
            d.rectangle([x, ay, min(x + 9, ax1), ay + 11], fill=_hex(c))
        d.rectangle([ax0 - 2, ay + 12, ax1, ay + 13], fill=_hex("#8a6a48"))
    if sign:
        sw, sh = 34, 12
        sx = (w - sw) // 2
        sy = wall_top - 14
        d.rectangle([sx - 2, sy - 2, sx + sw + 1, sy + sh + 1], fill=_hex("#6b4a2e"))
        d.rectangle([sx, sy, sx + sw - 1, sy + sh - 1], fill=_hex("#f5e6bf"))
        # 招牌上的小图标：三颗种子
        for i in range(3):
            cx = sx + 8 + i * 9
            d.ellipse([cx - 2, sy + 4, cx + 2, sy + 8], fill=_hex("#8a6a3a"))
    return im


def build_buildings() -> dict[str, Image.Image]:
    """建筑图尺寸必须等于占地格数 × 32，才能铺满施工/碰撞框。"""
    out: dict[str, Image.Image] = {}
    out["building_house.png"] = draw_house(160, 128, roof="#b8564a", wall="#f2e2bd",
                                           trim="#8a5f3c", door="#7d5233", chimney=True)
    out["building_shop.png"] = draw_house(128, 96, roof="#4e6b8c", wall="#f6e8c8",
                                          trim="#a9744d", door="#7d5233", awning=True,
                                          sign="种子")
    out["building_warehouse.png"] = draw_house(160, 128, roof="#8a5a3c", wall="#d9b98c",
                                               trim="#6f4a2c", barn_door=True, plaster=False)
    out["building_storage.png"] = draw_house(128, 96, roof="#7d6a52", wall="#e6d3ae",
                                             trim="#7d5a3a", door="#5f6f8a")
    out["building_workroom.png"] = draw_house(128, 96, roof="#5d7a63", wall="#e9dcc0",
                                              trim="#7d5a3a", door="#4e6b8c")
    out["building_workshop.png"] = draw_house(160, 128, roof="#8a5f8c", wall="#e5d3b0",
                                              trim="#6f4a2c", door="#6b5030", chimney=True,
                                              barn_door=False, plaster=False)
    return out


# ------------------------------------------------------------------ 物品图标
ITEM_ICON_SLOTS = {
    # item_id: (col, row) —— 32px 网格，坐标与旧清单兼容
    "crop_wheat": (0, 0),
    "crop_corn": (1, 0),
    "crop_carrot": (2, 0),
    "crop_tomato": (3, 0),
    "crop_strawberry": (4, 0),
    "crop_pumpkin": (5, 0),
    "seed_bag": (6, 0),
    "crate": (7, 0),
    "crop_potato": (3, 1),
    "crop_lettuce": (7, 1),
    "hoe": (0, 1),
    "watering_can": (1, 1),
    "sickle": (2, 1),
    "furniture_stool": (5, 1),
    "furniture_lamp": (6, 1),
    "seed_wheat": (0, 2),
    "seed_corn": (1, 2),
    "seed_carrot": (2, 2),
    "seed_potato": (3, 2),
    "seed_tomato": (4, 2),
    "seed_strawberry": (5, 2),
    "seed_pumpkin": (6, 2),
    "seed_lettuce": (7, 2),
}

ITEM_ICON_SRC = {
    "crop_wheat": ("items", "harvest_wheat"),
    "crop_corn": ("items", "harvest_corn"),
    "crop_carrot": ("items", "harvest_carrot"),
    "crop_tomato": ("items", "harvest_tomato"),
    "crop_strawberry": ("items", "harvest_strawberry"),
    "crop_pumpkin": ("items", "harvest_pumpkin"),
    "seed_wheat": ("items", "seeds_wheat"),
    "seed_corn": ("items", "seeds_corn"),
    "seed_carrot": ("items", "seeds_carrot"),
    "seed_tomato": ("items", "seeds_tomato"),
    "seed_strawberry": ("items", "seeds_strawberry"),
    "seed_pumpkin": ("items", "seeds_pumpkin"),
    "hoe": ("tools", "hoe"),
    "watering_can": ("tools", "watering_can"),
    "sickle": ("tools", "scythe"),
    "crate": ("props", "crate"),
}

# 变种作物与同族共用图形；家具图标单独画
ITEM_ICON_ALIASES = {
    "timber": "plank",
    "crop_wheat_durum": "crop_wheat",
    "seed_wheat_durum": "seed_wheat",
    "crop_tomato_cherry": "crop_tomato",
    "seed_tomato_cherry": "seed_tomato",
    "crop_lettuce_ice": "crop_lettuce",
    "seed_lettuce_ice": "seed_lettuce",
}


def potato_icon() -> Image.Image:
    im = canvas(16, 16)
    px = im.load()
    body = (150, 104, 60)
    light = (184, 136, 84)
    dark = (112, 74, 42)
    for y in range(3, 14):
        for x in range(3, 14):
            if ((x - 8.5) ** 2) / 26.0 + ((y - 8.5) ** 2) / 18.0 <= 1.0:
                px[x, y] = body
    for x, y in ((5, 6), (10, 7), (7, 11), (11, 10), (6, 9)):
        px[x, y] = dark
    for x, y in ((6, 5), (7, 5), (6, 6)):
        px[x, y] = light
    return im


def lettuce_icon() -> Image.Image:
    im = canvas(16, 16)
    px = im.load()
    outer = (110, 166, 74)
    mid = (140, 194, 96)
    inner = (176, 216, 126)
    for y in range(3, 15):
        for x in range(2, 15):
            d = ((x - 8.5) ** 2 + ((y - 10.5) * 1.15) ** 2) ** 0.5
            if d <= 5.6:
                px[x, y] = inner if d < 3.4 else (mid if d < 4.6 else outer)
    for x, y in ((8, 6), (7, 8), (9, 8), (8, 10)):
        px[x, y] = (200, 232, 156)
    return im


def seed_bag_icon() -> Image.Image:
    im = canvas(16, 16)
    px = im.load()
    bag = (196, 170, 118)
    bag_d = (156, 130, 84)
    tie = (120, 92, 56)
    for y in range(4, 15):
        w = 3 + (y - 4) // 3
        for x in range(8 - w, 8 + w):
            px[x, y] = bag if (x + y) % 5 else bag_d
    for x in range(6, 11):
        px[x, 3] = tie
    px[6, 4] = tie
    px[9, 4] = tie
    for x, y in ((5, 6), (10, 6), (7, 8), (9, 10), (6, 11)):
        px[x, y] = (224, 204, 150)
    return im


def stool_icon() -> Image.Image:
    im = canvas(16, 16)
    px = im.load()
    wood = (170, 118, 72)
    dark = (120, 80, 46)
    for y in range(5, 9):
        for x in range(3, 13):
            px[x, y] = wood if y < 7 else dark
    for x in (4, 5, 10, 11):
        for y in range(9, 15):
            px[x, y] = dark
    return im


def lamp_icon() -> Image.Image:
    im = canvas(16, 16)
    px = im.load()
    stand = (120, 96, 70)
    shade = (238, 214, 140)
    for x in range(5, 11):
        px[x, 2] = stand
    for y in range(3, 7):
        w = 4 - (y - 3) // 2
        for x in range(8 - w, 8 + w):
            px[x, y] = shade
    for y in range(7, 14):
        px[8, y] = stand
    for x in range(6, 11):
        px[x, 14] = stand
    return im


def build_item_icons() -> dict:
    import json
    path = OUT / "item_icons.png"
    if path.exists():
        sheet = Image.open(path).convert("RGBA")
    else:
        sheet = canvas(256, 160)
    man_path = OUT / "item_icons.json"
    man = {}
    if man_path.exists():
        try:
            man = json.loads(man_path.read_text(encoding="utf-8"))
        except Exception:
            man = {}
    custom = {
        "crop_potato": potato_icon,
        "crop_lettuce": lettuce_icon,
        "seed_bag": seed_bag_icon,
        "furniture_stool": stool_icon,
        "furniture_lamp": lamp_icon,
    }
    for item_id, (col, row) in ITEM_ICON_SLOTS.items():
        if item_id in ITEM_ICON_SRC:
            cat, name = ITEM_ICON_SRC[item_id]
            src = scaled(load(cat, name), 2)
        elif item_id in custom:
            src = scaled(custom[item_id](), 2)
        else:
            continue
        if src is None:
            continue
        sheet.paste((0, 0, 0, 0), (col * 32, row * 32, col * 32 + 32, row * 32 + 32))
        sheet.alpha_composite(src, (col * 32, row * 32))
        man[item_id] = [col * 32, row * 32]
    for alias, target in ITEM_ICON_ALIASES.items():
        if target in man:
            man[alias] = man[target]
    sheet.save(path)
    man_path.write_text(json.dumps(man, ensure_ascii=False, indent=1, sort_keys=True) + "\n", encoding="utf-8")
    return man


# ------------------------------------------------------------------ 入口
def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--preview", default="", help="额外输出一张预览拼图")
    args = ap.parse_args()

    if not CORE.exists():
        print(f"[pack-world] 缺少素材包：{CORE}", file=sys.stderr)
        return 2

    OUT.mkdir(parents=True, exist_ok=True)
    terrain = {s: build_terrain(s) for s in ("spring", "summer", "autumn", "winter")}
    for season, img in terrain.items():
        img.save(OUT / f"terrain_{season}.png")
    terrain["spring"].save(OUT / "terrain.png")
    build_soil().save(OUT / "soil.png")
    build_crops().save(OUT / "crops.png")
    build_objects().save(OUT / "objects.png")
    for name, img in build_buildings().items():
        img.save(OUT / name)
    build_item_icons()

    if _missing:
        print(f"[pack-world] 完成，缺失 {len(_missing)} 项：")
        for m in sorted(set(_missing)):
            print("   -", m)
    else:
        print("[pack-world] 完成：terrain x5 / soil / crops / objects")

    if args.preview:
        tiles = [terrain["spring"], terrain["summer"], terrain["autumn"], terrain["winter"],
                 build_soil(), build_crops(), build_objects(),
                 list(build_buildings().values())[0], list(build_buildings().values())[1]]
        w = max(t.width for t in tiles)
        h = sum(t.height for t in tiles) + 8 * (len(tiles) - 1)
        sheet = canvas(w, h)
        y = 0
        for t in tiles:
            sheet.alpha_composite(t, (0, y))
            y += t.height + 8
        bg = Image.new("RGBA", sheet.size, (30, 34, 40, 255))
        bg.alpha_composite(sheet)
        bg.convert("RGB").save(args.preview)
        print("[pack-world] 预览：", args.preview)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
