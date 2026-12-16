extends Node
## 命令行生成满配演示存档，并导出 .fcsave。
##
## 运行：godot --headless --path . res://tools/make_demo_save.tscn
## 产出：user://saves/slot_1.json 与 user://field_chronicles_demo.fcsave
##
## 构建逻辑在 scripts/core/demo_save_builder.gd，游戏内"存档管理 → 生成演示存档"
## 走的是同一个函数，保证两边结果一致。

const SLOT := 1

func _ready() -> void:
	print("======== 生成满配演示存档 ========")
	var builder = load("res://scripts/core/demo_save_builder.gd").new()
	var r: Dictionary = builder.build(SLOT)
	if not bool(r.get("ok", false)):
		print("失败：", String(r.get("message", "")))
		get_tree().quit(1)
		return

	# 导出 .fcsave（方便在没有内建入口的旧版本上手动导入）
	var txt := FileAccess.get_file_as_string(SaveManager.slot_path(SLOT))
	var pack: Dictionary = SaveArchive.pack(txt, {
		"game_version": String(ProjectSettings.get_setting("application/config/version", "0.0.0")),
		"save_schema_version": SaveManager.SAVE_VERSION,
	})
	if bool(pack.get("ok", false)):
		var out := "user://field_chronicles_demo.fcsave"
		var f := FileAccess.open(out, FileAccess.WRITE)
		f.store_buffer(pack.get("bytes"))
		f.close()
		print("  · 导出 ", ProjectSettings.globalize_path(out))
	else:
		print("  · 导出失败：", String(pack.get("message", "")))
	print("======== 完成 ========")
	get_tree().quit(0)
