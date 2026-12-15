extends Node
## KX-8 性能压测：满地块 308 株 × 10 天生长模拟（每日 1440 分钟一次 grow_pass）
## 协议与 v1.5.0 定下的基线一致：<= 4.0s 算通过，<= 2.5s 算良好（本机 llvmpipe / headless）。
## 运行：godot --headless --path <project> res://tests/bench_crop_scale.tscn

var passed := 0
var failed := 0
var lines: Array = []

const CELLS := 308
const DAYS := 10
const BUDGET_MS := 4000
const GOOD_MS := 2500


func _ready() -> void:
	print("======== 沃野纪事 作物生长压测（KX-8）=======")
	TimeManager.running = false
	TimeManager.day_index = 0
	TimeManager.day = 1
	TimeManager.season = 1
	TimeManager.year = 1
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	SoilManager.cells.clear()
	# 铺满：29 种作物轮着种，一格里一株，覆盖单轮/多轮/多年生三条分支
	var crops: Array = []
	var f := FileAccess.get_file_as_string("res://data/crops.json")
	var arr: Variant = JSON.parse_string(f)
	if typeof(arr) == TYPE_ARRAY:
		for c in (arr as Array):
			crops.append(String((c as Dictionary).get("id", "")))
	# 用 deserialize 造地块：SoilCell 是 soil_manager 的内部类，测试里不能直接 new，
	# 而 deserialize 正是读档走的同一条路径，压测它才代表真实情况
	var raw_cells: Array = []
	var idx := 0
	for y in range(0, 20):
		for x in range(0, 20):
			if raw_cells.size() >= CELLS:
				break
			var cid := String(crops[idx % crops.size()])
			idx += 1
			raw_cells.append({"c": [2 + x, 2 + y], "t": true, "s": "loam", "m": 0.8, "f": 1.0,
				"n": 60.0, "p": 40.0, "k": 40.0, "om": 3.0, "ph": 6.5,
				"id": cid, "g": 0.02, "pd": 0, "hr": 0, "rot": 0, "var": ""})
		if raw_cells.size() >= CELLS:
			break
	SoilManager.deserialize({"cells": raw_cells, "rect": [0, 0, 60, 60]})
	_check("铺满 %d 株" % CELLS, SoilManager.cells.size() == CELLS, str(SoilManager.cells.size()))

	# 预热一次，避开首次脚本/JIT 抖动
	CropManager.grow_pass(1.0, 20.0)

	var t0 := Time.get_ticks_msec()
	var changes := 0
	for d in range(DAYS):
		var changed: Array = CropManager.grow_pass(1440.0, 20.0)
		changes += changed.size()
	var cost := Time.get_ticks_msec() - t0
	var per_day := float(cost) / float(DAYS)
	print("[bench] %d 株 × %d 天 = %d ms，单日 %.2f ms，变更事件 %d 条" % [
		CELLS, DAYS, cost, per_day, changes])
	_check("10 天总耗时 <= %d ms（实测 %d）" % [BUDGET_MS, cost], cost <= BUDGET_MS, str(cost))
	_check("良好线 <= %d ms（实测 %d）" % [GOOD_MS, cost], cost <= GOOD_MS, str(cost))
	_check("模拟真的在跑（有变更事件）", changes > 0, str(changes))

	# 存档序列化也要过一遍：308 株的 JSON 不能慢到卡读档
	var t1 := Time.get_ticks_msec()
	var raw := SoilManager.serialize()
	var enc := JSON.stringify(raw, "", false)
	var t_ser := Time.get_ticks_msec() - t1
	print("[bench] 土壤序列化 %d ms，JSON %d KB" % [t_ser, enc.length() / 1024])
	_check("序列化 <= 300 ms（实测 %d）" % t_ser, t_ser <= 300, str(t_ser))
	_check("JSON 体积 < 1200 KB", enc.length() / 1024 < 1200, str(enc.length() / 1024))

	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 生长压测通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])