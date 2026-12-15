extends Node
## 作物扩展（KX-5）：17 种新田间作物的数据、多轮采收、季末行为
##
## 验收点：
## 1. 17 条定义齐全、字段合法（季节/天数/温度/yield/养分/art 索引），种子与果实物品自动成型；
## 2. 多轮采收真的能反复采，且有轮数上限——不是"成熟一次就消失"，也不是"一株割一整季"；
## 3. 季末：一年生枯萎清株，多年生香草留株休眠、采收轮数归零，非适宜季不生长；
## 4. 存档往返后 harvest_round 还在，不会读档后凭空多收一轮。

const NEW_IDS := ["onion", "cabbage", "bell_pepper", "cucumber", "zucchini", "pea",
	"green_bean", "beetroot", "garlic", "parsnip", "celery", "basil", "rosemary",
	"thyme", "mint", "parsley", "dill"]
const PERENNIAL := ["rosemary", "thyme", "mint", "parsley"]

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 作物扩展测试 ========")
	TimeManager.running = false
	_fresh()
	_test_defs()
	_fresh()
	_test_items()
	_fresh()
	_test_market()
	_fresh()
	_test_regrow()
	_fresh()
	_test_regrow_cap()
	_fresh()
	_test_single_still_clears()
	_fresh()
	_test_season_withers()
	_fresh()
	_test_season_dormant()
	_fresh()
	_test_save_roundtrip()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 作物扩展通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _fresh() -> void:
	TimeManager.day_index = 10
	TimeManager.day = 11
	TimeManager.season = 0
	TimeManager.total_minutes = 8 * 60
	TimeManager.world_minutes_total = 8 * 60
	EconomyManager.reset()
	EconomyManager.money = 20000
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	LandService.reset_new_game()
	RegionManager.reset_new_game()
	SoilManager.cells.clear()
	BreedingManager.reset_new_game()
	# 本套只测作物本身：直接铺一块农田，不重复走"买地→开垦"（那条链由
	# 土地/果园套守）。重复买地会因为 add_farmland 返回 0 被判成开垦失败。
	SoilManager.build_farm(Rect2i(9, 30, 22, 14))
	# 每帧重建物品表，保证读的是最新 crops.json
	InventoryManager._build_item_defs()


## 挑一块空地（南坡 A 内）
func _free_cell() -> Vector2i:
	for y in range(30, 44):
		for x in range(9, 31):
			var c := Vector2i(x, y)
			var sc = SoilManager.get_cell(c)
			if sc != null and String(sc.crop_id) == "":
				return c
	return Vector2i(-1, -1)


func _plant(crop_id: String, cell: Vector2i) -> void:
	SoilManager.set_crop(cell, crop_id, TimeManager.day_index)


func _ripen(cell: Vector2i) -> void:
	var sc = SoilManager.get_cell(cell)
	sc.growth = 1.0


func _test_defs() -> void:
	for cid in NEW_IDS:
		var d := CropManager.get_def(String(cid))
		_check("定义存在 %s" % cid, not d.is_empty())
		if d.is_empty():
			continue
		var seasons: Array = d.get("season", [])
		_check("%s 季节非空且合法" % cid, seasons.size() > 0 and int(seasons.max()) <= 3)
		_check("%s 生长天数 > 0" % cid, float(d.get("grow_days", 0.0)) > 0.0)
		_check("%s 温度区间成立" % cid, float(d.get("temp_min", 0.0)) < float(d.get("temp_max", 0.0)))
		var y: Array = d.get("yield", [])
		_check("%s 产量区间成立" % cid, y.size() == 2 and int(y[0]) >= 1 and int(y[1]) >= int(y[0]))
		var stages: Array = d.get("stages", [])
		_check("%s 五阶段" % cid, stages.size() == 5)
		var npk: Dictionary = d.get("nutrients", {})
		_check("%s 养分齐 n/p/k" % cid, npk.has("n") and npk.has("p") and npk.has("k"))
		_check("%s art 索引在 26 列内" % cid, int(d.get("art", -1)) >= 9 and int(d.get("art", -1)) < 26)
		_check("%s 售价高于种子价" % cid, int(d.get("sell_price", 0)) > int(d.get("seed_price", 0)))
	# 多轮采收作物必须配 regrow_start，否则"回退再长"没有落点
	for cid in NEW_IDS:
		var d := CropManager.get_def(String(cid))
		if String(d.get("harvest_pattern", "single")) == "regrow":
			_check("%s regrow 有回退点" % cid, float(d.get("regrow_start", 0.0)) > 0.2)
			_check("%s 轮数上限 > 1" % cid, int(d.get("max_harvests_per_season", 1)) > 1)
	_check("总作物 29 种", CropManager.order.size() == 29)


func _test_items() -> void:
	var seed_ok := true
	var prod_ok := true
	for cid in NEW_IDS:
		var sd := InventoryManager.get_def("seed_" + String(cid))
		if sd.is_empty() or String(sd.get("type", "")) != "seed":
			seed_ok = false
		var pd := InventoryManager.get_def("crop_" + String(cid))
		if pd.is_empty() or String(pd.get("type", "")) != "produce":
			prod_ok = false
	_check("17 种种子物品自动生成", seed_ok)
	_check("17 种果实物品自动生成", prod_ok)
	InventoryManager.add_item("seed_onion", 3)
	_check("种子能进背包", InventoryManager.count_in("bag", "seed_onion") == 3)
	InventoryManager.add_item("crop_onion", 2)
	_check("果实能进背包", InventoryManager.count_in("bag", "crop_onion") == 2)
	_check("香草种子名叫薄荷种子", InventoryManager.item_name("seed_mint") == "薄荷种子",
		InventoryManager.item_name("seed_mint"))


func _test_market() -> void:
	MarketManager.ensure_loaded()
	var on_shelf: Array = MarketManager.stock_items_of("seed_shop")
	var missing := 0
	for cid in NEW_IDS:
		if not on_shelf.has("seed_" + String(cid)):
			missing += 1
	_check("17 种种子全部上架种子店", missing == 0, "缺 %d" % missing)


func _test_regrow() -> void:
	var cell := _free_cell()
	_check("找到空地", cell.x > 0)
	_plant("bell_pepper", cell)
	_ripen(cell)
	var sc = SoilManager.get_cell(cell)
	var before := int(sc.harvest_round)
	var r: Dictionary = CropManager.harvest(sc, true)
	_check("甜椒能收", String(r.get("item", "")) == "crop_bell_pepper")
	_check("收完留株", String(sc.crop_id) == "bell_pepper")
	_check("轮数 +1", int(sc.harvest_round) == before + 1)
	_check("回到 regrow 起点", sc.growth > 0.5 and sc.growth < 0.8, str(sc.growth))
	# 再长一轮
	for i in 40:
		CropManager.grow_pass(1440.0, 24.0)
	_check("一轮内重新长熟", sc.growth >= 1.0, str(sc.growth))
	var r2: Dictionary = CropManager.harvest(sc, true)
	_check("第二轮也能收", int(r2.get("amount", 0)) > 0)
	_check("轮数到 2", int(sc.harvest_round) == 2)


func _test_regrow_cap() -> void:
	var cell := _free_cell()
	_plant("cucumber", cell)
	var sc = SoilManager.get_cell(cell)
	var rounds := 0
	for i in 12:
		_ripen(cell)
		if String(sc.crop_id) == "":
			break
		CropManager.harvest(sc, true)
		rounds += 1
	_check("黄瓜最多收 3 轮", rounds == 3, "实收 %d" % rounds)
	_check("到顶清株", String(sc.crop_id) == "")


func _test_single_still_clears() -> void:
	var cell := _free_cell()
	_plant("garlic", cell)
	_ripen(cell)
	var sc = SoilManager.get_cell(cell)
	CropManager.harvest(sc, true)
	_check("单次收获作物收完清株", String(sc.crop_id) == "")
	_check("清株后轮数归零", int(sc.harvest_round) == 0)


func _test_season_withers() -> void:
	# 洋葱 [0,2]：春、秋两季可种，夏天就是过季
	var cell := _free_cell()
	_plant("onion", cell)
	var sc = SoilManager.get_cell(cell)
	CropManager.on_season_started(0)
	_check("春季适宜，洋葱留着", String(sc.crop_id) == "onion")
	var st: Dictionary = CropManager.on_season_started(1)
	_check("夏季过季，洋葱枯萎", String(sc.crop_id) == "")
	_check("枯萎计数 1", int(st.get("withered", 0)) == 1, str(st))


func _test_season_dormant() -> void:
	var cell := _free_cell()
	_plant("mint", cell)
	var sc = SoilManager.get_cell(cell)
	sc.harvest_round = 2
	TimeManager.season = 2
	var st: Dictionary = CropManager.on_season_started(2)
	_check("薄荷过季留株", String(sc.crop_id) == "mint")
	_check("休眠轮数归零", int(sc.harvest_round) == 0)
	_check("休眠计数 1", int(st.get("dormant", 0)) == 1, str(st))
	# 非适宜季不长
	sc.growth = 0.4
	CropManager.grow_pass(1440.0, 22.0)
	_check("休眠期不长", sc.growth == 0.4, str(sc.growth))
	# 回到适宜季继续长
	TimeManager.season = 0
	CropManager.grow_pass(1440.0, 22.0)
	_check("回季继续长", sc.growth > 0.4, str(sc.growth))


func _test_save_roundtrip() -> void:
	var cell := _free_cell()
	_plant("thyme", cell)
	var sc = SoilManager.get_cell(cell)
	_ripen(cell)
	CropManager.harvest(sc, true)
	var round_saved := int(sc.harvest_round)
	var data: Dictionary = SoilManager.serialize()
	SoilManager.build_farm(Rect2i(0, 0, 4, 4))
	SoilManager.deserialize(data)
	var back = SoilManager.get_cell(cell)
	_check("读档后植株还在", back != null and String(back.crop_id) == "thyme")
	_check("读档后轮数保住", back != null and int(back.harvest_round) == round_saved,
		str(round_saved))