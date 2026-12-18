extends Node
## D13 美术素材一致性测试
## 覆盖《UI 美术升级｜已下载素材包映射与开发实施规格》的验收底线：
##   1. 图集尺寸/格数与代码常量一致（地形 8×4、土壤 6×3、作物 8×6、物件 6×4 大格…）
##   2. 四季地形四张齐全，布局一致，没有空瓦片
##   3. 室内清单覆盖 data/interiors*.json 里用到的每一个名称，坐标落在图集内且非空
##   4. 物品缩略图覆盖全部道具/特产，以及每种作物的 crop_*/seed_* 图标
##   5. 作物阶段数不超过图集行数（6），不会出现「成熟后空白」
## 运行：godot --headless --path <project> res://tests/test_art_assets.tscn

const T := 32
const OBJ := 64

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 美术素材一致性测试（D13）========")
	_test_geometry()
	_test_terrain_seasons()
	_test_no_empty_cells()
	_test_buildings()
	_test_interior_manifest()
	_test_item_icons()
	_test_crop_stages()
	_test_shadows()
	_test_player_facing()
	_test_wide_furniture()
	_test_dedicated_crop_art()
	_test_ui_kit()
	_test_season_grass_contrast()
	_test_asset_manifest()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 美术素材通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _img(path: String) -> Image:
	var im := Image.new()
	if im.load(ProjectSettings.globalize_path(path)) != OK:
		return null
	return im


func _test_geometry() -> void:
	var cases := [
		["res://art/terrain_spring.png", 8 * T, 4 * T],
		["res://art/soil.png", 6 * T, 3 * T],
		["res://art/crops.png", 26 * T, 6 * T],
		["res://art/objects.png", 6 * OBJ, 4 * OBJ],
		["res://art/player.png", 4 * T, 4 * T],
		["res://art/icons.png", 6 * T, T],
		["res://art/item_icons.png", 8 * T, _item_icon_rows() * T],
		["res://art/interior.png", 12 * T, 9 * T],
	]
	for c in cases:
		var im := _img(String(c[0]))
		if im == null:
			_check("图集存在 %s" % c[0], false)
			continue
		_check("%s = %d×%d" % [String(c[0]).get_file(), int(c[1]), int(c[2])],
			im.get_width() == int(c[1]) and im.get_height() == int(c[2]),
			"实际 %d×%d" % [im.get_width(), im.get_height()])


## 图标图集行数跟着 art/item_icons.json 的最大 y 走：新增物品图标不用再改断言
func _item_icon_rows() -> int:
	var man: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://art/item_icons.json"))
	if typeof(man) != TYPE_DICTIONARY:
		return 18
	var rows := 1
	for v in (man as Dictionary).values():
		if typeof(v) == TYPE_ARRAY and (v as Array).size() >= 2:
			rows = maxi(rows, int((v as Array)[1]) / T + 1)
	return maxi(rows, 18)


func _test_terrain_seasons() -> void:
	var ref: Image = null
	for season in ["spring", "summer", "autumn", "winter"]:
		var im := _img("res://art/terrain_%s.png" % season)
		_check("四季地形 %s 存在" % season, im != null)
		if im == null:
			continue
		if ref == null:
			ref = im
		else:
			_check("四季地形 %s 布局与春季一致" % season, im.get_size() == ref.get_size())


## 已使用区域不能出现整格全透明（会让地面露出底色）
func _test_no_empty_cells() -> void:
	var checks := [
		["res://art/terrain_spring.png", T, 8, 4],
		["res://art/soil.png", T, 6, 3],
		["res://art/crops.png", T, 26, 6],
		["res://art/objects.png", OBJ, 6, 4],
		["res://art/icons.png", T, 6, 1],
	]
	for c in checks:
		var im := _img(String(c[0]))
		if im == null:
			continue
		var cell: int = int(c[1])
		var empty: Array = []
		for row in int(c[3]):
			for col in int(c[2]):
				var opaque := 0
				for y in cell:
					for x in cell:
						if im.get_pixel(col * cell + x, row * cell + y).a > 0.04:
							opaque += 1
				if opaque < cell * cell * 0.05:
					empty.append(Vector2i(col, row))
		_check("%s 无空瓦片" % String(c[0]).get_file(), empty.is_empty(), "空: %s" % str(empty))


func _test_buildings() -> void:
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/buildings.json"))
	if typeof(data) != TYPE_ARRAY:
		_check("buildings.json 可解析", false)
		return
	for b in data:
		var sprite := String(b.get("sprite", ""))
		var size: Array = b.get("size", [0, 0])
		var im := _img(sprite)
		if im == null:
			_check("建筑图存在 %s" % sprite, false)
			continue
		_check("%s 尺寸与占地一致 %d×%d" % [String(b.get("id")), int(size[0]) * T, int(size[1]) * T],
			im.get_width() == int(size[0]) * T and im.get_height() == int(size[1]) * T,
			"实际 %d×%d" % [im.get_width(), im.get_height()])


func _room_names(path: String) -> Dictionary:
	var names := {}
	if not FileAccess.file_exists(path):
		return names
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(data) != TYPE_DICTIONARY:
		return names
	for room_id in data.keys():
		var room: Dictionary = data[room_id]
		for k in ["floor", "wall", "wall_face", "wall_top"]:
			if room.has(k):
				names[String(room[k])] = true
		for p in room.get("props", []):
			if p.has("name"):
				names[String(p["name"])] = true
	return names


func _test_interior_manifest() -> void:
	var im := _img("res://art/interior.png")
	_check("室内图集存在", im != null)
	if im == null:
		return
	var man: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://art/interior.json"))
	if typeof(man) != TYPE_DICTIONARY:
		_check("interior.json 可解析", false)
		return
	var used := _room_names("res://data/interiors.json")
	for k in _room_names("res://data/interiors_l2.json").keys():
		used[k] = true
	var missing: Array = []
	for name in used.keys():
		if not man.has(name):
			missing.append(name)
			continue
		var p: Array = man[name]
		var x := int(p[0])
		var y := int(p[1])
		var opaque := 0
		for yy in T:
			for xx in T:
				if im.get_pixel(x + xx, y + yy).a > 0.04:
					opaque += 1
		if opaque < T * T * 0.05:
			missing.append(name + "(空块)")
	_check("室内清单覆盖房间用到的全部 %d 个名称" % used.size(), missing.is_empty(), "缺: %s" % str(missing))
	var meta: Dictionary = (man.get("_meta", {}) as Dictionary)
	_check("室内清单带图集指纹", String(meta.get("atlas_md5", "")) == FileAccess.get_md5("res://art/interior.png"),
		String(meta.get("atlas_md5", "")))


func _test_item_icons() -> void:
	var man: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://art/item_icons.json"))
	if typeof(man) != TYPE_DICTIONARY:
		_check("item_icons.json 可解析", false)
		return
	var need: Array = []
	var items: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/items.json"))
	if typeof(items) == TYPE_DICTIONARY:
		for group in items.values():
			for it in group:
				need.append(String(it.get("id", "")))
	var crops: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/crops.json"))
	if typeof(crops) == TYPE_ARRAY:
		for c in crops:
			var cid := String(c.get("id", ""))
			need.append("crop_" + cid)
			need.append("seed_" + cid)
	# 家具不画 32×32 小图：缩略图直接切 art/interior.png 的真图（UI 里 icon_for_item 走这条路），
	# 所以"家具在 interior.json 里有 sprite"就算覆盖
	var furn_man: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://art/interior.json"))
	var miss: Array = []
	for id in need:
		if id == "":
			continue
		if man.has(id):
			continue
		if id.begins_with("furniture_") and typeof(furn_man) == TYPE_DICTIONARY:
			var sp := String(RoomStateManager.furniture_def(id).get("sprite", ""))
			if sp != "" and (furn_man as Dictionary).has(sp):
				continue
		miss.append(id)
	_check("物品缩略图覆盖 %d 个物品 id（家具走室内图集）" % need.size(), miss.is_empty(), "缺: %s" % str(miss))


## 马铃薯 / 生菜过去借用胡萝卜 / 草莓的株型只做色偏，田里看起来是同一株。
## 这里锁死：两套株型必须和"借用的那一列"逐像素明显不同；图标也不能是同一张。
func _test_dedicated_crop_art() -> void:
	var im := _img("res://art/crops.png")
	if im == null:
		_check("crops.png 存在", false)
		return
	var pairs := [[2, 3, "马铃薯 ≠ 胡萝卜"], [7, 5, "生菜 ≠ 草莓"]]
	for p in pairs:
		var a := int(p[0])
		var b := int(p[1])
		var diff := 0
		var solid := 0
		for y in T:
			for x in T:
				var pa := im.get_pixel(a * T + x, 3 * T + y)
				var pb := im.get_pixel(b * T + x, 3 * T + y)
				if pa.a > 0.04 or pb.a > 0.04:
					solid += 1
					if absf(pa.r - pb.r) + absf(pa.g - pb.g) + absf(pa.b - pb.b) > 0.08 or absf(pa.a - pb.a) > 0.2:
						diff += 1
		var ratio := float(diff) / maxf(float(solid), 1.0)
		_check("%s（差异 %.0f%%）" % [String(p[2]), ratio * 100.0], ratio > 0.35, "差异仅 %.0f%%" % (ratio * 100.0))
	var man: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://art/item_icons.json"))
	var icons := _img("res://art/item_icons.png")
	if typeof(man) != TYPE_DICTIONARY or icons == null:
		_check("item_icons 可读", false)
		return
	var ipairs := [["crop_potato", "crop_carrot"], ["crop_lettuce", "crop_strawberry"]]
	for ip in ipairs:
		if not man.has(ip[0]) or not man.has(ip[1]):
			_check("图标存在 %s" % String(ip[0]), false)
			continue
		var pa2: Array = man[ip[0]]
		var pb2: Array = man[ip[1]]
		var d2 := 0
		for y in T:
			for x in T:
				var ca := icons.get_pixel(int(pa2[0]) + x, int(pa2[1]) + y)
				var cb := icons.get_pixel(int(pb2[0]) + x, int(pb2[1]) + y)
				if absf(ca.r - cb.r) + absf(ca.g - cb.g) + absf(ca.b - cb.b) > 0.08 or absf(ca.a - cb.a) > 0.2:
					d2 += 1
		_check("%s 图标与 %s 不同（%d 像素）" % [String(ip[0]), String(ip[1]), d2], d2 > T * T / 5)


## UI 九宫格：面板必须有木框（外圈深色描边 + 内圈纸面），格子与按钮尺寸一致
func _test_ui_kit() -> void:
	var panel := _img("res://art/ui_panel.png")
	var slot := _img("res://art/ui_slot.png")
	var btn := _img("res://art/ui_button.png")
	if panel == null or slot == null or btn == null:
		_check("UI 九宫格三件套齐全", false)
		return
	_check("UI 九宫格尺寸 48×48", panel.get_width() == 48 and slot.get_width() == 48 and btn.get_width() == 48)
	var edge := panel.get_pixel(0, 0)
	var wood := panel.get_pixel(3, 24)
	var paper := panel.get_pixel(24, 24)
	_check("面板外圈是深色描边", edge.r < 0.35 and edge.g < 0.3 and edge.b < 0.25, str(edge))
	_check("面板有木框（不是纯纸色）", absf(wood.r - paper.r) > 0.05 and wood.r > wood.b, "木 %s 纸 %s" % [str(wood), str(paper)])
	_check("面板内部是纸面", paper.r > 0.85 and paper.g > 0.8 and paper.b > 0.65, str(paper))


## 四季草地必须能分出来：素材包自带的四份草皮平均色只差 8/255，
## 打包时按季节压了草地色调，这里保证春夏不会又变成同一张图。
func _test_season_grass_contrast() -> void:
	var sp := _img("res://art/terrain_spring.png")
	var su := _img("res://art/terrain_summer.png")
	var au := _img("res://art/terrain_autumn.png")
	if sp == null or su == null or au == null:
		_check("四季地形齐全", false)
		return
	var a := _mean_rgb(sp.get_region(Rect2i(0, 0, T, T)))
	var b := _mean_rgb(su.get_region(Rect2i(0, 0, T, T)))
	var c := _mean_rgb(au.get_region(Rect2i(0, 0, T, T)))
	_check("春草比夏草更亮更黄（G 差 %.2f）" % (a.y - b.y), a.y - b.y > 0.015)
	_check("秋草明显偏金黄（R-B 差 %.2f）" % (c.x - c.z), c.x - c.z > 0.10)


func _mean_rgb(im: Image) -> Vector3:
	var n := 0
	var sum := Vector3.ZERO
	for y in im.get_height():
		for x in im.get_width():
			var p := im.get_pixel(x, y)
			if p.a < 0.5:
				continue
			sum += Vector3(p.r, p.g, p.b)
			n += 1
	return sum / float(maxi(n, 1))


func _test_crop_stages() -> void:
	var crops: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/crops.json"))
	if typeof(crops) != TYPE_ARRAY:
		_check("crops.json 可解析", false)
		return
	var bad: Array = []
	for c in crops:
		var n: int = (c.get("stages", []) as Array).size()
		if n > 6:
			bad.append("%s:%d 段" % [String(c.get("id")), n])
	_check("作物阶段数不超过图集 6 行", bad.is_empty(), "超行: %s" % str(bad))


func _test_shadows() -> void:
	for f in ["res://art/shadow_building.png", "res://art/shadow_prop.png"]:
		_check("阴影贴图存在 %s" % f.get_file(), FileAccess.file_exists(f))


## 四向角色：正面/左侧/右侧/背面四行，背面不能露眼睛和肤色，侧面要压暗
func _test_player_facing() -> void:
	var im := _img("res://art/player.png")
	if im == null:
		_check("角色图集存在", false)
		return
	var skin := [0, 0, 0, 0]
	for row in 4:
		for y in range(row * T, (row + 1) * T):
			for x in range(0, T):
				if _close(im.get_pixel(x, y), Color8(240, 200, 160), 0.05):
					skin[row] += 1
	_check("背面行不露脸（肤色已换成头发）", skin[3] == 0, "肤色像素 %d" % skin[3])
	_check("正面行有脸", skin[0] > 0, "肤色像素 0")
	_check("侧面行只留半张脸", skin[1] > 0 and skin[1] < skin[0] and skin[2] > 0 and skin[2] < skin[0],
		"肤色 %s" % str(skin))
	_check("左右两行朝向不同",
		im.get_region(Rect2i(T, T, T, T)).get_data() != im.get_region(Rect2i(2 * T, T, T, T)).get_data())


func _close(a: Color, b: Color, tol: float) -> bool:
	return a.a > 0.04 and absf(a.r - b.r) <= tol and absf(a.g - b.g) <= tol and absf(a.b - b.b) <= tol


## 宽版家具：床/沙发/地毯/长桌/操作台/餐桌套装各有一块 2 格宽的整图
func _test_wide_furniture() -> void:
	var man: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://art/interior.json"))
	var im := _img("res://art/interior.png")
	if typeof(man) != TYPE_DICTIONARY or im == null:
		_check("interior.json + interior.png 可用", false)
		return
	var need := ["bed_red", "bed_blue", "sofa_red", "sofa_blue", "rug_red", "rug_blue",
		"table_wood", "kitchen_counter", "dining_table_set", "piano"]
	var miss: Array = []
	var seam: Array = []
	for name in need:
		var key: String = name + "#wide"
		if not man.has(key):
			miss.append(key)
			continue
		var p: Array = man[key]
		var x := int(p[0])
		var y := int(p[1])
		if x + 2 * T > im.get_width() or y + T > im.get_height():
			miss.append(key + "(越界)")
			continue
		# 左右两格都要有内容：宽图不能只有一半画了东西
		for half in 2:
			var opaque := 0
			for yy in T:
				for xx in T:
					if im.get_pixel(x + half * T + xx, y + yy).a > 0.04:
						opaque += 1
			if opaque < T * T * 0.3:
				seam.append("%s 第 %d 格太空" % [key, half])
	_check("宽版家具清单齐全（%d 件）" % need.size(), miss.is_empty(), "缺: %s" % str(miss))
	_check("宽版家具左右两格都有实体像素", seam.is_empty(), "问题: %s" % str(seam))


## MKT-P4：资源清单来源、唯一性、路径与候选包许可。
func _test_asset_manifest() -> void:
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/art_manifest.json"))
	if typeof(data) != TYPE_DICTIONARY:
		_check("art_manifest.json 可解析", false)
		return
	_check("清单有版本与说明", data.has("version") and data.has("note"))
	var ids := {}
	var missing: Array = []
	var bad_source: Array = []
	for raw in data.get("assets", []):
		if typeof(raw) != TYPE_DICTIONARY:
			_check("清单条目是对象", false)
			continue
		var e: Dictionary = raw
		var aid := String(e.get("asset_id", ""))
		var path := String(e.get("path", ""))
		if aid == "" or ids.has(aid):
			_check("asset_id 唯一：%s" % aid, false)
		ids[aid] = true
		if String(e.get("status", "")) != "approved":
			continue
		if path == "" or not FileAccess.file_exists(path):
			missing.append(aid)
		for k in ["source_package", "author", "source_url", "license_ref", "status"]:
			if String(e.get(k, "")) == "":
				bad_source.append("%s.%s" % [aid, k])
	_check("approved 资源路径全部存在", missing.is_empty(), str(missing))
	_check("approved 资源来源与许可字段完整", bad_source.is_empty(), str(bad_source))
	_check("正式资源 asset_id 不重复（%d 条）" % ids.size(), ids.size() == (data.get("assets", []) as Array).size())
	var pkg_bad: Array = []
	for raw_p in data.get("packages", []):
		if typeof(raw_p) != TYPE_DICTIONARY:
			continue
		var p: Dictionary = raw_p
		if String(p.get("status", "")) == "candidate":
			for k in ["author", "license_ref", "intended_use"]:
				if String(p.get(k, "")) == "":
					pkg_bad.append("%s.%s" % [String(p.get("package_id", "")), k])
			if String(p.get("license_ref", "")) != "unverified" and String(p.get("source_url", "")) == "":
				pkg_bad.append("%s.source_url" % String(p.get("package_id", "")))
			if String(p.get("license_ref", "")) == "unverified" and String(p.get("note", "")) == "":
				pkg_bad.append("%s.note" % String(p.get("package_id", "")))
	_check("候选包登记作者/来源/许可/用途", pkg_bad.is_empty(), str(pkg_bad))
	# 商品图标映射必须指向真实 item_id；不允许把未登记 id 当正式图
	var icons: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://art/item_icons.json"))
	var items: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/items.json"))
	var crops: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/crops.json"))
	var valid := {}
	if typeof(items) == TYPE_DICTIONARY:
		for group in (items as Dictionary).values():
			for it in group:
				valid[String(it.get("id", ""))] = true
	if typeof(crops) == TYPE_ARRAY:
		for c in crops:
			valid["crop_" + String(c.get("id", ""))] = true
			valid["seed_" + String(c.get("id", ""))] = true
	var orphan: Array = []
	if typeof(icons) == TYPE_DICTIONARY:
		for iid in (icons as Dictionary).keys():
			# 档位图标（hoe_steel 等）由 tools.json 的 tiers[].icon 引用，不要求登记成独立物品
			if not valid.has(String(iid)) and not String(iid).ends_with("_steel"):
				orphan.append(String(iid))
	_check("图标映射没有孤立 item_id", orphan.is_empty(), str(orphan))
