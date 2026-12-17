#!/usr/bin/env python3
"""生成两套声望套装的行走贴图（16 帧真轮廓版）。

与 v1.2.0 的"从 player.png 重映射调色板"不同，这里是从零按像素坐标绘制，
所以两套装的剪影（帽形、身宽、下摆、手臂位置）和工装明显不同，远看即可分辨。

贴图规格必须与 art/player.png 对齐，否则 player.gd 的 hframes/vframes 与
FRAME_SEQ = [0, 1, 0, 3] 会错位：
  128×128，4×4 帧，每帧 32×32，帧序 = 方向 0..3 各 4 帧
  方向 0 正面 / 1 侧面（脸朝左，运行时靠 flip_h 出朝右）/ 2 侧面（脸朝右）/ 3 背面
  角色脚底在 y=29，头顶不低于 y=0

用法：python3 tools/art_generation/gen_reputation_outfits.py [--preview 输出前缀]
"""

import os
import sys

from PIL import Image

SIZE = 128
CELL = 32
COLS = 4
ROWS = 4

# 与 art/player.png 一致的肤色，避免两套服装之间"换了个人"
SKIN = (240, 200, 160)
SKIN_DARK = (214, 168, 128)
EYE = (58, 44, 34)

PALETTES = {
    # 乡间工匠：宽檐草帽 + 米白围裙，身体外廓 x8..23（比工装宽 2px），下摆到 y25
    "artisan": {
        "hat": (216, 192, 142),
        "hat_dark": (176, 150, 100),
        "hat_band": (150, 110, 72),
        "hair": (112, 86, 56),
        "cloth": (122, 138, 96),
        "cloth_dark": (94, 110, 74),
        "apron": (236, 228, 206),
        "apron_dark": (202, 192, 166),
        "belt": (138, 100, 66),
        "button": (188, 156, 108),
        "pants": (94, 74, 54),
        "shoe": (62, 46, 34),
    },
    # 庄园庆典：高礼帽 + 立领深绿外套 + 金纽扣，肩窄 14px、下摆外扩成 A 字
    "festival": {
        "hat": (52, 46, 42),
        "hat_dark": (30, 28, 26),
        "hat_band": (198, 164, 96),
        "hair": (70, 54, 40),
        "cloth": (40, 74, 50),
        "cloth_dark": (26, 52, 36),
        "apron": (242, 236, 214),  # 复用为衬衫 / 立领的奶油白
        "apron_dark": (216, 208, 184),
        "belt": (58, 44, 32),
        "button": (206, 170, 96),
        "pants": (50, 42, 36),
        "shoe": (26, 22, 19),
    },
}


def rect(px, x0, y0, x1, y1, color):
    """闭区间填充，越界自动裁掉。"""
    for y in range(y0, y1 + 1):
        if not 0 <= y < CELL:
            continue
        for x in range(x0, x1 + 1):
            if 0 <= x < CELL:
                px[x, y] = color


def legs(px, P, walk):
    """腿 + 鞋。沿用原图 player.png 的摆腿法：帧 0/2 站立、帧 1 外张、帧 3 并拢。"""
    pants, shoe = P["pants"], P["shoe"]
    if walk == 3:
        rect(px, 14, 25, 17, 28, pants)
        rect(px, 14, 29, 17, 29, shoe)
        return
    off = 1 if walk == 1 else 0
    for lx in (12 - off, 17 + off):
        rect(px, lx, 25, lx + 2, 28, pants)
        rect(px, lx, 29, lx + 2, 29, shoe)


def head_front(px, P):
    rect(px, 11, 7, 20, 8, SKIN)
    rect(px, 10, 9, 21, 12, SKIN)
    rect(px, 11, 13, 20, 13, SKIN_DARK)
    rect(px, 12, 10, 13, 11, EYE)
    rect(px, 17, 10, 18, 11, EYE)


def head_back(px, P):
    back = tuple(min(255, c + 18) for c in P["hair"])
    rect(px, 11, 7, 20, 8, back)
    rect(px, 10, 9, 21, 13, back)


def head_side(px, P, face_right):
    """侧面：脸 + 后脑头发，鼻子突出 2px。"""
    hair = P["hair"]
    if face_right:
        rect(px, 10, 7, 20, 13, hair)     # 先铺后脑
        rect(px, 16, 7, 20, 8, SKIN)
        rect(px, 15, 9, 20, 12, SKIN)
        rect(px, 17, 13, 20, 13, SKIN_DARK)
        rect(px, 21, 10, 21, 11, SKIN)    # 鼻子
        rect(px, 18, 10, 19, 11, EYE)
    else:
        rect(px, 10, 7, 20, 13, hair)
        rect(px, 10, 7, 14, 8, SKIN)
        rect(px, 10, 9, 15, 12, SKIN)
        rect(px, 10, 13, 13, 13, SKIN_DARK)
        rect(px, 9, 10, 9, 11, SKIN)      # 鼻子
        rect(px, 11, 10, 12, 11, EYE)


def hat_front(px, P, variant):
    if variant == "artisan":
        # 圆顶宽檐草帽：帽顶 4 行，帽檐 20px（工装 16px）
        rect(px, 12, 1, 19, 1, P["hat"])
        rect(px, 11, 2, 20, 2, P["hat"])
        rect(px, 10, 3, 21, 4, P["hat"])
        rect(px, 6, 5, 25, 5, P["hat"])
        rect(px, 6, 6, 25, 6, P["hat_dark"])
        rect(px, 11, 5, 20, 5, P["hat_band"])
    else:
        # 高礼帽：桶形到 y4，金帽带，16px 帽檐
        rect(px, 11, 0, 20, 0, P["hat"])
        rect(px, 10, 1, 21, 3, P["hat"])
        rect(px, 10, 4, 21, 4, P["hat_band"])
        rect(px, 8, 5, 23, 5, P["hat"])
        rect(px, 8, 6, 23, 6, P["hat_dark"])


def hat_side(px, P, variant):
    if variant == "artisan":
        rect(px, 12, 1, 19, 1, P["hat"])
        rect(px, 11, 2, 20, 2, P["hat"])
        rect(px, 10, 3, 21, 4, P["hat"])
        rect(px, 5, 5, 25, 5, P["hat"])   # 侧面帽檐前后更长
        rect(px, 5, 6, 25, 6, P["hat_dark"])
        rect(px, 11, 5, 20, 5, P["hat_band"])
    else:
        rect(px, 11, 0, 20, 0, P["hat"])
        rect(px, 10, 1, 21, 3, P["hat"])
        rect(px, 10, 4, 21, 4, P["hat_band"])
        rect(px, 8, 5, 23, 5, P["hat"])
        rect(px, 8, 6, 23, 6, P["hat_dark"])


def body_front(px, P, variant, walk):
    cloth, cloth_dark = P["cloth"], P["cloth_dark"]
    if variant == "artisan":
        rect(px, 8, 14, 23, 16, cloth)
        rect(px, 10, 17, 21, 24, P["apron"])
        rect(px, 8, 17, 9, 24, cloth)
        rect(px, 22, 17, 23, 24, cloth)
        rect(px, 8, 22, 9, 22, cloth_dark)           # 袖口
        rect(px, 22, 22, 23, 22, cloth_dark)
        rect(px, 10, 17, 21, 17, P["belt"])          # 腰带
        rect(px, 13, 20, 18, 21, P["apron_dark"])    # 围裙口袋
        rect(px, 10, 24, 21, 24, P["apron_dark"])    # 下摆描边
        rect(px, 8, 23, 9, 24, SKIN)                 # 手
        rect(px, 22, 23, 23, 24, SKIN)
    else:
        rect(px, 10, 13, 21, 13, P["apron"])         # 立领
        rect(px, 9, 14, 22, 23, cloth)
        rect(px, 13, 14, 18, 14, P["apron"])         # 衬衫 V 领（阶梯收窄）
        rect(px, 14, 15, 17, 15, P["apron"])
        rect(px, 15, 16, 16, 16, P["apron"])
        rect(px, 15, 18, 16, 19, P["button"])        # 上纽扣
        rect(px, 15, 21, 16, 22, P["button"])        # 下纽扣
        rect(px, 9, 23, 10, 23, SKIN)                # 手
        rect(px, 21, 23, 22, 23, SKIN)
        rect(px, 8, 24, 23, 24, cloth)               # 下摆外扩
        rect(px, 8, 24, 9, 24, cloth_dark)           # 只翻边，不画横杠
        rect(px, 22, 24, 23, 24, cloth_dark)


def body_side(px, P, variant, walk, face_right):
    cloth, cloth_dark = P["cloth"], P["cloth_dark"]
    if variant == "artisan":
        rect(px, 11, 14, 20, 16, cloth)
        rect(px, 10, 17, 21, 24, P["apron"])
        rect(px, 10, 17, 21, 17, P["belt"])
        rect(px, 10, 24, 21, 24, P["apron_dark"])
        if face_right:
            rect(px, 20, 18, 21, 21, cloth)
            rect(px, 20, 22, 21, 23, SKIN)
            rect(px, 10, 18, 11, 23, cloth_dark)
        else:
            rect(px, 10, 18, 11, 21, cloth)
            rect(px, 10, 22, 11, 23, SKIN)
            rect(px, 20, 18, 21, 23, cloth_dark)
    else:
        rect(px, 11, 13, 20, 13, P["apron"])         # 立领侧影
        rect(px, 11, 14, 20, 23, cloth)
        rect(px, 9, 24, 22, 24, cloth)               # 下摆外扩
        rect(px, 9, 24, 10, 24, cloth_dark)
        if face_right:
            rect(px, 20, 17, 21, 21, cloth_dark)
            rect(px, 20, 22, 21, 23, SKIN)
            rect(px, 16, 18, 17, 18, P["button"])
            rect(px, 16, 21, 17, 21, P["button"])
        else:
            rect(px, 10, 17, 11, 21, cloth_dark)
            rect(px, 10, 22, 11, 23, SKIN)
            rect(px, 14, 18, 15, 18, P["button"])
            rect(px, 14, 21, 15, 21, P["button"])


def body_back(px, P, variant, walk):
    cloth, cloth_dark = P["cloth"], P["cloth_dark"]
    if variant == "artisan":
        rect(px, 8, 14, 23, 16, cloth)
        rect(px, 10, 17, 21, 24, P["apron"])         # 围裙背面
        rect(px, 8, 17, 9, 24, cloth)
        rect(px, 22, 17, 23, 24, cloth)
        rect(px, 10, 18, 21, 18, P["belt"])          # 背后束带
        rect(px, 15, 19, 16, 21, P["belt"])          # 打结
        rect(px, 8, 23, 9, 24, SKIN)
        rect(px, 22, 23, 23, 24, SKIN)
    else:
        rect(px, 9, 13, 22, 13, P["apron"])          # 立领后缘
        rect(px, 9, 14, 22, 23, cloth)
        rect(px, 15, 15, 16, 22, cloth_dark)         # 开衩
        rect(px, 9, 23, 10, 23, SKIN)
        rect(px, 21, 23, 22, 23, SKIN)
        rect(px, 8, 24, 23, 24, cloth)
        rect(px, 8, 24, 9, 24, cloth_dark)
        rect(px, 22, 24, 23, 24, cloth_dark)


def draw_frame(variant, direction, walk):
    P = PALETTES[variant]
    img = Image.new("RGBA", (CELL, CELL), (0, 0, 0, 0))
    px = img.load()
    if direction == 0:
        hat_front(px, P, variant)
        head_front(px, P)
        body_front(px, P, variant, walk)
        legs(px, P, walk)
    elif direction == 3:
        hat_front(px, P, variant)
        head_back(px, P)
        body_back(px, P, variant, walk)
        legs(px, P, walk)
    else:
        face_right = direction == 2
        hat_side(px, P, variant)
        head_side(px, P, face_right)
        body_side(px, P, variant, walk, face_right)
        legs(px, P, walk)
    return img


def build_sheet(variant):
    sheet = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    walks = [0, 1, 0, 3]  # 与 player.gd 的 FRAME_SEQ 一致
    for direction in range(ROWS):
        for i, walk in enumerate(walks):
            sheet.paste(draw_frame(variant, direction, walk), (i * CELL, direction * CELL))
    return sheet


# ============================================================
# v1.29.0：可组合图层
# 把两套整装拆成 5 个部位图层（帽子 / 上装 / 围裙·内搭 / 下装 / 鞋）
# + 一张中性底模（头 / 手臂 / 素色内衣 / 素裤 / 赤脚），
# 每个文件仍是 128×128（4×4 帧），与整装贴图同一帧序。
# ============================================================
LAYERS = ["hat", "top", "apron", "bottom", "shoes"]

UNDER = (224, 216, 198)
UNDER_DARK = (198, 190, 172)
BASE_PANTS = (150, 140, 122)
BASE_FOOT = SKIN
BASE_HAIR = PALETTES["artisan"]["hair"]


def _new_cell():
    img = Image.new("RGBA", (CELL, CELL), (0, 0, 0, 0))
    return img, img.load()


def draw_base_cell(direction):
    """中性底模：同一颗头 + 素色内衣 + 素裤 + 赤脚；不含帽子/外套/围裙/鞋。"""
    img, px = _new_cell()
    if direction == 0:
        head_front(px, {"hair": BASE_HAIR})
    elif direction == 3:
        head_back(px, {"hair": BASE_HAIR})
    else:
        head_side(px, {"hair": BASE_HAIR}, direction == 2)
    # 素色内衣 + 手臂（正面/背面）
    if direction in (0, 3):
        rect(px, 11, 14, 20, 24, UNDER)
        rect(px, 11, 24, 20, 24, UNDER_DARK)
        rect(px, 9, 17, 10, 24, SKIN)
        rect(px, 21, 17, 22, 24, SKIN)
    else:
        rect(px, 12, 14, 19, 24, UNDER)
        rect(px, 12, 24, 19, 24, UNDER_DARK)
        if direction == 2:
            rect(px, 20, 17, 21, 23, SKIN)
        else:
            rect(px, 10, 17, 11, 23, SKIN)
    return img, px


def draw_base_cell_full(direction, walk):
    img, px = draw_base_cell(direction)
    if walk == 3:
        rect(px, 14, 25, 17, 28, BASE_PANTS)
        rect(px, 14, 29, 17, 29, BASE_FOOT)
    else:
        off = 1 if walk == 1 else 0
        for lx in (12 - off, 17 + off):
            rect(px, lx, 25, lx + 2, 28, BASE_PANTS)
            rect(px, lx, 29, lx + 2, 29, BASE_FOOT)
    return img


def draw_layer_cell(variant, layer, direction, walk):
    P = PALETTES[variant]
    img, px = _new_cell()
    cloth, cloth_dark = P["cloth"], P["cloth_dark"]
    if layer == "hat":
        if direction in (0, 3):
            hat_front(px, P, variant)
        else:
            hat_side(px, P, variant)
        return img
    if layer == "bottom":
        if walk == 3:
            rect(px, 14, 25, 17, 28, P["pants"])
        else:
            off = 1 if walk == 1 else 0
            for lx in (12 - off, 17 + off):
                rect(px, lx, 25, lx + 2, 28, P["pants"])
        return img
    if layer == "shoes":
        if walk == 3:
            rect(px, 14, 29, 17, 29, P["shoe"])
        else:
            off = 1 if walk == 1 else 0
            for lx in (12 - off, 17 + off):
                rect(px, lx, 29, lx + 2, 29, P["shoe"])
        return img
    if layer == "top":
        if variant == "artisan":
            if direction == 0:
                rect(px, 8, 14, 23, 16, cloth)
                rect(px, 10, 17, 21, 24, cloth)
                rect(px, 8, 17, 9, 24, cloth)
                rect(px, 22, 17, 23, 24, cloth)
                rect(px, 8, 22, 9, 22, cloth_dark)
                rect(px, 22, 22, 23, 22, cloth_dark)
                rect(px, 8, 23, 9, 24, SKIN)
                rect(px, 22, 23, 23, 24, SKIN)
            elif direction == 3:
                rect(px, 8, 14, 23, 16, cloth)
                rect(px, 10, 17, 21, 24, cloth)
                rect(px, 8, 17, 9, 24, cloth)
                rect(px, 22, 17, 23, 24, cloth)
                rect(px, 8, 23, 9, 24, SKIN)
                rect(px, 22, 23, 23, 24, SKIN)
            else:
                rect(px, 11, 14, 20, 24, cloth)
                if direction == 2:
                    rect(px, 20, 18, 21, 21, cloth)
                    rect(px, 20, 22, 21, 23, SKIN)
                    rect(px, 10, 18, 11, 23, cloth_dark)
                else:
                    rect(px, 10, 18, 11, 21, cloth)
                    rect(px, 10, 22, 11, 23, SKIN)
                    rect(px, 20, 18, 21, 23, cloth_dark)
        else:
            if direction == 0:
                rect(px, 9, 14, 22, 23, cloth)
                rect(px, 8, 24, 23, 24, cloth)
                rect(px, 8, 24, 9, 24, cloth_dark)
                rect(px, 22, 24, 23, 24, cloth_dark)
                rect(px, 15, 18, 16, 19, P["button"])
                rect(px, 15, 21, 16, 22, P["button"])
                rect(px, 9, 23, 10, 23, SKIN)
                rect(px, 21, 23, 22, 23, SKIN)
            elif direction == 3:
                rect(px, 9, 14, 22, 23, cloth)
                rect(px, 15, 15, 16, 22, cloth_dark)
                rect(px, 9, 23, 10, 23, SKIN)
                rect(px, 21, 23, 22, 23, SKIN)
                rect(px, 8, 24, 23, 24, cloth)
                rect(px, 8, 24, 9, 24, cloth_dark)
                rect(px, 22, 24, 23, 24, cloth_dark)
            else:
                rect(px, 11, 14, 20, 24, cloth)
                rect(px, 9, 24, 22, 24, cloth)
                rect(px, 9, 24, 10, 24, cloth_dark)
                rect(px, 21, 24, 22, 24, cloth_dark)
                if direction == 2:
                    rect(px, 20, 17, 21, 21, cloth_dark)
                    rect(px, 20, 22, 21, 23, SKIN)
                    rect(px, 16, 18, 17, 18, P["button"])
                    rect(px, 16, 21, 17, 21, P["button"])
                else:
                    rect(px, 10, 17, 11, 21, cloth_dark)
                    rect(px, 10, 22, 11, 23, SKIN)
                    rect(px, 14, 18, 15, 18, P["button"])
                    rect(px, 14, 21, 15, 21, P["button"])
        return img
    if layer == "apron":
        if variant == "artisan":
            if direction == 0:
                rect(px, 10, 17, 21, 24, P["apron"])
                rect(px, 10, 17, 21, 17, P["belt"])
                rect(px, 13, 20, 18, 21, P["apron_dark"])
                rect(px, 10, 24, 21, 24, P["apron_dark"])
            elif direction == 3:
                rect(px, 10, 17, 21, 24, P["apron"])
                rect(px, 10, 18, 21, 18, P["belt"])
                rect(px, 15, 19, 16, 21, P["belt"])
            else:
                # 侧面：围裙只占躯干中段，两侧手臂留给上装图层
                rect(px, 12, 17, 19, 24, P["apron"])
                rect(px, 12, 17, 19, 17, P["belt"])
                rect(px, 12, 24, 19, 24, P["apron_dark"])
        else:
            # 庆典套的“围裙/内搭”层 = 奶油白立领 + 衬衫 V 领
            if direction == 0:
                rect(px, 10, 13, 21, 13, P["apron"])
                rect(px, 13, 14, 18, 14, P["apron"])
                rect(px, 14, 15, 17, 15, P["apron"])
                rect(px, 15, 16, 16, 16, P["apron"])
            elif direction == 3:
                rect(px, 9, 13, 22, 13, P["apron"])
            else:
                rect(px, 11, 13, 20, 13, P["apron"])
        return img
    return img


def build_layer_sheet(variant, layer):
    sheet = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    walks = [0, 1, 0, 3]
    for direction in range(ROWS):
        for i, walk in enumerate(walks):
            if layer == "base":
                cell = draw_base_cell_full(direction, walk)
            else:
                cell = draw_layer_cell(variant, layer, direction, walk)
            sheet.paste(cell, (i * CELL, direction * CELL))
    return sheet


def composite_sheet(variant, layers):
    """按 底模→下装→鞋→上装→围裙/内搭→帽子 顺序叠出一张 4×4 图（用于目视复核）。"""
    order = ["bottom", "shoes", "top", "apron", "hat"]
    sheet = build_layer_sheet(variant or "artisan", "base").copy()
    for layer in order:
        src_variant = (layers or {}).get(layer, variant)
        if not src_variant:
            continue
        sheet.alpha_composite(build_layer_sheet(src_variant, layer))
    return sheet


def preview_layers(prefix):
    """放大的拼合对照：整装 vs 图层合成 vs 混搭（工匠帽+庆典上装/内搭/下装/鞋）。"""
    base = Image.open(os.path.join(os.path.dirname(__file__), "..", "..", "art", "player.png")).convert("RGBA")
    artisan_full = Image.open(os.path.join(os.path.dirname(__file__), "..", "..", "art", "player_artisan.png")).convert("RGBA")
    festival_full = Image.open(os.path.join(os.path.dirname(__file__), "..", "..", "art", "player_festival.png")).convert("RGBA")
    artisan_layers = composite_sheet("artisan", None)
    festival_layers = composite_sheet("festival", None)
    mix = composite_sheet("festival", {"hat": "artisan"})
    sheets = [("work", base), ("artisan_full", artisan_full), ("artisan_layers", artisan_layers),
              ("festival_full", festival_full), ("festival_layers", festival_layers), ("mix", mix)]
    gap = 8
    w = len(sheets) * SIZE + (len(sheets) - 1) * gap
    canvas = Image.new("RGBA", (w, SIZE), (250, 246, 238, 255))
    for i, (_, img) in enumerate(sheets):
        canvas.paste(img, (i * (SIZE + gap), 0), img)
    canvas.resize((w * 2, SIZE * 2), Image.NEAREST).save(prefix + "_layers.png")
    print("图层预览已写入", prefix + "_layers.png")


def preview(prefix):
    """8× 放大的对比图：工装 / 工匠 / 庆典，每列 4 行 = 4 方向。"""
    base = Image.open(os.path.join(os.path.dirname(__file__), "..", "..", "art", "player.png")).convert("RGBA")
    sheets = [("work", base)]
    for v in ("artisan", "festival"):
        sheets.append((v, build_sheet(v)))
    gap = 8
    w = len(sheets) * SIZE + (len(sheets) - 1) * gap
    canvas = Image.new("RGBA", (w, SIZE), (250, 246, 238, 255))
    for i, (_, img) in enumerate(sheets):
        canvas.paste(img, (i * (SIZE + gap), 0), img)
    canvas.resize((w * 2, SIZE * 2), Image.NEAREST).save(prefix + "_sheet.png")
    print("预览已写入", prefix + "_sheet.png")


def main():
    root = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
    for variant in ("artisan", "festival"):
        out = os.path.join(root, "art", "player_%s.png" % variant)
        build_sheet(variant).save(out)
        print("写入", out)
    # v1.29.0 图层与底模
    base_out = os.path.join(root, "art", "player_layer_base.png")
    build_layer_sheet("artisan", "base").save(base_out)
    print("写入", base_out)
    for variant in ("artisan", "festival"):
        for layer in LAYERS:
            out = os.path.join(root, "art", "outfit_%s_%s.png" % (variant, layer))
            build_layer_sheet(variant, layer).save(out)
            print("写入", out)
    if "--preview" in sys.argv:
        idx = sys.argv.index("--preview")
        prefix = sys.argv[idx + 1] if len(sys.argv) > idx + 1 else "/tmp/outfits"
        preview(prefix)
        preview_layers(prefix)


if __name__ == "__main__":
    main()