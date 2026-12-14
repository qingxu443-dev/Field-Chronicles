# P4 后半 + P5 屠宰与肉类产业链（v0.8.0）

日期：2026-12-14
分支：`feat/market-order-partial`
规格来源：《土地扩建与畜牧产业系统开发规格 1.0》P4 运输车辆 / P5 屠宰线

## 一、P4 运输车辆与失败重派

| 项 | 值 | 说明 |
| --- | --- | --- |
| handcart | 4 载重 | 小车，跑短单 |
| wagon | 10 载重 | 大车，牛羊猪都装得下 |
| 每单占用 | 1 辆 | 在途期间该车不可再接单 |
| 无车可用 | `no_vehicle` | 市场面板直接提示“车都在路上” |
| 车太小 | `vehicle_too_small` | 单子超过最大车 10 载重时提示 |
| 取消退款 | 90% | 未到货取消退九成，重派不再收费 |
| 失败/部分 | `redispatch` | 最近订单里带“重派”按钮，原单原价再来一次 |

实现要点：
- `LivestockTradeService` 新增 `vehicles`、`fleet_snapshot()`、`_pick_vehicle()`、`idle_vehicle_count()`、`_release_vehicle()`、`redispatch()`。
- `quote()` 的车辆校验放在资金校验之前，玩家先看到“没车”而不是“没钱”。
- 存档升到 version 2，带车队；读档时 `_sync_vehicle_occupancy()` 按在途订单回填车辆占用，避免读档后一辆车被两单共用。
- `data/livestock_market.json` 的 `vehicles` 可继续加车型，代码按 `capacity_cp` 选车。

## 二、P5 屠宰与肉类产业链

### 数值

| 项 | 值 |
| --- | --- |
| 每日处理上限 | 12 载重 |
| 待宰队列上限 | 24 头 |
| 每批耗时 | 90 分钟（由设施模拟每 60 分钟 tick 推进） |
| 支持物种 | 绵羊（2 载重）、猪（3 载重） |
| 绵羊产出 | 羊肉 ×6、生皮 ×1、骨头 ×2，人工费 12 金 |
| 猪产出 | 猪肉 ×8、生皮 ×1、骨头 ×3，人工费 15 金 |
| 保鲜 | 羊肉/猪肉 72 小时，生皮/骨头 720 小时 |
| 建筑 | 屠宰场 3×3，木板 6 / 木材 10 / 石头 6，限 1 座 |

### 流程

1. 畜栏面板里点某只羊/猪的「送宰」，或在屠宰场面板看到待宰数。
2. `SlaughterService.enqueue()` 先校验屠宰场存在、队列未满，再 `AnimalManager.take_for_slaughter()` 把牲畜从群里取出；不支持的物种用 `receive()` 放回，不会凭空消失。
3. 自动处理：设施模拟每 60 分钟调一次 `run_once()`，按 `daily_limit_cp` 限流，逐只检查仓库里肉和副产品的空位，扣人工费，产出的肉走 `add_batch_to(..., "slaughter")`，因此带新鲜度、会随天数腐败。
4. 仓库放不下或钱不够时整只留在队列，面板会写“最近一次：仓库放不下”之类的原因，不会半途丢材料。
5. 肉可以下锅：新增两道菜「炖羊肉」（羊肉 2 + 土豆 1，45 分钟，168 金）和「小炒肉」（猪肉 2 + 生菜 1，20 分钟，186 金）；也可以直接卖给市场（羊肉 95、猪肉 110、生皮 38、骨头 9）。

### 代码与资源

- `scripts/systems/slaughter_service.gd`（Autoload `SlaughterService`，模块名 `slaughter`）：`enqueue/run_once/status/queue_view/serialize/deserialize`。
- `data/slaughter.json`：日上限、队列上限、物种产出表、人工费。
- `data/buildings.json`：`slaughterhouse`（`interact: open_slaughter`，module `slaughter`）。
- `data/items.json` / `data/recipes.json` / `data/economy_catalog.json`：`hide`、`bone`、`food_mutton_stew`、`food_pork_stirfry` 及两道菜谱、收购价。
- `art/building_slaughterhouse.png`（96×96）：灰泥木架墙 + 红瓦 + 烟囱 + 门口挂肉杆与招牌，和民居同一屋形。
- `art/item_icons.png` 补 4 格图标并更新 `art/item_icons.json`；`data/art_manifest.json` 加 5 条 approved。
- `scripts/ui/ui_panels.gd`：`_build_slaughter()` 面板（日额度、待宰队列、处理按钮、仓库肉与“还剩 N 小时”）、畜栏面板“屠宰场 · 待宰 N”入口、每只牲畜行的「送宰」。
- `scripts/core/save_manager.gd`：`livestock_trade`（v2，含车队）与 `slaughter` 存取。

## 三、验证

| 测试 | 结果 |
| --- | --- |
| `test_slaughter` | 30 / 0 |
| `test_livestock_market` | 59 / 0（新增车队、无车、车太小、重派 5 项） |
| `test_kitchen_extension` | 55 / 0 |
| `test_production` | 76 / 0 |
| `test_market_service` | 25 / 0 |
| `test_batches` | 65 / 0 |
| `test_art_assets` | 75 / 0 |
| `ui_smoke` | 111 / 0 |
| `test_animals` / `test_animal_groups` / `test_animal_care` / `test_land_livestock` / `test_save_safety` / `test_migration` | 47 / 35 / 33 / 32 / 80 / 47，全绿 |

截图：
- `screenshots/p5_slaughter_world_1600_20261214.png`：老农场西侧羊舍 + 屠宰场实机
- `screenshots/p5_slaughter_panel_1600_20261214.png`：屠宰场面板（待宰 1、今日 4/12、羊肉 ×12）
- `screenshots/p5_slaughter_panel_960_20261214.png`：手机横屏布局

## 四、已知边界

- 只支持绵羊和猪；牛、鸡暂不进屠宰线（牛的产出和售价还没定）。
- 生皮、骨头目前只能卖或存着，鞣制、骨粉饲料留到后续版本。
- 重派只支持原单重来，不能改派到别的地块。
- 运输没有车况、路况、车速差异，只有载重和占用。
- 屠宰场限 1 座，日上限固定 12 载重，扩建/升级还没做。