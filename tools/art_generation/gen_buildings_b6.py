#!/usr/bin/env python3
"""正式世界美术生成器 · B6 畜牧 / 加工 / 动力建筑

重画 B2 之后仍停留旧版的 12 张功能建筑，尺寸严格保持原样：
鸡舍 64×64、牛棚/羊圈/猪圈 96×64、屠宰场/皮骨作坊 96×96、
织机/腌渍缸/风车/水轮/自动照料台/堆肥箱 64×64。

复用 B5 的栅格与五阶配色核心（tools/art_generation/gen_facilities_b5.py），
透明底、左上受光、右下压暗，旧图全部有 git 备份可回滚。

用法：
    python3 tools/art_generation/gen_buildings_b6.py [--preview out.png]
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
    shade_v, tile_roof, draw_window, draw_door, panel_wall, stone_base, steam,
)

ROOT = Path(__file__).resolve().parent.parent.parent
OUT = ROOT / "art"

STRAW = [hexc("#7a5f25"), hexc("#a17f34"), hexc("#c9a549"), hexc("#e3c66f"), hexc("#f3df9a")]
MUD = [hexc("#3f2e21"), hexc("#57402e"), hexc("#73563c"), hexc("#917154"), hexc("#ad8e6f")]
HIDE = [hexc("#6b4c31"), hexc("#8c6642"), hexc("#ac8155"), hexc("#c69b6d"), hexc("#dcb88a")]
ROOF_PURPLE = [hexc("#3f3547"), hexc("#574a60"), hexc("#72627d"), hexc("#8f7e98"), hexc("#ad9cb6")]


def contact(cv: Canvas, x0: int, x1: int, y: int, c=None) -> None:
    c = c or hexc("#2f2c24")
    cv.hline(x0, x1, y, c)
    cv.hline(x0 + 2, x1 - 2, y + 1, lighten(c, 0.18))


def fence(cv: Canvas, x0: int, x1: int, y0: int, y1: int, posts: int = 5, pal=WOOD) -> None:
    cv.hline(x0, x1, y0, pal[3])
    cv.hline(x0, x1, y0 + 1, pal[1])
    cv.hline(x0, x1, y0 + 6, pal[3])
    cv.hline(x0, x1, y0 + 7, pal[1])
    step = max(1, (x1 - x0) // max(1, posts - 1))
    for i in range(posts):
        px = min(x1 - 3, x0 + i * step)
        cv.rect(px, y0 - 5, px + 3, y1, pal[1])
        cv.vline(px, y0 - 5, y1, pal[3])
        cv.vline(px + 2, y0 - 5, y1, pal[0])
        cv.hline(px - 1, px + 4, y0 - 6, pal[4])


def barrel(cv: Canvas, x: int, y: int, w: int, h: int, pal=WOOD, liquid=None) -> None:
    shade_v(cv, x, y, x + w, y + h, pal)
    cv.ellipse(x + w // 2, y, max(2, w // 2), max(1, w // 4), pal[3])
    cv.ellipse(x + w // 2, y, max(1, w // 2 - 2), max(1, w // 4 - 1), pal[1])
    for yy in (y + h // 4, y + 3 * h // 4):
        cv.hline(x, x + w, yy, IRON[0])
        cv.hline(x, x + w, yy + 1, IRON[3])
    if liquid is not None:
        cv.ellipse(x + w // 2, y + 1, max(1, w // 2 - 2), max(1, w // 4 - 1), liquid)


def sack(cv: Canvas, x: int, y: int, w: int = 10, h: int = 13) -> None:
    cv.rect(x, y + 2, x + w, y + h, CREAM[2])
    cv.rect(x + 1, y + 3, x + w - 1, y + h - 1, CREAM[3])
    cv.hline(x, x + w, y + h - 1, CREAM[0])
    cv.vline(x + w - 1, y + 2, y + h, CREAM[1])
    cv.rect(x + w // 2 - 2, y, x + w // 2 + 2, y + 3, CREAM[1])
    cv.hline(x + w // 2 - 2, x + w // 2 + 3, y + 1, WOOD[1])
    cv.set(x + w // 2, y + h // 2, GOLD[2])


def hay_bale(cv: Canvas, x: int, y: int, w: int = 18, h: int = 14) -> None:
    for yy in range(y, y + h):
        for xx in range(x, x + w):
            c = STRAW[2] if (xx + yy) % 3 else STRAW[1]
            if yy - y < 2:
                c = STRAW[4]
            elif yy - y > h - 3:
                c = STRAW[0]
            if h01(xx, yy, 41) < 0.10:
                c = STRAW[3]
            if xx == x or xx == x + w - 1:
                c = STRAW[0]
            cv.set(xx, yy, c)
    for bx in (x + w // 3, x + 2 * w // 3):
        cv.vline(bx, y, y + h, WOOD[1])
        cv.vline(bx + 1, y, y + h, WOOD[3])
    cv.hline(x + 1, x + w - 1, y + h // 2, WOOD[1])


def sign_board(cv: Canvas, x: int, y: int, w: int, h: int) -> None:
    cv.rect(x, y, x + w, y + h, CREAM[4])
    cv.outline_rect(x, y, x + w, y + h, WOOD[0])
    cv.hline(x + 1, x + w - 1, y + 1, CREAM[4])
    cv.hline(x + 1, x + w - 1, y + h - 2, WOOD[2])
    for px in (x + 2, x + w - 3):
        cv.set(px, y + 2, IRON[1])


def sheep_icon(cv: Canvas, cx: int, cy: int) -> None:
    for dx, dy in ((-3, -1), (-1, -2), (1, -2), (3, -1), (-2, 1), (0, 1), (2, 1), (0, -3)):
        cv.disc(cx + dx, cy + dy, 1, CREAM[4])
    cv.rect(cx + 3, cy - 1, cx + 6, cy + 2, WOOD[0])
    cv.set(cx + 4, cy, WOOD[2])
    cv.vline(cx - 2, cy + 2, cy + 4, WOOD[1])
    cv.vline(cx + 2, cy + 2, cy + 4, WOOD[1])


def pig_icon(cv: Canvas, cx: int, cy: int) -> None:
    cv.ellipse(cx, cy, 4, 3, RED[3])
    cv.hline(cx - 3, cx + 2, cy - 2, RED[4])
    cv.rect(cx + 3, cy - 1, cx + 6, cy + 2, RED[2])
    cv.set(cx + 5, cy, RED[0])
    cv.set(cx + 5, cy + 1, RED[0])
    cv.set(cx - 2, cy - 4, RED[2])
    cv.set(cx + 1, cy - 4, RED[2])
    cv.vline(cx - 2, cy + 3, cy + 4, RED[1])
    cv.vline(cx + 1, cy + 3, cy + 4, RED[1])


# ---------------------------------------------------------------- 64×64

def gen_chicken_coop() -> Image.Image:
    cv = Canvas(64, 64)
    tile_roof(cv, 7, 5, 57, 24, ROOF_RED, ridge_w=6)
    cv.hline(18, 46, 5, ROOF_RED[4])
    cv.hline(18, 46, 6, ROOF_RED[1])
    # 屋脊小公鸡风向标
    cv.vline(32, 0, 5, IRON[1])
    cv.rect(30, 1, 35, 4, GOLD[2])
    cv.set(35, 0, GOLD[4])
    cv.set(29, 0, RED[2])
    cv.set(29, 1, RED[3])
    # 墙体
    panel_wall(cv, 11, 24, 53, 51, CREAM, timber=WOOD, beam_xs=[11, 50])
    stone_base(cv, 9, 51, 55, 57)
    # 鸡舍开放门洞
    cv.rect(25, 36, 40, 52, hexc("#241d16"))
    cv.outline_rect(24, 35, 41, 53, WOOD[0])
    cv.vline(24, 35, 53, WOOD[3])
    cv.hline(24, 41, 35, WOOD[3])
    # 内部栖木与母鸡剪影
    cv.hline(27, 38, 43, WOOD[2])
    cv.hline(27, 38, 44, WOOD[0])
    cv.disc(32, 46, 2, CREAM[3])
    cv.rect(30, 47, 35, 50, hexc("#b07a4a"))
    cv.set(35, 45, RED[2])
    cv.set(36, 46, GOLD[3])
    cv.vline(31, 50, 52, GOLD[1])
    cv.vline(34, 50, 52, GOLD[1])
    # 坡道
    for i in range(8):
        y = 52 + i
        cv.hline(25 - i // 2, 41 + i // 2, y, WOOD[3] if i % 2 else WOOD[2])
        cv.hline(25 - i // 2, 41 + i // 2, y + 1, WOOD[0])
        for xx in range(26, 40, 4):
            cv.set(xx + (i % 3), y, WOOD[4])
    # 网格窗
    draw_window(cv, 15, 31, 7, 8, WOOD[1])
    for yy in range(32, 39, 3):
        cv.hline(15, 22, yy, WOOD[1])
    for xx in range(17, 22, 3):
        cv.vline(xx, 31, 39, WOOD[1])
    # 右侧产蛋箱
    cv.rect(43, 38, 57, 51, WOOD[1])
    cv.hline(43, 57, 38, WOOD[3])
    cv.vline(43, 38, 51, WOOD[3])
    cv.vline(56, 38, 51, WOOD[0])
    cv.rect(45, 41, 55, 50, hexc("#2f271d"))
    cv.hline(45, 55, 47, STRAW[3])
    cv.hline(45, 55, 48, STRAW[1])
    for ex, ey in ((47, 46), (51, 45), (53, 47)):
        cv.ellipse(ex, ey, 2, 1, CREAM[4])
        cv.set(ex - 1, ey, CREAM[3])
    # 门口食盆与散谷
    cv.rect(8, 55, 17, 58, WOOD[2])
    cv.hline(8, 17, 55, WOOD[4])
    cv.hline(9, 16, 58, GOLD[3])
    for xx, yy in ((18, 59), (21, 60), (15, 60), (44, 58), (47, 60)):
        cv.set(xx, yy, GOLD[4])
    return cv.im


def gen_loom() -> Image.Image:
    cv = Canvas(64, 64)
    # 单坡棚顶
    for row_i in range(16):
        y = 5 + row_i
        x0 = 7 + row_i // 3
        x1 = 58 - row_i // 5
        for x in range(x0, x1):
            c = ROOF_BROWN[2]
            if (x + row_i * 2) % 7 == 0:
                c = ROOF_BROWN[1]
            elif (x + row_i * 2) % 7 == 3:
                c = ROOF_BROWN[3]
            if x > (x0 + x1) // 2:
                c = darken(c, 0.10)
            if row_i % 4 == 3:
                c = ROOF_BROWN[1]
            if x == x0 or x == x1 - 1:
                c = ROOF_BROWN[0]
            cv.set(x, y, c)
    cv.hline(7, 59, 5, ROOF_BROWN[4])
    cv.hline(7, 59, 20, ROOF_BROWN[0])
    cv.hline(8, 58, 21, ROOF_BROWN[2])
    # 立柱与矮墙
    for px in (10, 50):
        shade_v(cv, px, 21, px + 5, 59, WOOD)
    panel_wall(cv, 15, 28, 50, 53, CREAM, timber=WOOD, beam_xs=[15, 48])
    stone_base(cv, 9, 53, 56, 59)
    # 织机主体
    cv.rect(18, 30, 47, 35, WOOD[1])
    cv.hline(18, 47, 30, WOOD[4])
    cv.hline(18, 47, 34, WOOD[0])
    cv.rect(18, 29, 21, 53, WOOD[1])
    cv.vline(18, 29, 53, WOOD[3])
    cv.rect(44, 29, 47, 53, WOOD[1])
    cv.vline(46, 29, 53, WOOD[0])
    cv.vline(45, 29, 53, WOOD[3])
    # 经线
    for xx in range(23, 44, 2):
        cv.vline(xx, 35, 47, CREAM[4] if xx % 4 == 1 else CREAM[2])
    # 布卷（蓝白条纹）
    for yy in range(43, 48):
        for xx in range(22, 44):
            c = WATER[3] if (xx // 4) % 2 == 0 else CREAM[4]
            if yy == 43:
                c = lighten(c, 0.2)
            if yy == 47:
                c = darken(c, 0.2)
            cv.set(xx, yy, c)
    cv.hline(22, 44, 43, WOOD[0])
    # 布轴
    cv.rect(20, 49, 46, 53, WOOD[1])
    cv.hline(20, 46, 49, WOOD[3])
    cv.hline(20, 46, 52, WOOD[0])
    cv.disc(22, 51, 2, WOOD[3])
    cv.disc(44, 51, 2, WOOD[3])
    # 木梭
    cv.rect(29, 40, 37, 43, WOOD[3])
    cv.hline(31, 35, 41, CREAM[4])
    cv.set(29, 41, WOOD[1])
    cv.set(37, 41, WOOD[1])
    # 右侧羊毛篮
    cv.rect(48, 46, 59, 57, WOOD[2])
    cv.hline(48, 59, 46, WOOD[4])
    cv.hline(48, 59, 56, WOOD[0])
    for xx in range(50, 58, 3):
        cv.vline(xx, 47, 56, WOOD[1])
    for wx, wy in ((51, 44), (54, 43), (57, 45), (53, 46), (56, 47)):
        cv.disc(wx, wy, 2, CREAM[4])
        cv.set(wx - 1, wy - 1, (255, 250, 238))
        cv.set(wx + 1, wy + 1, CREAM[1])
    # 左墙小挂毯
    cv.rect(22, 17, 34, 26, CREAM[4])
    cv.outline_rect(22, 17, 34, 26, WOOD[0])
    for yy in range(19, 25, 2):
        cv.hline(24, 32, yy, RED[2] if yy % 4 == 1 else WATER[2])
    cv.vline(24, 27, 30, WOOD[1])
    cv.set(26, 28, RED[3])
    cv.set(30, 28, GOLD[3])
    return cv.im


def gen_pickling_crocks() -> Image.Image:
    cv = Canvas(64, 64)
    # 木架台
    cv.rect(8, 44, 56, 49, WOOD[2])
    cv.hline(8, 56, 44, WOOD[4])
    cv.hline(8, 56, 48, WOOD[0])
    for px in (11, 49):
        shade_v(cv, px, 49, px + 5, 60, WOOD)
    stone_base(cv, 8, 59, 56, 63)
    cv.hline(10, 54, 47, hexc("#2f2a22"))

    def crock(x0: int, y0: int, x1: int, y1: int, top_y: int, lid=True, band=RED) -> None:
        # 陶缸五阶，左亮右暗
        for y in range(y0, y1):
            for x in range(x0, x1):
                t = (x - x0) / float(max(1, x1 - x0 - 1))
                if t < 0.15:
                    c = CREAM[4]
                elif t < 0.42:
                    c = CREAM[3]
                elif t < 0.72:
                    c = CREAM[2]
                elif t < 0.90:
                    c = CREAM[1]
                else:
                    c = CREAM[0]
                if y < y0 + 2:
                    c = CREAM[4]
                if y > y1 - 3:
                    c = darken(c, 0.12)
                cv.set(x, y, c)
        # 轮廓
        cv.vline(x0, y0, y1, WOOD[0])
        cv.vline(x1 - 1, y0, y1, WOOD[0])
        cv.hline(x0, x1, y1 - 1, WOOD[0])
        # 缸肩与口沿
        cv.ellipse((x0 + x1) // 2, y0, (x1 - x0) // 2, 3, CREAM[3])
        cv.ellipse((x0 + x1) // 2, y0, max(2, (x1 - x0) // 2 - 2), 2, CREAM[1])
        cv.hline(x0, x1, y0 + 2, WOOD[2])
        # 腰箍装饰
        cv.hline(x0 + 1, x1 - 1, y0 + (y1 - y0) // 2, band[2])
        cv.hline(x0 + 1, x1 - 1, y0 + (y1 - y0) // 2 + 1, band[1])
        if lid:
            cv.rect(x0 + 2, top_y, x1 - 2, y0 + 1, WOOD[2])
            cv.hline(x0 + 2, x1 - 2, top_y, WOOD[4])
            cv.hline(x0 + 2, x1 - 2, y0, WOOD[0])
            cv.rect(x0 + (x1 - x0) // 2 - 2, top_y - 3, x0 + (x1 - x0) // 2 + 2, top_y, WOOD[3])
            cv.hline(x0 + (x1 - x0) // 2 - 2, x0 + (x1 - x0) // 2 + 3, top_y - 3, WOOD[4])
        else:
            cv.ellipse((x0 + x1) // 2, y0, max(2, (x1 - x0) // 2 - 2), 2, hexc("#8fa36b"))
            cv.set(x0 + 4, y0, hexc("#c4d6a0"))

    crock(12, 22, 34, 45, 17, lid=True, band=RED)
    crock(35, 27, 53, 45, 23, lid=True, band=GREEN)
    # 小陶罐
    crock(43, 34, 56, 45, 31, lid=False, band=WOOD)
    # 顶部红辣椒串与蒜辫
    cv.vline(21, 8, 17, WOOD[1])
    for i, yy in enumerate((10, 13, 16)):
        cv.rect(17 + (i % 2) * 3, yy, 23 + (i % 2) * 3, yy + 3, RED[2])
        cv.set(18 + (i % 2) * 3, yy, RED[4])
        cv.set(22 + (i % 2) * 3, yy + 2, RED[0])
        cv.set(20 + (i % 2) * 3, yy - 1, GREEN[2])
    # 台前卷心菜 + 大蒜
    cv.disc(14, 55, 5, GREEN[2])
    cv.disc(13, 54, 3, GREEN[3])
    cv.disc(12, 53, 1, GREEN[4])
    cv.hline(11, 16, 58, GREEN[0])
    cv.set(16, 55, GREEN[4])
    for gx, gy in ((25, 54), (30, 56)):
        cv.disc(gx, gy, 3, CREAM[4])
        cv.vline(gx, gy - 3, gy + 3, CREAM[1])
        cv.vline(gx + 1, gy - 3, gy + 3, CREAM[2])
        cv.set(gx, gy - 4, WOOD[2])
    # 墙上小木牌：腌渍缸图案
    cv.rect(34, 8, 52, 18, WOOD[2])
    cv.outline_rect(34, 8, 52, 18, WOOD[0])
    cv.hline(34, 52, 8, WOOD[4])
    cv.rect(39, 11, 46, 16, CREAM[3])
    cv.hline(38, 47, 11, RED[2])
    cv.vline(40, 11, 16, RED[1])
    cv.vline(45, 11, 16, CREAM[0])
    cv.vline(36, 18, 27, WOOD[1])
    cv.vline(37, 18, 27, WOOD[3])
    return cv.im


def gen_windmill() -> Image.Image:
    cv = Canvas(64, 64)
    # 石砌塔身（上窄下宽）
    for y in range(27, 59):
        t = (y - 27) / 31.0
        half = int(10 + 8 * t)
        cx = 32
        x0, x1 = cx - half, cx + half
        for x in range(x0, x1):
            tt = (x - x0) / float(max(1, x1 - x0 - 1))
            if tt < 0.16:
                c = STONE[4]
            elif tt < 0.40:
                c = STONE[3]
            elif tt < 0.72:
                c = STONE[2]
            elif tt < 0.90:
                c = STONE[1]
            else:
                c = STONE[0]
            blk = (x - x0) // 7
            if (y - 27) % 5 == 0:
                c = darken(c, 0.18)
            elif (x + blk) % 7 == 0:
                c = darken(c, 0.12)
            cv.set(x, y, c)
        cv.set(x0, y, STONE[0])
        cv.set(x1 - 1, y, STONE[0])
    cv.hline(22, 42, 27, STONE[0])
    # 石基
    stone_base(cv, 14, 57, 51, 62)
    # 顶帽 / 屋顶
    for i in range(11):
        y = 17 + i
        half = int(5 + i * 1.0)
        x0, x1 = 32 - half, 32 + half
        for x in range(x0, x1):
            c = ROOF_BROWN[2]
            if x > 32:
                c = ROOF_BROWN[1]
            if i % 3 == 0:
                c = ROOF_BROWN[1]
            cv.set(x, y, c)
        cv.set(x0, y, ROOF_BROWN[0])
        cv.set(x1 - 1, y, ROOF_BROWN[0])
    cv.hline(27, 38, 17, ROOF_BROWN[4])
    cv.vline(32, 13, 18, IRON[1])
    cv.disc(32, 13, 2, BRASS[3])
    cv.set(32, 13, BRASS[4])
    # 门与窗
    cv.rect(27, 47, 37, 58, WOOD[1])
    cv.hline(27, 37, 47, WOOD[0])
    cv.vline(27, 47, 58, WOOD[3])
    cv.vline(36, 47, 58, WOOD[0])
    cv.vline(32, 49, 58, WOOD[0])
    cv.set(34, 53, BRASS[3])
    cv.rect(29, 33, 35, 39, WATER[2])
    cv.outline_rect(28, 32, 36, 40, WOOD[1])
    cv.hline(29, 35, 33, WATER[4])
    cv.vline(32, 33, 39, WOOD[1])
    # 四叶帆（对角布置，木质骨架 + 米色帆布）
    cx, cy = 32, 27
    for ang_deg in (45, 135, 225, 315):
        a = math.radians(ang_deg)
        dx, dy = math.cos(a), math.sin(a)
        # 主梁
        for t in range(3, 27):
            x = int(round(cx + dx * t))
            y = int(round(cy + dy * t))
            cv.set(x, y, WOOD[1])
            if t % 4 == 0:
                cv.set(x + 1, y, WOOD[3])
        # 帆布（在梁的一侧）
        px, py = -dy, dx
        for t in range(7, 27):
            w = int(2 + (t - 7) * 0.42)
            for s in range(1, w):
                x = int(round(cx + dx * t + px * s))
                y = int(round(cy + dy * t + py * s))
                c = CREAM[4] if (t + s) % 5 else CREAM[3]
                if t > 23:
                    c = CREAM[1]
                cv.set(x, y, c)
        # 帆骨
        for t in (10, 16, 22):
            for s in range(1, int(2 + (t - 7) * 0.42)):
                x = int(round(cx + dx * t + px * s))
                y = int(round(cy + dy * t + py * s))
                cv.set(x, y, WOOD[1])
    cv.disc(cx, cy, 4, WOOD[1])
    cv.disc(cx, cy, 3, WOOD[3])
    cv.disc(cx, cy, 1, BRASS[3])
    cv.set(cx - 1, cy - 1, BRASS[4])
    return cv.im


def gen_water_wheel() -> Image.Image:
    cv = Canvas(64, 64)
    # 水槽与石岸
    cv.rect(4, 50, 60, 57, WATER[2])
    cv.rect(4, 50, 60, 52, WATER[4])
    cv.rect(4, 55, 60, 58, WATER[1])
    for yy in range(50, 58):
        for xx in range(4, 60):
            if yy == 50:
                cv.set(xx, yy, STONE[3])
            elif yy == 57:
                cv.set(xx, yy, STONE[0])
    for xx in (8, 20, 36, 48):
        cv.hline(xx, xx + 6, 52, WATER[4])
        cv.hline(xx + 2, xx + 8, 54, WATER[3])
    # 木支架
    cv.line(12, 45, 4, 58, WOOD[1], 3)
    cv.line(12, 45, 4, 58, WOOD[3], 1)
    cv.line(46, 45, 58, 58, WOOD[1], 3)
    cv.line(46, 45, 58, 58, WOOD[2], 1)
    cv.rect(9, 28, 15, 54, WOOD[1])
    cv.vline(9, 28, 54, WOOD[3])
    cv.vline(14, 28, 54, WOOD[0])
    cv.rect(43, 28, 49, 54, WOOD[1])
    cv.vline(43, 28, 54, WOOD[3])
    cv.vline(48, 28, 54, WOOD[0])
    cv.hline(9, 49, 29, WOOD[3])
    # 水轮主体（中心 29,35，半径 18）
    cx, cy, r = 29, 35, 18
    for ang in range(0, 360, 15):
        a = math.radians(ang)
        x = int(round(cx + math.cos(a) * r))
        y = int(round(cy + math.sin(a) * r))
        cv.set(x, y, WOOD[0])
        cv.set(int(round(cx + math.cos(a) * (r - 1))), int(round(cy + math.sin(a) * (r - 1))), WOOD[2])
        cv.set(int(round(cx + math.cos(a) * (r - 2))), int(round(cy + math.sin(a) * (r - 2))), WOOD[1])
    for ang in range(0, 360, 45):
        a = math.radians(ang)
        cv.line(cx, cy, int(round(cx + math.cos(a) * (r - 2))), int(round(cy + math.sin(a) * (r - 2))), WOOD[1], 2)
    # 辐条高光与轮辋内圈
    for ang in range(0, 360, 90):
        a = math.radians(ang + 22)
        cv.line(cx, cy, int(round(cx + math.cos(a) * (r - 3))), int(round(cy + math.sin(a) * (r - 3))), WOOD[3], 1)
    # 轮叶（8 片，外伸）
    for ang in range(0, 360, 45):
        a = math.radians(ang)
        ca, sa = math.cos(a), math.sin(a)
        for s in range(-3, 4):
            x = int(round(cx + ca * (r + 2) - sa * s))
            y = int(round(cy + sa * (r + 2) + ca * s))
            cv.set(x, y, WOOD[2])
            cv.set(x, y + 1, WOOD[0])
        for s in range(-2, 3):
            x = int(round(cx + ca * (r + 4) - sa * s))
            y = int(round(cy + sa * (r + 4) + ca * s))
            cv.set(x, y, WOOD[3] if s < 2 else WOOD[1])
    # 水花与轮心
    for wx, wy in ((48, 46), (51, 49), (54, 46), (44, 50), (52, 44)):
        cv.set(wx, wy, WATER[4])
        cv.set(wx + 1, wy + 1, WATER[3])
    cv.disc(cx, cy, 5, WOOD[1])
    cv.disc(cx, cy, 4, WOOD[2])
    cv.disc(cx, cy, 2, IRON[2])
    cv.disc(cx, cy, 1, IRON[4])
    # 苔藓点缀
    for mx, my in ((11, 49), (13, 52), (47, 51), (46, 45)):
        cv.set(mx, my, GREEN[2])
        cv.set(mx + 1, my, GREEN[3])
    return cv.im


def gen_auto_care_station() -> Image.Image:
    cv = Canvas(64, 64)
    # 棚顶
    tile_roof(cv, 5, 5, 59, 21, ROOF_BROWN, ridge_w=8)
    cv.hline(19, 45, 5, ROOF_BROWN[4])
    cv.hline(19, 45, 6, ROOF_BROWN[1])
    # 立柱
    for px in (8, 51):
        shade_v(cv, px, 21, px + 5, 59, WOOD)
    # 后挡板（半高）
    panel_wall(cv, 13, 23, 51, 38, CREAM, timber=WOOD)
    cv.hline(13, 51, 38, WOOD[0])
    # 中央自动装置立柱与齿轮牌
    shade_v(cv, 29, 21, 35, 36, IRON)
    cv.disc(32, 27, 5, BRASS[1])
    cv.disc(32, 27, 4, BRASS[3])
    for ang in range(0, 360, 60):
        a = math.radians(ang)
        cv.set(32 + int(round(math.cos(a) * 5)), 27 + int(round(math.sin(a) * 5)), BRASS[1])
    cv.disc(32, 27, 1, BRASS[0])
    # 料槽（左）
    cv.rect(12, 40, 32, 51, WOOD[1])
    cv.hline(12, 32, 40, WOOD[4])
    cv.hline(12, 32, 50, WOOD[0])
    cv.vline(12, 40, 51, WOOD[3])
    cv.vline(31, 40, 51, WOOD[0])
    cv.rect(14, 42, 30, 46, GOLD[2])
    for xx in range(15, 30, 2):
        cv.set(xx, 43, GOLD[4])
        cv.set(xx + 1, 45, GOLD[3])
    cv.hline(14, 30, 46, GOLD[1])
    cv.vline(22, 40, 51, WOOD[0])
    # 水槽（右）
    cv.rect(34, 41, 53, 51, WOOD[1])
    cv.hline(34, 53, 41, WOOD[4])
    cv.hline(34, 53, 50, WOOD[0])
    cv.rect(36, 42, 51, 47, WATER[2])
    cv.hline(36, 51, 42, WATER[4])
    cv.hline(37, 49, 44, WATER[3])
    cv.hline(39, 47, 45, WATER[4])
    cv.vline(43, 41, 51, WOOD[0])
    # 右侧小水箱与水管
    shade_v(cv, 46, 27, 57, 40, WATER)
    cv.ellipse(51, 27, 6, 2, WATER[3])
    cv.ellipse(51, 27, 5, 1, WATER[1])
    cv.vline(51, 31, 38, WATER[4])
    cv.hline(46, 57, 34, IRON[1])
    cv.vline(50, 40, 42, IRON[2])
    cv.set(50, 43, WATER[4])
    # 石基/地面与草料筐
    stone_base(cv, 7, 52, 57, 58)
    hay_bale(cv, 7, 49, 10, 9)
    # 棚檐下小灯
    cv.vline(32, 21, 23, IRON[1])
    cv.rect(30, 23, 35, 27, GOLD[3])
    cv.set(32, 25, GOLD[4])
    return cv.im


def gen_compost_bin() -> Image.Image:
    cv = Canvas(64, 64)
    # 三格木箱框体
    cv.rect(8, 26, 56, 58, WOOD[2])
    cv.hline(8, 56, 26, WOOD[4])
    cv.hline(8, 56, 57, WOOD[0])
    # 内部暗色
    cv.rect(11, 25, 53, 55, hexc("#2c241b"))
    # 三格腐熟堆
    for i, (sx, ex, top) in enumerate(((12, 25, 33), (26, 39, 30), (40, 53, 35))):
        for yy in range(top, 54):
            for xx in range(sx, ex):
                n = h01(xx // 2, yy // 2, 50 + i)
                c = MUD[1] if n < 0.4 else MUD[2]
                if n > 0.78:
                    c = MUD[3]
                if yy - top < 2:
                    c = MUD[3] if n > 0.5 else MUD[2]
                if h01(xx, yy, 61 + i) < 0.06:
                    c = STRAW[2]
                cv.set(xx, yy, c)
        cv.hline(sx, ex, top, MUD[4] if i == 2 else MUD[3])
    # 前侧木板条（留缝）
    for yy in (33, 40, 47, 54):
        cv.rect(8, yy, 56, yy + 4, WOOD[2])
        cv.hline(8, 56, yy, WOOD[4])
        cv.hline(8, 56, yy + 3, WOOD[0])
        for xx in range(9, 55):
            if h01(xx // 3, yy, 71) < 0.18:
                cv.set(xx, yy + 1, WOOD[1])
    # 竖向隔板与立柱
    for px in (8, 24, 40, 53):
        cv.rect(px, 24, px + 4, 59, WOOD[1])
        cv.vline(px, 24, 59, WOOD[3])
        cv.vline(px + 3, 24, 59, WOOD[0])
    # 顶盖（掀开一半）
    cv.rect(9, 21, 37, 25, WOOD[2])
    cv.hline(9, 37, 21, WOOD[4])
    cv.hline(9, 37, 24, WOOD[0])
    cv.vline(37, 21, 25, WOOD[0])
    cv.line(37, 22, 41, 15, WOOD[2], 2)
    cv.line(37, 21, 41, 14, WOOD[4], 1)
    # 新叶嫩芽（左格）
    for i, (gx, gy) in enumerate(((16, 30), (21, 32), (18, 27))):
        cv.vline(gx, gy, gy + 4, GREEN[2])
        cv.set(gx - 1, gy, GREEN[3])
        cv.set(gx + 1, gy, GREEN[4])
        cv.set(gx - 2, gy + 1, GREEN[2])
        cv.set(gx + 2, gy + 1, GREEN[2])
    # 发酵热气
    steam(cv, 27, 28, 4, (226, 232, 220))
    steam(cv, 44, 31, 5, (226, 232, 220))
    steam(cv, 47, 27, 3, (226, 232, 220))
    # 铁锹插在右格
    cv.line(48, 44, 58, 22, WOOD[1], 2)
    cv.line(48, 43, 58, 21, WOOD[3], 1)
    cv.rect(44, 44, 51, 50, IRON[2])
    cv.hline(44, 51, 44, IRON[4])
    cv.vline(50, 44, 50, IRON[0])
    # 散落落叶与土
    for lx, ly in ((5, 57), (59, 55), (4, 52), (60, 50)):
        cv.set(lx, ly, GREEN[2])
        cv.set(lx + 1, ly, STRAW[2])
    contact(cv, 8, 56, 59)
    return cv.im


# ---------------------------------------------------------------- 96×64

def gen_cow_barn() -> Image.Image:
    cv = Canvas(96, 64)
    # 右侧青贮塔
    shade_v(cv, 72, 15, 90, 59, STONE)
    cv.ellipse(81, 15, 9, 4, STONE[3])
    cv.ellipse(81, 13, 8, 4, ROOF_BROWN[2])
    cv.ellipse(80, 12, 5, 2, ROOF_BROWN[3])
    for yy in (25, 37, 49):
        cv.hline(72, 90, yy, IRON[0])
        cv.hline(72, 90, yy + 1, IRON[3])
        for xx in (75, 80, 85):
            cv.set(xx, yy + 1, IRON[4])
    for yy in range(17, 57, 5):
        cv.hline(83, 88, yy, STONE[0])
    cv.vline(79, 18, 58, WOOD[1])
    cv.vline(78, 18, 58, WOOD[3])
    for yy in range(20, 58, 6):
        cv.hline(78, 80, yy, WOOD[3])
    # 主屋顶（大坡顶）
    tile_roof(cv, 4, 5, 76, 28, ROOF_RED, ridge_w=10)
    cv.hline(18, 62, 5, ROOF_RED[4])
    cv.hline(18, 62, 6, ROOF_RED[1])
    cv.hline(18, 62, 7, ROOF_RED[0])
    # 屋脊通风小塔
    cv.rect(36, 0, 44, 6, WOOD[2])
    cv.hline(35, 45, 0, WOOD[4])
    cv.hline(35, 45, 1, ROOF_RED[1])
    cv.rect(38, 2, 42, 5, hexc("#2f271d"))
    # 墙体
    panel_wall(cv, 9, 28, 71, 57, CREAM, timber=WOOD, beam_xs=[9, 37, 67])
    stone_base(cv, 7, 57, 73, 62)
    # 草料阁楼门
    cv.rect(34, 29, 46, 37, hexc("#2d2419"))
    cv.outline_rect(33, 28, 47, 38, WOOD[0])
    cv.hline(33, 47, 28, WOOD[4])
    cv.vline(39, 28, 38, WOOD[1])
    cv.vline(40, 28, 38, WOOD[0])
    cv.hline(34, 46, 34, STRAW[2])
    cv.hline(34, 46, 35, STRAW[1])
    # 谷仓双开大门（X 型撑）
    cv.rect(30, 39, 52, 57, WOOD[1])
    cv.outline_rect(29, 38, 53, 58, CREAM[4])
    cv.hline(29, 53, 38, CREAM[4])
    cv.rect(31, 40, 41, 56, WOOD[2])
    cv.rect(41, 40, 51, 56, WOOD[1])
    for xx in range(31, 51, 4):
        cv.vline(xx, 40, 56, WOOD[0])
    for k in range(10):
        cv.set(31 + k, 40 + k, CREAM[3])
        cv.set(50 - k, 40 + k, CREAM[3])
        cv.set(32 + k, 40 + k, WOOD[1])
        cv.set(49 - k, 40 + k, WOOD[1])
    cv.vline(41, 40, 56, WOOD[0])
    cv.rect(39, 47, 43, 49, IRON[2])
    # 两侧窗
    draw_window(cv, 14, 36, 10, 10, WOOD[1])
    draw_window(cv, 57, 36, 10, 10, WOOD[1])
    # 干草捆与木桶
    hay_bale(cv, 3, 48, 12, 10)
    hay_bale(cv, 57, 53, 14, 8)
    barrel(cv, 66, 47, 9, 12, WOOD)
    # 门口水槽
    cv.rect(36, 57, 46, 61, WOOD[2])
    cv.hline(36, 46, 57, WOOD[4])
    cv.hline(37, 45, 58, WATER[3])
    # 挂招牌：草料叉
    cv.vline(56, 27, 32, WOOD[1])
    cv.rect(56, 27, 64, 34, CREAM[4])
    cv.outline_rect(56, 27, 64, 34, WOOD[0])
    cv.line(58, 32, 62, 29, WOOD[1], 1)
    cv.set(58, 29, WOOD[1])
    cv.set(58, 30, WOOD[1])
    return cv.im


def gen_sheep_pen() -> Image.Image:
    cv = Canvas(96, 64)
    # 敞开式羊棚屋顶
    tile_roof(cv, 6, 5, 68, 24, ROOF_BROWN, ridge_w=10)
    cv.hline(18, 56, 5, ROOF_BROWN[4])
    cv.hline(18, 56, 6, ROOF_BROWN[1])
    # 棚内暗背景
    cv.rect(11, 23, 63, 55, hexc("#2e281f"))
    cv.rect(12, 24, 62, 54, hexc("#3d3427"))
    # 后墙木板局部
    for yy in range(25, 42, 4):
        cv.hline(12, 62, yy, WOOD[1])
        cv.hline(12, 62, yy + 1, WOOD[0])
    # 顶梁与立柱
    cv.rect(9, 22, 65, 26, WOOD[1])
    cv.hline(9, 65, 22, WOOD[3])
    cv.hline(9, 65, 25, WOOD[0])
    for px in (9, 58):
        shade_v(cv, px, 24, px + 6, 59, WOOD)
    # 内部干草堆
    for yy in range(41, 54):
        for xx in range(14, 38):
            n = h01(xx // 2, yy // 2, 91)
            c = STRAW[2] if n < 0.5 else STRAW[3]
            if yy > 50:
                c = STRAW[1]
            cv.set(xx, yy, c)
    cv.hline(14, 38, 41, STRAW[4])
    for xx in range(16, 38, 5):
        cv.line(xx, 44, xx + 2, 51, STRAW[1], 1)
    # 棚内挂着的小羊图案牌
    sign_board(cv, 41, 27, 16, 12)
    sheep_icon(cv, 48, 33)
    # 前景围栏（左段留门口）
    fence(cv, 67, 92, 44, 58, posts=4, pal=WOOD)
    fence(cv, 4, 34, 44, 58, posts=4, pal=WOOD)
    # 饲料槽（右）
    cv.rect(66, 37, 91, 45, WOOD[1])
    cv.hline(66, 91, 37, WOOD[4])
    cv.hline(66, 91, 44, WOOD[0])
    cv.rect(68, 38, 89, 42, STRAW[2])
    cv.hline(68, 89, 38, STRAW[4])
    cv.vline(78, 37, 45, WOOD[0])
    # 羊毛袋
    sack(cv, 71, 26, 11, 13)
    sack(cv, 80, 29, 9, 11)
    # 右侧水桶
    barrel(cv, 42, 49, 9, 11, WOOD, WATER[3])
    # 地面散草
    for gx, gy in ((5, 60), (9, 61), (38, 59), (62, 60), (65, 58), (90, 60), (93, 59)):
        cv.set(gx, gy, STRAW[3])
        cv.set(gx + 1, gy, STRAW[1])
    contact(cv, 4, 93, 61)
    return cv.im


def gen_pig_pen() -> Image.Image:
    cv = Canvas(96, 64)
    # 低矮棚顶
    tile_roof(cv, 8, 10, 62, 27, ROOF_PURPLE, ridge_w=10)
    cv.hline(20, 50, 10, ROOF_PURPLE[4])
    cv.hline(20, 50, 11, ROOF_PURPLE[1])
    # 棚内暗背景
    cv.rect(12, 27, 58, 50, hexc("#2c251d"))
    cv.rect(13, 28, 57, 49, hexc("#3c3226"))
    # 顶梁与立柱
    cv.rect(10, 26, 60, 30, WOOD[1])
    cv.hline(10, 60, 26, WOOD[3])
    cv.hline(10, 60, 29, WOOD[0])
    for px in (10, 53):
        shade_v(cv, px, 28, px + 5, 57, WOOD)
    # 泥地围栏区
    for yy in range(46, 60):
        for xx in range(6, 92):
            n = h01(xx // 3, yy // 2, 101)
            c = MUD[2] if n < 0.55 else MUD[1]
            if n > 0.86:
                c = MUD[3]
            cv.set(xx, yy, c)
    # 泥水洼
    cv.ellipse(44, 56, 16, 4, MUD[0])
    cv.ellipse(44, 56, 14, 3, hexc("#4c6b78"))
    cv.hline(34, 50, 55, WATER[3])
    cv.set(37, 55, WATER[4])
    cv.set(46, 56, WATER[4])
    # 围栏（前）
    fence(cv, 4, 91, 45, 58, posts=5, pal=WOOD)
    # 食槽（左前）
    cv.rect(8, 37, 36, 46, WOOD[1])
    cv.hline(8, 36, 37, WOOD[4])
    cv.hline(8, 36, 45, WOOD[0])
    cv.rect(10, 38, 34, 43, hexc("#b68b4c"))
    cv.hline(10, 34, 38, GOLD[3])
    for xx in range(12, 34, 3):
        cv.set(xx, 40, GREEN[3])
        cv.set(xx + 1, 41, STRAW[2])
        cv.set(xx + 2, 42, MUD[2])
    cv.vline(22, 37, 46, WOOD[0])
    # 木桶与水瓢
    barrel(cv, 66, 49, 10, 12, WOOD, WATER[3])
    # 墙上猪头招牌
    sign_board(cv, 66, 27, 18, 13)
    pig_icon(cv, 74, 33)
    # 散落泥点与草
    for gx, gy in ((5, 61), (90, 61), (63, 57), (3, 56)):
        cv.set(gx, gy, MUD[0])
        cv.set(gx + 1, gy, MUD[3])
    contact(cv, 4, 92, 61)
    return cv.im


# ---------------------------------------------------------------- 96×96

def gen_slaughterhouse() -> Image.Image:
    cv = Canvas(96, 96)
    # 主屋顶
    tile_roof(cv, 5, 7, 91, 38, ROOF_RED, ridge_w=15)
    cv.hline(22, 74, 7, ROOF_RED[4])
    cv.hline(22, 74, 8, ROOF_RED[1])
    cv.hline(22, 74, 9, ROOF_RED[0])
    # 烟囱
    cv.rect(58, 2, 67, 22, hexc("#9a5f4a"))
    for yy in range(2, 22, 4):
        cv.hline(58, 67, yy, hexc("#6e4233"))
    cv.hline(58, 67, 2, hexc("#c07e66"))
    cv.vline(58, 2, 22, hexc("#b0725c"))
    cv.vline(66, 2, 22, hexc("#5a3529"))
    steam(cv, 63, 1, 3)
    # 墙体
    panel_wall(cv, 10, 38, 86, 80, CREAM, timber=WOOD, beam_xs=[10, 44, 82])
    stone_base(cv, 7, 80, 89, 87)
    # 二楼/阁楼窗
    draw_window(cv, 20, 43, 12, 11, WOOD[1])
    draw_window(cv, 64, 43, 12, 11, WOOD[1])
    # 中央大门 + 雨棚
    draw_door(cv, 39, 57, 16, 23, WOOD, WOOD[1])
    for k in range(5):
        c = RED[2] if k % 2 == 0 else CREAM[4]
        yy = 52 + k
        cv.hline(33, 61, yy, c)
        if k == 0:
            cv.hline(33, 61, yy, lighten(c, 0.2))
        if k == 4:
            cv.hline(33, 61, yy, darken(c, 0.22))
    for xx in range(33, 61, 7):
        cv.set(xx + 3, 56, darken(RED[1], 0.2))
    # 门边挂肉钩架（抽象，不画血）
    cv.rect(69, 54, 85, 58, WOOD[1])
    cv.hline(69, 85, 54, WOOD[3])
    cv.vline(70, 48, 56, WOOD[1])
    for hx in (73, 78, 83):
        cv.vline(hx, 58, 64, IRON[1])
        cv.disc(hx, 65, 2, IRON[2])
        cv.set(hx - 1, 64, IRON[4])
    # 右侧招牌：切肉刀图案
    cv.rect(59, 28, 83, 44, CREAM[4])
    cv.outline_rect(59, 28, 83, 44, WOOD[0])
    cv.hline(59, 83, 28, WOOD[3])
    # 肉块与刀示意
    cv.ellipse(67, 36, 5, 4, RED[2])
    cv.set(65, 34, RED[4])
    cv.set(69, 38, RED[0])
    cv.rect(74, 32, 81, 37, IRON[3])
    cv.hline(74, 81, 32, IRON[4])
    cv.hline(74, 81, 36, IRON[0])
    cv.line(76, 32, 76, 28, WOOD[2], 2)
    cv.vline(76, 28, 32, WOOD[4])
    for k in range(3):
        cv.vline(73, 40, 43, IRON[1])
    cv.vline(75, 40, 43, IRON[1])
    # 门口木桶与木箱
    barrel(cv, 12, 68, 14, 17, WOOD)
    cv.rect(14, 64, 26, 68, WOOD[2])
    cv.hline(14, 26, 64, WOOD[4])
    cv.rect(27, 73, 39, 80, WOOD[2])
    cv.hline(27, 39, 73, WOOD[4])
    cv.hline(27, 39, 79, WOOD[0])
    cv.vline(33, 73, 80, WOOD[1])
    # 墙面木质腰线 + 墙角高光
    cv.hline(10, 86, 68, WOOD[1])
    cv.hline(10, 86, 69, WOOD[0])
    cv.vline(10, 38, 80, CREAM[4])
    # 地面石板
    cv.hline(4, 92, 87, STONE[0])
    cv.hline(6, 90, 88, STONE[2])
    return cv.im


def gen_tannery() -> Image.Image:
    cv = Canvas(96, 96)
    # 左侧主屋屋顶
    tile_roof(cv, 3, 7, 61, 35, ROOF_BROWN, ridge_w=10)
    cv.hline(16, 48, 7, ROOF_BROWN[4])
    cv.hline(16, 48, 8, ROOF_BROWN[1])
    # 烟囱
    cv.rect(47, 3, 55, 20, hexc("#8a5a48"))
    for yy in range(3, 20, 4):
        cv.hline(47, 55, yy, hexc("#5f3c30"))
    cv.hline(47, 55, 3, hexc("#b07a66"))
    cv.vline(47, 3, 20, hexc("#a06a58"))
    cv.vline(54, 3, 20, hexc("#4e3026"))
    steam(cv, 51, 2, 3, (224, 216, 204))
    # 主屋墙体
    panel_wall(cv, 7, 35, 58, 79, CREAM, timber=WOOD, beam_xs=[7, 54])
    stone_base(cv, 5, 79, 60, 86)
    # 主屋门与窗
    draw_door(cv, 22, 55, 14, 23, WOOD, WOOD[1])
    draw_window(cv, 10, 43, 9, 9, WOOD[1])
    draw_window(cv, 42, 43, 10, 9, WOOD[1])
    # 右侧敞棚（单坡顶 + 立柱）
    for row_i in range(15):
        y = 30 + row_i
        x0 = 55 + row_i // 2
        x1 = 93 - row_i // 4
        for x in range(x0, x1):
            c = ROOF_BROWN[2]
            if row_i % 3 == 2:
                c = ROOF_BROWN[1]
            if x > (x0 + x1) // 2:
                c = darken(c, 0.10)
            if x == x0 or x == x1 - 1:
                c = ROOF_BROWN[0]
            cv.set(x, y, c)
    cv.hline(55, 93, 30, ROOF_BROWN[4])
    cv.hline(59, 92, 44, ROOF_BROWN[0])
    cv.hline(59, 92, 45, ROOF_BROWN[1])
    # 棚内暗背板
    cv.rect(59, 46, 90, 82, hexc("#32281e"))
    cv.rect(60, 47, 89, 81, hexc("#433526"))
    # 棚柱
    for px in (58, 86):
        shade_v(cv, px, 45, px + 6, 84, WOOD)
    # 晾皮架：三张绷开的皮子
    cv.rect(63, 49, 85, 53, WOOD[1])
    cv.hline(63, 85, 49, WOOD[3])
    for i, fx in enumerate((65, 73, 81)):
        cv.rect(fx - 1, 53, fx + 5, 68, WOOD[1])
        cv.vline(fx, 53, 69, WOOD[3])
        # 斜边皮张
        for yy in range(56, 73):
            t = (yy - 56) / 17.0
            half = 4 if 3 < yy - 56 < 14 else max(2, int(4 - abs(t - 0.5) * 4))
            for xx in range(fx - half + 2, fx + half + 2):
                c = HIDE[2] if (xx + yy) % 4 else HIDE[3]
                if xx == fx - half + 2 or yy in (56, 72):
                    c = HIDE[0]
                cv.set(xx, yy, c)
        cv.set(fx + 1, 57, IRON[4])
        cv.set(fx + 1, 71, IRON[3])
    # 鞣制大木桶（右侧前方）
    barrel(cv, 62, 74, 17, 17, WOOD, hexc("#6f4a2c"))
    barrel(cv, 79, 78, 13, 13, WOOD, HIDE[2])
    # 木桶边木棒
    cv.line(74, 78, 80, 70, WOOD[2], 2)
    cv.line(74, 77, 80, 69, WOOD[4], 1)
    # 左侧靠墙叠放的皮张
    for i in range(4):
        yy = 76 - i * 3
        cv.rect(9, yy, 21, yy + 2, HIDE[3] if i % 2 == 0 else HIDE[2])
        cv.hline(9, 21, yy, HIDE[4])
        cv.hline(9, 21, yy + 1, HIDE[1])
    # 左下排污水槽
    cv.rect(42, 78, 56, 85, STONE[1])
    cv.hline(42, 56, 78, STONE[3])
    cv.hline(44, 54, 80, STONE[0])
    # 挂牌：兽皮形状
    cv.rect(31, 17, 49, 30, CREAM[4])
    cv.outline_rect(31, 17, 49, 30, WOOD[0])
    cv.vline(33, 14, 18, WOOD[1])
    cv.rect(36, 21, 44, 27, HIDE[3])
    cv.hline(35, 45, 24, HIDE[3])
    cv.vline(36, 20, 28, HIDE[0])
    cv.vline(44, 20, 28, HIDE[0])
    cv.set(38, 22, HIDE[4])
    cv.set(42, 22, HIDE[1])
    cv.vline(7, 35, 79, CREAM[4])
    cv.hline(3, 93, 85, STONE[0])
    cv.hline(5, 91, 86, STONE[2])
    return cv.im


SPECS = {
    "chicken_coop": (64, 64, gen_chicken_coop, "res://art/building_chicken_coop.png"),
    "cow_barn": (96, 64, gen_cow_barn, "res://art/building_cow_barn.png"),
    "sheep_pen": (96, 64, gen_sheep_pen, "res://art/building_sheep_pen.png"),
    "pig_pen": (96, 64, gen_pig_pen, "res://art/building_pig_pen.png"),
    "slaughterhouse": (96, 96, gen_slaughterhouse, "res://art/building_slaughterhouse.png"),
    "tannery": (96, 96, gen_tannery, "res://art/building_tannery.png"),
    "loom": (64, 64, gen_loom, "res://art/building_loom.png"),
    "pickling_crocks": (64, 64, gen_pickling_crocks, "res://art/building_pickling_crocks.png"),
    "windmill": (64, 64, gen_windmill, "res://art/building_windmill.png"),
    "water_wheel": (64, 64, gen_water_wheel, "res://art/building_water_wheel.png"),
    "auto_care_station": (64, 64, gen_auto_care_station, "res://art/building_auto_care_station.png"),
    "compost_bin": (64, 64, gen_compost_bin, "res://art/building_compost_bin.png"),
}


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--preview", default="")
    args = ap.parse_args()
    out = []
    for bid, (w, h, fn, _path) in SPECS.items():
        im = fn()
        assert im.size == (w, h), f"{bid}: {im.size} != {(w, h)}"
        path = OUT / f"building_{bid}.png"
        im.save(path)
        out.append((bid, im))
        print(f"[art] building_{bid}.png {im.size}")

    if args.preview:
        from PIL import ImageDraw
        cols, cell, label_h = 4, 320, 28
        rows = (len(out) + cols - 1) // cols
        sheet = Image.new("RGB", (cols * cell, rows * cell), (240, 236, 222))
        d = ImageDraw.Draw(sheet)
        for i, (bid, im) in enumerate(out):
            s = 3 if im.width <= 64 else 2
            big = im.resize((im.width * s, im.height * s), Image.NEAREST)
            x = (i % cols) * cell + (cell - big.width) // 2
            y = (i // cols) * cell + 10 + (cell - 28 - big.height) // 2
            sheet.paste(big, (x, y), big)
            d.text(((i % cols) * cell + 10, (i // cols) * cell + cell - 18), bid, fill=(40, 40, 40))
        sheet.save(args.preview)
        print(f"[art] preview -> {args.preview}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())