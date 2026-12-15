#!/usr/bin/env python3
"""正式世界美术生成器 · B2 建筑

重绘 6 栋主建筑，尺寸与占地严格不变（160×128 / 128×96），因此碰撞框、
施工框、光照与运行时贴图路径全部不用改。

依据 docs/development/p6_art_spec_v2.md：
左上受光、右下压暗、瓦片错缝、檐口投影、玻璃反光、墙脚暗带。

用法：
    python3 tools/art_generation/gen_buildings.py [--preview out.png]
"""
from __future__ import annotations

import argparse
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent.parent
OUT = ROOT / "art"


def hexc(s: str) -> tuple[int, int, int]:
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


STONE = hexc("#8b8b83")
STONE_D = hexc("#6e6e66")
STONE_L = hexc("#a5a59b")
GLASS = hexc("#8ec6d8")
GLASS_D = hexc("#5d97ad")
GLASS_L = hexc("#d3eef6")
TRIM_DEF = hexc("#8a5f3c")


class Canvas:
    def __init__(self, w: int, h: int):
        self.im = Image.new("RGBA", (w, h), (0, 0, 0, 0))
        self.px = self.im.load()
        self.w, self.h = w, h

    def set(self, x: int, y: int, c) -> None:
        if 0 <= x < self.w and 0 <= y < self.h:
            self.px[x, y] = (c[0], c[1], c[2], 255)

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


def draw_roof(cv: Canvas, ridge: int, top: int, eave: int, half: int, ridge_half: int, roof):
    """梯形双坡屋顶：瓦片错缝、左亮右暗、檐板有厚度"""
    roof_l = lighten(roof, 0.10)
    seam = darken(roof, 0.26)
    span = max(1, eave - top)
    for y in range(top, eave):
        t = (y - top) / float(span)
        hw = int(ridge_half + (half - ridge_half) * t)
        x0, x1 = ridge - hw, ridge + hw
        row = (y - top) // 5
        for x in range(x0, x1 + 1):
            off = 4 if row % 2 else 0
            col = (x + off) // 8
            c = mix(roof, roof_l, 0.5 + ((col * 5 + row * 3) % 3 - 1) * 0.18)
            if (y - top) % 5 == 0:
                c = seam
            if x > ridge:
                c = darken(c, 0.13)
            if x == x0 or x == x1:
                c = darken(c, 0.24)
            cv.set(x, y, c)
    # 脊板：水平 3 px，上亮下暗
    cv.hline(ridge - ridge_half - 1, ridge + ridge_half + 2, top, lighten(roof, 0.26))
    cv.hline(ridge - ridge_half - 1, ridge + ridge_half + 2, top + 1, lighten(roof, 0.12))
    cv.hline(ridge - ridge_half - 1, ridge + ridge_half + 2, top + 2, darken(roof, 0.14))
    # 檐板：悬挑 4 px，上亮下暗，给屋顶厚度
    for yy, dy in ((eave, -0.30), (eave + 1, -0.40), (eave + 2, -0.50)):
        cv.hline(ridge - half - 4, ridge + half + 4, yy, darken(roof, -dy))
    cv.hline(ridge - half - 4, ridge + half + 4, eave - 1, lighten(roof, 0.18))


def draw_wall(cv: Canvas, x0: int, x1: int, y0: int, y1: int, wall, trim):
    """墙体：抹灰颗粒 + 檐下投影 + 左侧受光 + 墙脚暗带"""
    wd = darken(wall, 0.05)
    for y in range(y0, y1):
        for x in range(x0, x1):
            c = wall
            if h01(x, y, 5) < 0.09:
                c = wd
            # 檐下投影（顶部 7 px 渐暗）
            if y - y0 < 7:
                c = darken(c, 0.16 * (1.0 - (y - y0) / 7.0))
            # 左受光 / 右压暗
            if x - x0 < 2:
                c = lighten(c, 0.06)
            elif x1 - x <= 2:
                c = darken(c, 0.07)
            # 墙脚
            if y1 - y <= 4:
                c = darken(c, 0.10)
            cv.set(x, y, c)
    cv.hline(x0, x1, y0, darken(wall, 0.22))
    cv.vline(x0, y0, y1, lighten(wall, 0.10))
    cv.vline(x1 - 1, y0, y1, darken(wall, 0.16))


def draw_window(cv: Canvas, x: int, y: int, w: int, h: int, trim):
    # 窗框
    cv.rect(x - 2, y - 2, x + w + 2, y + h + 2, trim)
    cv.rect(x - 2, y - 2, x + w + 2, y - 1, lighten(trim, 0.14))
    # 玻璃：上暗下亮（天光反射）
    for yy in range(y, y + h):
        t = (yy - y) / max(1.0, float(h))
        c = mix(GLASS_D, GLASS, t)
        for xx in range(x, x + w):
            cc = c
            if h01(xx, yy, 11) < 0.05:
                cc = lighten(c, 0.08)
            cv.set(xx, yy, cc)
    # 左上斜高光
    for k in range(min(w, h) // 2 + 1):
        cv.set(x + k, y + k, GLASS_L)
        if k + 1 < w:
            cv.set(x + k + 1, y + k, lighten(GLASS_L, -0.12))
    # 中梃
    mx = x + w // 2
    my = y + h // 2
    cv.vline(mx, y, y + h, trim)
    cv.hline(x, x + w, my, trim)
    # 窗台
    cv.hline(x - 3, x + w + 3, y + h + 2, lighten(trim, 0.12))
    cv.hline(x - 3, x + w + 3, y + h + 3, darken(trim, 0.22))


def draw_door(cv: Canvas, x: int, y: int, w: int, h: int, door, trim, wide: bool = False):
    cv.rect(x - 3, y - 3, x + w + 3, y + h, trim)
    cv.rect(x - 3, y - 3, x + w + 3, y - 2, lighten(trim, 0.16))
    for yy in range(y, y + h):
        for xx in range(x, x + w):
            c = door
            # 竖木条
            if (xx - x) % 5 == 0:
                c = darken(door, 0.16)
            elif (xx - x) % 5 == 1:
                c = lighten(door, 0.08)
            if yy - y < 2:
                c = lighten(c, 0.10)
            cv.set(xx, yy, c)
    if wide:
        # 谷仓门：斜撑 + 横带
        cv.hline(x, x + w, y + h // 3, darken(door, 0.30))
        cv.hline(x, x + w, y + h * 2 // 3, darken(door, 0.30))
        for k in range(w):
            cv.set(x + k, y + int(h * k / max(1, w)), darken(door, 0.24))
            cv.set(x + w - 1 - k, y + int(h * k / max(1, w)), darken(door, 0.24))
        cv.hline(x, x + w, y + h - 1, darken(door, 0.34))
    else:
        # 把手
        hx = x + w - 4
        hy = y + h // 2
        cv.rect(hx, hy, hx + 2, hy + 2, hexc("#d9b25a"))
        cv.set(hx, hy, hexc("#f0d68a"))
        cv.set(hx + 1, hy + 1, hexc("#8a6b2c"))


def draw_chimney(cv: Canvas, x: int, top: int, w: int = 8, h: int = 20, brick=hexc("#9a5f4a")):
    cv.rect(x, top, x + w, top + h, brick)
    for yy in range(top, top + h):
        for xx in range(x, x + w):
            if (yy - top) % 4 == 0:
                cv.set(xx, yy, darken(brick, 0.22))
            elif (xx + ((yy - top) // 4) * 2) % 4 == 0:
                cv.set(xx, yy, darken(brick, 0.10))
    cv.set(x, top, lighten(brick, 0.20))
    cv.hline(x, x + w, top, darken(brick, 0.40))
    cv.vline(x, top, top + h, lighten(brick, 0.14))
    cv.vline(x + w - 1, top, top + h, darken(brick, 0.24))
    cv.hline(x - 1, x + w + 1, top - 1, darken(brick, 0.32))


def draw_foundation(cv: Canvas, x0: int, x1: int, y0: int, y1: int):
    for yy in range(y0, y1):
        for xx in range(x0, x1):
            blk = (xx - x0) // 9
            c = mix(STONE, STONE_L, ((blk * 7) % 3) / 3.0 * 0.5)
            if (xx - x0) % 9 == 0:
                c = STONE_D
            if yy == y0:
                c = lighten(c, 0.12)
            if yy == y1 - 1:
                c = darken(c, 0.18)
            cv.set(xx, yy, c)


def draw_awning(cv: Canvas, x0: int, x1: int, y: int, h: int = 10):
    """条纹雨棚，带下垂弧度与投影"""
    light, dark = hexc("#e8e2d2"), hexc("#c05a52")
    for yy in range(y, y + h):
        for xx in range(x0, x1):
            stripe = ((xx - x0) // 7) % 2 == 0
            c = dark if stripe else light
            if yy == y:
                c = lighten(c, 0.16)
            if yy >= y + h - 2:
                c = darken(c, 0.18)
            cv.set(xx, yy, c)
    # 下沿锯齿
    for xx in range(x0, x1):
        if (xx - x0) % 7 == 3:
            cv.set(xx, y + h, darken(dark, 0.30))


def draw_sign(cv: Canvas, cx: int, y: int, w: int = 34, h: int = 12):
    board = hexc("#f4ecd8")
    edge = hexc("#6b4a2e")
    cv.rect(cx - w // 2, y, cx + w // 2, y + h, board)
    cv.hline(cx - w // 2, cx + w // 2, y, edge)
    cv.hline(cx - w // 2, cx + w // 2, y + h - 1, edge)
    cv.vline(cx - w // 2, y, y + h, edge)
    cv.vline(cx + w // 2 - 1, y, y + h, edge)
    # 两枚"字"的示意笔画，避免在 32px 尺度糊成一团
    for i in (0, 1):
        bx = cx - 10 + i * 14
        for k in range(3):
            cv.hline(bx, bx + 8, y + 3 + k * 3, darken(hexc("#8a3f36"), 0.1))


def draw_gear(cv: Canvas, cx: int, cy: int, r: int):
    metal = hexc("#a8a89e")
    for y in range(cy - r - 2, cy + r + 3):
        for x in range(cx - r - 2, cx + r + 3):
            d = ((x - cx) ** 2 + (y - cy) ** 2) ** 0.5
            if r - 3 < d <= r:
                cv.set(x, y, metal)
            elif d <= r - 4:
                cv.set(x, y, darken(metal, 0.20))
    for ang in range(0, 360, 45):
        import math
        ax = cx + int(math.cos(math.radians(ang)) * (r + 1))
        ay = cy + int(math.sin(math.radians(ang)) * (r + 1))
        cv.rect(ax - 1, ay - 1, ax + 2, ay + 2, metal)


def deco_flowers(cv: Canvas, x: int, y: int, w: int = 22):
    """窗下花箱：木槽 + 三簇花"""
    box = hexc("#8a5f3c")
    cv.rect(x, y, x + w, y + 7, box)
    cv.hline(x, x + w, y, lighten(box, 0.18))
    cv.hline(x, x + w, y + 6, darken(box, 0.26))
    leaf = hexc("#4f7c37")
    for i in range(3):
        fx = x + 3 + i * 7
        cv.rect(fx, y - 3, fx + 4, y + 1, leaf)
        cv.set(fx + 1, y - 4, hexc("#d8483f"))
        cv.set(fx + 2, y - 4, hexc("#e0655c"))
        cv.set(fx + 1, y - 3, hexc("#b03a33"))


def deco_crates(cv: Canvas, x: int, y: int):
    """麻袋 + 木箱"""
    sack = hexc("#c9b184")
    cv.rect(x, y, x + 14, y + 16, sack)
    cv.hline(x, x + 14, y, lighten(sack, 0.16))
    cv.hline(x, x + 14, y + 15, darken(sack, 0.22))
    cv.vline(x + 7, y, y + 16, darken(sack, 0.12))
    cv.hline(x + 2, x + 12, y + 4, darken(sack, 0.16))
    c = hexc("#b98a52")
    cv.rect(x + 16, y + 4, x + 32, y + 16, c)
    cv.hline(x + 16, x + 32, y + 4, lighten(c, 0.18))
    cv.hline(x + 16, x + 32, y + 15, darken(c, 0.24))
    cv.vline(x + 24, y + 4, y + 16, darken(c, 0.18))


def deco_bench(cv: Canvas, x: int, y: int, w: int = 30):
    """工作台：台面 + 腿 + 台钳"""
    top = hexc("#a9744d")
    cv.rect(x, y, x + w, y + 5, top)
    cv.hline(x, x + w, y, lighten(top, 0.20))
    cv.hline(x, x + w, y + 4, darken(top, 0.26))
    for lx in (x + 2, x + w - 5):
        cv.rect(lx, y + 5, lx + 3, y + 15, darken(top, 0.14))
    cv.rect(x + w - 9, y - 4, x + w - 2, y, hexc("#7d8a94"))
    cv.set(x + w - 6, y - 5, hexc("#a9b6c0"))


def deco_gear_stack(cv: Canvas, gx: int, gy: int, sx: int, sy: int):
    """墙面齿轮 + 地面柴堆"""
    draw_gear(cv, gx, gy, 6)
    log = hexc("#8a5f3c")
    for i in range(3):
        cv.rect(sx, sy + i * 5, sx + 22, sy + i * 5 + 4, log)
        cv.hline(sx, sx + 22, sy + i * 5, lighten(log, 0.16))
        cv.hline(sx, sx + 22, sy + i * 5 + 3, darken(log, 0.22))
        cv.vline(sx + 11, sy + i * 5, sy + i * 5 + 4, darken(log, 0.12))


def build(w: int, h: int, *, roof: str, wall: str, trim: str = "#8a5f3c", door: str = "#7d5233",
          chimney: bool = False, awning: bool = False, sign: bool = False,
          barn_door: bool = False, plaster: bool = True, gear: bool = False,
          decor: str = "") -> Image.Image:
    cv = Canvas(w, h)
    roof_c, wall_c, trim_c, door_c = hexc(roof), hexc(wall), hexc(trim), hexc(door)

    ridge = w // 2
    roof_top = int(h * 0.10)
    eave = int(h * 0.46)
    ridge_half = int(w * 0.16)
    half = w // 2 - 4
    wall_top = eave + 3
    base_h = max(7, int(h * 0.07))
    wall_bot = h - base_h
    wall_x0, wall_x1 = 8, w - 8

    draw_roof(cv, ridge, roof_top, eave, half, ridge_half, roof_c)
    draw_wall(cv, wall_x0, wall_x1, wall_top, wall_bot, wall_c, trim_c)
    draw_foundation(cv, wall_x0 - 3, wall_x1 + 3, wall_bot, h)

    win_w, win_h = 20, 18
    inner_h = wall_bot - wall_top
    win_y = wall_top + max(6, (inner_h - win_h) // 2 - 4)
    left_win_x = wall_x0 + 9
    right_win_x = wall_x1 - 9 - win_w

    door_w = 24 if not barn_door else min(44, int(w * 0.28))
    door_h = int(inner_h * (0.58 if not barn_door else 0.72))
    door_x = ridge - door_w // 2
    door_y = wall_bot - door_h

    draw_window(cv, left_win_x, win_y, win_w, win_h, trim_c)
    if barn_door:
        draw_window(cv, right_win_x, win_y, win_w, win_h, trim_c)
    else:
        draw_window(cv, right_win_x, win_y, win_w, win_h, trim_c)
    draw_door(cv, door_x, door_y, door_w, door_h, door_c, trim_c, wide=barn_door)

    if awning:
        draw_awning(cv, door_x - 10, door_x + door_w + 10, door_y - 12, 8)
    if sign:
        draw_sign(cv, ridge, wall_top + 4, 30, 10)
    if chimney:
        cx = ridge + int(w * 0.20)
        # 屋顶在该 x 处的下沿，烟囱必须插进坡面，不能悬空
        t = (abs(cx - ridge) - ridge_half) / max(1.0, float(half - ridge_half))
        t = max(0.0, min(1.0, t))
        edge_y = roof_top + int(t * (eave - roof_top))
        ch_h = max(14, int(h * 0.16))
        draw_chimney(cv, cx, edge_y + 6 - ch_h, 8, ch_h)

    if decor == "flowers":
        deco_flowers(cv, left_win_x - 1, win_y + win_h + 5, win_w + 2)
    elif decor == "crates":
        deco_crates(cv, wall_x0 + 2, wall_bot - 18)
    elif decor == "bench":
        deco_bench(cv, wall_x1 - 33, wall_bot - 20)
    elif decor == "gear_stack":
        deco_gear_stack(cv, w // 2 + 34, wall_top + 9, wall_x0 + 2, wall_bot - 16)

    if barn_door:
        for bx, by in ((10, wall_bot - 20), (w - 28, wall_bot - 18)):
            c = hexc("#b98a52")
            cv.rect(bx, by, bx + 18, by + 20, c)
            cv.hline(bx, bx + 18, by, lighten(c, 0.16))
            cv.hline(bx, bx + 18, by + 19, darken(c, 0.24))
            cv.vline(bx + 9, by, by + 20, darken(c, 0.18))
            cv.hline(bx, bx + 18, by + 10, darken(c, 0.18))
    return cv.im


BUILDINGS = {
    "building_house.png": dict(w=160, h=128, roof="#b8564a", wall="#f2e2bd", trim="#8a5f3c",
                               door="#7d5233", chimney=True, decor="flowers"),
    "building_shop.png": dict(w=128, h=96, roof="#4e6b8c", wall="#f6e8c8", trim="#a9744d",
                              door="#7d5233", sign=True),
    "building_warehouse.png": dict(w=160, h=128, roof="#8a5a3c", wall="#d9b98c", trim="#6f4a2c",
                                   barn_door=True, plaster=False),
    "building_storage.png": dict(w=128, h=96, roof="#7d6a52", wall="#e6d3ae", trim="#7d5a3a",
                                 door="#5f6f8a", decor="crates"),
    "building_workroom.png": dict(w=128, h=96, roof="#5d7a63", wall="#e9dcc0", trim="#7d5a3a",
                                  door="#4e6b8c", decor="bench"),
    "building_workshop.png": dict(w=160, h=128, roof="#8a5f8c", wall="#e5d3b0", trim="#6f4a2c",
                                  door="#6b5030", chimney=True, decor="gear_stack"),
}


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--preview", default="")
    args = ap.parse_args()
    out = []
    for name, cfg in BUILDINGS.items():
        im = build(**cfg)
        im.save(OUT / name)
        out.append((name, im))
        print(f"[art] {name} {im.size}")
    if args.preview:
        gap = 18
        W = sum(im.width for _, im in out) + gap * (len(out) + 1)
        H = max(im.height for _, im in out) + gap * 2
        cv = Image.new("RGB", (W, H), (247, 244, 236))
        x = gap
        for _, im in out:
            cv.paste(im, (x, gap), im)
            x += im.width + gap
        cv = cv.resize((cv.width * 2, cv.height * 2), Image.NEAREST)
        cv.save(args.preview)
        print(f"[art] preview -> {args.preview}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())