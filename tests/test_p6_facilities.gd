extends Node
## v1.30.0 P6 B5：水肥与加工设施正式美术替换占位图
## 覆盖：10 个设施不再引用 water_placeholders / 新图尺寸与占地一致 /
##       透明底与像素质感底线 / 美术清单路径与 SHA-256 同步 / 占位基线保留
## 运行：godot --headless --path <project> res://tests/test_p6_facilities.tscn

const T := 32
const FACILITIES := [
	"water_pump", "water_tank", "water_sprinkler", "water_pipe", "water_valve",
	"seed_drill", "harvester", "mill", "jam_workshop", "dryer",
]

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 P6 B5 设施正式美术测试（v1.30.0）========")
	_test_buildings_table()
	_test_images()
	_test_manifest()
	_test_placeholder_baseline()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== P6 B5 设施通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _test_buildings_table() -> void:
	print("[A1] buildings.json 不再引用占位图")
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/buildings.json"))
	if typeof(parsed) != TYPE_ARRAY:
		_check("buildings.json 可解析", false)
		return
	var by_id := {}
	var leftovers: Array = []
	for raw in parsed:
		var b: Dictionary = raw
		var bid := String(b.get("id", ""))
		by_id[bid] = b
		var sp := String(b.get("sprite", ""))
		if sp.contains("water_placeholders/"):
			leftovers.append(bid)
	_check("全表无建筑再引用 water_placeholders/", leftovers.is_empty(), str(leftovers))
	_check("建筑表扩到 37 条（v1.49 追加酿酒棚）", parsed.size() == 37, str(parsed.size()))
	for bid in FACILITIES:
		_check("%s 在 buildings.json 中" % bid, by_id.has(bid))
		if not by_id.has(bid):
			continue
		var b: Dictionary = by_id[bid]
		var expect := "res://art/building_%s.png" % bid
		_check("%s 指向新正式图 %s" % [bid, expect], String(b.get("sprite", "")) == expect,
			String(b.get("sprite", "")))
		var size: Array = b.get("size", [0, 0])
		var expect_w := int(size[0]) * T
		var expect_h := int(size[1]) * T
		_check("%s 占地尺寸记录为 %d×%d" % [bid, expect_w, expect_h],
			expect_w > 0 and expect_h > 0 and (expect_w == 32 or expect_w == 64) and expect_w == expect_h,
			"%d×%d" % [expect_w, expect_h])


func _test_images() -> void:
	print("[A2] 新图尺寸 / 透明底 / 色彩层次")
	for bid in FACILITIES:
		var path := "res://art/building_%s.png" % bid
		var im := Image.new()
		if im.load(ProjectSettings.globalize_path(path)) != OK:
			_check("%s 新图存在且可解码" % bid, false)
			continue
		_check("%s 新图存在且可解码" % bid, true)
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/buildings.json"))
		var size_arr: Array = [0, 0]
		for raw in parsed:
			if String((raw as Dictionary).get("id", "")) == bid:
				size_arr = (raw as Dictionary).get("size", [0, 0])
				break
		var w := im.get_width()
		var h := im.get_height()
		_check("%s 尺寸 = 占地×32（%d×%d）" % [bid, int(size_arr[0]) * T, int(size_arr[1]) * T],
			w == int(size_arr[0]) * T and h == int(size_arr[1]) * T, "实际 %d×%d" % [w, h])
		# 四角透明：新图是独立建筑精灵，不铺满整格
		var corners_clear := true
		for c in [Vector2i(0, 0), Vector2i(w - 1, 0), Vector2i(0, h - 1), Vector2i(w - 1, h - 1)]:
			if im.get_pixel(c.x, c.y).a > 0.04:
				corners_clear = false
		_check("%s 四角透明" % bid, corners_clear)
		# 不透明占比与颜色数：排除空图 / 纯色块
		var opaque := 0
		var colors := {}
		for y in h:
			for x in w:
				var p := im.get_pixel(x, y)
				if p.a > 0.04:
					opaque += 1
					colors[Vector3i(int(p.r * 255), int(p.g * 255), int(p.b * 255))] = true
		var cov := float(opaque) / float(w * h)
		_check("%s 不透明占比在 18%%–85%%（%.1f%%）" % [bid, cov * 100.0], cov >= 0.18 and cov <= 0.85)
		_check("%s 至少有 10 种不透明颜色（实际 %d）" % [bid, colors.size()], colors.size() >= 10)


func _test_manifest() -> void:
	print("[A3] 美术清单路径与 SHA-256")
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/art_manifest.json"))
	if typeof(parsed) != TYPE_DICTIONARY:
		_check("art_manifest.json 可解析", false)
		return
	var by_id := {}
	for raw in (parsed as Dictionary).get("assets", []):
		var e: Dictionary = raw
		by_id[String(e.get("asset_id", ""))] = e
	for bid in FACILITIES:
		var aid := "art.facility.%s" % bid
		_check("清单有 %s" % aid, by_id.has(aid))
		if not by_id.has(aid):
			continue
		var e: Dictionary = by_id[aid]
		var expect_path := "res://art/building_%s.png" % bid
		_check("%s 清单路径指向新图" % aid, String(e.get("path", "")) == expect_path,
			String(e.get("path", "")))
		_check("%s 状态 approved" % aid, String(e.get("status", "")) == "approved")
		var sha := FileAccess.get_sha256(expect_path)
		_check("%s 清单 note 含当前 SHA-256" % aid,
			sha != "" and String(e.get("note", "")).contains(sha), sha)
		_check("%s note 标注 P6 B5" % aid, String(e.get("note", "")).contains("P6 B5"))


func _test_placeholder_baseline() -> void:
	print("[A4] 占位基线不被删除")
	_check("water_placeholders/README.md 保留", FileAccess.file_exists("res://art/water_placeholders/README.md"))
	_check("windmill_placeholder.png 保留（artgen 回归基线）",
		FileAccess.file_exists("res://art/water_placeholders/windmill_placeholder.png"))
	_check("water_wheel_placeholder.png 保留（artgen 回归基线）",
		FileAccess.file_exists("res://art/water_placeholders/water_wheel_placeholder.png"))
	for bid in FACILITIES:
		_check("%s 旧占位图文件仍存在" % bid,
			FileAccess.file_exists("res://art/water_placeholders/%s_placeholder.png" % bid))