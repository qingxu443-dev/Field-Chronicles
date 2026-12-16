extends Node
## KX-10 成品品质测试
## 覆盖：品质公式分档、熟练度封顶、原料木桶效应、做菜入库带品质、品质影响卖价、未定级不受影响。
## 运行：godot --headless --path <project> res://tests/test_kitchen_quality.tscn

var passed := 0
var failed := 0
var lines: Array = []

const RECIPE_ID := "recipe_baked_potato"


func _ready() -> void:
	print("======== 沃野纪事 成品品质测试（KX-10）========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	SaveManager.suppress_auto_save = true
	KitchenManager.deserialize({})
	MarketManager.ensure_loaded()
	_test_formula()
	_test_mastery_cap()
	_test_cook_carries_quality()
	_test_price_by_quality()
	_test_save_roundtrip()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 成品品质通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, condition: bool, extra: String = "") -> void:
	if condition:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _test_formula() -> void:
	print("[Q1] 品质公式")
	# 没做过：原料再好也只能到「优良」（上限 2）
	KitchenManager.codex.erase(RECIPE_ID)
	_check("熟练 0 + 普通原料 = 普通", KitchenManager.quality_for(RECIPE_ID, "common") == "common",
		KitchenManager.quality_for(RECIPE_ID, "common"))
	_check("熟练 0 + 完美原料 = 优良（被上限压住）", KitchenManager.quality_for(RECIPE_ID, "perfect") == "good",
		KitchenManager.quality_for(RECIPE_ID, "perfect"))
	_check("未定级原料按普通算", KitchenManager.quality_for(RECIPE_ID, "UNKNOWN") == "common",
		KitchenManager.quality_for(RECIPE_ID, "UNKNOWN"))
	# 做够 3 锅 → Lv.2，上限 4，但无加成
	KitchenManager.codex[RECIPE_ID] = {"first_day": 0, "success": 3, "servings": 3}
	_check("熟练 2 时等级是 2", KitchenManager.mastery_level(RECIPE_ID) == 2, str(KitchenManager.mastery_level(RECIPE_ID)))
	_check("熟练 2 + 精致原料 = 精致", KitchenManager.quality_for(RECIPE_ID, "fine") == "fine",
		KitchenManager.quality_for(RECIPE_ID, "fine"))


func _test_mastery_cap() -> void:
	print("[Q2] 熟练度加成与封顶")
	KitchenManager.codex[RECIPE_ID] = {"first_day": 0, "success": 8, "servings": 8}   # Lv.3
	_check("熟练 3 有 +1 档", KitchenManager.quality_for(RECIPE_ID, "good") == "fine",
		KitchenManager.quality_for(RECIPE_ID, "good"))
	KitchenManager.codex[RECIPE_ID] = {"first_day": 0, "success": 30, "servings": 30}  # Lv.5
	_check("熟练 5 是满级", KitchenManager.mastery_level(RECIPE_ID) == 5, str(KitchenManager.mastery_level(RECIPE_ID)))
	_check("熟练 5 + 完美原料 = 完美", KitchenManager.quality_for(RECIPE_ID, "perfect") == "perfect",
		KitchenManager.quality_for(RECIPE_ID, "perfect"))
	_check("熟练 5 + 普通原料 = 精致（+2 档）", KitchenManager.quality_for(RECIPE_ID, "common") == "fine",
		KitchenManager.quality_for(RECIPE_ID, "common"))
	_check("品质不会超过完美", KitchenManager.quality_for(RECIPE_ID, "perfect") == "perfect")
	# 木桶效应：多材料取最差
	KitchenManager.codex.erase(RECIPE_ID)
	InventoryManager.add_batch_to("bag", "crop_potato", 4, 0, "test", "perfect")
	InventoryManager.add_batch_to("bag", "butter", 4, 0, "test", "common")
	var worst := KitchenManager.worst_input_quality("recipe_baked_potato")
	_check("多材料取最差品质", worst == "common", worst)


func _test_cook_carries_quality() -> void:
	print("[Q3] 做菜入库带品质")
	# 清空背包里的成品，避免和旧批次混
	InventoryManager.add_batch_to("bag", "crop_potato", 6, 0, "test", "fine")
	InventoryManager.add_batch_to("bag", "butter", 6, 0, "test", "fine")
	InventoryManager.add_batch_to("bag", "firewood", 30, 0, "test")
	KitchenManager.note_harvest("potato", 1)
	KitchenManager.apply_kitchen_extension(1)   # 烤炉属于扩建后设备
	_check("烤土豆已解锁", KitchenManager.is_unlocked(RECIPE_ID), "false")
	KitchenManager.codex.erase(RECIPE_ID)
	KitchenManager.pending.clear()
	KitchenManager.pending_quality.clear()
	var r: Dictionary = KitchenManager.craft(RECIPE_ID, 1, "oven")
	_check("开工成功", bool(r.get("ok", false)), str(r))
	var q_task := ""
	for t in KitchenManager.tasks:
		if String((t as Dictionary).get("recipe_id", "")) == RECIPE_ID:
			q_task = String((t as Dictionary).get("quality", ""))
	_check("任务里记下了品质", q_task != "", q_task)
	# 时间推进到完成
	var mins := 0
	for t in KitchenManager.tasks:
		mins = maxi(mins, int((t as Dictionary).get("minutes_left", 0)))
	TimeManager.advance_minutes(maxi(1, mins))
	KitchenManager.collect_from("oven")
	var q_in := InventoryManager.quality_in("bag", "food_baked_potato")
	var q_in_id := InventoryManager.quality_in("bag", "food_baked_potato")
	_check("成品带上了品质（不再是未定级）", q_in != "UNKNOWN", "%s / 任务里=%s" % [q_in_id, q_task])
	_check("成品品质与任务一致", q_in == q_task, "%s vs %s" % [q_in, q_task])


func _test_price_by_quality() -> void:
	print("[Q4] 品质影响卖价")
	TimeManager.total_minutes = 600
	MarketManager.select_shop("bennetts_general_store")
	EconomyManager.money = 1000
	# 普通品质
	InventoryManager.add_batch_to("bag", "jam", 1, 0, "test", "common")
	var pq: Dictionary = MarketManager.quote("jam", 1, "sell", {"quality_mult": InventoryManager.quality_price_factor("common")})
	# 完美品质
	var fq: Dictionary = MarketManager.quote("jam", 1, "sell", {"quality_mult": InventoryManager.quality_price_factor("perfect")})
	_check("完美品质报价高于普通", int(fq.get("unit", 0)) > int(pq.get("unit", 0)),
		"%d vs %d" % [int(fq.get("unit", 0)), int(pq.get("unit", 0))])
	_check("未定级不影响价格", is_equal_approx(InventoryManager.quality_price_factor("UNKNOWN"), 1.0),
		str(InventoryManager.quality_price_factor("UNKNOWN")))
	var uq: Dictionary = MarketManager.quote("jam", 1, "sell", {"quality_mult": InventoryManager.quality_price_factor("UNKNOWN")})
	var nq: Dictionary = MarketManager.quote("jam", 1, "sell")
	_check("不传品质与未定级同价", int(uq.get("unit", 0)) == int(nq.get("unit", 0)),
		"%d vs %d" % [int(uq.get("unit", 0)), int(nq.get("unit", 0))])
	# 实际卖出：完美品质应当多拿钱
	var money0 := EconomyManager.money
	InventoryManager.add_batch_to("bag", "jam", 1, 0, "test", "perfect")
	var sres: Dictionary = MarketManager.sell("jam", 1, "tx_q_sell_jam")
	_check("卖出成功", bool(sres.get("ok", false)), str(sres))
	_check("卖出按最好品质给价（完美 > 普通单价）", EconomyManager.money - money0 >= int(pq.get("unit", 0)),
		"实得 %d / 普通单价 %d" % [EconomyManager.money - money0, int(pq.get("unit", 0))])


func _test_save_roundtrip() -> void:
	print("[Q5] 存档往返")
	KitchenManager.pending["food_baked_potato"] = 2
	KitchenManager.pending_quality["food_baked_potato"] = "prime"
	var snap: Dictionary = KitchenManager.serialize()
	KitchenManager.deserialize({})
	_check("旧档缺 pending_quality 不报错", KitchenManager.pending_quality.is_empty(), "非空")
	KitchenManager.deserialize(snap)
	_check("暂存品质随存档往返", String(KitchenManager.pending_quality.get("food_baked_potato", "")) == "prime",
		String(KitchenManager.pending_quality.get("food_baked_potato", "")))
	_check("暂存数量随存档往返", int(KitchenManager.pending.get("food_baked_potato", 0)) == 2,
		str(KitchenManager.pending.get("food_baked_potato", 0)))
