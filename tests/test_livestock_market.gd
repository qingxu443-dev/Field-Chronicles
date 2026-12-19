extends Node
## P4 测试：牲畜市场（库存 / 报价 / 下单 / 在途占容量 / 到货 / 失败退款 / 取消 / 补货 / 存档）。
## 运行：godot --headless --path <project> res://tests/test_livestock_market.tscn

var passed := 0
var failed := 0
var lines: Array = []

const COOP_CELL := Vector2i(16, 18)
const PEN_CELL := Vector2i(19, 20)


func _ready() -> void:
	print("======== 沃野纪事 P4 牲畜市场与运输测试 ========")
	TimeManager.running = false
	_test_defs()
	_fresh_home()
	_test_missing_housing()
	_fresh_sheep()
	_test_quote()
	_test_order_spends_and_reserves()
	_test_stock_short()
	_test_housing_full_by_reservation()
	_test_delivery()
	_test_cancel_refund()
	_test_failed_delivery_refund()
	_test_daily_restock()
	_test_serialize_roundtrip()
	_test_fleet_basics()
	_test_no_vehicle()
	_test_vehicle_too_small()
	_test_cancel_frees_vehicle()
	_test_redispatch()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== P4 牲畜市场通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _fresh() -> void:
	TimeManager.running = false
	TimeManager.day_index = 12
	TimeManager.day = 1
	TimeManager.season = 0
	TimeManager.year = 1
	TimeManager.total_minutes = 8 * 60
	TimeManager.world_minutes_total = 8 * 60
	EconomyManager.money = 5000
	BuildingManager.clear_all()
	AnimalManager.reset_new_game()
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	LivestockTradeService.reset_new_game()


func _fresh_home() -> void:
	_fresh()
	BuildingManager.force_place("chicken_coop", COOP_CELL)


func _fresh_sheep() -> void:
	_fresh()
	BuildingManager.force_place("sheep_pen", PEN_CELL)


func _fresh_all() -> void:
	_fresh()
	BuildingManager.force_place("chicken_coop", COOP_CELL)
	BuildingManager.force_place("sheep_pen", PEN_CELL)
	BuildingManager.force_place("cow_barn", Vector2i(22, 20))
	BuildingManager.force_place("pig_pen", Vector2i(14, 20))


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s%s" % [name, (" · " + extra) if extra != "" else ""])
	else:
		failed += 1
		lines.append("  [FAIL] %s%s" % [name, (" · " + extra) if extra != "" else ""])


func _test_defs() -> void:
	_fresh()
	_check("供应商 4 类", LivestockTradeService.species_order.size() == 4,
		str(LivestockTradeService.species_order.size()))
	_check("价格沿用 animals.json", LivestockTradeService.price_of("sheep") == 240)
	_check("羊运输 60 分钟", LivestockTradeService.delivery_minutes_of("sheep") == 60)
	_check("鸡运输 30 分钟", LivestockTradeService.delivery_minutes_of("chicken") == 30)
	_check("奶牛运输 90 分钟", LivestockTradeService.delivery_minutes_of("cow") == 90)
	_check("初始库存满", LivestockTradeService.stock_of("chicken") == 4
		and LivestockTradeService.stock_of("cow") == 1)


func _test_missing_housing() -> void:
	_fresh()
	var q := LivestockTradeService.quote("sheep", 1)
	_check("没羊舍时拒绝下单", not bool(q.get("ok", false)) and String(q.get("reason", "")) == "housing_missing",
		String(q.get("reason", "")))


func _test_quote() -> void:
	_fresh_sheep()
	var q := LivestockTradeService.quote("sheep", 2)
	_check("报价通过", bool(q.get("ok", false)), String(q.get("reason", "")))
	_check("报价总额 = 单价 × 数量", int(q.get("cost", 0)) == 480, str(q.get("cost", 0)))
	_check("预计到货 = 当前 + 60 分钟", int(q.get("arrive_at", 0)) == 8 * 60 + 60, str(q.get("arrive_at", 0)))


func _test_order_spends_and_reserves() -> void:
	_fresh_sheep()
	var before := EconomyManager.money
	var r := LivestockTradeService.order("sheep", 2)
	_check("下单成功", bool(r.get("ok", false)), String(r.get("reason", "")))
	_check("下单立刻扣款 480", EconomyManager.money == before - 480, str(before - EconomyManager.money))
	_check("库存扣到 0", LivestockTradeService.stock_of("sheep") == 0, str(LivestockTradeService.stock_of("sheep")))
	_check("在途订单 1 条", LivestockTradeService.in_transit_orders().size() == 1)
	_check("在途占住载畜量 4（羊 2 只 × 权重 2）", LivestockTradeService.pending_reserved("parcel_home") == 4,
		str(LivestockTradeService.pending_reserved("parcel_home")))
	_check("动物还没落地", AnimalManager.animals.size() == 0, str(AnimalManager.animals.size()))
	_check("倒计时 60 分钟", LivestockTradeService.minutes_left(String(r.get("order", {}).get("id", ""))) == 60)


func _test_stock_short() -> void:
	_fresh_sheep()
	LivestockTradeService.order("sheep", 2)
	var q := LivestockTradeService.quote("sheep", 1)
	_check("库存卖完后拒绝", not bool(q.get("ok", false)) and String(q.get("reason", "")) == "stock_short",
		String(q.get("reason", "")))


func _test_housing_full_by_reservation() -> void:
	_fresh()
	BuildingManager.force_place("chicken_coop", COOP_CELL)
	for _i in range(9):
		AnimalManager.buy("chicken")
	LivestockTradeService.stock["chicken"] = 20
	LivestockTradeService.order("chicken", 1)
	var q := LivestockTradeService.quote("chicken", 3)
	_check("9 只在栏 + 1 只在途后只能再买 2 只", not bool(q.get("ok", false))
		and String(q.get("reason", "")) == "housing_full", String(q.get("reason", "")))
	var q1 := LivestockTradeService.quote("chicken", 2)
	_check("再买 2 只仍可下单", bool(q1.get("ok", false)), String(q1.get("reason", "")))


func _test_delivery() -> void:
	_fresh_sheep()
	var r := LivestockTradeService.order("sheep", 2)
	var oid := String(r.get("order", {}).get("id", ""))
	TimeManager.advance_minutes(59)
	_check("59 分钟还没到", AnimalManager.animals.size() == 0, str(AnimalManager.animals.size()))
	TimeManager.advance_minutes(1)
	_check("60 分钟准时到货 2 只", AnimalManager.animals.size() == 2, str(AnimalManager.animals.size()))
	var o := LivestockTradeService._find_order(oid)
	_check("订单转为已送到", String(o.get("status", "")) == "delivered", String(o.get("status", "")))
	_check("到货后不再占容量", LivestockTradeService.pending_reserved("parcel_home") == 0,
		str(LivestockTradeService.pending_reserved("parcel_home")))
	_check("羊进了 parcel_home", AnimalManager.count_of_in("sheep", "parcel_home") == 2)


func _test_cancel_refund() -> void:
	_fresh()
	BuildingManager.force_place("cow_barn", Vector2i(22, 20))
	var before := EconomyManager.money
	var r := LivestockTradeService.order("cow", 1)
	var oid := String(r.get("order", {}).get("id", ""))
	var cr := LivestockTradeService.cancel(oid)
	_check("取消成功", bool(cr.get("ok", false)), String(cr.get("reason", "")))
	_check("退 90% = 432", int(cr.get("refund", 0)) == 432, str(cr.get("refund", 0)))
	_check("钱回到 5000 - 48", EconomyManager.money == before - 48, str(EconomyManager.money))
	_check("库存退回 1", LivestockTradeService.stock_of("cow") == 1, str(LivestockTradeService.stock_of("cow")))
	_check("取消后不再占容量", LivestockTradeService.pending_reserved("parcel_home") == 0)
	var again := LivestockTradeService.cancel(oid)
	_check("不能重复取消", not bool(again.get("ok", false)))


func _test_failed_delivery_refund() -> void:
	_fresh_sheep()
	var before := EconomyManager.money
	LivestockTradeService.order("sheep", 2)
	# 到货前把羊舍拆了：这单必须整单退款而不是白扣钱
	BuildingManager.remove_building("sheep_pen")
	TimeManager.advance_minutes(61)
	_check("没畜舍时不落地", AnimalManager.animals.size() == 0, str(AnimalManager.animals.size()))
	_check("整单退款 480", EconomyManager.money == before, str(EconomyManager.money))
	var st := ""
	for raw in LivestockTradeService.orders:
		var o: Dictionary = raw
		st = String(o.get("status", ""))
	_check("订单标记失败", st == "failed", st)


func _test_daily_restock() -> void:
	_fresh()
	BuildingManager.force_place("chicken_coop", COOP_CELL)
	LivestockTradeService.order("chicken", 2)
	_check("白天库存剩 2", LivestockTradeService.stock_of("chicken") == 2, str(LivestockTradeService.stock_of("chicken")))
	TimeManager.advance_minutes(24 * 60)
	_check("次日补满 4", LivestockTradeService.stock_of("chicken") == 4, str(LivestockTradeService.stock_of("chicken")))


func _test_serialize_roundtrip() -> void:
	_fresh_sheep()
	LivestockTradeService.order("sheep", 1)
	var snap := LivestockTradeService.serialize()
	LivestockTradeService.reset_new_game()
	_check("重置后库存回到满", LivestockTradeService.stock_of("sheep") == 2)
	LivestockTradeService.deserialize(snap)
	_check("存档恢复库存", LivestockTradeService.stock_of("sheep") == 1, str(LivestockTradeService.stock_of("sheep")))
	_check("存档恢复在途订单", LivestockTradeService.in_transit_orders().size() == 1)
	_check("存档恢复到货时间", LivestockTradeService.minutes_left(
		String((LivestockTradeService.in_transit_orders()[0] as Dictionary).get("id", ""))) == 60)

func _test_fleet_basics() -> void:
	_fresh_all()
	_check("默认两辆车", LivestockTradeService.fleet_snapshot().size() == 2,
		str(LivestockTradeService.fleet_snapshot().size()))
	_check("初始两辆空闲", LivestockTradeService.idle_vehicle_count() == 2)
	var r := LivestockTradeService.order("sheep", 2)
	_check("两羊 4 载重用手推车", String(r.get("order", {}).get("vehicle_id", "")) == "handcart",
		String(r.get("order", {}).get("vehicle_id", "")))
	_check("下单后一辆在途", LivestockTradeService.idle_vehicle_count() == 1)
	var busy := 0
	for raw in LivestockTradeService.fleet_snapshot():
		var v: Dictionary = raw
		if bool(v.get("busy", false)):
			busy += 1
	_check("车队快照标记在途", busy == 1, str(busy))


func _test_no_vehicle() -> void:
	_fresh_all()
	LivestockTradeService.stock["sheep"] = 4
	LivestockTradeService.stock["cow"] = 4
	LivestockTradeService.order("sheep", 2)   # 手推车
	LivestockTradeService.order("cow", 1)     # 板车
	_check("两辆车都占满", LivestockTradeService.idle_vehicle_count() == 0)
	var q := LivestockTradeService.quote("chicken", 1)
	_check("没车时拒绝下单", not bool(q.get("ok", false)) and String(q.get("reason", "")) == "no_vehicle",
		String(q.get("reason", "")))
	_check("车队忙有单独文案", LivestockTradeService._pick_vehicle(1).is_empty())


func _test_vehicle_too_small() -> void:
	_fresh_all()
	LivestockTradeService.stock["sheep"] = 6
	# 3 只羊 = 6 载重，超过手推车 4；板车 10 能装
	var q := LivestockTradeService.quote("sheep", 3)
	_check("3 只羊要板车", bool(q.get("ok", false)), String(q.get("reason", "")))
	var ro := LivestockTradeService.order("sheep", 3)
	_check("3 只羊排到板车", String(ro.get("order", {}).get("vehicle_id", "")) == "wagon",
		String(ro.get("order", {}).get("vehicle_id", "")))
	_check("单笔超过 10 载重没有车能拉", LivestockTradeService._pick_vehicle(11).is_empty())


func _test_cancel_frees_vehicle() -> void:
	_fresh_all()
	var r := LivestockTradeService.order("sheep", 2)
	var oid := String(r.get("order", {}).get("id", ""))
	_check("取消前占车", LivestockTradeService.idle_vehicle_count() == 1)
	LivestockTradeService.cancel(oid)
	_check("取消后车释放", LivestockTradeService.idle_vehicle_count() == 2,
		str(LivestockTradeService.idle_vehicle_count()))


func _test_redispatch() -> void:
	_fresh_all()
	LivestockTradeService.order("sheep", 2)
	BuildingManager.remove_building("sheep_pen")
	TimeManager.advance_minutes(61)
	var failed_id := ""
	for raw in LivestockTradeService.orders:
		var o: Dictionary = raw
		if String(o.get("status", "")) == "failed":
			failed_id = String(o.get("id", ""))
	_check("先制造一单失败", failed_id != "", failed_id)
	var bad := LivestockTradeService.redispatch(failed_id)
	_check("畜舍没了不给重派", not bool(bad.get("ok", false))
		and String(bad.get("reason", "")) == "housing_missing", String(bad.get("reason", "")))
	BuildingManager.force_place("sheep_pen", PEN_CELL)
	var ok := LivestockTradeService.redispatch(failed_id)
	_check("补好畜舍后重派成功", bool(ok.get("ok", false)), String(ok.get("reason", "")))
	_check("重派不再扣钱（失败已退全款）", EconomyManager.money == 5000, str(EconomyManager.money))
	_check("重派重新计入在途", LivestockTradeService.in_transit_orders().size() == 1)
	TimeManager.advance_minutes(61)
	_check("重派后到货", AnimalManager.animals.size() == 2, str(AnimalManager.animals.size()))
