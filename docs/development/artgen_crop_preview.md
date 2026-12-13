# ARTGEN 作物预览 v1（P1.5 第一批）

日期：2026-12-14　范围：只做预览，不替换 `art/`

## 做了什么

1. **恢复 P0 基线展示台**：`tools/art_generation/artgen_baseline.gd/.tscn` 从远端 `ec6d1dd` 取回，README 里的命令现在能直接运行。
2. **新增图集帧表契约**：`core/atlas_manifest.gd` 校验格子尺寸、行列、每格一帧、帧 id 唯一、坐标不越界、近乎空白帧和输入哈希。执行器把帧表写到预览目录的 `atlas_manifest.json`，并把路径、SHA-256、帧数写进 `generation_report.json`。
3. **新增作物生成器**：`generators/crop_atlas_generator.gd`（`crop_atlas` `1.0.0`），读取 `data/crops.json`，生成 12 个品种 × 5 阶段，共 60 帧，帧 id 为 `crop_<id>:<stage>`。
4. **新增评审板**：`artgen_review.tscn`，左列当前 `art/crops.png`，右列 ARTGEN 预览，叠格子线，显示帧数与输入哈希。
5. **测试**：新增 `tests/test_artgen_crops.gd` 35 项，覆盖配方、白名单、执行、60 帧、输入哈希、确定性、篡改检测、生产目录隔离、两个场景可加载。

## 运行

```sh
# 1. 生成预览
godot --headless --path . -s tools/artgen_run.gd -- res://tools/art_generation/recipes/crops_preview_default.json

# 2. 打开并排评审板
godot --path . res://tools/art_generation/artgen_review.tscn

# 3. 测试
godot --headless --path . -s tests/test_artgen_config.gd
godot --headless --path . -s tests/test_artgen_pipeline.gd
godot --headless --path . -s tests/test_artgen_crops.gd
```

产物：

- `res://artgen_preview/crops/crops_preview.png`：384×160，12 列 × 5 行，每格 32px
- `res://artgen_preview/crops/atlas_manifest.json`：60 帧、输入数据哈希、seed
- `res://artgen_preview/crops/generation_report.json`：输出尺寸/字节/SHA-256/帧表信息

## 验收口径

- 12 品种 × 5 阶段全部有内容，无空白帧、无重复帧 id、无越界坐标。
- 同一 seed 二次生成逐字节一致。
- `art/crops.png`、`art/terrain.png` 在生成前后哈希不变。
- 帧表里的 `inputs[0].sha256` 必须等于当前 `data/crops.json` 的哈希；数据改了要重新生成。

机器验收通过不等于视觉验收。评审板只回答“轮廓是否像对应作物、阶段变化是否看得出、同科是否撞脸、透明边缘是否干净”，最终要人眼确认。

## 轮廓返修（2026-12-14 第 1 轮）

第一版用“高/矮/丛/莲座”四类通用轮廓，导致同科或近形作物撞脸。第 1 轮返修给问题品种拆出独立画法：

- 小麦/硬粒小麦：三根细秆 + 窄叶 + 顶部实心麦穗，成熟期加麦芒；窄而高。
- 玉米：单根粗秆 + 外展宽叶 + 右侧带苞叶的玉米穗，成熟期顶部雄穗；宽而壮。
- 番茄：直立主茎 + 侧枝 + 枝端叶片 + 挂在中下部的红果；有明显高度。
- 草莓：贴地叶丛 + 矮冠 + 卧在地面的小果；整体最矮，果实贴地。
- 生菜：11–15 片放射状松散叶，外层深浅交错、内层浅色，中心留开。
- 冰生菜：紧实球体 + 两圈同心层环 + 浅色菜心 + 底部外包叶；与松散生菜区分。
- 大豆：直立茎 + 三出复叶冠层 + 茎两侧成串浅色豆荚（带豆粒凸起）。

新增像素原语 `_leaf_blade`（锥形叶片）、`_ring`（同心层环）、`_thick_line`（粗茎）。验收图见 `docs/development/screenshots/artgen_crops_compare_7.png`（七种问题作物 × 5 阶段放大 3 倍）。

## 验收与提升结论

2026-12-14 用户确认七种问题作物“都可以了”。随后按“先升级”指令把验收版提升为正式图集：

- 新增 `crops_official_default.json`（`layout: art_slots`、6 行），按 `data/crops.json` 的 `art` 列号合并变种，输出 `288×192` 的 9×6 图集。
- 第 6 行绘制“收割后”残茬，满足运行时 6 行契约与“每格非空”校验。
- 每格先画在独立 32×32 画布再拼图，修复草莓影子跨格压在下一帧顶部的问题。
- `art/crops.png` 已原子替换；旧图备份 `docs/development/backups/crops_before_artgen_20261214.png`。
- `data/art_manifest.json` 的 `art.crops` 记录 ARTGEN 来源、seed `20261214` 与输出 SHA-256。
- 正式美术测试 67 项通过；旧图可用 `git checkout` 或备份文件回滚。

## 这一版没做

- 提升：没有写 `art/`、没有备份/回滚、没有更新 `data/art_manifest.json` 的溯源字段。
- 建筑、物品图标生成器。
- Windows/Linux CI 的预览哈希回归与 `art/` 零改动守卫。
- 作物生成器使用内置的品种色板；没有从 profile 扩展出每科/每品种的配色配置。

## 已知风险

- 预览美术是程序化占位，风格与现有像素图集不完全一致；评审板就是为此存在。
- 生成器直接读 `data/crops.json`，属于隐式输入；已用输入哈希锁定当前版本，但新增作物后必须重跑。
- `artgen_preview/` 被 git 忽略，预览只在本机可复现；需要留档时应另存截图或报告。
