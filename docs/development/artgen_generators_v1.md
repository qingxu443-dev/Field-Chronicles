# ARTGEN 建筑与物品图标生成器 v1

日期：2026-12-14　范围：预览生成，不替换正式 `art/`

## 建筑生成器

- 生成器：`tools/art_generation/generators/building_atlas_generator.gd`（`building_atlas` `1.0.0`）
- 输入：`data/buildings.json`，只取 `sprite` 以 `res://art/building_` 开头的主建筑，共 6 栋。
- 输出：`artgen_preview/buildings/buildings_preview.png`，480×256，3 列 × 2 行，每格 160×128。
- 帧 id：`building:<id>`，附带建筑名和占地尺寸。
- 识别点：
  - 农舍：红顶、烟囱、花箱、圆拱门；
  - 仓库：宽大双开门、X 形门板、两侧板条箱；
  - 种子商店：蓝顶、红白条纹遮阳篷、种子招牌；
  - 工坊：深灰顶、齿轮招牌、木料堆、烟囱；
  - 储藏室：绿顶、大小板条箱与木桶；
  - 工作间：蓝顶、室外工作台与木凳。
- 屋顶瓦线按当前屋面宽度裁剪，不会横向溢出格子。

## 物品图标生成器

- 生成器：`tools/art_generation/generators/item_icon_atlas_generator.gd`（`item_icon_atlas` `1.0.0`）
- 输入：`art/item_icons.json`（44 个正式 id 的 8×6 格坐标）、`data/items.json`、`data/crops.json`、`art/crops.png`。
- 输出：`artgen_preview/items/item_icons_preview.png`，256×192，8×6，每格 32px，共 48 帧。
- 作物产物直接裁剪正式 `art/crops.png` 的成熟帧（第 4 行），与游戏内作物图标一致。
- 种子：带作物色带的种子袋；工具：锄头/镰刀/水壶/种子袋；食材：面粉袋、面包、果酱瓶；建材：木料、木板、石堆、木箱；家具：木凳、落地灯。
- 44 个映射 id 全部覆盖；共享格用 `aliases` 记录多个 id；未占用格用四角标记，不算素材缺失。

## 运行与验收

```sh
godot --headless --path . -s tools/artgen_run.gd -- res://tools/art_generation/recipes/buildings_preview_default.json
godot --headless --path . -s tools/artgen_run.gd -- res://tools/art_generation/recipes/item_icons_preview_default.json
godot --headless --path . -s tests/test_artgen_generators.gd
```

测试 28 项通过：白名单、配方校验、图集尺寸、6 栋建筑、48 格图标、44 个映射覆盖、manifest 校验、固定 seed 确定性、正式 `art/` 零改动守卫。

验收图：

- `docs/development/screenshots/artgen_buildings_preview.png`
- `docs/development/screenshots/artgen_items_preview.png`

## 提升结果

2026-12-14 用户确认后，建筑与物品图标已提升：

- 6 栋建筑按运行时尺寸拆分并替换 `art/building_*.png`：农舍/仓库/工坊 160×128，商店/储藏室/工作间 128×96；128×96 版本由 160×128 预览按最近邻缩放。
- `art/item_icons.png` 替换为生成器 8×6 输出；`art/item_icons.json` 的 44 个映射坐标不变。
- 土豆/胡萝卜改为块茎/根菜图标，避免继续复用作物株型导致“土豆=胡萝卜”回归。
- 备份：`docs/development/backups/artgen_20261214_buildings/`、`docs/development/backups/artgen_20261214_item_icons.png`。
- 正式美术测试 67 项通过。

## 未做

- 基础设施仍是预览；水泵、水箱、洒水器、管道、风车、水轮、播种机、收割机、磨坊、果酱作坊、干燥机仍走 `art/water_placeholders/`，等待占地与旋转适配。
- 建筑生成器没有接入占地尺寸自动缩放、旋转版本或季节皮肤。
- 物品图标没有覆盖任务道具、信件、钥匙等特殊物品。

## 基础设施生成器

- 生成器：`tools/art_generation/generators/infrastructure_atlas_generator.gd`（`infrastructure_atlas` `1.0.0`）
- 输入：`data/buildings.json` 中使用 `art/water_placeholders/` 的 12 个设施。
- 输出：`artgen_preview/infrastructure/infrastructure_preview.png`，256×192，4 列 × 3 行，每格 64×64。
- 覆盖：手动水泵、水箱、方向洒水器、水管、水阀、风车、水轮、播种机、收割机、磨坊、果酱作坊、干燥机。
- 每个设施单独画轮廓：水泵带摇柄与出水口、水箱带箍与支脚、洒水器三脚架喷水、管道/水阀、风车四叶、水轮桨叶、播种机料斗与轮、收割机割台、磨坊磨盘、果酱作坊果筐、干燥机晾晒架与太阳。
- 仍是预览，不替换 `art/water_placeholders/`；正式设施图与占地/旋转适配留到提升阶段。
