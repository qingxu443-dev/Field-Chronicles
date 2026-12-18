#!/usr/bin/env python3
"""旧书摊贴图（64×64）：一张旧木桌 + 一摞书 + 帆布遮阳篷。
用于村镇广场边的「麦穗与墨」旧书摊（2×2 格）。
"""
from PIL import Image, ImageDraw

W = H = 64
WOOD = (120, 82, 52, 255)
WOOD_D = (92, 62, 38, 255)
WOOD_L = (154, 112, 74, 255)
CLOTH = (198, 168, 122, 255)
CLOTH_D = (168, 138, 96, 255)
PAPER = (246, 238, 218, 255)
PAPER_D = (220, 208, 182, 255)
BOOK_A = (140, 70, 62, 255)
BOOK_B = (70, 96, 118, 255)
BOOK_C = (96, 118, 76, 255)


def rect(d, x, y, w, h, c):
    d.rectangle([x, y, x + w - 1, y + h - 1], fill=c)


def main() -> Image.Image:
    img = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    # 遮阳篷（条纹帆布）
    rect(d, 4, 8, 56, 12, CLOTH)
    for x in range(4, 60, 8):
        rect(d, x, 8, 4, 12, CLOTH_D)
    rect(d, 4, 20, 56, 2, CLOTH_D)
    # 支杆
    rect(d, 6, 20, 2, 16, WOOD_D)
    rect(d, 56, 20, 2, 16, WOOD_D)
    # 桌面
    rect(d, 8, 36, 48, 6, WOOD)
    rect(d, 8, 36, 48, 2, WOOD_L)
    # 桌腿
    rect(d, 11, 42, 3, 14, WOOD_D)
    rect(d, 50, 42, 3, 14, WOOD_D)
    # 桌面上的书（三种封面色，斜着摞）
    rect(d, 12, 30, 16, 6, BOOK_A)
    rect(d, 13, 31, 14, 2, (168, 96, 86, 255))
    rect(d, 14, 26, 14, 5, BOOK_B)
    rect(d, 15, 27, 12, 1, (96, 124, 146, 255))
    rect(d, 30, 28, 18, 8, PAPER)
    rect(d, 31, 29, 16, 1, PAPER_D)
    rect(d, 31, 31, 16, 1, PAPER_D)
    rect(d, 31, 33, 16, 1, PAPER_D)
    rect(d, 48, 32, 8, 4, BOOK_C)
    # 地上的一摞书
    rect(d, 12, 52, 12, 3, BOOK_B)
    rect(d, 13, 55, 12, 3, BOOK_A)
    rect(d, 13, 58, 10, 2, PAPER)
    return img


if __name__ == "__main__":
    main().save("art/building_book_stall.png")
    print("wrote art/building_book_stall.png")