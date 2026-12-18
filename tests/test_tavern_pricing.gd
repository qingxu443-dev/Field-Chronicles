extends Node
## 酒馆定价（v1.51.0）：三档定价的售价/客流乘数、品质与瓶陈如何影响单价、结算金额对得上
## 运行：godot --headless --path <project> res://tests/test_tavern_pricing.tscn

var passed := 0
var failed := 0
var lines: Array = []

const WINES := ["wine_white_village", "wine_red_village", "wine_red_reserve",
	"wine_rose", "wine_ice", "mead_honey"]


func _ready() -> void:
	print("======== 沃野纪事 酒馆定价测试 ========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	SaveManager.suppress_auto_save = true
	_test_tiers()
	_test_price_scaling()
	_test_quality()
	_test_aging()
	_test_traffic()
	_test_revenue_math()
	_test_cup_price()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 酒馆定价通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _fresh() -> void:
	TavernManager.reset_new_game()
	for item in WINES:
		for cid in ["bag", "warehouse"]:
			var n := InventoryManager.count_in(cid, item)
			if n > 0:
				InventoryManager.remove_from(cid, item, n)
	EconomyManager.money = 100000
	TimeManager.day_index = 40
	TimeManager.world_minutes_total = TimeManager.day_index * 1440
	if WeatherManager != null:
		WeatherManager.weather = 0
	TavernManager.buy_house()
	TavernManager.decorate()


func _test_tiers() -> void:
	_fresh()
	_check("三档齐全", TavernManager.tier_def("budget").size() > 0
		and TavernManager.tier_def("market").size() > 0 and TavernManager.tier_def("premium").size() > 0)
	_check("实惠 0.88", absf(float(TavernManager.tier_def("budget").get("price_mult", 0)) - 0.88) < 0.001)
	_check("精品 1.18", absf(float(TavernManager.tier_def("premium").get("price_mult", 0)) - 1.18) < 0.001)
	_check("实惠客流 1.25", absf(float(TavernManager.tier_def("budget").get("traffic_mult", 0)) - 1.25) < 0.001)
	_check("精品客流 0.78", absf(float(TavernManager.tier_def("premium").get("traffic_mult", 0)) - 0.78) < 0.001)
	_check("默认市价", TavernManager.current_tier() == "market")
	var bad := TavernManager.set_tier("nope")
	_check("未知档拒绝", not bool(bad.get("ok", true)))
	var ok := TavernManager.set_tier("premium")
	_check("切到精品", bool(ok.get("ok", false)) and TavernManager.current_tier() == "premium")


func _test_price_scaling() -> void:
	_fresh()
	TavernManager.set_tier("market")
	var p_market := TavernManager.bottle_price("wine_red_village", "fine", 0)
	TavernManager.set_tier("budget")
	var p_budget := TavernManager.bottle_price("wine_red_village", "fine", 0)
	TavernManager.set_tier("premium")
	var p_premium := TavernManager.bottle_price("wine_red_village", "fine", 0)
	_check("市价低于精品", p_market < p_premium, "%d/%d" % [p_market, p_premium])
	_check("实惠低于市价", p_budget < p_market, "%d/%d" % [p_budget, p_market])
	_check("市价 = 基础价×品质×1.0", absi(p_market - int(round(128.0 * 1.0 * 1.0))) <= 1, str(p_market))


func _test_quality() -> void:
	_fresh()
	TavernManager.set_tier("market")
	var c := TavernManager.bottle_price("wine_white_village", "common", 0)
	var f := TavernManager.bottle_price("wine_white_village", "fine", 0)
	var p := TavernManager.bottle_price("wine_white_village", "perfect", 0)
	_check("品质越高越贵", c < f and f < p, "%d/%d/%d" % [c, f, p])
	_check("common 有折扣", c < 96, str(c))
	_check("perfect 有溢价", p > 96, str(p))


func _test_aging() -> void:
	_fresh()
	TavernManager.set_tier("market")
	# 时间推到第 240 天，保证三条 created 都不为负
	TimeManager.world_minutes_total = 240 * 1440
	var now := TimeManager.get_world_minutes_total()
	var young := TavernManager.bottle_price("wine_red_village", "fine", now)
	var ready := TavernManager.bottle_price("wine_red_village", "fine", now - 40 * 1440)
	var past := TavernManager.bottle_price("wine_red_village", "fine", now - 200 * 1440)
	_check("未到适饮最便宜", young < ready, "%d/%d" % [young, ready])
	_check("过窗口回落到 0.8", past < ready and past > young, "%d/%d/%d" % [young, ready, past])


func _test_traffic() -> void:
	_fresh()
	TavernManager.set_tier("market")
	var t_market := int(TavernManager.calc_traffic({"weather": 0}).get("guests", 0))
	TavernManager.set_tier("budget")
	var t_budget := int(TavernManager.calc_traffic({"weather": 0}).get("guests", 0))
	TavernManager.set_tier("premium")
	var t_premium := int(TavernManager.calc_traffic({"weather": 0}).get("guests", 0))
	_check("实惠客流最多", t_budget >= t_market and t_market >= t_premium,
		"%d/%d/%d" % [t_budget, t_market, t_premium])
	var rain := int(TavernManager.calc_traffic({"weather": 2}).get("guests", 0))
	var storm := int(TavernManager.calc_traffic({"weather": 3}).get("guests", 0))
	_check("雷雨比小雨更少", storm <= rain, "%d/%d" % [rain, storm])
	var fair := int(TavernManager.calc_traffic({"weather": 0, "fair": true}).get("guests", 0))
	_check("集市日客流更高", fair > t_premium, "%d/%d" % [fair, t_premium])


func _test_revenue_math() -> void:
	_fresh()
	TavernManager.set_tier("market")
	var created := TimeManager.get_world_minutes_total() - 30 * 1440
	InventoryManager.add_batch_to("bag", "wine_red_village", 4, created, "test", "fine")
	var bid := ""
	for raw in InventoryManager.batches_in("bag", "wine_red_village"):
		bid = String((raw as Dictionary).get("batch_id", ""))
	TavernManager.place_to_wall("bag", "wine_red_village", "fine", bid)
	var unit := TavernManager.bottle_price("wine_red_village", "fine", created)
	var res := TavernManager.settle_day(TimeManager.day_index)
	_check("结算有明细", (res.get("lines", []) as Array).size() > 0)
	var cups := int(res.get("cups_sold", 0))
	var expected := int(round(float(unit) * float(cups) / 6.0))
	_check("收入 = 瓶价 × 杯数 / 6", int(res.get("revenue", -1)) == expected,
		"%d vs %d" % [int(res.get("revenue", -1)), expected])
	var sum_lines := 0
	for raw in res.get("lines", []):
		sum_lines += int((raw as Dictionary).get("revenue", 0))
	_check("明细合计等于总额", sum_lines == int(res.get("revenue", -1)), "%d vs %d" % [sum_lines, int(res.get("revenue", -1))])
	_check("账本记录定价档", String(res.get("tier", "")) == "market")
	_check("单位瓶价与面板一致", int((res.get("lines", [])[0] as Dictionary).get("bottle_price", 0)) == unit)


func _test_cup_price() -> void:
	_fresh()
	TavernManager.set_tier("market")
	var bp := TavernManager.bottle_price("wine_white_village", "fine", 0)
	var cp := TavernManager.cup_price("wine_white_village", "fine", 0)
	_check("杯价约等于瓶价 / 6", absi(cp - int(round(float(bp) / 6.0))) <= 1, "%d/%d" % [bp, cp])
	_check("杯价至少 1 金", cp >= 1)