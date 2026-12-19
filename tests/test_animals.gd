extends Node
## P5 畜牧核心测试：购买/饲料/喂食/日产/收取/饥饿/出售/存档/迁移。
## 运行：godot --headless --path <project> res://tests/test_animals.tscn

var passed := 0
var failed := 0
var lines: Array = []
const SLOT := 3


func _ready() -> void:
	print("======== 沃野纪事 畜牧畜栏测试（P5）========")
	TimeManager.running = false
	SaveManager.start_new_game()
	TimeManager.day_index = 3
	BuildingManager.force_place("chicken_coop", Vector2i(16, 28))
	BuildingManager.force_place("cow_barn", Vector2i(10, 28))
	_test_data()
	_test_buy()
	_test_feed()
	_test_production()
	_test_hunger()
	_test_sell_guard()
	_test_save_roundtrip()
	_test_migration()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 畜牧畜栏通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _test_data() -> void:
	lines.append("[P5] 数据")
	_check("母鸡/奶牛都有定义", not AnimalManager.get_def("chicken").is_empty() and not AnimalManager.get_def("cow").is_empty())
	_check("饲料物品存在", InventoryManager.get_def("feed_grain").size() > 0)
	_check("鸡蛋/牛奶物品存在", InventoryManager.get_def("egg").size() > 0 and InventoryManager.get_def("milk").size() > 0)
	_check("初始畜栏为空", AnimalManager.animals.is_empty())


func _test_buy() -> void:
	lines.append("[P5] 购买")
	EconomyManager.money = 4000
	var before := EconomyManager.money
	var r := AnimalManager.buy("chicken")
	_check("买母鸡成功", bool(r.get("ok", false)), String(r.get("reason", "")))
	_check("扣款 120", EconomyManager.money == before - 120, "%d" % EconomyManager.money)
	_check("畜栏有 1 只", AnimalManager.animals.size() == 1)
	var c: Dictionary = AnimalManager.animals[0]
	_check("记录物种与精神", String(c.get("species", "")) == "chicken" and int(c.get("happiness", 0)) > 0)
	for _i in range(11):
		AnimalManager.buy("chicken")
	_check("鸡舍容量 12 只", AnimalManager.animals.size() == 12, "%d" % AnimalManager.animals.size())
	_check("鸡舍满拒绝", String(AnimalManager.buy("chicken").get("reason", "")) == "housing_full")
	EconomyManager.money = 0
	_check("牛棚空了但没钱拒绝", String(AnimalManager.buy("cow").get("reason", "")) == "no_money")
	# 请求去重：同 request_id 只买一只、只扣一次款
	AnimalManager.reset_new_game()
	EconomyManager.money = 1200
	var d1 := AnimalManager.buy("chicken", "buy-req-1")
	var d2 := AnimalManager.buy("chicken", "buy-req-1")
	_check("重复购买请求返回原结果", bool(d1.get("ok", false)) and bool(d2.get("ok", false)))
	_check("重复购买不增加数量", AnimalManager.animals.size() == 1, "%d" % AnimalManager.animals.size())
	_check("重复购买只扣一次款", EconomyManager.money == 1080, "%d" % EconomyManager.money)
	AnimalManager.animals[0]["last_fed_day"] = TimeManager.day_index


func _test_feed() -> void:
	lines.append("[P5] 喂食")
	var aid := String(AnimalManager.animals[0].get("id", ""))
	AnimalManager.animals[0]["last_fed_day"] = TimeManager.day_index - 1
	_check("没有饲料拒绝", String(AnimalManager.feed(aid).get("reason", "")) == "feed_short")
	var f := AnimalManager.buy_feed(2, "feed-buy-req-1")
	_check("买饲料成功", bool(f.get("ok", false)))
	_check("饲料进背包", InventoryManager.get_count("feed_grain") == 2)
	var money_after_feed := EconomyManager.money
	var f2 := AnimalManager.buy_feed(2, "feed-buy-req-1")
	_check("重复买饲料请求成功返回", bool(f2.get("ok", false)))
	_check("重复买饲料不增加数量", InventoryManager.get_count("feed_grain") == 2)
	_check("重复买饲料不重复扣款", EconomyManager.money == money_after_feed)
	var happy := int(AnimalManager.animals[0].get("happiness", 0))
	var r := AnimalManager.feed(aid, "feed-req-1")
	_check("喂食成功", bool(r.get("ok", false)), String(r.get("reason", "")))
	_check("饲料扣 1", InventoryManager.get_count("feed_grain") == 1)
	_check("精神提高", int(AnimalManager.animals[0].get("happiness", 0)) > happy)
	var r2 := AnimalManager.feed(aid, "feed-req-1")
	_check("重复喂食请求返回原结果", bool(r2.get("ok", false)))
	_check("重复喂食不重复扣料", InventoryManager.get_count("feed_grain") == 1)
	_check("当天重复喂拒绝", String(AnimalManager.feed(aid).get("reason", "")) == "already_fed")


func _test_production() -> void:
	lines.append("[P5] 次日产出")
	TimeManager.day_index += 1
	TimeManager.day_started.emit(TimeManager.day_index)
	var aid := String(AnimalManager.animals[0].get("id", ""))
	_check("次日有鸡蛋待收", int(AnimalManager.animals[0].get("pending", 0)) > 0)
	var before := InventoryManager.get_count("egg")
	var r := AnimalManager.collect(aid)
	_check("收取成功", bool(r.get("ok", false)), String(r.get("reason", "")))
	_check("鸡蛋进背包", InventoryManager.get_count("egg") > before)
	_check("收取后清零", int(AnimalManager.animals[0].get("pending", 0)) == 0)


func _test_hunger() -> void:
	lines.append("[P5] 饥饿")
	var aid := String(AnimalManager.animals[0].get("id", ""))
	AnimalManager.animals[0]["last_fed_day"] = TimeManager.day_index - 2
	var h := int(AnimalManager.animals[0].get("happiness", 0))
	TimeManager.day_index += 1
	TimeManager.day_started.emit(TimeManager.day_index)
	_check("饿一天掉精神", int(AnimalManager.animals[0].get("happiness", 0)) < h)
	_check("饿着不产蛋", int(AnimalManager.animals[0].get("pending", 0)) == 0)
	AnimalManager.animals[0]["happiness"] = 0
	_check("极饿状态显示停产", AnimalManager.status_text(aid).contains("停产"))


func _test_sell_guard() -> void:
	lines.append("[P5] 出售")
	var aid := String(AnimalManager.animals[0].get("id", ""))
	AnimalManager.animals[0]["pending"] = 2
	_check("有未收产物拒绝出售", String(AnimalManager.sell(aid).get("reason", "")) == "pending_uncollected")
	AnimalManager.animals[0]["pending"] = 0
	var before := EconomyManager.money
	var r := AnimalManager.sell(aid, "sell-req-1")
	_check("出售成功", bool(r.get("ok", false)), String(r.get("reason", "")))
	_check("回收 60 金", EconomyManager.money == before + 60)
	var r2 := AnimalManager.sell(aid, "sell-req-1")
	_check("重复出售请求返回原结果", bool(r2.get("ok", false)))
	_check("重复出售不重复收款", EconomyManager.money == before + 60)
	_check("畜栏清空", AnimalManager.animals.is_empty())


func _test_save_roundtrip() -> void:
	lines.append("[P5] 存档往返")
	EconomyManager.money = 1000
	AnimalManager.buy("cow")
	var aid := String(AnimalManager.animals[0].get("id", ""))
	AnimalManager.animals[0]["pending"] = 3
	var sv := SaveManager.save_game(SLOT, true)
	_check("存档成功", bool(sv.get("ok", false)), String(sv.get("message", "")))
	AnimalManager.reset_new_game()
	_check("重置清空", AnimalManager.animals.is_empty())
	var ld := SaveManager.load_game(SLOT)
	_check("读档成功", bool(ld.get("ok", false)), String(ld.get("message", "")))
	_check("动物恢复", AnimalManager.animals.size() == 1 and String(AnimalManager.animals[0].get("id", "")) == aid)
	_check("待收产物恢复", int(AnimalManager.animals[0].get("pending", 0)) == 3)


func _test_migration() -> void:
	lines.append("[P5] v19→v21 迁移")
	var old := {"version": 19, "calendar": {"day_index": 5}}
	var out := SaveManager.migrate(old)
	_check("版本升到最新 v%d" % SaveManager.SAVE_VERSION, int(out.get("version", 0)) == SaveManager.SAVE_VERSION)
	_check("迁移补畜栏块", out.has("animals"))
	_check("迁移为空畜栏", (out.get("animals", {}) as Dictionary).get("animals", []).is_empty())
