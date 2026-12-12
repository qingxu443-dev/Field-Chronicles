#!/usr/bin/env python3
"""生成美术素材文档：素材总览图（contact sheet）+ 映射清单 + 授权摘要。

只读取本地 assets/packs（不入库、不打包）与 art/ 下的合成结果，
输出到 docs/art/。运行前先执行 tools/pack_assets.gd，保证 art/ 是最新的。

用法：python3 tools/make_art_docs.py
"""
import json
import os
import re
from datetime import date

from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PACKS = os.path.join(ROOT, "assets", "packs")
OUT = os.path.join(ROOT, "docs", "art")
UPSCALE = 4
COLS = 12
PAD = 16

# 素材包 → 授权标题（与包内 LICENSE.txt 一致）
PACK_TITLES = {
    "core": "Pixel Top-down Farm Tileset",
    "seasons": "Pixel Farm Seasons Tileset Vol. 2",
    "orchard": "Pixel Top-down Farm and Orchard Tileset Vol 2",
    "forest": "Pixel Top-down Forest and Village Tileset",
    "house": "Pixel Top-down Cozy House Tileset",
}

# 图集 → 使用的素材包与用途说明（与 tools/pack_assets.gd 对应）
ATLAS_USES = [
    ("terrain_{season}.png", "seasons, forest, orchard",
     "四季地形：草地三档/泥土/土路/水面/河滩/铺石/木桥/耕地底"),
    ("soil.png", "core",
     "已开垦土壤 6 档（干→湿 × 砂/黏/壤），未开垦干湿两块"),
    ("crops.png", "core",
     "8 种作物 × 6 个生长阶段（小麦/玉米/马铃薯/胡萝卜/番茄/草莓/南瓜/生菜）"),
    ("objects.png", "forest, core",
     "6×4 大格物件：三种树/灌木/大石/碎石/树桩/浆果/苔石/原木/水井/稻草人/木桶/木箱/干草堆/路牌/花/蘑菇/芦苇"),
    ("player.png", "orchard, forest", "主角 4×4 行走帧（素材为单帧，按 4 帧做位移起伏）"),
    ("icons.png", "core", "快捷栏工具图标：锄头/水壶/镰刀/种子袋/金币/木箱"),
    ("item_icons.png", "core, forest, house",
     "物品缩略图：工具、特产、8 种作物与种子、3 个变种、家具"),
    ("building_house.png", "orchard, forest", "农舍立面：茅草屋顶/奶油墙/窗/木门/石基/烟囱"),
    ("building_warehouse.png", "orchard, forest", "仓库立面：灰瓦/红木板墙/白色门楣/双开仓门"),
    ("building_shop.png", "orchard, forest", "商店立面：红瓦/条纹雨棚/白墙/红门/店招"),
    ("interior.png", "house", "室内图集：地板/墙面/门窗/家具/人物/宠物，清单见 art/interior.json"),
    ("shadow_building.png / shadow_prop.png", "程序绘制", "建筑与家具软阴影，让立面不悬空"),
]


def contact_sheets() -> list:
    made = []
    os.makedirs(OUT, exist_ok=True)
    for pack in sorted(PACK_TITLES):
        base = os.path.join(PACKS, pack, "native")
        if not os.path.isdir(base):
            continue
        for category in sorted(os.listdir(base)):
            cdir = os.path.join(base, category)
            if not os.path.isdir(cdir):
                continue
            files = sorted(f for f in os.listdir(cdir) if f.endswith(".png"))
            if not files:
                continue
            cell = 16 * UPSCALE
            rows = (len(files) + COLS - 1) // COLS
            sheet = Image.new("RGBA", (COLS * cell, rows * (cell + PAD)), (26, 24, 22, 255))
            draw = ImageDraw.Draw(sheet)
            for i, f in enumerate(files):
                im = Image.open(os.path.join(cdir, f)).convert("RGBA")
                im = im.resize((im.width * UPSCALE, im.height * UPSCALE), Image.NEAREST)
                x = (i % COLS) * cell
                y = (i // COLS) * (cell + PAD)
                sheet.alpha_composite(im, (x, y))
                draw.text((x + 2, y + cell), f[:-4][:18], fill=(220, 214, 200, 255))
            name = f"contact_{pack}_{category}.png"
            sheet.save(os.path.join(OUT, name))
            made.append(name)
    return made


def build_manifest(sheets: list) -> dict:
    packs = {}
    total = 0
    for pack, title in PACK_TITLES.items():
        base = os.path.join(PACKS, pack, "native")
        if not os.path.isdir(base):
            continue
        cats = {}
        for category in sorted(os.listdir(base)):
            cdir = os.path.join(base, category)
            if not os.path.isdir(cdir):
                continue
            files = sorted(f for f in os.listdir(cdir) if f.endswith(".png"))
            if files:
                cats[category] = len(files)
                total += len(files)
        lic = os.path.join(PACKS, pack, "LICENSE.txt")
        head = ""
        if os.path.exists(lic):
            with open(lic, encoding="utf-8") as fh:
                head = " ".join(line.strip() for line in fh.read().splitlines()[:2])
        packs[pack] = {
            "title": title,
            "local_path": f"assets/packs/{pack}/native（不入库，仅本地）",
            "categories": cats,
            "sprite_count": sum(cats.values()),
            "license": "可在个人与商业项目中使用、可修改；禁止把素材原件（含修改版）作为素材包再分发；禁止用于训练 AI 模型",
            "license_header": head,
        }
    return {
        "generated": date.today().isoformat(),
        "source": "reodesuxz 像素素材包（用户购买/下载，随项目本地放置，不入库）",
        "tile": 16,
        "scale": 2,
        "packs": packs,
        "atlases": [
            {"file": f, "packs": p, "usage": u} for f, p, u in ATLAS_USES
        ],
        "contact_sheets": sheets,
        "sprite_total": total,
    }


def write_license_doc(manifest: dict) -> None:
    lines = [
        "# 美术素材授权与来源",
        "",
        f"生成日期：{manifest['generated']}",
        "",
        "本项目使用 reodesuxz 的五个像素素材包合成美术资源。**素材原件不随仓库与发布包分发**：",
        "`assets/packs/` 已被 `.gitignore` 排除，发布包里只有按本项目需要合成的图集（`art/`）。",
        "",
        "| 素材包 | 标题 | 图块数 | 本地目录 |",
        "| --- | --- | --- | --- |",
    ]
    for pack, info in manifest["packs"].items():
        lines.append(f"| {pack} | {info['title']} | {info['sprite_count']} | `{info['local_path']}` |")
    lines += [
        "",
        "## 授权要点（每个包内 LICENSE.txt 一致）",
        "",
        "- 允许：用于不限数量的个人与商业项目（游戏、应用、影片、渲染、原型）。",
        "- 允许：为自己的项目修改素材。",
        "- 无需署名（作者欢迎署名：对应包名 by reodesuxz）。",
        "- 禁止：把素材文件（无论是否修改）作为独立素材或素材包/素材库再分发、转售、转授权。",
        "- 禁止：使用素材训练或微调 AI 模型。",
        "",
        "因此：仓库提交合成脚本与合成结果，不提交 `assets/packs/` 里的原件；",
        "对外发布时同样只发布本项目自己的图集，不附素材原件。",
        "",
        "## 图集与素材来源对照",
        "",
        "| 图集 | 素材包 | 用途 |",
        "| --- | --- | --- |",
    ]
    for a in manifest["atlases"]:
        lines.append(f"| `{a['file']}` | {a['packs']} | {a['usage']} |")
    lines += [
        "",
        "## 素材总览图",
        "",
        "`docs/art/contact_*.png` 是按素材包与分类导出的总览图，只用于核对与选材，不参与游戏加载。",
        "",
    ]
    with open(os.path.join(OUT, "LICENSE_PACKS.md"), "w", encoding="utf-8") as fh:
        fh.write("\n".join(lines))


def main() -> None:
    os.makedirs(OUT, exist_ok=True)
    sheets = contact_sheets()
    manifest = build_manifest(sheets)
    with open(os.path.join(OUT, "asset_manifest.json"), "w", encoding="utf-8") as fh:
        json.dump(manifest, fh, ensure_ascii=False, indent=2)
    write_license_doc(manifest)
    print(f"[docs] 总览图 {len(sheets)} 张，素材 {manifest['sprite_total']} 个，图集 {len(manifest['atlases'])} 份")
    print(f"[docs] 输出目录：{OUT}")


if __name__ == "__main__":
    main()
