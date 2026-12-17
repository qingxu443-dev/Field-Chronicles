# P6 正式美术规范 v2（2026-12-15）

本轮目标不是"换管线"，而是**在既有管线上把画质从占位级提到可交付级**。管线、路径、图集布局全部不动，只重写绘制算法。

## 1. 不变量（改了就崩）

| 项 | 值 | 说明 |
| --- | --- | --- |
| 运行时纹理根 | `res://art/` | 兼容契约，任何新图必须落在原路径 |
| 世界 tile | 32×32 px | `T = 32`，图集单元不可改 |
| 地形图集 | 8 列 × 4 行 = 256×128 | 四张季节图布局完全一致，换季只换纹理 |
| 大对象图集单元 | 64×64 px | 建筑/道具按此切分 |
| 生成入口 | `tools/gen_assets.gd` | bootstrap 调它；P1 preview 管线只能写 `res://artgen_preview/` |
| 确定性 | 固定 seed | 同 seed 同输出，便于 SHA 复核与回滚 |

## 2. 栅格与像素密度

- 一律整数坐标，禁止半像素、禁止抗锯齿。
- 单个 32×32 tile 的**有效细节像素**控制在 15%–30%。低于 15% 显空，高于 30% 远看糊成一团噪点。
- 细节分三层，任何一层不得越权：
  - **低频（大形）**：斑块、明暗区，尺度 8–16 px，占画面主导。
  - **中频（质地）**：草叶、石子、木纹，尺度 1–3 px，密度 15%–25%。
  - **高频（点缀）**：高光点、花、露珠，密度 < 3%，只用来提神，不能铺满。

## 3. 色板（5 阶制）

每类材质固定 5 阶：`shadow / dark / base / light / hi`。禁止在 5 阶之外随手取色，跨材质借色只能借相邻 1 阶。

| 材质 | shadow | dark | base | light | hi |
| --- | --- | --- | --- | --- | --- |
| 草地 | `#3f5c2a` | `#557a38` | `#6d9c48` | `#8fbf62` | `#b6d98a` |
| 泥土 | `#4e3927` | `#654a32` | `#7d5c3e` | `#97764f` | `#b09068` |
| 土路 | `#7a6242` | `#8f7752` | `#a98e63` | `#c0a97c` | `#dcc79b` |
| 水 | `#1e4a66` | `#2b6188` | `#3d7ea6` | `#5fa5c8` | `#a6d6e8` |
| 砂石 | `#a08a5f` | `#b39d72` | `#c9b184` | `#ded0a4` | `#f0e6c4` |
| 石 | `#5d5d57` | `#737369` | `#8b8b83` | `#a5a59b` | `#c6c6bc` |
| 木 | `#4f3521` | `#6b4a2c` | `#9a6b42` | `#b98a5c` | `#d3aa7c` |
| 林地 | `#24361a` | `#33492a` | `#4a6f36` | `#5f8a45` | `#7aa457` |

季节只改**草地与林地**三阶（shadow/dark/base），水面、土路、砂石、石、木不随季节变——否则冬季整图发黑，可读性崩。

| 季 | 草地 base | 林地 base | 处理 |
| --- | --- | --- | --- |
| 春 | `#6d9c48` | `#4a6f36` | 基准，草叶偏嫩 |
| 夏 | `#5f9440` | `#3d6630` | 整体压暗 1 阶，草叶更密 |
| 秋 | `#8e9a4b` | `#6b6a34` | 偏黄，加枯叶点缀 |
| 冬 | `#a7b4a6` | `#88937f` | 去饱和，草叶减半，露土斑 |

## 4. 光照与体积

- 光源固定**左上**（世界统一，不随相机变）。
- 地面类不使用每 tile 独立明度梯度（会形成网格感），改用跨 tile 的低频噪声统一打光。
- 立体物（建筑、树、动物、道具）：左侧 1 px + 顶边 1 px 用 `light` 提亮，右侧 1 px + 底边 1–2 px 用 `dark/shadow` 压暗；底部投 `shadow` 色、透明度 ~0.35 的地面影子（已有 `shadow_building.png` / `shadow_prop.png` 走既有通道，不重复画）。
- 描边：只给"需要从地面剥离"的物体加，用材质自身的 `shadow` 阶，不用纯黑。

## 5. 拼接（关键）

- 相邻 tile 的接缝感主要来自**图案周期太短**。所有地面噪声用周期 ≥ 64 的伪随机场（`sin/cos` 复合或 hash 采样），tile 内取对应相位，保证相邻格纹路自然错开。
- 草叶、石子等撒点用 tile 独立 seed，避免"整片地长的草一模一样"。
- 不画 tile 边框、不画内阴影边框。

## 6. 每批清单与验收

| 批 | 内容 | 生产脚本 | 验收 | 状态 |
| --- | --- | --- | --- | --- |
| B1 | 地形 9 类 × 四季 | `tools/art_generation/gen_world_art.py` | 四张布局一致；草地/小路/水面三者可区分；无缝拼接目视无格 | 完成 `6a8271f` |
| B2 | 建筑 7 类 | `tools/art_generation/gen_buildings.py` | 屋顶/墙体/门窗三层次可辨；左上有光、右下有影；同屏多栋不糊 | 完成 `591c27a` |
| B3 | 作物图集 | `tools/art_generation/fix_crop_maturity.py` | 4 阶段形态可数；6 阶段作物终态不缩水 | 完成 `5ff23c3` |
| B4 | 动物 | `tools/art_generation/recolor_sheep.py` | 侧面轮廓可辨物种；羊不再"线轴"、眼睛不是雪花 | 完成 `383e821` |
| B5 | 水肥与加工设施 10 个（水泵/水箱/洒水器/管道/水阀/播种机/收割机/磨坊/果酱作坊/干燥机） | `tools/art_generation/gen_facilities_b5.py` | 尺寸与占地一致；建筑表不再引用 `art/water_placeholders/`；轮廓/五阶配色/透明底可辨 | 完成（v1.30.0） |
| B6 | 畜牧 / 加工 / 动力建筑 12 座（鸡舍/牛棚/羊圈/猪圈/屠宰场/皮骨作坊/织机/腌渍缸/风车/水轮/自动照料台/堆肥箱） | `tools/art_generation/gen_buildings_b6.py`（复用 B5 栅格辅助） | 尺寸与占地不变；透明底；12 座各具独立轮廓；清单 95 条 approved 且 SHA-256 同步 | 完成（v1.31.0） |

每批完成后跑：
1. 对应生产脚本直出 `art/`，再 `<godot> --headless --path . --import`
2. `tests/test_art_assets.tscn` 必须 0 失败
3. 出对照截图（改前/改后并排）存 `docs/development/screenshots/`
4. 更新 `data/art_manifest.json` 对应条目 note 里的 SHA-256 与日期

### 6.1 生产管线现状（务必先读，别再踩）

- **`tools/gen_assets.gd` 已腐朽，禁止用它产出 `art/`。** 它写 house 128×96，而测试与游戏都按 160×128 取图，跑一次就 11 项失败。
- `tools/pack_world_art.py`（v3）是真生产管线，但依赖 `assets/packs/core/native` 素材包，本机没有（跑进去报"缺少素材包"退出）。
- `tools/art_generation/artgen_executor.gd` 只能写 `res://artgen_preview/`，从不写 `res://art/`。
- 结论：`art/` 现在由 `tools/art_generation/` 下六个 Python 脚本直出（B1 地形、B2 建筑、B3 作物、B4 动物、B5 水肥与加工设施、B6 畜牧/加工/动力建筑），**各自只负责一批**，不要指望有一个脚本能全量重生成。v1.31.0 顺手修了 `tile_roof` 顶边超宽亮线，并重出 B5 中三张瓦顶图（磨坊/果酱作坊/干燥机）及 B6 全部贴图。
- 全量 `tools/bootstrap.sh` 会重写整个 `art/` 并覆盖两张套装图；真跑了要 `git checkout -- art/` 再补 `python3 tools/art_generation/gen_reputation_outfits.py`。

## 7. 回滚

- 生成器改动前后各存一次 `art/` 快照：`/tmp/art_before`、`docs/development/backups/artgen_<日期>_<批次>/`。
- 回滚只需 `git checkout -- art/ tools/gen_assets.gd` 后重跑生成 + import。
- 套装两张图（`player_artisan.png` / `player_festival.png`）不走 `gen_assets.gd`，由 `tools/art_generation/gen_reputation_outfits.py` 单独产出；任何全量生成后必须重跑该脚本。

## 8. 已知取舍

- 512×512 区块流式加载属性能架构改造，不在本轮（流程图已标"远期"）。
- Android 真机验收缺设备，只能 headless + xvfb 截图，属事实缺口，不伪报。
- 程序化生成的天花板是"整齐、干净、可读"，不是手绘的笔触个性。要再上一档需要外包美术或手绘关键资产，本轮先把占位感去掉。