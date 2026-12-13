# ARTGEN：AI 美术生成工具快速使用说明

> 当前状态：ARTGEN 已完成 P1.6 作物预览，并完成 P1.7 水利设施首版概念预览生成器；水利设施仍处于视觉审查阶段。本文描述仓库中已经存在的工具，不把规划中的能力写成已实现功能。

## 1. 能力边界

ARTGEN 是 Godot 项目内的配置驱动美术生成工具链。AI 可以通过修改 Profile / Recipe JSON、调用 Godot 命令行、读取生成清单与预览结果来参与素材生产。

当前已注册的生成器有：

- `terrain_atlas`：生成四季地形图集，每张 8×4 格、单格 32px，即 256×128 PNG。
- `building_sprite`：生成独立建筑概念预览，当前支持 `greenhouse`、`cellar_hatch`、`porch` 三种类型，输出 128×96 透明 PNG。
- `crop_atlas`：生成八种作物、六阶段的程序化图集预览；它不是完整作物动画或正式美术套件。
- `water_facility`：生成手动水泵、水箱、方向洒水器、水管、水阀五张独立概念图；水箱 64×64，其余为 32×32，输出透明 PNG。

当前不应宣称已经支持完整可直接接入游戏的建筑套件、家具、角色、作物动画或 UI 图集。建筑生成器目前是单张概念预览，不包含碰撞、锚点、动画或正式图集坐标。旧版 `tools/gen_assets.gd` 仍可生成更广泛的程序化占位图集，但它属于旧式固定脚本，不等同于 P1.1 的通用 Recipe 生成器。

## 2. 首次初始化

先安装与项目匹配的 Godot 4.7.2，并在仓库根目录执行：

### Windows

```powershell
pwsh -File tools/bootstrap.ps1
```

### Linux / macOS

```bash
bash tools/bootstrap.sh
```

初始化会先执行一次 Godot 编辑器扫描，建立干净克隆所需的全局脚本类缓存，再生成资源并导入。

正式素材打包需要五套本地授权素材包都已放入以下目录，且每个目录至少包含 PNG：

- `assets/packs/core/native/`
- `assets/packs/seasons/native/`
- `assets/packs/orchard/native/`
- `assets/packs/forest/native/`
- `assets/packs/house/native/`

素材原件受授权限制，不要把这些原始素材提交到仓库或重新分发。五套素材未全部就绪时，初始化脚本会使用 `tools/gen_assets.gd` 生成程序化占位资源。

## 3. 运行 ARTGEN Recipe

默认 Recipe：

`tools/art_generation/recipes/terrain_preview_default.json`

默认风格配置：

`tools/art_generation/profiles/cozy_farm.json`

在仓库根目录运行：

```bash
godot --headless --path . -s tools/art_generation/artgen_runner.gd
```

指定 Recipe：

```bash
godot --headless --path . -s tools/art_generation/artgen_runner.gd -- --recipe res://tools/art_generation/recipes/terrain_preview_default.json
```

查看参数：

```bash
godot --headless --path . -s tools/art_generation/artgen_runner.gd -- --help
```

默认地形结果写入 `res://artgen_preview/terrain/`。建筑 Recipe 分别写入 `res://artgen_preview/buildings/greenhouse/`、`cellar_hatch/`、`porch/`，每个目录包含 PNG 与 `artgen_manifest.json`。清单记录生成器、Recipe、Profile、固定随机种子、尺寸及 MD5。

## 4. 运行建筑预览

分别运行以下命令：

```bash
godot --headless --path . -s tools/art_generation/artgen_runner.gd -- --recipe res://tools/art_generation/recipes/greenhouse_preview.json
godot --headless --path . -s tools/art_generation/artgen_runner.gd -- --recipe res://tools/art_generation/recipes/cellar_hatch_preview.json
godot --headless --path . -s tools/art_generation/artgen_runner.gd -- --recipe res://tools/art_generation/recipes/porch_preview.json
```

输出为透明背景的 128×96 PNG。当前预览板尚未加入建筑图像的专用展示布局，可通过图像查看器打开生成 PNG；这不代表已完成游戏内验收。

## 5. 运行水利设施预览

```bash
godot --headless --path . -s tools/art_generation/artgen_runner.gd -- --recipe res://tools/art_generation/recipes/water_facility_preview.json
```

结果写入 `res://artgen_preview/water_facilities/`，包含五张 PNG 和 `artgen_manifest.json`。这些图是概念预览；贴图没有定义逻辑端口的精确像素锚点，也没有验证旋转后的实际游戏表现。

## 6. 查看预览

先完成初始化与资源导入，再运行：

```bash
godot --path . res://tools/art_generation/artgen_preview_board.tscn
```

当前预览板可检查生成的四季地形图集、三种建筑概念图和五种水利设施概念图；它不是完整的 ARTGEN 图像编辑器，也不会自动将预览图替换进游戏。

## 7. 配置修改规则

### Profile：风格配置

Profile 定义基础格尺寸、调色板、轮廓模式、对比度、阴影层数、纹理密度、像素簇尺度和四季颜色覆盖。生成器应通过 `tools/art_generation/core/artgen_profile.gd` 读取这些数据，不要各自重新解释字段。

编辑时：
- 保持 JSON 格式有效。
- 颜色使用 `#RRGGBB` 或 `#RRGGBBAA`。
- 整数型尺寸字段必须是整数值。
- 不要随意改变图集格数或尺寸；这可能破坏游戏现有的图集坐标约定。

### Recipe：生成任务

Recipe 定义生成器 ID/版本、关联 Profile、固定随机种子、参数、输出目录与文件名。

编辑时：
- 使用固定的非负整数 seed，确保可以复现。
- 输出目录必须位于 `res://artgen_preview/` 下。
- 输出文件名使用小写字母、数字、下划线，并以 `.png` 结尾。
- 不要把输出目录改成 `res://art/`。预览生成与正式游戏资源替换必须是两个独立步骤。
- 生成器 ID 必须已在 `artgen_runner.gd` 中注册。Recipe 的 `profile_id` 必须与 Runner 实际加载的 Profile ID 完全一致。

## 8. Profile 版本与迁移策略

当前支持 Profile `schema_version: 1`。未知版本会被拒绝，不会自动降级或静默迁移。若要引入 v2，必须新增显式迁移函数、保留 v1 测试样本，并验证迁移后的字段和颜色结果；不能直接把版本号改掉。

## 9. AI 标准工作流程

1. 阅读本说明、目标图集的现有 manifest、对应 Profile / Recipe，以及游戏中引用该图集的代码。
2. 明确目标尺寸、格数、透明背景规则、图集坐标、风格和用途。
3. 复制或新增 Profile / Recipe，不直接覆盖已有默认配置。
4. 运行配置校验与生成测试。
5. 执行 Recipe，检查 PNG 尺寸、透明像素、重复生成 MD5 和 manifest。
6. 打开预览场景检查视觉结果；不能只凭脚本退出码判断美术质量。
7. 若需要进入正式游戏，先提出独立的资源接入变更：更新正式图集、manifest、引用坐标和回归测试；不得把预览目录直接复制覆盖正式资源。
8. 汇报变更文件、命令、测试结果、预览路径和仍未解决的问题。

## 10. 常用验证命令

```bash
godot --headless --path . -s tests/test_artgen_config.gd
godot --headless --path . -s tests/test_artgen_runner.gd
```

CI 还会执行默认 Recipe、预览板冒烟和 Windows/Linux 相关检查。CI 通过只代表自动化检查通过，不代表已完成 Windows 编辑器 GUI 或 Android 真机验收。

## 11. 可直接交给 AI 的任务提示词

> 请使用 Field Chronicles 仓库中的 ARTGEN 工具链完成指定美术任务。先阅读 `docs/art/ARTGEN_AI_QUICKSTART.md`、现有 asset manifest、Profile、Recipe 和目标图集的代码引用。不要另起一套互不兼容的绘图脚本。先在 `artgen_preview/` 生成预览，保持固定 seed，验证尺寸、透明度、manifest 与重复生成一致性，并打开预览场景检查视觉效果。未经单独授权，不要覆盖 `art/` 正式图集，不要修改主线，不要把未实现的生成器能力写成已完成。最终汇报改动、测试证据、预览位置和限制。

## 13. AI 图像生成任务（P1.8）

AI 图像生成接入规范见 `docs/art/ARTGEN_P1.8_AI_IMAGE_PIPELINE.md`。首个室内素材任务模板为 `tools/art_generation/ai_requests/house_interior_set_v1.json`。

注意：当前只是 provider-neutral 请求协议和任务模板，尚未接入在线图像生成 API。模板不会自行生成 PNG，也不会修改正式素材。外部生成的图片必须进入 `artgen_preview/ai_import/<request_id>/`，附带来源清单，经尺寸、透明度、哈希和人工视觉审核后，才能进入独立的正式素材接入流程。

## 12. 当前明确限制

- AI 图像生成：P1.8 已建立供应商无关的任务协议和室内素材模板；模型 API、自动生成、自动重试与费用记录均未实现。\n- Recipe runner 当前注册 `terrain_atlas`、`building_sprite`、`crop_atlas` 与 `water_facility`。
- Profile 的统一读取模型为 `tools/art_generation/core/artgen_profile.gd`；当前只支持 schema v1，暂不提供自动迁移。
- 生成器注册与分发统一由 `tools/art_generation/core/artgen_generator_registry.gd` 管理；新增生成器必须在此显式注册并声明版本。
- Runner 在成功退出前会运行共享输出检查，验证预览目录路径、Recipe 声明、PNG 可读性、尺寸和 MD5。每次有效 Recipe 执行会在 `res://artgen_preview/reports/` 写入机器可读 JSON 报告。
- `building_sprite` 仅生成温室、地窖盖板、门廊/阳台的独立概念图；不是完整建筑组件，也未验证正式游戏的锚点、碰撞、遮挡层级、动画或图集坐标。
- `water_facility` 仅生成五种水利设施的独立概念图；不是连接状态图集，也未验证旋转、逻辑端口像素位置、碰撞或正式游戏内表现。首版生成器已通过 Linux headless CI，但视觉审查和游戏内验收仍未完成。
- 风格参数目前已接入地形生成器，但其视觉效果仍需人工审美验收；配置项生效不等于已经达到正式美术质量。
- 地形生成器当前会消费轮廓模式、对比度、明暗强度档位、纹理密度和像素簇尺度；有效风格参数也会写入 manifest。不同生成器未来可以逐步扩展同一套 Profile 约定。
- 预览板是检查场景，不是可视化图层编辑器。
- 程序化输出仍需人工判断轮廓、材质、重复纹理、边缘接缝和实际游戏内观感。
- 目前未由本次代码写入操作证明 Windows GUI 或 Android 真机验收通过。
