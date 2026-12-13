# 地窖 v1（D22）

对应规格：《08｜室内环境、季节与住宅扩建规格》§9.3 地下室/地窖。

## 做了什么

| 层 | 改动 | 文件 |
| --- | --- | --- |
| 数据 | 新容器 `house_cellar`：24 格，保鲜倍率 **0.35**，`requires_construction: "house_cellar"` | `data/containers.json` |
| 数据 | 新工程 `house_cellar`：900 ALF + 石料×20 + 木料×6，D2，2–3 天，依赖 `house_east_wing`，效果 `container_unlock` | `data/construction_projects.json` |
| 服务 | `InventoryManager` 新增施工门控：`_container_requires` / `_construction_locked()`；`is_container_open`、`can_add_to`、`add_to`、`remove_from`、`transfer` 全部拦截未完工的地窖 | `scripts/systems/inventory_manager.gd` |
| 服务 | `container_def()` 补 `fresh_factor` 与 `requires_construction` 两个字段（只增不改） | 同上 |
| 施工 | `_complete()` 增 `container_unlock` 分支（只发通知，开关由完工记录决定） | `scripts/systems/construction_manager.gd` |
| 室内 | 东厢 (7,6) 放 `box_wood` 作地窖盖板，交互 `cellar_storage` | `data/interiors_l2.json` |
| 路由 | `CONTAINER_BY_ACTION` 增 `cellar_storage → house_cellar` | `scripts/systems/interaction_router.gd` |
| 测试 | 新增 `test_cellar` 40 项；登记进 `bootstrap.ps1` / `bootstrap.sh` | `tests/test_cellar.*`、`tools/*` |

## 口径

- **0.35 不是最终设计值**：介于储藏箱 0.9 与冰箱 0.25 之间，属于**待平衡参数**，只影响腐坏速度，不参与任何经济结算。
- 未建好时不是「开着但空的容器」，而是**不存在**：转移、取出、放入都返回 0，路由给的是「还没建好」提示，不会弹出空面板。
- 保鲜用的是既有批次时间语义（年龄 × 旧倍率 ÷ 新倍率），不是另写一套倒计时，所以从储藏箱搬进地窖会立刻按新倍率折算剩余时间。

## 验收

- `test_cellar` 40 / 0。
- 回归：containers 89、interaction 78、environment 81、construction 83、save_safety 80、migration 35、save_transfer 34、ui_smoke 93、runner 156、batches 65、market 125、art_assets 60、room_state 85、water_save 28、house_l2_utility 50、kitchen_extension 55、workshop_upgrade 76，全 0 失败。
- Windows：`Godot_v4.7.2 --path <project> --quit-after 600` 正常退出（exit 0），无 SCRIPT ERROR；仅有一条既有的 `touch_controls._fit_viewport` 锚点 warning，与本次改动无关。

## 已知缺口

1. **盖板贴图是占位**：现有室内图集没有 hatch/stairs，暂用 `box_wood`。要正式美术需另出一张「地板暗门」。
2. 地窖**没有独立室内场景**，是纯容器；规格里的「地窖内部」视觉未做。
3. 只对玩家开放入口；NPC/工匠不会自动把粮食搬进地窖。
4. Android 未验收（本机无 SDK/设备）。
5. `ci.yml` 未登记 `test_cellar`（PAT 缺 `workflow` scope，推不上去），CI 里不会跑这一套。
