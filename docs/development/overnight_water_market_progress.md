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

## 尚未完成 / 下一步

- 全量 `bootstrap.sh --test --skip-art` 已在多商户阶段通过：**34 套逻辑套件，0 失败**。`121ea3e` 基线的 33 套回归同样 0 失败。`test_art_assets` 按 `--skip-art` 跳过；该套件需要本地授权素材包，不计入本轮逻辑回归。
- 全量过程中修正的旧版本断言：`test_environment`（75/0）、`test_construction`（83/0）、`test_tools`（81/0）、`test_water_save`（28/0）；统一改为“当前版本”或不低于 11，避免存档升级后脆断。
- 多商户独立账户、库存、预算、营业时间（资金账本已完成，预算/营业时间未做）。
- 家庭消费、合同/摊位、生产链联动。
- 完整市场 UI（分类筛选、商户切换、订单筛选、批量买卖）。
- 订单取消/部分交付（已完成）。
- Windows / Android 实机验收（当前只有 Linux headless 证据）。
- Git：基线分支 `feat/infra-water-market-core` 远端 HEAD `956420b`；多商户分支 `feat/market-multi-merchant` 远端 HEAD `eb2e034`。未 force push，未改写共享历史。
- CI：基线 `956420b` run 49012457245 成功；多商户 `eb2e034` run 49013304599 成功。
- Windows：尝试切到本地 Windows 执行实机冒烟，但 PowerShell 工具通道返回 `agent_id is present...` 错误，未能执行任何命令；Windows 验收仍为“待实机验收”，不记为通过。

## 验收模板

| 项目 | 证据 | 状态 |
| --- | --- | --- |
| 水网总存档/泵恢复 | `test_water_save` 28/0 | 自动化通过 |
| 水网长期灌溉 | `test_water_network` 68/0 | 自动化通过 |
| 货币/目录/迁移 | `test_economy_currency` 38/0 | 自动化通过 |
| 市场订单/交易幂等 | `test_market` 125/0 | 自动化通过 |
| 多商户账本 | `test_market_multi_shop` 25/0 | 自动化通过 |
| 全量逻辑回归 | 34 套 / 0 失败（含多商户与部分交付） | 自动化通过 |
| Windows 实机 | 本地 PowerShell 通道异常，未执行 | 待实机验收 |
| Android 实机 | 无 | 待实机验收 |
