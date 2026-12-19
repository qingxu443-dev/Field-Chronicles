extends Node
## 启动续档：自动存档槽（0）有档就续上，没档才开新农场；显式槽位优先。
## 运行：godot --headless --path <project> res://tests/test_boot_resume.tscn

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 启动续档测试 ========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	for slot in range(0, 3):
		SaveManager.delete_slot(slot)

	_check("没有存档时不续档", SaveManager.startup_slot() == -1)

	SaveManager.start_new_game()
	TimeManager.day_index = 7
	var sv := SaveManager.save_game(0, true)
	_check("自动档写入成功", bool(sv.get("ok", false)), String(sv.get("message", "")))
	_check("槽 0 有档", SaveManager.has_save(0))
	_check("有档时默认续 slot 0", SaveManager.startup_slot() == 0)
	_check("显式槽位优先", SaveManager.startup_slot(2) == 2)
	_check("非法槽位回落到自动档", SaveManager.startup_slot(99) == 0)

	SaveManager.delete_slot(0)
	_check("删档后回到新农场", SaveManager.startup_slot() == -1)

	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 启动续档通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])
