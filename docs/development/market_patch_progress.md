# 市场与贸易系统剩余功能及 UI 美术补丁｜实施记录

日期：2026-12-13
仓库：`qingxu443-dev/Field-Chronicles`
基线分支：`feat/market-order-partial`
基线提交：`8392eff003963faabcfb9ee72f10f264f2be6a3b`
Godot：4.7.2 stable

## 1. 基线审计

- 分支相对 `dev` 领先 37 个提交，`dev` 是当前 HEAD 的祖先；工作区在开工时干净。
- 市场权威仍是 `EconomyManager`（报价、资金、流水）与 `MarketManager`（库存、商户、订单、合同、摊位），没有新增第二套货币或库存账本。
- 存档总版本保持 `SAVE_VERSION = 14`；市场块从 v7 升到 v9，旧块缺省字段按默认值恢复。
- `test_art_assets` 原先只检查图集几何与室内清单，没有资源来源、许可证、唯一 ID、候选状态检查。

逐项状态（本轮开工前）：

| 项目 | 状态 |
| --- | --- |
| 分类筛选 | 未实现 |
| 报价历史 | 未实现 |
| 批量买卖 | 仅单件 UI，服务层已支持单商品数量事务 |
| Android 单列 | 未实现，市场行固定横排 |
| 营业时间 | 未实现 |
| 雇员模型 | 未实现 |
| 自动补货 | 已有批发采购，但没有预算/阈值/失败原因 |
| 合同信用/追偿 | 仅有 `unpaid_penalty` 累计，没有 claim 生命周期 |
| 正式美术清单 | 未实现 |

## 2. 本轮实现

### 市场 UI

- 分类筛选从 `economy_catalog.json` 的 `category` 读取，不在 UI 维护第二份分类表；支持全部、种子、农产品、加工品、工具、家具、其他、无结果提示与清除筛选。
- 筛选状态与批量数量分开保存；切换分类不重置数量。
- 报价历史来自 `MarketManager.quote()` 实际返回的 `quote_id`，按商户/商品/方向/报价 ID 去重；每商品最多 48 条，全局最多 512 条，随存档保存。旧存档没有历史时显示“暂无历史记录”，不回填。
- 批量交易只开放**单商品数量交易**：`buy(item, qty)` / `sell(item, qty)` 已有原子事务与 `transaction_id` 幂等；多商品整批事务没有实现，UI 也没有伪装成多商品批量。
- 窄屏（视口宽度 < 820）商品行改为纵向卡片；详情、数量、价格、库存和操作在同一卡片内。PC 宽屏保留横排。
- 市场面板新增商户状态、当班雇员、工资、合同信用、追偿、雇员与补货异常、报价历史。

### 商户经营

- 新增 `data/merchants.json`：营业档案、雇员、补货规则。所有时段、工资、预算、阈值都标注为待平衡参数。
- 营业状态由 `TimeManager` 世界时间与 `world_weekday()` 计算；玩家买卖入口先校验营业状态，闭店返回原因和下次开门时间。合同、家庭消费、补货等后台结算不受闭店中断。
- 雇员工资在每个世界日结算一次，从商户资金扣到系统工资账本 `wage_pool_total()`，不进入玩家钱包；资金不足记未付，不产生负余额。
- 自动补货仍从批发行采购，新增每商户日预算、库存阈值配置、补货失败原因记录；库存与资金同时转移，不凭空生成。
- 雇员当前只实现“当班状态 + 工资 + 服务容量字段”；服务容量尚未接入实际吞吐/排队，属于后续平衡项。

### 合同信用与追偿

- 信用档案按履约主体记录：合同天数、按期、部分、违约、违约次数、缺货件数、未结金额、最近事件日、状态与恢复提示。
- 违约按“按期 / 部分交付 / 完全缺货”区分；对方违约目前没有对应合同类型，未虚构扣玩家信用。
- 每次缺货生成 `claim_<合同>_<日>`；已即时扣款的部分记为已付，剩余进入 `OPEN`；全额付清为 `SETTLED`。
- 追偿通过 `EconomyManager.debit` 与统一流水支付；资金不足时只支付现有余额，不允许负余额；同一 `transaction_id` 幂等。
- 未实现宽限期、利息、争议、豁免、信用分分值；恢复路径是“结清 + 连续按期交付 3 天”。

### 美术

- 新增 `data/art_manifest.json`：24 个当前工程内正式素材，登记 `asset_id`、路径、来源、作者、许可证、状态；候选包单列，未导入的不进入 `approved`。
- 补充 `flour`、`bread`、`jam` 三个 32×32 图标到 `art/item_icons.png`，并写入 `art/item_icons.json`；清理了 4 个没有对应物品定义的孤立图标键。
- `test_art_assets` 新增清单路径、来源/许可字段、asset_id 唯一性、候选包登记、图标映射孤立 ID 检查。
- 用户提供的 `pipes.zip`、`automation pack.zip` 等资源包未在本仓库内逐文件复核，因此只登记为 candidate；没有把候选素材当成正式美术。

## 3. 测试与证据

- `test_market_patch`：43 项，覆盖营业时间、工资守恒、补货预算/失败原因、报价历史去重与商户隔离、单商品批量幂等、信用/追偿/部分支付、存档往返。
- `test_market`：125 项。
- `test_market_multi_shop`：32 项。
- `test_contract`：28 项。
- `test_household`：24 项。
- `test_production_chain`：15 项。
- `test_economy_simulation`：12 项。
- `ui_smoke`：73 项。
- `test_art_assets`：60 项。
- 全量回归结果见提交说明与 `docs/development/overnight_water_market_progress.md`。
- Windows 本机（Godot 4.7.2、RTX 5060 / OpenGL Compatibility）复跑：`test_market_patch` 43/0、`test_market` 125/0、`ui_smoke` 73/0、`test_art_assets` 60/0。

## 4. Windows 本机验收记录

- 代码源：`d19301d` 快照，解压到 `C:\Users\26676\Doubao\chats\2026-12-12\new-chat\FieldChronicles-mkt`。
- 资源：用 `tools/bootstrap.ps1` 调用 `tools/pack_assets.gd` 打包本地已授权素材包，再 `--import`。
- 首次失败：`test_art_assets` 59/1，失败项 `approved 资源路径全部存在 ["art.cursor"]`。根因是 `cursor.png` 只由 `gen_assets.gd` 生成，`pack_assets.gd` 的干净克隆路径不生成；Windows 全新解压暴露了 Linux 工作区残留文件掩盖的问题。已在 `pack_assets.gd` 补齐光标生成，复测 60/0。
- 实机启动：游戏窗口正常创建，世界、HUD、时间条与像素素材渲染正常，无脚本错误。
- 市场面板：通过 `FC_UI_MARKET=1` 调试入口在 Windows 实际渲染，确认商户状态、当班雇员/工资、分类下拉、数量框、行情列表与“买 1”按钮可见；另以 480×800 窗口验证窄屏布局能进入市场面板。
- 证据截图：`art/screenshot_windows_market.png`、`art/screenshot_windows_market_narrow.png`（截图属本地验收产物，按 `.gitignore` 不入库）。
- 边界：本轮 GUI 只做“实际启动 + 面板渲染”验收；买/卖/订单交付/存档读档的点击全流程由 Windows headless 自动化套件覆盖，尚未做人工逐按钮点测。
- CI 补充：`d19301d` 的 Windows 作业通过，Linux 作业在 `Version consistency` 失败；原因是 `export_presets.cfg` 仍为 0.6.7.0 / code 67，而 `project.godot` 与 README 已升到 0.6.8。已在 `a719abf` 统一为 0.6.8.0 / code 68，本地 `tools/check_version.py` 通过。

## 5. 明确未完成

- Android 真机/模拟器验收；当前只有窄屏布局代码与 Windows/Linux headless。
- Windows 人工逐按钮点测（买卖、订单交付、存档读档）；当前完成实际启动/面板渲染与 headless 自动化，不等同人工点测。
- 雇员的实际经营效果（服务容量/排队/效率）与雇佣/解雇 UI。
- claim 的争议、豁免、宽限期、利息、信用恢复数值。
- 候选美术包的逐文件许可复核与正式替换。
- 市场分类筛选在 Android 触屏上的 44dp 触控区实测。

## 6. 参数边界

以下均为待平衡参数，不是最终设计：

- 营业时段与休息日：`data/merchants.json`
- 雇员工资、班次、服务容量：`data/merchants.json`
- 补货阈值、日预算：`data/merchants.json`
- 合同单价、日供货量、违约金：`data/contracts.json`
- 家庭工资、预算、需求：`data/households.json`
- 批发折扣、批发行资金：`data/market.json`

## 7. 多商品批量交易（本次完成）

- 服务层：`MarketManager.normalize_batch/preview_batch/buy_batch/sell_batch`，统一预检、一次结算、任一失败整笔回滚、同 `tx` 幂等；交易日志用 `lines` 记录每行商品，报表按商品聚合且整批只计 1 笔交易。
- UI：市场面板新增“批量交易车”，支持加入批次、加减数量、移除、清空；方向变更清空旧车，预检失败禁用提交并显示原因，提交 token 防双击重复结算。
- 自动化：`tests/test_market_batch.gd` 52/0；`ui_smoke` 80/0（新增交易车渲染、加入、清空断言）；`test_market` 125/0、`test_market_patch` 43/0、`test_market_multi_shop` 32/0 回归通过；`test_artgen_config` 18/0。
- 注册：`test_market_batch` 与 `test_artgen_config` 已加入 `tools/bootstrap.sh` / `tools/bootstrap.ps1`。
- 未完成：Windows 交易车 GUI 点测与截图；Android 真机验收；批量交易与合同退款的组合场景仍待补测。


## 8. 合同争议、雇员吞吐、工坊管理站与耐久（本轮完成）

- 雇员服务吞吐（`ac76e2c`）：每日容量 = `base_units_per_day` + 当班雇员 `service_capacity × units_per_capacity`；只限制玩家买卖件数，批量整笔计量，失败不计，日切清零，随存档保存。`test_market_service` 25/0。
- 合同宽限/利息/争议/信用（`72dd4d4`）：`grace_days`、`interest_daily_bps`、`dispute_window_days`、`dispute_review_days`、信用分与连续履约奖励；奖励由合同商户资金支付，保持守恒。`test_contract_dispute` 31/0，`test_contract` 28/0。
- 工坊管理站（`6308305`）：`FacilityAdmin` 统一设施台账、统计、停用/启用、检修；工坊 `(5,5)` 木桌接入 `facility_station`；`test_workshop_station` 30/0，`test_interaction` 78/0。
- 设施耐久（本轮）：`FacilityDurability` 自动加载；耐久写入设施 `configuration` 并随存档；基础设施/生产设施/工坊按世界日磨损，住宅与仓库不因时间磨损；耐久归零故障并停泵；工坊故障阻断加工、运行时暂停推进、完成加工按 `facility_wear` 磨损；检修检查并一次扣除背包材料，不足整笔失败。`test_facility_durability` 28/0；管理站/UI 回归 30/0、89/0。
- 新增配置 `data/facility_maintenance.json`，所有 `max`、`wear_per_day`、`repair_amount`、`repair_warn_ratio`、检修材料均为待平衡参数。
- 测试注册：`test_facility_durability` 已加入 `tools/bootstrap.sh`、`tools/bootstrap.ps1` 与 CI Windows 套件；CI 同时补入此前遗漏的 `test_market_service`、`test_contract_dispute`、`test_workshop_station`。

### 明确未完成

- 水网 12 类设施统一诊断面板与故障原因聚合。
- ARTGEN 执行器、固定 Seed、预览验证与正式素材替换。
- Windows 本机同步最新代码后的 GUI 点测与截图；Android 真机验收（无 SDK/设备）。
- 检修材料初始供给与“首次免费检修”规则未定。
- `test_water_network` 的 30 天湿度断言存在随机波动（多次运行 68/0 与 67/1 交替），属既有测试不稳定，待单独修复为确定性天气，不删除有效断言。


## 9. 水网 12 类统一诊断（本轮完成）

- 新增 `scripts/water/water_diagnostics.gd`（`class_name WaterDiagnostics`），只读聚合 `WaterNetwork`、`FacilityNetwork`、设施实例与耐久，不写水量、不改状态、不新增调度器。
- 覆盖规格列出的 12 类问题：水源缺失、管道断开、管道堵塞、水泵未启动、水泵供水不足、水箱为空、水箱已满、阀门关闭、设施损坏、灌溉范围无作物、设施连接错误、水网容量不足。
- 每条问题固定输出：问题名、位置、影响范围（网络 ID + 成员数）、原因、解决建议、错误/警告/提示级别。
- 网络级容量问题按网络去重；设施损坏优先于启动提示，避免同一设施重复报“未启动”。
- UI：设施管理新增“查看 12 类水网诊断（N）”入口；工坊管理站新增“水网诊断”入口；新面板显示汇总、问题卡片、水网总览与返回设施管理。
- 水网接口新增只读 `pump_source_ok()`；诊断不修改水网命令语义。
- 测试：`test_water_diagnostics` 47/0；`test_water_network` 68/0（固定温和天气、给测试泵足够耐久，隔离耐久套件）；`test_water_valve` 44/0；`test_water_save` 28/0；`test_facility_interaction` 25/0；`ui_smoke` 93/0。
- 注册：`test_water_diagnostics` 加入 `tools/bootstrap.sh`；Windows `bootstrap.ps1` 与 CI Windows 套件补入水网 5 套件。

### 已知限制

- “管道堵塞”目前读取设施 `configuration.blocked`，游戏内还没有堵塞事件源；导入存档/后续事件系统可直接使用该诊断。
- “灌溉范围无作物”按覆盖范围内是否存在已开垦且已播种的地块判断，不等同于逐格需水量验证。
- 多水源压力/优先级与 Android 触控验收仍未完成。


## 10. ARTGEN 预览生成管线（本轮完成）

- 新增 `tools/art_generation/core/visual_profile.gd`：类型化读取 tile/object 尺寸、季节色板、描边、纹理密度与像素簇。
- 新增 `tools/art_generation/core/generator_registry.gd`：显式白名单，只注册 `terrain_atlas 1.0.0`；不接受配方提供脚本路径或表达式。
- 新增 `tools/art_generation/generators/terrain_atlas_generator.gd`：固定 Seed 生成 4 季 256×128 地形预览图集（8×4 格、32px）。
- 新增 `tools/art_generation/core/artgen_executor.gd`：配方/Profile 交叉校验、生成器解析、固定 Seed 生成、原子写入 `res://artgen_preview/`、PNG 签名/尺寸/大小校验、`generation_report.json` 报告。
- 新增 `tools/artgen_run.gd` 命令行入口；`artgen_preview/` 已加入 `.gitignore`，不入库。
- 测试：`test_artgen_config` 18/0；`test_artgen_pipeline` 46/0，覆盖白名单、未知生成器、版本不匹配、缺失 Profile、4 张输出、报告 JSON、二次生成逐字节一致、`res://art/terrain.png` 哈希不变。
- 实际生成并人工查看 `terrain_spring.png`：图集尺寸 256×128，地形色块、描边与像素纹理可辨识。
- 运行方式：`godot --headless --path . --script res://tests/test_artgen_pipeline.gd`；生成入口见 `tools/art_generation/README.md`。

### 边界

- 这是预览管线，不是正式美术替换；执行器不写 `res://art/`，不改变运行时贴图路径。
- 目前只有 `terrain_atlas` 一个生成器；设施、图标、角色生成器尚未注册。
- 预览图未做人工美术验收，也未进入 Android 导出验收。
