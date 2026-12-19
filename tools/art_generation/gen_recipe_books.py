#!/usr/bin/env python3
"""v1.57.0：给五本手抄配方书画 32×32 背包图标，并写进 art/item_icons.json。

书是买下就进背包的实物，背包里得有自己的封面。图集 256×896（8×28 格）里
第 17 行 0–4 列本来就是空的，直接用，不改图集尺寸，也就不动任何既有坐标。

用法：python3 tools/art_generation/gen_recipe_books.py
"""
from __future__ import annotations

import json
from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[2]
ATLAS = ROOT / "art" / "item_icons.png"
MANIFEST = ROOT / "art" / "item_icons.json"
CELL = 32
ROW = 17

# id -> (封面色, 书脊色, 书签色, 页边色)
BOOKS = {
    "book_counter_stove": ((168, 74, 58), (120, 44, 34), (236, 214, 168), (243, 233, 208)),
    "book_oven": ((196, 126, 54), (140, 82, 28), (250, 232, 190), (245, 236, 214)),
    "book_kettle_teapot": ((74, 116, 138), (46, 78, 96), (226, 234, 236), (240, 240, 236)),
    "book_fruit_herb": ((96, 138, 82), (60, 96, 52), (232, 238, 198), (242, 244, 226)),
    "book_cask_notes": ((122, 92, 62), (84, 60, 38), (208, 172, 116), (238, 226, 200)),
}


def draw_book(draw: ImageDraw.ImageDraw, ox: int, oy: int, palette) -> None:
    cover, spine, ribbon, pages = palette
    # 页口：右侧露一点纸边
    draw.rectangle([ox + 7, oy + 4, ox + 27, oy + 27], fill=pages + (255,))
    # 封面
    draw.rectangle([ox + 4, oy + 3, ox + 26, oy + 27], fill=cover + (255,))
    # 书脊（左侧深色，带两道压线）
    draw.rectangle([ox + 4, oy + 3, ox + 8, oy + 27], fill=spine + (255,))
    draw.line([(ox + 6, oy + 6), (ox + 6, oy + 24)], fill=(0, 0, 0, 70))
    # 封面上的标题条：三道浅线，远看就是一本书
    draw.rectangle([ox + 11, oy + 8, ox + 23, oy + 10], fill=(0, 0, 0, 60))
    draw.line([(ox + 11, oy + 14), (ox + 22, oy + 14)], fill=pages + (230,))
    draw.line([(ox + 11, oy + 17), (ox + 20, oy + 17)], fill=pages + (200,))
    draw.line([(ox + 11, oy + 20), (ox + 21, oy + 20)], fill=pages + (170,))
    # 书签带
    draw.rectangle([ox + 19, oy + 3, ox + 21, oy + 9], fill=ribbon + (255,))
    # 底边阴影
    draw.line([(ox + 5, oy + 28), (ox + 26, oy + 28)], fill=(0, 0, 0, 90))


def main() -> None:
    atlas = Image.open(ATLAS).convert("RGBA")
    man = json.loads(MANIFEST.read_text(encoding="utf-8"))
    draw = ImageDraw.Draw(atlas)
    for col, (book_id, palette) in enumerate(BOOKS.items()):
        ox, oy = col * CELL, ROW * CELL
        draw.rectangle([ox, oy, ox + CELL - 1, oy + CELL - 1], fill=(0, 0, 0, 0))
        draw_book(draw, ox, oy, palette)
        man[book_id] = [ox, oy]
        print(f"{book_id} -> [{ox}, {oy}]")
    atlas.save(ATLAS)
    MANIFEST.write_text(json.dumps(man, ensure_ascii=False, separators=(",", ":")) + "\n", encoding="utf-8")
    print(f"图标 {len(BOOKS)} 张，图集 {atlas.size[0]}×{atlas.size[1]}，清单 {len(man)} 条")


if __name__ == "__main__":
    main()