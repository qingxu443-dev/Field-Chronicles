#!/usr/bin/env python3
"""生成酒馆建筑两张贴图（160×128）：
- building_tavern_for_sale.png：挂待售木牌的旧屋（窗板钉死、屋顶旧色）
- building_tavern_open.png：装修后营业的酒馆（暖光窗、酒桶、悬挂招牌、门灯）
风格对齐 building_town_shop_*.png：红瓦屋顶、奶油墙面、深木门窗、左上受光。
"""
from PIL import Image, ImageDraw

W, H = 160, 128
BASE = (240, 231, 218, 255)
WALL_DARK = (206, 190, 168, 255)
WOOD = (110, 74, 46, 255)
WOOD_DARK = (84, 55, 34, 255)
WOOD_LIGHT = (146, 104, 66, 255)
ROOF = (176, 84, 66, 255)
ROOF_DARK = (140, 62, 48, 255)
ROOF_LIGHT = (200, 108, 86, 255)
GLASS_SALE = (120, 132, 132, 255)
GLASS_LIGHT = (255, 214, 128, 255)
STONE = (150, 146, 138, 255)
STONE_DARK = (120, 116, 110, 255)
GOLD = (226, 186, 96, 255)


def rect(d, x, y, w, h, c):
    d.rectangle([x, y, x + w - 1, y + h - 1], fill=c)


def roof(d, x0, y0, x1, y1):
    # 阶梯式红瓦：每行左右各收 2px，瓦缝压暗
    rows = (y1 - y0)
    for i in range(rows):
        inset = int(round((rows - 1 - i) * 0.16))
        rect(d, x0 + inset, y0 + i, (x1 - x0) - inset * 2, 1, ROOF if i % 3 else ROOF_DARK)
    # 左上高光
    for i in range(0, rows, 3):
        rect(d, x0 + 4 + int(round((rows - 1 - i) * 0.16)), y0 + i, 26, 1, ROOF_LIGHT)
    # 檐口
    rect(d, x0 - 2, y1, (x1 - x0) + 4, 3, ROOF_DARK)
    rect(d, x0, y1 - 1, (x1 - x0), 1, ROOF_LIGHT)


def wall(d, x0, y0, x1, y1):
    rect(d, x0, y0, x1 - x0, y1 - y0, BASE)
    # 灰泥斑
    for yy in range(y0 + 6, y1 - 2, 9):
        rect(d, x0 + 3, yy, (x1 - x0) - 6, 1, WALL_DARK)
    rect(d, x0, y1 - 4, x1 - x0, 4, WALL_DARK)


def stone_base(d, x0, x1, y):
    rect(d, x0, y, x1 - x0, 8, STONE)
    for x in range(x0, x1, 10):
        rect(d, x, y, 1, 8, STONE_DARK)
    rect(d, x0, y + 4, x1 - x0, 1, STONE_DARK)


def window(d, x, y, lit):
    rect(d, x - 1, y - 1, 18, 18, WOOD_DARK)
    rect(d, x, y, 16, 16, GLASS_LIGHT if lit else GLASS_SALE)
    if lit:
        rect(d, x, y, 16, 5, (255, 236, 176, 255))
    rect(d, x + 7, y, 2, 16, WOOD)
    rect(d, x, y + 7, 16, 2, WOOD)
    # 窗台花箱
    rect(d, x - 2, y + 16, 20, 4, WOOD)
    if lit:
        for i in range(4):
            rect(d, x + i * 4 + 1, y + 13, 3, 3, (128, 170, 92, 255))


def door(d, x, y):
    rect(d, x, y, 26, 34, WOOD_DARK)
    rect(d, x + 2, y + 2, 22, 32, WOOD)
    for i in range(3):
        rect(d, x + 4, y + 8 + i * 8, 18, 1, WOOD_DARK)
    rect(d, x + 19, y + 17, 3, 3, GOLD)


def sign(d, x, y, text_bottle=True):
    rect(d, x, y, 34, 20, WOOD_DARK)
    rect(d, x + 1, y + 1, 32, 18, WOOD_LIGHT)
    if text_bottle:
        # 一只酒杯剪影
        rect(d, x + 13, y + 4, 8, 7, (250, 246, 236, 255))
        rect(d, x + 16, y + 11, 2, 4, (250, 246, 236, 255))
        rect(d, x + 12, y + 15, 10, 2, (250, 246, 236, 255))
    else:
        # 待售：斜杠与圆点像一枚挂牌
        for i in range(10):
            rect(d, x + 8 + i, y + 5 + i, 2, 2, (250, 246, 236, 255))


def barrel(d, x, y):
    rect(d, x, y, 14, 18, WOOD)
    rect(d, x, y, 14, 2, WOOD_LIGHT)
    rect(d, x, y + 6, 14, 2, WOOD_DARK)
    rect(d, x, y + 14, 14, 2, WOOD_DARK)
    rect(d, x + 6, y, 2, 18, WOOD_LIGHT)


def build(open_state: bool) -> Image.Image:
    img = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    # 屋顶 12..? 建筑居中，留出屋檐
    roof(d, 12, 14, 148, 52)
    # 墙体
    wall(d, 14, 52, 146, 116)
    stone_base(d, 14, 146, 116)
    # 烟囱
    rect(d, 120, 4, 12, 18, (168, 122, 94, 255))
    rect(d, 120, 4, 12, 3, (196, 148, 116, 255))
    # 门
    door(d, 64, 74)
    # 窗户
    window(d, 24, 66, open_state)
    window(d, 112, 66, open_state)
    # 招牌
    if open_state:
        rect(d, 78, 56, 1, 6, WOOD_DARK)
        sign(d, 62, 40)
        # 门灯
        rect(d, 92, 70, 6, 8, GOLD)
        rect(d, 93, 71, 4, 5, (255, 236, 176, 255))
        barrel(d, 96, 98)
        barrel(d, 30, 100)
    else:
        sign(d, 62, 40, text_bottle=False)
        # 待售木条钉窗
        for wx in (24, 112):
            rect(d, wx - 6, 70, 28, 4, WOOD_LIGHT)
            rect(d, wx - 6, 78, 28, 4, WOOD_LIGHT)
    return img


if __name__ == "__main__":
    build(False).save("art/building_tavern_for_sale.png")
    build(True).save("art/building_tavern_open.png")
    print("wrote art/building_tavern_for_sale.png / building_tavern_open.png")