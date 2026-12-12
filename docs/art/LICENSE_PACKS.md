# 美术素材授权与来源

生成日期：2026-12-12

本项目使用 reodesuxz 的五个像素素材包合成美术资源。**素材原件不随仓库与发布包分发**：
`assets/packs/` 已被 `.gitignore` 排除，发布包里只有按本项目需要合成的图集（`art/`）。

| 素材包 | 标题 | 图块数 | 本地目录 |
| --- | --- | --- | --- |
| core | Pixel Top-down Farm Tileset | 108 | `assets/packs/core/native（不入库，仅本地）` |
| seasons | Pixel Farm Seasons Tileset Vol. 2 | 85 | `assets/packs/seasons/native（不入库，仅本地）` |
| orchard | Pixel Top-down Farm and Orchard Tileset Vol 2 | 105 | `assets/packs/orchard/native（不入库，仅本地）` |
| forest | Pixel Top-down Forest and Village Tileset | 129 | `assets/packs/forest/native（不入库，仅本地）` |
| house | Pixel Top-down Cozy House Tileset | 108 | `assets/packs/house/native（不入库，仅本地）` |

## 授权要点（每个包内 LICENSE.txt 一致）

- 允许：用于不限数量的个人与商业项目（游戏、应用、影片、渲染、原型）。
- 允许：为自己的项目修改素材。
- 无需署名（作者欢迎署名：对应包名 by reodesuxz）。
- 禁止：把素材文件（无论是否修改）作为独立素材或素材包/素材库再分发、转售、转授权。
- 禁止：使用素材训练或微调 AI 模型。

因此：仓库提交合成脚本与合成结果，不提交 `assets/packs/` 里的原件；
对外发布时同样只发布本项目自己的图集，不附素材原件。

## 图集与素材来源对照

| 图集 | 素材包 | 用途 |
| --- | --- | --- |
| `terrain_{season}.png` | seasons, forest, orchard | 四季地形：草地三档/泥土/土路/水面/河滩/铺石/木桥/耕地底 |
| `soil.png` | core | 已开垦土壤 6 档（干→湿 × 砂/黏/壤），未开垦干湿两块 |
| `crops.png` | core | 8 种作物 × 6 个生长阶段（小麦/玉米/马铃薯/胡萝卜/番茄/草莓/南瓜/生菜） |
| `objects.png` | forest, core | 6×4 大格物件：三种树/灌木/大石/碎石/树桩/浆果/苔石/原木/水井/稻草人/木桶/木箱/干草堆/路牌/花/蘑菇/芦苇 |
| `player.png` | orchard, forest | 主角 4×4 行走帧（素材为单帧，按 4 帧做位移起伏） |
| `icons.png` | core | 快捷栏工具图标：锄头/水壶/镰刀/种子袋/金币/木箱 |
| `item_icons.png` | core, forest, house | 物品缩略图：工具、特产、8 种作物与种子、3 个变种、家具 |
| `building_house.png` | orchard, forest | 农舍立面：茅草屋顶/奶油墙/窗/木门/石基/烟囱 |
| `building_warehouse.png` | orchard, forest | 仓库立面：灰瓦/红木板墙/白色门楣/双开仓门 |
| `building_shop.png` | orchard, forest | 商店立面：红瓦/条纹雨棚/白墙/红门/店招 |
| `interior.png` | house | 室内图集：地板/墙面/门窗/家具/人物/宠物，清单见 art/interior.json |
| `shadow_building.png / shadow_prop.png` | 程序绘制 | 建筑与家具软阴影，让立面不悬空 |

## 素材总览图

`docs/art/contact_*.png` 是按素材包与分类导出的总览图，只用于核对与选材，不参与游戏加载。
