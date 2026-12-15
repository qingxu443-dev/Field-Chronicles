extends Node
## v1.6 数据地基：物品注册 / 品质五档 / 数据契约校验 / v27→v28 存档迁移
## 运行：godot --headless --path <project> res://tests/test_data_foundation.tscn

var passed := 0
var failed := 0
var lines: Array = []

const DataSchemaScript := preload("res://scripts/core/data_schema.gd")

const NEW_ITEMS := [
	"firewood", "sugar", "butter", "cream", "cocoa_powder",
	"olive_oil", "vinegar", "honey", "black_pepper",
]


func _ready() -> void:
	print("======== 沃野纪事 数据地基测试（v1.6）========")
	TimeManager.running = false
	_test_new_items()
	_test_quality_tiers()
	_test_quality_shelf_no_drift()
	_test_schema_clean()
	_test_schema_catches_bad_recipe()
	_test_migration_v28()
	_test_migration_idempotent()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 数据地基通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


# ---------------------------------------------------------------- 物品

func _test_new_items() -> void:
	var d: Dictionary = _load("res://data/items.json")
	var ids := {}
	for g in ["tools", "special", "furniture"]:
		for it in (d.get(g, []) as Array):
			ids[String(it.get("id", ""))] = it
	for id in NEW_ITEMS:
		_check("新物品已注册 %s" % id, ids.has(id))
		if ids.has(id):
			var it: Dictionary = ids[id]
			_check("%s 有中文名" % id, String(it.get("name", "")) != "")
			_check("%s 有售价" % id, int(it.get("price", -1)) >= 0, str(it.get("price", null)))
			_check("%s 有说明" % id, String(it.get("desc", "")).length() >= 8)
	# 柴火必须是燃料类型，否则 V1.8 的燃料系统找不到它
	_check("firewood 是 fuel 类型", String((ids.get("firewood", {}) as Dictionary).get("type", "")) == "fuel")
	# 易腐调味/乳品要带 shelf_hours，否则会被当成永不变质
	for id in ["butter", "cream", "sugar", "honey"]:
		var it: Dictionary = ids.get(id, {})
		_check("%s 带 shelf_hours" % id, it.has("shelf_hours") and float(it.get("shelf_hours", 0)) > 0.0)
	_check("物品 id 无重复", ids.size() == _count_raw(d))


# ---------------------------------------------------------------- 品质

func _test_quality_tiers() -> void:
	_check("品质档位共 6 项（含 UNKNOWN）", InventoryManager.quality_tier_count() == 6)
	_check("UNKNOWN 排最前", InventoryManager.quality_rank("UNKNOWN") == 0)
	_check("完美最高", InventoryManager.quality_rank("perfect") == 5)
	_check("档位严格递增",
		InventoryManager.quality_rank("common") < InventoryManager.quality_rank("good")
		and InventoryManager.quality_rank("good") < InventoryManager.quality_rank("fine")
		and InventoryManager.quality_rank("fine") < InventoryManager.quality_rank("prime")
		and InventoryManager.quality_rank("prime") < InventoryManager.quality_rank("perfect"))
	_check("中文显示 普通", InventoryManager.quality_display("common") == "普通")
	_check("中文显示 卓越", InventoryManager.quality_display("prime") == "卓越")
	_check("未知值显示未定", InventoryManager.quality_display("乱填") == "未定")
	_check("空值显示未定", InventoryManager.quality_display("") == "未定")
	# 旧档中文别名必须能读，否则老存档里的「优/良」会掉成未定
	_check("旧别名 优→卓越", InventoryManager.quality_display("优") == "卓越")
	_check("旧别名 良→精致", InventoryManager.quality_display("良") == "精致")
	_check("旧别名 优 的排序等同 prime",
		InventoryManager.quality_rank("优") == InventoryManager.quality_rank("prime"))
	_check("所有规范 id 都有中文名", _all_have_names())


func _all_have_names() -> bool:
	for i in range(1, InventoryManager.quality_tier_count()):
		if InventoryManager.quality_display(InventoryManager.quality_id_at(i)) == "未定":
			return false
	return true


## 旧档已经在用 prime/fine 的保质加成，扩档不允许改这两个值，否则经济会静默漂移
func _test_quality_shelf_no_drift() -> void:
	_check("prime 保质系数仍为 1.35", absf(InventoryManager.quality_shelf_factor("prime") - 1.35) < 0.001)
	_check("fine 保质系数仍为 1.15", absf(InventoryManager.quality_shelf_factor("fine") - 1.15) < 0.001)
	_check("common 保质系数仍为 1.0", absf(InventoryManager.quality_shelf_factor("common") - 1.0) < 0.001)
	_check("good 新增 1.08", absf(InventoryManager.quality_shelf_factor("good") - 1.08) < 0.001)
	_check("perfect 新增 1.45", absf(InventoryManager.quality_shelf_factor("perfect") - 1.45) < 0.001)
	_check("UNKNOWN 不获得加成", absf(InventoryManager.quality_shelf_factor("UNKNOWN") - 1.0) < 0.001)
	_check("中文别名同样获得加成", absf(InventoryManager.quality_shelf_factor("优") - 1.35) < 0.001)


# ---------------------------------------------------------------- 契约校验

func _test_schema_clean() -> void:
	var errs: Array = DataSchemaScript.validate()
	_check("仓库现有数据通过契约校验", errs.is_empty(), str(errs))


## 校验器必须有牙：故意塞一条引用不存在物品的配方，必须被抓出来
func _test_schema_catches_bad_recipe() -> void:
	var item_ids := {"salt": true}
	var crop_ids := {"tomato": true}
	var errs: Array = []
	var bad := [{
		"id": "recipe_ghost",
		"item": "food_ghost",
		"facility": "counter",
		"minutes": 5,
		"inputs": [{"item": "不存在的料", "count": 1}],
	}]
	DataSchemaScript._check_recipes(bad, item_ids, crop_ids, errs)
	_check("校验器能抓出未注册原料", errs.size() > 0, str(errs))

	var errs2: Array = []
	var bad2 := [{
		"id": "recipe_x", "item": "food_x", "facility": "grill", "minutes": 5,
		"inputs": [{"item": "salt", "count": 1}],
	}]
	DataSchemaScript._check_recipes(bad2, item_ids, crop_ids, errs2)
	_check("校验器能抓出未实现设施", errs2.size() > 0, str(errs2))

	var errs3: Array = []
	var bad3 := [{"id": "recipe_y", "item": "food_y", "facility": "counter", "minutes": 0, "inputs": []}]
	DataSchemaScript._check_recipes(bad3, item_ids, crop_ids, errs3)
	_check("校验器能抓出零时长且无原料", errs3.size() >= 2, str(errs3))


# ---------------------------------------------------------------- 迁移

func _fake_v27() -> Dictionary:
	return {
		"version": 27,
		"money": 1234,
		"inventory": {"bag": {"tomato": 3}, "warehouse": {}, "fridge": {}},
		"kitchen": {"unlocked": ["recipe_lettuce_salad"], "tasks": [], "pending": {}, "codex": {}},
		"buildings": {"house": 1},
	}


func _test_migration_v28() -> void:
	_check("当前存档版本是最新（>=29）", SaveManager.SAVE_VERSION >= 29, str(SaveManager.SAVE_VERSION))
	var old := _fake_v27()
	var out: Dictionary = SaveManager.migrate(old)
	_check("迁移后版本为最新", int(out.get("version", 0)) == SaveManager.SAVE_VERSION)
	for k in ["kitchen_expansion", "kitchen_facilities", "production_jobs", "orchard_plants", "kitchen_skill"]:
		_check("迁移补出 %s" % k, out.has(k) and typeof(out.get(k)) == TYPE_DICTIONARY)
	_check("迁移补出 family_meal_history", out.has("family_meal_history") and typeof(out["family_meal_history"]) == TYPE_ARRAY)
	_check("厨房默认未扩建", int((out["kitchen_expansion"] as Dictionary).get("level", -1)) == 0)
	_check("默认厨房尺寸 12x8", str((out["kitchen_expansion"] as Dictionary).get("size", [])) == "[12, 8]")
	_check("设施实例初始为空", (out["kitchen_facilities"]["instances"] as Array).is_empty())
	_check("果园初始为空", (out["orchard_plants"]["plants"] as Dictionary).is_empty())
	_check("熟练度从 1 级 0 经验开始",
		int(out["kitchen_skill"]["level"]) == 1 and int(out["kitchen_skill"]["exp"]) == 0)
	# 不补造历史：老档的钱、库存、旧 kitchen 块必须原样保留
	_check("迁移不动资金", int(out.get("money", 0)) == 1234)
	_check("迁移不动背包", int((out["inventory"]["bag"] as Dictionary).get("tomato", 0)) == 3)
	_check("迁移不动旧 kitchen 块", (out["kitchen"]["unlocked"] as Array).size() == 1)
	_check("迁移不改写入参", int(old.get("version", 0)) == 27)


func _test_migration_idempotent() -> void:
	var once: Dictionary = SaveManager.migrate(_fake_v27())
	once["kitchen_expansion"]["level"] = 2
	var twice: Dictionary = SaveManager.migrate(once)
	_check("二次迁移不覆盖已扩建等级", int(twice["kitchen_expansion"]["level"]) == 2)
	_check("二次迁移版本仍为最新", int(twice.get("version", 0)) == SaveManager.SAVE_VERSION)
	# 已经带 v28 块的档再迁一次，块内容不能被重置
	twice["kitchen_facilities"]["instances"] = [{"id": "f1"}]
	var third: Dictionary = SaveManager.migrate(twice)
	_check("三次迁移不丢设施实例", (third["kitchen_facilities"]["instances"] as Array).size() == 1)


# ---------------------------------------------------------------- 工具

func _load(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var t := f.get_as_text()
	f.close()
	var p = JSON.parse_string(t)
	return p if typeof(p) == TYPE_DICTIONARY else {}


func _count_raw(d: Dictionary) -> int:
	var n := 0
	for g in ["tools", "special", "furniture"]:
		n += (d.get(g, []) as Array).size()
	return n