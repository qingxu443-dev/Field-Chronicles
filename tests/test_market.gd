extends Node
## D10 商业、订单与市场交互测试
## 覆盖规格 07 §10：资金/库存不足不产生部分交易、出售同步、报价失效、订单只扣一次只发一次、
## 过期不扣物品、每日补货与读档一致、加工品走统一报价、价格平滑有上下限、面板路由、存档 v7。
## 运行：godot --headless --path <project> res://tests/test_market.tscn

var passed := 0
var failed := 0
var lines: Array = []
var spy_modes: Array = []

const SLOT := 3


func _ready() -> void:
	print("======== 沃野纪事 商业与订单测试（D10）========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	_fresh()
	_test_config()
	_test_buy()
	_test_buy_rollback()
	_test_sell()
	_test_sell_insufficient()
	_test_quote_expiry()
	_test_orders()
	_test_order_expiry()
	_test_daily_restock()
	_test_idempotent()
	_test_save_and_migration()
	_test_order_snapshot_lock()
	_test_market_tx_restart()
	_test_cancel_order()
	_test_order_limits()
	_test_expiry_journal_once()
	_test_partial_delivery()
	_test_router_and_journal()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 商业与订单通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _fresh() -> void:
	TimeManager.day_index = 0
	TimeManager.day = 1
	TimeManager.season = 0
	TimeManager.year = 1
	_at(9 * 60)
	EconomyManager.reset()
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	MarketManager.reset()
	JournalManager.reset_new_game()
	InteractionRouter.panel_spy = func(mode: String) -> void: spy_modes.append(mode)
	spy_modes.clear()


func _at(minute_of_day: int) -> void:
	TimeManager.total_minutes = minute_of_day
	TimeManager.world_minutes_total = TimeManager.day_index * 1440 + minute_of_day


func _money() -> int:
	return int(EconomyManager.money)


func _bag(item: String) -> int:
	return InventoryManager.count_in("bag", item)


# ---------------------------------------------------------------- M1
func _test_config() -> void:
	print("[M1] 配置与统一报价")
	_check("商店有库存登记", MarketManager.shop_items().size() >= 8, str(MarketManager.shop_items().size()))
	_check("订单模板已加载", MarketManager.template_ids().size() >= 4, str(MarketManager.template_ids().size()))
	_check("所有订单都指向已登记物品", _all_templates_known())
	var q := EconomyManager.quote("crop_wheat", 2, "sell")
	var keys := ["base", "season", "supply", "unit", "total", "version", "quote_id", "valid_until_minutes"]
	var ok := true
	for k in keys:
		if not q.has(k):
			ok = false
	_check("报价含完整明细（基准/季节/供需/单价/总额/版本/有效期）", ok)
	_check("报价版本 = 1", int(q.get("version", 0)) == 1)
	_check("总额 = 单价 × 数量", int(q.get("total", 0)) == int(q.get("unit", 1)) * 2)
	_check("有效期 = 当前桶结束", int(q.get("valid_until_minutes", 0)) > int(TimeManager.world_minutes_total))
	var p1 := EconomyManager.seed_price("wheat")
	_check("种子价为正", p1 > 0, str(p1))
	var sp := EconomyManager.sell_price("crop_wheat")
	_check("收购价为正", sp > 0, str(sp))
	var empty := EconomyManager.quote("not_an_item", 1, "buy")
	_check("未登记物品没有报价", empty.is_empty())


func _all_templates_known() -> bool:
	for oid in MarketManager.template_ids():
		var v := MarketManager.order_view(String(oid))
		if v.is_empty() or String(v.get("item", "")) == "":
			return false
		if not InventoryManager.get_def(String(v.get("item", ""))).size() > 0:
			return false
	return true


# ---------------------------------------------------------------- M2
func _test_buy() -> void:
	print("[M2] 商店购买事务")
	_fresh()
	EconomyManager.money = 5
	var r := MarketManager.buy("seed_pumpkin", 1)
	_check("资金不足不能买", not bool(r.get("ok", true)))
	_check("资金不足不扣钱", _money() == 5, str(_money()))
	_check("资金不足不发货", _bag("seed_pumpkin") == 0)
	_check("资金不足不动库存", MarketManager.stock_of("seed_pumpkin") == 30, str(MarketManager.stock_of("seed_pumpkin")))
	EconomyManager.money = 1000
	var stock0 := MarketManager.stock_of("seed_corn")
	var money0 := _money()
	var q := EconomyManager.quote("seed_corn", 2, "buy")
	var r2 := MarketManager.buy("seed_corn", 2)
	_check("购买成功", bool(r2.get("ok", false)), String(r2.get("message", "")))
	_check("扣款 = 报价总额", _money() == money0 - int(q.get("total", 0)), "%d→%d" % [money0, _money()])
	_check("库存同步减少", MarketManager.stock_of("seed_corn") == stock0 - 2, "%d→%d" % [stock0, MarketManager.stock_of("seed_corn")])
	_check("商品进入背包", _bag("seed_corn") == 2)
	_check("交易日志有记录", MarketManager.trade_count() >= 1)
	var tr: Dictionary = MarketManager.trade_log(1)[0]
	_check("交易日志带报价快照", not String(tr.get("quote", {}).get("quote_id", "")).is_empty())
	# 售罄
	MarketManager.stock["seed_corn"]["qty"] = 0
	var r3 := MarketManager.buy("seed_corn", 1)
	_check("售罄后买不到", not bool(r3.get("ok", true)))
	_check("售罄状态可查", MarketManager.is_sold_out("seed_corn"))
	_check("售罄文案明确", MarketManager.stock_text("seed_corn") == "售罄")
	# 库存不足（还有 1 件却要买 5）
	MarketManager.stock["seed_corn"]["qty"] = 1
	var m2 := _money()
	var r4 := MarketManager.buy("seed_corn", 5)
	_check("库存不足整笔失败", not bool(r4.get("ok", true)))
	_check("库存不足不扣钱", _money() == m2)
	_check("库存不足不扣库存", MarketManager.stock_of("seed_corn") == 1)


# ---------------------------------------------------------------- M3
func _test_buy_rollback() -> void:
	print("[M3] 背包放不下时整笔回滚")
	_fresh()
	EconomyManager.money = 5000
	var fill: Array = []
	for cid in CropManager.order:
		fill.append(CropManager.get_seed_item(String(cid)))
		fill.append(CropManager.get_produce_item(String(cid)))
	for fid in RoomStateManager.FURNITURE.keys():
		if fill.size() >= InventoryManager.BAG_SLOTS:
			break
		fill.append(String(fid))
	var placed := 0
	for iid in fill:
		if placed >= InventoryManager.BAG_SLOTS:
			break
		if InventoryManager.add_item(String(iid), 1) > 0:
			placed += 1
	_check("背包已塞满", InventoryManager.bag.size() >= InventoryManager.BAG_SLOTS - 1, "slots=%d" % InventoryManager.bag.size())
	var money0 := _money()
	var stock0 := MarketManager.stock_of("pet_food_kibble")
	var r := MarketManager.buy("pet_food_kibble", 1)
	_check("背包满时购买失败", not bool(r.get("ok", true)), String(r.get("message", "")))
	_check("失败后资金全额退回", _money() == money0, "%d→%d" % [money0, _money()])
	_check("失败后库存不变", MarketManager.stock_of("pet_food_kibble") == stock0)


# ---------------------------------------------------------------- M4
func _test_sell() -> void:
	print("[M4] 出售与报价一致")
	_fresh()
	InventoryManager.add_item("crop_corn", 5)
	var q := EconomyManager.quote("crop_corn", 3, "sell")
	var money0 := _money()
	var r := MarketManager.sell("crop_corn", 3)
	_check("出售成功", bool(r.get("ok", false)), String(r.get("message", "")))
	_check("收入 = 报价总额", int(r.get("gained", 0)) == int(q.get("total", 0)), "%d vs %d" % [int(r.get("gained", 0)), int(q.get("total", 0))])
	_check("资金同步增加", _money() == money0 + int(q.get("total", 0)))
	_check("背包同步减少", _bag("crop_corn") == 2)
	var r2 := MarketManager.sell("seed_wheat", 1)
	_check("种子不回收", not bool(r2.get("ok", true)))
	var r3 := MarketManager.sell("crop_corn", 99)
	_check("超出持有量整笔失败", not bool(r3.get("ok", true)) and _bag("crop_corn") == 2)


# ---------------------------------------------------------------- M5
func _test_sell_insufficient() -> void:
	print("[M3] 出售不足整笔失败")
	_fresh()
	InventoryManager.add_item("crop_wheat", 2)
	var money_before := _money()
	var r := MarketManager.sell("crop_wheat", 3)
	_check("出售数量超过背包失败", not bool(r.get("ok", true)), str(r))
	_check("失败不扣物品", _bag("crop_wheat") == 2, str(_bag("crop_wheat")))
	_check("失败不入账", _money() == money_before, str(_money() - money_before))
	_fresh()


func _test_quote_expiry() -> void:
	print("[M5] 报价有效期")
	_fresh()
	var q := EconomyManager.quote("crop_potato", 1, "sell")
	_check("当前报价有效", EconomyManager.is_quote_valid(q))
	TimeManager.advance_minutes(EconomyManager.QUOTE_TTL_MINUTES + 1)
	_check("跨过有效期后报价失效", not EconomyManager.is_quote_valid(q))


# ---------------------------------------------------------------- M6
func _test_orders() -> void:
	print("[M6] 收购订单：接受 / 交付 / 只结算一次")
	_fresh()
	var oid := "order_corn_bakery"
	var view := MarketManager.orders_view()
	_check("订单一初始可接", MarketManager.status_of(oid) == "AVAILABLE", MarketManager.status_of(oid))
	_check("可接列表非空", not (view["available"] as Array).is_empty())
	var acc := MarketManager.accept_order(oid)
	_check("接单成功", bool(acc.get("ok", false)), String(acc.get("message", "")))
	_check("接单后进入进行中", MarketManager.status_of(oid) == "ACCEPTED", MarketManager.status_of(oid))
	_check("接单不改资金", _money() == 600)
	var rec: Dictionary = MarketManager.orders.get(oid, {})
	_check("订单带期限", int(rec.get("deadline_day", -1)) == 3, str(rec.get("deadline_day", -1)))
	var d0 := MarketManager.deliver_order(oid)
	_check("货不够不能交付", not bool(d0.get("ok", true)))
	_check("交付失败不扣物品", _bag("crop_corn") == 0)
	_check("交付失败不发钱", _money() == 600)
	InventoryManager.add_item("crop_corn", 6)
	var money0 := _money()
	var d1 := MarketManager.deliver_order(oid)
	_check("交付成功", bool(d1.get("ok", false)), String(d1.get("message", "")))
	_check("交付奖励到账", _money() == money0 + 210, "%d→%d" % [money0, _money()])
	_check("交付只扣一次", _bag("crop_corn") == 0)
	_check("订单转为已完成", MarketManager.status_of(oid) == "COMPLETED", MarketManager.status_of(oid))
	InventoryManager.add_item("crop_corn", 6)
	var d2 := MarketManager.deliver_order(oid)
	_check("重复交付被拒绝", not bool(d2.get("ok", true)))
	_check("重复交付不发钱", _money() == money0 + 210)
	_check("重复交付不扣货", _bag("crop_corn") == 6)
	_check("完成后有冷却，暂不可接", MarketManager.status_of(oid) == "COMPLETED")
	var v2 := MarketManager.order_view(oid)
	_check("订单视图带真实进度", int(v2.get("have", -1)) == 6 and int(v2.get("need", 0)) == 6)
	var log_hit := false
	for e in MarketManager.trade_log(10):
		if String((e as Dictionary).get("kind", "")) == "order":
			log_hit = true
	_check("订单交付进交易日志", log_hit)


# ---------------------------------------------------------------- M7
func _test_order_expiry() -> void:
	print("[M7] 过期订单不扣物品")
	_fresh()
	var oid := "order_potato_tavern"
	MarketManager.accept_order(oid)
	InventoryManager.add_item("crop_potato", 8)
	var money0 := _money()
	TimeManager.advance_minutes(TimeManager.MINUTES_PER_DAY * 3)
	_check("过期后状态为 EXPIRED", MarketManager.status_of(oid) == "EXPIRED", MarketManager.status_of(oid))
	var r := MarketManager.deliver_order(oid)
	_check("过期后不能交付", not bool(r.get("ok", true)))
	_check("过期不扣物品", _bag("crop_potato") == 8, str(_bag("crop_potato")))
	_check("过期不发钱", _money() == money0)


# ---------------------------------------------------------------- M8
func _test_daily_restock() -> void:
	print("[M8] 每日补货")
	_fresh()
	MarketManager.stock["seed_wheat"]["qty"] = 0
	var restock := int(MarketManager.stock["seed_wheat"]["restock"])
	TimeManager.advance_minutes(TimeManager.MINUTES_PER_DAY)
	_check("第二天补货到配置数量", MarketManager.stock_of("seed_wheat") == restock, "%d vs %d" % [MarketManager.stock_of("seed_wheat"), restock])
	var mx := int(MarketManager.stock["seed_wheat"]["max"])
	MarketManager.stock["seed_wheat"]["qty"] = mx - 1
	TimeManager.advance_minutes(TimeManager.MINUTES_PER_DAY)
	_check("补货不超过上限", MarketManager.stock_of("seed_wheat") == mx, str(MarketManager.stock_of("seed_wheat")))


# ---------------------------------------------------------------- M9
func _test_idempotent() -> void:
	print("[M9] 同一交易请求幂等")
	_fresh()
	EconomyManager.money = 1000
	var money0 := _money()
	var stock0 := MarketManager.stock_of("seed_tomato")
	var r1 := MarketManager.buy("seed_tomato", 1, "tx_demo_1")
	var r2 := MarketManager.buy("seed_tomato", 1, "tx_demo_1")
	_check("首次请求成功", bool(r1.get("ok", false)))
	_check("重复请求标记为重复", bool(r2.get("repeat", false)))
	_check("重复请求不重复扣钱", _money() == money0 - int(r1.get("spent", 0)), "%d" % _money())
	_check("重复请求不重复扣库存", MarketManager.stock_of("seed_tomato") == stock0 - 1, "%d" % MarketManager.stock_of("seed_tomato"))
	_check("重复请求不重复发货", _bag("seed_tomato") == 1)
	var a1 := MarketManager.accept_order("order_tomato_market", "tx_accept_1")
	var a2 := MarketManager.accept_order("order_tomato_market", "tx_accept_1")
	_check("接单幂等：第二次不再改状态", bool(a1.get("ok", false)) and bool(a2.get("repeat", false)))


# ---------------------------------------------------------------- M10
func _test_save_and_migration() -> void:
	print("[M10] 存档 v7 与迁移")
	_fresh()
	MarketManager.accept_order("order_strawberry_cafe")
	MarketManager.buy("seed_lettuce", 1, "tx_save")
	var s := MarketManager.serialize()
	_check("存档块版本 = 9", int(s.get("version", 0)) == 9)
	_check("存档块含库存/订单/日志", s.has("stock") and s.has("orders") and s.has("log"))
	var data: Dictionary = SaveManager._collect()
	_check("总存档版本 = 当前版本", int(data.get("version", 0)) == SaveManager.SAVE_VERSION)
	_check("总存档含 market 块", data.has("market"))
	var stock_before := MarketManager.stock_of("seed_lettuce")
	var status_before := MarketManager.status_of("order_strawberry_cafe")
	MarketManager.reset()
	_check("重置后订单清空", MarketManager.status_of("order_strawberry_cafe") == "AVAILABLE")
	MarketManager.deserialize(s)
	_check("读档恢复订单状态", MarketManager.status_of("order_strawberry_cafe") == status_before, MarketManager.status_of("order_strawberry_cafe"))
	_check("读档恢复库存", MarketManager.stock_of("seed_lettuce") == stock_before, str(MarketManager.stock_of("seed_lettuce")))
	_check("读档恢复交易日志", MarketManager.trade_count() >= 1, str(MarketManager.trade_count()))
	# v6 → v7 迁移
	var old := {
		"version": 6,
		"calendar": {"total_minutes": 360, "world_minutes_total": 360, "day_index": 0, "day": 1, "season": 0, "year": 1},
		"economy": {"money": 600},
		"inventory": {"bag": {}, "warehouse": {}},
		"soil": {},
		"buildings": {},
		"pets": {"version": 1, "pets": {}},
	}
	var mig: Dictionary = SaveManager.migrate(old)
	_check("v6 迁移到当前版本", int(mig.get("version", 0)) == SaveManager.SAVE_VERSION)
	_check("迁移补出 market 块", mig.has("market") and (mig["market"] as Dictionary).has("stock"))
	_check("迁移补出 environment 块", mig.has("environment") and (mig["environment"] as Dictionary).has("house_level"))
	_check("迁移幂等", int((SaveManager.migrate(mig) as Dictionary).get("version", 0)) == SaveManager.SAVE_VERSION)
	_check("迁移空市场块可被接受", bool((SaveManager.validate_save_data(mig) as Dictionary).get("ok", false)))
	MarketManager.deserialize(mig.get("market", {}))
	_check("旧档读入后库存回到满额", MarketManager.stock_of("seed_wheat") == 60, str(MarketManager.stock_of("seed_wheat")))


# ---------------------------------------------------------------- M11
func _test_order_snapshot_lock() -> void:
	print("[M11] 接单后奖励/条件快照锁定")
	_fresh()
	var oid := "order_wheat_mill"
	var acc := MarketManager.accept_order(oid)
	_check("快照订单接单成功", bool(acc.get("ok", false)), str(acc))
	var snapshot: Dictionary = MarketManager.orders.get(oid, {}).get("snapshot", {})
	_check("接单写入条款快照", not snapshot.is_empty(), str(snapshot))
	var locked_reward := int(snapshot.get("reward", -1))
	# 模拟配置在接单后被改价：已接订单不得跟着变。
	for i in range(MarketManager.templates.size()):
		var t: Dictionary = MarketManager.templates[i]
		if String(t.get("id", "")) == oid:
			t["reward"] = locked_reward + 9999
			t["item"] = "crop_pumpkin"
			t["count"] = 1
			t["title"] = "被改掉的标题"
			MarketManager.templates[i] = t
			break
	InventoryManager.add_item("crop_wheat", int(snapshot.get("count", 1)))
	var before := _money()
	var delivered := MarketManager.deliver_order(oid)
	_check("快照订单可交付", bool(delivered.get("ok", false)), str(delivered))
	_check("奖励按接单快照发放", int(delivered.get("gained", -1)) == locked_reward,
		"%d / %d" % [int(delivered.get("gained", -1)), locked_reward])
	_check("资金按快照奖励到账", _money() == before + locked_reward,
		"%d / %d" % [_money(), before + locked_reward])
	_check("视图奖励不被新模板改写", int(MarketManager.order_view(oid).get("reward", -1)) == locked_reward,
		str(MarketManager.order_view(oid).get("reward", -1)))
	_check("视图标题不被新模板改写", String(MarketManager.order_view(oid).get("title", "")) == String(snapshot.get("title", "")),
		String(MarketManager.order_view(oid).get("title", "")))
	_fresh()


# ---------------------------------------------------------------- M11
func _test_market_tx_restart() -> void:
	print("[M11] 市场交易跨重启幂等")
	_fresh()
	var r := MarketManager.buy("seed_wheat", 2, "tx-market-restart")
	_check("首笔购买成功", bool(r.get("ok", false)), str(r))
	var money_before := _money()
	var stock_before := MarketManager.stock_of("seed_wheat")
	var bag_before := _bag("seed_wheat")
	var saved := MarketManager.serialize()
	MarketManager.reset()
	MarketManager.deserialize(saved)
	var replay := MarketManager.buy("seed_wheat", 2, "tx-market-restart")
	_check("读档后重复购买返回 repeat", bool(replay.get("repeat", false)), str(replay))
	_check("重复购买不再扣款", _money() == money_before, "%d / %d" % [_money(), money_before])
	_check("重复购买不再扣库存", MarketManager.stock_of("seed_wheat") == stock_before,
		"%d / %d" % [MarketManager.stock_of("seed_wheat"), stock_before])
	_check("重复购买不再发物品", _bag("seed_wheat") == bag_before,
		"%d / %d" % [_bag("seed_wheat"), bag_before])
	_fresh()


# ---------------------------------------------------------------- M11
func _test_cancel_order() -> void:
	print("[M11] 订单取消不扣物品")
	_fresh()
	var oid := "order_potato_tavern"
	MarketManager.accept_order(oid)
	InventoryManager.add_item("crop_potato", 3)
	var bag_before := _bag("crop_potato")
	var money_before := _money()
	var r := MarketManager.cancel_order(oid, "tx-cancel-order")
	_check("取消订单成功", bool(r.get("ok", false)), str(r))
	_check("取消后状态为已取消", MarketManager.status_of(oid) == "CANCELLED", MarketManager.status_of(oid))
	_check("取消不扣物品", _bag("crop_potato") == bag_before, "%d / %d" % [_bag("crop_potato"), bag_before])
	_check("取消不发奖励", _money() == money_before, "%d / %d" % [_money(), money_before])
	var again := MarketManager.cancel_order(oid, "tx-cancel-order")
	_check("重复取消是幂等请求", bool(again.get("repeat", false)), str(again))
	_check("重复取消不改物品", _bag("crop_potato") == bag_before)
	_fresh()


# ---------------------------------------------------------------- M11
func _test_partial_delivery() -> void:
	print("[M11] 订单部分交付与奖励快照")
	_fresh()
	var oid := "order_corn_bakery"
	var acc := MarketManager.accept_order(oid)
	_check("部分交付订单接单成功", bool(acc.get("ok", false)), str(acc))
	var snapshot: Dictionary = MarketManager.orders.get(oid, {}).get("snapshot", {})
	var total_reward := int(snapshot.get("reward", 0))
	var need := int(snapshot.get("count", 0))
	InventoryManager.add_item("crop_corn", 3)
	var money0 := _money()
	var r1 := MarketManager.deliver_order(oid, "tx-partial-1", 3)
	_check("先交 3 份成功", bool(r1.get("ok", false)), str(r1))
	_check("部分交付未完成", not bool(r1.get("complete", true)))
	_check("部分交付进度 3", int(r1.get("order", {}).get("delivered", -1)) == 3)
	_check("部分交付状态进行中", MarketManager.status_of(oid) == "IN_PROGRESS", MarketManager.status_of(oid))
	var part := total_reward * 3 / need
	_check("部分奖励按比例", int(r1.get("gained", -1)) == part, "%d / %d" % [int(r1.get("gained", -1)), part])
	_check("部分交付后背包归零", _bag("crop_corn") == 0)
	var mid := MarketManager.serialize()
	MarketManager.reset()
	MarketManager.deserialize(mid)
	_check("读档保留部分进度", MarketManager.order_view(oid).get("delivered", -1) == 3)
	InventoryManager.add_item("crop_corn", need - 3)
	var r2 := MarketManager.deliver_order(oid, "tx-partial-2", 0)
	_check("交完剩余成功", bool(r2.get("ok", false)), str(r2))
	_check("交完订单完成", MarketManager.status_of(oid) == "COMPLETED", MarketManager.status_of(oid))
	_check("两次奖励合计等于快照", _money() == money0 + total_reward, "%d / %d" % [_money(), money0 + total_reward])
	_check("交完不再剩余", int(r2.get("order", {}).get("remaining", -1)) == 0)
	_fresh()


# ---------------------------------------------------------------- M11
func _test_router_and_journal() -> void:
	print("[M11] 交互入口与日记")
	_fresh()
	MarketManager.accept_order("order_corn_bakery")
	InventoryManager.add_item("crop_corn", 6)
	var money0 := _money()
	var r := InteractionRouter.request("shop_price_board")
	_check("价目册打开行情面板", bool(r.get("ok", false)) and spy_modes == ["market"], str(spy_modes))
	_check("打开行情不改资金", _money() == money0)
	_check("打开行情不改库存", _bag("crop_corn") == 6)
	var jr := InteractionRouter.request("shop_price_board")
	_check("行情面板可重复打开", bool(jr.get("ok", false)))
	var acc := JournalManager.find_dedupe("order_accept:order_corn_bakery:0")
	_check("接单写入日记", not acc.is_empty())
	if not acc.is_empty():
		_check("日记文案含订单名", JournalManager.describe(acc).contains("收购订单"), JournalManager.describe(acc))
	var dev: Dictionary = InteractionRouter.definition("shop_price_board")
	_check("行情板分类为功能类", String(dev.get("category", "")) == "functional")
	_check("行情板存档字段 = market", String(dev.get("save_field", "")) == "market")
	var sp := SaveManager._collect()
	_check("存档含市场订单记录", (((sp["market"] as Dictionary)["orders"]) as Dictionary).has("order_corn_bakery"))

# ---------------------------------------------------------------- M13 并发上限
func _test_order_limits() -> void:
	print("[M13] 同时进行中订单上限")
	_fresh()
	_check("上限来自配置且为 2", MarketManager.max_active_orders() == 2, str(MarketManager.max_active_orders()))
	var v0 := MarketManager.orders_view()
	_check("订单板带容量字段", v0.has("limit") and v0.has("active_count") and v0.has("full"))
	var o1 := "order_corn_bakery"
	var o2 := "order_potato_tavern"
	var o3 := "order_wheat_mill"
	_check("接第 1 单成功", bool(MarketManager.accept_order(o1).get("ok", false)))
	_check("接第 2 单成功", bool(MarketManager.accept_order(o2).get("ok", false)))
	_check("进行中计数为 2", MarketManager.active_order_count() == 2, str(MarketManager.active_order_count()))
	var full_view := MarketManager.orders_view()
	_check("满额时 full=true", bool(full_view["full"]))
	var r3 := MarketManager.accept_order(o3, "tx-limit-3")
	_check("满额后第 3 单被拒绝", not bool(r3.get("ok", true)), String(r3.get("message", "")))
	_check("拒绝原因是并发上限", String(r3.get("message", "")).find("上限") != -1, String(r3.get("message", "")))
	_check("被拒绝的订单仍是可接状态", MarketManager.status_of(o3) == "AVAILABLE", MarketManager.status_of(o3))
	# 取消一单立刻空出名额（取消本身没有物品代价，但该单进入冷却）
	MarketManager.cancel_order(o2, "tx-limit-cancel")
	_check("取消后进行中计数回落", MarketManager.active_order_count() == 1, str(MarketManager.active_order_count()))
	var r3b := MarketManager.accept_order(o3, "tx-limit-3b")
	_check("空出名额后第 3 单可接", bool(r3b.get("ok", false)), String(r3b.get("message", "")))
	_check("取消过的单进入冷却不可立刻重接", MarketManager.status_of(o2) == "CANCELLED", MarketManager.status_of(o2))
	_fresh()


# ---------------------------------------------------------------- M14 过期日志幂等
func _test_expiry_journal_once() -> void:
	print("[M14] 过期结算只记一次")
	_fresh()
	var oid := "order_corn_bakery"
	MarketManager.accept_order(oid)
	var deadline := int(MarketManager.orders.get(oid, {}).get("deadline_day", 0))
	TimeManager.advance_minutes(TimeManager.MINUTES_PER_DAY * 4)
	_check("到期后状态为 EXPIRED", MarketManager.status_of(oid) == "EXPIRED", MarketManager.status_of(oid))
	var n1 := 0
	for e in JournalManager.events:
		if String((e as Dictionary).get("source_id", "")) == oid and String((e as Dictionary).get("summary_key", "")) == "order_expired":
			n1 += 1
	_check("过期在日记里只出现 1 次", n1 == 1, str(n1))
	var again := MarketManager.expire_due_orders(TimeManager.day_index + 10)
	_check("重复扫描不再重复结算", again == 0, str(again))
	var n2 := 0
	for e in JournalManager.events:
		if String((e as Dictionary).get("source_id", "")) == oid and String((e as Dictionary).get("summary_key", "")) == "order_expired":
			n2 += 1
	_check("重复扫描后日记仍只有 1 条", n2 == 1, str(n2))
	_check("过期不会偷偷扣物品", InventoryManager.count_in("bag", "crop_corn") == 0)
	_fresh()
