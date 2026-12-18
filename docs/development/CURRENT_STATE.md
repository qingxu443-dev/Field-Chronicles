# 当前事实基线（审计 / 交接先读这页）

> 这页是唯一权威的"当前游戏有什么"台账。任何审计、交接、新对话要判断某个功能在不在，先读这里，再决定要不要相信别处看到的结论。
> 最后核对：2026-12-18（dev，v1.48.0）
> Notion 同步页：https://app.notion.com/p/43793483bfdf81e4b883cd544b0d72b6

## 一、基线（唯一权威）

| 项 | 值 |
| --- | --- |
| 开发分支 | `dev`（**不是** `feat/market-order-partial`） |
| HEAD | v1.47.0 提交（葡萄园地基），已推 origin/dev |
| 版本 | 1.48.0 / code 1480 |
| 存档版本 | `SAVE_VERSION = 34`（`scripts/core/save_manager.gd`；v33→v34 新增 `vineyard` 葡萄园块，v1.48 在块内加 `care`/`stats`，旧档补默认；v31→v32 为 `beekeeping` 蜂业块；v30→v31 为货币统一） |
| 测试 | 非 UI 130 套 / ui_smoke 141 条 全过，合计 131 套 / 0 失败（非 UI 首轮 127/130；`test_artgen_crops` 改为数据驱动后 45/0、`test_artgen_generators` 41/0、`test_datacontract` 47/0 独立复跑通过）；新增 `test_beekeeping_core` 134/0，关联 `test_alderbrook` 158/0、`test_town_shop_promo` 97/0、`test_p6_buildings_b6` 181/0、`test_p6_facilities` 145/0、`test_demo_profile` 39/0；`--town-shop-smoke` / `--map-smoke` RESULT OK；演示档重生成（1.40.0 / save 32）；Linux 蜂箱面板截图归档；Windows 本机复验因环境离线未完成 |
| APK | `build/android/FieldChronicles-1.48.0.apk`（96,173,726 bytes，code 1480，versionName 1.48.0，aapt 校验通过，md5 `ca994a9aff195b1123582751091c12b8`；未真机验收） |
| CI | Linux headless 跑全量（非 UI 串行 + `ui_smoke`；`tools/bootstrap.sh` 共 131 条测试命令）；Windows 核心套件加入 `test_beekeeping_core`；本机以全量回归为准 |

### 审计前置规则（三条，缺一条结论就作废）

1. 先 `git fetch && git rev-parse origin/dev`，把 commit 记下来，**写进报告开头**。
2. 凡是基于旧 commit / 旧分支的判断，必须标注「基准：commit」，否则不能当作当前状态。
3. 分支 `feat/market-order-partial` 已冻结在 `be595b4`（12-14 23:00，存档 v23），**它不是当前开发分支**，落后 dev 12 个提交。

## 二、已装系统（能玩到的）

| 系统 | 玩家入口 | 关键实现 | 对应套件 |
| --- | --- | --- | --- |
| 主线委托链（16 件两章） | 顶栏「委托 (J)」/ 跟父母对话 | `scripts/systems/npc_manager.gd`（`main_chain` / `quest_progress`）+ `data/quests.json` v2 | test_quest_chain |
| 土地购置（阶梯地价） | 土地 `(L)` → 买下 | `scripts/systems/land_service.gd`（`PARCEL_DEFS`） | test_land_livestock |
| P0 时间/昼夜/睡眠 | 顶栏 `1x` 速度档 | `scripts/core/time_manager.gd` | — |
| P1 数据契约与存档 | 自动 | `save_manager.gd`（v31，演示档可选 `demo_profile` 块）、`data/*.json` 49 张表 | 存档安全 / 迁移 / 容器 |
| P2 市场与订单 | `探索 (M)` → 市场 | `market_manager.gd`、`data/market.json` | 商业与订单 / 批量交易 / 长期合同 |
| P3 加工·保鲜·厨房 | 设施面板 / 农舍厨房 | `production_manager.gd`、`kitchen_manager.gd` | 加工生产 / 厨房扩展 / 生产链 |
| P3b 果园（果树/灌木） | 走到果园告示牌前（自动弹）/ 按 E / 土地 `(L)` → 果园管理 | `scripts/systems/orchard_manager.gd` + `data/orchard.json`（7 种） | test_orchard |
| P3c 果园告示牌（地头引导） | 买下果园地块即竖牌；靠近自动开面板 | `buildings.json` 的 `orchard_sign` + `land_service._raise_orchard_sign()` + `player._tick_orchard_sign()` | test_orchard_sign |
| P4 土壤·肥料·轮作 | 土地 `(L)` → 土壤 | `soil_manager.gd`、`compost_service.gd` | 土壤养分 / 土壤 pH / 施肥闭环 |
| P4b 育种与谱系 | 牲畜面板 → 育种 | `data/breeding.json` | 畜群与配种 |
| P5 世界·区域·NPC·宠物 | `探索 (M)` | `region_manager.gd`、`npc_manager.gd`、`pet_manager.gd` | NPC / 宠物 / 交互 |
| P6 表现层 | 全局 | 动物漫游、工坊升级、建造、音频；P6 美术 B1–B7（B5 水肥与加工设施 10 个替换占位图；B6 畜牧/加工/动力建筑 12 座统一重画；B7 场景细节 10 张贴图：围栏/路灯/畜牧标牌/草垛/稻草人/收获篮/南瓜堆/果园木箱/夜灯光晕，清单 108 条 approved，v1.39 新增 3 张顾客贴图） | 音频系统（936）/ 工坊升级 / 施工 / P6 B5 设施（145）/ P6 B6 建筑（181）/ P6 B7 场景细节（41） |
| KX-5 作物第二波（17 种） | 种子店 / 田里 | `data/crops.json`（29 种）+ `crop_manager.harvest()` 多轮采收 + `on_season_started()` 季末结算 + `soil_manager.SoilCell.harvest_round` | test_crops_extension |
| KX-6+7 厨房第二波 | 农舍厨房面板 | `data/recipes.json`（64 道）、`kitchen_facilities.json`（7 台）、熟练度 `mastery_level()`、`vitality_manager.gd`（精力/共餐） | test_kitchen_wave2 / 设备队列 / 厨房扩展 |
| 屋内家具布局 | 暂停菜单 | `RoomStateManager.furniture_in/remove_furniture` + `ui_panels._build_furniture()` | test_room_state |
| 产业用地（木材/采石/采铁） | 产业设施面板 / 规划桌 | `industry_manager.gd`、`data/industry.json`（三家全开放，采铁场 2400 金、日产 0.5/1.0/2.0）、`land_service.can_place_industry` | test_industry / test_iron_chain |
| 采铁→炼铁→精钢工具 | 采铁场现场领取 → 工坊金属区（W3）→ 工具升级 | `crafting_recipes.json` 的 `workshop_smelt_iron`（2 矿→1 锭/60 分）、`tools.json` 精钢档 | test_iron_chain / test_tool_upgrade |
| 温室（farm_greenhouse） | 规划桌 → 已建成；田里见玻璃罩 | `soil_manager.build_greenhouse` + `greenhouse_overlay.gd` + `crop_manager` 季节放行/温度托底 | test_greenhouse |
| 地窖（house_cellar） | 东厢室内交互点 `cellar_storage` | `data/containers.json`（24 格、保鲜 0.35 倍）、`construction_projects.json` 完工解锁 | test_cellar |
| 村镇日常事件 + 公告栏周期刷新（04 号规格首期） | 广场公告栏 / 每天清晨 HUD 提示 | `TownEventsManager`（按世界日确定性派生，不占存档）、`data/town_events.json`、`data/town_notices.json`；集市日每 7 天一次（浮动 ±14%）、行商收菜 +10%、河鲜贩子 +15%、氛围事件标明无奖励 | test_town_events |
| 周期性居民委托（04 号规格二期 + v1.28 扩展） | 找三名村镇 NPC 对话 / 公告栏「本周居民委托」/ 委托面板（J） | `data/town_commissions.json` 三条周常模板：`plaza_supplies`（埃莉诺，木料×8 → 90 金 + 6 好感）、`market_shed`（迈尔斯，木板×4 → 110 金 + 6 好感）、`pantry_eggs`（托马斯，鸡蛋×6 → 160 金 + 6 好感），均 7 天一轮、5 天期限；`NpcManager` 派生 `cycle_<模板>_<期>` 实例并支持 `cycle_quests_current()` / `deliver_text()`；`dialogues.json` 为三人补 offer/nudge/done/expired 对话；公告栏新增「本周居民委托」只读区、委托面板新增「村镇周期委托」区；过期接取/交付返回 `QUEST_EXPIRED` 且不扣料不发奖 | test_town_commission（62）+ test_town_commission_wave2（208） |
| 村镇可购买房屋「Hearth & Ladle 炉边小馆」（v1.35.0） | 村镇炉边巷 `[33,31]` 小馆门口按交互 → 购房契约（28,000 金）→ 进店；北墙陈列台开橱窗、东侧收银台领钱 | `scripts/systems/town_shop_manager.gd`（autoload `TownShopManager`）+ `data/town_shop.json`：6 格×12 份只收成品菜、按 `batch_id` 继承品质/保鲜、过期确认丢弃；三档定价实惠 ×0.90/客流 ×1.20、市价 ×1、精品 ×1.15/客流 ×0.80；日切 `_on_day_started` 幂等结算客流（基础 6+声望等级/2，集市+2、节庆+4、小雨−1、暴雨−2、下限 3，乘档位加权与品类多样性 +8%/类上限 +32%）与卖货权重（品质×保鲜×0.75^同菜前格数），过期记损耗；`pending_cash` 收银台 `collect_cash` 手动领取并立即落档；`data/interiors.json` 新增 20×11 `town_shop` 房间（`town_shop_display [7,3]` / `town_shop_register [15,3]`）；`town_world.gd` 新增建筑 `hearth_and_ladle` 与炉边巷 `in_hearth_lane`（x11..44,y36..37），外部贴图随已购切换；`save_manager.gd` 可选 `town_shop` 块（`SAVE_VERSION` 仍 30）；`ui_panels.gd` 四面板（buy/display/pick/register）按钮 ≥44px；`--town-shop-smoke` / `--town-shop-view` 验收入口 | test_town_shop（100）+ test_alderbrook（158） |
| 炉边小馆升级（v1.36.0） | 小馆陈列台顶部「小馆升级」→ 三项升级面板 | `data/town_shop.json` v2 新增 `upgrades`/`upgrade_order`：大橱窗 8,800 金（slots 6→8、容量 96）、暖灯招牌 4,800 金（客流 ×1.15，空店预览与结算同口径）、堂食角 6,600 金（多样性每类 +4%、上限 +16%）；三项任意顺序买断，未购/未知/余额不足/重复均拒绝不扣钱；`slots_count()` 动态按升级扩格并保留旧库存；`town_shop` 存档块追加 `upgrades` 三键 bool 快照白名单清洗（旧档缺字段按 6 格未升级，缺格补齐/多格截断），`SAVE_VERSION` 仍 30；`ui_panels.gd` 新增 `town_shop_upgrade` 面板并在 `town_shop_display` 加「小馆升级」入口；`--town-shop-smoke` 增加升级购买与 `signboard_in_save=true` 校验，`--town-shop-view --shop-view=upgrade` 出升级截图 | test_town_shop_upgrades（95）+ test_town_shop（100） |
| 看店学徒（v1.37.0） | 小馆陈列台顶部「看店学徒」→ 雇佣面板；日切自动代收与补货 | `data/town_shop.json` v3 新增 `staff`：看店学徒 · 小满，雇佣 9,800 金、日薪 160 金、新格默认市价档；`TownShopManager` 新增 `staff_hired`/累计代收/日薪/补货/`last_staff_day`，`hire_staff` 校验未购房/已雇/余额不足，`run_staff_routine` 每日凌晨先结算再代收（待领 0 不扣薪、不足 160 保留累计、≥160 扣日薪净额进钱袋、同日幂等），随后 `_staff_auto_restock` 按过期最后+快过期优先将背包成品补进同菜同品质未满格或空格（跳过过期、保留已有档位）；`town_shop_staff` 面板与陈列台入口、收银台自动代收提示；存档 `town_shop` 块追加 5 个 staff 字段并清洗（旧档按未雇），`SAVE_VERSION` 仍 30；`--town-shop-smoke` 加入雇佣/日切/存档链路，`--town-shop-view --shop-view=staff` 出截图 | test_town_shop_staff（94）+ test_town_shop（100）+ test_town_shop_upgrades（95） |
| 套餐牌与今日促销（v1.38.0） | 小馆陈列台顶部「套餐促销」→ 促销/套餐面板；次日 00:00 结算生效 | `data/town_shop.json` v4 新增 `promo_order`/`promotions`（`none` 不挂、`happy_hour` 傍晚折扣 ×1.25/×0.90、`sampling` 门口试吃 ×1.40/×0.95、`signature_night` 招牌夜宴 ×0.85/×1.20）与 `combo_order`/`combos`（`farmer_lunch` 奶油奶酪面包+黄油烤土豆 +2 客 ×1.10、`warm_soup` 农家蔬菜炖锅+蒜香面包 +2 客 ×1.12、`tea_time` 蓝莓松饼+梨塔 +3 客 ×1.08）；`TownShopManager` 新增 `promo_mode`/`combo_id` 与 `promo_ids/promo_def/promo_name/current_promo_id`、`combo_ids/combo_def/combo_name/combo_items/combo_item_names/current_combo_id`、`set_promo/set_combo`（免费、未购 `not_owned`、未知 `unknown_promo/unknown_combo`、幂等 `changed=false`、`set_combo("none")` 撤下）、`combo_ready/selected_combo_ready/is_combo_ready_now/combo_missing_items/effective_unit_price`；促销乘客流（与暖灯招牌叠乘，下限 3），套餐按开卖时每道菜都有库存才激活，激活后加固定客流、成员菜按套餐倍率加价（四舍五入最低 1）；账本行新增 `base_unit_price/unit_price/combo_member/combo_bonus=max(0,(生效价−标价)×销量)`，条目新增促销/套餐字段与 `combo_bonus_revenue`；`town_shop_promo` 面板及陈列台/收银台入口（橱窗显示标价→促销预估、账本显示促销/套餐加成）；存档 `town_shop` 块追加 `promo_mode`/`combo_id` 白名单清洗（旧档按 `none`/`""`，`SAVE_VERSION` 仍 30）；`--town-shop-smoke` 加入套餐促销链路与存档校验，`--town-shop-view --shop-view=promo` 出截图 | test_town_shop_promo（97）+ test_town_shop（100）+ test_town_shop_upgrades（95）+ test_town_shop_staff（94） |
| 小馆顾客进店动画 + 货币统一为金（v1.39.0） | 村镇炉边巷看顾客进店；全游戏金额统一显示「金」 | `data/town_shop.json` v5 新增 `crowd`（08:00–19:59、最多 4 名、每 2 客 1 人、每秒刷新预估客流）；新脚本 `scripts/world/town_shop_crowd.gd` 纯表现层：人数 `clamp(ceil(guests/2),1,4)`、14.4s 周期按 `cycle*i/4` 错峰、沿左右巷口→转角 `(1136,1194)`→门口 `(1136,1130)` 往返、进店淡出/离店淡入，`ShopVisitor_0..3` 挂村镇 `Entities` 参与 y-sort，提供确定性 `advance()` 与快照接口；`town_world.gd` 新增 `_build_crowd()`/`shop_crowd()`；3 张 32×32 顾客贴图 `art/npc_customer_a/b/c.png`（`art_manifest` approved 105→108）；`EconomyManager` 改为唯一货币 `GOLD/金`、`format_money()` 统一「N 金」、`START_MONEY=600`，旧档口径 `1 榆叶=1 金、1 榆冠=100 金`；`SAVE_VERSION` 30→31 新增 `_migrate_30_to_31` 归一 GOLD 元数据并清理 ALF/ACR 旧键，金额数值 1:1 保留，历史流水键 `delta_alf` 保留兼容日报；`data/economy_catalog.json` v2 与 `reputation.json` 元数据同步 GOLD，日报/声望/统计/设施/水产文案全部改「金」；`--town-shop-view --shop-view=crowd` 新增截图机位 | test_town_shop_crowd（54）+ test_economy_currency（41）+ test_daily_report_panel（40）+ test_scene_decor_b7（41）+ test_p6_buildings_b6（181）+ test_town_shop（100）+ test_town_shop_upgrades（95）+ test_town_shop_staff（94）+ test_town_shop_promo（97）+ test_alderbrook（158） |
| 蜜蜂养殖·蜂业地基（v1.40.0） | 设施管理「建造蜂业设施」→ 放置 `beehive`；走到蜂箱旁按 E 开蜂箱面板 | `data/beekeeping.json` v1（3 座上限、6 格花源、三级蜂箱 木箱蜂巢/加层蜂箱/标准蜂场、健康 35–100、天气季节系数、品质评分、积压 2 轮）；`BeekeepingManager`（建造/升级原子扣料、每日 07:00 产蜜、收获入包、品质/花源报告、存档块、授粉接口未接入）；物品 `beeswax` 蜂蜡 / `royal_jelly` 蜂王浆（`fridge` 白名单加 `ingredient`）；建筑 `beehive` 2×2、占用上限 3；占位贴图 `art/building_beehive.png`；`beekeeping_panel.gd` 标签/状态/收获/升级/花源；`--beekeeping-view --shot` 截图机位 | test_beekeeping_core（134） |
| 葡萄园（v1.47.0） | 土地 `(L)` 买「南坡葡萄园」→ 土地页「葡萄园管理」 | `data/vineyard.json`（立架 木料2+60金/分数+6、白羽 24 天 6–8 串 26 金、赤岩 30 天 7–9 串 34 金、霜挂 34 天 3–4 串 52 金且限夏秋、早收 −6/正常 0/晚收 +4 且产量 ×0.9、五档阈值）；`VineyardManager`（地块用途校验、立架、栽种、生长、成色评分含天气与蜂箱授粉、采收写 KX-10 批次品质、存档块）；`land_service.gd` 新增 `vineyard` 用途与 `parcel_east_d`（[32,26,12,8]/1800 金）；`vineyard_fx.gd` 运行时贴图表现；`SAVE_VERSION` 33→34 | test_vineyard（54） |
| 园务管理（v1.48.0） | 葡萄园面板 →「园务」区块 / 单株行缩写按钮 | 五动作：修剪(春)/疏果(夏)/除叶(夏)各 +3、封顶 9；熏烟(≤2℃、麦麸×1、+2 且免冻伤)、埋土(冬、麦麸×2、来年成熟 ×0.9，没埋 ×1.3)；成色新增 soil/care/frost/rot 四项；`rain_streak`/`frost_nights` 日结；越冬翻页重置 harvests 并写 grow_mult；`vineyard` 块结构 v2 | test_vineyard_care（51） |
| 南境荒野 512×512 + 64×64 区块流式加载（v1.34.0） | 农场南口 `[4,57]` 走到出口格进入；荒野北口回农场 | `data/maps.json` 第 3 张图 `south_wilds`（builder `stream`，512×512，64×64 Chunk，8×8=64 块）；`scripts/world/chunk_generator.gd`（纯数据确定性生成，`GEN_SEED=20261217`，主路/河流/5 个湖塘/生态区/可采集树石）；`scripts/world/stream_world.gd`（`LOAD_RADIUS=1` 最多 3×3=9 块，Terrain/Decor 双 `TileMapLayer` + y-sort 树石，`activate`/`deactivate`/`sync_to_cell`/`harvest_object`）；`scripts/systems/stream_world_state.gd` autoload（`cleared`/`visited`，存档可选 `stream_world` 块，`SAVE_VERSION` 仍 30）；`main.gd` 接入流式地图切换/落点判定/`--stream-smoke`/`--stream-view`；`map_view.gd` 8×8 Chunk 概览 + 加载窗口黄框 | test_chunk_streaming（110）+ test_alderbrook（158） |
| 社区厨房 + 社区餐桌周常（v1.32.0） | 社区会堂公共灶台（公告墙旁 `hall_community_kitchen`）/ 公告栏 / 委托面板（J） | `CommunityKitchenManager` + `data/community_kitchen.json`：3 道公共食谱（社区大锅炖菜 / 蜂蜜面包 / 豌豆浓汤，每锅 2 份、每锅从背包扣食材、每日 2 锅份额、背包满整锅回滚）；2 条周常餐食订单（炖菜×4 → 180 金 + 埃莉诺好感 6；蜂蜜面包×4 → 210 金 + 托马斯好感 5，7 天一轮 / 5 天期限，过期不扣料、下一轮自动刷新）；社区餐食注册进统一物品表；存档 `community_kitchen` 可选块（`SAVE_VERSION` 仍 30）；公告栏 / 委托面板展示「社区餐桌周常」只读区 | test_community_kitchen（157） |
| P6 B7 场景细节与夜灯（v1.33.0） | 农场/果园/畜牧区/村镇世界 | `tools/art_generation/gen_scene_decor_b7.py` + 10 张 `art/decor_*.png` + `data/scene_decor.json` + `scripts/world/scene_decor.gd`：农场围栏 `[54,27,22,14]` 留入口、农场 9 盏/村镇 12 盏路灯、畜牧标牌、草垛、稻草人、收获篮、南瓜堆、果园木箱（需已购果园）；按季节筛选装饰；18:00 起亮、21:00 全亮、5:00 起熄、7:00 全灭，加法混合光晕覆盖路灯与建筑窗口；`farm_world`/`town_world` 接入并随买地/换季重建；纯视觉不进存档、不参与碰撞；`art_manifest` 新增 10 条 approved（95→105） | test_scene_decor_b7（39） |
| Android 触屏收尾（v1.33.0） | 手机横屏触屏操作 | `input_manager.gd` 触摸点按改为松手未拖动（≤16px）且时长 ≤450ms 才触发，`_fire_touch_tap` 先 `player.aim_at_screen_pos()` 再 `use_tool`；原生触屏普通世界忽略模拟鼠标、设施放置/室内装修放行；`player.gd` 新增 `aim_at_screen_pos`；`touch_controls.gd` 统一触屏键描边/落影/圆角/按压缩放并阻挡可见按钮区域点击，面板打开清虚拟摇杆与按住状态；`ui_panels.gd` 主面板取名 `PanelFrame`、裁切并按实际尺寸居中，`daily_report_panel.gd` 日报改为居中定尺 + 视口尺寸变化重排；`main.gd` 新增 `apply_android_fullscreen()` 启动与回前台重应用；调试参数 `--night`/`--b7-demo`/`--b7-orchard`/`--town-view` 供截图 | test_android_touch（51） |
| 村镇 NPC 专属立绘 + 图集 region 修复（P6） | Alderbrook 广场 / 行情牌 / 商店门口 | 埃莉诺 / 迈尔斯 / 托马斯各一张 32×32 独立贴图（`art/npc_eleanor.png` / `npc_miles.png` / `npc_thomas.png`，`tools/art_generation/gen_town_npcs.py` 生成，`data/art_manifest.json` 三条 approved）；`town_world._make_npc_sprite` 直接加载独立贴图，回退图集时修掉像素坐标误乘 T 的 region bug，不再染色复用 | test_town_npc_art（47） |
| 演示存档满声望可移植 | 导入 `field_chronicles_demo.fcsave` | 演示档写入 `demo_profile{xp:6000,cosmetics:[cos_artisan,cos_festival]}`；读档 `SaveManager.apply_demo_profile` 在 `RoomStateManager.deserialize` 之前合入本机账号档案（只补不扣、幂等），新设备导入即 10 级且两套套装可穿 | test_demo_profile（39） |
| P7 鱼塘与水产 | 世界里两座鱼塘 | `scripts/world/pond_manager.gd`（638 行）、`data/fish.json` | 水产（51） |
| D23 农场档案与声望 | 顶栏 `档案 (P)` | `player_profile_store.gd`、`reputation_manager.gd` | 档案（79） |
| D22/D24 套装与衣柜（v1.29 可组合图层） | 农舍衣柜 →「套装图层（混搭）」 | 整装预设保留（`art/player_artisan.png` / `player_festival.png`，旧档兼容）；拆出 5 个部位图层（帽子 / 上装 / 围裙·内搭 / 下装 / 鞋，`art/outfit_{artisan,festival}_{hat,top,apron,bottom,shoes}.png`）与中性底模 `art/player_layer_base.png`（`tools/art_generation/gen_reputation_outfits.py` 统一生成，`art_manifest` 新增 11 条 approved）；`RoomStateManager` 新增 `layer_mode` / `worn_layers` / `set_layer_ex` / `clear_layers` / `outfit_layer_paths` / `layer_summary_text`，支持整装卡片一键回整套、单层穿脱与跨套混搭、未解锁拒绝；`player.gd` 混搭时以中性底模 + 最多 5 个 `Sprite2D` 图层同帧同步绘制；存档写入可选 `layer_mode` / `layers`，旧档无此块仍按整装读，锁定/未知部件读档时自动剔除 | 衣柜（36）+ 套装图层（228） |
| 日常经验四池 + 经济守门 | 档案页可见进度 | `data/reputation.json` → `daily_xp.pools`、`tools/sim_economy.py --check` | 数值基线（45） |

## 三、明确未完成（别当作已有）

- **蜂业后续版本未做**：v1.41 蜂产品加工配方与市场销路、v1.42 授粉接入作物/果园与蜂箱正式贴图/粒子、v1.43+ 全局物流均未开始；`BeekeepingManager.pollination_quality_bonus()` 目前只有接口，没有接入任何作物/果园结算；蜂箱贴图是 64×64 占位图，`art_manifest` 标 placeholder。
- **Android 真机验收：没做。** 目前只有 debug APK，跑过的是 headless 回归 + xvfb 截图，没在真机上点过；v1.33.0 的触屏防误触/触点瞄准/面板居中/回前台全屏与 v1.34.0 的南境荒野流式地图都只有自动化断言与无设备构建校验，仍需真机最终确认。
- **P6 正式美术已做完 B1–B7 + 村镇 3 名常驻 NPC 专属立绘**（地形 / 主建筑 / 作物 / 动物 / 水肥与加工设施 / 畜牧·加工·动力建筑 / 场景细节与夜灯 / NPC，见 `docs/development/p6_art_spec_v2.md`）；建筑表 35 条已无 `water_placeholders/` 引用，旧占位文件仅作 ARTGEN 回归基线保留。但**全是程序化像素图 + 人工调校**，不是外包手绘；`test_art_assets` 84 条与 B7 39 条守尺寸、透明底与摆放规则，不守"好看"。
- **NPC 周期委托仍为 3 条模板；社区餐桌周常 2 条已独立接入**（v1.32.0：`CommunityKitchenManager` + `data/community_kitchen.json`，社区会堂公共灶台每日 2 锅、3 道公共食谱、2 条餐食订单，7 天一轮 / 5 天期限；不占用 `NpcManager` 三名 NPC 的周期对话门控）。
- **套装图层已可组合，但仅限两套声望套装的 5 个部位**（帽子 / 上装 / 围裙·内搭 / 下装 / 鞋）：基础三套（工装/厚外套/旧背心）仍是整身染色预设，不拆图层；两套套装的 5 个部位各自可跨套混搭或单独脱掉。

## 四、常见误判对照

| 审计里的说法 | 仓库实际 |
| --- | --- |
| `player_profile_store.gd` 未找到 | 313 行，存在于 dev |
| `reputation_manager.gd` 未找到 | 517 行，存在于 dev |
| `data/reputation.json` 未找到 | 363 行，含十级阈值 + 四池日常经验 |
| `tools/sim_economy.py` 未找到 | 339 行，带 `--check` 守门 |
| `scripts/systems/fish_manager.gd` 未找到 | **没有这个文件**：鱼塘与水产全在 `scripts/world/pond_manager.gd`（638 行） |
| `data/ponds.json` 未找到 | **没有这个文件**：鱼塘实例是玩家挖出来的，存在存档里 |
| 存档仍是 v23 | dev 是 30 |
| RoomStateManager 只有三套染色外观 | dev 是 5 条（3 基础 + 工匠 + 庆典） |
| 两套套装只是换了配色 | 那是 v1.2.0；v1.3.0 已重画 16 帧真轮廓（帽形/身宽/下摆都不同） |
| D22/D23/P7 需要"先找回并整合" | 都在 dev 上，且已进 1.2.0 / 1.3.0 的 APK |

## 五、自己动手验一遍

验证功能是否真的进了仓库：

```bash
git fetch origin && git rev-parse origin/dev
for f in scripts/core/player_profile_store.gd scripts/world/pond_manager.gd data/fish.json; do
  git cat-file -e origin/dev:$f && echo "OK $f"
done
```

验证功能是否真的进了安装包：

```bash
unzip -l build/android/FieldChronicles-1.34.0.apk | grep -E "(player_profile_store|reputation_manager|pond_manager|reputation.json|fish.json)"
```

期望看到 5 个文件（3 个 .gdc 编译字节码 + 两张 json；另有 3 个 .remap 伴随行），例如 `assets/scripts/systems/reputation_manager.gdc` 约 14 KB、`pond_manager.gdc` 约 17 KB。

## 六、版本历史

| 版本 | commit | 日期 | 关键内容 |
| --- | --- | --- | --- |
| 1.0.0 | `9612dc9` | 12-15 02:29 | P7 鱼塘与水产闭环，存档 v25 |
| 1.1.0 | `4f8041d` | 12-15 07:00 | D23 农场档案与账号级声望 |
| 1.2.0 | `7b7ccf6` | 12-15 08:04 | D22 两套声望套装 + 卡片衣柜 + 日常经验池 + 经济模拟 |
| 1.3.0 | `d6a2493` | 12-15 09:08 | D24 套装 16 帧真轮廓 + 日常经验四池 + 经济守门进 CI |
| 1.3.1 | `383e821` | 12-15 10:18 | P6 正式美术 B1–B4（地形 / 建筑 / 作物 / 动物）+ 回归修绿三处 |
| 1.3.2 | 见本节 | 12-15 11:00 | 演示存档（满声望/满资金/牛羊鱼齐）+ 存档管理面板一键生成入口 |
| 1.3.3 | 见本节 | 12-15 14:30 | 真机试玩六条缺陷修复：面板滚动保位、树石与建筑按距离择近、建造面板补畜舍入口、演示存档补默认建筑、角色朝向不再翻转、牲畜满编校验 |
| 1.4.0 | 见本节 | 12-15 17:10 | 主线委托链 v1.4：父母对话发放 10 件贯穿十级的主线（翻地→播种→收获→卖货→鸡舍→买鸡→水泵→鱼塘→订单→声望 Lv.5）；累计目标接取时记基线，建筑/畜牧/鱼塘/等级读实时状态；新增「家里托付 (J)」面板与顶栏进度按钮 |
| 1.3.4 | 见本节 | 12-15 15:40 | 畜舍进入正常造价体系（木料/石料/木板）并显示占地尺寸；存档 v26→v27 迁移给旧档补回农舍/仓库/种子商店 |

| 1.5.0 | 见本节 | 12-15 21:40 | 主线第二章（经营）：第 11–16 件（加工 3 批 → 图鉴 8 种作物 → 买下第二块地 → 合同累计交付 10 份 → 完成 1 项研究 → 声望 Lv.10）；新增 4 类目标判定（parcel_owned / contract_deliver / research_done / codex_crop）；土地价格按回本周期重定 220/260/180/240 → 3600/4800/2800/6000，面板显示还差多少 |
| 1.8.0 | 见本节 | 12-16 04:10 | 厨房四台设备 + 燃料：新增 `data/kitchen_facilities.json`（料理台/炉灶/烤炉/汤锅，含 fuel_minutes_per_unit 与各自取货口），`KitchenManager` 改为数据驱动设施（`facility_def`/`facility_ids`/`is_built`/`built_facilities`/`needs_fuel`/`fuel_cost`/`fuel_stock`），烤炉与汤锅需扩建后才装得上（`requires_expansion`）；明火设备开锅按 30/40/20 分钟一根柴扣 `firewood`（背包/仓库/屋里柜子都算数），没柴不开锅、被拒不掉料不扣柴、倒掉不退柴；新增 `kitchen_oven_out` / `kitchen_kettle_out` 两个取货口（容器 12→14）；6 道新菜（黄油烤土豆/蜂蜜烤南瓜/奶油奶酪面包/番茄浓汤/草莓糖渍/甜玉米奶油汤），配方 14→20；`DataSchema` 设施校验改为读设施表；厨房面板加设备切换、燃料条与未装提示；演示档补新菜原料；新增 `test_kitchen_fuel` 51 条断言 |
| 1.9.2 | 见本节 | 12-16 08:50 | 老档补告示牌：`LandService.ensure_orchard_signs()` 在 `SaveManager.deserialize` 恢复完建筑之后调用，给 1.9.1 之前就买下、土地上还没有牌子的果园补一块（只补缺的、已有不动、超上限不补）；`test_orchard_sign` 补 3 条断言到 25 条 |
| 1.9.1 | 见本节 | 12-16 07:40 | 果园引导牌 + 时间停表修复：新增建筑 `orchard_sign`（果园告示牌，1×1，interact=open_orchard，`art/building_orchard_sign.png`），买下"果园"用途地块时在地头外侧自动竖一块（不占可栽格、重复买不叠牌、农田地块不立牌）；玩家走到牌子 46px 内自动弹出果园面板，离开 96px 后复位可再次触发，另支持按 E 打开；修复演示档"时间锁死在早上六点"三处成因——安卓实体返回键以前无响应导致面板关不掉、`ui_open_count` 长期 > 0 时间永久冻结，只发焦点事件的机型收不到 RESUMED 导致 `suspended` 永久为真，HUD 速度按钮点成「暂停」无醒目提示；现补 `NOTIFICATION_WM_GO_BACK_REQUEST` 关面板、`NOTIFICATION_APPLICATION_FOCUS_IN` 解除挂起、主循环对"计数>0 但面板不可见"的泄漏自动归零、暂停档按钮显示「▶ 继续」并变色；新增 `test_orchard_sign` 22 条断言 |
| 1.9.0 | 见本节 | 12-16 06:20 | 果园系统：新增 `data/orchard.json` 7 种植物（苹果树/梨树/樱桃树/李树 4 果树 + 树莓丛/黑加仑/蓝莓丛 3 灌木，含 grow_days / regrow_days / yield / season / 苗价 / 果价）；新增 autoload `OrchardManager`（地块须已拥有且用途为 orchard 才能栽，一格一株，采完不清株只重置计时、同一株可反复采、老树累计采 3 次后 +1 产出，支持单株采与整块地一次采完，未知植物 id 读档丢弃）；`objects.png` 按 young/fruit/resting 三态缩放调色渲染；`items.json` +14（7 果实 + 7 苗）、`item_icons.json` 108→122、种子商店上架 7 种苗、经济目录 82→96；存档挂 orchard 块（v28 内，不升档版）；果园面板按地块分组、可逐类栽苗/整块采收；玩家站在果园地块按 E 直接进面板；演示档预置 7 株已结果 + 各苗木与果实；新增 `test_orchard` 41 条断言 |
| 1.7.1 | 见本节 | 12-16 02:35 | 土地补丁：东岸 B 地块改为果园用途（capacity 0，desc 改写），新增东岸 C 地块 [54,41,22,14] 7200 金的农田用途；`SoilManager.add_farmland()` 支持买地即开垦（不再只有单个 farm_rect），`is_farmland()` 改为按真实土壤格判定，`_soil_type_at()` 按地块自身左右位置分砂/壤/黏；`LandService._open_farmland()` 在 crop_field 地块买下时当场铺土；`farm_world` 连接 `farm_built → refresh_all_visuals` 让新田立刻显形；新增 `test_farmland_parcels` 36 条断言 |
| 1.7.0 | 见本节 | 12-16 01:40 | 厨房最小闭环 KX-1a+2+4（每设备独立队列与取货口）：`kitchen_counter_out` / `kitchen_stove_out` 两个只收 food 的取货口（8 格）；`KitchenManager` 新增 `slots_of` / `busy_count` / `free_slots_of` / `task_facility` / `queue_of` / `out_container` / `out_count` / `collect_from` / `abandon`，`can_craft` / `craft` 支持按设施归属与工位判定，成品改为先进该设备取货口再主动领取（取货口也满才落 `pending` 暂存不丢）；`_build_kitchen()` 整段重写为本设备工位 + 取货口收取 + 倒掉在烧的锅 + 另一台设备只读摘要；扩建价按冻结包改为 12000 金 + 木料 100 + 石料 80 + 板条 80、工期 2–4 天；演示档预置厨房已扩建（两台设备各 2 工位）并压入厨房原料与柴火；新增 `test_kitchen_facilities` 46 条断言 |
| 1.6.0 | 见本节 | 12-15 23:20 | 厨房大型扩展 KX-0 数据地基：注册 9 个新物品（柴火/砂糖/黄油/奶油/可可粉/橄榄油/醋/蜂蜜/黑胡椒）；品质 3→5 档（新增 good 优良 / perfect 完美，prime/fine 保质系数保持 1.35/1.15 不漂移，旧档「优/良」中文别名兼容）；新增 `DataSchema` 数据契约校验器与 `test_data_foundation` 85 条断言；存档 v27→v28 补 kitchen_expansion / kitchen_facilities / production_jobs / orchard_plants / kitchen_skill / family_meal_history 六块（不补造历史、不改旧 kitchen 块） |

| 1.12.0 | `8f199b5` | 12-16 14:10 | 多地图基建落地：`data/maps.json` + `MapRegistry` / `MapRouter` / `WorldManager`，Alderbrook 村镇 64×48 独立场景（14 实体、3 名 NPC 带室外日程），存档 v29→v30 加 `world_location{map_id,x,y,entry_id}`，公告栏 4 类卡片 + 行情牌，`--map-smoke` 六步 |
| 1.13.0 | 见本节 | 12-16 15:30 | 村镇三扇「未开放」的门接通：面包房 20×11 / 旅店 20×11 / 会堂 22×12 进 `data/interiors.json`（房间 9 间），交互新增 `bakery_counter` / `inn_bed`（房费 25）/ `town_notice`；新增 `SaveManager.suppress_auto_save` 防测试覆盖玩家存档 |
| 1.14.0 | `5c93223` | 12-16 16:40 | 村镇商户账户：新增 `bennetts_general_store`（资金 18000、8 项日用品、收购位 6），商户配置带 `entry{map_id,room}`，`MarketManager.shop_for_entry()` / `enter_shop_for()`，`tests/test_market_bennett.gd` 38 条 |
| 1.15.0 | `9cdd607` | 12-16 18:00 | 修「收货架容量不足却按全额付钱」的刷钱漏洞（整笔拒绝而非部分成交）；账本加 `side:"sell_only"`，`restock_all` 跳过收购位；`test_market_m3_chain` 27 条 |
| 1.16.0 | `fc1ef5f` | 12-16 19:20 | KX-10 第一步：厨房成品带品质（`quality_for` = min(最差原料档 + 熟练加成, 2 + 熟练等级)，开工即定档），台面暂存 `pending_quality`，`quality_price_factor` 1.10/1.22/1.36/1.50 进卖价；`test_kitchen_quality` 24 条 |
| 1.17.0 | `697fc57` | 12-16 20:40 | 作坊加工吃同一套熟练度（`MASTERY_STEPS [3,8,16,30]`），开工定档、成品按品质分堆、`collect` 不再丢品质；`test_craft_quality` 34 条（含与厨房公式不分叉的交叉断言） |
| 1.18.0 | `1a2cf8a` | 12-16 22:00 | 建造耐久吃材料成色：`quality_durability_factor` 1.08/1.15/1.25/1.35，交料时记 `build_quality` 并透传到 `FacilityDurability.ensure()`，老档已有耐久上限不被覆盖；`test_build_quality` 26 条 |
| 1.19.0 | 见本节 | 12-16 23:40 | 品质回流到玩家身上：`RoomStateManager` 新增 `COMFORT_TIERS` / `furniture_comfort` / `comfort` / `comfort_text`，摆家具时写入 `quality`，卧室舒适度 0–100 分五档（简陋/朴素/舒适/雅致/考究），睡醒当天精力上限 +0/+5/+10/+15；`VitalityManager.sleep_reset` 改按卧室结算，旅店床不参与；`test_room_comfort` 34 条 |

| 1.20.0 | 见本节 | 12-17 02:20 | 委托按成色收货：`quality_req` 门槛字段 + `InventoryManager.quality_count_at_least` / `remove_at_least`（达标批次内先扣最低档），数量够成色不够返回 `QUEST_QUALITY_SHORT` 且一件不扣；新增村镇两件委托（埃莉诺 3 份精致面包 180 金 / 托马斯 2 瓶卓越果酱 220 金）与六条对话；图鉴记「做过的最好成色」（`CodexManager.raise_fact` 只升不降）；`test_quest_quality` 35 条 |

| 1.21.0 | 见本节 | 12-17 03:10 | KX-10 收口——面包房借炉与跨地图一致性：`KitchenManager.set_facility(fid, borrowed)` / `is_borrowed` / `switch_facility` / `clear_borrowed`，面包房进 `oven` 免扩建、出门即还、借炉状态不入档；设备切换按钮改走 `switch_facility` 修复「点一下烤炉就把借用点没」；`test_cross_map_quality` 24 条（含存档往返品质与数量一致） |

| 1.22.0 | 见本节 | 12-17 04:20 | 秋收节（村镇节庆最小闭环）：新增 `data/festivals.json` 与 autoload `FestivalManager`（当天判定 / 时段 / 份例成色门槛 / 按年份记账 / 回礼）；村镇广场当天生成摊位与 `festival_stall` 交互，整点与换天重算，收摊即撤；新增 `festival` 面板；存档加 `festivals` 块（可选字段，不升档版）；`test_festival` 41 条 |

| 1.23.0 | 见本节 | 12-17 05:30 | 酸菜与豆制品：加工表新增腌酸菜（卷心菜4+盐1→酸菜3+堆肥1）、磨豆浆（豆5→浆4）、点卤压豆腐（浆4+盐1→豆腐3+堆肥1），全挂既有腌渍缸与磨坊；items 新增腌酸菜/豆浆/豆腐并补三张 32px 图标；economy_catalog 补登 18 种作物与 3 件新品；新增两条村镇委托（米尔斯酸菜 260 金 / 托马斯豆腐 240 金）与六条对话；`test_soy_cabbage` 88 条；腌渍 2→3、磨坊 3→5 两处断言同步 |

| 1.24.0 | 见本节 | 12-17 06:40 | 酸菜炖猪肉（汤锅，酸菜2+猪肉2+盐1，45 分，168 金，收卷心菜解锁）与豆腐鱼汤（汤锅，豆腐1+鱼柳2+洋葱1+盐1，40 分，236 金，收大豆解锁），两道都 servings 3、quality_inherit；新绘两张 32px 食物图标；配方总数 64、汤锅菜 10；`test_kitchen_stew` 42 条；三条既有断言同步；另查出 8 道菜没有任何解锁入口（待下一版） |
| 1.25.0 | `3039981` | 12-17 10:30 | 补全 19 道菜的解锁入口：收蛋→培根煎蛋、屠宰出猪肉→红烧肉/肉馅/熬猪油（animal_manager.collect 与 slaughter_service.run_once 接 note_harvest）、果园采果→苹果派等 11 道（orchard_manager.harvest 接 note_harvest）、新增两项研究「灶头家常肉菜」（小炒肉+鸡汤）与「慢火炖焖」（炖羊肉+红烧牛肉）及两条知识；KitchenManager.unlock_hint() 区分 作物/果园果/畜产/研究 四种提示；修 ui_smoke 装修提示条竞态（player.refresh_prompt_now）；bootstrap.sh/ps1 预导入建类缓存（ci.yml 因令牌无 workflow 权限未改）；bootstrap.sh 测试清单补齐 41 套（共 112 条命令）；CURRENT_STATE 过期数字修正；新增 test_meat_unlock 69 条；全量 105 套串行回归 |
| 1.26.0 | 见本节 | 12-17 12:30 | 温室/地窖「看得见、点得开」：演示档预置工坊(35,18)/东厢 Lv1/W1-W3/温室 Rect2i(9,10,6,4)·12℃/地窖完工记录并 reconcile；新增 `greenhouse_overlay.gd` 玻璃罩叠层 + `SoilManager.greenhouse_changed` 信号；采铁场 `enabled:true`（2400 金、日产 0.5/1.0/2.0），演示档落 (54,41)，`check_placement` 补温室占地判定；04 号规格首期：新增 autoload `TownEventsManager` + `data/town_events.json` + `data/town_notices.json`，集市日每 7 天一次（`_day_factor` 平日 ±8% / 集市 ±14%）、7 条日常事件（氛围无奖励 + 行商收菜 +10% / 河鲜贩子 +15%，`quote` 回传 `event`）、周期通知含过期状态、公告栏五段（今日动态/通知/订单/活动预告/委托反馈 + 刷新）；新增 `test_iron_chain` 47 条、`test_town_events` 89 条，`test_industry` 第 7 段改为已开放校验；演示档重生成（game_version 1.26.0）；bootstrap 清单补 2 套共 114 条命令；全量 107 套串行回归 |

| 1.27.0 | 见本节 | 12-17 17:35 | 把上一版交付说明里遗留的三项补齐：① P6 村镇 NPC 专属 32×32 立绘（埃莉诺/迈尔斯/托马斯三张独立 PNG + `art_manifest` 三条 approved，`town_world._make_npc_sprite` 直载独立贴图并修掉图集 region 像素坐标误乘 T 导致越界空白的 bug，移除染色复用）；② 演示存档可移植满声望（`demo_save_builder` 在槽位 JSON 嵌入 `demo_profile` 6000 XP + `cos_artisan`/`cos_festival`，`SaveManager.apply_demo_profile` 读档时在 `RoomStateManager` 之前合入本机档案，只补不扣、幂等，普通档不受影响）；③ 04 号规格二期周期居民委托（新增 `data/town_commissions.json` 模板 `plaza_supplies`：埃莉诺 8 木料→90 金+6 好感，7 天一轮/5 天期限；`NpcManager` 支持 `cycle:` 引用解析、`cycle_quest_def`、当期/过期状态判定、每日 `_expire_cycle_quests`、过期接取/交付拒绝且不扣料、`deliverable_quests` 纳入当期实例；`dialogues.json` +3 条埃莉诺周期对话）。新增 `test_town_commission` 62 条、`test_town_npc_art` 47 条、`test_demo_profile` 39 条；演示档重生成（1.27.0，含 demo_profile）；bootstrap 清单补 3 套共 117 条命令；全量 110 套回归 0 失败 |

| 1.28.0 | 见本节 | 12-17 19:10 | 04 号规格二期扩展：`data/town_commissions.json` 由 1 条模板扩到 3 条，三名常驻村镇 NPC 各有一条 7 天周期 / 5 天期限周常（埃莉诺广场整理物资：木料×8→90 金+好感 6；迈尔斯翻修行情棚：木板×4→110 金+好感 6；托马斯杂货铺补一批鸡蛋：鸡蛋×6→160 金+好感 6，交付物均已注册）；`NpcManager` 新增 `cycle_quests_current()` / `deliver_text()` 供只读展示；`dialogues.json` 为迈尔斯、托马斯补 offer/nudge/done/expired 对话并为埃莉诺补 expired 对话（共 9 条，用 `dialogue_done` 控优先级：未完成开场仍先弹原有静态委托）；公告栏新增「本周居民委托」只读区（发布者/需求/奖励/期限/剩余天数/接取地点/状态），委托面板（J）新增「村镇周期委托」区（接取地点、备齐提示、下一轮刷新）；新增 `test_town_commission_wave2` 208 条；版本升 1.28.0 / code 1280；演示档重生成（1.28.0，仍含 demo_profile）；bootstrap 清单补 1 套共 118 条命令；全量 111 套回归 0 失败 |

| 1.29.0 | 见本节 | 12-17 21:20 | D22/D24 套装可组合图层：`gen_reputation_outfits.py` 保留整装图集不变，新增中性底模 `player_layer_base.png` 与两套×5 部位图层共 11 张 128×128 4×4 帧贴图（`art_manifest` 82→93 条 approved）；`room_state_manager.gd` 新增 `OUTFIT_LAYER_SLOTS` / `LAYER_DRAW_ORDER` / `worn_layers` / `layer_mode` 与 `set_layer_ex(slot,suit)`、`clear_layers()`、`effective_layer()`、`outfit_layer_paths()`、`layer_summary_text()`，整装卡片仍保留并一键退出混搭，单层/跨套切换先把整装五件拆进图层，未解锁层返回 locked；存档追加可选 `layer_mode` / `layers`（旧档整装照读，锁定/未知部件读档剔除）；`player.gd` 新增 5 个叠加 `Sprite2D`，混搭用中性底模 + 图层按 下装→鞋→上装→围裙·内搭→帽子 顺序叠放并同步帧号/朝向；`ui_panels._build_wardrobe` 新增「套装图层（混搭）」区（68×68 合成预览、当前造型摘要、逐部位 不穿/工匠/庆典 按钮、全部脱掉、未解锁提示）；`reputation.json` 两条外观备注更新；新增 `test_outfit_layers` 228 条并进 bootstrap（118→119 条命令）；版本升 1.29.0 / code 1290；演示档重生成（1.29.0，仍含 demo_profile）；全量 112 套 0 失败 |

| 1.30.0 | 见本节 | 12-17 20:20 | P6 B5 水肥与加工设施正式美术：新增 `tools/art_generation/gen_facilities_b5.py`，重画水泵/水箱/洒水器/管道/水阀/播种机/收割机/磨坊/果酱作坊/干燥机共 10 个设施（32×32 或 64×64，尺寸与占地不变，五阶配色、左上受光/右下压暗、透明底），输出 `art/building_<id>.png`；`data/buildings.json` 10 处 `sprite` 从 `art/water_placeholders/*_placeholder.png` 切到新图，全表 35 条不再引用占位路径；`data/art_manifest.json` 对应 10 条 `art.facility.*` 更新路径/来源/note 与 SHA-256（approved 仍 93 条）；旧占位图与 README 保留供 ARTGEN 预览生成器回归；新增 `tests/test_p6_facilities.gd`（145 条）并进 bootstrap（119→120 条命令）；重出改前/改后对照图 `docs/development/screenshots/p6_b5_facilities_before_after_20261217.png`；版本升 1.30.0 / code 1300；演示档重生成（1.30.0）；全量 113 套 0 失败 |


| 1.31.0 | 见本节 | 12-17 13:05 | P6 B6 畜牧 / 加工 / 动力建筑正式美术：新增 `tools/art_generation/gen_buildings_b6.py`（复用 B5 栅格辅助），重画鸡舍/牛棚/羊圈/猪圈/屠宰场/皮骨作坊/织机/腌渍缸/风车/水轮/自动照料台/堆肥箱 12 座（尺寸与占地不变、透明底、五阶配色）；`data/buildings.json` 路径与占地不变；`data/art_manifest.json` 12 条建筑条目同步来源/note/SHA-256，补齐 `art.building.sheep_pen` 与 `art.building.pig_pen`，approved 93→95 条；修复 `gen_facilities_b5.py::tile_roof` 顶边超宽亮线并重出磨坊/果酱作坊/干燥机三张瓦顶及同步清单 SHA-256；新增改前/改后对照图 `docs/development/screenshots/p6_b6_buildings_before_after_20261217.png`；新增 `tests/test_p6_buildings_b6.gd`（181 条）并进 bootstrap（120→121 条命令）；校准 `tests/test_artgen_generators.gd` 8 条旧计数断言（21 栋 / 136 帧 / 256×544，脚本 41 条全过）；版本升 1.31.0 / code 1310；演示档重生成（1.31.0）；全量 114 套 0 失败 |
| 1.32.0 | 见本节 | 12-17 14:45 | 社区厨房 + 社区餐桌周常：新增 `data/community_kitchen.json` 与 autoload `CommunityKitchenManager`（3 道公共食谱：社区大锅炖菜/蜂蜜面包/豌豆浓汤，每锅 2 份、每日 2 锅、背包满整锅回滚；社区餐食注册统一物品表）；社区会堂新增 `hall_community_kitchen` 公共灶台交互并打开 `community_kitchen` 面板；2 条社区餐桌周常（炖菜×4→180 金+埃莉诺好感 6；蜂蜜面包×4→210 金+托马斯好感 5；7 天一轮/5 天期限，过期拒交不扣料，下一轮刷新）；公告栏与委托面板新增「社区餐桌周常」只读区；存档追加可选 `community_kitchen` 块（`SAVE_VERSION` 仍 30）；新增 `tests/test_community_kitchen.gd`（157 条）并进 bootstrap（121→122 条命令）；版本升 1.32.0 / code 1320；演示档重生成（1.32.0，含 `community_kitchen` 块）；全量 115 套 0 失败 |


| 1.35.0 | 见本节 | 12-17 | 村镇新增可购买房屋「Hearth & Ladle 炉边小馆」：28,000 金一次买断（余额不足禁用、二次购买不扣钱），购后切开业外观并进 20×11 室内；北墙陈列台 6 格×12 份只收成品菜、同菜同品质、按批次继承品质/保鲜，过期菜拒绝上架、整格取出含过期需确认丢弃、背包满整次拒绝；三档定价实惠/市价/精品；`TimeManager.day_started` 幂等结算上一营业日客流（声望/天气/集市/节庆/档位/品类多样性）并按品质×保鲜×同菜衰减权重卖货，过期记损耗，收入进 `pending_cash` 与 14 条账本；收银台手动领取进钱袋并立即落档；`town_world.gd` 新增建筑与炉边巷 `in_hearth_lane`（建筑 14→15），新增 for_sale/open 两张 160×128 建筑贴图；`SaveManager` 追加可选 `town_shop` 块（`SAVE_VERSION` 仍 30，旧档缺块按未购安全读入）；四面板 buy/display/pick/register 均 44px+ 触控按钮；新增 `--town-shop-smoke`（真实链路，含落盘存档块校验 `owned_in_save=true`）与 `--town-shop-view` 四张截图；新增 `test_town_shop` 100 条、`test_alderbrook` 建筑数量断言 14→15（158 条），bootstrap 125→126 条命令，版本升 1.35.0/code 1350，演示档重生成（1.35.0） |
| 1.36.0 | 见本节 | 12-17 | 炉边小馆三项升级：大橱窗 8,800 金（6→8 格、单格 12 份、总容量 72→96）、暖灯招牌 4,800 金（客流 ×1.15，空店预估与有库存结算同口径不叠乘）、堂食角 6,600 金（多样性每类 8%→12%、上限 32%→48%）；三项任意顺序买断、未购/未知/余额不足/重复拒绝不扣钱；`slots_count()` 动态扩格并保留旧库存，第 7/8 格参与日切结算；`town_shop` 块追加 `upgrades` 三键 bool 快照白名单清洗（`SAVE_VERSION` 仍 30，旧档/脏档/缺格/多格兼容）；新增 `town_shop_upgrade` 面板与陈列台「小馆升级」入口，`--town-shop-smoke` 加入升级链路与 `signboard_in_save=true` 校验、`--town-shop-view --shop-view=upgrade` 截图；新增 `test_town_shop_upgrades` 95 条、bootstrap 126→127 条命令、版本升 1.36.0/code 1360、演示档重生成（1.36.0）；全量 120 套 / 0 失败（两套小馆测试并行抖动后单独复跑全过，见测试证据） |
| 1.37.0 | 见本节 | 12-17 | 看店学徒：`data/town_shop.json` v3 新增 `staff`（看店学徒 · 小满，雇佣 9,800 金/日薪 160 金/新格默认市价档）；`hire_staff` 校验未购房/已雇/余额不足；`run_staff_routine` 每日先结算再代收（待领 0 不扣薪、不足 160 保留累计、≥160 扣 160 净额入账、同日幂等），随后 `_staff_auto_restock` 按过期最后+快过期优先把背包成品补进同菜同品质未满格或空格，跳过过期并保留已有档位；新增 `town_shop_staff` 面板与陈列台「看店学徒」入口、收银台自动代收说明；`town_shop` 存档块追加 5 个 staff 字段（bool/int 清洗，旧档按未雇，`SAVE_VERSION` 仍 30）；`--town-shop-smoke` 加入雇佣/日切/存档链路，`--town-shop-view --shop-view=staff` 截图；新增 `test_town_shop_staff` 94 条、`test_town_shop_upgrades` 版本断言更新（95 条）、bootstrap 127→128 条命令、版本升 1.37.0/code 1370、演示档重生成（1.37.0）；全量 121 套 / 0 失败（120 套非 UI + ui_smoke 125/0；两套小馆测试并行抖动后独立复跑 100/0、95/0）；Windows 本机复验通过（核心四套 + ui_smoke 125/0 + 两个冒烟 + 真实窗口截图） |
| 1.38.0 | 见本节 | 12-17 | 套餐牌与今日促销：`data/town_shop.json` v4 新增 4 种促销（不挂/傍晚折扣/门口试吃/招牌夜宴）与 3 张套餐牌（农夫午餐/暖胃炖菜套餐/午后茶点）；`TownShopManager` 新增 `promo_mode`/`combo_id`、`set_promo`/`set_combo`（免费切换、未购/未知拒绝、幂等、撤下）、套餐备齐判断与 `effective_unit_price`（促销售价×套餐成员加价、四舍五入最低 1）；客流公式乘促销倍率并在结算前加套餐固定客流，套餐需开卖时每道菜都有库存才激活；账本行/条目记录促销与套餐字段、`combo_bonus_revenue`；新增 `town_shop_promo` 面板与陈列台「套餐促销」入口、橱窗标价→促销预估、收银台账本加成显示；存档 `town_shop` 块追加 `promo_mode`/`combo_id` 及账本新字段清洗（旧档默认 `none`/`""`，`SAVE_VERSION` 仍 30）；`--town-shop-smoke` 加入套餐促销链路与存档校验，`--town-shop-view --shop-view=promo` 截图；新增 `test_town_shop_promo` 97 条、`test_town_shop_upgrades`/`test_town_shop_staff` 版本断言更新（95/94 条）、bootstrap 128→129 条命令、版本升 1.38.0/code 1380、演示档重生成（1.38.0）；全量 122 套 / 0 失败（121 套非 UI + ui_smoke 125/0）；Windows 本机复验通过（五套核心 + ui_smoke 125/0 + 两个冒烟 + 真实窗口促销截图） |
| 1.39.0 | 见本节 | 12-17 | 小馆客流表现 + 货币统一为金：`data/town_shop.json` v5 新增 `crowd` 配置与 3 张 32×32 顾客贴图（`art_manifest` approved 105→108）；新增 `scripts/world/town_shop_crowd.gd`（仅表现，不进结算：08:00–19:59 且已购显示，人数 `clamp(ceil(guests/2),1,4)`，14.4s 周期错峰，沿炉边巷左右巷口→转角→门口往返、进出店淡入淡出，`ShopVisitor_0..3` 挂村镇 `Entities` 参与 y-sort），`town_world.gd` 接入 `_build_crowd()/shop_crowd()`，`main.gd` 新增 `--shop-view=crowd`；`EconomyManager` 统一唯一货币 `GOLD/金`、`format_money()` 显示「N 金」、旧档 1 榆叶=1 金/1 榆冠=100 金、金额数值 1:1 不缩放；`SaveManager.SAVE_VERSION` 30→31 + `_migrate_30_to_31` 清理旧货币元数据；日报/声望/档案/统计/设施/水产与数据表文案去旧币名；新增 `test_town_shop_crowd` 54 条，同步 `test_economy_currency` 41、`test_daily_report_panel` 40、`test_scene_decor_b7` 41、`test_p6_buildings_b6` 181、`test_alderbrook`/`test_town_shop_promo`/`test_town_shop_staff`/`test_town_shop_upgrades` 版本断言；bootstrap 129→130 条命令；版本升 1.39.0/code 1390；演示档重生成（1.39.0）；全量 125 套 / 0 失败、冒烟与 APK 结果见交付包 `测试证据.txt`；Windows 本机复验通过（2026-12-18 Windows 11：`test_town_shop_crowd` 54/0、`test_economy_currency` 41/0、`test_daily_report_panel` 40/0、`test_scene_decor_b7` 41/0、`test_p6_buildings_b6` 181/0、`test_town_shop` 100/0、`test_town_shop_upgrades` 95/0、`test_town_shop_staff` 94/0、`test_town_shop_promo` 97/0、`test_alderbrook` 158/0、`ui_smoke` 125/0、两个冒烟 RESULT OK、真实窗口截图 `v1.39.0_town_shop_crowd_windows.png`，日志归档 `docs/development/windows_evidence_v1.39.0/`） |
| 1.34.0 | 见本节 | 12-17 23:30 | 512×512 南境荒野与 64×64 区块流式加载：`data/maps.json` 新增第 3 张图 `south_wilds`（512×512、64×64 Chunk、8×8=64 块），农场南口 `farm_south_trail [4,57]` ↔ 荒野北口 `wilds_north_trail [256,12]`；`chunk_generator.gd` 纯数据确定性生成（`GEN_SEED=20261217`，主路/河流/5 湖塘/生态区/树石，缓存后全图 64 块遍历 2195ms）；`stream_world.gd` `LOAD_RADIUS=1` 最多 3×3=9 块、切离整图卸载、采集写状态重载不复活；新增 autoload `StreamWorldState` 与存档可选 `stream_world` 块（`SAVE_VERSION` 仍 30）；`main.gd` 接入流式切换/落点/`--stream-smoke`/`--stream-view`，`map_view.gd` 8×8 Chunk 概览 + 加载窗口黄框；新增 `test_chunk_streaming`（110 条，另 `test_alderbrook` 158 条），bootstrap 124→125 条命令，全量 118 套 0 失败，ui_smoke 125/0；版本升 1.34.0/code 1340；演示档重生成（1.34.0） |
| 1.33.0 | 见本节 | 12-17 16:40 | 两条收尾线一起完成：① P6 B7 场景细节美术：`gen_scene_decor_b7.py` 生成 10 张透明底贴图（围栏横/竖、路灯、畜牧标牌、草垛、稻草人、收获篮、南瓜堆、果园木箱、夜灯光晕），`data/scene_decor.json` + `scene_decor.gd` 挂到农场/村镇参与 y-sort，农场围栏 `[54,27,22,14]` 留入口、9+12 盏路灯，买果园出木箱，按季节切换装饰，18:00–5:00 夜色光晕与建筑窗光；`art_manifest` 95→105 条 approved；② Android 触屏收尾：松手未拖动且 ≤450ms 才算点按、`aim_at_screen_pos` 先瞄准再使用工具、原生触屏忽略模拟鼠标但放行放置/装修、统一触屏键样式与点击阻挡、面板打开清输入、主面板按实际尺寸居中与裁切、日报居中随视口重排、回前台重应用全屏；新增 `test_scene_decor_b7`（39）与 `test_android_touch`（51），同步 B6 清单 105 断言与 `--night` 走 `TimeManager.apply_preview`；bootstrap 122→124 条命令；全量 117 套 0 失败；ui_smoke 125/0；版本升 1.33.0/code 1330；APK 90964589 B；演示档重生成（1.33.0） |

| 1.48.0 | `369ba7a` | 12-18 | 园务管理：`data/vineyard.json` 加 `care`（五项）+ `care_rule`（封顶 9、熏烟 ≤2℃、埋土 0.9 / 没埋 1.3、霜冻 +6 与产量 0.9、连雨 >3 天 -4）；`VineyardManager` 加 care 状态与 `care_available/apply_care/apply_care_all`、`_on_day` 天气与季节耦合、`_winter_rollover` 越冬重置（grow_mult）、`score_breakdown` 新增 soil/care/frost/rot 四项、序列化升 v2（care/stats）；面板加园务区块与单株缩写按钮；`main.gd` 加 `--vineyard-care` / `--vineyard-end`；新增 `test_vineyard_care` 51 条；全量 134 套 0 失败 + ui_smoke 141/0；版本 1.48.0/code 1480；APK 96,173,726 bytes / md5 `ca994a9aff195b1123582751091c12b8`；截图 1 张归档；压榨发酵未开始 |
| 1.47.0 | `0535026` | 12-18 | 葡萄园地基（规划案 v1.47.0 七版排期第一版）：新增 `data/vineyard.json`（立架 木料×2+60 金/成色+6、三品种 白羽 24 天/赤岩 30 天/霜挂 34 天限夏秋、早收−6·正常·晚收+4 且产量×0.9、五档阈值）、`VineyardManager`（autoload：地块用途校验、立架、栽种、生长、`score_breakdown` 合成成色含架面/天气/时机/蜂箱授粉、采收写 KX-10 批次品质并溢出仓库、存档块）、`land_service.gd` 新增 `vineyard` 用途与 `parcel_east_d`（[32,26,12,8]/1800 金/南坡葡萄园）、`vineyard_fx.gd` 运行时贴图表现挂 entities、葡萄园面板（全部采收/立架/三品种栽种/逐株早收·正常·晚收·拔掉）、`ui_panels.refresh()` 与 `ui_manager.refresh_panel()`、`SAVE_VERSION` 33→34；新增 `test_vineyard` 54 条；同步 `test_alderbrook` 存档版本、`test_farmland_parcels`/`test_land_livestock` 地块 6→7、`test_beekeeping_core`/`test_logistics_core`/`test_logistics_supply`/`test_town_shop_promo` 存档版本断言改为对比常量、`test_art_assets` 图集行数改数据驱动并补 3 张葡萄图标；版本升 1.47.0/code 1470；全量 133 套 0 失败、`ui_smoke` 141/0；APK 95,993,256 bytes / code 1470 / md5 `57ad270a4e40186d4bfb4cc3ddf5409a`；Linux 两张葡萄园截图归档；酒窖/酿酒/酒馆未开始 |
| 1.45.0 | `0f81757` | 12-18 | v1.41–v1.45 一轮收口（蜂业全线 + 全局物流）：**v1.41 蜂产品加工与销路**（`beeswax_salve` 蜂蜡膏 48 金、`furniture_candle` 蜂蜡烛 120 金与 `candle_bee` 图内贴图、工坊 `workshop_make_candle`/`workshop_make_salve`、厨房 `recipe_honey_toast`/`recipe_royal_jelly_drink`、目录 135→140、委托 3→5、节庆新增「早春蜂蜜集」）；**v1.42 蜂业表现与授粉**（蜂箱 64×64 正式贴图 approved、作物与果园接 `pollination_quality_bonus`（1/2/3 箱 4/8/12% 取最高）、图鉴 6→8、`bee_hive_fx.gd` 绕飞动效）；**v1.43 物流地基**（`LogisticsManager` + `data/logistics.json`：12 节点/3 路线/3 载具/天气系数/冷链、queued→in_transit→arrived/waiting/returned/cancelled 生命周期、守恒不变量、`SAVE_VERSION` 32→33、`logistics_panel.gd` 四页签 + 仓库面板入口）；**v1.44 车辆·补货·联动**（容器 17→19 新增 `town_shop_back` 24 格与 `community_pantry` 16 格、仓库 900 金 +20 格封顶 200 / 冰箱 600 金 +4 格封顶 40、最多 4 条定时补货线到点自动发车且有货才发、冷链箱 0.25 折损、`daily_report`、小馆 `food_entries_in`/`place_from` 与学徒先补后仓、社区厨房先扣配膳柜）；**v1.45 表现与收口**（`logistics_fx.gd` 土路小推车 + 等待库位角标、`--beekeeping-smoke`/`--logistics-smoke`/`--logistics-view`）；新增测试 `test_bee_products` 55、`test_bee_pollination` 36、`test_logistics_core` 97、`test_logistics_supply` 66；全量非 UI 139 套 0 失败，`ui_smoke` 通过；同步旧断言（家具 19、配方 66、approved 109、存档 33、节庆预告）；APK 94,811,695 bytes / code 1450 / md5 `4dc7ce9867168dc1fd1c0f39529c3d51`；Linux 两张物流面板截图归档；补货线建线 UI、村镇路段动画、Android 触屏适配未做；Windows 实机与 Android 真机仍未验收 |
| 1.40.0 | 见本节 | 12-18 | v1.40.0 蜂业地基：新增 `data/beekeeping.json`（3 座上限、6 格花源、三级蜂箱、健康/天气/季节/品质/授粉口径）、`BeekeepingManager`（建造登记、升级原子扣料、每日 07:00 产蜜、收获、花源报告、存档/迁移清洗、`pollination_quality_bonus` 未接入）、蜂箱面板与交互、`beehive` 建筑（2×2、上限 3、木板4/木料4/石料2）与 `beeswax`/`royal_jelly` 物品、冰箱白名单 `ingredient`、64×64 占位贴图；`SAVE_VERSION` 31→32（`_migrate_31_to_32` 只补空块）；新增 `test_beekeeping_core` 134 条；同步 `test_alderbrook`/`test_town_shop_promo`/`test_p6_*`/`ui_smoke`；bootstrap 130→131 条；版本升 1.40.0/code 1400；APK 94,761,775 bytes/aapt code 1400；Linux 蜂箱面板截图归档；Windows 本机复验因环境离线未完成；全量回归首轮 127/130，3 套失败修复后独立复跑通过（非 UI 130/130 + ui_smoke 141/0 = 131 套 / 0 失败）；`--town-shop-smoke`、`--map-smoke` RESULT OK；演示档重生成 1.40.0/save 32；Windows 复验受阻 |

## 七、维护约定

- **每次发版**在这里追加一行版本历史，并把"最后核对"的时间 / commit 改掉。
- **每次合并**后立刻更新 HEAD（这页过期比没有更危险）。
- 只写能在仓库里用命令验证的事实，不写"计划中""应该""大概"。
- 这份 md 与 Notion 页保持同一份内容，两处同步更新。
