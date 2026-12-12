extends SceneTree
## 导出 D5 交互目标矩阵（Markdown 表格），用于阶段报告与人工核对
## 用法：godot --headless --path <project> -s tools/dump_interaction_matrix.gd

func _initialize() -> void:
	var R = load("res://scripts/systems/interaction_router.gd").new()
	R.reload()
	var rows: Array = R.matrix()
	print("| # | action_id | 类型 | 分类 | 房间 | 业务 | 所需服务 | 前置条件 | 成功反馈 | 失败反馈 | 存档字段 |")
	print("|---|---|---|---|---|---|---|---|---|---|---|")
	var i := 0
	for row in rows:
		i += 1
		var r: Dictionary = row
		print("| %d | `%s` | `%s` | %s | %s | %s | %s | %s | %s | %s | `%s` |" % [
			i, r["action_id"], r["action_type"], r["category"], r["room"],
			r["business"], r["service"], r["prerequisite"], r["ok_feedback"], r["fail_feedback"], r["save_field"],
		])
	print("-- 合计 %d 个目标，重复 ID %d 个" % [rows.size(), R.duplicate_ids().size()])
	var all: Dictionary = R.check_all_rooms()
	print("-- 房间结构检查 ok=%s" % str(all.get("ok", false)))
	R.free()
	quit(0)
