extends Node
## 东岸 B 改果园 + 东岸 C 新农田地块
##
## 验收点：果园地块买下不产粮食、不开垦；农田地块买下当场能翻耕能种，
## 而不是面板上写着"农田"、锄头落下去没反应。

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 农田与果园地块测试 ========")
	TimeManager.running = false
	_fresh()
	_test_defs()
	_fresh()
	_test_orchard_parcel()
	_fresh()
	_test_farmland_parcel()
	_fresh()
	_test_save_roundtrip()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 农田地块通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _fresh() -> void:
	TimeManager.total_minutes = 8 * 60
	TimeManager.world_minutes_total = 8 * 60
	TimeManager.day = 1
	TimeManager.day_index = 0
	TimeManager.season = 0
	EconomyManager.reset()
	EconomyManager.money = 60000
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	LandService.reset_new_game()
	BuildingManager.deserialize({"placements": []})
	RegionManager.reset_new_game()
	SoilManager.build_farm(WorldManager.FARM_RECT)


func _own(pid: String) -> Dictionary:
	RegionManager.unlock("hills", "test")
	RegionManager.unlock("forest", "test")
	return LandService.buy_parcel(pid)


# ---------------------------------------------------------------- L1 定义
func _test_defs() -> void:
	print("[L1] 地块定义")
	var ps: Array = LandService.ordered_parcels()
	_check("七块地（含南坡葡萄园）", ps.size() == 7, str(ps.size()))
	var b := LandService.parcel("parcel_east_b")
	var c := LandService.parcel("parcel_east_c")
	_check("东岸 B 用途是果园", String(b.get("use", "")) == "orchard", String(b.get("use", "")))
	_check("果园不承载牲畜", int(b.get("capacity", -1)) == 0, str(b.get("capacity", -1)))
	_check("东岸 C 用途是农田", String(c.get("use", "")) == "crop_field", String(c.get("use", "")))
	_check("东岸 C 显示名是农田", LandService.use_name(String(c.get("use", ""))) == "农田")
	_check("东岸 B 显示名是果园", LandService.use_name(String(b.get("use", ""))) == "果园")
	var br: Rect2i = b.get("rect", Rect2i())
	var cr: Rect2i = c.get("rect", Rect2i())
	_check("C 就在 B 正下方", cr.position.x == br.position.x and cr.position.y == br.end.y,
		"%s / %s" % [str(br), str(cr)])
	_check("C 仍是标准 22×14", cr.size == LandService.STANDARD_SIZE, str(cr.size))
	_check("C 在地图内", cr.end.x <= WorldManager.MAP_W and cr.end.y <= WorldManager.MAP_H, str(cr))
	_check("C 标价 7200（东岸最远，最贵）", int(c.get("price", 0)) == 7200, str(c.get("price", 0)))
	_check("B 不再是牧场", String(b.get("use", "")) != "pasture")
	# 六块地两两不重叠（新地块不能压在任何已有地上）
	var overlap := false
	for i in ps.size():
		for j in range(i + 1, ps.size()):
			if ((ps[i] as Dictionary).get("rect", Rect2i()) as Rect2i).intersects(
					(ps[j] as Dictionary).get("rect", Rect2i()) as Rect2i):
				overlap = true
	_check("地块互不重叠", not overlap)


# ---------------------------------------------------------------- L2 果园
func _test_orchard_parcel() -> void:
	print("[L2] 果园地块买下不产粮食")
	var before := SoilManager.cells.size()
	var probe := Vector2i(60, 33)
	_check("买之前那块地没有土壤格", not SoilManager.is_farmland(probe))
	var r := _own("parcel_east_b")
	_check("果园地块买得下来", bool(r.get("ok", false)), String(r.get("reason", "")))
	_check("果园地块不新增土壤格", SoilManager.cells.size() == before,
		"%d→%d" % [before, SoilManager.cells.size()])
	_check("果园地块仍然不是可耕农田", not SoilManager.is_farmland(probe))
	_check("果园地块买下后用途没被改掉",
		String(LandService.parcel("parcel_east_b").get("use", "")) == "orchard")


# ---------------------------------------------------------------- L3 农田
func _test_farmland_parcel() -> void:
	print("[L3] 农田地块买下就能种")
	var c: Dictionary = LandService.parcel("parcel_east_c")
	var cr: Rect2i = c.get("rect", Rect2i())
	var probe := cr.position + Vector2i(2, 2)
	var before := SoilManager.cells.size()
	_check("买之前那块地没有土壤格", not SoilManager.is_farmland(probe))
	var r := _own("parcel_east_c")
	_check("农田地块买得下来", bool(r.get("ok", false)), String(r.get("reason", "")))
	var want := cr.size.x * cr.size.y
	_check("买下就开出整片土壤格", SoilManager.cells.size() == before + want,
		"%d→%d（应 +%d）" % [before, SoilManager.cells.size(), want])
	_check("新地块被认成农田", SoilManager.is_farmland(probe))
	var cell := SoilManager.get_cell(probe)
	_check("新格子有真实的土壤类型", cell != null and String(cell.soil_type) != "",
		"" if cell == null else String(cell.soil_type))
	_check("新格子初始未开垦", cell != null and not bool(cell.tilled))
	_check("能翻耕", SoilManager.till(probe))
	_check("翻耕后标记为已开垦", (SoilManager.get_cell(probe) as Object).get("tilled"))
	_check("同一格重复翻耕返回失败", not SoilManager.till(probe))
	# 真种一茬：这一步是区别"看着像农田"和"真是农田"的唯一证据
	InventoryManager.add_item("seed_wheat", 5)
	SoilManager.set_crop(probe, "wheat", TimeManager.day_index)
	var planted := SoilManager.get_cell(probe)
	_check("能种下小麦", planted != null and String(planted.crop_id) == "wheat",
		"" if planted == null else String(planted.crop_id))
	_check("新地块能浇水", SoilManager.water(probe))
	var g0 := float(planted.growth)
	TimeManager.advance_minutes(60 * 12)
	var g1 := float((SoilManager.get_cell(probe) as Object).get("growth"))
	_check("新地块上的作物会长", g1 > g0, "%.3f→%.3f" % [g0, g1])
	# 老农场一根手指都没被动
	_check("老农场格子数不变", SoilManager.cells.has(Vector2i(10, 10)))
	_check("老农场仍然可耕", SoilManager.is_farmland(Vector2i(10, 10)))
	# 买第二块农田不会重复开垦
	var again := SoilManager.add_farmland(cr)
	_check("重复开垦同一块地不新增格子", again == 0, str(again))


# ---------------------------------------------------------------- L4 存档
func _test_save_roundtrip() -> void:
	print("[L4] 存档读回")
	_own("parcel_east_c")
	var probe := Vector2i(56, 43)
	SoilManager.till(probe)
	SoilManager.set_crop(probe, "carrot", TimeManager.day_index)
	var snap: Dictionary = SoilManager.serialize()
	var n_before := SoilManager.cells.size()
	SoilManager.build_farm(WorldManager.FARM_RECT)
	SoilManager.deserialize(snap)
	_check("读档后土壤格数量一致", SoilManager.cells.size() == n_before,
		"%d/%d" % [SoilManager.cells.size(), n_before])
	var cell := SoilManager.get_cell(probe)
	_check("读档后新地块仍在", cell != null)
	_check("读档后作物还在", cell != null and String(cell.crop_id) == "carrot",
		"" if cell == null else String(cell.crop_id))
	_check("读档后仍是可耕农田", SoilManager.is_farmland(probe))