extends Node
## 全局物流地基（v1.43.0）
## 覆盖：节点发现/路线门槛/载具购买/容量校验/报价、发货扣料与守恒、
##      备货取消退运费、路上不可取消、到货品质随批次、等待库位与退回、超时退回、存档往返与迁移。
## 运行：godot --headless --path <project> res://tests/test_logistics_core.tscn

var passed := 0
var failed := 0
var lines: Array = []

const SRC := "warehouse"
const DST := "grain_bin"


func _ready() -> void:
	print("======== 沃野纪事 全局物流地基测试 ========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	SaveManager.suppress_auto_save = true
	_test_config()
	_test_vehicles()
	_test_quote_rules()
	_test_dispatch_and_conservation()
	_test_cancel_window()
	_test_arrival_and_quality()
	_test_waiting_and_return()
	_test_waiting_timeout()
	_test_queue_limit()
	_test_save_roundtrip()
	_test_migration()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 全局物流地基通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _json(path: String) -> Variant:
	if not FileAccess.file_exists(path):
		return null
	return JSON.parse_string(FileAccess.get_file_as_string(path))


func _fresh() -> void:
	TimeManager.year = 1
	TimeManager.season = 1
	TimeManager.day = 4
	TimeManager.day_index = 20
	TimeManager.total_minutes = 9 * 60
	TimeManager.world_minutes_total = 20 * 1440 + 9 * 60
	WeatherManager.weather = 0
	EconomyManager.reset()
	EconomyManager.money = 6000
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	LogisticsManager.reset_new_game()


func _stock(item: String, n: int, quality: String = "UNKNOWN", cid: String = SRC) -> void:
	InventoryManager.add_batch_to(cid, item, n, int(TimeManager.world_minutes_total), "test", quality)


# ---------------------------------------------------------------- L1 配置
func _test_config() -> void:
	print("[L1] 配置与节点发现")
	_fresh()
	_check("三辆载具登记", LogisticsManager.vehicle_ids().size() == 3, str(LogisticsManager.vehicle_ids()))
	_check("手推车 320 金 / 3 样 / 60 单位",
		LogisticsManager.vehicle_price("handcart") == 320
		and int(LogisticsManager.vehicle_capacity("handcart")["slots"]) == 3
		and int(LogisticsManager.vehicle_capacity("handcart")["load"]) == 60)
	_check("马车 1450 金 / 6 样", LogisticsManager.vehicle_price("mule_wagon") == 1450
		and int(LogisticsManager.vehicle_capacity("mule_wagon")["slots"]) == 6)
	_check("冷链箱能装鲜货", bool(LogisticsManager.vehicle_capacity("cold_box")["cold"]))
	var nodes := LogisticsManager.node_ids()
	_check("节点从真实容器发现（有仓库/粮桶/冰箱）",
		nodes.has("warehouse") and nodes.has("grain_bin") and nodes.has("fridge"), str(nodes))
	_check("厨房取货口不参与物流", not nodes.has("kitchen_stove_out"))
	_check("节点分区：仓库在农场", LogisticsManager.node_zone("warehouse") == "farm")
	_check("节点分区：小馆柜台在村镇", LogisticsManager.node_zone("counter") == "town")
	_check("节点有中文名", LogisticsManager.node_label("grain_bin") == "粮桶", LogisticsManager.node_label("grain_bin"))
	_check("农场内调拨 10 分钟、不要钱",
		int(LogisticsManager.route_between("warehouse", "grain_bin").get("minutes", 0)) == 10
		and int(LogisticsManager.route_between("warehouse", "grain_bin").get("fee", 0)) == 0)
	_check("去村镇要马车", String(LogisticsManager.route_between("warehouse", "counter").get("requires_vehicle", "")) == "mule_wagon")
	_check("雨天会拖慢", LogisticsManager.weather_multiplier() >= 1.0)


# ---------------------------------------------------------------- L2 载具
func _test_vehicles() -> void:
	print("[L2] 买载具")
	_fresh()
	_check("新游戏没有车", LogisticsManager.default_vehicle() == "")
	_check("没钱买不了", _buy_with_money("handcart", 100).get("ok", true) == false)
	_fresh()
	var r := LogisticsManager.buy_vehicle("handcart")
	_check("有钱能买手推车", bool(r.get("ok", false)), String(r.get("message", "")))
	_check("买完扣 320 金", EconomyManager.money == 6000 - 320, str(EconomyManager.money))
	_check("重复买会被拒", not bool(LogisticsManager.buy_vehicle("handcart").get("ok", false)))
	_check("默认载具是手推车", LogisticsManager.default_vehicle() == "handcart")
	_check("已购列表只有一辆", LogisticsManager.owned_vehicles().size() == 1)


func _buy_with_money(vid: String, money: int) -> Dictionary:
	EconomyManager.money = money
	return LogisticsManager.buy_vehicle(vid)


# ---------------------------------------------------------------- L3 报价
func _test_quote_rules() -> void:
	print("[L3] 报价与容量校验")
	_fresh()
	LogisticsManager.buy_vehicle("handcart")
	_stock("crop_carrot", 30)
	_check("同仓库不能调拨",
		String(LogisticsManager.quote(SRC, SRC, [{"item": "crop_carrot", "n": 1}], "handcart").get("message", "")).contains("同一个"))
	_check("非物流容器被拒",
		String(LogisticsManager.quote(SRC, "kitchen_stove_out", [{"item": "crop_carrot", "n": 1}], "handcart").get("message", "")).contains("不参与物流"))
	_check("空单被拒", not bool(LogisticsManager.quote(SRC, DST, [], "handcart").get("ok", false)))
	var too_many := [
		{"item": "crop_carrot", "n": 1}, {"item": "crop_corn", "n": 1},
		{"item": "crop_potato", "n": 1}, {"item": "crop_tomato", "n": 1},
	]
	_check("手推车装不下 4 样",
		String(LogisticsManager.quote(SRC, DST, too_many, "handcart").get("message", "")).contains("只能装 3 样"))
	_check("超载 61 单位被拒",
		String(LogisticsManager.quote(SRC, DST, [{"item": "crop_carrot", "n": 61}], "handcart").get("message", "")).contains("只能装 60"))
	_check("库存不够会点名差多少",
		String(LogisticsManager.quote(SRC, DST, [{"item": "crop_carrot", "n": 40}], "handcart").get("message", "")).contains("源仓库不够"),
		String(LogisticsManager.quote(SRC, DST, [{"item": "crop_carrot", "n": 40}], "handcart").get("message", "")))
	_check("没买马车走不了村镇路",
		String(LogisticsManager.quote(SRC, "counter", [{"item": "crop_carrot", "n": 1}], "handcart").get("message", "")).contains("马车"))
	var q := LogisticsManager.quote(SRC, DST, [{"item": "crop_carrot", "n": 5}], "handcart")
	_check("正当调拨能报价", bool(q.get("ok", false)), String(q.get("message", "")))
	_check("农场内 10 分钟、运费 0", int(q.get("minutes", 0)) == 10 and int(q.get("fee", 0)) == 0)
	_check("2 分钟备货", int(q.get("prep_minutes", 0)) == 2)
	_check("到货时刻 = 现在 + 备货 + 路程",
		int(q.get("arrive_at", 0)) == int(TimeManager.world_minutes_total) + 2 + 10, str(q.get("arrive_at")))


# ---------------------------------------------------------------- L4 发货与守恒
func _test_dispatch_and_conservation() -> void:
	print("[L4] 发货与守恒")
	_fresh()
	LogisticsManager.buy_vehicle("handcart")
	_stock("crop_carrot", 20)
	_stock("crop_corn", 10)
	var before := int(InventoryManager.count_in(SRC, "crop_carrot")) + int(InventoryManager.count_in(SRC, "crop_corn")) \
		+ int(InventoryManager.count_in(DST, "crop_carrot")) + int(InventoryManager.count_in(DST, "crop_corn"))
	var r := LogisticsManager.dispatch(SRC, DST, [{"item": "crop_carrot", "n": 8}, {"item": "crop_corn", "n": 4}], "handcart")
	_check("发货成功", bool(r.get("ok", false)), String(r.get("message", "")))
	_check("源仓库扣掉 8 胡萝卜", InventoryManager.count_in(SRC, "crop_carrot") == 12,
		str(InventoryManager.count_in(SRC, "crop_carrot")))
	_check("源仓库扣掉 4 玉米", InventoryManager.count_in(SRC, "crop_corn") == 6)
	_check("目标仓库还没到货", InventoryManager.count_in(DST, "crop_carrot") == 0)
	_check("在途单 1 张", LogisticsManager.orders.size() == 1)
	_check("在途 12 单位", LogisticsManager.in_transit_units() == 12, str(LogisticsManager.in_transit_units()))
	var after := int(InventoryManager.count_in(SRC, "crop_carrot")) + int(InventoryManager.count_in(SRC, "crop_corn")) \
		+ int(InventoryManager.count_in(DST, "crop_carrot")) + int(InventoryManager.count_in(DST, "crop_corn"))
	_check("守恒：源 + 目标 + 在途 = 操作前", after + LogisticsManager.in_transit_units() == before,
		"%d + %d vs %d" % [after, LogisticsManager.in_transit_units(), before])
	_check("单子记了路线与载具",
		String((LogisticsManager.orders[0] as Dictionary).get("route", "")) == "farm_internal"
		and String((LogisticsManager.orders[0] as Dictionary).get("vehicle", "")) == "handcart")
	_check("统计里记了发货 1 单 / 12 单位",
		int(LogisticsManager.stats.get("dispatched", 0)) == 1 and int(LogisticsManager.stats.get("units_moved", 0)) == 12)
	# 重复推进不应重复扣货或重复入账
	LogisticsManager.advance_to(int(TimeManager.world_minutes_total) + 1)
	_check("备货期间还在 queued", String((LogisticsManager.orders[0] as Dictionary).get("status", "")) == "queued")
	_check("还没到目标", InventoryManager.count_in(DST, "crop_carrot") == 0)


# ---------------------------------------------------------------- L5 取消窗口
func _test_cancel_window() -> void:
	print("[L5] 备货可取消 / 在路上不可取消")
	_fresh()
	LogisticsManager.buy_vehicle("mule_wagon")
	EconomyManager.money = 2000
	_stock("honey", 6, "fine")
	_stock("crop_carrot", 6)
	var before_money := EconomyManager.money
	var r := LogisticsManager.dispatch(SRC, "counter", [{"item": "honey", "n": 3}], "mule_wagon")
	_check("去村镇发货成功", bool(r.get("ok", false)), String(r.get("message", "")))
	_check("扣了 8 金运费", EconomyManager.money == before_money - 8, str(EconomyManager.money))
	_check("源仓库扣了 3 份蜂蜜", InventoryManager.count_in(SRC, "honey") == 3)
	var oid := String(r.get("order_id", ""))
	var c := LogisticsManager.cancel(oid)
	_check("备货阶段能取消", bool(c.get("ok", false)), String(c.get("message", "")))
	_check("取消退运费", EconomyManager.money == before_money, str(EconomyManager.money))
	_check("货回到源仓库", InventoryManager.count_in(SRC, "honey") == 6)
	_check("取消后没有在途单", LogisticsManager.orders.is_empty())
	_check("取消进了历史", LogisticsManager.history.size() == 1)
	_check("历史状态 cancelled", String((LogisticsManager.history[0] as Dictionary).get("status", "")) == "cancelled")
	# 再发一单，推进到发车之后就不许取消
	var r2 := LogisticsManager.dispatch(SRC, "counter", [{"item": "honey", "n": 2}], "mule_wagon")
	var oid2 := String(r2.get("order_id", ""))
	LogisticsManager.advance_to(int(TimeManager.world_minutes_total) + 16)
	_check("过发车点后状态在途", String((LogisticsManager.order(oid2) as Dictionary).get("status", "")) == "in_transit")
	var c2 := LogisticsManager.cancel(oid2)
	_check("在路上取消被拒", not bool(c2.get("ok", false)) and String(c2.get("message", "")).contains("上路"))
	_check("被拒后货仍在单上", LogisticsManager.units_of("honey") == 2)


# ---------------------------------------------------------------- L6 到货与品质
func _test_arrival_and_quality() -> void:
	print("[L6] 到货与批次成色")
	_fresh()
	LogisticsManager.buy_vehicle("handcart")
	# 冰箱同时允许 produce 与 ingredient，蜂蜜和胡萝卜都能进
	var DST2 := "fridge"
	_stock("honey", 6, "fine")
	_stock("crop_carrot", 5, "good")
	var r := LogisticsManager.dispatch(SRC, DST2, [{"item": "honey", "n": 3}, {"item": "crop_carrot", "n": 2}], "handcart")
	_check("发货成功（混合成色）", bool(r.get("ok", false)), String(r.get("message", "")))
	var arrive_at := int((r.get("order") as Dictionary).get("arrive_at", 0))
	LogisticsManager.advance_to(arrive_at - 1)
	_check("差一分钟还没到", InventoryManager.count_in("fridge", "honey") == 0)
	var res := LogisticsManager.advance_to(arrive_at)
	_check("到点签收", (res.get("arrived", []) as Array).size() == 1, str(res))
	_check("目标仓库收到 3 份蜂蜜", InventoryManager.count_in("fridge", "honey") == 3)
	_check("目标仓库收到 2 根胡萝卜", InventoryManager.count_in("fridge", "crop_carrot") == 2)
	_check("单子结束后不在活动列表", LogisticsManager.orders.is_empty())
	_check("到货进历史", LogisticsManager.history.size() == 1)
	var best := "UNKNOWN"
	for raw in InventoryManager.batches_in("fridge", "honey"):
		var q := String((raw as Dictionary).get("quality", "UNKNOWN"))
		if InventoryManager.quality_rank(q) > InventoryManager.quality_rank(best):
			best = q
	_check("蜂蜜成色随批次过河（fine）", best == "fine", best)
	var best2 := "UNKNOWN"
	for raw2 in InventoryManager.batches_in("fridge", "crop_carrot"):
		var q2 := String((raw2 as Dictionary).get("quality", "UNKNOWN"))
		if InventoryManager.quality_rank(q2) > InventoryManager.quality_rank(best2):
			best2 = q2
	_check("胡萝卜成色随批次过河（good）", best2 == "good", best2)
	var again := LogisticsManager.advance_to(arrive_at + 60)
	_check("再推进不会重复入账", (again.get("arrived", []) as Array).is_empty()
		and InventoryManager.count_in("fridge", "honey") == 3)


# ---------------------------------------------------------------- L7 等待库位
func _test_waiting_and_return() -> void:
	print("[L7] 等待库位 / 手动签收 / 退回")
	_fresh()
	LogisticsManager.buy_vehicle("handcart")
	# 把粮桶塞满 12 格，让到货装不下
	var fill_ids := ["crop_carrot", "crop_corn", "crop_potato", "crop_tomato", "crop_pumpkin",
		"crop_onion", "crop_cabbage", "crop_beetroot", "crop_garlic", "crop_parsnip", "crop_celery", "crop_cucumber"]
	for iid in fill_ids:
		InventoryManager.add_to(DST, String(iid), 1)
	_check("粮桶已经 12 格满", InventoryManager.get_container(DST).used_slots() == 12,
		str(InventoryManager.get_container(DST).used_slots()))
	# 生菜没在粮桶里占格，运过去必然塞不下——用它来制造「等待库位」
	_stock("crop_lettuce", 6)
	var r := LogisticsManager.dispatch(SRC, DST, [{"item": "crop_lettuce", "n": 3}], "handcart")
	var oid := String(r.get("order_id", ""))
	var arrive_at := int((r.get("order") as Dictionary).get("arrive_at", 0))
	var res := LogisticsManager.advance_to(arrive_at)
	_check("装不下转等待", (res.get("waiting", []) as Array).size() == 1, str(res))
	var live := LogisticsManager.order(oid)
	_check("等待中的单还在活动列表", not live.is_empty() and String(live.get("status", "")) == "waiting")
	_check("等待单没把货塞进去", InventoryManager.count_in(DST, "crop_lettuce") == 0)
	_check("等待单仍占着 3 单位", LogisticsManager.units_of("crop_lettuce") == 3)
	var early := LogisticsManager.receive_waiting(oid)
	_check("没腾地方签收失败", not bool(early.get("ok", false)), String(early.get("message", "")))
	# 把某一格清空，腾出位置给生菜
	InventoryManager.remove_from(DST, "crop_celery", 1)
	var ok := LogisticsManager.receive_waiting(oid)
	_check("腾出格位后能签收", bool(ok.get("ok", false)), String(ok.get("message", "")))
	_check("签收后目标有了 3 棵生菜", InventoryManager.count_in(DST, "crop_lettuce") == 3)
	# 再走一单等待，手动退回
	InventoryManager.add_to(DST, "crop_carrot", 1)
	_stock("crop_basil", 4)
	var r2 := LogisticsManager.dispatch(SRC, DST, [{"item": "crop_basil", "n": 2}], "handcart")
	var oid2 := String(r2.get("order_id", ""))
	LogisticsManager.advance_to(int((r2.get("order") as Dictionary).get("arrive_at", 0)))
	_check("第二单也进等待", String((LogisticsManager.order(oid2) as Dictionary).get("status", "")) == "waiting")
	var src_before := InventoryManager.count_in(SRC, "crop_basil")
	var ret := LogisticsManager.return_waiting(oid2)
	_check("等待单能原路退回", bool(ret.get("ok", false)), String(ret.get("message", "")))
	_check("退回后源仓库拿回 2 棵", InventoryManager.count_in(SRC, "crop_basil") == src_before + 2)
	_check("退回进历史", LogisticsManager.history.size() >= 2)


# ---------------------------------------------------------------- L8 等待超时
func _test_waiting_timeout() -> void:
	print("[L8] 等待超时自动退回")
	_fresh()
	LogisticsManager.buy_vehicle("handcart")
	var fill_ids := ["crop_carrot", "crop_corn", "crop_potato", "crop_tomato", "crop_pumpkin",
		"crop_onion", "crop_cabbage", "crop_beetroot", "crop_garlic", "crop_parsnip", "crop_celery", "crop_cucumber"]
	for iid in fill_ids:
		InventoryManager.add_to(DST, String(iid), 1)
	_stock("crop_lettuce", 6)
	var src_before := InventoryManager.count_in(SRC, "crop_lettuce")
	var r := LogisticsManager.dispatch(SRC, DST, [{"item": "crop_lettuce", "n": 2}], "handcart")
	var oid := String(r.get("order_id", ""))
	LogisticsManager.advance_to(int((r.get("order") as Dictionary).get("arrive_at", 0)))
	_check("进等待", String((LogisticsManager.order(oid) as Dictionary).get("status", "")) == "waiting")
	# 把等待起点往回拨 3 天，再推进一天：超过 2 天阈值应自动退回
	var live := LogisticsManager.order(oid)
	live["waiting_since"] = int(TimeManager.world_minutes_total) - 3 * 1440
	TimeManager.day_index = int(TimeManager.day_index) + 1
	LogisticsManager.advance_to(int(TimeManager.world_minutes_total) + 10)
	_check("超时单自动结束", LogisticsManager.order(oid).is_empty())
	_check("超时后货回到源仓库", InventoryManager.count_in(SRC, "crop_lettuce") == src_before)
	_check("超时记成 returned", String((LogisticsManager.history.back() as Dictionary).get("status", "")) == "returned")
	_check("退回运费不退（stats 里没退款）", int(LogisticsManager.stats.get("fees_refunded", 0)) == 0)


# ---------------------------------------------------------------- L9 队列上限
func _test_queue_limit() -> void:
	print("[L9] 在途单上限")
	_fresh()
	LogisticsManager.buy_vehicle("handcart")
	_stock("crop_carrot", 60)
	var made := 0
	for i in 8:
		var r := LogisticsManager.dispatch(SRC, DST, [{"item": "crop_carrot", "n": 3}], "handcart")
		if bool(r.get("ok", false)):
			made += 1
	_check("最多同时 8 单", made == 8, str(made))
	var ninth := LogisticsManager.dispatch(SRC, DST, [{"item": "crop_carrot", "n": 3}], "handcart")
	_check("第 9 单被拒", not bool(ninth.get("ok", false)) and String(ninth.get("message", "")).contains("最多"))
	_check("被拒的第 9 单没扣货", InventoryManager.count_in(SRC, "crop_carrot") == 60 - 24,
		str(InventoryManager.count_in(SRC, "crop_carrot")))


# ---------------------------------------------------------------- L10 存档
func _test_save_roundtrip() -> void:
	print("[L10] 存档往返")
	_fresh()
	_check("存档版本 33", SaveManager.SAVE_VERSION == 33, str(SaveManager.SAVE_VERSION))
	LogisticsManager.buy_vehicle("handcart")
	_stock("crop_carrot", 10)
	LogisticsManager.dispatch(SRC, DST, [{"item": "crop_carrot", "n": 4}], "handcart")
	var snap := LogisticsManager.serialize()
	_check("存档里有 1 张单", (snap.get("orders", []) as Array).size() == 1)
	_check("存档里记了手推车", bool((snap.get("vehicles", {}) as Dictionary).get("handcart", false)))
	LogisticsManager.reset_new_game()
	_check("重置后没单没车", LogisticsManager.orders.is_empty() and LogisticsManager.default_vehicle() == "")
	LogisticsManager.deserialize(snap)
	_check("读档后在途单还在", LogisticsManager.orders.size() == 1)
	_check("读档后车还在", LogisticsManager.owns_vehicle("handcart"))
	_check("读档后在途单位对得上", LogisticsManager.in_transit_units() == 4)
	var arrive_at := int((LogisticsManager.orders[0] as Dictionary).get("arrive_at", 0))
	LogisticsManager.advance_to(arrive_at)
	_check("读档后仍能正常到货", InventoryManager.count_in(DST, "crop_carrot") == 4)
	var empty := LogisticsManager.serialize()
	LogisticsManager.deserialize({})
	_check("空块按新游戏处理", LogisticsManager.orders.is_empty()
		and not bool((empty.get("vehicles", {}) as Dictionary).get("mule_wagon", false)))


# ---------------------------------------------------------------- L11 迁移
func _test_migration() -> void:
	print("[L11] 旧档迁移")
	var old := {"version": 32, "economy": {"money": 500}, "beekeeping": {"version": 1, "hives": {}, "stats": {}}}
	var mig := SaveManager.migrate(old)
	_check("v32 迁到 v33", int(mig.get("version", 0)) == 33 and SaveManager.SAVE_VERSION == 33)
	_check("迁移补了空物流块", typeof(mig.get("logistics", null)) == TYPE_DICTIONARY)
	_check("迁移不白送载具", (mig.get("logistics", {}).get("vehicles", {}) as Dictionary).is_empty())
	var mig2 := SaveManager.migrate(mig)
	_check("迁移幂等", JSON.stringify(mig2) == JSON.stringify(mig))
	var old_has := {"version": 32, "logistics": {"version": 1, "orders": [{"id": "lg_x"}], "vehicles": {"handcart": true}}}
	var mig3 := SaveManager.migrate(old_has)
	_check("已有物流块不被覆盖", (mig3.get("logistics", {}).get("orders", []) as Array).size() == 1
		and bool((mig3.get("logistics", {}).get("vehicles", {}) as Dictionary).get("handcart", false)))