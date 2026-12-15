#!/usr/bin/env python3
"""产业设施贴图生成：木材场 / 采石场 / 采铁场

三张都是 4x4 格 = 128x128 像素，与 buildings.json 的 size 严格对应
（美术测试会校验 sprite 尺寸 == size x 32）。

风格对齐 art/building_cow_barn.png：3/4 视角、坡屋顶、木板墙、
底部落影、透明背景（不铺满草地）。
"""
from __future__ import annotations

from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent.parent
OUT = ROOT / "art"
S = 128


def h01(x: int, y: int, s: int = 0) -> float:
    n = (x * 374761393 + y * 668265263 + s * 2147483647) & 0xFFFFFFFF
    n = ((n ^ (n >> 13)) * 1274126177) & 0xFFFFFFFF
    return ((n ^ (n >> 16)) & 0xFFFFFF) / float(0xFFFFFF)


def rect(px, x0, y0, x1, y1, c):
    for y in range(max(0, y0), min(S, y1)):
        for x in range(max(0, x0), min(S, x1)):
            px[x, y] = c


def dith(px, x0, y0, x1, y1, c, c2, t=0.35, seed=0):
    for y in range(max(0, y0), min(S, y1)):
        for x in range(max(0, x0), min(S, x1)):
            px[x, y] = c2 if h01(x, y, seed) < t else c


def disc(px, cx, cy, r, c):
    for y in range(max(0, cy - r), min(S, cy + r + 1)):
        for x in range(max(0, cx - r), min(S, cx + r + 1)):
            if (x - cx) ** 2 + (y - cy) ** 2 <= r * r:
                px[x, y] = c


def ground_shadow(px, cx, cy, rx, ry, strength=0.32):
    for y in range(max(0, cy - ry), min(S, cy + ry + 1)):
        for x in range(max(0, cx - rx), min(S, cx + rx + 1)):
            dx = (x - cx) / max(rx, 1)
            dy = (y - cy) / max(ry, 1)
            if dx * dx + dy * dy <= 1.0:
                r, g, b, a = px[x, y]
                if a == 0:
                    px[x, y] = (0, 0, 0, int(46 * (1 - dx * dx) * (1 - dy * dy)))
                else:
                    px[x, y] = (int(r * (1 - strength)), int(g * (1 - strength)),
                                int(b * (1 - strength)), a)


def outline(px, x0, y0, x1, y1, c):
    for x in range(x0, x1):
        px[x, y0] = c
        px[x, y1 - 1] = c
    for y in range(y0, y1):
        px[x0, y] = c
        px[x1 - 1, y] = c


INK = (38, 30, 26, 255)
INK_S = (58, 46, 38, 255)
ROOF = (150, 66, 52, 255)
ROOF_D = (112, 46, 38, 255)
ROOF_L = (182, 96, 76, 255)
WALL = (196, 156, 106, 255)
WALL_D = (160, 122, 80, 255)
WALL_L = (216, 182, 132, 255)
DOOR = (104, 70, 44, 255)
DOOR_D = (78, 52, 32, 255)
WOOD = (146, 104, 62, 255)
WOOD_D = (108, 74, 44, 255)
WOOD_L = (176, 134, 88, 255)
BARK = (92, 64, 42, 255)
RING = (206, 172, 122, 255)
STONE = (150, 150, 140, 255)
STONE_D = (108, 108, 100, 255)
STONE_L = (186, 186, 174, 255)
STONE_X = (84, 84, 78, 255)
IRON = (98, 100, 106, 255)
IRON_L = (146, 150, 156, 255)
RUST = (142, 98, 60, 255)
BLACK = (24, 20, 18, 255)


def shed(px, x0, y0, x1, y1, roof=ROOF, roof_d=ROOF_D, roof_l=ROOF_L,
         wall=WALL, wall_d=WALL_D, wall_l=WALL_L, door=True):
    w = x1 - x0
    ground_shadow(px, (x0 + x1) // 2, y1 + 2, w // 2 + 4, 6, 0.30)
    rect(px, x0, y0 + 22, x1, y1, wall)
    for x in range(x0 + 4, x1 - 2, 7):
        rect(px, x, y0 + 24, x + 1, y1 - 2, wall_d)
    for y in range(y0 + 22, y1):
        px[x0 + 1, y] = wall_l
    rect(px, x0 + 1, y1 - 5, x1 - 1, y1 - 1, wall_d)
    roof_h = 24
    for i in range(roof_h):
        yy = y0 + i
        inset = int((roof_h - i) * 0.55)
        rect(px, x0 - 5 + inset, yy, x1 + 5 - inset, yy + 1, roof)
        if i % 5 == 4:
            rect(px, x0 - 5 + inset, yy, x1 + 5 - inset, yy + 1, roof_d)
    for i in range(roof_h):
        yy = y0 + i
        inset = int((roof_h - i) * 0.55)
        px[x0 - 4 + inset, yy] = roof_l
        px[x1 + 3 - inset, yy] = roof_d
    for x in range(x0, x1):
        for y in range(y0 + 22, y0 + 25):
            r, g, b, a = px[x, y]
            px[x, y] = (int(r * 0.72), int(g * 0.72), int(b * 0.72), a)
    if door:
        dx0 = (x0 + x1) // 2 - 7
        dx1 = (x0 + x1) // 2 + 7
        rect(px, dx0, y1 - 22, dx1, y1, DOOR)
        rect(px, dx0 + 3, y1 - 19, dx1 - 3, y1 - 2, DOOR_D)
        rect(px, dx0, y1 - 22, dx1, y1 - 20, WOOD_D)
        rect(px, dx0 - 3, y1 - 2, dx1 + 3, y1 + 2, STONE_L)
        rect(px, dx0 - 3, y1 + 2, dx1 + 3, y1 + 4, STONE_D)
    outline(px, x0, y0 + 22, x1, y1, INK_S)


def log_stack(px, x, y, length, rows=3, rad=4):
    for row in range(rows):
        yy = y - row * (rad * 2)
        offset = rad if row % 2 else 0
        for cx in range(x + offset + rad, x + offset + length, rad * 2):
            rect(px, cx - rad, yy - rad, cx + rad, yy + rad, BARK)
            disc(px, cx, yy, rad - 1, RING)
            disc(px, cx, yy, rad - 3, WOOD_L)
            rect(px, cx - rad, yy + rad - 2, cx + rad, yy + rad, (66, 46, 30, 255))


def rock_pile(px, cx, cy, n=5, r=7, seed=1):
    for i in range(n):
        ox = int((h01(i, 0, seed) - 0.5) * r * 2.2)
        oy = int((h01(i, 1, seed) - 0.5) * r * 0.9)
        rr = r - (i % 3) * 2
        disc(px, cx + ox, cy + oy, rr, STONE)
        disc(px, cx + ox - 2, cy + oy - 2, rr - 3, STONE_L)
        disc(px, cx + ox + 2, cy + oy + 3, rr - 4, STONE_D)


def gen_timber(path: Path):
    im = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    px = im.load()
    shed(px, 34, 30, 96, 96)
    log_stack(px, 4, 94, 28, rows=4, rad=4)
    for row in range(4):
        yy = 96 - row * 7
        for col in range(2):
            xx = 100 + col * 13
            rect(px, xx, yy - 6, xx + 11, yy, WOOD_L)
            rect(px, xx, yy - 2, xx + 11, yy, WOOD_D)
            outline(px, xx, yy - 6, xx + 11, yy, INK_S)
    rect(px, 20, 88, 24, 104, WOOD)
    rect(px, 44, 88, 48, 104, WOOD)
    for i in range(16):
        px[20 + i, 88 + i] = WOOD_L
        px[46 - i, 88 + i] = WOOD_L
    rect(px, 18, 84, 50, 89, WOOD)
    outline(px, 18, 84, 50, 89, INK)
    rect(px, 16, 78, 52, 84, BARK)
    rect(px, 16, 79, 52, 82, WOOD)
    rect(px, 16, 78, 21, 84, RING)
    rect(px, 52, 72, 66, 76, IRON_L)
    rect(px, 52, 76, 64, 78, IRON)
    outline(px, 52, 72, 66, 78, INK)
    rect(px, 64, 72, 70, 76, WOOD)
    im.save(path)
    return path


def gen_quarry(path: Path):
    im = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    px = im.load()
    shed(px, 40, 34, 94, 96, roof=(120, 118, 110, 255), roof_d=(92, 90, 84, 255),
         roof_l=(150, 148, 138, 255), wall=STONE, wall_d=STONE_D, wall_l=STONE_L)
    for yy in range(62, 92, 8):
        for xx in range(42, 92, 10):
            off = 5 if (yy // 8) % 2 else 0
            rect(px, xx + off, yy, xx + off + 8, yy + 6,
                 STONE_L if (xx + yy) % 3 else STONE_D)
    rect(px, 4, 78, 38, 104, STONE_X)
    dith(px, 6, 80, 36, 102, (70, 70, 64, 255), (56, 56, 52, 255), 0.4, 3)
    for i in range(16):
        px[4 + i, 78 + i // 2] = STONE_L
        px[38 - i, 104 - i // 2 - 1] = INK_S
    for row in range(4):
        yy = 96 - row * 7
        for col in range(2):
            xx = 100 + col * 13
            rect(px, xx, yy - 6, xx + 11, yy, STONE_L)
            rect(px, xx, yy - 2, xx + 11, yy, STONE_D)
            outline(px, xx, yy - 6, xx + 11, yy, INK_S)
    rect(px, 26, 60, 29, 80, WOOD)
    rect(px, 24, 78, 33, 82, IRON)
    outline(px, 24, 60, 33, 82, INK)
    rock_pile(px, 20, 100, 4, 6, 5)
    im.save(path)
    return path


def gen_iron_mine(path: Path):
    im = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    px = im.load()
    ground_shadow(px, 64, 108, 58, 8, 0.32)
    for i in range(56):
        yy = 44 + i
        inset = int(i * 0.30)
        rect(px, 12 + inset, yy, 116 - inset, yy + 1, STONE)
    dith(px, 14, 46, 114, 72, STONE_L, STONE, 0.45, 9)
    dith(px, 14, 72, 114, 102, STONE, STONE_D, 0.40, 11)
    for i in range(56):
        yy = 44 + i
        inset = int(i * 0.30)
        px[12 + inset, yy] = INK
        px[115 - inset, yy] = INK
    rect(px, 12, 99, 116, 102, INK_S)
    for y in range(66, 100):
        half = 18 if y > 74 else 18 - int((74 - y) * 0.8)
        rect(px, 64 - half, y, 64 + half, y + 1, BLACK)
    dith(px, 52, 88, 76, 98, BLACK, (44, 40, 42, 255), 0.35, 13)
    rect(px, 42, 68, 48, 100, WOOD_D)
    rect(px, 80, 68, 86, 100, WOOD_D)
    rect(px, 40, 62, 88, 69, WOOD)
    rect(px, 40, 62, 88, 64, WOOD_L)
    outline(px, 40, 62, 88, 69, INK)
    rect(px, 52, 98, 76, 101, IRON)
    rect(px, 52, 101, 76, 103, IRON_L)
    for xx in range(54, 76, 7):
        rect(px, xx, 96, xx + 3, 103, RUST)
    rect(px, 56, 86, 72, 97, WOOD)
    rect(px, 56, 89, 72, 97, WOOD_D)
    outline(px, 56, 86, 72, 97, INK)
    for cx in (59, 69):
        disc(px, cx, 98, 3, BLACK)
        px[cx, 98] = IRON_L
    for cx, cy in ((60, 86), (64, 84), (68, 87)):
        disc(px, cx, cy, 3, (74, 70, 78, 255))
        px[cx - 1, cy - 1] = IRON_L
    for cx, cy, r in ((20, 96, 6), (29, 99, 5), (14, 101, 4)):
        disc(px, cx, cy, r, (90, 86, 94, 255))
        disc(px, cx - 1, cy - 1, 2, IRON_L)
        px[cx + 1, cy + 2] = (58, 55, 62, 255)
    rect(px, 100, 78, 103, 98, WOOD)
    rect(px, 94, 76, 110, 80, IRON)
    outline(px, 94, 76, 110, 80, INK)
    im.save(path)
    return path


def main():
    print(gen_timber(OUT / "industry_timber_yard.png"))
    print(gen_quarry(OUT / "industry_quarry.png"))
    print(gen_iron_mine(OUT / "industry_iron_mine.png"))


if __name__ == "__main__":
    main()
