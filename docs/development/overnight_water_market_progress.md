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


## 2026-12-13 15:00 版本基线纠正（`6c5fd1f`）

- 发现本机 `FieldChronicles-dev` 实际是 `425e5fc` 的导出副本，只覆盖了 3 个修改文件，**不是最新完整版本**；此前用它得到的截图只能证明局部代码，不代表 HEAD。
- 已提交晨光修复 `6c5fd1f`，并从该提交重新导出完整工程 `FieldChronicles-latest`。
- 最新完整工程在 Windows 本机 `test_environment` 为 **79/0**；GUI 截图 `docs/development/screenshots/windows_dawn_storm.png`，为 **06:09 雷雨**。
- 完整导出必须补生成美术并重新导入，否则 `art/*.png` 缺失会导致黑底。

## 2026-12-13 16:00 户外美术重制（v0.6.8）

- 问题：`art/*.png` 是 `gen_assets.gd` 生成的纯色块占位图，加上全天叠灰蓝环境光，导致「代码最新但画面发暗、像老版本」。
- 处理：新增 `tools/pack_world_art.py`，用 Pixel Top-down Farm Tileset 合成 terrain（含四季）/soil/crops/objects/6 栋建筑/item_icons；河岸改为程序化水-沙过渡；`ambient_light_color()` 改为白天纯白 + 晨昏暖光；`_setup_demo()` 改为 4×4 地块轮作。
- 素材许可与来源见 `docs/development/art_refresh_v068.md`；原始素材包不入库，只入库合成后的游戏图集（`.gitignore` 已放开对应白名单）。
- 验证：`test_runner` 156/0、`ui_smoke` 93/0、`test_environment` 81/0、`test_water_network` 68/0、`test_market_patch` 43/0、`test_construction` 83/0、`test_interaction` 78/0、`test_tools` 81/0；`test_art_assets` 53/7，7 条均为室内/玩家/UI 的历史遗留失败。
- 遗留：室内图集、玩家立绘、UI 九宫格仍是旧风格；`gen_assets.gd` 仍会覆盖新图集，改造前不要在构建流程中重跑。