# Windows / Android 验收记录

日期：2026-12-13（Asia/Shanghai）
分支：`feat/market-order-partial`
Godot：4.7.2

## 结论先行

- **Windows 本地图形实机：已执行并通过启动验收。** Godot 4.7.2 在本机打开真实窗口，窗口标题为 `沃野纪事 Field Chronicles (DEBUG)`，主场景正常渲染；截图见 `docs/development/screenshots/windows_gui_boot.png`。
- **Windows 本机 headless 与自动化：已通过。** 启动 smoke 退出码 0、无脚本错误；16 个核心套件 532 项 0 失败；`ui_smoke` 93/0；交互矩阵 `test_pet` 86/0；ARTGEN config 18/0、pipeline 46/0。原始结果见 `docs/development/windows_local_suites.log`。
- **Windows CI headless：已通过。** run 49075293995（提交 `d64857a`），Linux 与 Windows 作业均成功。
- **Android：未开始，缺 SDK 与设备，保留待验收清单。**

## 2026-12-13 15:00 最新完整导出复验（`6c5fd1f`）

此前本机目录 `FieldChronicles-dev` 是 `425e5fc` 的导出副本，只覆盖了 `farm_world.gd`、`main.gd`、`test_environment.gd` 三个文件，**不能代表最新代码**。本轮已从 `6c5fd1f` 重新导出完整工程到 `FieldChronicles-latest`，恢复正式美术并重新导入后复验：

- Git HEAD：`6c5fd1f`（`fix(world): brighten dawn ambient and add storm preview switch`）。
- Windows 本机 `test_environment`：**79 项通过 / 0 失败**，日志 `win-test_environment_latest3.log`。
- GUI 实机截图：`docs/development/screenshots/windows_dawn_storm.png`，标题栏为 `第 1 年·春季·第 1 天 06:09 雷雨 11°C`。
- 复现命令：`Godot_v4.7.2-stable_win64.exe --path . -- --demo --dawn --storm`。
- 注意：`git archive` 不包含未跟踪的 `art/*.png`。完整导出后必须执行 `tools/gen_assets.gd`、`tools/pack_assets.gd` 与 Godot 编辑器导入，或复制已有正式美术，否则场景会因缺少图集而发黑。

## Windows 本地执行记录（2026-12-13 14:15–14:45）

工具通道恢复后在本机 `LAPTOP-52D4UC5K` 实际执行：

```powershell
# 1. 取最新分支快照并解包到
#    C:\Users\26676\Doubao\chats\2026-12-12\new-chat\FieldChronicles-dev
# 2. 生成占位美术
Godot_v4.7.2-stable_win64.exe --headless --path . -s tools/gen_assets.gd
# 3. 导入
Godot_v4.7.2-stable_win64.exe --headless --editor --quit --path .
# 4. headless 启动
Godot_v4.7.2-stable_win64.exe --headless --path . --quit-after 240
# 5. GUI 实机启动（真实窗口，非 headless）
Godot_v4.7.2-stable_win64.exe --path .
```

结果：

- 导入退出码 0；生成美术退出码 0。
- headless 启动退出码 0，`win-boot.err` 无 `SCRIPT ERROR / Parse Error / Failed to load`。
- GUI 进程保持运行，`MainWindowTitle=沃野纪事 Field Chronicles (DEBUG)`，窗口尺寸 1302×776（DPI 感知），截图成功。
- 16 个核心套件全部 `exit=0`，合计 532 项 0 失败。
- `ui_smoke` 93/0；`test_pet` 86/0。
- ARTGEN config 18/0、pipeline 46/0。

注意：以上是 **Windows 本机启动与自动化验收**。截图只证明主场景真实渲染，不等同于人工逐项点测所有面板；市场买卖、订单交付、存档读档和水网操作由对应自动化套件证明。

历史问题：2026-12-13 早间该环境曾持续返回 `agent_id is present on a tool call whose send is already running on the legacy track.` / `agent_id_on_legacy_route`，当时没有执行任何本机命令；该阻塞已在本轮恢复。

## Windows 本地验收命令（可复现）

```powershell
cd <Field-Chronicles 仓库目录>
& "C:\path\to\Godot_v4.7.2-stable_win64.exe" --version
& "C:\path\to\Godot_v4.7.2-stable_win64.exe" --headless --path . --quit-after 240 *> windows-boot.log
Get-Content windows-boot.log
& "C:\path\to\Godot_v4.7.2-stable_win64.exe" --headless --path . res://tests/test_household.tscn
& "C:\path\to\Godot_v4.7.2-stable_win64.exe" --headless --path . res://tests/test_contract.tscn
& "C:\path\to\Godot_v4.7.2-stable_win64.exe" --headless --path . res://tests/test_production_chain.tscn
& "C:\path\to\Godot_v4.7.2-stable_win64.exe" --headless --path . res://tests/test_economy_simulation.tscn
```

本地 GUI 人工点测仍需确认（本轮只完成启动与截图）：
1. 主场景启动无脚本错误；
2. 水网面板能打开，泵/阀门状态可读；
3. 存档写入后读档，水网与市场库存恢复；
4. 市场买入、卖出、订单交付、合同接受、摊位上架可操作；
5. 1280×720 与窗口缩放无布局溢出。

## Windows CI headless

`.github/workflows/ci.yml` 新增 `windows-headless`：

- `runs-on: windows-2022`
- 下载 `Godot_v4.7.2-stable_win64.exe`
- 启动冒烟：`--headless --path . --quit-after 240`
- 核心套件：`test_household`、`test_contract`、`test_market_patch`、`test_market_batch`、`test_production_chain`、`test_economy_simulation`、`test_market_multi_shop`、`test_market_service`、`test_contract_dispute`、`test_workshop_station`、`test_facility_durability`、`test_water_network`、`test_water_save`、`test_water_valve`、`test_water_diagnostics`、`test_facility_interaction`
- ARTGEN 套件：`test_artgen_config`、`test_artgen_pipeline`
- 日志作为 `windows-logs` artifact 上传

CI 实际运行结果（run 49075293995，提交 `d64857a`）：

- Windows boot smoke：通过。
- `test_household`：24 / 0。
- `test_contract`：28 / 0。
- `test_market_patch`：43 / 0。
- `test_market_batch`：52 / 0。
- `test_production_chain`：15 / 0。
- `test_economy_simulation`：12 / 0。
- `test_market_multi_shop`：32 / 0。
- `test_market_service`：25 / 0。
- `test_contract_dispute`：31 / 0。
- `test_workshop_station`：30 / 0。
- `test_facility_durability`：28 / 0。
- `test_water_network`：68 / 0。
- `test_water_save`：28 / 0。
- `test_water_valve`：44 / 0。
- `test_water_diagnostics`：47 / 0。
- `test_facility_interaction`：25 / 0。

这项证明的是 **Windows 操作系统上的 headless 运行**，不证明本机显卡、窗口、输入设备或 Android。

## Android 待验收清单

- [ ] 安装 Android SDK / build-tools / JDK，配置 Godot Android export preset。
- [ ] 导出 debug APK，安装到真实 Android 设备。
- [ ] 启动、存档权限、返回键、触摸摇杆与按钮。
- [ ] 市场面板单列布局：商户切换、合同、摊位、报表不横向溢出。
- [ ] 水网面板在小屏可滚动，泵/阀门操作命中区域足够。
- [ ] 后台切换/杀进程后读档，水网、市场、家庭、合同状态一致。
- [ ] 记录设备型号、Android 版本、APK 版本与截图。

---

## 2026-12-17 v1.35.0「炉边小馆」Windows 本机复验（LAPTOP-52D4UC5K）

- 环境：Windows 11 本机，Godot 4.7.2 stable，GPU `NVIDIA GeForce RTX 5060 Laptop GPU` / OpenGL 3.3；工程来源：从 `FieldChronicles-v1.35.0-交付包.zip` 解压 `source/` 后在 Windows 本机重新导入（`--headless --editor --quit` 退出码 0）。
- **Windows 真实窗口渲染**：`Godot_v4.7.2-stable_win64.exe --path <source> -- --town-shop-view --shop-view=display --shot` 退出码 0，自动保存真实窗口截图 `docs/development/screenshots/v1.35.0_town_shop_display_windows.png`（1280×720，六格橱窗面板正常显示、文字完整、按钮可读）。
- **Windows 本机 headless 自动化（全部通过，原始日志在 `docs/development/windows_evidence_v1.35.0/`）**：
  - `test_town_shop`：`炉边小馆通过 100 / 失败 0`
  - `test_alderbrook`：`Alderbrook 通过 158 / 失败 0`
  - `ui_smoke`：`UI 通过 125 / 失败 0`
  - `--town-shop-smoke`：`[town-shop-smoke] RESULT OK`（含 `save ok=true owned_in_save=true pending_in_save=0 ledger_in_save=1`）
  - `--map-smoke`：`[smoke] RESULT OK`
- 人工验收建议（真机触屏/鼠标逐项点测）：村镇沿炉边巷走到小馆门口 → 购房契约确认扣 28,000 金 → 进店陈列台选菜上架/补货/取出/切三档定价 → 回农舍睡到次日 00:00 看结算提示 → 回店收银台看账本并「全部领取」。

### Android 待验收清单（v1.35.0）

- 安装 `FieldChronicles-1.35.0.apk`（versionCode 1350 / versionName 1.35.0）。
- 村镇找到炉边小馆，确认小馆建筑、炉边巷与交互提示正常显示；点击买房后金币扣除正确。
- 摊位面板六格卡片、选菜列表、三档切换按钮、收银台账本在横屏触控下可滚动、可点按、不误触移动。
- 睡觉到次日 00:00 自动结算，回店领取后钱袋增加；退出重进后小馆仍为已购状态且橱窗/账本保留。
