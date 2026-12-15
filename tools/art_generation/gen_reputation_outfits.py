#!/usr/bin/env python3
"""生成声望套装的两张玩家贴图（纯外观）。

来源图 art/player.png（128×128，4 方向 × 4 帧，每帧 32×32）。
做法：按调色板把服装色映射到套装配色，再按帧内人物 bbox 加一点点结构细节
（工匠：亚麻围裙 + 暖棕腰带；庆典：古铜腰带 + 胸前铜扣），保持与手绘原图同一套像素。

用法：python3 tools/art_generation/gen_reputation_outfits.py
"""
from __future__ import annotations

from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parents[2]
SRC = ROOT / "art" / "player.png"
FRAME = 32
COLS = 4

# 原始服装主色 -> (工匠配色, 庆典配色)
MAP = {
    (112, 144, 96): ((116, 126, 78), (44, 74, 52)),      # 主衣服
    (126, 158, 108): ((136, 146, 96), (60, 96, 70)),     # 衣服高光
    (92, 64, 44): ((140, 92, 54), (78, 58, 40)),         # 帽子/裤子
    (84, 62, 44): ((128, 84, 50), (70, 52, 36)),
    (58, 42, 30): ((92, 62, 36), (58, 42, 30)),
    (66, 44, 30): ((104, 68, 42), (66, 44, 30)),
    (232, 200, 106): ((228, 216, 186), (62, 48, 36)),    # 草帽/头发（庆典换成深毡帽）
    (246, 224, 142): ((238, 230, 204), (88, 68, 50)),
    (188, 156, 68): ((194, 178, 148), (48, 38, 28)),
    # 原图胸口那条浅色（围裙/内衬）：工匠保留成亚麻，庆典并进外套深绿，避免看着像口袋
    (238, 226, 194): ((238, 226, 194), (52, 86, 60)),
}

APRON = (226, 216, 190)
APRON_DARK = (206, 196, 170)
BELT = (110, 74, 44)
GOLD = (176, 141, 74)
GOLD_DARK = (146, 114, 60)


def frame_boxes(img: Image.Image) -> list[tuple[int, int, int, int]]:
    out = []
    w, h = img.size
    for row in range(h // FRAME):
        for col in range(w // FRAME):
            x0, y0 = col * FRAME, row * FRAME
            out.append((x0, y0, x0 + FRAME, y0 + FRAME))
    return out


def bbox_of(px, box):
    x0, y0, x1, y1 = box
    minx, miny, maxx, maxy = 999, 999, -1, -1
    for y in range(y0, y1):
        for x in range(x0, x1):
            if px[x, y][3] > 0:
                minx = min(minx, x); maxx = max(maxx, x)
                miny = min(miny, y); maxy = max(maxy, y)
    if maxx < 0:
        return None
    return minx, miny, maxx, maxy


def build(target: int, kind: str) -> Image.Image:
    img = Image.open(SRC).convert("RGBA")
    px = img.load()
    for box in frame_boxes(img):
        bb = bbox_of(px, box)
        if bb is None:
            continue
        # 1) 调色板映射
        for y in range(box[1], box[3]):
            for x in range(box[0], box[2]):
                r, g, b, a = px[x, y]
                if a == 0:
                    continue
                pair = MAP.get((r, g, b))
                if pair is None:
                    continue
                c = pair[target]
                px[x, y] = (c[0], c[1], c[2], a)
        minx, miny, maxx, maxy = bb
        w = maxx - minx + 1
        h = maxy - miny + 1
        if kind == "artisan":
            # 2) 亚麻围裙：躯干中段（不含两侧手臂）
            top = miny + int(h * 0.52)
            bot = miny + int(h * 0.78)
            left = minx + int(w * 0.28)
            right = maxx - int(w * 0.28)
            for y in range(top, bot + 1):
                for x in range(left, right + 1):
                    if px[x, y][3] == 0:
                        continue
                    r, g, b, a = px[x, y]
                    # 只染"衣服"色，别把皮肤和帽子也盖了
                    if (r, g, b) in ((116, 126, 78), (136, 146, 96)):
                        c = APRON_DARK if (y == top or y == bot) else APRON
                        px[x, y] = (c[0], c[1], c[2], a)
            # 3) 腰带
            by = miny + int(h * 0.50)
            for x in range(minx + int(w * 0.18), maxx - int(w * 0.18) + 1):
                if px[x, by][3] > 0:
                    px[x, by] = (BELT[0], BELT[1], BELT[2], 255)
        else:
            # 2) 古铜腰带
            by = miny + int(h * 0.56)
            for x in range(minx + int(w * 0.18), maxx - int(w * 0.18) + 1):
                if px[x, by][3] > 0:
                    px[x, by] = (GOLD_DARK[0], GOLD_DARK[1], GOLD_DARK[2], 255)
            # 2.5) 奶油白衬衫领：胸口上沿一条
            cy0 = by - 2
            for x in range(minx + int(w * 0.24), maxx - int(w * 0.24) + 1):
                if px[x, cy0][3] > 0:
                    r0, g0, b0, a0 = px[x, cy0]
                    if (r0, g0, b0) in ((44, 74, 52), (60, 96, 70)):
                        px[x, cy0] = (242, 234, 214, a0)
            # 3) 胸前铜扣：中线上一颗 2×2
            cx = (minx + maxx) // 2
            cy = miny + int(h * 0.46)
            for dx in (0, 1):
                for dy in (0, 1):
                    x, y = cx + dx - 1, cy + dy
                    if 0 <= x < img.size[0] and 0 <= y < img.size[1] and px[x, y][3] > 0:
                        px[x, y] = (GOLD[0], GOLD[1], GOLD[2], 255)
    return img


def main() -> None:
    if not SRC.exists():
        raise SystemExit(f"缺少源贴图 {SRC}")
    build(0, "artisan").save(ROOT / "art" / "player_artisan.png")
    build(1, "festival").save(ROOT / "art" / "player_festival.png")
    print("已生成 art/player_artisan.png、art/player_festival.png")


if __name__ == "__main__":
    main()
