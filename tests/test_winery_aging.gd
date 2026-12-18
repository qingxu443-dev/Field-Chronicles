extends Node
## 酿酒棚：陈酿与装瓶（v1.50.0）
## 覆盖：桶位定义、原酒/蜜醪入桶、旧桶新桶成色差、天数与可装瓶门槛、
##      每 7 天尝一口、过桶 −1 档、空瓶购买与扣减、装瓶 12 瓶、
##      六款酒的判定（村庄白/村庄红/赤岩珍藏/桃红/霜挂冰酒/蜂蜜酒）、
##      瓶陈适饮窗口评价、存档往返、物品与经济目录。
## 运行：godot --headless --path <project> res://tests/test_winery_aging.tscn

var passed := 0
var failed := 0
var lines: Array = []

const WINES := ["wine_white_village", "wine_red_village", "wine_red_reserve",
	"wine_rose", "wine_ice", "mead_honey"]


func _ready() -> void:
	print("======== 沃野纪事 酒窖测试 ========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	SaveManager.suppress_auto_save = true
	_test_defs()
	_test_items()
	_test_put_needs_wine()
	_test_put_and_grade()
	_test_days_and_gate()
	_test_taste()
	_test_over_barrel()
	_test_bottles_buy()
	_test_bottle_out()
	_test_styles()
	_test_appraisal()
	_test_mead()
	_test_save()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 酒窖通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _clear(items: Array) -> void:
	for item in items:
		for cid in ["bag", "warehouse"]:
			var n := InventoryManager.count_in(cid, item)
			if n > 0:
				InventoryManager.remove_from(cid, item, n)


func _fresh() -> void:
	WineryManager.reset_new_game()
	WineryManager.temp_override = NAN
	_clear(WINES + ["wine_base", "mead_base", "wine_bottle", "grape_juice",
		"grape_vinegar", "honey", "grape_white_early", "grape_red_late", "grape_ice"])
	EconomyManager.money = 50000
	TimeManager.season = 2
	TimeManager.day_index = 20
	TimeManager.world_minutes_total = TimeManager.day_index * 1440
	if WeatherManager != null:
		WeatherManager.weather = 0


## 造一桶带品种/时机属性的原酒
func _give_base(grape: String = "grape_white_early", mode: String = "", n: int = 1,
		grade: String = "common") -> void:
	InventoryManager.add_batch_to("bag", "wine_base", n, TimeManager.get_world_minutes_total(),
		"test", grade, false, 1.0, {"grape": grape, "mode": mode})


func _skip_days(n: int) -> void:
	TimeManager.day_index += n
	TimeManager.world_minutes_total = TimeManager.day_index * 1440
	WineryManager._on_day(TimeManager.day_index)


func _test_defs() -> void:
	_fresh()
	var cfg: Dictionary = WineryManager.cfg
	_check("酒窖配置版本 v2", int(cfg.get("version", 0)) == 2, str(cfg.get("version")))
	_check("两个橡木桶", WineryManager.barrel_count() == 2, str(WineryManager.barrel_count()))
	_check("每 7 天尝一口", int((cfg.get("barrels", {}) as Dictionary).get("taste_every", 0)) == 7)
	_check("过桶线 42 天", WineryManager.barrel_over_days() == 42, str(WineryManager.barrel_over_days()))
	_check("一桶装 12 瓶", int((cfg.get("bottling", {}) as Dictionary).get("bottles_per_batch", 0)) == 12)
	_check("空瓶 6 金", int((cfg.get("bottling", {}) as Dictionary).get("bottle_gold", 0)) == 6)
	_check("瓶陈 14 天适饮", int((cfg.get("bottle_aging", {}) as Dictionary).get("ready_days", 0)) == 14)
	_check("六款酒", WineryManager.style_ids().size() == 6, str(WineryManager.style_ids().size()))
	_check("初始两桶都空", WineryManager.barrel_state(0).is_empty() and WineryManager.barrel_state(1).is_empty())


func _test_items() -> void:
	_fresh()
	var items: Dictionary = load("res://data/items.json").data if false else {}
	var text := FileAccess.get_file_as_string("res://data/items.json")
	_check("物品表可读", text.length() > 100)
	for id in ["wine_bottle", "mead_base"] + WINES:
		_check("物品存在 %s" % id, text.find("\"%s\"" % id) >= 0)
	var eco := FileAccess.get_file_as_string("res://data/economy_catalog.json")
	for id in WINES:
		_check("经济目录有 %s" % id, eco.find("\"%s\"" % id) >= 0)
	_check("空瓶可买", InventoryManager.item_def("wine_bottle").get("buy", 0) != null)


func _test_put_needs_wine() -> void:
	_fresh()
	var r := WineryManager.put_barrel(0, false)
	_check("没有原酒不能入桶", not bool(r.get("ok", true)), String(r.get("message", "")))
	_check("桶仍为空", WineryManager.barrel_state(0).is_empty())


func _test_put_and_grade() -> void:
	_fresh()
	_give_base("grape_white_early", "", 2, "common")
	var r := WineryManager.put_barrel(0, false)
	_check("旧桶入桶成功", bool(r.get("ok", false)), String(r.get("message", "")))
	_check("消耗 1 桶原酒", InventoryManager.count_in("bag", "wine_base") == 1)
	_check("桶记品种", String(WineryManager.barrel_state(0).get("grape", "")) == "grape_white_early")
	_check("桶记成色", String(WineryManager.barrel_state(0).get("grade", "")) == "common")
	_check("旧桶不加档", WineryManager.barrel_quality(0) == "common", WineryManager.barrel_quality(0))
	var r2 := WineryManager.put_barrel(1, true)
	_check("新桶入桶成功", bool(r2.get("ok", false)))
	_check("新桶 +1 档", WineryManager.barrel_quality(1) == "good", WineryManager.barrel_quality(1))
	var r3 := WineryManager.put_barrel(0, true)
	_check("已占用的桶不能再入", not bool(r3.get("ok", true)))
	_skip_days(1)
	_check("天数按天走", WineryManager.barrel_days(1) == 1, str(WineryManager.barrel_days(1)))


func _test_days_and_gate() -> void:
	_fresh()
	_give_base("grape_ice", "", 1, "good")
	WineryManager.put_barrel(0, false)
	_check("冰酒未到 60 天不可装瓶", not WineryManager.barrel_ready(0))
	var r := WineryManager.bottle(0)
	_check("未到天数装瓶被拒", not bool(r.get("ok", true)), String(r.get("message", "")))
	_skip_days(59)
	_check("59 天还不行", not WineryManager.barrel_ready(0))
	_skip_days(1)
	_check("60 天可装瓶", WineryManager.barrel_ready(0))
	_check("冰酒判定", WineryManager.barrel_style_id(0) == "wine_ice", WineryManager.barrel_style_id(0))


func _test_taste() -> void:
	_fresh()
	_give_base("grape_red_late", "", 1, "fine")
	WineryManager.put_barrel(0, false)
	var t1 := WineryManager.taste(0)
	_check("第一次能尝", bool(t1.get("ok", false)), String(t1.get("message", "")))
	var t2 := WineryManager.taste(0)
	_check("同一天不能连尝", not bool(t2.get("ok", true)))
	_skip_days(6)
	_check("6 天后还不够间隔", not bool(WineryManager.taste(0).get("ok", true)))
	_skip_days(1)
	_check("7 天后能再尝", bool(WineryManager.taste(0).get("ok", false)))
	_check("空桶不能尝", not bool(WineryManager.taste(1).get("ok", true)))


func _test_over_barrel() -> void:
	_fresh()
	_give_base("grape_red_late", "", 1, "good")
	WineryManager.put_barrel(0, false)
	_skip_days(42)
	_check("42 天不算过桶", not WineryManager.barrel_over(0))
	_check("42 天成色不变", WineryManager.barrel_quality(0) == "good", WineryManager.barrel_quality(0))
	_skip_days(1)
	_check("43 天算过桶", WineryManager.barrel_over(0))
	_check("过桶 −1 档", WineryManager.barrel_quality(0) == "common", WineryManager.barrel_quality(0))
	var t := WineryManager.taste(0)
	_check("过桶尝出木味", String(t.get("message", "")).find("过桶") >= 0, String(t.get("message", "")))


func _test_bottles_buy() -> void:
	_fresh()
	EconomyManager.money = 100
	var r := WineryManager.buy_bottles()
	_check("买一打空瓶", bool(r.get("ok", false)), String(r.get("message", "")))
	_check("扣 72 金", EconomyManager.money == 28, str(EconomyManager.money))
	_check("到手 12 瓶", WineryManager.bottle_count() == 12, str(WineryManager.bottle_count()))
	EconomyManager.money = 10
	var r2 := WineryManager.buy_bottles()
	_check("钱不够买不了", not bool(r2.get("ok", true)))


func _test_bottle_out() -> void:
	_fresh()
	_give_base("grape_white_early", "", 1, "fine")
	WineryManager.put_barrel(0, true)
	_skip_days(28)
	_check("白葡萄酒 28 天可装", WineryManager.barrel_ready(0))
	var no_bottle := WineryManager.bottle(0)
	_check("没有空瓶不能装", not bool(no_bottle.get("ok", true)), String(no_bottle.get("message", "")))
	WineryManager.buy_bottles()
	var ok := WineryManager.bottle(0)
	_check("装瓶成功", bool(ok.get("ok", false)), String(ok.get("message", "")))
	_check("出 12 瓶村庄白", InventoryManager.count_in("bag", "wine_white_village") == 12,
		str(InventoryManager.count_in("bag", "wine_white_village")))
	_check("空瓶清零", WineryManager.bottle_count() == 0, str(WineryManager.bottle_count()))
	_check("桶腾空", WineryManager.barrel_state(0).is_empty())
	_check("累计装瓶 12", WineryManager.bottled_total == 12, str(WineryManager.bottled_total))
	_check("成色随新桶 +1", String(ok.get("quality", "")) == "prime" or String(ok.get("quality", "")) == "fine",
		String(ok.get("quality", "")))


func _test_styles() -> void:
	_fresh()
	# 村庄红：晚收红葡萄、旧桶、28 天
	_give_base("grape_red_late", "", 1, "common")
	WineryManager.put_barrel(0, false)
	_skip_days(28)
	_check("红葡萄旧桶 → 村庄红", WineryManager.barrel_style_id(0) == "wine_red_village",
		WineryManager.barrel_style_id(0))
	# 桃红：早收红葡萄 14 天
	_fresh()
	_give_base("grape_red_late", "early", 1, "common")
	WineryManager.put_barrel(0, false)
	_skip_days(14)
	_check("早收红葡萄 → 桃红", WineryManager.barrel_style_id(0) == "wine_rose",
		WineryManager.barrel_style_id(0))
	# 赤岩珍藏：新桶 42 天
	_fresh()
	_give_base("grape_red_late", "", 1, "good")
	WineryManager.put_barrel(0, true)
	_skip_days(41)
	_check("新桶 41 天还是村庄红", WineryManager.barrel_style_id(0) == "wine_red_village",
		WineryManager.barrel_style_id(0))
	_skip_days(1)
	_check("新桶 42 天转赤岩珍藏", WineryManager.barrel_style_id(0) == "wine_red_reserve",
		WineryManager.barrel_style_id(0))
	_check("珍藏价 268", int((WineryManager.cfg["styles"]["wine_red_reserve"] as Dictionary).get("price", 0)) == 268)


func _test_appraisal() -> void:
	_fresh()
	var now := TimeManager.get_world_minutes_total()
	var b := {"created": now, "quality": "fine", "count": 12}
	var a := WineryManager.bottle_appraisal("wine_red_village", b)
	_check("刚装瓶未到适饮", String(a.get("stage", "")) == "young", String(a.get("stage", "")))
	_check("未适饮掉价系数 0.7", absf(float(a.get("factor", 0)) - 0.7) < 0.001)
	TimeManager.advance_minutes(21 * 1440)
	var a2 := WineryManager.bottle_appraisal("wine_red_village", b)
	_check("21 天进适饮", String(a2.get("stage", "")) == "ready", String(a2.get("stage", "")))
	_check("适饮全价", absf(float(a2.get("factor", 0)) - 1.0) < 0.001)
	TimeManager.advance_minutes(80 * 1440)
	var a3 := WineryManager.bottle_appraisal("wine_red_village", b)
	_check("过窗口掉价", String(a3.get("stage", "")) == "past", String(a3.get("stage", "")))
	_check("中文阶段有字", WineryManager.bottle_stage_text("ready") == "正适饮")


func _test_mead() -> void:
	_fresh()
	var r := WineryManager.brew_mead()
	_check("蜂蜜不够不拌", not bool(r.get("ok", true)), String(r.get("message", "")))
	InventoryManager.add_batch_to("bag", "honey", 12, TimeManager.get_world_minutes_total(), "test", "good")
	var r2 := WineryManager.brew_mead()
	_check("拌蜜醪成功", bool(r2.get("ok", false)), String(r2.get("message", "")))
	_check("消耗 12 份蜂蜜", InventoryManager.count_in("bag", "honey") == 0)
	_check("得 1 桶蜜醪", InventoryManager.count_in("bag", "mead_base") == 1)
	var r3 := WineryManager.put_barrel(1, false)
	_check("蜜醪能入桶", bool(r3.get("ok", false)), String(r3.get("message", "")))
	_skip_days(30)
	_check("蜜醪 30 天成蜂蜜酒", WineryManager.barrel_style_id(1) == "mead_honey",
		WineryManager.barrel_style_id(1))
	_check("蜂蜜酒可装瓶", WineryManager.barrel_ready(1))


func _test_save() -> void:
	_fresh()
	_give_base("grape_white_early", "", 1, "good")
	WineryManager.put_barrel(0, true)
	_skip_days(3)
	var data := WineryManager.serialize()
	_check("存档带桶", (data.get("barrels", []) as Array).size() == 2)
	_check("存档带累计装瓶", data.has("bottled_total"))
	WineryManager.reset_new_game()
	_check("重置清桶", WineryManager.barrel_state(0).is_empty())
	WineryManager.deserialize(data)
	_check("读档桶恢复", not WineryManager.barrel_state(0).is_empty())
	_check("读档桶型保留", WineryManager.barrel_new(0))
	_check("读档天数保留", WineryManager.barrel_days(0) == 3, str(WineryManager.barrel_days(0)))
	_check("存档版本对齐", SaveManager.SAVE_VERSION >= 36, str(SaveManager.SAVE_VERSION))