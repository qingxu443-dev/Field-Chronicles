extends Node
## 温室（farm_greenhouse）测试
## 语义：温室建好后，覆盖范围内的地块不看季节、夜间温度有下限；
##      覆盖范围之外的地块完全不受影响（不能变成"整块田都四季常青"）。
## 运行：godot --headless --path <project> res://tests/test_greenhouse.tscn

var passed := 0
var failed := 0
var lines: Array = []
const FARM := Rect2i(9, 10, 18, 11)
const GH := Rect2i(9, 10, 6, 4)
const INSIDE := Vector2i(10, 11)
const OUTSIDE := Vector2i(20, 15)


func _ready() -> void:
	print("======== 沃野纪事 温室测试 ========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	_test_config()
	_fresh()
	_test_no_greenhouse()
	_fresh()
	_test_after_build()
	_fresh()
	_test_growth()
	_fresh()
	_test_bounds()
	_fresh()
	_test_save()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 温室通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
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
	EconomyManager.money = 9000
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	ConstructionManager.reset()
	BuildingManager.deserialize({"placements": []})
	SoilManager.deserialize({"farm_rect": [FARM.position.x, FARM.position.y, FARM.size.x, FARM.size.y]})
	SoilManager.build_farm(FARM)


# ---------------------------------------------------------------- G1 配置
func _test_config() -> void:
	print("[G1] 配置")
	var p := ConstructionManager.project("farm_greenhouse")
	_check("温室工程已登记", not p.is_empty())
	_check("效果是 greenhouse", String(p.get("effect", {}).get("type", "")) == "greenhouse")
	var rect_in: Array = p.get("effect", {}).get("rect", [])
	_check("占地 6×4", rect_in.size() == 4 and int(rect_in[2]) == 6 and int(rect_in[3]) == 4, str(rect_in))
	_check("温度下限 12", is_equal_approx(float(p.get("effect", {}).get("temp_floor", 0.0)), 12.0))
	_check("要价 2200", int(p.get("cost", 0)) == 2200, str(p.get("cost", 0)))
	_check("依赖工坊", (p.get("requires", []) as Array).has("workshop_build"))
	_check("温室在农场范围内", FARM.encloses(GH))


# ---------------------------------------------------------------- G2 没建之前
func _test_no_greenhouse() -> void:
	print("[G2] 没建之前一切照旧")
	_check("没有温室范围", SoilManager.greenhouse_rect.size.x == 0)
	_check("范围内也不算温室", not SoilManager.in_greenhouse(INSIDE))
	TimeManager.season = 3  # 冬
	var blocked := true
	for cid in CropManager.defs.keys():
		if (CropManager.get_def(String(cid)).get("season", []) as Array).has(3):
			continue
		blocked = not CropManager.can_plant_season(String(cid), INSIDE)
		_check("冬天温室没建时该作物仍按季节拒种 %s" % cid, blocked)
		break
	SoilManager.build_farm(FARM)
	_check("冬天非温室的格子仍是冻土（不额外放行）", not SoilManager.in_greenhouse(OUTSIDE))


# ---------------------------------------------------------------- G3 建好之后
func _test_after_build() -> void:
	print("[G3] 建好之后")
	InventoryManager.add_item("timber", 60)
	InventoryManager.add_item("stone", 40)
	InventoryManager.add_item("plank", 20)
	ConstructionManager.completed["workshop_build"] = {"day": 0, "at": 0, "order": "migrated"}
	ConstructionManager.reconcile()
	_check("工坊建好后温室可接", ConstructionManager.status_of("farm_greenhouse") == "available",
		ConstructionManager.status_of("farm_greenhouse"))
	var o := ConstructionManager.create_order("farm_greenhouse")
	_check("接单成功", bool(o.get("ok", false)), String(o.get("message", "")))
	var oid := String(o.get("order_id", ""))
	ConstructionManager.deliver(oid, "timber")
	ConstructionManager.deliver(oid, "stone")
	ConstructionManager.deliver(oid, "plank")
	_check("材料齐", ConstructionManager.materials_ready(oid))
	var money0 := int(EconomyManager.money)
	_check("开工成功", bool(ConstructionManager.start(oid).get("ok", false)))
	_check("开工扣 2200", int(EconomyManager.money) == money0 - 2200)
	var mins := ConstructionManager.duration_minutes("farm_greenhouse")
	TimeManager.advance_minutes(mins - 1)
	_check("差 1 分钟还没温室", not SoilManager.in_greenhouse(INSIDE))
	TimeManager.advance_minutes(1)
	_check("完工后范围内是温室", SoilManager.in_greenhouse(INSIDE))
	_check("温度下限 12", is_equal_approx(SoilManager.greenhouse_temp_floor, 12.0))
	_check("完工记录写入", ConstructionManager.completed.has("farm_greenhouse"))


# ---------------------------------------------------------------- G4 生长与季节
func _test_growth() -> void:
	print("[G4] 温室里真能长")
	SoilManager.build_greenhouse(GH, 12.0)
	TimeManager.season = 3
	SoilManager.till(INSIDE)
	SoilManager.till(OUTSIDE)
	SoilManager.set_crop(INSIDE, "wheat", 0)
	SoilManager.set_crop(OUTSIDE, "wheat", 0)
	var inside_cell = SoilManager.get_cell(INSIDE)
	var outside_cell = SoilManager.get_cell(OUTSIDE)
	_check("两格都种上了", inside_cell.crop_id == "wheat" and outside_cell.crop_id == "wheat")
	_check("冬天温室里能种小麦", CropManager.can_plant_season("wheat", INSIDE))
	_check("温室温度托底 12℃", maxf(3.0, SoilManager.greenhouse_temp_floor) == 12.0)
	var before_in := float(inside_cell.growth)
	var before_out := float(outside_cell.growth)
	# 3℃ 冷天，湿度充足，跑 6 小时
	inside_cell.moisture = 0.8
	outside_cell.moisture = 0.8
	CropManager.grow_pass(360.0, 3.0)
	var d_in := float(inside_cell.growth) - before_in
	var d_out := float(outside_cell.growth) - before_out
	_check("温室里在长", d_in > 0.0, "%.6f" % d_in)
	_check("温室里比温室外长得快", d_in > d_out, "%.6f vs %.6f" % [d_in, d_out])
	# 关键不变量：3℃ 与 12℃ 下温室里的增量完全一致（温度被托到 12），
	# 而温室外的 3℃ 明显慢于 12℃。冷天只是变慢、不是停摆，这是既有规则，不改。
	inside_cell.growth = before_in
	outside_cell.growth = before_out
	CropManager.grow_pass(360.0, 12.0)
	var d_in12 := float(inside_cell.growth) - before_in
	var d_out12 := float(outside_cell.growth) - before_out
	_check("温室里 3℃ 与 12℃ 增量一致", is_equal_approx(d_in, d_in12), "%.6f vs %.6f" % [d_in, d_in12])
	_check("温室外 3℃ 确实比 12℃ 慢", d_out < d_out12, "%.6f vs %.6f" % [d_out, d_out12])


# ---------------------------------------------------------------- G5 边界
func _test_bounds() -> void:
	print("[G5] 范围边界")
	SoilManager.build_greenhouse(GH, 12.0)
	_check("左下角在范围内", SoilManager.in_greenhouse(Vector2i(9, 10)))
	_check("右上角最后一格在范围内", SoilManager.in_greenhouse(Vector2i(14, 13)))
	_check("右边界外一格不算", not SoilManager.in_greenhouse(Vector2i(15, 13)))
	_check("下边界外一格不算", not SoilManager.in_greenhouse(Vector2i(14, 14)))
	_check("地图远处不算", not SoilManager.in_greenhouse(Vector2i(40, 40)))


# ---------------------------------------------------------------- G6 存档
func _test_save() -> void:
	print("[G6] 存档")
	SoilManager.build_greenhouse(GH, 12.0)
	var block := SoilManager.serialize()
	_check("序列化带 greenhouse 段", (block as Dictionary).has("greenhouse"))
	SoilManager.build_farm(FARM)
	SoilManager.deserialize({"farm_rect": [FARM.position.x, FARM.position.y, FARM.size.x, FARM.size.y], "cells": []})
	_check("没有温室段的老档读进来是没温室", not SoilManager.in_greenhouse(INSIDE))
	SoilManager.deserialize(block)
	_check("读档恢复温室范围", SoilManager.in_greenhouse(INSIDE))
	_check("读档恢复温度下限", is_equal_approx(SoilManager.greenhouse_temp_floor, 12.0))
	# 只有完工记录、没有土壤段的老档：reconcile 补范围
	SoilManager.deserialize({"farm_rect": [FARM.position.x, FARM.position.y, FARM.size.x, FARM.size.y], "cells": []})
	ConstructionManager.completed["farm_greenhouse"] = {"day": 0, "at": 0, "order": "migrated"}
	ConstructionManager.reconcile()
	_check("只有完工记录也能补出温室", SoilManager.in_greenhouse(INSIDE))
