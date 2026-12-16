extends Node
## KX-10 收口：村镇面包房的炉子与品质跨地图一致性
## 覆盖：未扩建时烤炉不可用 / 借用后免扩建可开工 / 出门就失效 /
##      在面包房做出的成品带品质并落在烤炉取货口 / 存档往返品质不丢 / 借炉状态不入档。
## 运行：godot --headless --path <project> res://tests/test_cross_map_quality.tscn

var passed := 0
var failed := 0
var lines: Array = []

const RECIPE := "recipe_cheese_bread"


func _ready() -> void:
	print("======== 沃野纪事 跨地图品质一致性测试（KX-10 收口）========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	SaveManager.suppress_auto_save = true
	_test_oven_locked()
	_test_borrow_oven()
	_test_craft_in_bakery()
	_test_leave_returns()
	_test_save_roundtrip()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 跨地图品质通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, condition: bool, extra: String = "") -> void:
	if condition:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _fresh() -> void:
	KitchenManager.clear_borrowed()
	KitchenManager.set_facility("counter")
	KitchenManager.slots_bonus = 0
	KitchenManager.tasks.clear()
	KitchenManager.pending.clear()
	KitchenManager.pending_quality.clear()
	KitchenManager.unlocked.clear()
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	TimeManager.running = false


func _grant() -> void:
	KitchenManager.grant_recipe(RECIPE, "测试")
	InventoryManager.add_batch_to("bag", "crop_wheat", 2, 0, "test", "fine")
	InventoryManager.add_batch_to("bag", "butter", 1, 0, "test", "fine")
	InventoryManager.add_batch_to("bag", "cream", 1, 0, "test", "fine")
	InventoryManager.add_batch_to("bag", "firewood", 5, 0, "test", "UNKNOWN")


# ---------------------------------------------------------------- X1 未扩建
func _test_oven_locked() -> void:
	print("[X1] 没扩建时烤炉不可用")
	_fresh()
	_check("未扩建 → 烤炉没装上", not KitchenManager.is_built("oven"))
	_check("料理台本来就可用", KitchenManager.is_built("counter"))
	_grant()
	var c: Dictionary = KitchenManager.can_craft(RECIPE, 1, "oven")
	_check("没扩建就开工会被拒", not bool(c.get("ok", true)), str(c))
	_check("拒绝理由提到扩建", String(c.get("reason", "")).contains("扩建"), String(c.get("reason", "")))


# ---------------------------------------------------------------- X2 借炉
func _test_borrow_oven() -> void:
	print("[X2] 面包房借炉免扩建")
	_fresh()
	_grant()
	KitchenManager.set_facility("oven", true)
	_check("借用后烤炉算装上", KitchenManager.is_built("oven"))
	_check("借用状态可查询", KitchenManager.is_borrowed("oven"))
	_check("借的不是料理台", not KitchenManager.is_borrowed("counter"))
	var c2: Dictionary = KitchenManager.can_craft(RECIPE, 1, "oven")
	_check("借用后可以开工", bool(c2.get("ok", false)), str(c2))
	# 面板里点同一台设备，不能把借来的炉子点没了
	KitchenManager.switch_facility("oven")
	_check("面板切换同一台后仍是借的", KitchenManager.is_borrowed("oven"))
	KitchenManager.switch_facility("counter")
	_check("切到别的设备就还回去了", not KitchenManager.is_borrowed("oven"))


# ---------------------------------------------------------------- X3 面包房做菜
func _test_craft_in_bakery() -> void:
	print("[X3] 在面包房做一炉")
	_fresh()
	_grant()
	KitchenManager.slots_bonus = 0
	KitchenManager.set_facility("oven", true)
	var r: Dictionary = KitchenManager.craft(RECIPE, 1)
	_check("开工成功", bool(r.get("ok", true)), str(r))
	_check("占用了烤炉的工位", KitchenManager.busy_count("oven") == 1, str(KitchenManager.busy_count("oven")))
	# 时间快进到出锅
	TimeManager.advance_minutes(60)
	var out_cid := KitchenManager.out_container("oven")
	var c = InventoryManager.get_container(out_cid)
	var n := 0
	if c != null:
		n = int(c.count("food_cheese_bread"))
	_check("成品落在烤炉取货口", n >= 1, "%s → %d" % [out_cid, n])
	_check("成品带品质而不是未定级",
		InventoryManager.quality_rank(InventoryManager.quality_in(out_cid, "food_cheese_bread")) >= 1,
		InventoryManager.quality_in(out_cid, "food_cheese_bread"))
	_check("烤炉队列已空", KitchenManager.busy_count("oven") == 0, str(KitchenManager.busy_count("oven")))


# ---------------------------------------------------------------- X4 出门还炉
func _test_leave_returns() -> void:
	print("[X4] 出了面包房就还回去")
	_fresh()
	KitchenManager.set_facility("oven", true)
	KitchenManager.clear_borrowed()
	_check("离开后不再借用", not KitchenManager.is_borrowed("oven"))
	_check("没扩建的话烤炉又没了", not KitchenManager.is_built("oven"))
	# 回农场打开自己的厨房：借用状态一定被清掉
	_fresh()
	KitchenManager.set_facility("oven", true)
	KitchenManager.set_facility("counter")
	_check("开自家厨房后借用清空", not KitchenManager.is_borrowed("oven"))


# ---------------------------------------------------------------- X5 存档往返
func _test_save_roundtrip() -> void:
	print("[X5] 存档往返品质不丢")
	_fresh()
	_grant()
	KitchenManager.set_facility("oven", true)
	KitchenManager.craft(RECIPE, 1)
	TimeManager.advance_minutes(60)
	var out_cid := KitchenManager.out_container("oven")
	var q_before := String(InventoryManager.quality_in(out_cid, "food_cheese_bread"))
	var n_before: int = int(InventoryManager.get_container(out_cid).count("food_cheese_bread"))
	_check("出菜后有成品", n_before >= 1, str(n_before))
	# 存档 → 清空 → 读档
	var kitchen_blob := KitchenManager.serialize()
	var cont_blob := InventoryManager.serialize_containers()
	KitchenManager.deserialize({})
	# 空字典的 deserialize_containers 只重置背包格位，不清已有库存；
	# 这里要验"读档确实是读回来的"，所以显式把取货口容器本身清空
	InventoryManager.get_container(out_cid).deserialize({}, false)
	_check("清空后取货口是空的", InventoryManager.get_container(out_cid).count("food_cheese_bread") == 0)
	KitchenManager.clear_borrowed()
	KitchenManager.deserialize(kitchen_blob)
	InventoryManager.deserialize_containers(cont_blob)
	_check("读档后成品数量回来",
		int(InventoryManager.get_container(out_cid).count("food_cheese_bread")) == n_before,
		str(InventoryManager.get_container(out_cid).count("food_cheese_bread")))
	_check("读档后品质档位不变",
		InventoryManager.quality_in(out_cid, "food_cheese_bread") == q_before,
		"%s → %s" % [q_before, InventoryManager.quality_in(out_cid, "food_cheese_bread")])
	_check("读档后厨房存档里没有借炉字段",
		not kitchen_blob.has("borrowed_facility"), str(kitchen_blob.keys()))
	_check("读档后不会凭空处于借用状态", not KitchenManager.is_borrowed("oven"))
