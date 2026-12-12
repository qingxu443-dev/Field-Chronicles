# D19｜NPC 身份与家庭关系修正报告

版本：v0.6.7  
日期：2026-12-12  
对应规格：Notion《商店售货员与家庭关系修正｜完整开发规格》

## 1. 本次修正

1. 商店新增固定店员**许禾**（稳定 ID `npc_shop_clerk`），常驻种子商店看店，不再由母亲兼任售货员。
2. 父母改为**家庭身份**（`family_parent`）：初始关系 70/100，阶段 `close_family`，界面显示「亲近的家人」；即使旧档分值很低，也只显示「关系紧张」，不会退回「陌生」。
3. 母亲日程移出商店，改为在家收拾、做饭、做针线，下午去仓库帮忙清点；对话改为家庭口吻与厨房委托。
4. 旧档兼容：已有父母关系分值与对话记录原样保留，只补齐家庭类型、角色与身份标记；完全没有父母状态的旧档按 70 分补建，不会被重置成陌生人。
5. 商店柜台交易入口保持不变；和许禾对话选择「我想看看货。」也能直接打开现有商店面板，复用同一套库存与经济系统。

## 2. 关系规则

| 角色 | 类型 | 初始分 | 阶段 | 说明 |
| --- | --- | --- | --- | --- |
| 父亲 / 母亲 | `family_parent` | 70 | `close_family` | 家人语气，五段：关系紧张 / 有些疏远 / 相处平常 / 亲近的家人 / 非常亲近的家人 |
| 许禾 | `acquaintance` | 10 | `new_acquaintance` | 初识，五段：刚认识 / 眼熟 / 熟络 / 亲近 / 信赖 |

关系分段：0–19 / 20–39 / 40–59 / 60–79 / 80–100。关系事件必须带唯一 `event_id`，同一事件只结算一次；分值上下限 0–100。

## 3. 代码与数据改动

- `data/npcs.json`：父母家庭身份与初值；母亲日程移出商店；新增许禾定义、站位与看店日程。
- `data/dialogues.json`：母亲台词家庭化；新增许禾初见与进货闲聊；进货闲聊需先完成初见。
- `data/interiors.json`：商店 NPC 立绘与交互目标改为许禾（`shop_clerk`）。
- `scripts/systems/npc_manager.gd`：家庭/非家庭两套阶段与文案、初值建档、旧档补齐、事件幂等、`open_shop` 效果、状态版本 2。
- `scripts/systems/interaction_router.gd`：新增统一 `open_panel()` 入口，对话效果与真实 UI 走同一路径。
- `tools/pack_assets.gd`：新增许禾独立 16×16 立绘（深栗色长发低马尾、鼠尾草绿上衣、米白围裙），重打 `art/interior.png` / `art/interior.json`。
- `scripts/main.gd`：新增 `--talk-mom` / `--talk-clerk` 验收机位。
- 测试：重写旧 NPC 初值断言；新增 `tests/test_npc_identity.gd`（86 项）；修正存档测试对 3 号槽残留的清理。

## 4. 验收截图

- `docs/screenshots/d19/01_商店_许禾看店.png`：12:00 商店只有许禾看店，母亲不在店里。
- `docs/screenshots/d19/02_许禾_初识对话.png`：许禾初见对话，关系显示「刚认识（10）」，带「我想看看货。」选项。
- `docs/screenshots/d19/03_母亲_家人对话.png`：母亲在农舍吃午饭，关系显示「亲近的家人（70）」，委托要生菜。

## 5. 测试结果

全量 21 套测试 **2402 项全部通过，0 失败**：

| 套件 | 通过 | 套件 | 通过 |
| --- | ---: | --- | ---: |
| runner | 156 | migration | 35 |
| environment | 75 | containers | 89 |
| batches | 65 | interaction | 78 |
| room_state | 85 | save_safety | 80 |
| npc | 90 | npc_identity（新增） | 86 |
| journal | 86 | pet | 86 |
| market | 92 | settings | 55 |
| audio | 920 | save_transfer | 34 |
| d6_integration | 15 | art_assets | 49 |
| ui_smoke | 62 | construction | 83 |
| tools | 81 |  |  |

新增 `test_npc_identity` 覆盖：父母 70/家人身份、许禾 10/初识、日程拆分、新档幂等、旧档保留、旧档补建、状态隔离、事件幂等与上下限、家庭低分不显示陌生、许禾对话开商店、柜台入口保留、存档往返。

## 6. 已知限制

- 当前商店没有营业时间规则，许禾日程暂为全天看店，柜台也仍可全天交易；「打烊」需要先给商店加营业时间系统，不在本次范围。
- 许禾目前只有初见与进货闲聊两段对话，后续可按店员身份继续扩写。
- 立绘为程序绘制的 16×16 像素小人，和素材包角色风格一致，但不是素材包内的现成角色。

## 7. 运行与验证

```bash
# 全量测试（逐项）
godot --headless --path . res://tests/test_npc_identity.tscn

# 商店许禾
godot --path . -- --demo --noon --in-shop --shot
# 许禾对话
godot --path . -- --demo --noon --talk-clerk --shot
# 母亲家庭对话
godot --path . -- --demo --noon --talk-mom --shot
```
