#!/usr/bin/env python3
"""P6 正式美术补完：Alderbrook 三名常驻 NPC 的专属 32×32 立绘（2026-12-17）。

为什么单独出这三张：
  - 此前埃莉诺 / 迈尔斯 / 托马斯复用许禾、父亲、工匠的立绘，再用 modulate 染色区分，
    代码里自己都标了「临时外观，不冒充原创美术」；
  - town_world 读图集时又把像素坐标乘了一次 T，导致区域落在图集外，NPC 实际上画不出来。
本轮给三人各画一张 32×32 的独立贴图（与图集 NPC 帧同布局，脚底同样带半透明接地影），
  输出到 res://art/npc_eleanor.png / npc_miles.png / npc_thomas.png，由 town_world 直接加载。

用法：python3 tools/art_generation/gen_town_npcs.py
"""
from PIL import Image
import os

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
OUT = os.path.join(ROOT, "art")
S = 32

SKIN = (240, 200, 160, 255)
SKIN_SH = (214, 170, 130, 255)
EYE = (58, 42, 30, 255)
SHADOW = (38, 26, 18, 58)
SHOE = (58, 42, 30, 255)
PANTS = (74, 56, 42, 255)


def px(im, x, y, c):
    if 0 <= x < S and 0 <= y < S:
        im.putpixel((x, y), c)


def rect(im, x0, y0, x1, y1, c):
    for y in range(y0, y1 + 1):
        for x in range(x0, x1 + 1):
            px(im, x, y, c)


def shadow(im):
    # 与原图集 NPC 帧一致的接地影（半透明，脚下一圈）
    for x0, x1, y in ((7, 8, 24), (23, 24, 24), (5, 10, 25), (21, 26, 25),
                      (5, 10, 26), (21, 26, 26), (7, 10, 27), (21, 24, 27),
                      (10, 11, 28), (20, 21, 28)):
        for x in range(x0, x1 + 1):
            px(im, x, y, SHADOW)


def legs(im, pants):
    # 裤腿 + 鞋（与图集同位置）
    rect(im, 11, 25, 13, 27, pants)
    rect(im, 18, 25, 20, 27, pants)
    rect(im, 11, 28, 13, 29, SHOE)
    rect(im, 18, 28, 20, 29, SHOE)
    rect(im, 12, 25, 12, 27, tuple(min(255, c + 16) for c in pants[:3]) + (255,))
    rect(im, 19, 25, 19, 27, tuple(min(255, c + 16) for c in pants[:3]) + (255,))


def arms(im, cloth, sleeve_cuff=None):
    # 两侧袖子 + 露出的手
    rect(im, 7, 14, 9, 20, cloth)
    rect(im, 22, 14, 24, 20, cloth)
    rect(im, 7, 21, 9, 23, cloth)
    rect(im, 22, 21, 24, 23, cloth)
    rect(im, 7, 24, 9, 24, SKIN)
    rect(im, 22, 24, 24, 24, SKIN)
    rect(im, 8, 14, 8, 20, tuple(min(255, c + 14) for c in cloth[:3]) + (255,))
    if sleeve_cuff:
        rect(im, 7, 22, 9, 23, sleeve_cuff)
        rect(im, 22, 22, 24, 23, sleeve_cuff)


def head_base(im, hair):
    # 头型：与原 npc 帧同尺寸，脸 + 两只眼睛
    rect(im, 11, 3, 20, 4, hair)
    rect(im, 10, 5, 21, 11, hair)
    rect(im, 12, 7, 19, 12, SKIN)
    rect(im, 12, 13, 19, 13, SKIN_SH)
    rect(im, 14, 8, 15, 9, EYE)
    rect(im, 18, 8, 19, 9, EYE)


def save(im, name):
    path = os.path.join(OUT, name)
    im.save(path)
    print("wrote", path)


def eleanor():
    """埃莉诺·惠特克：市场协调员。赭红短发 + 酒红短外套 + 奶油白衬领，手拿账本。"""
    im = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    shadow(im)
    hair = (138, 74, 48, 255)
    hair_hi = (168, 98, 66, 255)
    coat = (116, 66, 76, 255)
    blouse = (242, 230, 206, 255)
    legs(im, (64, 52, 48, 255))
    arms(im, coat)
    rect(im, 10, 14, 21, 24, coat)
    rect(im, 12, 14, 19, 21, blouse)
    rect(im, 12, 15, 19, 15, (214, 198, 170, 255))
    rect(im, 10, 14, 11, 24, coat)
    rect(im, 20, 14, 21, 24, coat)
    # 手拿账本（右臂前）
    rect(im, 21, 21, 25, 24, (232, 214, 176, 255))
    rect(im, 21, 21, 25, 21, (150, 110, 74, 255))
    rect(im, 23, 22, 24, 23, (150, 110, 74, 255))
    rect(im, 22, 24, 24, 24, SKIN)
    # 短发：齐耳，发尾略外翘
    rect(im, 11, 3, 20, 4, hair)
    rect(im, 10, 5, 21, 12, hair)
    rect(im, 10, 12, 11, 15, hair)
    rect(im, 20, 12, 21, 15, hair)
    rect(im, 12, 12, 19, 12, SKIN_SH)
    rect(im, 12, 7, 19, 11, SKIN)
    rect(im, 14, 8, 15, 9, EYE)
    rect(im, 18, 8, 19, 9, EYE)
    rect(im, 15, 11, 16, 11, (198, 118, 100, 255))  # 唇色
    rect(im, 13, 4, 17, 4, hair_hi)
    # 小发夹
    rect(im, 18, 6, 19, 6, (226, 190, 110, 255))
    save(im, "npc_eleanor.png")


def thomas():
    """托马斯·班尼特：杂货铺老板。花白鬓角 + 灰胡须 + 扁帽，深青衬衫外罩米色围裙。"""
    im = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    shadow(im)
    hair = (156, 150, 142, 255)
    cap = (104, 82, 60, 255)
    shirt = (72, 96, 108, 255)
    apron = (214, 196, 160, 255)
    legs(im, (60, 50, 44, 255))
    arms(im, shirt, sleeve_cuff=(186, 170, 140, 255))
    rect(im, 10, 14, 21, 24, shirt)
    rect(im, 12, 15, 19, 24, apron)
    rect(im, 12, 15, 19, 15, (186, 166, 130, 255))
    rect(im, 10, 14, 11, 24, shirt)
    rect(im, 20, 14, 21, 24, shirt)
    # 围裙口袋
    rect(im, 13, 20, 18, 22, (196, 176, 140, 255))
    rect(im, 14, 18, 17, 18, (176, 156, 122, 255))
    # 头：扁帽 + 鬓角 + 胡须
    rect(im, 10, 2, 21, 4, cap)
    rect(im, 12, 1, 19, 1, cap)
    rect(im, 9, 5, 10, 10, hair)
    rect(im, 21, 5, 22, 10, hair)
    rect(im, 12, 6, 19, 11, SKIN)
    rect(im, 12, 5, 19, 5, cap)
    rect(im, 14, 8, 15, 9, EYE)
    rect(im, 18, 8, 19, 9, EYE)
    rect(im, 13, 10, 18, 12, hair)      # 八字胡 + 短须
    rect(im, 14, 12, 17, 14, hair)
    rect(im, 15, 11, 16, 11, SKIN)
    save(im, "npc_thomas.png")


def miles():
    """迈尔斯·哈珀：行情员。深蓝短檐帽 + 赭黄马甲 + 白衬衫，腋下夹行情本。"""
    im = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    shadow(im)
    hair = (52, 56, 72, 255)
    cap = (68, 56, 48, 255)
    vest = (184, 138, 58, 255)
    shirt = (238, 230, 214, 255)
    legs(im, (52, 56, 72, 255))
    arms(im, shirt)
    rect(im, 10, 14, 21, 24, shirt)
    rect(im, 11, 14, 12, 24, vest)
    rect(im, 19, 14, 20, 24, vest)
    rect(im, 13, 16, 18, 16, vest)
    rect(im, 14, 14, 17, 15, shirt)  # 领口
    rect(im, 15, 17, 16, 23, vest)
    rect(im, 13, 18, 13, 18, (120, 92, 44, 255))  # 纽扣
    rect(im, 18, 20, 18, 20, (120, 92, 44, 255))
    # 腋下夹的行情本
    rect(im, 20, 19, 24, 24, (90, 70, 54, 255))
    rect(im, 21, 20, 23, 22, (230, 218, 190, 255))
    rect(im, 22, 20, 22, 22, (150, 120, 92, 255))
    rect(im, 21, 24, 23, 24, SKIN)
    # 头：短檐帽 + 深蓝鬓角
    rect(im, 11, 3, 20, 4, cap)
    rect(im, 10, 5, 21, 6, cap)
    rect(im, 22, 5, 23, 5, cap)  # 帽檐
    rect(im, 10, 6, 11, 11, hair)
    rect(im, 20, 6, 21, 11, hair)
    rect(im, 12, 6, 19, 12, SKIN)
    rect(im, 14, 8, 15, 9, EYE)
    rect(im, 18, 8, 19, 9, EYE)
    rect(im, 15, 11, 16, 11, (198, 150, 120, 255))
    rect(im, 11, 3, 14, 3, (86, 72, 60, 255))
    save(im, "npc_miles.png")


if __name__ == "__main__":
    os.makedirs(OUT, exist_ok=True)
    eleanor()
    thomas()
    miles()
