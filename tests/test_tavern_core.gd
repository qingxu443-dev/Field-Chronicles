extends Node
## 橡木塞酒馆（v1.51.0）：买房、装修、酒墙上架、酒窖、跨夜结算、收银台
## 运行：godot --headless --path <project> res://tests/test_tavern_core.tscn

var passed := 0
var failed := 0
var lines: Array = []

const WINES := ["wine_white_village", "wine_red_village", "wine_red_reserve",
	"wine_rose", "wine_ice", "mead_honey"]


func _ready() -> void:
	print("======== 沃野纪事 酒馆测试 ========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	SaveManager.suppress_auto_save = true
	_test_defs()
	_test_buy_house()
	_test_decorate()
	_test_wall_rules()
	_test_wall_capacity()
	_test_take_wall()
	_test_cellar()
	_test_settle()
	_test_stockout()
	_test_collect()
	_test_save()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 酒馆通过 %d / 失败 %d ========" % [passed, failed])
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
	TavernManager.reset_new_game()
	_clear(WINES)
	EconomyManager.money = 100000
	TimeManager.season = 1
	TimeManager.day_index = 30
	TimeManager.world_minutes_total = TimeManager.day_index * 1440
	if WeatherManager != null:
		WeatherManager.weather = 0


func _open_shop() -> void:
	TavernManager.buy_house()
	TavernManager.decorate()


func _give_wine(item: String = "wine_white_village", n: int = 12, quality: String = "fine",
		ago_days: int = 30) -> String:
	var created := TimeManager.get_world_minutes_total() - ago_days * 1440
	InventoryManager.add_batch_to("bag", item, n, created, "test", quality)
	var bid := ""
	for raw in InventoryManager.batches_in("bag", item):
		bid = String((raw as Dictionary).get("batch_id", ""))
	return bid


func _test_defs() -> void:
	_fresh()
	var cfg: Dictionary = TavernManager.cfg
	_check("数据表版本 4（v1.55 加议价段）", int(cfg.get("version", 0)) == 4, str(cfg.get("version")))
	_check("买屋 32000", TavernManager.house_price() == 32000, str(TavernManager.house_price()))
	_check("装修 6000", TavernManager.decor_price() == 6000, str(TavernManager.decor_price()))
	_check("酒墙 12 格", TavernManager.wall_slots() == 12)
	_check("每格 12 瓶", TavernManager.wall_capacity() == 12)
	_check("酒窖 24 格", TavernManager.cellar_slots() == 24)
	_check("一杯 1/6 瓶", int(cfg.get("pour_divisor", 0)) == 6)
	_check("三档定价", TavernManager.TIER_IDS.size() == 3)
	_check("六款酒都在清单", TavernManager.wine_ids().size() == 6, str(TavernManager.wine_ids()))
	_check("初始未买房", not TavernManager.is_owned())


func _test_buy_house() -> void:
	_fresh()
	EconomyManager.money = 1000
	var r := TavernManager.buy_house()
	_check("钱不够买不了", not bool(r.get("ok", true)), String(r.get("message", "")))
	_check("钱没被扣", EconomyManager.money == 1000)
	_check("仍是未购", not TavernManager.is_owned())
	EconomyManager.money = 50000
	var r2 := TavernManager.buy_house()
	_check("买屋成功", bool(r2.get("ok", false)), String(r2.get("message", "")))
	_check("扣 32000", EconomyManager.money == 18000, str(EconomyManager.money))
	_check("已购标记", TavernManager.is_owned())
	var r3 := TavernManager.buy_house()
	_check("重复买屋拒绝且不扣钱", not bool(r3.get("ok", true)) and EconomyManager.money == 18000)


func _test_decorate() -> void:
	_fresh()
	var r := TavernManager.decorate()
	_check("没买房不能装修", not bool(r.get("ok", true)))
	TavernManager.buy_house()
	EconomyManager.money = 100
	var r2 := TavernManager.decorate()
	_check("钱不够装修失败", not bool(r2.get("ok", true)))
	_check("装修标记未生效", not TavernManager.is_decorated())
	EconomyManager.money = 9000
	var r3 := TavernManager.decorate()
	_check("装修成功", bool(r3.get("ok", false)), String(r3.get("message", "")))
	_check("扣 6000", EconomyManager.money == 3000, str(EconomyManager.money))
	_check("可以开张", TavernManager.can_open())
	var r4 := TavernManager.decorate()
	_check("重复装修拒绝", not bool(r4.get("ok", true)))


func _test_wall_rules() -> void:
	_fresh()
	_give_wine()
	var r := TavernManager.place_to_wall("bag", "wine_white_village", "fine", "x")
	_check("没开张不能上架", not bool(r.get("ok", true)))
	_open_shop()
	var bad := TavernManager.place_to_wall("bag", "wine_base", "fine", "x")
	_check("非成品酒不能上墙", not bool(bad.get("ok", true)), String(bad.get("message", "")))
	var bid := ""
	for raw in InventoryManager.batches_in("bag", "wine_white_village"):
		bid = String((raw as Dictionary).get("batch_id", ""))
	var ok := TavernManager.place_to_wall("bag", "wine_white_village", "fine", bid)
	_check("上架成功", bool(ok.get("ok", false)), String(ok.get("message", "")))
	_check("酒墙 12 瓶", TavernManager.total_wall_bottles() == 12, str(TavernManager.total_wall_bottles()))
	_check("背包清零", InventoryManager.count_in("bag", "wine_white_village") == 0)
	_check("格内记酒款", String(TavernManager.wall_slot(0).get("item_id", "")) == "wine_white_village")
	_check("格内记品质", String(TavernManager.wall_slot(0).get("quality", "")) == "fine")
	var cups := TavernManager.slot_cups(TavernManager.wall_slot(0))
	_check("12 瓶 = 72 杯", cups == 72, str(cups))
	# 满格后再上另一种酒 → 换空格
	var bid2 := _give_wine("wine_red_village", 6, "good")
	var r2 := TavernManager.place_to_wall("bag", "wine_red_village", "good", bid2)
	_check("换款进另一格", bool(r2.get("ok", false)) and int(r2.get("slot", -1)) == 1,
		str(r2.get("slot", -1)))
	_check("酒款种类 2", TavernManager.wall_styles().size() == 2, str(TavernManager.wall_styles()))


func _test_wall_capacity() -> void:
	_fresh()
	_open_shop()
	var bid := _give_wine("wine_white_village", 20, "fine")
	var r := TavernManager.place_to_wall("bag", "wine_white_village", "fine", bid)
	_check("一格只收 12 瓶", int(r.get("count", 0)) == 12, str(r.get("count", 0)))
	_check("剩下 8 瓶还在背包", InventoryManager.count_in("bag", "wine_white_village") == 8)
	var r2 := TavernManager.place_to_wall("bag", "wine_white_village", "fine", bid)
	_check("同款进第 2 格", bool(r2.get("ok", false)) and int(r2.get("slot", -1)) == 1,
		str(r2.get("slot", -1)))


func _test_take_wall() -> void:
	_fresh()
	_open_shop()
	var bid := _give_wine("wine_rose", 12, "good")
	TavernManager.place_to_wall("bag", "wine_rose", "good", bid)
	var r := TavernManager.take_from_wall(0, 5)
	_check("取下 5 瓶", bool(r.get("ok", false)) and int(r.get("count", 0)) == 5)
	_check("背包回 5 瓶", InventoryManager.count_in("bag", "wine_rose") == 5)
	_check("酒墙剩 7 瓶", TavernManager.total_wall_bottles() == 7, str(TavernManager.total_wall_bottles()))
	var r2 := TavernManager.take_from_wall(5)
	_check("空格取不了", not bool(r2.get("ok", true)))


func _test_cellar() -> void:
	_fresh()
	_open_shop()
	var bid := _give_wine("wine_ice", 6, "prime")
	var r := TavernManager.place_to_cellar("bag", "wine_ice", "prime", bid)
	_check("存进酒窖", bool(r.get("ok", false)), String(r.get("message", "")))
	_check("酒窖 6 瓶", TavernManager.total_cellar_bottles() == 6)
	var up := TavernManager.cellar_to_wall(0)
	_check("酒窖上墙", bool(up.get("ok", false)))
	_check("酒墙 6 瓶", TavernManager.total_wall_bottles() == 6)
	_check("酒窖空了", TavernManager.total_cellar_bottles() == 0)
	var down := TavernManager.wall_to_cellar(0)
	_check("未开瓶可挪回酒窖", bool(down.get("ok", false)), String(down.get("message", "")))
	_check("回到酒窖 6 瓶", TavernManager.total_cellar_bottles() == 6)
	var take := TavernManager.take_from_cellar(0)
	_check("从酒窖取出", bool(take.get("ok", false)))
	_check("背包 6 瓶", InventoryManager.count_in("bag", "wine_ice") == 6)


func _test_settle() -> void:
	_fresh()
	_open_shop()
	var bid := _give_wine("wine_white_village", 12, "fine", 30)
	TavernManager.place_to_wall("bag", "wine_white_village", "fine", bid)
	var tr := TavernManager.calc_traffic({"weather": 0, "fair": false, "festival_id": ""})
	_check("有客流", int(tr.get("guests", 0)) >= 1, str(tr.get("guests", 0)))
	var before_cups := TavernManager.slot_cups(TavernManager.wall_slot(0))
	var res := TavernManager.settle_day(TimeManager.day_index)
	_check("结算成功", bool(res.get("ok", false)), String(res.get("reason", "")))
	_check("记了一位以上客人", int(res.get("guests", 0)) >= 1, str(res.get("guests", 0)))
	_check("卖了杯数", int(res.get("cups_sold", 0)) >= 1, str(res.get("cups_sold", 0)))
	_check("收入进收银台", TavernManager.pending_cash == int(res.get("revenue", 0)), str(TavernManager.pending_cash))
	_check("收入为正", TavernManager.pending_cash > 0, str(TavernManager.pending_cash))
	var after_cups := 0
	for s in TavernManager.wall:
		after_cups += TavernManager.slot_cups(s)
	# v1.53：商人整瓶买走的酒也占杯数（一瓶 = 6 杯），守恒要把这笔算进去
	var div0 := maxi(1, int(TavernManager.cfg.get("pour_divisor", 6)))
	var expect_cups := int(res.get("cups_sold", 0)) + int(res.get("merchant_bottles", 0)) * div0
	_check("杯数守恒（杯卖 + 商人整瓶 = 减少）", before_cups - after_cups == expect_cups,
		"%d-%d vs %d" % [before_cups, after_cups, expect_cups])
	_check("账本 1 条", TavernManager.ledger.size() == 1, str(TavernManager.ledger.size()))
	var again := TavernManager.settle_day(TimeManager.day_index)
	_check("同一天不重复结算", not bool(again.get("ok", true)) and String(again.get("reason", "")) == "already_settled")
	_check("重复结算不加钱", TavernManager.pending_cash == int(res.get("revenue", 0)))
	var nxt := TavernManager.settle_day(TimeManager.day_index + 1)
	_check("第二天还能结算", bool(nxt.get("ok", false)))
	_check("账本变 2 条", TavernManager.ledger.size() == 2)


func _test_stockout() -> void:
	_fresh()
	_open_shop()
	var bid := _give_wine("wine_rose", 1, "common")
	TavernManager.place_to_wall("bag", "wine_rose", "common", bid)
	var res := TavernManager.settle_day(TimeManager.day_index)
	_check("只有 6 杯时结算正常", bool(res.get("ok", false)))
	_check("杯数被库存卡住", int(res.get("cups_sold", 99)) <= 6, str(res.get("cups_sold", 99)))
	_check("记下断货", bool(res.get("stockout", false)))
	var empty := TavernManager.settle_day(TimeManager.day_index + 1)
	_check("没酒也返回空账", bool(empty.get("empty", false)))


func _test_collect() -> void:
	_fresh()
	_open_shop()
	var bid := _give_wine("wine_red_village", 12, "prime", 40)
	TavernManager.place_to_wall("bag", "wine_red_village", "prime", bid)
	TavernManager.settle_day(TimeManager.day_index)
	var amount := TavernManager.pending_cash
	EconomyManager.money = 500
	var r := TavernManager.collect_cash()
	_check("领取成功", bool(r.get("ok", false)), String(r.get("message", "")))
	_check("钱袋增加", EconomyManager.money == 500 + amount, str(EconomyManager.money))
	_check("收银台清零", TavernManager.pending_cash == 0)
	var r2 := TavernManager.collect_cash()
	_check("空收银台不能领", not bool(r2.get("ok", true)))


func _test_save() -> void:
	_fresh()
	_open_shop()
	var bid := _give_wine("wine_white_village", 12, "fine", 20)
	TavernManager.place_to_wall("bag", "wine_white_village", "fine", bid)
	TavernManager.set_tier("premium")
	TavernManager.buy_house()
	TavernManager.settle_day(TimeManager.day_index)
	var data := TavernManager.serialize()
	_check("存档带酒墙", (data.get("wall", []) as Array).size() == 12)
	_check("存档带酒窖", (data.get("cellar", []) as Array).size() == 24)
	_check("存档带定价档", String(data.get("tier", "")) == "premium")
	TavernManager.reset_new_game()
	_check("重置清空", TavernManager.total_wall_bottles() == 0)
	TavernManager.deserialize(data)
	_check("读档恢复酒墙", TavernManager.total_wall_bottles() > 0, str(TavernManager.total_wall_bottles()))
	_check("读档恢复待收", TavernManager.pending_cash > 0)
	_check("读档恢复开张", TavernManager.can_open())
	_check("读档恢复定价", TavernManager.current_tier() == "premium")
	_check("存档版本对齐常量", SaveManager.SAVE_VERSION >= 37, str(SaveManager.SAVE_VERSION))
	TavernManager.deserialize({})
	_check("旧档空块不炸", not TavernManager.can_open() and TavernManager.total_wall_bottles() == 0)