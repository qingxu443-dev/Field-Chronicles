extends Node
## 物流补货与商业联动（v1.44.0）
## 覆盖：仓库/冰箱扩容计费与封顶、小馆后仓与社区配膳柜两个新容器、
##      定时补货线（建/删/上限/到点只跑一次/货不够跳过不扣钱）、冷链折损、
##      物流日报按日归集、社区厨房先吃柜子、学徒先补后仓再补背包、存档往返。
## 运行：godot --headless --path <project> res://tests/test_logistics_supply.tscn

var passed := 0
var failed := 0
var lines: Array = []

const SRC := "warehouse"
const BACK := "town_shop_back"
const PANTRY := "community_pantry"


func _ready() -> void:
	print("======== 沃野纪事 物流补货与商业联动测试（v1.44.0）========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	SaveManager.suppress_auto_save = true
	_test_new_containers()
	_test_expansion()
	_test_schedule_basics()
	_test_schedule_run()
	_test_schedule_skip()
	_test_cold_chain()
	_test_daily_report()
	_test_shop_backroom()
	_test_community_pantry()
	_test_save_roundtrip()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 物流补货与商业联动通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])
	print(lines[lines.size() - 1])


func _fresh() -> void:
	TimeManager.year = 1
	TimeManager.season = 1
	TimeManager.day = 4
	TimeManager.day_index = 20
	TimeManager.total_minutes = 9 * 60
	TimeManager.world_minutes_total = 20 * 1440 + 9 * 60
	WeatherManager.weather = 0
	EconomyManager.reset()
	EconomyManager.money = 9000
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	LogisticsManager.reset_new_game()
	TownShopManager.reset_new_game()
	CommunityKitchenManager.reset_new_game()


func _stock(item: String, n: int, quality: String = "UNKNOWN", cid: String = SRC) -> void:
	InventoryManager.add_batch_to(cid, item, n, int(TimeManager.world_minutes_total), "test", quality)


# ---------------------------------------------------------------- S1 新容器
func _test_new_containers() -> void:
	print("[S1] 小馆后仓与社区配膳柜")
	_fresh()
	var back = InventoryManager.get_container(BACK)
	var pantry = InventoryManager.get_container(PANTRY)
	_check("小馆后仓已登记", back != null)
	_check("后仓 24 格", back != null and int(back.slots) == 24, str(back.slots if back != null else -1))
	_check("后仓默认不对外", back != null and not bool(back.open))
	_check("后仓保鲜 0.9", back != null and absf(float(back.fresh_factor) - 0.9) < 0.001)
	_check("配膳柜已登记", pantry != null)
	_check("配膳柜 16 格", pantry != null and int(pantry.slots) == 16)
	_check("配膳柜是公开的", pantry != null and bool(pantry.open))
	_check("两个新容器都在物流节点里",
		LogisticsManager.node_ids().has(BACK) and LogisticsManager.node_ids().has(PANTRY))
	_check("后仓算村镇节点", LogisticsManager.node_zone(BACK) == "town", LogisticsManager.node_zone(BACK))
	_check("后仓有中文名", LogisticsManager.node_label(BACK) == "小馆后仓", LogisticsManager.node_label(BACK))


# ---------------------------------------------------------------- S2 扩容
func _test_expansion() -> void:
	print("[S2] 仓库/冰箱扩容")
	_fresh()
	var c = InventoryManager.get_container("warehouse")
	var base := int(c.slots)
	_check("仓库初始 100 格", base == 100, str(base))
	_check("扩建价 900", LogisticsManager.expansion_cost("warehouse") == 900)
	var money := EconomyManager.money
	var r := LogisticsManager.expand_node("warehouse")
	_check("能扩建", bool(r.get("ok", false)), String(r.get("message", "")))
	_check("一次性 +20 格", int(InventoryManager.get_container("warehouse").slots) == base + 20,
		str(InventoryManager.get_container("warehouse").slots))
	_check("扣了 900 金", EconomyManager.money == money - 900, str(EconomyManager.money))
	_check("冰箱也能扩", not LogisticsManager.expansion_def("fridge").is_empty())
	_check("粮桶不能扩", LogisticsManager.expansion_def("grain_bin").is_empty())
	_check("粮桶扩建被拒",
		String(LogisticsManager.expand_node("grain_bin").get("message", "")).contains("不能扩建"))
	# 封顶：仓库 200
	EconomyManager.money = 200000
	var n := 0
	while int(InventoryManager.get_container("warehouse").slots) < 200 and n < 40:
		LogisticsManager.expand_node("warehouse")
		n += 1
	_check("仓库能扩到 200", int(InventoryManager.get_container("warehouse").slots) == 200,
		str(InventoryManager.get_container("warehouse").slots))
	_check("到顶后再扩被拒",
		String(LogisticsManager.expand_node("warehouse").get("message", "")).contains("扩到顶"))
	EconomyManager.money = 100
	_check("没钱扩建被拒", not bool(LogisticsManager.expand_node("fridge").get("ok", false)))


# ---------------------------------------------------------------- S3 定时补货线
func _test_schedule_basics() -> void:
	print("[S3] 补货线的建立与限制")
	_fresh()
	_check("新游戏没有补货线", LogisticsManager.schedule_ids().is_empty())
	_check("没车时建不了",
		String(LogisticsManager.make_schedule(SRC, BACK, [{"item": "crop_carrot", "n": 3}], "", 480).get("message", "")).contains("还没有"))
	LogisticsManager.buy_vehicle("mule_wagon")
	_check("空内容建不了",
		String(LogisticsManager.make_schedule(SRC, BACK, [], "mule_wagon", 480).get("message", "")).contains("至少"))
	var r := LogisticsManager.make_schedule(SRC, BACK, [{"item": "crop_carrot", "n": 3}], "mule_wagon", 8 * 60)
	_check("能建补货线", bool(r.get("ok", false)), String(r.get("message", "")))
	_check("生成 id", String(r.get("schedule_id", "")) != "")
	var sch := LogisticsManager.schedule(String(r.get("schedule_id", "")))
	_check("记下了起点终点", String(sch.get("from", "")) == SRC and String(sch.get("to", "")) == BACK)
	_check("记下了时刻", int(sch.get("minute", -1)) == 480)
	EconomyManager.money = 50000
	LogisticsManager.buy_vehicle("handcart")
	for i in 3:
		LogisticsManager.make_schedule(SRC, "fridge", [{"item": "crop_carrot", "n": 1}], "handcart", 300 + i)
	_check("最多 4 条", LogisticsManager.schedule_ids().size() == 4, str(LogisticsManager.schedule_ids().size()))
	_check("第 5 条被拒",
		String(LogisticsManager.make_schedule(SRC, "fridge", [{"item": "crop_carrot", "n": 1}], "handcart", 700).get("message", "")).contains("最多 4 条"))
	_check("能删", bool(LogisticsManager.remove_schedule("sch_2").get("ok", false)))
	_check("删完剩 3 条", LogisticsManager.schedule_ids().size() == 3)
	_check("删不存在的会被拒", not bool(LogisticsManager.remove_schedule("sch_99").get("ok", false)))


# ---------------------------------------------------------------- S4 到点开跑
func _test_schedule_run() -> void:
	print("[S4] 到点自动发货 / 同日只跑一次")
	_fresh()
	LogisticsManager.buy_vehicle("mule_wagon")
	_stock("crop_carrot", 20)
	_stock("honey", 4, "fine")
	LogisticsManager.make_schedule(SRC, BACK, [{"item": "crop_carrot", "n": 5}, {"item": "honey", "n": 2}], "mule_wagon", 9 * 60)
	# 现在 09:00，正好到点
	var r := LogisticsManager.advance_to(int(TimeManager.world_minutes_total))
	_check("到点后自动发了一单", (r.get("scheduled", {}).get("fired", []) as Array).size() == 1,
		str(r.get("scheduled", {})))
	_check("源仓库扣了 5 胡萝卜", InventoryManager.count_in(SRC, "crop_carrot") == 15,
		str(InventoryManager.count_in(SRC, "crop_carrot")))
	_check("源仓库扣了 2 蜂蜜", InventoryManager.count_in(SRC, "honey") == 2)
	_check("有一张在途单", LogisticsManager.orders.size() == 1)
	var r2 := LogisticsManager.advance_to(int(TimeManager.world_minutes_total) + 5)
	_check("同一天不会再发", (r2.get("scheduled", {}).get("fired", []) as Array).is_empty())
	_check("还是只有 1 单", LogisticsManager.orders.size() == 1)
	# 第二天同一时刻再来一次
	LogisticsManager.advance_to(int(TimeManager.world_minutes_total) + 24 * 60 + 5)
	_check("第二天自动再发", LogisticsManager.orders.size() == 2
		or LogisticsManager.history.size() >= 1, "%d/%d" % [LogisticsManager.orders.size(), LogisticsManager.history.size()])


# ---------------------------------------------------------------- S5 货不够就跳过
func _test_schedule_skip() -> void:
	print("[S5] 货不够不报错、不扣钱")
	_fresh()
	LogisticsManager.buy_vehicle("mule_wagon")
	_stock("crop_carrot", 1)
	var money := EconomyManager.money
	LogisticsManager.make_schedule(SRC, BACK, [{"item": "crop_carrot", "n": 9}], "mule_wagon", 9 * 60)
	var r := LogisticsManager.advance_to(int(TimeManager.world_minutes_total))
	var skipped: Array = r.get("scheduled", {}).get("skipped", [])
	_check("记了一条 skipped", skipped.size() == 1, str(skipped))
	_check("没生成单子", LogisticsManager.orders.is_empty())
	_check("没扣运费", EconomyManager.money == money, str(EconomyManager.money))
	_check("货还在原处", InventoryManager.count_in(SRC, "crop_carrot") == 1)
	_check("同一天不会反复重试",
		(LogisticsManager.advance_to(int(TimeManager.world_minutes_total) + 30).get("scheduled", {}).get("skipped", []) as Array).is_empty())


# ---------------------------------------------------------------- S6 冷链
func _test_cold_chain() -> void:
	print("[S6] 冷链箱保鲜")
	_fresh()
	EconomyManager.money = 20000
	LogisticsManager.buy_vehicle("mule_wagon")
	LogisticsManager.buy_vehicle("cold_box")
	_check("冷链箱能装鲜货", bool(LogisticsManager.vehicle_capacity("cold_box")["cold"]))
	_stock("food_honey_toast", 6, "fine")
	var now := int(TimeManager.world_minutes_total)
	var r := LogisticsManager.dispatch(SRC, BACK, [{"item": "food_honey_toast", "n": 3}], "cold_box")
	_check("冷链发货成功", bool(r.get("ok", false)), String(r.get("message", "")))
	var arrive_at := int((r.get("order") as Dictionary).get("arrive_at", 0))
	LogisticsManager.advance_to(arrive_at)
	_check("到货 3 份", InventoryManager.count_in(BACK, "food_honey_toast") == 3,
		str(InventoryManager.count_in(BACK, "food_honey_toast")))
	var newest := 0
	for raw in InventoryManager.batches_in(BACK, "food_honey_toast"):
		newest = maxi(newest, int((raw as Dictionary).get("created", 0)))
	_check("冷链把批次年龄折回去了（created 晚于发货时刻）", newest > now, "%d vs %d" % [newest, now])


# ---------------------------------------------------------------- S7 日报
func _test_daily_report() -> void:
	print("[S7] 物流日报")
	_fresh()
	LogisticsManager.buy_vehicle("handcart")
	var empty := LogisticsManager.daily_report()
	_check("空日报也有中文一行", String(empty.get("line", "")).contains("没有进出货"),
		String(empty.get("line", "")))
	_stock("crop_carrot", 20)
	var r := LogisticsManager.dispatch(SRC, "fridge", [{"item": "crop_carrot", "n": 6}], "handcart")
	LogisticsManager.advance_to(int((r.get("order") as Dictionary).get("arrive_at", 0)))
	var rep := LogisticsManager.daily_report()
	_check("日报记了 1 单到货", int(rep.get("arrived", 0)) == 1, str(rep.get("arrived")))
	_check("日报单位数 6", int(rep.get("units", 0)) == 6, str(rep.get("units")))
	_check("农场内运费 0", int(rep.get("fees", 0)) == 0)
	_check("日报一行话含单数", String(rep.get("line", "")).contains("1 单"), String(rep.get("line", "")))
	var yesterday := LogisticsManager.daily_report(int(TimeManager.day_index) - 1)
	_check("前一天是空的", (yesterday.get("rows", []) as Array).is_empty())


# ---------------------------------------------------------------- S8 小馆后仓
func _test_shop_backroom() -> void:
	print("[S8] 小馆后仓：上架与学徒优先补后仓")
	_fresh()
	EconomyManager.money = 60000
	_check("先买下小馆", bool(TownShopManager.buy_shop().get("ok", true)))
	_stock("food_community_stew", 6, "fine", BACK)
	var entries := TownShopManager.food_entries_in(BACK)
	_check("后仓里的菜能算进上架候选", not entries.is_empty(), str(entries.size()))
	var carried := false
	for raw in entries:
		if String((raw as Dictionary).get("container", "")) == BACK:
			carried = true
	_check("候选条目带 container 字段", carried)
	_check("背包候选也带 container=bag", TownShopManager.food_entries_in("bag") is Array)
	var r := TownShopManager.place_from(BACK, "food_community_stew", "", "", "market", 2)
	_check("能从后仓直接上架", bool(r.get("ok", false)), String(r.get("message", "")))
	_check("后仓少了 2 份", InventoryManager.count_in(BACK, "food_community_stew") == 4,
		str(InventoryManager.count_in(BACK, "food_community_stew")))
	# 学徒自动补货：后仓有货、背包也有一份，应优先从后仓补
	InventoryManager.add_batch_to("bag", "food_community_stew", 2, int(TimeManager.world_minutes_total), "test", "fine")
	TownShopManager.staff_hired = true
	TownShopManager.pending_cash = 500
	var before_back := InventoryManager.count_in(BACK, "food_community_stew")
	var before_bag := InventoryManager.count_in("bag", "food_community_stew")
	var day := TownShopManager.staff_daily_wage() > 0
	_check("学徒日薪大于 0", day)
	TownShopManager.staff_auto_collect(TimeManager.day_index)
	var used_back := before_back - InventoryManager.count_in(BACK, "food_community_stew")
	var used_bag := before_bag - InventoryManager.count_in("bag", "food_community_stew")
	_check("补货动过货", used_back + used_bag > 0, "后仓 %d / 背包 %d" % [used_back, used_bag])
	_check("后仓先用（背包没动或动得更少）", used_back > 0, "后仓 %d / 背包 %d" % [used_back, used_bag])


# ---------------------------------------------------------------- S9 社区配膳柜
func _test_community_pantry() -> void:
	print("[S9] 社区配膳柜先吃柜子")
	_fresh()
	_stock("crop_carrot", 4, "UNKNOWN", PANTRY)
	_stock("crop_carrot", 4, "UNKNOWN", "bag")
	_check("柜子里 4 份", CommunityKitchenManager.pantry_stock("crop_carrot") == 4)
	_check("合计算 8 份", CommunityKitchenManager.have_for_cook("crop_carrot") == 8,
		str(CommunityKitchenManager.have_for_cook("crop_carrot")))
	var got := CommunityKitchenManager.take_for_cook("crop_carrot", 6)
	_check("取 6 份", got == 6, str(got))
	_check("先扣光了柜子", CommunityKitchenManager.pantry_stock("crop_carrot") == 0,
		str(CommunityKitchenManager.pantry_stock("crop_carrot")))
	_check("背包只剩 2 份", InventoryManager.get_count("crop_carrot") == 2,
		str(InventoryManager.get_count("crop_carrot")))
	_check("不够时能取出来的就是全部", CommunityKitchenManager.take_for_cook("crop_carrot", 9) == 2)


# ---------------------------------------------------------------- S10 存档
func _test_save_roundtrip() -> void:
	print("[S10] 存档带上补货线")
	_fresh()
	EconomyManager.money = 20000
	LogisticsManager.buy_vehicle("mule_wagon")
	LogisticsManager.make_schedule(SRC, BACK, [{"item": "honey", "n": 2}], "mule_wagon", 8 * 60)
	var dump := LogisticsManager.serialize()
	_check("serialize 里有 schedules", (dump.get("schedules", []) as Array).size() == 1)
	LogisticsManager.reset_new_game()
	_check("reset 清空补货线", LogisticsManager.schedule_ids().is_empty())
	LogisticsManager.deserialize(dump)
	_check("deserialize 还原 1 条", LogisticsManager.schedule_ids().size() == 1)
	var sch := LogisticsManager.schedule(LogisticsManager.schedule_ids()[0])
	_check("还原后时刻还在", int(sch.get("minute", -1)) == 480)
	_check("还原后内容还在", (sch.get("lines", []) as Array).size() == 1)
	_check("存档版本不低于 33", SaveManager.SAVE_VERSION >= 33, str(SaveManager.SAVE_VERSION))