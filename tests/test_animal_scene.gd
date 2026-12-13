extends Node
## 畜牧场景实体测试：畜舍落位后 AnimalWorld 生成可触摸的鸡/牛。
## 运行：godot --headless --path <project> res://tests/test_animal_scene.tscn

const AnimalWorld := preload("res://scripts/world/animal_world.gd")

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 畜牧场景测试 ========")
	TimeManager.running = false
	SaveManager.start_new_game()
	TimeManager.day_index = 1
	EconomyManager.money = 2000
	BuildingManager.force_place("chicken_coop", Vector2i(16, 28))
	var root := Node2D.new()
	add_child(root)
	var aw: Node = AnimalWorld.new()
	add_child(aw)
	aw.call("setup", root)
	_check("没有动物时场景为空", int(aw.call("animal_count")) == 0)
	var buy := AnimalManager.buy("chicken")
	_check("买鸡成功", bool(buy.get("ok", false)), String(buy.get("reason", "")))
	aw.call("rebuild")
	_check("鸡舍建好后场景出现 1 只鸡", int(aw.call("animal_count")) == 1, str(aw.call("animal_count")))
	var sprite: Node2D = aw.call("nearest", WorldManager.cell_to_world(Vector2i(17, 30)), 400.0).get("node", null)
	_check("能在鸡舍附近找到鸡", sprite != null)
	var near: Dictionary = aw.call("nearest", sprite.global_position, 40.0)
	_check("靠近后提示看看母鸡", String(near.get("prompt", "")) == "看看母鸡 1", String(near.get("prompt", "")))
	BuildingManager.remove_building("chicken_coop")
	aw.call("rebuild")
	_check("拆掉鸡舍后场景清空", int(aw.call("animal_count")) == 0, str(aw.call("animal_count")))
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 畜牧场景通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(label: String, ok: bool, detail: String = "") -> void:
	if ok:
		passed += 1
		lines.append("  [PASS] " + label)
	else:
		failed += 1
		lines.append("  [FAIL] " + label + (" | " + detail if detail != "" else ""))
