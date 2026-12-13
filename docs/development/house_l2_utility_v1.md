# 东厢（house_l2）实用化｜实施记录

日期：2026-12-13
规格：《08｜室内环境、季节与住宅扩建规格》§10.2「既有空间功能补完」
分支：`feat/market-order-partial`

## 1. 开工前事实

东厢 `data/interiors_l2.json` 有 12 个可交互点，但 §10.2 要求的三件事都没做：

- 书桌只是 `journal`（农场日记），**没有通往住宅规划/施工订单的入口**；
- 书架 22,2 完全没有交互，另一张书架只开图鉴，**研究台没有入口**；
- 没有整理柜，`containers.json` 也没有对应的个人容器。

另一个结构性问题是：`InteractionRouter.reload()` 只登记 `interiors.json` 的家具，扩建房间的家具目标从来没有进路由，所以哪怕写了 `action_id` 也点不动。

## 2. 改动

| 位置 | 改动 |
| --- | --- |
| `data/interiors_l2.json` | 主书桌（11,4）改为 `house_plan`「铺开住宅图纸」；边桌（20,4）接 `journal` 保住农场日记入口；书架（22,2）改为 `research_desk`「整理资料」；新增 `dresser`（5,2）作为 `cabinet_storage` 容器 |
| `data/containers.json` | 新增 `house_cabinet`「整理柜」：12 格，可放材料/农产品/食物/种子，`fresh_factor 1.0` |
| `scripts/systems/interaction_router.gd` | 新增动作类型 `house_plan`（开扩建面板）、`research_desk`（开研究面板）；`CONTAINER_BY_ACTION` 增加 `cabinet_storage → house_cabinet`；`reload()` 额外登记 `interiors_l2.json` 的家具目标（带 `skip_existing`，复用主屋同 id 的床/衣柜等，不制造重复 id，也不重复登记门） |

`shop`/`sleep` 等既有判定没有改动；`house_plan` 走的是和地契箱同一个 `expand` 面板，不新增第二套施工 UI。

## 3. 测试

`tests/test_house_l2_utility.gd` / `.tscn` → **50 通过 / 0 失败**

- H1 布局：书桌=house_plan、边桌=journal、书架=research_desk、整理柜=container 且指向 `cabinet_storage`；东厢交互点数量未减少。
- H2 路由：三个新目标都登记、无重复 id、分类为功能类、整理柜映射到 `house_cabinet`；主屋的床没有被复制到东厢。
- H3 面板：`request()` 实测打开 `expand` / `research` / `container:house_cabinet`（用 `panel_spy` 走真实分发路径）。
- H4 容器：12 格、已开放、放 8 件木料后背包 12 件、总数守恒 20、能全部取回、家具类物品被拒。
- H5 旧入口：床/衣柜/壁炉/书柜/钢琴/橱柜/冰箱/料理台/炉灶/猫/狗 11 个目标仍在。
- H6 存档：`house_cabinet` 随 `containers` 块序列化与恢复。

回归（本轮实跑）：`test_interaction` 78/0、`test_environment` 81/0、`test_containers` 89/0、`test_d6_integration` 19/0、`test_art_assets` 60/0、`ui_smoke` 93/0、`test_journal` 86/0、`test_save_safety` 80/0、`test_runner` 156/0、`test_room_state` 85/0。

三处「数量型断言」按事实更新，没有放宽条件：

- `test_interaction`：目标总数 38→42（配置 32→36）、功能类 35→39，名称里写明新增的三项；
- `test_containers`：容器 8→9、序列化块 8→9，并显式要求 `house_cabinet` 存在；
- `test_environment`：原来断言「扩建区带交互的家具必须是 0」，改为**白名单断言**——右半边只允许「资料台 + 日记」两个入口，出现第三个就失败。

## 4. 待平衡参数

- 整理柜 12 格（`containers.json`），可放类型集合。
- 书桌/书架没有额外加成（不提供规划折扣或研究加速），只做入口。

## 5. 明确未完成

- 家具自由摆放（`room_state` 目前只有木凳/落地灯两类）仍未扩展到 §9.8 的完整摆放与迁移。
- 扩建平面预览（扩建前后平面图、入口通道校验、家具迁移冲突高亮）仍未做。
- 书桌/书架的交互在 Windows 上只做了 headless + 路由断言，没有人工点击截图。
- Android 未验收。
