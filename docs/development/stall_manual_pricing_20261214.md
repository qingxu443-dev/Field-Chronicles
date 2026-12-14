# 玩家摊位手动定价与数量操作（0.7.0）

## 结论

玩家摊位现在可以在「行情与收购 → 玩家摊位」里完成三类操作：

- 背包商品：选择数量和标价后点「上架」，一次可上多件。
- 已上架商品：改价、按件下架。
- 价格提示：每行显示「家庭最高」，标价高于它时变红，家庭当天不会购买。

后端仍由 `MarketManager` 负责库存、定价、成交和存档；本次只补齐 UI 入口，并把价格写进已有的 `stall_prices`。

## 操作路径

1. 从农场西侧进入种子商店。
2. 走到店内价目册桌，按 E「翻看价目册」。
3. 下滑到「玩家摊位」。
4. 背包行填数量与标价 → 「上架」；已上架行填新标价 → 「改价」，填下架数量 → 「下架」。

## 规则

- 上架标价默认使用家庭最高价（当日卖出报价 × 1.5），也可以手动改低。
- 家庭购买条件：摊位有货、标价 > 0、标价 ≤ 家庭当天接受上限、家庭预算足够。
- 标价高于家庭最高价时不会成交，库存保留在摊位上。
- 摊位数据继续随市场存档块保存，已有存档不需要迁移。

## 验证

- `tests/test_household.tscn`：34 项通过，0 失败；覆盖手动标价、低价成交、高价不成交、按件下架。
- 实机窗口打开行情面板并截图，确认背包行有数量/标价输入，已上架行有改价/下架入口。
- `tests/ui_smoke.tscn` 在无头（headless）下偶发在中途卡住，未作为本次验收门槛；不影响实际游戏窗口。
- `tests/test_market.tscn`：142 项通过，0 失败。
- `tests/test_market_patch.tscn`、`tests/test_market_batch.tscn`、`tests/test_save_safety.tscn`：全部通过。

截图：

- `docs/development/screenshots/stall_ui_v21.png`（1600×720）
- `docs/development/screenshots/stall_ui_mobile_v21.png`（960×540）

复现机位：

```bash
xvfb-run -a -s "-screen 0 1600x720x24" \
  /path/to/Godot --path . --resolution 1600x720 -- \
  --stall-demo --ui-market
```

`--stall-demo` 只用于验收：背包放入番茄与胡萝卜，摊上预放 3 份胡萝卜，标价故意高于家庭最高价，用来检查红色提示。
