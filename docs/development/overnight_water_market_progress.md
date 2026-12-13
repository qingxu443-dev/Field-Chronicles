# 通宵开发进度：水设施收口与市场核心（2026-12-13）

## 约束与基线

- 项目：Field Chronicles《沃野纪事》，Godot **4.7.2**。
- 分支策略：本轮在独立任务分支开发，**不 force push、不改写远端历史、不合并未经检查的 P1–P5**。
- 水设施基线：`feat/infra-p6-water-full` @ `6518b36`。
- 存档版本：v13。
- 货币：1 ACR（榆冠）= 100 ALF（榆叶）；旧 1 金币 = 1 ALF，数值 1:1 迁移。
- 验收口径：Linux headless 自动化通过 ≠ Windows/Android 实机通过；实机项统一标“待实机验收”。

## Git / CI 记录（本轮）

- `feat/infra-water-market-core` @ `956420b`：CI run 49012457245 成功。
- `feat/market-multi-merchant` @ `417fb5f`：代码 `eb2e034` run 49013304599、文档 `417fb5f` run 49013604355 均成功。
- `feat/market-order-partial` @ `0217cae`：部分交付，CI run 49014357897 成功。
- `feat/market-order-partial` @ `04e6d2a`：商户资金账本，CI run 49015490887 成功。
- 所有推送均为普通快进推送，未 force push，未改写共享历史。

## W1 水网接入总存档（v12 → v13）

状态：**已实现，自动化通过**。

修改文件：

- `scripts/water/water_network.gd`
  - 水网存档块 schema 2，保存手动泵 `active` / `source_id`。
  - 读档优先恢复 `pump_states`，旧 `pump_sources` 保持兼容。
  - 设施不是 active 状态时泵强制 inactive，并记录 `pump_inactive_facility`。
- `scripts/facilities/facility_build_service.gd`
  - 新增 `serialize/deserialize`，保留最近 256 条建设/拆除操作与 `_op_seq`。
  - 同一 `operation_id` 跨重启不重复落地、不重复扣料。
- `scripts/core/save_manager.gd`
  - v12 接入 `water` 与 `facility_operations`；读档顺序为建设数据 → 水网 → 建设操作历史。
  - v13 增加货币元数据与 `_migrate_12_to_13`：旧金币数值不缩放，补 `currency:"ALF"`、`alf_per_acr:100`、`legacy_migrated:true`、空 ledger / tx 缓存。
- `tests/test_water_save.gd` / `.tscn`
  - 覆盖 v11→v12 迁移、泵 active/水箱/阀门读档恢复、关阀断流后复通、建设操作跨重启幂等。
- `tests/test_water_network.gd`
  - 手动泵 active 跨存档恢复断言改为 true。
  - 30 天累计实际灌溉，中途压干目标格后验证下一 tick 恢复。
- `tools/bootstrap.sh`：注册 `test_water_save.tscn`。

自动化结果（本轮）：

- `test_water_network`：68 / 0。
- `test_water_save`：28 / 0。
- `test_save_safety`：80 / 0。
- `test_migration`：35 / 0。

## M1 货币与经济社会

状态：**已实现，自动化通过**。

修改文件：

- `scripts/systems/economy_manager.gd`
  - ALF 为权威整数单位；`money` 语义改为 ALF。
  - 新增 `debit/credit`、资金流水 `ledger`、请求级幂等 `_tx_cache`。
  - `format_money()` 输出“1 榆冠 01 榆叶”。
  - 统一经济目录优先，未登记商品回退作物/物品旧配置。
- `data/economy_catalog.json`：新增 34 个商品，含 ACR/ALF 元数据、基准买卖价与能力标记。
- `tests/test_economy_currency.gd` / `.tscn`
  - 覆盖格式化、负余额拒绝、tx 幂等、目录定价、买卖门禁、v12→v13 1:1 迁移、流水/幂等缓存往返。
- UI 与系统提示中的“金币”改为 `format_money()`（HUD、种子商店、扩建/工坊、维修、存档预览、行情面板、交易日志、日记）。

自动化结果：

- `test_economy_currency`：38 / 0。

## M2 市场/订单核心闭环

状态：**核心闭环已实现，自动化通过；多商户与完整市场 UI 尚未完成**。

修改文件：

- `scripts/systems/market_manager.gd`
  - 市场存档块 v2，持久化 `tx_cache` / `tx_order`。
  - `buy/sell` 与资金流水共用 tx，跨重启重复请求不重复扣款、扣库存或发货。
  - 订单接受时写入 `snapshot`，锁定标题、发布者、商品、数量、奖励、期限、重复与冷却。
  - 交付、状态、冷却、视图统一读快照；模板后改价/删除不影响已接订单。
  - 已登记商品必须通过目录方向门禁。
  - 新增订单取消：只改状态，不扣物品、不发奖励；可重复订单按冷却回到可接。
  - 行情面板新增“出售背包”：按目录门禁列出可卖农产品，与柜台共用同一报价/事务。
- `tests/test_market.gd`
  - 存档块版本断言更新为 2。
  - 新增“接单后改模板仍按快照发奖/标题”“市场交易跨重启幂等”“取消订单不扣物品”测试。
  - 结果：110 / 0。
- `tests/ui_smoke.gd`
  - 行情面板真实渲染并检查背包可售农产品条目；结果：63 / 0。



## M3b 订单部分交付

状态：**已实现，定向自动化通过**。

- `deliver_order(order_id, tx_id, qty)`：`qty=0` 交完剩余，`qty>0` 只交指定份数。
- 订单记录新增 `delivered` / `paid_reward`；部分交付按累计进度比例结算，最后一份补齐余数，总奖励等于接单快照。
- 部分交付后状态为 `IN_PROGRESS`，交满转 `COMPLETED`；取消只改状态，不返还已交付物品。
- `order_view` 增加 `delivered / remaining / reward_paid`，`ready` 按剩余量判断。
- UI 进行中订单提供“交 1 / 交完”两个入口。
- `tests/test_market.gd`：125 / 0，覆盖部分交付、读档恢复进度、两次奖励合计等于快照、交满完成。

## M4 多商户账本

状态：**已实现，定向自动化通过**。

- `data/market.json` 新增 `extra_shops`：集市收购站（买方商户），与种子商店各自独立库存。
- `MarketManager` 新增 `shop_ids / select_shop / shop_label / is_buyer_shop`，当前商户只切换库存视图，不改变资金、订单和交易日志。
- 市场存档块升 v3，保存 `stocks`（全部商户账本）与当前 `shop_id`；v2 旧块回退到单商户 `stock`。
- 买方商户不展示购买列表；出售回补只影响当前商户，并封顶到该商户库存上限。
- `tests/test_market_multi_shop.gd`：20 / 0，覆盖商户切换、购买门禁、独立库存、存档往返。
- `tests/ui_smoke.gd`：66 / 0，覆盖多商户按钮与收购站标题切换。

## 共享文件裁决

- `SaveManager` 是水网与市场的共同持久化入口：先完成 v13 迁移，再分别接入 water / facility_operations / market。
- `EconomyManager` 是唯一资金权威；市场只调用 `debit/credit`，不再自行改钱。
- 市场模板只负责“尚未接单”的展示与接单参数；已接订单以快照为准。
- UI 只调用 `format_money()`，不在界面层拼接货币单位。

### M4a 商户资金账本

- 市场存档块升 **v4**，新增 `funds`：每个商户独立的 ALF 周转金，默认 50,000 ALF（可在 `market.json` 的 `funds_alf` 配置）。
- 玩家买入：资金从玩家流入当前商户；玩家卖出：资金从当前商户流回玩家；商户资金不足时整笔卖出失败，不扣背包。
- 订单奖励同样从当前商户资金流出，允许出现负值并保留账本记录（后续 M5 合同违约金会复用同一账本）。
- 旧 v3 存档读入时按默认周转金补齐；`test_market_multi_shop` 扩到 25 项，覆盖流入、流出与存档往返。
- 这一层只解决“钱从哪来、到哪去”，还没有实现家庭预算、商户采购缺口和商户间交易。

### M4b 批发采购与商户调拨

- 市场存档块升 **v5**：新增 `wholesale`（有限库存 + 有限周转金）与 `restock_log`。
- 每日补货不再是凭空生成：商户按批发价向批发行采购，库存和资金同时转移；批发行库存或资金不足时只能少补或不补。
- 新增 `transfer_stock`：商户之间调拨商品与资金，任一侧不足整笔失败。
- `grain_exchange` 的农产品/加工品库存不再每日免费补货，主要由玩家出售形成。
- `test_market_multi_shop` 扩到 32 项，覆盖补货守恒、调拨守恒与超量拒绝。

### M4c 家庭消费闭环

- 新增 `HouseholdManager` 与 `data/households.json`：三户居民、成年人/儿童名册、储藏、每日需求。
- 家庭预算唯一来源是**有限村庄公账**的工资拨付；公账初始 120,000 ALF，付完即止，不发行货币。
- 每日顺序：发工资 → 先吃储藏 → 优先买玩家摊位 → 再买集市收购站；预算、价格上限、库存任一不足即记为未满足需求。
- 总存档升 **v14**，新增 `households` 块；v13→v14 只补空块，运行时按配置建立户册。
- `test_household` 24/0，覆盖工资、无收入不消费、摊位优先、未满足需求与存档。

### M5 长期合同与玩家摊位

- 市场存档块升 **v6/v7**：`stall` 与 `contracts` 进入存档。
- 玩家摊位：背包上架、定价、下架；家庭购买时商品从摊位转给家庭，资金从家庭预算转给玩家。
- 长期合同：`data/contracts.json` 三个模板，次日起每日结算；按实际交付付款，缺货按单位扣违约金，玩家余额不足时记录未付罚金，不产生负余额。
- `test_contract` 28/0，覆盖交付、缺货罚金、结束状态、报表只读与存档。

### M6 生产链

- 新增 `flour` / `bread` / `jam` 加工品，`workshop_mill_flour`、`workshop_bake_bread`、`workshop_cook_jam` 三个工坊配方。
- 加工品进入经济目录，可在集市收购站出售；家庭需求增加面包与果酱。
- `test_production_chain` 15/0，覆盖小麦→面粉→面包、草莓→果酱与市场出售。

### M7 经营报表

- `MarketManager.report(days)` 汇总玩家视角收入、支出、净额、交易数、商品流水、库存估值、商户周转金、摊位累计、执行中合同与家庭未满足需求。
- 市场面板新增“长期供货合同 / 玩家摊位 / 经营报表（近 7 天）”三块，合同可接、摊位可上架/下架。
- `ui_smoke` 扩到 69/0，覆盖三块面板文本。

### M8 经济模拟与压力

- 新增 `EconomySimulation`：按日驱动补货、合同、家庭消费、玩家收成与出售，返回守恒/违例/耗时摘要。
- `test_economy_simulation` 12/0：30 天与 90 天货币总量守恒、库存/预算非负；2000 次报价+报表压力 < 3000ms。
- 所有经济数值仍在 `market.json`、`households.json`、`contracts.json` 中集中配置，并标注“待平衡参数”。


## 尚未完成 / 下一步

- 全量 `bootstrap.sh --test --skip-art`：**38 套逻辑套件，0 失败**。`test_art_assets` 按 `--skip-art` 跳过，需要本地授权素材包。
- 已实现：水网总存档、货币/目录、市场订单/快照/幂等/取消/部分交付、多商户、批发采购、商户调拨、家庭消费、玩家摊位、长期合同、加工生产链、经营报表、30/90 天模拟。
- 仍未完成：市场 UI 的分类筛选/报价历史/批量买卖；Android 单列布局；Android SDK/设备验收；Windows 本地 GUI 实机（工具通道异常）。
- 商户营业时间、雇员/自动补货、合同违约后的信用/追偿规则仍未实现。
- Windows：本地 PowerShell/Read/omni_device 通道均返回 `agent_id is present...` / `agent_id_on_legacy_route`，未执行任何命令；Windows CI headless（run 49060603679）已通过 boot 与 5 个核心套件 111/0，但仍不冒称本地 GUI 实机。
- 自动存档改为 `call_deferred`，确保市场合同/家庭结算完成后再写盘，避免截到结算前状态。
- Android：无 SDK/设备，保留待验收清单。
- Git：本轮分支 `feat/market-order-partial`；未 force push，未改写共享历史。

## 验收模板

| 项目 | 证据 | 状态 |
| --- | --- | --- |
| 水网总存档/泵恢复 | `test_water_save` 28/0 | 自动化通过 |
| 水网长期灌溉 | `test_water_network` 68/0 | 自动化通过 |
| 货币/目录/迁移 | `test_economy_currency` 38/0 | 自动化通过 |
| 市场订单/交易幂等 | `test_market` 125/0 | 自动化通过 |
| 多商户/批发/调拨 | `test_market_multi_shop` 32/0 | 自动化通过 |
| 家庭消费 | `test_household` 24/0 | 自动化通过 |
| 长期合同 | `test_contract` 28/0 | 自动化通过 |
| 生产链 | `test_production_chain` 15/0 | 自动化通过 |
| 经济模拟/压力 | `test_economy_simulation` 12/0 | 自动化通过 |
| 全量逻辑回归 | 38 套 / 0 失败 | 自动化通过 |
| Windows 本地 GUI | 工具通道异常，未执行 | 待实机验收 |
| Windows CI headless | run 49061091980（27e469c）：boot + 全量 Linux/Windows 均通过；Windows 5 核心套件 111/0 | 通过 |
| Android 实机 | 无 SDK/设备 | 待实机验收 |


## 2026-12-13 续开发补记（HEAD `b96d06e`）

### 已完成并推送

- 多商品批量交易：`29210b4`，`test_market_batch` 52/0。
- 雇员每日服务吞吐：`ac76e2c`，`test_market_service` 25/0。
- 合同宽限/利息/争议/信用恢复/连续履约：`72dd4d4`，`test_contract_dispute` 31/0。
- 工坊管理站：`6308305`，`test_workshop_station` 30/0。
- 设施耐久、日磨损、故障停机、检修材料、工坊生产联动：`b3757f4`，`test_facility_durability` 28/0。
- 水网 12 类统一诊断：`7df3ee3`，`test_water_diagnostics` 47/0。
- ARTGEN 预览生成管线：`638eaea`，`test_artgen_config` 18/0、`test_artgen_pipeline` 46/0。
- 全量 Linux bootstrap（`--skip-art`）：退出码 0；新增耐久、水网诊断、ARTGEN 输出确定性测试。
- Windows CI run 49075293995（`d64857a`）：Linux 与 Windows 作业均成功；Windows 16 个核心套件全部 0 失败，boot smoke 通过。
- Windows CI run 49075293995（`d64857a`）：16 个核心套件、ARTGEN config 18/0 与 pipeline 46/0 全部通过，Linux 与 Windows 作业均成功。

### 仍未完成

- **Windows 本地图形实机：已执行启动验收。** 2026-12-13 工具通道恢复后，在本机 Godot 4.7.2 打开真实窗口，标题 `沃野纪事 Field Chronicles (DEBUG)`，主场景正常渲染；截图 `docs/development/screenshots/windows_gui_boot.png`。
- **Windows 本机自动化：已通过。** 16 个核心套件 532 项 0 失败；UI 93/0；交互矩阵 86/0；ARTGEN 18/0 + 46/0；结果见 `docs/development/windows_local_suites.log`。人工逐项点测市场/水网面板仍未完成。
- Android：`export_presets.cfg` 已有 Android preset（0.6.8 / code 68），但无 SDK/设备，未导出 APK、未真机验收。
- 多水源压力/优先级、管道堵塞事件源、ARTGEN 更多生成器与正式素材审批。
- 经济/耐久/水网数值仍为集中配置的待平衡参数。

### 验收口径

- 自动化通过：上述全部套件，以及 Linux/Windows CI。
- Windows 实机（本地 GUI）：启动与主场景渲染通过；面板人工点测未完成。
- Android 实机：未开始。

## 2026-12-13 天气视觉表现层（HEAD `91bc0c7`）

### 已完成并推送

- 新增 `scripts/world/weather_visual.gd` + `data/weather_visual.json`：雨线/水花/雪/雾/雨幕/闪电/风，纯表现层，只读天气。
- `FarmWorld` 挂载表现层；`ambient_light_color()` 增加可选天气参数（阴 -0.06 / 雨 -0.08 / 雷 -0.14），两参调用保持兼容。
- 设置新增 `visual.weather_quality`（低/中/高）与 `accessibility.weather_flash`；设置面板支持 int 档位滑杆。
- 雷暴环境音叠一层 `amb.wind`；雷声走 `has_entry` 探测，`sfx.weather.thunder` 素材不存在时静默。
- 新增 `tests/test_weather_visual.tscn`：68 项断言，覆盖规格 §9 全部十条（启停、上上限、风映射、无残留、不改湿度、SoilManager 结算、不盖 UI、暂停冻结、可复现、低档降载）。
- 文档 `docs/development/weather_visual_v1.md` + 六张 Windows 实机截图（晴/多云薄雾/雨/雪/雷暴低档/闪光）。

### 测试结果

- `test_weather_visual` 68 / 0。
- 全量回归：test_runner 156、ui_smoke 93、test_environment 81、test_water_network 68、test_market_patch 43、test_construction 83、test_interaction 78、test_tools 81、test_art_assets 60、test_d6_integration 19、test_audio 920、test_settings 59，全部 0 失败。

### 未完成 / 待办

- **`.github/workflows/ci.yml` 未能推送**：当前 PAT 缺少 `workflow` scope，GitHub 返回 403 `refusing to allow a Personal Access Token to create or update workflow`。本地已把 `test_weather_visual` 加入 Windows 核心套件列表，需要具备 workflow 权限的令牌或手动提交。
- 雷声素材缺失（需新增授权记录后才能补）。
- 雨强分档、雾层 3–4 层、树冠/灌木差异化风摆未做。
- 雪对补湿的影响规则未定（当前仍按降雨补湿，阈值 1℃ 为待平衡参数）。
- Android 未构建 APK、未真机验收。

### 验收口径

- 已实现：雨/雪/雾/雨幕/雷暴闪光/风/环境光/质量档/暂停冻结/音频叠加/HUD 雪天显示。
- 自动化测试通过 + Windows 实机截图通过。
- Android 待验收；按规格「Android 未跑则整体未完成」，本模块标注为 Windows 完成、Android 待验收。

### 2026-12-13 增补：雷声素材与闪光过曝修复（HEAD `a081d78` 之后）

- 新增 CC0 雷声：`audio/sfx_thunder_cc0.ogg`（51,493 字节），来自 OpenGameArt
  《100 CC0 SFX》<https://opengameart.org/content/100-cc0-sfx-2>，作者 rubberduck，CC0 1.0；
  已登记进 `audio/THIRD_PARTY_AUDIO.md` 与 `data/audio_manifest.json`（`sfx.weather.thunder`）。
- 雷暴闪光峰值 0.5 → 0.20（整屏发白问题），并新增折线闪电主干（Line2D），静态截图也能看出打闪。
- `--lightning` 调试机位改为停在余光亮度，不再整屏白。
- `test_weather_visual` 增至 71 项：新增雷声已登记 / CC0 授权 / 文件存在、闪光峰值 ≤0.35 三条断言。

### 2026-12-13 工坊升级 W0–W4（第一阶段）

- 新增 `data/workshop_upgrades.json`（W0–W4 阶段表）与 `WorkshopManager`（autoload）：
  等级只前进，完工由 `ConstructionManager._complete()` 的 `workshop_upgrade` 效果推进。
- 施工工程新增 `workshop_upgrade_w1`（木工区）：800 ALF + 木料×10 + 木板×4，D1 → 1800 分钟。
- 配方加 `requires_level`；新增「做木凳」（木板×2 → 木凳×1，需 W1）。`lock_reason()` 分开说明「没建工坊」与「需要 W1」。
- 工坊管理站新增页签：设施台账 / 工坊升级 / 材料加工 / 施工订单；木工台内容抽 `_craft_body` 复用。
- 存档升至 **v15**（`workshop` 块 + `_migrate_14_to_15`），读档顺序先等级后施工对账。
- 测试：`test_workshop_upgrade` 76/0；回归 construction 83、migration 35、save_safety 80、ui_smoke 93、runner 156、market 125 等全 0 失败。
- 未完成：W2 石材区 / W3 金属区 / W4 精密工区只有配置与缺口说明（缺石砖、铁锭、玻璃链），不接单；设备无产能加成；Android 未验收；`ci.yml` 仍因 PAT 缺 workflow scope 推不上去。

### 2026-12-13 东厢实用化（第二阶段）

- 书桌（11,4）改为 `house_plan` → 开扩建/施工订单面板；边桌保 `journal`；书架（22,2）改为 `research_desk` → 开研究面板。
- 新增容器 `house_cabinet`「整理柜」（12 格，材料/农产品/食物/种子），家具摆在东厢 (5,2)。
- `InteractionRouter.reload()` 现在也登记 `interiors_l2.json` 的家具目标（`skip_existing` 复用主屋同 id，不重复登记门）。
- 测试：`test_house_l2_utility` 50/0；回归 interaction 78、environment 81、containers 89、ui_smoke 93、runner 156 全 0 失败。
- 三处数量型断言按事实更新（目标 38→42、功能 35→39、容器 8→9），并把「扩建区家具必须无交互」改成白名单断言。
- 未完成：家具自由摆放、扩建平面预览、Windows 人工点击截图、Android。

### 2026-12-13 厨房扩展（第三阶段）

- 新工程 `house_kitchen_extension`：1200 ALF + 木料×12 + 石料×8，D2，依赖东厢；效果 `kitchen_extension / slots 1`。
- `KitchenManager` 由单 `task` 改为 `tasks` 数组 + `slots_bonus`：基础 1 灶位，扩展后 2 灶位并行；序列化写 `tasks`/`slots_bonus`，读档兼容旧 `task`；`reconcile()` 在只有完工记录时补灶位。
- 厨房面板显示灶位数与每口锅的菜名/份数/剩余分钟。
- 测试：`test_kitchen_extension` 55/0；回归 runner 156、d6 19、ui_smoke 93、construction 83 全 0 失败。
- 未完成：厨房平面未改成 L 形（只做产能）、未人工点测、Android 未验收。

### 2026-12-13 地窖（第四阶段）

- 新容器 `house_cellar`：24 格、保鲜 0.35（**待平衡参数**）、`requires_construction: "house_cellar"`，没建好就真的不存在（放入/取出/转移全返回 0）。
- 新工程 `house_cellar`：900 ALF + 石料×20 + 木料×6，D2、2–3 天，依赖东厢，效果 `container_unlock`；东厢 (7,6) 用 `box_wood` 当盖板，交互 `cellar_storage`。
- 保鲜走既有批次折算（年龄 × 旧倍率 ÷ 新倍率），沙拉在储藏箱坏掉时地窖里的还能吃。
- 顺手修掉第三阶段遗留：`test_batches` 仍读已废弃的 `KitchenManager.task`，改读 `task_list()[0]`（23 项失败 → 65/0）。
- 数量断言按事实更新：容器 9→10、交互目标 42→43、功能类 39→40。
- 测试：`test_cellar` 40/0；containers 89、interaction 78、environment 81、batches 65、ui_smoke 93 全 0 失败。
- Windows：`--quit-after 600` 窗口启动 exit 0，无 SCRIPT ERROR。
- 未完成：盖板贴图是占位（图集无 hatch/stairs）、无独立地窖场景、NPC 不会自动入窖、ci.yml 未登记、Android 未验收。

### 2026-12-13 温室（第五阶段）

- 新工程 `farm_greenhouse`：2200 ALF + 木料×24 + 石料×16 + 木板×6，D3、3–5 天，依赖工坊；效果 `greenhouse`，占地 6×4、温度下限 12℃（**都是待平衡参数**）。
- `SoilManager` 增 `greenhouse_rect` / `in_greenhouse()` / `build_greenhouse()`，并把这两段写进自己的存档；老档没有这段时明确清空，不会串档。
- `CropManager.can_plant_season()` 加可选地块参数：只有温室内才豁免季节，不传地块的老调用语义不变；`grow_pass()` 对温室内格子做 `max(温度, 12℃)`。
- 播种改为把当前格子传进季节判定；施工 `_complete()` / `reconcile()` 负责建好与老档补写。
- 测试：`test_greenhouse` 37/0；construction 83、runner 156、tools 81、save_safety 80、migration 35、save_transfer 34、water_network 68、water_save 28、environment 81、batches 65、ui_smoke 93 等 22 套全 0 失败。
- Windows：`--quit-after 600` 窗口启动 exit 0，无 SCRIPT ERROR。
- 未完成：地图上无温室外观贴图、温室设备链（加热/补光）未做、不影响 HUD 温度显示、ci.yml 未登记、Android 未验收。

### 2026-12-13 追偿终态（第六阶段）

- `MarketManager` 增 `waive_claim()` / `write_off_claim()` 两条终态：只接 GRACE/OPEN，SETTLED/DISPUTED/已关闭一律拒绝；关闭写 `closed_day` / `close_reason` / `written_off_alf`。
- 累计 `claim_closed_total` 与 `bad_debt_total`，随 market 块存档；老档缺字段默认 0。
- 已关闭的单子不能再清偿、不再计息、不再回到 OPEN；`claims_view(open_only)` 排除三个终态。
- 面板在逾期/宽限行加「放弃」「核销」按钮，tooltip 写明「钱不动、信用分不动（规格未定）」。
- 测试：`test_claim_terminal` 36/0；market 125、market_patch 43、runner 156、save_safety 80、ui_smoke 93 全 0 失败。
- Windows：`--quit-after 600` 窗口启动 exit 0，无 SCRIPT ERROR。
- 未完成：不支持部分放弃、坏账未进报表 UI、无玩家侧申诉、ci.yml 未登记、Android 未验收。

### 2026-12-13 自动灌溉（第七阶段）

- 水泵新增 `auto` 模式：每个 10 分钟 tick 结算前判定，田间有缺水格或网络水位 < 35% 时启动，不缺水且水位 ≥ 95% 时停机，区间内滞回保持原状态。
- 阈值写在 `data/buildings.json` → `water_pump.water.automation`（35% / 95% 标注为**待平衡参数**），可通过 `WaterNetwork.set_pump_auto()` 或 `command_device("set_pump_auto")` 开关。
- 设施停用、耐久不足、水源失效三类硬门控直接停机，原因经 `pump_auto_reason()` 显示在设施管理面板与工坊台账；切回手动会立刻停机。
- 水网存档 v2 → v3（`pump_states.<id>.auto`），老档缺字段按手动读入，不会因读档把泵点着。
- 测试：`test_irrigation_auto` 56/0；water_network 68、water_save 28、water_valve 44、water_diagnostics 47、scheduler_facility 44、facility_durability 28、facility_interaction 25 全 0 失败。
- 未完成：自动泵不耗油不耗电（动力设施未做）、水源无上限、无按天配额、无自动播种/收获、无 Windows 人工截图、ci.yml 未登记、Android 未验收。详见 `irrigation_auto_v1.md`。

### 2026-12-13 动力设施（第八阶段）

- 新增 `windmill`（风车）与 `water_wheel`（水轮）：2×2，额定 9000 动力/tick、供能半径 4 格；风车随天气（晴 0.35 → 暴 1.15 倍率），水轮恒定 1.0 且必须紧挨水面（`placement_rules.allow_bank` + `require_water_adjacent`）。
- 水泵 `water.power`：自动模式必须有动力，动力 0 不启动、0–100% 按倍率降速、手动摇泵不吃动力（`manual_ok`）。
- 动力是纯计算层 `scripts/power/power_sources.gd`，风车/水轮 `module=none` 不进 tick 批处理，也不新增存档字段（水网仍是 v3）。
- 面板与台账显示「自动：田间缺水 · 动力 35%」；新增截图机位 `--windmill`。
- 测试：`test_power_sources` 53/0；`test_irrigation_auto` 改为固定雷暴天 + 一台风车后仍 56/0；回归 water_network 68、water_save 28、water_valve 44、water_diagnostics 47、facility_placement 51、facility_durability 28、facility_interaction 25、scheduler_facility 44、interaction 78、environment 81、construction 83、workshop_station 30 全 0 失败。
- 未完成：没有电网/电缆（只能就近供能）、无燃料成本、水轮不受水文影响、诊断未加“缺动力”类别、无自动播种/收割、无 Windows 桌面点测、ci.yml 未提交、Android 未验收。

### 2026-12-13 自动播种机（第九阶段）

- 新增 `seed_drill` 建筑（1×1，木料4/石料2/木板2，可旋转，前方 3×2 覆盖，每 tick 3 格，动力需求 3000）。
- `scripts/farm/seed_drill_service.gd` 注册为 `farm` 模块，接入调度器批处理；种子从背包扣，季节走 `CropManager.can_plant_season`（温室豁免），动力不足按比例减格。
- 面板标题改「设施管理 · 水利与自动化」，新增「建造农业自动化设施」板块与「换作物」按钮；设施台账同步。
- 测试 `test_seed_drill` 52/0；回归 power_sources / irrigation_auto / water_network / water_save / facility_* / scheduler_facility / interaction / environment / construction / save_safety / migration / art_assets / d6_integration / tools / batches / ui_smoke 全部 0 失败。
- 截图 `seed_drill_field.png`、`seed_drill_panel.png`；文档 `docs/development/seed_drill_v1.md`。
- 未完成：料斗/容器装种子、自动收割、数值平衡、正式美术。

### 2026-12-13 自动收割机（第十阶段）

- 新增 `harvester` 建筑（1×1，木料5/石料2/木板4，可旋转，前方 5×3 覆盖，每 tick 6 格，动力需求 4000）。
- `scripts/farm/harvester_service.gd` 注册为 `farm_harvest` 模块；只收 `growth >= 0.999` 的成熟作物，产物进背包；`CropManager.harvest` 增加 `silent` 参数，批量收割不再逐格叠音效。
- 面板「已建设施」补收割机行（上次收几格 + 原因 + 动力百分比），建造板块与播种机同组。
- 测试 `test_harvester` 37/0；回归 seed_drill / power_sources / irrigation_auto / water_* / facility_* / scheduler_facility / interaction / environment / construction / save_safety / migration / art_assets / d6_integration / tools / batches / economy_simulation / ui_smoke 全部 0 失败。
- 截图 `harvester_field.png`、`harvester_panel.png`；文档 `docs/development/harvester_v1.md`。
- 顺手修截图辅助：`--panel-scroll` 等布局结算后再滚，`=1.0` 直接拉到底。
- 至此“播种—灌溉—收割”三段自动链打通；未完成：自动开垦、粮桶装仓、按行情挑作物、正式美术。

### 2026-12-13 手机触屏适配（第十一阶段）

- 摇杆区域拦掉“触摸模拟鼠标”的世界点击，滑动不再误触发工具；摇杆自身消费触摸事件。
- 室内图集 md5 校验改为只在编辑器生效，导出包改看尺寸合理性，且只提醒一次，不再进屋就弹“素材版本不一致”。
- 面板容器不再写死 1280×720：铺满视口、遮罩 full rect、内容框居中随屏幕重排。
- 导出预设开 `edge_to_edge`，启动请求全屏，HUD 按 `get_display_safe_area()` 内缩避让刘海与系统栏。
- 触屏控件重写：统一 HUD 主题美术；`用` 支持按住连发，`交互` 按住持续；新增 `设施`、放置模式 `旋转/取消`；面板打开时整组收起。
- 截图 `mobile_touch_hud.png`、`mobile_panel_centered.png`；文档 `docs/development/mobile_touch_v1.md`；APK 0.6.9。
- 未完成：真机黑边最终确认、面板内部排版密度、摇杆死区与八方向吸附、双指缩放。

## 第十二阶段 真机第二轮反馈（0.7.0）

用户装机试玩 0.6.9 后连报五个问题，全部修完并回归通过：

- 室内：门槛外侧加 `ExitZone` 触发区，迈出门槛=离开房间（带 600ms 去抖），不再走进虚空；点“离开”交互照旧。
- 触屏点击落点：`InputManager` 触摸按下先 `player.aim_at_mouse()`，点哪格结算哪格、角色同向转身；够不到的格子只提示“太远了”，不会偷偷改成结算面前那格；瞄准 3 秒内按“用”仍沿用。
- 雨效：`weather_visual._view_size()` 从“像素当世界单位”改为按 `canvas_transform` 换算（手机 2800×1260 画布拉伸 2.2 倍时雨幕原本铺到屏幕外），并按视野面积放大粒子数 1–2.6 倍。
- 手机入口：左上角新增 `菜单`（暂停面板：存档/设置/倍速/退出）与 `地图`。
- 倍速：`cycle_speed()` 在 4x 上 `clamp` 卡死；按 2026-12-13 决策删除 4x，档位改为 暂停/1x/2x，循环 暂停→1x→2x→暂停。
- 顺带：摇杆 0.16 死区；面板列表支持按住拖动滚动。
- 回归（0 失败）：runner 158、ui_smoke 93、interaction 82、tools 85、weather 71、room_state 85、d6 19、facility_placement 51、settings 59、environment 81。
- APK 0.7.0（versionCode 70）。

## 第十四阶段：P0 时间系统收口（2026-12-13）

按《全项目未开发功能与规格差异审查｜2026-12-13 复核版》排出的 P0 清单，把时间系统剩余四项做完（按要求不出 APK）：

- 睡眠跨午夜：旧公式 `(1440-now)+360` 在 0:00–6:00 之间补觉会多跳一整天。改为“早于 6:00 睡到同一个早上，其余时刻睡到次日 6:00”；`test_runner` 覆盖 00/02/04/05/06/07/22 时七个基准点。
- 帧积压不丢：`_process` 原来把整块 `steps` 从累积器扣掉、只推进 480 分钟，超出部分凭空消失（卡顿后时间被吞）。改为 `MAX_MINUTES_PER_FRAME=480`，只扣实际推进量，余数留给后续帧。
- 暂停 / 阻塞式 UI 冻结：面板打开（`GameManager.paused` 或 `is_ui_blocking()`）时 `_process` 直接清空累积器并返回，关闭后按原倍速继续，不补算冻结时长。
- Android 生命周期：`main.gd::_notification` 接 `NOTIFICATION_APPLICATION_PAUSED/RESUMED`，`TimeManager.set_suspended()` 在挂起与恢复时都清零累积器，后台时长一律不计。
- 回归（0 失败）：runner 166（新增 14 条 P0 断言）、save_safety 80、save_transfer 34、household 24、environment 81、simulation_batch_time 19、market 125。

## 第十五阶段：P1 数据契约冻结（2026-12-13）

计划里写的"存档 v13"已被历史实现超过：`SaveManager.SAVE_VERSION` 当前为 15，且 `batches`、`kitchen`、`crafting` 三块都已在档，因此 P1 实际只剩"把隐式约定写成可执行契约"：

- 新增 `docs/spec/data_contract_v1.md`：ID 空间表（作物裸 id / `seed_*` / `crop_*` / `tool_*` / `food_*` / 建筑裸 id）、批次结构、7 个设施端口、统一时间入口、v15 存档块清单、四条已知缺口归属。
- 新增 `tests/test_datacontract.tscn`（35 条断言，0 失败）：9 份数据 JSON 可解析；各域 id 唯一；11 种作物的 `seed_/crop_` 物品可解析；4 把工具带 `action_id` 且登记进物品表；15 个建筑尺寸与交互动作合法；7 个端口设施定义完整；10 个容器 slots 合法；8 道厨房配方 / 7 道工坊配方 / 8 个建造项目 / 6 条订单引用全部可解析；时间只由 `TimeManager` 写、倍速三档、单帧上限 480；存档必需块与三套队列块在档。
- 过程中纠正了两处自拟假设：带端口设施是 7 个（端口条目 16 条），建造项目 category 实际四种（house/building/farm/workshop）。

## 第十六阶段：P2 市场订单收尾（2026-12-13）

对照 P2 四项，补了前两处真正的缺口，后两处按现状收口：

- 并发接单上限：`market.json` 新增 `order_limits.max_active=2`；`accept_order` 先数进行中订单（`ACCEPTED/IN_PROGRESS`），满额直接拒绝并说明“先交一单或取消一单”，不会悄悄吞掉点击。`orders_view` 带 `limit / active_count / full`，面板标题显示“进行中 x/2”，满额时置灰“接下”。
- 过期结算幂等：`expire_due_orders` 给每张过期单写一条 `order_expired` 日记（dedupe 键含世界日），并统一提示一次“有 N 张订单到期作废”；重复扫描返回 0、不重复记账、不扣任何物品。补了 `order_expired` / `order_cancelled` 两条日记文案。
- 手机端二次确认：订单面板“接下”改为两步——第一次点进入确认态（按钮变“确认接下”），第二次点同一条才真正接单；换面板/重开面板自动清掉确认态，避免误触与残留。
- 订单与批次品质联动（高品质加价）本轮**未做**：需要先定品质档位与价格系数口径，留给 P3 与加工品质一起定，避免现在拍一个数再返工。
- 回归（0 失败）：market 142（新增 17 条：上限 12 条 + 过期幂等 5 条）、runner 173、ui_smoke 93、save_safety 80；桌面 1600×720 实拍行情面板正常，未出 APK。

## 第十七阶段：P3 加工生产内核（磨坊垂直切片，2026-12-13）

按《农场食品加工产业链规格》§16 的顺序「统一生产内核 → 单设施垂直切片」落地了磨坊，不铺开果酱/干燥：

- 新服务 `ProductionManager`：配方校验、入队即原子扣料（只查仓库）、任务队列上限 5、`QUEUED→RUNNING→DELIVERED` 状态、按 `TimeManager.minute_advanced` 逐分钟推进、完成直接入仓、取消未开工任务退料、`tx` 幂等。
- 数据：`mill` 设施（2×2，`open_mill`）、`processing_recipes.json` 两道谷物配方、新物品 `cornmeal` 及经济目录条目。
- 存档 v15 → v16：补 `production` 块（空队列初始化，不动旧库存）；契约文档与契约测试同步。
- 交互：玩家对磨坊按 E 打开面板；面板显示配方材料够不够、单批耗时、队列、最近产出；玉米粉不足时按钮置灰。
- 明确没做：输出槽容量与阻塞、品质数值继承、副产品、能源/用水/维护费、多生产槽与升级。
- 验收 0 失败：production 47、contract 38、migration 36、save_transfer 34、facility_registry 36、facility_placement 51、kitchen 55、workshop_station 30、facility_network 24、batch_time 19、batches 65、market 142、save_safety 80、ui_smoke 93、runner 173；桌面实拍 `docs/development/screenshots/mill_panel.png`。

## 第十八阶段：P3 余项（果酱作坊 / 干燥机 / 输出槽，2026-12-13）

- 新增 `jam_workshop`、`dryer` 两座加工设施与 4 道保存链配方；面板改为按设施过滤配方、标题取设施名，三个设施共用 `open_processor`。
- 新物品：草莓果酱、南瓜果泥、草莓干、番茄干，全部带 `shelf_hours` 参与腐败结算，并登记经济目录。
- 输出槽：默认 20 单位，成品先进槽、领取后入仓；槽满时任务停在 `COMPLETED_WAITING_OUTPUT`，不丢成品、不启动下一单，领取后自动落槽。
- 设施-配方匹配校验：磨坊做不了果酱，果酱作坊看不到谷物配方。
- 存档 v16 → v17：加工块 v2 补 `buffers`，老档输出槽为空、队列不动。
- 回归 0 失败：production 75、contract 40、migration 37、save_transfer 34、batches 65、containers 89、kitchen 55、market 142、market_batch 52、ui_smoke 93、runner 173；实拍 `mill_output_slot.png`、`jam_workshop_panel.png`。

## 第十九阶段：P4 土壤 N/P/K 与轮作（现有 11 品种，2026-12-13）

规格 02 只给机制没给数值，规格 01 首期名单也没有豆科，所以这一轮只在现有 11 个品种上落地，全部数值标候选值：

- `SoilCell` 新增 `n/p/k`（0–100 指数点，独立存储）与 `last_family/rotation`（最近 3 茬科属）；`fertility` 降级为存档兼容与收获量参考，不再决定生长速度。
- 生长速度改为 `nutrient_factor`（N/P/K 最缺项：32 点以上充足，低于线性降到 0.35）× `rotation_factor_for`（换科 1.04、同科 0.92、连两茬同科 0.85）。
- 养分按生长增量扣除：`整季吸收量 × delta`，整季长完恰好等于定义值；提前铲掉只扣已长部分。
- 休耕每游戏分钟回补 0.0006 点 N/P/K（一天约 +0.86），上限 100；旧 fertility 回补保留。
- 播种时缺素会在提示里点名“缺氮/磷/钾，这一茬会变慢”；图鉴土壤页补底肥 N/P/K。
- 数据：`data/crops.json` 给 11 个品种补 `family` 与 `nutrients`（6 个科属）；`data/soils.json` 给三种土补底肥。
- 存档结构不变（仍 v17）：`soil.cells[]` 新增 `n/p/k/lf/rot`，老档缺键按土种底肥补齐、`lf` 从 `lc` 反推。
- 未做：肥料物品/施肥动作/UI（`add_nutrients` 已留口）、堆肥、绿肥、根系深度、病害、品质、豆科固氮。
- 新增 `tests/test_soil_nutrients.tscn` 34 项；回归 0 失败：runner 173、production 75、market 142、contract 40、migration 37、batches 65、containers 89、kitchen 55、ui_smoke 93、batch_time 19、harvester 37、irrigation 56、greenhouse 37、seed_drill 52、interaction 82、tools 85。
- 详见 `docs/development/soil_nutrients_v1.md`。


## 第二十阶段：P4 大豆 + 堆肥闭环（2026-12-13）

- 新作物大豆（`soybean`，豆科，夏秋两季，5.5 天）：吸收 N4/P9/K12，整季固氮 +7，净增氮 3；收获记录 `legume` 茬口，后茬 +8%。
- 新物品堆肥（40 金，种子商店每天 10 袋）：一袋 N/P/K 各 +8，上限 100；接口 `SoilManager.add_nutrients` 落地。
- 工具栏在种子槽后新增肥料槽，点选后种子袋动作变施肥；与种子/工具互斥，未开垦拒绝、无库存拒绝、用完自动取消选中。
- 美术：作物图集扩到 9 列（大豆 5 阶段 + 第 6 行补位），物品图标扩到 8×6 并补 8 个缺失 id（大豆种子/产物、堆肥、玉米粉、果酱、果泥、两种果干）。
- 测试：soil_nutrients 45、fertilizer 16；回归 tests/tools 85、ui_smoke 93、runner 173、market 142、datacontract 40、art_assets 67，全通过。


## 第二十一阶段：ARTGEN 作物预览与视觉验收（2026-12-14）

- 恢复 P0 基线展示台；新增 `core/atlas_manifest.gd` 帧表契约、`crop_atlas` 生成器、`artgen_review` 并排评审板与 35 项作物测试。
- 第一版预览（`33c9b1b`）为 12 品种 × 5 阶段；用户看图后指出小麦/玉米、番茄/草莓、生菜/冰生菜、大豆轮廓撞脸或辨识不足。
- 第 1 轮轮廓返修（`095dc72`）：给七个品种拆独立画法——麦类三细秆+实心麦穗+麦芒、玉米单粗秆+宽叶+大穗+雄穗、番茄立秆挂果、草莓贴地矮冠+地面果、生菜松散放射叶、冰生菜紧实层环球、大豆三出复叶+成串浅色豆荚；新增叶片/层环/粗线原语。
- 用户验收：“我觉得都可以了”。本轮只定稿预览版，未替换正式 `art/`，符合当前最小默认范围。
- 回归 0 失败：artgen_crops 35、artgen_config 18、artgen_pipeline 46、art_assets 67；验收图 `artgen_crops_compare_7.png`、`artgen_review_crops.png`。
- 未做：正式图提升/回滚、建筑与物品图标生成器、CI 预览哈希回归与 `art/` 零改动守卫。


## 第二十二阶段：ARTGEN 正式作物提升 + 建筑/物品生成器（2026-12-14）

- 正式作物：新增 `crops_official_default` 配方（`layout: art_slots`、6 行），按 `art` 列号合并 12 个品种为 9 列，输出 `288×192`；第 6 行补“收割后”残茬，保持运行时 9×6 契约。
- 修复跨格污染：每格先画在独立 32×32 画布再拼回图集，草莓影子不再压到下一帧顶部。
- 提升：`art/crops.png` 原子替换，旧图备份 `docs/development/backups/crops_before_artgen_20261214.png`；`data/art_manifest.json` 记录 ARTGEN 来源、seed 与 SHA-256。
- 新生成器 `building_atlas` 1.0.0：6 栋主建筑 480×256（3×2，160×128/格），屋顶/门窗/招牌按用途区分。
- 新生成器 `item_icon_atlas` 1.0.0：8×6、256×192，保留 44 个正式映射坐标；作物产物复用正式成熟帧，种子/工具/食材/建材/家具分类绘制，空槽四角标记。
- 测试 0 失败：artgen_crops 45、artgen_generators 28、artgen_config 18、artgen_pipeline 46、art_assets 67。
- 验收图：`artgen_buildings_preview.png`、`artgen_items_preview.png`、`artgen_review_crops.png`。
- 未做：建筑/物品图标的正式提升、基础设施占位图、CI 预览哈希回归与 `art/` 零改动守卫。

## 第二十三阶段：ARTGEN 基础设施生成器（2026-12-14）

- 新增 `infrastructure_atlas` 1.0.0：读取 `data/buildings.json` 中使用 `art/water_placeholders/` 的 12 个设施，输出 4×3、256×192、每格 64px 的候选图集。
- 覆盖水泵、水箱、洒水器、管道、水阀、风车、水轮、播种机、收割机、磨坊、果酱作坊、干燥机；每件设施独立轮廓，不再共用风车/管道占位图。
- 风车叶片整体下移并缩短，避免在 64px 格内被上边界裁切。
- 只写 `artgen_preview/infrastructure/`，正式 `art/water_placeholders/` 哈希保持不变。
- 测试：artgen_generators 41、artgen_crops 45、config 18、pipeline 46、art_assets 67，全部通过。
- 验收图：`docs/development/screenshots/artgen_infrastructure_preview.png`。

## 第二十四阶段：ARTGEN 建筑与物品图标正式提升（2026-12-14）

- 6 栋建筑从 3×2 预览拆分并替换正式 `art/building_*.png`：农舍/仓库/工坊 160×128，种子商店/储藏室/工作间 128×96。
- `art/item_icons.png` 替换为 8×6 生成版，保留 `art/item_icons.json` 的 44 个映射坐标。
- 土豆/胡萝卜图标改为收获物造型（块茎/根菜），修复“图标与胡萝卜相同”的美术回归。
- 备份：`docs/development/backups/artgen_20261214_buildings/`、`artgen_20261214_item_icons.png`；素材清单记录 ARTGEN 来源与 SHA-256。
- 测试：art_assets 67、artgen_generators 41、artgen_crops 45、config 18、pipeline 46，全部通过。
- 未提升：基础设施 12 个候选仍为预览，待占地/旋转适配。

## 第二十五阶段：P4b 育种与种子谱系（2026-12-14）

- 新增 `data/breeding.json`：4 个基因位点（长势 `vigor`、产量 `yield`、耐旱 `water`、耐储 `keeping`），小写为基础等位基因，大写每个拷贝按位点系数叠加。
- 新增 Autoload `BreedingManager`：每种作物生成稳定原种 `base:<crop_id>`；支持自交留种、同作物人工杂交、自然授粉、突变、世代/品种上限与当前品种切换。
- 性状真正进入模拟：播种时把当前品种的长势/耐旱/产量系数写进 `SoilCell`，`CropManager.growth_delta()`、`moisture_factor()`、`harvest()` 直接使用；换品种只影响下一茬，不追溯已种下的作物。
- 收割时 8% 概率触发自然授粉；每次最多 24 个品种、6 代，超出拒绝新增，不删除旧谱系。
- 存档从 v18 升到 v19：新增 `breeding` 块（品种、亲本、谱系、位点、当前品种）；`soil.cells[]` 新增 `var` 品种 ID；老档迁移只生成原种，不伪造已育成品种；老地块缺 `var` 时回填当前品种。
- UI：农场日记新增“种子谱系”入口；面板显示每作物当前品种、最近 6 个谱系、性状百分比、稳定/分离状态，可设为当前、选 A/B 杂交、自交留种、尝试自然授粉。
- 测试：`tests/test_breeding.tscn` 44/0；UI 冒烟 103/0（新增入口与自交）；回归 0 失败：contract 44、migration 47、save_safety 80、runner 173、soil_nutrients 45、production 75、market 142、batches 65、containers 89、kitchen 55。
- 性能：300 株 × 10 天模拟 5821 ms（阈值 6500），品种性状使用地块缓存，未引入逐帧字典重算。
- 未做：耐储系数尚未接入批次腐败；育种成果与研究/图鉴/市场报价的联动；品种命名与删除管理；Android 真机验收。

## 第二十六阶段：P6 基础设施正式图提升（2026-12-14）

- 将 ARTGEN `infrastructure_atlas` 的 12 个候选按运行时占地拆分：2×2 设施输出 64×64，1×1 输出 32×32，避免旧占位图在 2×2 建筑里显得过小。
- 正式替换 `art/water_placeholders/`：新增 `water_valve_placeholder.png`、`mill_placeholder.png`、`jam_workshop_placeholder.png`、`dryer_placeholder.png`；其余 8 张从 32px 占位图升级为各自独立轮廓。
- 修复共享占位：水阀不再用水管图、磨坊/果酱作坊/干燥机不再共用风车图；`data/buildings.json` 的 `sprite` 全部指向各自文件。
- 素材清单 `data/art_manifest.json` 新增 12 条 `art.facility.*`，记录 ARTGEN 来源、seed 与 SHA-256；旧图备份 `docs/development/backups/artgen_20261214_infrastructure/`。
- 验收图 `docs/development/screenshots/infrastructure_official_contact.png`（按运行时尺寸展示）。
- 测试 0 失败：art_assets 67、facility_registry 36、facility_placement 51、water_save 28、water_network 68、water_diagnostics 47、irrigation_auto 56。
- 未做：1600×720 场景内逐设施人工点测（本轮无 GUI 截图）、Android 真机验收；64px 2×2 图在 32px 网格下的视觉膨胀需下次进游戏确认。

## 第二十七阶段：P5 面板式畜牧（2026-12-14）

- 新增 `data/animals.json`：母鸡 120 金、奶牛 480 金；饲料每日 1/2 份，次日产蛋/奶，精神 ≥30 才产。
- 新增 Autoload `AnimalManager`：购买、买饲料、喂食、日切产出、收取、出售、状态文本、序列化；上限 8 只，产物未收时禁止出售，避免动物带走产物。
- 新物品：`feed_grain` 谷物饲料 10 金、`egg` 鸡蛋 22 金、`milk` 牛奶 38 金（鸡蛋耐储 14 天、牛奶 3 天）。
- 存档从 v19 升到 v20：新增 `animals` 块；旧档按空畜栏开始，不补造动物。
- UI：农场日记新增“畜栏”入口；面板可买鸡/牛、买饲料、逐只喂食/收取/出售，显示精神、待收与停产状态。
- 图标：`art/item_icons.json` 补 3 个坐标，ARTGEN 生成器新增饲料袋/鸡蛋/奶瓶画法，重新生成 `art/item_icons.png`；旧图备份 `docs/development/backups/item_icons_before_animals_20261214.png`。
- 测试 0 失败：animals 37、breeding 44、contract 47、migration 47、save_safety 80、ui_smoke 110、art_assets 67、market 142、production 75。
- 未做：场景内动物实体与行走、鸡舍/牛棚建筑、繁殖与幼崽、疾病、品质奶蛋、料理配方接入、Android 真机验收。
