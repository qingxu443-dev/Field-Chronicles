# D13 · UI 美术升级（正式像素素材接入）阶段报告

- 版本：`0.6.0`（基线 `0.5.9`）
- 依据：《UI 美术升级｜已下载素材包映射与开发实施规格》（Notion）
- 交付：`art/` 全部图集改为素材包合成 + 场景/室内/UI 接入 + 18 套测试全绿 + 真实渲染截图

## 一、素材包与映射

用户提供的五个像素素材包（reodesuxz，授权见 `docs/art/LICENSE_PACKS.md`）解到 `assets/packs/`，共 535 个 16×16 图块：

| 本地目录 | 素材包 | 分类 | 用途 |
| --- | --- | --- | --- |
| `assets/packs/core` | Pixel Top-down Farm Tileset | crops / soil / tools / items / props / nature / animals / fences / water / ground | 作物、土壤、工具、特产、农场道具、树石 |
| `assets/packs/seasons` | Pixel Farm Seasons Tileset Vol. 2 | spring / summer / autumn / winter | 四季地形（每季一套草地、路、花、高草） |
| `assets/packs/orchard` | Pixel Farm and Orchard Tileset Vol 2 | walls / floors / characters | 建筑立面构件、室内地板、农夫 |
| `assets/packs/forest` | Pixel Top-down Forest and Village Tileset | terrain / trees / plants / village / nature / characters | 水面河岸、铺石、树木、村庄门窗烟囱、村民 |
| `assets/packs/house` | Pixel Top-down Cozy House Tileset | floors / walls / wall_decor / doors / furniture / characters / outdoor | 室内地板墙面、家具、门窗、家人、宠物 |

合成产物（`tools/pack_assets.gd` 一次跑完）：

| 图集 | 尺寸 | 说明 |
| --- | --- | --- |
| `terrain_{spring,summer,autumn,winter}.png` | 256×128 | 四季各一张，8×4 格布局完全一致，换季只换纹理 |
| `soil.png` | 192×96 | 6 档湿度 × 3 种土质；犁沟暗线由脚本自绘（素材原条纹放大后像木板） |
| `crops.png` | 256×192 | 8 种作物 × 6 个生长阶段（玉米/番茄/南瓜 6 段不再越界） |
| `objects.png` | 384×256 | 6×4 个 64px 大格：树/石/灌木/道具/花/蘑菇/芦苇 |
| `player.png` | 128×128 | 4×4 行走帧 |
| `icons.png` | 192×32 | 快捷栏 6 个工具图标 |
| `item_icons.png` + `.json` | 256×160 | 34 个物品缩略图（含 3 个变种作物） |
| `building_{house,warehouse,shop}.png` | 160×128 / 160×128 / 128×96 | 屋顶+檐口阴影+墙面+窗+门+石基+烟囱的完整立面 |
| `interior.png` + `interior.json` | 384×224 | 74 个室内图块（地板/墙面/门/家具/人物/宠物），按名称查坐标 |
| `shadow_building.png` / `shadow_prop.png` | 128×48 / 32×16 | 建筑与家具软阴影 |

## 二、代码改动

| 文件 | 改动 |
| --- | --- |
| `tools/pack_assets.gd` | 整体重写：四季地形、自绘犁沟土壤、6 行作物、64px 物件大格、三类建筑立面、室内全量清单、物品图标清单、阴影贴图 |
| `scripts/world/farm_world.gd` | 物件改用 64px 大格与底部对齐；新增固定道具（水井/稻草人/木桶/木箱/干草堆/路牌）；装饰从地表瓦片改为 y-sort 精灵；作物阶段夹到 0-5 |
| `scripts/world/building.gd` | 建筑底部加按占地缩放的软阴影 |
| `scripts/world/interior_world.gd` | 墙脚环境光遮蔽暗带，墙与地板不再像两张贴图硬拼 |
| `scripts/main.gd` | 室内相机 2.0 → 1.5：整间屋子连顶部墙一起进画面，HUD 不再切掉墙面 |
| `scripts/ui/ui_manager.gd` | 新增 `item_icon()`/`art/item_icons.json` 查表；快捷栏种子槽改用真实种子图标，缺图回退作物图 |
| `scripts/ui/ui_panels.gd` | 修复图鉴空状态行被压成竖排一列字（自动换行标签补 `EXPAND_FILL`） |
| `data/interiors.json` | 三个房间共补 24 件装饰家具（镜子/挂画/花瓶/地毯/凳子/落地灯/盆栽/木桶），并修正越界坐标 |
| `tests/test_art_assets.gd|.tscn` | 新增 28 项美术一致性断言（尺寸、空瓦片、清单覆盖、图标覆盖、阶段行数、阴影） |
| `README.md`、`tools/bootstrap.sh|.ps1` | 说明素材包放置方式与授权边界，测试列表接入新套件 |

## 三、视觉验收（真实渲染）

无头环境用 `xvfb + OpenGL(llvmpipe)` 实际出图，不再只有结构断言：

- `docs/screenshots/farm_noon.png`：室外正午，四季地形、64px 果树、花草精灵、道具、建筑立面
- `docs/screenshots/interior_house.png`：农舍，整屋可见，墙面挂画/钟/壁灯，家具带接触阴影
- `docs/screenshots/interior_shop.png`、`interior_warehouse.png`：商店与仓库
- `docs/screenshots/ui_codex.png`：图鉴面板（修复后横排）
- `docs/screenshots/ui_kitchen.png`：料理台，菜品缩略图来自素材包
- `docs/screenshots/ui_hotbar.png`：快捷栏真实工具/种子图标

素材总览：`docs/art/contact_*.png`（38 张，按包与分类）；映射与授权：`docs/art/asset_manifest.json`、`docs/art/LICENSE_PACKS.md`。

## 四、测试

| 套件 | 通过 |
| --- | --- |
| test_art_assets（新增） | 35 |
| test_runner | 144 |
| test_migration | 35 |
| test_containers | 89 |
| test_batches | 65 |
| test_interaction | 74 |
| test_room_state | 85 |
| test_save_safety | 80 |
| test_npc | 89 |
| test_journal | 86 |
| test_pet | 86 |
| test_market | 92 |
| test_environment | 75 |
| test_settings | 55 |
| test_audio | 920 |
| test_save_transfer | 34 |
| test_d6_integration | 15 |
| ui_smoke | 60 |
| **合计** | **2119** |

全部 0 失败。新增断言的定位：任何图集尺寸/清单与代码常量脱节（例如加了家具却没进图集、作物多一段却没加行）都会直接失败。

## 五、已知限制

1. **角色是"一帧合成四向"**：素材包只有正面单帧，背面是把脸换成头发、侧面只留半张脸再加压暗，不是真正绘制的四向行走帧；14×14 的脸只有 3×3 px，侧面差别在 1 倍缩放下几乎看不出来。要真四向仍需自绘。
2. **宽版家具只按"同排连续同名的格数"识别**：数据里写成两格同名即横拼成一件，拆开摆仍然是单格小图；玩家自己搬动的家具（RoomStateManager）仍按单格贴图放置。
3. **室内仍是固定布局**：本次只补装饰与坐标，不做家具自由摆放/旋转。
4. **UI 只完成素材接入与两处布局修复**：面板配色仍是 D12 的 parchment 主题，未做设计 token 化的组件库。
5. **素材授权边界**：`assets/packs/` 不入库、不随发布包分发；发布包里只有本项目合成后的图集与文档，符合“禁止再分发素材原件”的条款。

## 六、下一步建议

1. 真四向角色：用 house/forest 的人物素材补背面帧，或手绘 3 帧/方向。
2. 大件家具支持：`interior.json` 条目可选 `[x,y,w,h]`，室内按占地摆放，配套改碰撞与存档容错。
3. 面板组件化：把面板/按钮/分隔线抽成 Theme 与 9-patch，统一 UI 视觉语言（规格 U2/U5 剩余部分）。
4. 换季表现：夏季/秋季/冬季地形已生成，可在换季时加一次短暂过渡（落叶/雪覆盖）。


---

# 七、v0.6.1 增量：四向角色与宽版大件家具

## 7.1 四向角色

素材包的人物只有正面单帧（`farmer_man.png` 16×16），没有行走帧。做法是在合成阶段派生出四行：

| 行 | 朝向 | 生成方式 |
| --- | --- | --- |
| 0 | 下（正面） | 原图 |
| 1 | 左 | 只保留左半张脸（右半脸换成头发），右侧两列压暗成背光面 |
| 2 | 右 | 上者镜像：只保留右半张脸，左侧两列压暗 |
| 3 | 上（背面） | 肤色 + 眼睛像素整体替换为发色，脸上不再有亮色 |

四列是走路循环：第 2、4 列把第 12 行以下的腿部横移 ±1 px，配合脚本里的位移起伏，看起来在迈步。
`scripts/world/player.gd` 的 `facing`（0 下 / 1 左 / 2 右 / 3 上）直接对应行号，无需改逻辑。

**踩到的坑**：`const SKIN := Color(240, 200, 160)` 在 Godot 里是"浮点 0–1 语义"的构造方式，颜色值被当成 240.0 而不是 240/255，导致背面替换一直匹配不上、四行长得一模一样。改成 `Color8()` 才对。

## 7.2 宽版家具（2 格 / N 格拼接）

新增 `WIDE_ITEMS` 九件：床（红/蓝）、沙发（红/蓝）、地毯（红/蓝）、木长桌、操作台、餐桌套装。
每件在 `_wide_art()` 里按 16 px 基准画成 **32×16 的整块图**（放大 2 倍 → 64×32），左半右半共用一圈外描边、中间没有边框，清单里登记为 `<name>#wide`。

室内摆放规则（`interior_world.gd`）：

- `_run_len()` 数同排连续同名的格数；≥2 且左边一格不是同名（避免重复出图）才用宽版。
- 宽版精灵放在整段的中心，`scale.x = 格数 / 2`：2 格是原尺寸，3 格（商店柜台）拉 1.5 倍，仍然是硬边像素，中间没有接缝。
- 被吃掉的右格进 `consumed` 集合，不再单独出图，也不再重复注册交互；碰撞体按格数补齐，不会出现"只看得到一半、走不过去"。
- 找不到 `#wide` 键（旧存档 / 老图集）时自动回退成单格贴图，不报错。

## 7.3 镜头自适应

`house_l2` 扩建后房间是 24×11 格，原来固定 1.5 倍会把两边和顶墙切掉。改为按宽度自适应：
`zoom = clamp(1.5 × 640 / 房间宽, 1.0, 1.5)`，20 格标准房间仍是 1.5，24 格收到 1.25，整屋进画面。

## 7.4 另一个坑：图集换了但游戏还在用旧缓存

`tools/pack_assets.gd` 重写 `art/*.png` 后，Godot 运行时读的是 `.godot/imported/*.ctex`（导入缓存），
不跑一次导入就会继续用旧图集——表现为"代码明明改了，画面还是老样子"，很容易误判成代码没生效。
`tools/bootstrap.*` 已经在打包后紧跟 `--import`；手动调试时也要记得跑：

```bash
godot --headless --path . -s tools/pack_assets.gd
godot --headless --path . --import          # 少了这一步，画面不会变
```

## 7.5 验证

- 全量 18 套测试 **2119 项全过 0 失败**（`test_art_assets` 从 28 项加到 35 项：四向四行都有内容、背面不露脸、侧面只留半脸、左右朝向不同、九件宽版家具清单齐全且左右两格都有实体像素、室内图集 384×288）。
- 真实渲染截图（xvfb + opengl3）复核：农舍双人床/沙发/长桌/地毯连成整件，种子商店 3 格柜台是一条连续的台面，仓库两块地毯无中缝，扩建后的房子整屋进画面。
