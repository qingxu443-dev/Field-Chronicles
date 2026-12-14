# 土地扩建与畜牧产业｜P0–P2 垂直切片记录

日期：2026-12-14
分支：`feat/market-order-partial`
基线：`95e0c51`

## 这轮做完的

### P0-A 旧畜牧收口
- 鸡舍容量歧义消除：`animals.json` 的 `housing_capacity` 是唯一权威；`buildings.json` 的鸡舍 `capacity` 从 6 对齐为 4。
- `AnimalManager.buy()` 不再依赖 UI 前置检查：畜舍是否建好、圈舍容量、Parcel 总容量、资金全部在业务层最终校验。
- `buy / sell / feed / buy_feed` 增加可选 `request_id`；同一请求重放不会重复扣款、扣料、收款或增加动物。
- 买饲料先检查背包容量；部分入包时退回未入包部分，不再出现“钱扣了、料没进”。
- 饲料选择支持 `feed_items` 列表：鸡/牛吃谷物饲料，羊优先吃小麦，猪优先吃土豆/胡萝卜。

### P1 土地与地图
- 新建 `LandService`：产权、Parcel 用途、Estate 经营区、交易流水、购买事务。
- 首轮地图从 64×48 扩到 **80×60**（2560×1920）。
- 四块新地全部 **22×14**，与现有农田同尺寸：
  - 东岸 A `(54,10)`、东岸 B `(54,27)`
  - 南坡 A `(9,30)`、南坡 B `(9,44)`
- 东侧坐标由规格候选的 x=52 调整为 x=54：现河流最宽处占 x=49..52，x=52 会压水；调整后地块与河道留出一格路。
- 主路延长：西侧纵向路到 y=58，东西向路到 x=53；东岸新增 x=53 纵向路连接 A/B。
- `BuildingManager.can_place_building()` 接入土地门：未购买的新 Parcel 不能落位；建筑不能跨 Parcel。
- 地面 `LandOverlay`：未购地块琥珀色边框并标价；已购地块绿框并标用途。
- 地图视图绘制 Parcel 范围；HUD 顶部新增「土地 (L)」按钮。
- 土地总览面板：逐块显示面积/用途/区域/价格；区域未解锁、钱不够时按钮禁用并说明原因；购买走同一 `LandService`。
- 存档新增 `land` 块；旧档缺省时四块新地全部未购买，老农场永远归玩家。

### P2 羊/猪与首个畜牧业闭环
- 新增物种：
  - 绵羊：羊舍 4 只，Parcel 占用权重 2，每 3 天产羊毛；直接吃小麦。
  - 肉猪：猪圈 3 头，Parcel 占用权重 3，首期只育肥出售；吃土豆/胡萝卜。
- 新增设施：`sheep_pen`（3×2，东岸 A 固定施工点 `57,14`）、`pig_pen`（3×2，东岸 B 固定施工点 `57,31`）。
- 新增施工项目：`farm_sheep_pen`、`farm_pig_pen`；未买对应地块时施工检查会明确拒绝。
- 动物记录新增 `parcel_id`；购买时自动按圈舍落位归属 Parcel。
- Parcel 总容量与圈舍局部容量双重校验；当前东岸/南坡牧场总容量 36 CP，老农场 12 CP。
- 场景实体支持羊/猪；大体型动物改为两列排布，避免 48px 贴图重叠成一条。
- 羊毛/羊肉/猪肉/厩肥 Item ID、图标、物品图集槽位、`item_icons.json` 映射已补齐。

## 自动验收

全部 headless 通过：

| 测试 | 结果 |
| --- | --- |
| `test_animals` | 47 / 0 |
| `test_animal_scene` | 6 / 0 |
| `test_land_livestock` | 32 / 0 |
| `test_art_assets` | 72 / 0 |
| `test_exploration` | 21 / 0 |
| `test_construction` | 83 / 0 |
| `test_facility_placement` | 51 / 0 |
| `test_facility_network` | 24 / 0 |
| `test_scheduler_facility` | 44 / 0 |
| `test_save_safety` | 80 / 0 |
| `test_migration` | 47 / 0 |
| `test_market` | 142 / 0 |
| `test_market_patch` | 43 / 0 |
| `test_market_batch` | 52 / 0 |
| `test_household` | 34 / 0 |
| `test_batches` | 65 / 0 |
| `test_soil_nutrients` | 45 / 0 |
| `test_water_network` | 68 / 0 |

`test_facility_placement` / `test_facility_network` / `test_scheduler_facility` 的固定测试格从原东侧 x=52..59 改到 x=32..39：原格现在是东岸 Parcel 或新增道路，属于扩图后的合理重排，不是放宽断言。

## 实机截图

- `screenshots/land_sheep_world_20261214.png`：东岸 A、羊舍、4 只羊、玩家。
- `screenshots/land_panel_desktop_20261214.png`：1600×720 土地总览。
- `screenshots/land_panel_mobile_20261214.png`：960×540 土地总览。
- `screenshots/animal_panel_sheep_20261214.png`：1600×720 羊舍畜栏面板。

## 还没做的（按规格后续）

- P2 完整 AnimalGroup：分群/合并/跨 Pen 转移/繁殖/用途标签；当前先以逐只动物 + 畜舍容量闭环。
- P4 运输订单、P5 屠宰场与肉类批次、P3 自动喂料/饮水/清粪、P6 性能/真机验收。
- 土地用途付费变更接口已留，但 UI 尚只读；有建筑/动物时会拒绝。
- 新地块的自然障碍清理成本尚未单独计价。

## 直接试

```bash
godot --path . -- --land-demo --ui-land
```

`--land-demo` 会解锁东岸、买下 A 地、建羊舍、放 4 只羊并给 16 份小麦；`--ui-land` 直接打开土地总览。正常新游戏从 600 榆叶起步，需要先探索南面林地/河岸/东面山坡，再逐块买地。
