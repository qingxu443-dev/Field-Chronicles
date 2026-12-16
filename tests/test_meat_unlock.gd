extends Node
## v1.25.0 肉菜解锁入口：把 8 道"厨房里有、玩家永远学不会"的菜接回正常流程。
##   - 四道畜产 harvest 菜：培根煎蛋（收蛋解锁）、红烧肉 / 肉馅 / 熬猪油（屠宰出猪肉解锁）
##   - 四道研究奖励菜：小炒肉 + 鸡汤（灶头家常肉菜）、炖羊肉 + 红烧牛肉（慢火炖焖）
## 覆盖：全表每道菜都有解锁入口、收蛋真解锁、屠宰真解锁、研究真解锁并扣样本、提示文案、
##      存读档保留食材累计。
## 运行：godot --headless --path <project> res://tests/test_meat_unlock.gd 对应 .tscn

var passed := 0
var failed := 0
var lines: Array = []

const COOP_CELL := Vector2i(14, 18)
const PIG_CELL := Vector2i(26, 20)
const HOUSE_CELL := Vector2i(24, 13)

const HARVEST_DISHES := {
	"recipe_bacon_eggs": ["egg"],
	"recipe_braised_pork": ["pork"],
	"recipe_ground_meat": ["pork"],
	"recipe_rendered_fat": ["pork"],
}
const RESEARCH_DISHES := {
	"recipe_pork_stirfry": "灶头家常肉菜",
	"recipe_chicken_soup": "灶头家常肉菜",
	"recipe_mutton_stew": "慢火炖焖",
	"recipe_beef_stew": "慢火炖焖",
}


func _ready() -> void:
	print("======== 沃野纪事 肉菜解锁入口测试（v1.25.0）========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	SaveManager.suppress_auto_save = true
	_fresh()
	_test_table()
	_fresh()
	_test_unlock_hint_text()
	_fresh()
	_test_egg_unlocks_bacon()
	_fresh()
	_test_slaughter_unlocks_pork_dishes()
	_fresh()
	_test_research_unlocks_stirfry_and_soup()
	_fresh()
	_test_research_unlocks_stews()
	_fresh()
	_test_orchard_unlocks_fruit_recipes()
	_fresh()
	_test_save_roundtrip()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 肉菜解锁入口通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _fresh() -> void:
	TimeManager.day_index = 10
	TimeManager.day = 11
	TimeManager.season = 0
	TimeManager.year = 1
	TimeManager.total_minutes = 9 * 60
	TimeManager.world_minutes_total = 9 * 60
	EconomyManager.reset()
	EconomyManager.money = 50000
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	KitchenManager.reset_new_game()
	JournalManager.reset_new_game()
	CodexManager.reset_new_game()
	ResearchManager.reset_new_game()
	BuildingManager.clear_all()
	AnimalManager.reset_new_game()
	SlaughterService.reset_new_game()


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _house() -> FacilityInstance:
	for inst in BuildingManager.instances:
		if inst is FacilityInstance and inst.definition_id == "slaughterhouse":
			return inst
	return null


# ---------------------------------------------------------------- M1 全表
func _test_table() -> void:
	print("[M1] 64 道菜每道都有解锁入口")
	var no_entry: Array = []
	var bad_entry: Array = []
	var harvest_ok := 0
	var research_ok := 0
	var initial_ok := 0
	for rid in KitchenManager.recipe_ids():
		var d: Dictionary = KitchenManager.get_recipe(String(rid))
		var kind := String(d.get("unlock", ""))
		if kind == "initial":
			initial_ok += 1
			continue
		if kind == "harvest":
			var hs: Array = d.get("harvest", [])
			if hs.is_empty():
				no_entry.append(String(rid))
				continue
			for c in hs:
				var cid := String(c)
				var known := not CropManager.get_def(cid).is_empty() or not InventoryManager.get_def(cid).is_empty() \
					or not OrchardManager.plant_def(cid).is_empty()
				if not known:
					bad_entry.append("%s→%s" % [String(rid), cid])
			harvest_ok += 1
			continue
		if kind == "recipe":
			var title := ResearchManager.project_title_for_recipe(String(rid))
			if title == "":
				no_entry.append(String(rid))
			else:
				research_ok += 1
			continue
		no_entry.append("%s(%s)" % [String(rid), kind])
	_check("没有一道菜缺解锁入口", no_entry.is_empty(), str(no_entry))
	_check("harvest 列表里的作物/物品都真实存在", bad_entry.is_empty(), str(bad_entry))
	_check("初始 3 道 / 收获 %d 道 / 研究 %d 道 = 64" % [harvest_ok, research_ok],
		initial_ok + harvest_ok + research_ok == KitchenManager.recipe_ids().size(),
		"%d+%d+%d" % [initial_ok, harvest_ok, research_ok])
	for rid in HARVEST_DISHES.keys():
		var hs2: Array = KitchenManager.get_recipe(String(rid)).get("harvest", [])
		_check("%s 写着先拿到 %s" % [String(rid), str(HARVEST_DISHES[rid])],
			hs2 == (HARVEST_DISHES[rid] as Array), str(hs2))
	for rid in RESEARCH_DISHES.keys():
		var t := ResearchManager.project_title_for_recipe(String(rid))
		_check("%s 归研究「%s」奖励" % [String(rid), String(RESEARCH_DISHES[rid])],
			t == String(RESEARCH_DISHES[rid]), t)
	_check("研究项目共 6 项（新增灶头家常肉菜 / 慢火炖焖）", ResearchManager.project_ids().size() == 6,
		str(ResearchManager.project_ids()))


# ---------------------------------------------------------------- M2 提示文案
func _test_unlock_hint_text() -> void:
	print("[M2] 未解锁提示说清差在哪")
	var hint := _call_hint("recipe_braised_pork")
	_check("猪肉菜写「先得到一次 猪肉」", hint == "解锁：先得到一次 猪肉", hint)
	var hint2 := _call_hint("recipe_bacon_eggs")
	_check("蛋菜写「先得到一次 鸡蛋」", hint2 == "解锁：先得到一次 鸡蛋", hint2)
	var hint3 := _call_hint("recipe_pork_stirfry")
	_check("研究菜点名研究「灶头家常肉菜」", hint3 == "解锁：完成研究「灶头家常肉菜」后学会", hint3)
	var hint4 := _call_hint("recipe_mutton_stew")
	_check("炖菜点名研究「慢火炖焖」", hint4 == "解锁：完成研究「慢火炖焖」后学会", hint4)
	var hint5 := _call_hint("recipe_roasted_corn")
	_check("作物菜照旧写「先收一次 玉米」", hint5 == "解锁：先收一次 玉米", hint5)
	var hint6 := _call_hint("recipe_apple_pie")
	_check("果园菜写「先收一次 苹果」", hint6 == "解锁：先收一次 苹果", hint6)
	var hint7 := _call_hint("recipe_orchard_crumble")
	_check("双果派两个果子都点名", hint7 == "解锁：先收一次 苹果、梨", hint7)


func _call_hint(rid: String) -> String:
	return KitchenManager.unlock_hint(rid)


# ---------------------------------------------------------------- M3 收蛋
func _test_egg_unlocks_bacon() -> void:
	print("[M3] 收一次鸡蛋 → 学会培根煎蛋")
	BuildingManager.force_place("chicken_coop", COOP_CELL)
	var br := AnimalManager.buy("chicken")
	_check("买了只母鸡", bool(br.get("ok", false)), str(br))
	var aid := String((br.get("animal", {}) as Dictionary).get("id", ""))
	if aid == "" and not AnimalManager.animals.is_empty():
		aid = String((AnimalManager.animals[0] as Dictionary).get("id", ""))
	_check("开局培根煎蛋没解锁", not KitchenManager.is_unlocked("recipe_bacon_eggs"))
	var found: Dictionary = {}
	for raw in AnimalManager.animals:
		if String((raw as Dictionary).get("id", "")) == aid:
			found = raw
	if found.is_empty() and not AnimalManager.animals.is_empty():
		found = AnimalManager.animals[0]
		aid = String(found.get("id", ""))
	found["pending"] = 2
	var cr := AnimalManager.collect(aid)
	_check("收到 2 个蛋", bool(cr.get("ok", false)) and String(cr.get("item", "")) == "egg", str(cr))
	_check("收蛋后学会培根煎蛋", KitchenManager.is_unlocked("recipe_bacon_eggs"))
	_check("猪肉菜还没解锁（没拿到猪肉）", not KitchenManager.is_unlocked("recipe_braised_pork"))
	_check("累计表里记了 egg", int(KitchenManager.harvested.get("egg", 0)) == 2,
		str(KitchenManager.harvested.get("egg", 0)))


# ---------------------------------------------------------------- M4 屠宰
func _test_slaughter_unlocks_pork_dishes() -> void:
	print("[M4] 屠宰一头猪 → 学会红烧肉 / 肉馅 / 熬猪油")
	BuildingManager.force_place("pig_pen", PIG_CELL)
	BuildingManager.force_place_facility("slaughterhouse", HOUSE_CELL, 0)
	var br := AnimalManager.buy("pig")
	_check("买了头猪", bool(br.get("ok", false)), str(br))
	var aid := String((br.get("animal", {}) as Dictionary).get("id", ""))
	if aid == "" and not AnimalManager.animals.is_empty():
		aid = String((AnimalManager.animals[0] as Dictionary).get("id", ""))
	var er := SlaughterService.enqueue(aid)
	_check("送宰成功", bool(er.get("ok", false)), str(er))
	_check("送宰前红烧肉没解锁", not KitchenManager.is_unlocked("recipe_braised_pork"))
	SlaughterService.run_once(_house())
	_check("仓库进了 8 份猪肉", InventoryManager.count_in("warehouse", "pork") == 8,
		str(InventoryManager.count_in("warehouse", "pork")))
	_check("红烧肉解锁", KitchenManager.is_unlocked("recipe_braised_pork"))
	_check("肉馅解锁", KitchenManager.is_unlocked("recipe_ground_meat"))
	_check("熬猪油解锁", KitchenManager.is_unlocked("recipe_rendered_fat"))
	_check("没收到蛋，培根煎蛋仍锁着", not KitchenManager.is_unlocked("recipe_bacon_eggs"))
	_check("研究奖励的肉菜不受屠宰影响", not KitchenManager.is_unlocked("recipe_pork_stirfry"))


# ---------------------------------------------------------------- M5 研究一
func _test_research_unlocks_stirfry_and_soup() -> void:
	print("[M5] 研究「灶头家常肉菜」→ 学会小炒肉 + 鸡汤")
	_check("前置没做时灶头肉菜锁定", ResearchManager.status("research_hearth_meats") == "locked")
	CodexManager.discover("crop", "corn", "测试")
	CodexManager.add_fact("crop", "corn", "harvest_count", 1)
	InventoryManager.add_item("crop_corn", 2)
	var r0 := ResearchManager.start("research_kitchen_basics")
	_check("先修完厨房基础", bool(r0.get("ok", false)), str(r0))
	_check("前置完成后灶头肉菜可研究", ResearchManager.status("research_hearth_meats") == "available")
	var chk0 := ResearchManager.check("research_hearth_meats")
	_check("缺生菜/胡萝卜证据时不能开工", not bool(chk0.get("ok", false)), str(chk0.get("missing", [])))
	var bad := ResearchManager.start("research_hearth_meats")
	_check("条件不足被拒且不扣样本", not bool(bad.get("ok", false)), str(bad))
	CodexManager.discover("crop", "lettuce", "测试")
	CodexManager.add_fact("crop", "lettuce", "harvest_count", 1)
	CodexManager.discover("crop", "carrot", "测试")
	CodexManager.add_fact("crop", "carrot", "harvest_count", 1)
	InventoryManager.add_item("pork", 2)
	InventoryManager.add_item("egg", 2)
	var r := ResearchManager.start("research_hearth_meats")
	_check("证据与样本齐了能开工", bool(r.get("ok", false)), str(r))
	_check("学会小炒肉", KitchenManager.is_unlocked("recipe_pork_stirfry"))
	_check("学会鸡汤", KitchenManager.is_unlocked("recipe_chicken_soup"))
	_check("炖菜还没解锁（慢火炖焖没做）", not KitchenManager.is_unlocked("recipe_mutton_stew"))
	_check("猪肉样本扣 1 剩 1", InventoryManager.get_count("pork") == 1, str(InventoryManager.get_count("pork")))
	_check("鸡蛋样本扣 1 剩 1", InventoryManager.get_count("egg") == 1, str(InventoryManager.get_count("egg")))
	_check("研究知识进图鉴", CodexManager.is_discovered("knowledge", "knowledge_hearth_meats"))
	_check("重复开工被拒", not bool(ResearchManager.start("research_hearth_meats").get("ok", false)))
	_check("菜品提示改口：小炒肉归「灶头家常肉菜」",
		ResearchManager.project_title_for_recipe("recipe_pork_stirfry") == "灶头家常肉菜")


# ---------------------------------------------------------------- M6 研究二
func _test_research_unlocks_stews() -> void:
	print("[M6] 研究「慢火炖焖」→ 学会炖羊肉 + 红烧牛肉")
	CodexManager.discover("crop", "corn", "测试")
	CodexManager.add_fact("crop", "corn", "harvest_count", 1)
	InventoryManager.add_item("crop_corn", 1)
	ResearchManager.start("research_kitchen_basics")
	CodexManager.discover("crop", "lettuce", "测试")
	CodexManager.add_fact("crop", "lettuce", "harvest_count", 1)
	CodexManager.discover("crop", "carrot", "测试")
	CodexManager.add_fact("crop", "carrot", "harvest_count", 1)
	InventoryManager.add_item("pork", 1)
	InventoryManager.add_item("egg", 1)
	ResearchManager.start("research_hearth_meats")
	_check("灶头肉菜完成后慢火炖焖可研究", ResearchManager.status("research_braise_meats") == "available")
	CodexManager.discover("crop", "potato", "测试")
	CodexManager.add_fact("crop", "potato", "harvest_count", 1)
	InventoryManager.add_item("mutton", 1)
	InventoryManager.add_item("beef", 1)
	var chk0 := ResearchManager.check("research_braise_meats")
	_check("土豆只收过 1 次仍不够（要 2 次）", not bool(chk0.get("ok", false)), str(chk0.get("missing", [])))
	CodexManager.add_fact("crop", "potato", "harvest_count", 1)
	var r := ResearchManager.start("research_braise_meats")
	_check("条件齐了能开工", bool(r.get("ok", false)), str(r))
	_check("学会炖羊肉", KitchenManager.is_unlocked("recipe_mutton_stew"))
	_check("学会红烧牛肉", KitchenManager.is_unlocked("recipe_beef_stew"))
	_check("羊肉样本扣 1 剩 0", InventoryManager.get_count("mutton") == 0, str(InventoryManager.get_count("mutton")))
	_check("研究知识进图鉴", CodexManager.is_discovered("knowledge", "knowledge_braise_meats"))
	_check("研究奖励的菜在图鉴里也能查到",
		CodexManager.is_discovered("recipe", "recipe_mutton_stew"))


# ---------------------------------------------------------------- M7 存读档
func _test_save_roundtrip() -> void:
	print("[M7] 读档后畜产累计与解锁都还在")
	KitchenManager.note_harvest("pork", 3)
	_check("屠宰/拿到猪肉后解锁", KitchenManager.is_unlocked("recipe_braised_pork"))
	var blob := KitchenManager.serialize()
	KitchenManager.reset_new_game()
	_check("清空后红烧肉回到未解锁", not KitchenManager.is_unlocked("recipe_braised_pork"))
	KitchenManager.deserialize(blob)
	_check("读档后红烧肉仍是解锁状态", KitchenManager.is_unlocked("recipe_braised_pork"))
	_check("读档后猪肉累计还在", int(KitchenManager.harvested.get("pork", 0)) == 3,
		str(KitchenManager.harvested.get("pork", 0)))

# ---------------------------------------------------------------- M6b 果园
func _test_orchard_unlocks_fruit_recipes() -> void:
	print("[M6b] 果园采苹果 → 学会苹果派 / 苹果汁")
	LandService.reset_new_game()
	RegionManager.reset_new_game()
	OrchardManager.reset_new_game()
	RegionManager.unlock("hills", "测试")
	var buy := LandService.buy_parcel("parcel_east_b")
	_check("买下果园地块", bool(buy.get("ok", false)), str(buy))
	InventoryManager.add_to("warehouse", "sapling_apple", 1)
	var cell := Vector2i(56, 30)
	var pr := OrchardManager.plant(cell, "apple")
	_check("栽下苹果树", bool(pr.get("ok", false)), str(pr))
	TimeManager.day_index += int(OrchardManager.plant_def("apple").get("grow_days", 0))
	_check("苹果树结果了", OrchardManager.is_ready(cell))
	_check("采之前苹果派没解锁", not KitchenManager.is_unlocked("recipe_apple_pie"))
	var hr := OrchardManager.harvest(cell)
	_check("采到苹果", bool(hr.get("ok", false)), str(hr))
	_check("采苹果后苹果派解锁", KitchenManager.is_unlocked("recipe_apple_pie"))
	_check("采苹果后苹果汁解锁", KitchenManager.is_unlocked("recipe_apple_juice"))
	_check("需要梨的梨挞还没解锁", not KitchenManager.is_unlocked("recipe_pear_tart"))
	_check("果园累计里记了 apple", int(KitchenManager.harvested.get("apple", 0)) >= 1,
		str(KitchenManager.harvested.get("apple", 0)))
