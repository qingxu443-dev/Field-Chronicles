extends Node
## P1/P2 垂直切片：Parcel 尺寸/购买/建筑落位 + 羊群/羊毛 + 存读档。
## 运行：godot --headless --path <project> res://tests/test_land_livestock.tscn

const SLOT := 3
var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 土地与羊群测试（P1/P2）========")
	TimeManager.running = false
	SaveManager.start_new_game()
	TimeManager.day_index = 1
	_test_layout()
	_test_purchase()
	_test_land_build_gate()
	_test_sheep_cycle()
	_test_save_roundtrip()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 土地与羊群通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _test_layout() -> void:
	lines.append("[P1] 地块尺寸与边界")
	var ps := LandService.ordered_parcels()
	_check("七块地（老农场 + 东岸 A/B/C + 南坡 A/B + 南坡葡萄园）", ps.size() == 7, str(ps.size()))
	var ok_size := true
	for raw in ps:
		var r: Rect2i = (raw as Dictionary).get("rect", Rect2i())
		# v1.47.0 起除了 22×14 的标准农田，还允许葡萄园这种小地块（12×8）
		if r.size != LandService.STANDARD_SIZE and String((raw as Dictionary).get("use", "")) != "vineyard":
			ok_size = false
	_check("标准农田 22×14、葡萄园 12×8", ok_size)
	var ok_map := true
	for raw in ps:
		var r: Rect2i = (raw as Dictionary).get("rect", Rect2i())
		if r.position.x < 0 or r.position.y < 0 or r.end.x > WorldManager.MAP_W or r.end.y > WorldManager.MAP_H:
			ok_map = false
	_check("都在 80×60 地图内", ok_map, "%d×%d" % [WorldManager.MAP_W, WorldManager.MAP_H])
	var overlap := false
	for i in ps.size():
		for j in range(i + 1, ps.size()):
			var a: Rect2i = (ps[i] as Dictionary).get("rect", Rect2i())
			var b: Rect2i = (ps[j] as Dictionary).get("rect", Rect2i())
			if a.intersects(b):
				overlap = true
	_check("地块互不重叠", not overlap)
	_check("新游戏只有老农场已拥有", LandService.owned_parcels().size() == 1)


func _test_purchase() -> void:
	lines.append("[P1] 购买事务")
	EconomyManager.money = 9000
	var before := EconomyManager.money
	var price := int(LandService.parcel("parcel_east_a").get("price", 0))
	var locked := LandService.buy_parcel("parcel_east_a")
	_check("区域未解锁不能买", String(locked.get("reason", "")) == "region_locked")
	_check("失败不扣款", EconomyManager.money == before)
	RegionManager.discovered["hills"] = true
	var r := LandService.buy_parcel("parcel_east_a", "land-req-1")
	_check("解锁后买地成功", bool(r.get("ok", false)), String(r.get("reason", "")))
	_check("扣地价 %d" % price, EconomyManager.money == before - price, "%d" % EconomyManager.money)
	_check("产权登记", bool(LandService.parcel("parcel_east_a").get("owned", false)))
	_check("经营区归组", String(LandService.parcel("parcel_east_a").get("estate", "")) == "estate_east")
	var after := EconomyManager.money
	var again := LandService.buy_parcel("parcel_east_a", "land-req-1")
	_check("重复请求返回原结果", bool(again.get("ok", false)))
	_check("重复请求不二次扣款", EconomyManager.money == after)
	var third := LandService.buy_parcel("parcel_east_a")
	_check("已有地块拒绝", String(third.get("reason", "")) == "already_owned")


func _test_land_build_gate() -> void:
	lines.append("[P1] 建筑落位土地门")
	var unowned := BuildingManager.can_place_building("pig_pen", Vector2i(57, 31))
	_check("未买地块不能落位", not bool(unowned.get("ok", false)), String(unowned.get("reason", "")))
	var owned := BuildingManager.can_place_building("sheep_pen", Vector2i(57, 14))
	_check("已买地块可落羊舍", bool(owned.get("ok", false)), String(owned.get("reason", "")))


func _test_sheep_cycle() -> void:
	lines.append("[P2] 羊群与羊毛")
	EconomyManager.money = 5000
	var built := BuildingManager.place_building("sheep_pen", Vector2i(57, 14))
	_check("羊舍建成", bool(built.get("ok", false)), String(built.get("message", "")))
	var h := AnimalManager.housing_status("sheep")
	_check("羊舍容量 10", int(h.get("capacity", 0)) == 10 and bool(h.get("built", false)))
	var first := AnimalManager.buy("sheep")
	_check("买第一只羊", bool(first.get("ok", false)), String(first.get("reason", "")))
	var a: Dictionary = AnimalManager.animals[0]
	_check("羊归属东岸 A", String(a.get("parcel_id", "")) == "parcel_east_a", String(a.get("parcel_id", "")))
	for _i in range(9):
		AnimalManager.buy("sheep")
	_check("羊舍住满 10 只", AnimalManager.count_of_in("sheep", "parcel_east_a") == 10)
	_check("第 11 只被容量拒绝", String(AnimalManager.buy("sheep").get("reason", "")) == "housing_full")
	InventoryManager.add_item("crop_wheat", 10)
	a["last_fed_day"] = 0
	var fed := AnimalManager.feed(String(a.get("id", "")))
	_check("直接喂小麦", bool(fed.get("ok", false)), String(fed.get("reason", "")))
	_check("小麦扣 2", InventoryManager.get_count("crop_wheat") == 8, str(InventoryManager.get_count("crop_wheat")))
	# 第二天喂过一次，第三天早上剪毛
	TimeManager.day_index = 2
	for raw in AnimalManager.animals:
		(raw as Dictionary)["last_fed_day"] = 2
		(raw as Dictionary)["last_water_day"] = 2
		(raw as Dictionary)["water"] = 100
		(raw as Dictionary)["cleanliness"] = 80
	TimeManager.day_index = 3
	TimeManager.day_started.emit(3)
	var pending := int(a.get("pending", 0))
	_check("羊产羊毛", pending > 0, str(pending))
	var wool_before := InventoryManager.get_count("wool")
	var col := AnimalManager.collect(String(a.get("id", "")))
	_check("收羊毛成功", bool(col.get("ok", false)), String(col.get("reason", "")))
	_check("羊毛进背包", InventoryManager.get_count("wool") > wool_before)


func _test_save_roundtrip() -> void:
	lines.append("[P2] 存读档")
	var sv := SaveManager.save_game(SLOT, true)
	_check("存档成功", bool(sv.get("ok", false)), String(sv.get("message", "")))
	LandService.reset_new_game()
	AnimalManager.reset_new_game()
	BuildingManager.clear_all(true)
	var ld := SaveManager.load_game(SLOT)
	_check("读档成功", bool(ld.get("ok", false)), String(ld.get("message", "")))
	_check("地块产权恢复", bool(LandService.parcel("parcel_east_a").get("owned", false)))
	_check("羊舍恢复", BuildingManager.is_placed("sheep_pen"))
	_check("羊群恢复", AnimalManager.count_of_in("sheep", "parcel_east_a") == 10,
		str(AnimalManager.count_of_in("sheep", "parcel_east_a")))
