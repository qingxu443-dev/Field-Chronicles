extends Node
## KX-10 作坊加工品质测试
## 覆盖：作坊品质公式与厨房同源、熟练度按锅数成长、开工定档、收工带档、领取出档、
##      不同档不合并、存档往返、老档兼容、品质影响卖价。
## 运行：godot --headless --path <project> res://tests/test_craft_quality.tscn

var passed := 0
var failed := 0
var lines: Array = []

const CRID := "workshop_make_plank"
const KRECIPE := "recipe_baked_potato"
const OUT := "plank"


func _ready() -> void:
	print("======== 沃野纪事 作坊加工品质测试（KX-10）========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	SaveManager.suppress_auto_save = true
	_fresh()
	_test_formula_parity()
	_test_mastery()
	_test_pipeline()
	_test_no_merge()
	_test_save()
	_test_price()
	_test_inheritance()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 作坊品质通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, condition: bool, extra: String = "") -> void:
	if condition:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _fresh() -> void:
	TimeManager.day_index = 0
	TimeManager.day = 1
	TimeManager.season = 0
	TimeManager.year = 1
	TimeManager.total_minutes = 8 * 60
	TimeManager.world_minutes_total = 8 * 60
	EconomyManager.reset()
	EconomyManager.money = 2000
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	CraftingManager.reset()
	WorkshopManager.reset()
	BuildingManager.deserialize({"placements": []})
	BuildingManager.force_place("workshop", Vector2i(35, 18))


# ---------------------------------------------------------------- C1 与厨房同源
func _test_formula_parity() -> void:
	print("[C1] 作坊公式与厨房一致")
	var cases := [
		[0, "common", "common"],
		[0, "perfect", "good"],
		[3, "good", "fine"],
		[5, "common", "fine"],
		[5, "perfect", "perfect"],
	]
	for c in cases:
		var lv := int(c[0])
		var iq := String(c[1])
		# 两边都按「熟练等级 + 原料档」算，构造同样的熟练度
		KitchenManager.codex.erase(KRECIPE)
		var need_plates: int = int([0, 1, 3, 8, 16, 30][clampi(lv, 0, 5)])
		if lv > 0:
			KitchenManager.codex[KRECIPE] = {"first_day": 0, "success": need_plates, "servings": 1}
		CraftingManager.mastery[CRID] = int([0, 1, 3, 8, 16, 30][clampi(lv, 0, 5)])
		var a := KitchenManager.quality_for(KRECIPE, iq)
		var b := CraftingManager.quality_for(CRID, iq)
		_check("熟练%d + %s 两侧同档 = %s" % [lv, iq, String(c[2])], a == b and b == String(c[2]),
			"厨房=%s 作坊=%s 期望=%s" % [a, b, String(c[2])])
	KitchenManager.codex.erase(KRECIPE)
	CraftingManager.mastery.clear()


# ---------------------------------------------------------------- C2 熟练度
func _test_mastery() -> void:
	print("[C2] 熟练度按锅数成长")
	CraftingManager.mastery.clear()
	_check("没做过是 0 级", CraftingManager.mastery_level(CRID) == 0, str(CraftingManager.mastery_level(CRID)))
	CraftingManager.mastery[CRID] = 1
	_check("做完 1 锅到 1 级", CraftingManager.mastery_level(CRID) == 1, str(CraftingManager.mastery_level(CRID)))
	CraftingManager.mastery[CRID] = 3
	_check("做完 3 锅到 2 级", CraftingManager.mastery_level(CRID) == 2, str(CraftingManager.mastery_level(CRID)))
	CraftingManager.mastery[CRID] = 8
	_check("做完 8 锅到 3 级", CraftingManager.mastery_level(CRID) == 3, str(CraftingManager.mastery_level(CRID)))
	CraftingManager.mastery[CRID] = 16
	_check("做完 16 锅到 4 级", CraftingManager.mastery_level(CRID) == 4, str(CraftingManager.mastery_level(CRID)))
	CraftingManager.mastery[CRID] = 30
	_check("做完 30 锅到 5 级", CraftingManager.mastery_level(CRID) == 5, str(CraftingManager.mastery_level(CRID)))
	CraftingManager.mastery.erase(CRID)


# ---------------------------------------------------------------- C3 生产链路
func _test_pipeline() -> void:
	print("[C3] 开工定档 → 收工带档 → 领取出档")
	InventoryManager.add_batch_to("bag", "timber", 6, 0, "test", "perfect")
	var r: Dictionary = CraftingManager.start(CRID)
	_check("开工成功", bool(r.get("ok", false)), String(r.get("message", "")))
	var q_task := ""
	if not CraftingManager.tasks.is_empty():
		q_task = String((CraftingManager.tasks[0] as Dictionary).get("quality", ""))
	_check("任务里记下品质", q_task == "good", q_task)
	TimeManager.advance_minutes(120)
	_check("成品进待领取", CraftingManager.outputs.size() == 1, str(CraftingManager.outputs))
	var q_out := ""
	if not CraftingManager.outputs.is_empty():
		q_out = String((CraftingManager.outputs[0] as Dictionary).get("quality", ""))
	_check("待领取条目带品质", q_out == "good", q_out)
	var c: Dictionary = CraftingManager.collect()
	_check("领取成功", bool(c.get("ok", false)), String(c.get("message", "")))
	_check("背包里的木板带上了品质", InventoryManager.quality_in("bag", OUT) == "good",
		InventoryManager.quality_in("bag", OUT))
	_check("提示里写清档位", String(c.get("message", "")).contains("优良"), String(c.get("message", "")))
	_check("这一锅记了一次熟练", CraftingManager.mastery_count(CRID) == 1, str(CraftingManager.mastery_count(CRID)))


# ---------------------------------------------------------------- C4 不合并
func _test_no_merge() -> void:
	print("[C4] 不同品质分开堆")
	CraftingManager.outputs.clear()
	CraftingManager._add_output(OUT, 1, "good")
	CraftingManager._add_output(OUT, 1, "perfect")
	_check("两档不合并成一条", CraftingManager.outputs.size() == 2, str(CraftingManager.outputs.size()))
	CraftingManager._add_output(OUT, 2, "good")
	_check("同档继续合并", CraftingManager.outputs.size() == 2, str(CraftingManager.outputs.size()))
	var good_n := 0
	for o in CraftingManager.outputs:
		if String((o as Dictionary).get("quality", "")) == "good":
			good_n = int((o as Dictionary).get("n", 0))
	_check("同档数量累加到 3", good_n == 3, str(good_n))
	CraftingManager.outputs.clear()


# ---------------------------------------------------------------- C5 存档
func _test_save() -> void:
	print("[C5] 存档往返")
	CraftingManager.mastery[CRID] = 9
	CraftingManager.outputs.clear()
	CraftingManager._add_output(OUT, 1, "prime")
	var snap: Dictionary = CraftingManager.serialize()
	CraftingManager.reset()
	CraftingManager.deserialize({})
	_check("老档没有熟练度字段不报错", CraftingManager.mastery.is_empty(), "非空")
	CraftingManager.deserialize(snap)
	_check("熟练度随存档往返", CraftingManager.mastery_count(CRID) == 9, str(CraftingManager.mastery_count(CRID)))
	_check("待领取成品品质随存档往返",
		String((CraftingManager.outputs[0] as Dictionary).get("quality", "")) == "prime",
		str(CraftingManager.outputs))
	CraftingManager.deserialize({"tasks": [], "outputs": [{"item": OUT, "n": 1}], "seq": 0})
	_check("老档成品缺品质按未定级读",
		String((CraftingManager.outputs[0] as Dictionary).get("quality", InventoryManager.UNKNOWN)) == InventoryManager.UNKNOWN,
		str(CraftingManager.outputs))
	CraftingManager.outputs.clear()


# ---------------------------------------------------------------- C6 价格
func _test_price() -> void:
	print("[C6] 可卖加工品的品质溢价")
	# 木料/木板/木箱/木凳都是建材与家具，目录里 sellable=false，谈卖价没意义；
	# 作坊里真正能卖的是磨面粉、凿石砖、炼铁锭这类。
	var pq: Dictionary = EconomyManager.quote("stone_block", 1, "sell", {"quality_mult": InventoryManager.quality_price_factor("common")})
	var fq: Dictionary = EconomyManager.quote("stone_block", 1, "sell", {"quality_mult": InventoryManager.quality_price_factor("perfect")})
	_check("完美石砖报价高于普通", int(fq.get("unit", 0)) > int(pq.get("unit", 0)),
		"%d vs %d" % [int(fq.get("unit", 0)), int(pq.get("unit", 0))])
	_check("未定级不影响报价", is_equal_approx(InventoryManager.quality_price_factor("UNKNOWN"), 1.0),
		str(InventoryManager.quality_price_factor("UNKNOWN")))


func _test_inheritance() -> void:
	print("[C7] 品质往下游传：好木板出好木箱")
	_fresh()
	WorkshopManager.apply_upgrade(1)   # 木箱要 W1
	InventoryManager.add_batch_to("bag", "plank", 8, 0, "test", "perfect")
	_check("背包里是完美木板", InventoryManager.quality_in("bag", "plank") == "perfect",
		InventoryManager.quality_in("bag", "plank"))
	var worst := CraftingManager.worst_input_quality("workshop_make_crate")
	_check("木箱读到的原料档是完美", worst == "perfect", worst)
	CraftingManager.mastery.clear()
	var r: Dictionary = CraftingManager.start("workshop_make_crate")
	_check("满料开局成功", bool(r.get("ok", false)), String(r.get("message", "")))
	TimeManager.advance_minutes(120)
	var q_out := ""
	if not CraftingManager.outputs.is_empty():
		q_out = String((CraftingManager.outputs[0] as Dictionary).get("quality", ""))
	_check("没做过的人用完美木板只能出优良", q_out == "good", q_out)
	# 熟练到 5 级后同样材料能出更好
	CraftingManager.outputs.clear()
	CraftingManager.mastery["workshop_make_crate"] = 30
	InventoryManager.add_batch_to("bag", "plank", 8, 0, "test", "perfect")
	var r2: Dictionary = CraftingManager.start("workshop_make_crate")
	_check("熟练满级可再开工", bool(r2.get("ok", false)), String(r2.get("message", "")))
	TimeManager.advance_minutes(120)
	var q_out2 := ""
	if not CraftingManager.outputs.is_empty():
		q_out2 = String((CraftingManager.outputs[0] as Dictionary).get("quality", ""))
	_check("熟练满级 + 完美木板出完美", q_out2 == "perfect", q_out2)
