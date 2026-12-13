# 温室 v1（D23）

对应规格：《08｜室内环境、季节与住宅扩建规格》§7 温室 / 《农场基础设施与自动化》。

## 做了什么

| 层 | 改动 | 文件 |
| --- | --- | --- |
| 数据 | 新工程 `farm_greenhouse`：2200 ALF + 木料×24 + 石料×16 + 木板×6，D3、3–5 天，依赖 `workshop_build`，效果 `greenhouse`（`rect [9,10,6,4]`、`temp_floor 12`） | `data/construction_projects.json` |
| 世界 | `SoilManager` 增 `greenhouse_rect` / `greenhouse_temp_floor` / `in_greenhouse()` / `build_greenhouse()`；`serialize` 多写 `greenhouse` 与 `greenhouse_temp_floor` 两段，老档缺这段时明确重置为空（新游戏不会留下上一局的温室） | `scripts/world/soil_manager.gd` |
| 作物 | `can_plant_season(crop_id, cell = (-1,-1))`：只有传了地块且在温室内才豁免季节；不传地块的旧调用语义完全不变 | `scripts/world/crop_manager.gd` |
| 作物 | `grow_pass()` 逐格算温度：温室内 `max(实际温度, 12℃)` | 同上 |
| 玩家 | 播种时把当前格子传给季节判定 | `scripts/world/player.gd` |
| 施工 | `_complete()` 增 `greenhouse` 分支；`reconcile()` 在「有完工记录但土壤层没温室」时补写 | `scripts/systems/construction_manager.gd` |
| 测试 | `test_greenhouse` 37 项，登记进 `bootstrap.ps1` / `bootstrap.sh` | `tests/test_greenhouse.*` |

## 口径

- **6×4 占地、12℃ 温度下限、2200 ALF 全是待平衡参数**，集中写在工程 `effect` 与 `cost` 里，没有散落到代码。
- 温室**只改判定与温度，不改产量**：产量仍由土壤肥力、湿度、作物基础速率决定。
- 冷天不是停摆：温室外 3℃ 只是变慢。测试断言的是「温室内 3℃ 与 12℃ 增量完全一致」「温室外 3℃ 慢于 12℃」，没有为了好看去改既有生长曲线。
- 温室未建时，`in_greenhouse()` 一律 false，所以冬季拒种提示与旧版本一致。

## 验收

- `test_greenhouse` 37 / 0。
- 回归：construction 83、runner 156、tools 81、save_safety 80、migration 35、save_transfer 34、water_network 68、water_save 28、water_valve 44、facility_interaction 25、scheduler_facility 44、weather_visual 71、environment 81、batches 65、interaction 78、cellar 40、ui_smoke 93、kitchen_extension 55、house_l2_utility 50、workshop_upgrade 76、economy_simulation 12、market 125，全 0 失败。
- Windows：见进度文档同一节的 `--quit-after` 启动记录。

## 已知缺口

1. **地图上没有温室建筑外观**：只写了地块判定，`art/` 里没有温室贴图，农场画面不会多出一座棚。
2. 温室**不自动保温到夜间温度曲线里**，只影响作物生长计算的输入温度，不参与天气/HUD 温度显示。
3. 温室里**没有加湿/通风/加热设备**，与温室相关的设施链（加热器、补光灯）未做。
4. Android 未验收；`ci.yml` 未登记 `test_greenhouse`（PAT 缺 `workflow` scope）。
