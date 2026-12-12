extends SceneTree

func _init() -> void:
	var w: Node = load("res://scripts/world/interior_world.gd").new()
	get_root().add_child(w)
	for id in ["shop", "house"]:
		var ok: bool = w.call("build", id)
		print("=== ", id, " ok=", ok)
		for c in w.get_node("Entities").get_children():
			if c is Sprite2D:
				var s: Sprite2D = c
				print("  ", s.name, " pos=", s.position, " region=", s.region_rect, " scale=", s.scale)
	quit()
