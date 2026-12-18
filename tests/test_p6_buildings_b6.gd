extends Node
## v1.31.0 P6 B6：畜牧 / 加工 / 动力 12 张建筑正式美术
## 覆盖：buildings.json 路径与占地 / 新图尺寸透明底色彩底线 /
##       art_manifest 含 B7 共 105 条 approved 与 SHA-256 同步 / 新增羊圈猪圈条目 /
##       B5 三张瓦顶顶边亮线修复后清单同步
## 运行：godot --headless --path <project> res://tests/test_p6_buildings_b6.tscn

const T := 32
const EXPECT := {
	"chicken_coop": [2, 2],
	"cow_barn": [3, 2],
	"sheep_pen": [3, 2],
	"pig_pen": [3, 2],
	"slaughterhouse": [3, 3],
	"tannery": [3, 3],
	"loom": [2, 2],
	"pickling_crocks": [2, 2],
	"windmill": [2, 2],
	"water_wheel": [2, 2],
	"auto_care_station": [2, 2],
	"compost_bin": [2, 2],
}
const B5_ROOF_FIXED := ["mill", "jam_workshop", "dryer"]

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 P6 B6 畜牧与加工建筑美术测试（v1.31.0）========")
	_test_buildings_table()
	_test_images()
	_test_manifest()
	_test_generator()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== P6 B6 建筑通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _load_buildings() -> Dictionary:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/buildings.json"))
	var out := {}
	if typeof(parsed) != TYPE_ARRAY:
		return out
	for raw in parsed:
		var b: Dictionary = raw
		out[String(b.get("id", ""))] = b
	return out


func _test_buildings_table() -> void:
	print("[B1] buildings.json 中 12 座 B6 建筑路径与占地")
	var by_id := _load_buildings()
	_check("buildings.json 可解析", not by_id.is_empty())
	_check("建筑表扩到 37 条（v1.49 追加酿酒棚）", by_id.size() == 37 and by_id.has("beehive") and by_id.has("winery"), str(by_id.size()))
	for bid in EXPECT:
		_check("%s 在 buildings.json 中" % bid, by_id.has(bid))
		if not by_id.has(bid):
			continue
		var b: Dictionary = by_id[bid]
		var expect := "res://art/building_%s.png" % bid
		_check("%s 指向正式图 %s" % [bid, expect],
			String(b.get("sprite", "")) == expect, String(b.get("sprite", "")))
		var size: Array = b.get("size", [0, 0])
		var exp: Array = EXPECT[bid]
		_check("%s 占地保持 %d×%d" % [bid, int(exp[0]), int(exp[1])],
			int(size[0]) == int(exp[0]) and int(size[1]) == int(exp[1]), str(size))


func _test_images() -> void:
	print("[B2] 新图尺寸 / 透明底 / 色彩层次")
	for bid in EXPECT:
		var path := "res://art/building_%s.png" % bid
		var im := Image.new()
		if im.load(ProjectSettings.globalize_path(path)) != OK:
			_check("%s 新图存在且可解码" % bid, false)
			continue
		_check("%s 新图存在且可解码" % bid, true)
		var exp: Array = EXPECT[bid]
		var ew := int(exp[0]) * T
		var eh := int(exp[1]) * T
		var w := im.get_width()
		var h := im.get_height()
		_check("%s 尺寸 = 占地×32（%d×%d）" % [bid, ew, eh],
			w == ew and h == eh, "实际 %d×%d" % [w, h])
		var corners_clear := true
		for c in [Vector2i(0, 0), Vector2i(w - 1, 0), Vector2i(0, h - 1), Vector2i(w - 1, h - 1)]:
			if im.get_pixel(c.x, c.y).a > 0.04:
				corners_clear = false
		_check("%s 四角透明" % bid, corners_clear)
		var opaque := 0
		var colors := {}
		for y in h:
			for x in w:
				var p := im.get_pixel(x, y)
				if p.a > 0.04:
					opaque += 1
					colors[Vector3i(int(p.r * 255), int(p.g * 255), int(p.b * 255))] = true
		var cov := float(opaque) / float(w * h)
		_check("%s 不透明占比在 18%%–85%%（%.1f%%）" % [bid, cov * 100.0],
			cov >= 0.18 and cov <= 0.85)
		_check("%s 至少有 10 种不透明颜色（实际 %d）" % [bid, colors.size()],
			colors.size() >= 10)


func _test_manifest() -> void:
	print("[B3] art_manifest 109 条 approved（B7 10 + 顾客 3）/ 路径与 SHA-256 / B5 屋顶修复同步")
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/art_manifest.json"))
	if typeof(parsed) != TYPE_DICTIONARY:
		_check("art_manifest.json 可解析", false)
		return
	var assets: Array = (parsed as Dictionary).get("assets", [])
	var approved := 0
	var ids := {}
	var dup := false
	var by_id := {}
	for raw in assets:
		var e: Dictionary = raw
		var aid := String(e.get("asset_id", ""))
		if ids.has(aid):
			dup = true
		ids[aid] = true
		if String(e.get("status", "")) == "approved":
			approved += 1
		by_id[aid] = e
	_check("清单无重复 asset_id", not dup)
	_check("清单 approved 共 109 条（B6 95 + B7 10 + 顾客 3 + 蜂箱 1）", approved == 109, str(approved))
	for bid in EXPECT:
		var aid := "art.building.%s" % bid
		_check("清单有 %s" % aid, by_id.has(aid))
		if not by_id.has(aid):
			continue
		var e: Dictionary = by_id[aid]
		var expect_path := "res://art/building_%s.png" % bid
		_check("%s 清单路径指向正式图" % aid,
			String(e.get("path", "")) == expect_path, String(e.get("path", "")))
		_check("%s 状态 approved" % aid, String(e.get("status", "")) == "approved")
		var sha := FileAccess.get_sha256(expect_path)
		_check("%s 清单 note 含当前 SHA-256" % aid,
			sha != "" and String(e.get("note", "")).contains(sha), sha)
		_check("%s note 标注 P6 B6" % aid, String(e.get("note", "")).contains("P6 B6"))
	for bid in B5_ROOF_FIXED:
		var aid := "art.facility.%s" % bid
		_check("B5 修复条目存在 %s" % aid, by_id.has(aid))
		if not by_id.has(aid):
			continue
		var sha := FileAccess.get_sha256("res://art/building_%s.png" % bid)
		_check("%s 屋顶修复后 note SHA-256 同步" % aid,
			sha != "" and String((by_id[aid] as Dictionary).get("note", "")).contains(sha), sha)


func _test_generator() -> void:
	print("[B4] B6 生成器与共享辅助函数可追溯")
	var gen_path := "res://tools/art_generation/gen_buildings_b6.py"
	_check("gen_buildings_b6.py 存在", FileAccess.file_exists(gen_path))
	var src := FileAccess.get_file_as_string(gen_path)
	for bid in EXPECT:
		_check("生成器覆盖 %s" % bid, src.contains("\"%s\"" % bid))
	_check("生成器复用 B5 辅助核心", src.contains("gen_facilities_b5"))
	var b5_src := FileAccess.get_file_as_string("res://tools/art_generation/gen_facilities_b5.py")
	_check("B5 tile_roof 不再画整段超宽顶边亮线",
		not b5_src.contains("cv.hline(x0, x1, y0, pal[4])"))