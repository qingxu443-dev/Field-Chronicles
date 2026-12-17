#!/usr/bin/env python3
"""v1.39.0 小馆客流表现：三名进店顾客的 32×32 独立贴图。

沿用 P6 村镇 NPC 的 32×32 像素布局（脚底半透明接地影、正面站姿），
让炉边小馆营业时段沿炉边巷走近门口、进店淡出的顾客不再借用常驻 NPC 立绘。
输出：res://art/npc_customer_a.png / npc_customer_b.png / npc_customer_c.png

用法：python3 tools/art_generation/gen_shop_customers.py
"""
from PIL import Image
import os
import gen_town_npcs as base

OUT = base.OUT
S = base.S
SKIN = base.SKIN
SKIN_SH = base.SKIN_SH
EYE = base.EYE


def save(im, name):
    path = os.path.join(OUT, name)
    im.save(path)
    print("wrote", path)


def customer_a():
    """农家姑娘：栗色双辫 + 墨绿披肩 + 奶油围裙，左手挎篮。"""
    im = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    base.shadow(im)
    hair = (104, 66, 42, 255)
    hair_hi = (136, 92, 58, 255)
    shawl = (72, 110, 78, 255)
    dress = (194, 158, 112, 255)
    apron = (242, 232, 210, 255)
    base.legs(im, (82, 66, 52, 255))
    base.arms(im, dress, sleeve_cuff=shawl)
    base.rect(im, 10, 14, 21, 25, dress)
    base.rect(im, 10, 14, 21, 17, shawl)
    base.rect(im, 12, 18, 19, 25, apron)
    base.rect(im, 13, 21, 18, 22, (218, 200, 170, 255))
    # 双辫
    base.rect(im, 9, 8, 10, 17, hair)
    base.rect(im, 21, 8, 22, 17, hair)
    base.rect(im, 9, 17, 10, 18, hair_hi)
    base.rect(im, 21, 17, 22, 18, hair_hi)
    # 头
    base.rect(im, 11, 3, 20, 5, hair)
    base.rect(im, 12, 6, 19, 12, SKIN)
    base.rect(im, 12, 13, 19, 13, SKIN_SH)
    base.rect(im, 14, 8, 15, 9, EYE)
    base.rect(im, 18, 8, 19, 9, EYE)
    base.rect(im, 15, 11, 16, 11, (190, 112, 96, 255))
    base.rect(im, 13, 4, 16, 4, hair_hi)
    # 挎篮
    base.rect(im, 21, 20, 26, 24, (172, 128, 82, 255))
    base.rect(im, 22, 19, 25, 19, (204, 164, 108, 255))
    base.rect(im, 22, 21, 25, 23, (198, 156, 102, 255))
    save(im, "npc_customer_a.png")


def customer_b():
    """赶集青年：深蓝短檐帽 + 砖红围巾 + 灰蓝短衫，手里拿着纸包。"""
    im = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    base.shadow(im)
    hair = (58, 44, 34, 255)
    cap = (54, 74, 96, 255)
    shirt = (118, 134, 146, 255)
    scarf = (168, 78, 62, 255)
    base.legs(im, (58, 62, 72, 255))
    base.arms(im, shirt, sleeve_cuff=(148, 160, 168, 255))
    base.rect(im, 10, 14, 21, 24, shirt)
    base.rect(im, 10, 14, 21, 16, scarf)
    base.rect(im, 15, 17, 16, 24, (100, 116, 128, 255))
    # 纸包
    base.rect(im, 20, 21, 25, 24, (228, 212, 178, 255))
    base.rect(im, 21, 20, 24, 20, (176, 130, 88, 255))
    base.rect(im, 22, 22, 23, 23, (150, 110, 74, 255))
    # 头
    base.rect(im, 11, 3, 20, 4, cap)
    base.rect(im, 10, 5, 21, 6, cap)
    base.rect(im, 22, 5, 23, 5, cap)
    base.rect(im, 10, 6, 11, 10, hair)
    base.rect(im, 20, 6, 21, 10, hair)
    base.rect(im, 12, 6, 19, 12, SKIN)
    base.rect(im, 12, 12, 19, 12, SKIN_SH)
    base.rect(im, 14, 8, 15, 9, EYE)
    base.rect(im, 18, 8, 19, 9, EYE)
    base.rect(im, 15, 11, 16, 11, (182, 132, 112, 255))
    base.rect(im, 11, 3, 14, 3, (78, 100, 124, 255))
    save(im, "npc_customer_b.png")


def customer_c():
    """邻里阿婆：银灰发髻 + 紫褐披肩 + 深灰长裙，右手提着小布包。"""
    im = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    base.shadow(im)
    hair = (188, 184, 178, 255)
    hair_hi = (220, 216, 208, 255)
    shawl = (112, 82, 104, 255)
    dress = (92, 90, 98, 255)
    base.legs(im, (64, 60, 66, 255))
    base.arms(im, dress, sleeve_cuff=shawl)
    base.rect(im, 10, 14, 21, 25, dress)
    base.rect(im, 10, 14, 21, 18, shawl)
    base.rect(im, 13, 19, 18, 25, (112, 108, 116, 255))
    # 发髻
    base.rect(im, 13, 1, 18, 2, hair)
    base.rect(im, 14, 0, 17, 0, hair_hi)
    base.rect(im, 10, 5, 21, 10, hair)
    base.rect(im, 12, 7, 19, 12, SKIN)
    base.rect(im, 12, 13, 19, 13, SKIN_SH)
    base.rect(im, 14, 8, 15, 9, EYE)
    base.rect(im, 18, 8, 19, 9, EYE)
    base.rect(im, 15, 11, 16, 11, (186, 124, 110, 255))
    base.rect(im, 13, 5, 17, 5, hair_hi)
    # 布包
    base.rect(im, 5, 21, 9, 24, (132, 100, 82, 255))
    base.rect(im, 6, 20, 8, 20, (166, 132, 108, 255))
    save(im, "npc_customer_c.png")


if __name__ == "__main__":
    os.makedirs(OUT, exist_ok=True)
    customer_a()
    customer_b()
    customer_c()
