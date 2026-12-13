# 自动播种机 v1

日期：2026-12-13
分支：`feat/market-order-partial`
基线：`7aacd89`（动力设施）

## 1. 定位

农业自动化的第二级：灌溉已经能自己开，但“开垦—播种—浇灌—收割”里播种仍然只能一格一格点。

这一版加一台**播种机**：挨着田放好，给上动力，每个 tick 自动把前方的空地补上苗。

- 不替代玩家：一次只播 3 格，覆盖率靠多放几台；
- 不替代农具：种子从**背包**扣，玩家得先把种子备好；
- 不做自动收割：收割单独一版，避免这一版同时动作物成熟与掉落。

## 2. 数据

`data/buildings.json` → `seed_drill`

| 字段 | 值 | 说明 |
| --- | --- | --- |
| 占地 | 1×1 | 可以贴着田边摆，`allow_adjacent` / `allow_farm_edge` |
| 成本 | 木料 4 + 石料 2 + 木板 2 | 早期可造，比水轮便宜 |
| 旋转 | `free`，可旋转 | 覆盖范围跟着朝向走 |
| 覆盖 | `front_3x2`：正前方 3 格宽 × 2 格深 | 朝南时覆盖前方两行 |
| 节奏 | 每 tick 最多 3 格 | `cells_per_tick = 3` |
| 默认作物 | 小麦 | 面板上「换作物」循环背包里有的种子 |
| 动力 | 需求 3000/tick，半径 4 格 | 一台晴天的风车（3150）刚好够 |

`data/facility_maintenance.json` → `seed_drill`：耐久 100，磨损 3/天，检修木料 1 + 木板 1。

## 3. 播种规则

`scripts/farm/seed_drill_service.gd`（autoload `SeedDrillService`，向 `FacilitySimulationService` 注册 `farm` 模块）

一个 tick 的判定顺序：

1. 设施停用 → 「设施已停用」；耐久不足 → 「耐久不足，等待检修」；
2. 动力为 0 → 「没有动力（半径 4 格内没有运转的风车或水轮）」；
3. 动力 0–100% 按比例减格：`budget = max(round(3 × 动力比), 1)`，即最低也会播 1 格；
4. 逐格看覆盖范围（按朝向前方 3×2）：
   - 没开垦 → 跳过，记「覆盖范围内没有开垦好的空地」；
   - 已有作物 → 跳过，记「覆盖范围内都已经种上了」；
   - 季节不合适 → 跳过，记「X不适合在Y季种植（温室除外）」，温室内的格子豁免；
   - 背包没种子 → 停止并记「背包里没有X种子」；
5. 播下：扣 1 颗种子，`SoilManager.set_crop(cell, crop, TimeManager.day_index)`，`planted_day` 记为当天；
6. 结果写「播下 N 格小麦」，动力不满时附「（动力 67%）」。

**设计取舍**：种子从玩家背包扣，而不是机器自带料斗。这样自动化仍然消耗玩家的资源，不需要再引入一套“给机器装种子”的容器交互；代价是玩家背包必须有货，离线挂机也会因为种子耗尽停下来。文档里标注为简化，后续可换成料斗。

## 4. 接口

- `SeedDrillService.crop_of(id)` / `set_crop(id, crop)` / `crops_with_seeds()`（按背包现有种子列可换作物）
- `status(id)` → `{crop_id, seeds, planted_last_tick, power_ratio, reason}`
- `coverage_cells(inst)` → 按朝向算出的覆盖格
- `run_once(inst, now)` → `{ok, instance_id, planted, reason}`
- `simulate_batch(...)`：由调度器每 10 分钟调一次，批处理里所有播种机共用一次结算

存档：和动力一样是**推导状态**——`planted_last_tick`、`power_ratio`、`reason` 都不入档，重启后从 0 开始，读档不会“复活”上一 tick 的结果。

## 5. 界面

- 设施面板（B）标题改为「设施管理 · 水利与自动化」，新增「建造农业自动化设施」板块，播种机在这里建。
- 已建设施列表原来只列水利设施，现在把带 `farm_automation` 的机器也列进来（不显示“网络：未接入”，对机器没意义）。
- 播种机行显示：`播种：小麦 · 背包种子 33 · 上次 3 格` + 原因行 + 动力不足时的「动力 xx%」，右侧「换作物」按钮循环可用作物。
- 设施台账（`facility_admin.gd`）同步显示同一套信息。

## 6. 测试

`tests/test_seed_drill.gd/.tscn`，**52 通过 / 0 失败**：

- 定义与模块注册、覆盖格随朝向旋转；
- 背包没种子时不动；
- 一个 tick 播 3 格、扣 3 颗、`planted_day` 正确；
- 跳过已种与未开垦，两个 tick 刚好把 3×2 铺满；
- 季节限制与温室豁免；
- 无动力不播、接上风车恢复、动力不足减格；
- 停用与耐久门控；
- 换作物后按新作物播种，`crops_with_seeds()` 跟随背包；
- 走真实调度器 tick（`TimeManager.advance_minutes(10)`）也能播下。

回归（全部 0 失败）：power_sources 53、irrigation_auto 56、water_network 68、water_save 28、facility_placement 51、facility_durability 28、facility_interaction 25、scheduler_facility 44、interaction 78、environment 81、construction 83、save_safety 80、migration 35、art_assets 63、d6_integration 19、tools 81、batches 65、ui_smoke 93。

## 7. 截图

```
xvfb-run -a -s "-screen 0 1280x820x24" Godot --path . --resolution 1280x820 -- \
  --demo --seed-drill --weather=clear --noon --drill-view --shot
xvfb-run -a -s "-screen 0 1280x820x24" Godot --path . --resolution 1280x820 -- \
  --demo --facility-ui --seed-drill --weather=clear --noon --panel-scroll=0.85 --shot
```

- `docs/development/screenshots/seed_drill_field.png`：田北边的播种机、旁边一台风车，田里能看到刚播下的苗。
- `docs/development/screenshots/seed_drill_panel.png`：面板播种机行「小麦 · 背包种子 33 · 上次 3 格」「播下 3 格小麦」。

新调试机位：`--seed-drill`（田边摆一台播种机 + 风车，演示田铺好后跑一次播种）、`--drill-view`（相机落到播种机旁边）。

## 8. 没做 / 待平衡

- **数值全是待平衡参数**：3000 动力需求、每 tick 3 格、覆盖 3×2、耐久 100/磨损 3，都没有经过实际游玩调参。
- 没有料斗/容器：种子只从背包扣。
- 没有自动收割，也没有“播种后自动浇水”的联动（浇水仍由洒水器/自动泵负责）。
- 不识别作物轮作收益：只看季节，不看前茬。
- 播种机不能给温室以外的不适合季节的作物破例，温室内才豁免。
- 美术是 32×32 占位图，等美术资源替换。
