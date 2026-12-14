"""P1/P2 占位美术：羊舍、猪圈、绵羊、肉猪与羊毛/肉/厩肥图标。
像素风与现有 32px tile 资产对齐；所有输出直接落在 art/，由人工评审后保留。
"""
from PIL import Image, ImageDraw

OUT = "art"


def shade(c, k):
    return tuple(max(0, min(255, int(v * k))) for v in c[:3]) + ((c[3] if len(c) > 3 else 255),)


def building(path, roof, wall, trim, door, pen_color):
    im = Image.new("RGBA", (96, 64), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    # 地面阴影
    d.ellipse((8, 52, 88, 62), fill=(70, 58, 44, 70))
    # 木墙
    d.rectangle((10, 28, 86, 56), fill=wall, outline=trim)
    for x in range(14, 86, 10):
        d.line((x, 30, x, 54), fill=shade(wall, 0.88))
    # 屋顶
    d.polygon([(5, 30), (48, 5), (91, 30), (84, 34), (48, 12), (12, 34)], fill=roof)
    d.line((5, 30, 48, 5, 91, 30), fill=shade(roof, 0.72), width=1)
    # 门
    d.rectangle((39, 34, 57, 56), fill=door, outline=shade(door, 0.65))
    d.rectangle((43, 38, 53, 55), fill=shade(door, 1.22))
    d.line((48, 39, 48, 55), fill=shade(door, 0.65))
    # 窗
    d.rectangle((19, 36, 30, 46), fill=(246, 226, 154), outline=trim)
    d.line((24, 36, 24, 46), fill=trim)
    # 栅栏/食槽
    d.rectangle((66, 43, 84, 47), fill=pen_color, outline=trim)
    d.rectangle((69, 37, 81, 43), fill=pen_color, outline=trim)
    d.rectangle((68, 54, 70, 59), fill=trim)
    d.rectangle((80, 54, 82, 59), fill=trim)
    im.save(path)


def sheep():
    im = Image.new("RGBA", (48, 32), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    d.ellipse((5, 8, 34, 27), fill=(242, 238, 224), outline=(185, 176, 158))
    for cx, cy, r in [(9, 10, 7), (17, 7, 8), (27, 9, 8), (32, 15, 7), (8, 20, 7), (16, 24, 8), (27, 23, 8)]:
        d.ellipse((cx - r, cy - r, cx + r, cy + r), fill=(247, 243, 231), outline=(198, 188, 166))
    # 头
    d.rounded_rectangle((30, 8, 44, 22), radius=5, fill=(86, 75, 66), outline=(52, 45, 40))
    d.ellipse((35, 12, 39, 16), fill=(255, 255, 255))
    d.ellipse((36, 13, 38, 15), fill=(24, 22, 20))
    d.ellipse((31, 8, 35, 12), fill=(205, 190, 160))
    d.ellipse((40, 8, 44, 12), fill=(205, 190, 160))
    d.ellipse((40, 18, 43, 21), fill=(112, 96, 84))
    # 腿
    for x in [12, 24, 32]:
        d.rectangle((x, 26, x + 3, 31), fill=(102, 90, 78))
    d.ellipse((6, 27, 38, 32), fill=(70, 58, 44, 60))
    im.save(f"{OUT}/animal_sheep.png")


def pig():
    im = Image.new("RGBA", (48, 32), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    d.ellipse((5, 8, 36, 27), fill=(224, 147, 142), outline=(164, 97, 94))
    d.ellipse((27, 8, 44, 24), fill=(236, 162, 156), outline=(164, 97, 94))
    d.polygon([(28, 10), (32, 3), (36, 11)], fill=(196, 118, 113), outline=(150, 83, 80))
    d.ellipse((37, 13, 44, 20), fill=(242, 176, 170), outline=(164, 97, 94))
    d.ellipse((40, 15, 42, 17), fill=(120, 69, 66))
    d.ellipse((40, 19, 42, 21), fill=(120, 69, 66))
    d.ellipse((31, 12, 34, 15), fill=(50, 40, 38))
    for x in [9, 21, 31]:
        d.rectangle((x, 25, x + 4, 31), fill=(177, 105, 100))
    d.arc((1, 15, 7, 21), 90, 300, fill=(177, 105, 100))
    d.ellipse((5, 27, 39, 32), fill=(70, 58, 44, 60))
    im.save(f"{OUT}/animal_pig.png")


def icon_wool(d, box):
    x, y = box
    d.ellipse((x + 4, y + 9, x + 28, y + 27), fill=(238, 233, 218), outline=(180, 168, 146))
    for cx, cy in [(9, 13), (16, 9), (23, 13), (10, 22), (19, 24), (27, 20)]:
        d.ellipse((x + cx - 5, y + cy - 5, x + cx + 5, y + cy + 5), fill=(252, 248, 238), outline=(198, 188, 166))
    d.line((x + 5, y + 27, x + 28, y + 27), fill=(160, 146, 124))


def icon_meat(d, box, color, bone=True):
    x, y = box
    d.ellipse((x + 8, y + 10, x + 27, y + 25), fill=color, outline=shade(color, 0.68))
    d.ellipse((x + 14, y + 13, x + 22, y + 19), fill=shade(color, 1.18))
    if bone:
        d.rounded_rectangle((x + 4, y + 6, x + 10, y + 17), 2, fill=(240, 231, 205), outline=(180, 166, 136))


def icon_manure(d, box):
    x, y = box
    d.ellipse((x + 7, y + 15, x + 28, y + 28), fill=(92, 67, 45), outline=(60, 44, 30))
    d.ellipse((x + 12, y + 10, x + 25, y + 20), fill=(112, 83, 56), outline=(60, 44, 30))
    d.ellipse((x + 15, y + 7, x + 22, y + 13), fill=(130, 98, 66), outline=(60, 44, 30))


if __name__ == "__main__":
    building(f"{OUT}/building_sheep_pen.png", (125, 99, 58), (201, 178, 134), (116, 91, 57), (84, 61, 39), (156, 121, 78))
    building(f"{OUT}/building_pig_pen.png", (109, 102, 112), (194, 172, 143), (105, 88, 74), (79, 58, 48), (185, 125, 111))
    sheep()
    pig()
    icons = Image.open(f"{OUT}/item_icons.png").convert("RGBA")
    d = ImageDraw.Draw(icons)
    slots = [(50, (6, 6)), (51, (6, 6)), (52, (6, 6)), (53, (6, 6))]
    # 50 wool / 51 mutton / 52 pork / 53 manure
    for slot, (x, y) in slots:
        col = slot % 8
        row = slot // 8
        ox = col * 32 + 3
        oy = row * 32 + 3
        if slot == 50:
            icon_wool(d, (ox, oy))
        elif slot == 51:
            icon_meat(d, (ox, oy), (158, 92, 77))
        elif slot == 52:
            icon_meat(d, (ox, oy), (198, 121, 111))
        else:
            icon_manure(d, (ox, oy))
    icons.save(f"{OUT}/item_icons.png")
