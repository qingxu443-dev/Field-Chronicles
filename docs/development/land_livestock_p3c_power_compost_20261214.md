# P3c 照料台接电、堆肥箱与混合饲料记录（2026-12-14）

## 本轮做了什么

P3b 的自动照料台是“接上就能白干活”的，这轮把它接进已有的动力与耐久体系，同时把粪肥和饲料两条链补成闭环。

### 1. 自动照料台接电力
- 新增 `power_in` 端口与 `farm_automation.power`：每 tick 需求 **2500 动力**，动力半径 **4 格**。
- 复用 `PowerSources`：风车随天气出力（`0.30 + 风强`，上限 1.15），水轮稳定满出力。
- **动力不足降速不罢工**：每 tick 至少照料 1 群，按 `ceil(群数 × 动力比例)` 计算本 tick 预算，起始群逐 tick 轮转，不会永远只照顾第一群；状态行显示“动力 47%，本 tick 照料 1/2 群”。
- **完全没有动力**时本 tick 不干活，提示“没有动力（半径 4 格内没有运转的风车或水轮）”，手动照料（`E` 打开畜栏）不受影响。
- 耐久：`facility_maintenance.json` 新增条目，上限 100、日磨损 3、检修消耗木料 1 + 木板 1；耐久为 0 时自动停工等检修。

### 2. 堆肥箱（粪肥闭环）
- 新设施 `compost_bin`：2×2，木板 3 / 木料 4 / 石料 2，可建多台。
- 每 **120 分钟**把仓库里的 **3 份厩肥**沤成 **1 份堆肥**，写回仓库。
- 不吃电力（自然发酵），耐久上限 120、日磨损 1。
- **整批事务**：厩肥不够、堆肥放不下仓库、设施停用/耐久为 0 时整批不做，不会吃掉一半材料。
- 设施面板新增“建造粪肥处理设施 / 已建成的堆肥箱”，显示累计批次与出肥数量。

### 3. 混合饲料（饲料闭环）
- 新物品 `feed_mix`（混合饲料，22 金，图标新画）：喂食额外 **精神 +4**（基础 +6，共 +10）。
- 磨坊新配方 `mill_mixed_feed`：玉米 2 + 小麦 1 → 混合饲料 3，90 分钟，能耗 5。
- 四种动物的 `feed_items` 都把混合饲料排在第一位：自动照料与手动喂食都会优先用它，用完后回退到小麦/谷物饲料/土豆等原有口粮。

### 4. 美术
- `art/building_windmill.png`：石砌塔身 + 四叶帆，替换原风车占位图。
- `art/building_water_wheel.png`：木轮 + 支架 + 水花，替换原水轮占位图。
- `art/building_compost_bin.png`：木箱 + 腐熟堆 + 两簇绿苗（描边处理，压在草地上也能认出来）。
- `art/item_icons.png` 新增混合饲料图标（麻袋 + 三色颗粒），`art/item_icons.json` 登记坐标 (0,128)。

## 数值表

| 项 | 值 |
| --- | --- |
| 照料台动力需求 | 2500 / tick（每 10 分钟） |
| 照料台动力半径 | 4 格 |
| 照料台耐久 | 100，日磨损 3，检修 木料 1 + 木板 1 |
| 堆肥间隔 | 120 分钟 / 批 |
| 堆肥配比 | 厩肥 3 → 堆肥 1 |
| 堆肥箱造价 | 木板 3 / 木料 4 / 石料 2 |
| 堆肥箱耐久 | 120，日磨损 1 |
| 混合饲料配方 | 玉米 2 + 小麦 1 → 3 份，90 分钟，能耗 5 |
| 混合饲料加成 | 精神 +4（叠在基础 +6 上） |

## 验证

新增 `tests/test_p3c_systems.tscn`，44 项全过：

```bash
/home/user/bin/Godot_v4.7.2-stable_linux.x86_64 --headless --path . res://tests/test_p3c_systems.tscn
```

覆盖：堆肥箱定义与模块注册、3→1 转化、厩肥不足、仓库放不下、停用与耐久为 0、混合饲料物品与图标、磨坊配方材料与产出、喂食精神 +10、自动照料优先用混合饲料不动谷物、照料台动力/耐久配置。

`test_livestock_care` 扩到 35 项，新增：

- 风车停用后不喂不饮，提示“没有动力”，`power_ratio` 为 0；
- 把风车出力压到 900 制造 0 < 比例 < 1，两群畜群下每 tick 只照料 1 群、两 tick 合计喂 4 只（轮转不重不漏）。

其它回归：

- `test_production` 76 / 0（磨坊现在三道配方：面粉 / 玉米粉 / 混合饲料）；
- `test_art_assets` 74 / 0（混合饲料图标纳入映射覆盖）；
- `test_animal_groups` 35 / 0、`test_animal_care` 33 / 0、`test_animals` 47 / 0；
- 全量 `tools/bootstrap.sh --test --skip-art`：0 失败。

## 实机截图

- `docs/development/screenshots/p3c_world_1600_20261214.png`：东岸 A 地块上羊舍、自动照料台、风车、堆肥箱同屏。
- `docs/development/screenshots/p3c_care_panel_1600_20261214.png` / `p3c_care_panel_960_20261214.png`：照料台面板（桌面 / 手机横屏），提示里写明动力要求。
- `docs/development/screenshots/p3c_compost_panel_1600_20261214.png` / `p3c_compost_panel_960_20261214.png`：堆肥箱面板，显示“累计 1 批 · 出堆肥 1 份”。

复现命令：

```bash
/home/user/bin/Godot_v4.7.2-stable_linux.x86_64 --path . --resolution 1600x720 \
  -- --land-demo --auto-care-demo --compost-demo --shot

/home/user/bin/Godot_v4.7.2-stable_linux.x86_64 --path . --resolution 960x540 \
  -- --land-demo --auto-care-demo --compost-demo --ui-facility --facility-compost-only --shot
```

## 已知边界

- 照料台只按“离畜舍最近”覆盖，同一物种第二间畜舍还没细分。
- 自动收产物仍直接进背包，没有料斗/输出箱；背包满时保留待收。
- 堆肥箱一次只沤 1 批（3→1），没做批量队列和发酵进度条。
- 混合饲料只影响精神加成，还没接“产量/品质”影响。
- 风车、水轮换成了正式像素图，但还没有转动动画。

## 下一步

P4：市场采购与运输（外购饲料/牲畜、运输耗时与成本、批量订单），再把纺织（羊毛 → 线/布）接进畜产链。
## 附：CI 失败复盘（Run 49241205085 → 49241867093）

现象：Linux job 在 `bootstrap.sh --test --skip-art` 的 ARTGEN generator 套件报
`buildings_preview.png 帧数 11，应为 12`、`infrastructure_preview.png 帧数 10，应为 12`。
根因不是 Godot 版本差异，而是本阶段把风车/水轮从 `art/water_placeholders/` 换成
`art/building_windmill.png` / `art/building_water_wheel.png` 后，两个图集生成器的
「按 sprite 路径筛选」条件同时失效：基础设施少 2 格，建筑多 2 格。
修法：基础设施生成器改用显式 `INFRA_IDS` 12 项列表；建筑图集排除名单补
`windmill`/`water_wheel`。修后 3×3=9、4×3=12 恢复，CI 双平台绿。
（日志里 `FacilityInstance not declared` 的一串 Parse Error 出现在 `-s tools/gen_assets.gd`
首次执行、`.godot` 尚无 global class cache 时，属既有噪声，不影响结果。）
