extends Node
## v1.27.0 P6：三名村镇 NPC 专属立绘 + 城镇渲染 region 坐标修复
## 覆盖：专属 PNG 存在且 32×32 / 三张互不相同且不同于复用旧帧 /
##       npcs.json 指向专属键 / TownWorld 实例化后节点用独立贴图、region 合法
## 运行：godot --headless --path <project> res://tests/test_town_npc_art.tscn

const TOWN_WORLD := preload("res://scripts/world/town_world.gd")
const T := 32
const EXPECTED := {
	"eleanor_whitaker": "npc_eleanor",
	"miles_harper": "npc_miles",
	"thomas_bennett": "npc_thomas",
}

var passed := 0
var failed := 0
var lines: Array = []
var _saved_world: Node = null


func _ready() -> void:
	print("======== 沃野纪事 村镇 NPC 专属立绘测试（v1.27.0）========")
	TimeManager.running = false
	SaveManager.suppress_auto_save = true
	SaveManager.start_new_game()
	TimeManager.total_minutes = 540
	TimeManager.world_minutes_total = 540
	_saved_world = GameManager.world
	_test_sprite_table()
	_test_png_files()
	_test_town_world_sprites()
	if GameManager.world != null and is_instance_valid(GameManager.world):
		GameManager.world.queue_free()
	GameManager.world = _saved_world
	MapRouter.handler = Callable()
	MapRouter.set_current("central_farm", "farm_spawn")
	WorldManager.set_active_map("central_farm")
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== NPC 立绘通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _md5_image(img: Image) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_MD5)
	ctx.update(img.get_data())
	return ctx.finish().hex_encode()


func _test_sprite_table() -> void:
	print("[A1] 数据表立绘键")
	var seen := {}
	for nid in EXPECTED.keys():
		var key := String(NpcManager.sprite_of(nid))
		_check("%s 使用专属立绘键" % nid, key == String(EXPECTED[nid]), "%s != %s" % [key, EXPECTED[nid]])
		_check("%s 不再复用旧帧" % nid, key != "npc_shop_clerk_xuhe" and key != "npc_dad" and key != "npc_artisan")
		seen[key] = true
	_check("三人立绘键互不相同", seen.size() == 3, str(seen))


func _test_png_files() -> void:
	print("[A2] 专属 PNG 文件与像素尺寸")
	var hashes := {}
	for nid in EXPECTED.keys():
		var key := String(EXPECTED[nid])
		var path := "res://art/%s.png" % key
		_check("%s 文件存在" % path, ResourceLoader.exists(path))
		var img := Image.new()
		var err := img.load(ProjectSettings.globalize_path(path))
		_check("%s 可解码" % path, err == OK and img != null and not img.is_empty())
		if err != OK or img == null:
			continue
		_check("%s 为 %d×%d" % [path, T, T], img.get_width() == T and img.get_height() == T,
			"%d×%d" % [img.get_width(), img.get_height()])
		_check("%s 带透明通道" % path, img.detect_alpha() != Image.ALPHA_NONE)
		_check("%s 有可见像素" % path, not img.is_invisible())
		hashes[_md5_image(img)] = nid
	_check("三张立绘互不相同", hashes.size() == 3, str(hashes))
	# 与图集里三张复用帧对比，确认不是直接拷贝旧图
	var atlas := Image.new()
	var aerr := atlas.load(ProjectSettings.globalize_path("res://art/interior.png"))
	_check("interior 图集可读", aerr == OK)
	if aerr == OK:
		var diff := true
		for ox in [128, 160, 192]:
			var crop := atlas.get_region(Rect2i(ox, 64, T, T))
			if hashes.has(_md5_image(crop)):
				diff = false
		_check("新立绘与旧复用帧像素不同", diff)


func _test_town_world_sprites() -> void:
	print("[A3] TownWorld 节点真实加载")
	var t := TOWN_WORLD.new()
	t.name = "TownNpcArtProbe"
	add_child(t)
	var nodes: Array = t.call("npc_nodes")
	_check("生成 3 个 NPC 节点", nodes.size() == 3, str(nodes.size()))
	var by_id := {}
	for n in nodes:
		if n != null and is_instance_valid(n):
			by_id[String(n.get_meta("npc_id", ""))] = n
	for nid in EXPECTED.keys():
		_check("%s 节点存在" % nid, by_id.has(nid))
		if not by_id.has(nid):
			continue
		var spr := by_id[nid] as Sprite2D
		_check("%s 是 Sprite2D" % nid, spr != null)
		if spr == null:
			continue
		_check("%s 贴图非空" % nid, spr.texture != null)
		_check("%s 不用 region" % nid, not spr.region_enabled)
		var tex_path := String(spr.texture.resource_path) if spr.texture != null else ""
		_check("%s 直接使用专属贴图" % nid, tex_path.ends_with("%s.png" % String(EXPECTED[nid])), tex_path)
		_check("%s 不再染色" % nid, spr.modulate == Color.WHITE, str(spr.modulate))
		_check("%s 位置有效" % nid, is_finite(spr.position.x) and is_finite(spr.position.y))
	t.queue_free()
