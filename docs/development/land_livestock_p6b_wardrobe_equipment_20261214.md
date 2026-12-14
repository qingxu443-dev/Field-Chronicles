# P6b：皮制衣物、装备槽与农舍衣柜联动（v0.8.3）

日期：2026-12-14
上一版：v0.8.2（P6a 皮革下游：骨粉强化饲料 / 皮革背包 / 奶牛二次确认 / 多座屠宰场）

## 本轮做了什么

皮革之前只能做包，本版把「皮革 → 皮具 → 穿在身上」这条链补完：三件皮制衣物、三个装备槽（衣服 / 手套 / 鞋子）、农舍衣柜换成换装面板，并且真的给玩家数值加成。

## 新物品与配方（皮骨作坊）

| 物品 | 槽位 | 效果 | 售价 | 配方 | 工时 |
|---|---|---|---|---|---|
| 皮围裙 leather_apron | 衣服 | 每 4 次成功操作免一次工具磨损 | 180 | 皮革 ×3 | 60 分钟 |
| 皮手套 leather_gloves | 手套 | 动作冷却 −25%（0.22s → 0.165s） | 140 | 皮革 ×2 | 45 分钟 |
| 皮靴 leather_boots | 鞋子 | 移动速度 +12%（132 → 147.8 像素/秒） | 200 | 皮革 ×3 | 50 分钟 |

皮骨作坊配方从 4 条变成 7 条（鞣皮 / 磨骨粉 / 强化饲料 / 皮包 / 围裙 / 手套 / 皮靴）。

## 系统设计

**EquipmentManager（新 autoload `scripts/systems/equipment_manager.gd`）**
- 只记「哪个槽穿了什么」，物品实体始终在背包：穿上 = 从背包拿走 1 件，脱下 = 放回背包。
- 换同槽衣服时先校验旧衣服能不能放回背包，放不下就整单失败（提示「背包满了，先腾一格」），不会吞物品。
- 效果全部 data 驱动，读物品 def 的 `effects` 字典并求和：`speed` / `cooldown` / `wear_free_every`。新增衣服只改 JSON，不动代码。
- 槽位由物品 def 的 `type: clothing` + `slot` 决定，非衣物、假物品 id、槽位对不上的存档项一律丢弃。

**效果落点（项目没有体力/耐力，只有这三类）**
- `player.gd`：`velocity = move.normalized() * SPEED * EquipmentManager.speed_multiplier()`；`use_cooldown = 0.22 * cooldown_multiplier()`。
- `tool_state_service.gd`：`apply_success()` 扣耐久前问一次 `EquipmentManager.skip_one_wear()`，返回 true 时本次 `cost = 0`（围裙按跨动作计数，每 4 次免一次）。

**衣柜从「换染色」变成「换衣 + 换染色」**
- `interaction_router.gd` 的 `wardrobe` 分支由 `RoomStateManager.cycle_outfit()` 改为 `_open_panel("wardrobe")`，与 journal / pet 同一条开面板路径。
- 面板三段：身上穿的（逐槽显示 + 脱下）、背包里的衣服（图标 / 数量 / 槽位 / 效果 / 穿上）、外观（原有三套染色，仍只改颜色不影响数值），底部一行写清「怎么得到」。
- 手机 960×540 下三段仍然完整可见。

**存档**
- `SAVE_VERSION` 21 → 22，新增 `equipment` 块（`equipped` 三槽 + `wear_seq` 磨损计数）。
- `validate_save_data` 把 `equipment` 列为可选块：老档没有这块按「什么都没穿」；块损坏不阻塞主档。
- `_migrate_21_to_22` 补空装备块，`test_migration` / `test_animals` / `test_breeding` 的版本断言改为跟随 `SAVE_VERSION`。

**美术**
- `art/item_icons.png` 由 256×256（8×8）扩到 256×288（8×9），新增第 9 行三格：围裙 (0,8)、手套 (1,8)、皮靴 (2,8)。
- 32×32 逐像素绘制，沿用深棕描边 `(74,54,35)` 与皮革色系 `(206,156,100)/(170,120,72)/(230,186,130)`，配奶白缝线与金属扣。
- `art/item_icons.json` 补三条映射；`data/art_manifest.json` 补三条 approved（共 62 条）。
- 图集尺寸改了，同步 `test_art_assets`（8×9 断言）与 `test_artgen_generators`（9 行 / 256×288 / 72 帧 / 72 唯一）。

## 调试参数

| 参数 | 作用 |
|---|---|
| `--wardrobe-demo` | 背包放围裙 / 手套 / 皮靴各 1 |
| `--wear-boots` | 配合 `--wardrobe-demo`，开局就穿皮靴 |
| `--ui-wardrobe` | 直接打开衣柜面板 |

截图命令需要 `--empty`（不铺演示农田）才够快：`--empty --wardrobe-demo --wear-boots --ui-wardrobe --shot`。
`--ui-wardrobe` / `--wardrobe-demo` 已加入 `_ready` 里的截图早退清单，否则 `--shot` 不会触发。

## 验证

| 测试 | 结果 |
|---|---|
| test_equipment（新） | 55 / 0 |
| ui_smoke（+wardrobe 面板） | 115 / 0 |
| test_slaughter（配方 4 → 7） | 93 / 0 |
| test_art_assets（8×9） | 76 / 0 |
| test_artgen_generators（9 行 / 72 帧） | 41 / 0 |
| test_migration | 47 / 0 |
| test_animals / test_breeding（版本断言跟随 SAVE_VERSION） | 47 / 0、45 / 0 |
| 其余（runner / production / market / construction / containers / kitchen / p3c / room_state / save_safety / tools / pickling / durability / journal …） | 全绿 |

APK：`build/android/FieldChronicles-0.8.3-p6b.apk`（arm64-v8a + armeabi-v7a，debug 签名，82.7 MB）。

## 已知边界

- 衣物没有世界外观：皮靴 / 围裙 / 手套只改数值，角色染色仍归「外观」三套，避免两套染色互相打架。
- 皮革总量偏紧：一件衣服要 2–3 张皮革，而 1 张皮革要 2 张生皮 + 120 分钟。当前按「先买一双靴子提赶路效率」的节奏设计，后续若做织物 / 羊毛线可以再开布衣线。
- 没有耐久度：衣服不会穿坏，也没有修理成本。