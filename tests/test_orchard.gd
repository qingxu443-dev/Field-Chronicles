extends Node
## 果园（东岸 B 地块）
##
## 验收点：不是果园用途的地块一格都种不了；买下果园后能栽、能长、能反复采；
## 采完不清株，按 regrow 天数再结一批；存档读回来仍在。

const PLOT := "parcel_east_b"
const APPLE := "apple"
const RASP := "raspberry"

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 果园测试 ========")
	TimeManager.running = false
	_fresh()
	_test_defs()
	_fresh()
	_test_parcel_gate()
	_fresh()
	_test_planting()
	_fresh()
	_test_growth_and_pick()
	_fresh()
	_test_regrow()
	_fresh()
	_test_harvest_all()
	_fresh()
	_test_save_roundtrip()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 果园通过 %d / 失败 %d ========" % [passed, failed])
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
	BuildingManager.deserialize({"placements": []})
	OrchardManager.reset_new_game()


func _own_plot() -> void:
	RegionManager.unlock("hills", "test")
	var r := LandService.buy_parcel(PLOT)
	if not bool(r.get("ok", false)):
		push_error("买地失败：%s" % String(r.get("reason", "")))


func _saplings(n: int, pid: String = APPLE) -> void:
	InventoryManager.add_to("warehouse", "sapling_%s" % pid, n)


# ---------------------------------------------------------------- O1 定义
func _test_defs() -> void:
	print("[O1] 植物定义")
	_check("七种果园植物", OrchardManager.plant_ids().size() == 7, str(OrchardManager.plant_ids().size()))
	for pid in ["apple", "pear", "cherry", "plum", "raspberry", "blackcurrant", "blueberry"]:
		if OrchardManager.plant_def(pid).is_empty():
			_check("缺少 %s" % pid, false)
	_check("苹果是果树", String(OrchardManager.plant_def(APPLE).get("kind", "")) == "tree")
	_check("树莓是灌木", String(OrchardManager.plant_def(RASP).get("kind", "")) == "bush")
	_check("苗与果子命名有约定",
		OrchardManager.sapling_item(APPLE) == "sapling_apple"
		and OrchardManager.produce_item(APPLE) == "fruit_apple")
	_check("苗是已注册物品", not InventoryManager.get_def("sapling_apple").is_empty())
	_check("果子是已注册物品", not InventoryManager.get_def("fruit_apple").is_empty())


# ---------------------------------------------------------------- O2 地块门槛
func _test_parcel_gate() -> void:
	print("[O2] 只认果园地块")
	var cell := Vector2i(56, 30)
	_saplings(2)
	_check("没买地时这块地不算果园", not OrchardManager.parcel_allows_orchard(cell))
	var r0 := OrchardManager.plant(cell, APPLE)
	_check("没买地种不下", not bool(r0.get("ok", true)), String(r0.get("message", "")))
	_own_plot()
	_check("买下后认成果园", OrchardManager.parcel_allows_orchard(cell))
	# 农田地块（东岸 C）不能种果树
	var field := Vector2i(56, 44)
	_check("农田地块不是果园", not OrchardManager.parcel_allows_orchard(field))
	_check("农田地块种不了果树", not bool(OrchardManager.plant(field, APPLE).get("ok", true)))
	# 老农场也不是果园
	_check("老农场不是果园", not OrchardManager.parcel_allows_orchard(Vector2i(12, 12)))


# ---------------------------------------------------------------- O3 栽种
func _test_planting() -> void:
	print("[O3] 栽种扣苗")
	_own_plot()
	_saplings(1)
	var before := InventoryManager.count_in("warehouse", "sapling_apple")
	var cell := Vector2i(56, 30)
	var r := OrchardManager.plant(cell, APPLE)
	_check("果园里能栽苹果", bool(r.get("ok", false)), String(r.get("message", "")))
	_check("苗扣掉一株", InventoryManager.count_in("warehouse", "sapling_apple") == before - 1,
		"%d→%d" % [before, InventoryManager.count_in("warehouse", "sapling_apple")])
	_check("格子上记下了植株", OrchardManager.has_plant(cell))
	_check("同一格不能再栽", not bool(OrchardManager.plant(cell, APPLE).get("ok", true)))
	_check("没苗就栽不了", not bool(OrchardManager.plant(Vector2i(57, 30), APPLE).get("ok", true)))


# ---------------------------------------------------------------- O4 生长与采收
func _test_growth_and_pick() -> void:
	print("[O4] 长到结果才能采")
	_own_plot()
	_saplings(1)
	var cell := Vector2i(56, 30)
	OrchardManager.plant(cell, APPLE)
	_check("刚种下不是成熟", not OrchardManager.is_mature(cell))
	_check("刚种下不能采", not bool(OrchardManager.harvest(cell).get("ok", true)))
	_check("成长进度为 0", absf(OrchardManager.growth(cell)) < 0.01, str(OrchardManager.growth(cell)))
	var need := int(OrchardManager.plant_def(APPLE).get("grow_days", 0))
	TimeManager.day_index += need - 1
	_check("差一天还没熟", not OrchardManager.is_mature(cell), "growth=%.2f" % OrchardManager.growth(cell))
	TimeManager.day_index += 1
	_check("到天数就熟了", OrchardManager.is_mature(cell))
	_check("熟了就能采", OrchardManager.is_ready(cell))
	var yield_n := int(OrchardManager.plant_def(APPLE).get("yield", 0))
	var r := OrchardManager.harvest(cell)
	_check("采到了果子", bool(r.get("ok", false)), String(r.get("message", "")))
	_check("背包拿到苹果", InventoryManager.count_in("bag", "fruit_apple") == yield_n,
		"%d/%d" % [InventoryManager.count_in("bag", "fruit_apple"), yield_n])
	_check("采完树还在", OrchardManager.has_plant(cell))


# ---------------------------------------------------------------- O5 再结果
func _test_regrow() -> void:
	print("[O5] 采完按天再结")
	_own_plot()
	_saplings(1)
	var cell := Vector2i(56, 30)
	OrchardManager.plant(cell, APPLE)
	var need := int(OrchardManager.plant_def(APPLE).get("grow_days", 0))
	TimeManager.day_index += need
	OrchardManager.harvest(cell)
	_check("刚采完不能马上再采", not OrchardManager.is_ready(cell))
	var regrow := int(OrchardManager.plant_def(APPLE).get("regrow_days", 0))
	_check("剩余天数等于 regrow", OrchardManager.days_to_ready(cell) == regrow,
		"%d/%d" % [OrchardManager.days_to_ready(cell), regrow])
	TimeManager.day_index += regrow - 1
	_check("差一天还采不了", not OrchardManager.is_ready(cell))
	TimeManager.day_index += 1
	_check("到天数又能采", OrchardManager.is_ready(cell))
	_check("第二批也能采下来", bool(OrchardManager.harvest(cell).get("ok", false)))
	_check("第二采的总量翻倍",
		InventoryManager.count_in("bag", "fruit_apple") == int(OrchardManager.plant_def(APPLE).get("yield", 0)) * 2,
		str(InventoryManager.count_in("bag", "fruit_apple")))


# ---------------------------------------------------------------- O6 全部采收
func _test_harvest_all() -> void:
	print("[O6] 一片一起采")
	_own_plot()
	_saplings(3)
	var cells := [Vector2i(56, 30), Vector2i(57, 30), Vector2i(58, 30)]
	for c in cells:
		OrchardManager.plant(c, APPLE)
	var need := int(OrchardManager.plant_def(APPLE).get("grow_days", 0))
	TimeManager.day_index += need
	_check("三株都结果", OrchardManager.ready_count() == 3, str(OrchardManager.ready_count()))
	var r := OrchardManager.harvest_all(PLOT)
	_check("一次采到三株的量", int(r.get("total", 0)) == int(OrchardManager.plant_def(APPLE).get("yield", 0)) * 3,
		str(r.get("total", 0)))
	_check("采完没有可采的了", OrchardManager.ready_count() == 0, str(OrchardManager.ready_count()))
	_check("统计按果子分类", int((r.get("gained", {}) as Dictionary).get("fruit_apple", 0)) > 0,
		str(r.get("gained", {})))


# ---------------------------------------------------------------- O7 存档
func _test_save_roundtrip() -> void:
	print("[O7] 存档读回")
	_own_plot()
	_saplings(2)
	var cell := Vector2i(56, 30)
	OrchardManager.plant(cell, APPLE)
	var need := int(OrchardManager.plant_def(APPLE).get("grow_days", 0))
	TimeManager.day_index += need
	OrchardManager.harvest(cell)
	var snap: Dictionary = OrchardManager.serialize()
	OrchardManager.reset_new_game()
	_check("重置后没有树", OrchardManager.plants.is_empty())
	OrchardManager.deserialize(snap)
	_check("读档后树还在", OrchardManager.has_plant(cell))
	var p := OrchardManager.plant_at(cell)
	_check("读档后记得采过几次", int(p.get("harvests", 0)) == 1, str(p.get("harvests", 0)))
	_check("读档后仍在 regrow 计时", OrchardManager.days_to_ready(cell) > 0,
		str(OrchardManager.days_to_ready(cell)))
	# 定义里没有的植物直接丢弃，不留查不到名字的树
	OrchardManager.deserialize({"version": 1, "plants": {"1,1": {"id": "unobtainium", "day": 0, "last": 0, "harvests": 0}}})
	_check("未知植物被丢掉", OrchardManager.plants.is_empty())