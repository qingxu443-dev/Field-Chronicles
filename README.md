<div align="center">

# 沃野纪事 · Field Chronicles

**2D 俯视角深度农业模拟经营 · 初步可玩版本 v0.1.0**

Godot 4.7.2 / GDScript / 1280×720 基准 / PC + Android 同一套逻辑

</div>

---

> 仓库：<https://github.com/qingxu443-dev/Field-Chronicles>
> 分支：`main`（可运行基线） / `dev`（日常开发）

## 〇、首次克隆：生成美术资源

本仓库**不提交 `art/*.png`**。全部美术（地形、土壤、作物、角色、建筑、UI）由 `tools/gen_assets.gd` 程序化绘制生成，同一份脚本每次跑出的字节完全一致（已用 MD5 比对验证 13 张图集全部相同），因此把「生成器」当源码管理、把「产物」当构建输出。

首次克隆后先跑一次：

```powershell
# Windows
pwsh -File tools/bootstrap.ps1          # 生成 + 导入
pwsh -File tools/bootstrap.ps1 -Test    # 顺便跑 67 项测试
```

```bash
# macOS / Linux（GODOT=/path/to/godot 可选）
bash tools/bootstrap.sh --test
```

脚本会找 Godot（或读环境变量 `GODOT`）、执行 `gen_assets.gd` 写出 13 张图集、再做一次 `--import`。之后才用编辑器打开工程。

## 一、如何运行

**编辑器**：用 Godot 4.7.2（或 4.3+）打开本目录下的 `project.godot`，按 F5。

**命令行**：

```
godot --path <本目录>
```

**演示模式**（自动把 308 格农田种满不同阶段的作物，用于快速看效果 / 截图）：

```
godot --path <本目录> -- --demo --shot          # 截图并退出，图存到 art/
godot --path <本目录> -- --demo --fps           # 输出场景 FPS 后退出
```

## 二、操作

| 操作 | PC | Android |
| --- | --- | --- |
| 移动 | WASD / 方向键 | 左下虚拟摇杆 |
| 使用当前工具 | 鼠标左键 / 空格 | 右下「用」 |
| 互动（商店/仓库/回屋） | E | 右下「交互」 |
| 切换工具 | 1-4 或点击工具栏 | 点击底部工具栏 |
| 背包 | Tab / I | 右下「背包」 |
| 地图 | M | — |
| 暂停菜单 | Esc | 右上「暂停」 |
| 时间倍速 | F | 暂停菜单 |
| 快速保存 / 读取 | F5 / F9 | 暂停菜单 → 保存/读取 |

Android 为横屏优先；界面按触屏重排（不是把 PC 界面缩小），所有输入最终都汇入 `InputManager`。
PC 上可在「暂停菜单 → 触屏操作：开」验证移动端控件。

## 三、已实现（对应任务书条目）

| 章节 | 实现情况 |
| --- | --- |
| 三 农业经营闭环 | 开垦 → 买种 → 播种 → 浇水 → 生长 → 收获 → 存仓 → 出售 → 再投资，多周期可连续进行 |
| 四 地图与场景 | 64×48 格开放农场：农舍、农田、草地、树林、河流、木桥、石块、仓库、商店、空地；TileMapLayer 分层（Terrain/Soil/Decor + y-sort Entities），独立碰撞层 |
| 五 角色与操作 | CharacterBody2D 角色、摄像机跟随与边界、缩放；PC 键鼠 + 触屏摇杆，统一 InputManager |
| 六 农业系统 | 8 种作物 + 3 个变种（共 11 个品种）；每株 5–6 个生长阶段；生长受时间/温度/湿度/土壤/肥力影响；三种土壤（砂土/黏土/壤土）保水与生长效率不同；4 件真实生效的工具 |
| 七 时间与天气 | 分/时/日/四季（每季 14 天）/年、昼夜色调、晴/多云/雨/雷雨、温度曲线；降雨补水、高温蒸发、季节限制种植；暂停/1x/2x/4x；退出后时间停止 |
| 八 库存与经济 | 背包 24 格 + 农场仓库、种子购买、农产品出售、季节溢价与每日价格浮动、资金不足拦截 |
| 九 建筑 | 农舍（睡觉推进到次日）、仓库、商店、农田、道路；建筑为独立碰撞体 + 位置数据，可扩展到温室/加工厂 |
| 十 UI 与美术 | 统一田园色系像素风；作物各阶段外观不同；工具栏/背包/商店/仓库/暂停/存档面板；操作有 Toast 反馈 |
| 十一 技术架构 | GameManager / TimeManager / WeatherManager / SoilManager / CropManager / InventoryManager / EconomyManager / BuildingManager / SaveManager / SimulationScheduler / InputManager / WorldManager 十二个模块 + 4 个 JSON 数据文件；模拟集中在 SimulationScheduler，每株作物无独立 `_process` |
| 十二 存档 | 4 槽位（0 自动 + 3 手动）、版本号、原子写入、损坏与版本不兼容拦截、日期/位置/资金/背包/仓库/土地/作物/建筑全量保存 |
| 十三 性能 | 308 株 × 10 天集中模拟 2.2 s；308 株场景实测 240 FPS（PC，见测试报告） |

## 四、目录结构

```
FieldChronicles/
├── project.godot               # 工程配置 + autoload + 1280×720 + 横屏
├── main.tscn                   # 入口场景（Main.gd 组装世界/玩家/UI）
├── icon.svg
├── export_presets.cfg          # Windows Desktop / Android 导出预设
├── scripts/
│   ├── main.gd                 # 启动、新游戏/读档、全局按键、调试截图
│   ├── core/
│   │   ├── game_manager.gd     # 全局状态、提示、UI 阻塞
│   │   ├── time_manager.gd     # 日历、季节、时间倍速
│   │   ├── weather_manager.gd  # 天气与温度曲线
│   │   ├── simulation_scheduler.gd  # 集中式农业模拟调度
│   │   ├── input_manager.gd    # PC/触屏统一输入
│   │   ├── save_manager.gd     # 多槽位存档
│   │   └── world_manager.gd    # 坐标约定、地图尺寸、农田区域
│   ├── world/
│   │   ├── farm_world.gd       # 地形/农田/物件/建筑/作物表现
│   │   ├── soil_manager.gd     # 农田逻辑网格（开垦/湿度/肥力/土壤类型）
│   │   ├── crop_manager.gd     # 作物定义、生长模型、收获结算
│   │   ├── building_manager.gd # 建筑放置与交互点
│   │   ├── building.gd         # 建筑实体（精灵 + 碰撞 + 交互点）
│   │   └── player.gd           # 角色移动、工具、互动
│   ├── systems/
│   │   ├── inventory_manager.gd
│   │   └── economy_manager.gd
│   └── ui/
│       ├── ui_manager.gd       # HUD / 工具栏 / Toast / 面板调度
│       ├── ui_panels.gd        # 背包 / 仓库 / 商店 / 暂停 / 存档
│       ├── touch_controls.gd   # 虚拟摇杆与触屏按钮
│       └── map_view.gd         # M 键地图
├── data/
│   ├── crops.json              # 11 个栽培品种（季节/周期/阶段/温湿/产量/价格）
│   ├── soils.json              # 3 种土壤参数
│   ├── items.json              # 工具与特殊物品
│   └── buildings.json          # 建筑尺寸/贴图/交互/默认位置
├── art/                        # 程序化生成的像素素材（可整体替换）
├── tools/gen_assets.gd         # 素材生成器（可重复运行）
├── tests/
│   ├── test_runner.tscn/.gd    # 玩法与系统集成测试（51 项）
│   └── ui_smoke.tscn/.gd       # UI 与工具链冒烟测试（16 项）
└── docs/                       # 测试报告、素材接入说明、交付记录
```

## 五、存档

- 位置：`user://saves/slot_0.json`（自动）、`slot_1..3.json`（手动）。
- 结构：`version / saved_at / calendar / weather / economy / inventory / soil / buildings / player`。
- 写入先写 `.tmp` 再原子替换；解析失败或版本不符时拒绝读取并保留原文件。
- 每天清晨（`day_started`）自动存档；关闭窗口时也会触发一次自动存档。

## 六、已知问题

1. 本机没有 Godot 导出模板与 Android SDK，**未实际产出 .exe / .apk**；工程内已配好两个导出预设，装好模板后可直接「项目 → 导出」。
2. 美术为程序化生成的**临时原创素材**（统一风格、可运行），已记录生成脚本，后续可整体替换为正式素材包。
3. 存档为 JSON 明文，未加密也未做校验和。
4. 无音效与背景音乐。
5. 触屏摇杆逻辑已实现但**未在真机验证**，只在 PC 上以鼠标模拟过。
6. 面板按 1280×720 固定布局，超宽屏会有留白。
7. 尚无育种、加工、动物、多人等后续系统。

## 七、后续建议

1. 接入正式素材包（见 `docs/网盘素材接入说明.md`），把 `art/` 替换为同尺寸图集即可，`farm_world.gd` 的图集坐标表集中在一处。
2. 加 `Fertilizer` 与轮作加成，把 `SoilManager.fertility` 的恢复逻辑做成可见的休耕机制。
3. 作物生长改为按「有效积温」计算，让季节与昼夜温差真正影响成熟日期。
4. 建筑扩展：温室（季节屏蔽）、加工厂（原料→成品）、种子库。
5. 存档加缩略图与校验和，UI 增加存档卡片。
6. 导出 Android 前先跑真机触屏与切后台存档测试。
