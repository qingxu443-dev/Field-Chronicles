extends SceneTree
## 命令行入口：
## godot --headless --path . -s tools/artgen_run.gd -- res://tools/art_generation/recipes/terrain_preview_default.json

const Executor = preload("res://tools/art_generation/core/artgen_executor.gd")


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var recipe := "res://tools/art_generation/recipes/terrain_preview_default.json"
	if not args.is_empty() and String(args[0]).begins_with("res://"):
		recipe = String(args[0])
	var result := Executor.execute(recipe)
	if bool(result.get("ok", false)):
		print(JSON.stringify(result.get("report", {}), "  "))
		quit(0)
	else:
		printerr(JSON.stringify(result, "  "))
		quit(1)
