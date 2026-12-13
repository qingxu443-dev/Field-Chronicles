# 户外美术重制记录（v0.6.8）

本轮把户外场景从「程序化生成占位图」换成素材包合成的正式图集，并修正了此前用户反复反馈的「画面发暗、像老版本」问题。

## 一、问题定位

- 代码一直是最新的（关键脚本 SHA256 与远端 HEAD 一致），但 `art/*.png` 由 `tools/gen_assets.gd` 在本地生成，属于纯色块占位图。
- 占位图饱和度低，加上 `ambient_light_color()` 在全天叠一层灰蓝光，正午也发闷。
- `art/*.png` 被 `.gitignore` 排除，克隆后本地生成，所以「代码新、画面旧」的现象会反复出现。

## 二、素材来源与许可台账

| 素材包 | 作者 | 来源 | 许可 | 是否入库 | 用途 |
| --- | --- | --- | --- | --- | --- |
| Pixel Top-down Farm Tileset 16px | reodesuxz | 素材包内 `LICENSE.txt` | 允许个人/商业项目使用、允许修改；**禁止转售、再许可、以独立素材包形式再分发（含修改版）**；禁止用于训练 AI 模型 | 原始包不入库，仅入库合成后的游戏图集 | 地面、河岸、土壤、作物、树木、道具、图标、建筑主体 |
| pipes.zip | Zoedoz | https://opengameart.org/content/pipes-and-tanks | CC0 1.0 Universal | 不入库 | P11 水管/水箱候选（本轮未使用） |
| automation pack.zip | sierrassets | https://sierrassets.itch.io/automation-tileset | 作者声明：允许商业/非商业游戏内使用；**禁止转售、禁止单独再分发素材包、禁止印制商品销售** | 不入库 | P11 自动化候选（本轮未使用） |

说明：
- automation pack 为 itch.io「Name your own price」免费获取，未取得个人账户下载历史或购买订单凭证，**不作为购买凭证记录**，仅记录公开来源页面与作者许可声明。
- 已核对文件大小与来源页面一致：pipes 27,433 字节、automation 171,735 字节。
- 入库的是合成后的游戏图集（游戏运行资产），不是素材包的再分发；源包仍保留在本地 `assets/packs/core/native/`（不入库）。

## 三、生成管线

`tools/pack_world_art.py`（Python + Pillow），输入 `assets/packs/core/native/{ground,soil,water,crops,nature,props,items,tools}`，输出到 `art/`：

| 图集 | 尺寸 | 说明 |
| --- | --- | --- |
| `terrain.png` + `terrain_spring/summer/autumn/winter.png` | 256×128（8×4，32px） | 坐标常量与 `farm_world.gd` 完全兼容，未改动任何代码坐标 |
| `soil.png` | 192×96（6×3，32px） | 程序化翻耕土，行=土质，列 0–2 干 / 3–5 湿 |
| `crops.png` | 256×192（8×6，32px） | 列=8 种作物，行 0 幼苗、1–4 生长、5 成熟；补齐原先缺失的第 6 行 |
| `objects.png` | 384×256（6×4，64px） | 树/灌木/石/道具/花，修复原先只有一行导致 6–23 号全空的问题 |
| `building_*.png` | house/warehouse/workshop 160×128；shop/storage/workroom 128×96 | 程序化绘制的石基木构建筑，尺寸与占地一致 |
| `item_icons.png` + `item_icons.json` | 256×160 | 补齐作物/种子/工具/家具图标，别名指向同族 |

河岸不再是素材包的硬边贴片，改为「水面 + 沙岸 + 起伏湿沙线」程序化过渡，避免拼接感。

## 四、环境光与演示田

- `ambient_light_color()`：7:00–18:30 纯白（不再叠灰蓝）；4:30–7:00 由暖光过渡到白天；18:30–22:00 转暖再转夜；雨天只做 5% 压暗。
- `_setup_demo()`：改为 4×4 地块式种植，整块同作物同长势，约两成地块轮作空置，避免整片田像壁纸。

## 五、验证结果（Windows 本机实跑）

| 测试 | 结果 |
| --- | --- |
| `test_runner` | 156 / 0 |
| `ui_smoke` | 93 / 0 |
| `test_environment` | 81 / 0 |
| `test_water_network` | 68 / 0 |
| `test_market_patch` | 43 / 0 |
| `test_construction` | 83 / 0 |
| `test_interaction` | 78 / 0 |
| `test_tools` | 81 / 0 |
| `test_art_assets` | 53 / 7（7 条全部为室内、玩家、UI 面板的历史遗留失败，本轮未触碰） |

截图：`--demo --noon --shot`、`--demo --noon --house --shop --river --shot`、`--demo --dawn --storm --shot`。

## 六、第二轮：室内、角色与 UI 收口

同一套管线补上了室内、角色立绘和 UI 九宫格，把上一轮遗留的 7 条历史失败全部关掉。

| 图集 | 规格 | 说明 |
| --- | --- | --- |
| `interior.png` + `interior.json` | 384×288（12×9，32px） | 名称表直接读 `data/interiors*.json`，55 个名字逐个绘制；宽版家具（床/沙发/地毯/长桌/操作台/餐桌/钢琴）另占 2 格，键名 `<name>#wide`；清单写入 `_meta.atlas_md5` 与图集指纹一致 |
| `player.png` | 128×128（4×4，32px） | 行=朝向（下/左/右/上），列=走路帧；正面整张脸、侧面半张脸、背面只有头发（零肤色像素），1/2 帧跨步位不同 |
| `ui_panel.png` / `ui_slot.png` / `ui_button.png` | 48×48 | 深色描边 + 木框 + 纸面的九宫格；面板边距 12、按钮 10，与 `ui_manager.gd` 的 StyleBoxTexture 一致 |
| `cursor.png` | 32×32 | 细描边光标 |

要点：

- 墙面贴图（`wall_face_*` / `wall_top_*`）会被逐格平铺，所以只留极淡的灰泥纹理，不画重线；否则整面墙会出现一条条横向“梁”。
- 挂墙道具 `wall_clock` / `wall_sconce` / `wall_shelf` 名字以 `wall_` 开头，路由时先匹配墙贴图白名单，再走家具分支，避免被画成一整块墙。
- 家具统一加一层椭圆接触阴影（地板/墙/门窗/挂画/地毯除外），不再像贴纸浮在地板上。

验证（Windows 本机实跑）：

| 测试 | 结果 |
| --- | --- |
| `test_art_assets` | **60 / 0**（上一轮 53 / 7） |
| `test_runner` | 156 / 0 |
| `ui_smoke` | 93 / 0 |
| `test_environment` | 81 / 0 |
| `test_water_network` | 68 / 0 |
| `test_market_patch` | 43 / 0 |
| `test_construction` | 83 / 0 |
| `test_interaction` | 78 / 0 |
| `test_tools` | 81 / 0 |

截图：`--demo --in-house --shot`（农舍）、`--demo --in-shop --shot`（种子商店）、`--demo --ui-bag --shot`（背包九宫格）。

## 七、室内镜头改为铺满屏幕

旧算法 `zoom = clamp(1.5 * 640 / 房间宽, 1.0, 1.5)` 是按「整间屋子进画面」写的，在 1280×720 下 20×11 的房间（640×352）只放大到 1.5 倍，可见范围 853×480 比房间还大，四周就露出大片黑底——截图里那块黑就是这么来的。

改为「铺满」算法：`zoom = max(视口宽 / 房间宽, 视口高 / 房间高)`，两轴取大者，房间必然盖住整个视口；宽高比不一致时只裁掉最外侧十几个像素（两侧墙的外沿），门窗、家具和可交互格全部在画面内。窗口大小变化时通过 `get_viewport().size_changed` 重算，拉伸窗口也不会再露黑边。

验证：`test_d6_integration` 新增两条断言（可见范围 ≤ 房间尺寸、相机边界等于房间尺寸），17 / 0；六间室内逐一真机截图，四角像素采样均落在墙/地板色上，无纯黑。

### 室内收起工具栏

铺满之后暴露的第二个问题：工具栏是底部居中的固定面板（y 634–698），而角色进门的落点就在门口那一格（屏幕 y≈650），半个身子正好被槽位挡住。

室内没有可耕的地，锄头、水壶、种子在屋里都用不上，所以进室内直接收起工具栏（`ui_manager.set_hotbar_visible(false)`），出屋自动恢复；`E 离开` 提示同时从 y 600 落到 y 656，不再压在角色身上。背包（Tab）、物品栏面板、冰箱容器都不受影响。

验证：`test_d6_integration` 再加两条断言（进屋工具栏隐藏、出屋恢复），**19 / 0**。

截图：`docs/development/screenshots/windows_interior_fullscreen_house.png`、`windows_interior_fullscreen_shop.png`。

## 八、已知遗留

- 室内家具是程序化绘制的，风格统一但细节密度低于素材包；后续若要更精致，可把 house 素材包接入 `pack_assets.gd` 的 `INTERIOR_ITEMS`。
- 新建筑尺寸（160×128）在部分默认落位与道路有轻微重叠，`buildings.json` 的 `default_cell` 未调整。
- `tools/gen_assets.gd` 仍会覆盖 `art/` 下的程序化图集；在改造它之前不要在正式构建流程里重跑。
- Android 仍未导出 APK、未真机验收（本机无 SDK/设备）。
