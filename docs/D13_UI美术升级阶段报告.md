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
| test_art_assets（新增） | 28 |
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
| **合计** | **2112** |

全部 0 失败。新增断言的定位：任何图集尺寸/清单与代码常量脱节（例如加了家具却没进图集、作物多一段却没加行）都会直接失败。

## 五、已知限制

1. **角色只有单帧**：素材包没有四向行走帧，`player.png` 是同一帧做位移起伏，四方向看起来一样；要真四向需要自绘背面/侧面帧。
2. **家具单格化**：素材是 16×16 家具，床/沙发/餐桌在数据里占两格，视觉上是两件相邻家具，不是一张双人床；要合并成大件需扩图集清单支持 2×1 区域，改动会牵动碰撞与存档里的家具坐标。
3. **室内仍是固定布局**：本次只补装饰与坐标，不做家具自由摆放/旋转。
4. **UI 只完成素材接入与两处布局修复**：面板配色仍是 D12 的 parchment 主题，未做设计 token 化的组件库。
5. **素材授权边界**：`assets/packs/` 不入库、不随发布包分发；发布包里只有本项目合成后的图集与文档，符合“禁止再分发素材原件”的条款。

## 六、下一步建议

1. 真四向角色：用 house/forest 的人物素材补背面帧，或手绘 3 帧/方向。
2. 大件家具支持：`interior.json` 条目可选 `[x,y,w,h]`，室内按占地摆放，配套改碰撞与存档容错。
3. 面板组件化：把面板/按钮/分隔线抽成 Theme 与 9-patch，统一 UI 视觉语言（规格 U2/U5 剩余部分）。
4. 换季表现：夏季/秋季/冬季地形已生成，可在换季时加一次短暂过渡（落叶/雪覆盖）。
