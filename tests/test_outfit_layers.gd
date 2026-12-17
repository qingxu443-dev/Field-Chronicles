extends Node
## v1.29.0 套装可组合图层测试：
## 图层表 / 图层贴图规格 / 解锁门槛 / 从整装切入混搭 / 跨套混搭 /
## 单层穿脱与全部脱掉 / 整装卡片重置 / 存档往返与坏档清理 /
## 玩家节点 5 层叠加与帧同步 / 衣柜面板文本与交互入口
## 运行：godot --headless --path <project> res://tests/test_outfit_layers.tscn

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 套装可组合图层测试（v1.29.0）========")
	TimeManager.running = false
	_test_layer_schema()
	_test_layer_art()
	_test_locked_rejected()
	_test_preset_to_layer_mode()
	_test_cross_suit_mix()
	_test_unset_and_clear()
	_test_preset_resets_layers()
	_test_save_roundtrip()
	_test_load_validation()
	_test_player_overlays()
	await _test_ui_panel()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 套装图层通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _reset_all() -> void:
	PlayerProfileStore.reset_profile()
	RoomStateManager.reset_new_game()
	RoomStateManager.outfit_index = 0


func _expect_layer_paths(expected_slots: Array, expected_suits: Array) -> String:
	var paths: Array = RoomStateManager.outfit_layer_paths()
	if paths.size() != expected_slots.size():
		return "数量 %d != %d: %s" % [paths.size(), expected_slots.size(), str(paths)]
	for i in expected_slots.size():
		var suit := String(expected_suits[i])
		var slot := String(expected_slots[i])
		var want := RoomStateManager.layer_piece_sprite(slot, suit)
		if String(paths[i]) != want:
			return "第 %d 层应为 %s，实际 %s" % [i, want, String(paths[i])]
	return ""


func _test_layer_schema() -> void:
	_check("部位数为 5", RoomStateManager.OUTFIT_LAYER_SLOTS.size() == 5)
	var ids: Array = RoomStateManager.layer_slot_ids()
	_check("部位 id 顺序固定", ids == ["hat", "top", "apron", "bottom", "shoes"], str(ids))
	_check("部位都有中文名", (RoomStateManager.OUTFIT_LAYER_SLOTS[0] as Dictionary).get("name", "") == "帽子"
		and (RoomStateManager.OUTFIT_LAYER_SLOTS[2] as Dictionary).get("name", "") == "围裙 / 内搭")
	_check("渲染顺序与部位一一对应", RoomStateManager.LAYER_DRAW_ORDER == ["bottom", "shoes", "top", "apron", "hat"])
	_check("底模路径有定义", String(RoomStateManager.LAYER_BASE_SPRITE).ends_with("player_layer_base.png"))
	_check("整装表仍为 5 套（旧接口不变）", RoomStateManager.OUTFITS.size() == 5)
	for pair in [["artisan_suit", "cos_artisan", "乡间工匠"], ["festival_suit", "cos_festival", "庄园庆典"]]:
		var suit := String(pair[0])
		var idx := RoomStateManager.layer_suit_index(suit)
		_check("%s 能找到索引" % suit, idx >= 0)
		_check("%s 被识别为图层套装" % suit, RoomStateManager.is_layer_suit(suit))
		var o: Dictionary = RoomStateManager.OUTFITS[idx]
		_check("%s 解锁键不变" % suit, String(o.get("unlock", "")) == String(pair[1]))
		var art: Dictionary = o.get("layer_art", {})
		_check("%s 有 5 个图层贴图" % suit, art.size() == 5, str(art.keys()))
		var parts: Array = o.get("parts", [])
		for raw_slot in RoomStateManager.OUTFIT_LAYER_SLOTS:
			var slot := String((raw_slot as Dictionary).get("id", ""))
			var part_idx := int((raw_slot as Dictionary).get("part", -1))
			_check("%s.%s 贴图路径存在字段且文件存在" % [suit, slot],
				art.has(slot) and ResourceLoader.exists(String(art.get(slot, ""))))
			_check("%s.%s 名称取自 parts" % [suit, slot],
				RoomStateManager.layer_piece_name(slot, suit) == String(parts[part_idx]))
	_check("基础外观不是图层套装", not RoomStateManager.is_layer_suit("work_clothes"))
	_check("不存在的套装不是图层套装", not RoomStateManager.is_layer_suit("nope"))
	_check("未知部位名返回空", RoomStateManager.layer_piece_name("cuff", "artisan_suit") == "")
	_check("未知部位贴图返回空", RoomStateManager.layer_piece_sprite("cuff", "artisan_suit") == "")


func _cell_opaque_count(im: Image, col: int, row: int) -> int:
	var n := 0
	for y in 32:
		for x in 32:
			if im.get_pixel(col * 32 + x, row * 32 + y).a > 0.04:
				n += 1
	return n


func _cell_rows(im: Image, col: int, row: int) -> Vector2i:
	var lo := 99
	var hi := -1
	for y in 32:
		for x in 32:
			if im.get_pixel(col * 32 + x, row * 32 + y).a > 0.04:
				lo = mini(lo, y)
				hi = maxi(hi, y)
	return Vector2i(lo, hi)


func _test_layer_art() -> void:
	var base := Image.new()
	_check("底模贴图可加载", base.load(ProjectSettings.globalize_path(String(RoomStateManager.LAYER_BASE_SPRITE))) == OK)
	_check("底模 128×128", base.get_width() == 128 and base.get_height() == 128)
	var base_empty := 0
	for row in 4:
		for col in 4:
			if _cell_opaque_count(base, col, row) < 20:
				base_empty += 1
	_check("底模 16 帧都有像素", base_empty == 0, "空帧 %d" % base_empty)

	var row_rules := {
		"hat": Vector2i(0, 6),
		"top": Vector2i(14, 24),
		"apron": Vector2i(13, 24),
		"bottom": Vector2i(25, 28),
		"shoes": Vector2i(29, 29),
	}
	for suit in ["artisan_suit", "festival_suit"]:
		for raw_slot in RoomStateManager.OUTFIT_LAYER_SLOTS:
			var slot := String((raw_slot as Dictionary).get("id", ""))
			var path := RoomStateManager.layer_piece_sprite(slot, suit)
			var im := Image.new()
			var ok_load: bool = im.load(ProjectSettings.globalize_path(path)) == OK
			_check("%s %s 可加载" % [suit, slot], ok_load)
			if not ok_load:
				continue
			_check("%s %s 128×128" % [suit, slot], im.get_width() == 128 and im.get_height() == 128)
			var rule: Vector2i = row_rules[slot]
			var empty := 0
			var out_of_band := 0
			for row in 4:
				for col in 4:
					if _cell_opaque_count(im, col, row) == 0:
						empty += 1
						continue
					var rng := _cell_rows(im, col, row)
					if rng.x < rule.x or rng.y > rule.y:
						out_of_band += 1
			_check("%s %s 16 帧都有像素" % [suit, slot], empty == 0, "空帧 %d" % empty)
			_check("%s %s 像素落在本部位行段 %d..%d" % [suit, slot, rule.x, rule.y],
				out_of_band == 0, "越界帧 %d" % out_of_band)


func _test_locked_rejected() -> void:
	_reset_all()
	var res := RoomStateManager.set_layer_ex("hat", "artisan_suit")
	_check("未解锁时穿工匠图层被拒", not bool(res.get("ok", true)))
	_check("拒绝原因是 locked", String(res.get("reason", "")) == "locked")
	_check("拒绝时带解锁提示", String(res.get("unlock_text", "")).contains("Lv.5"))
	_check("被拒后仍保持整装模式", not RoomStateManager.is_layer_mode())
	_check("被拒后原外观不变", RoomStateManager.current_outfit_id() == "work_clothes")
	_check("set_layer 旧风格布尔接口也返回 false", not RoomStateManager.set_layer("shoes", "festival_suit"))
	_check("未知部位报 unknown_slot", String(RoomStateManager.set_layer_ex("cuff", "").get("reason", "")) == "unknown_slot")
	_check("未知套装报 unknown_suit", String(RoomStateManager.set_layer_ex("hat", "nope").get("reason", "")) == "unknown_suit")
	var basic_res := RoomStateManager.set_layer_ex("hat", "winter_coat")
	_check("基础外观不能当图层部件", String(basic_res.get("reason", "")) == "unsupported_slot", str(basic_res))
	_check("被拒后图层路径为空", RoomStateManager.outfit_layer_paths().is_empty())


func _test_preset_to_layer_mode() -> void:
	_reset_all()
	PlayerProfileStore.unlock_cosmetic("cos_artisan")
	RoomStateManager.set_outfit(3)
	_check("整装模式未激活混搭", not RoomStateManager.is_layer_mode())
	_check("整装模式整张贴图仍是 player_artisan", RoomStateManager.outfit_sprite() == "res://art/player_artisan.png")
	for raw_slot in RoomStateManager.OUTFIT_LAYER_SLOTS:
		var slot := String((raw_slot as Dictionary).get("id", ""))
		_check("整装时有效部位 %s 为工匠套" % slot, RoomStateManager.effective_layer(slot) == "artisan_suit")
	_check("整装模式不叠加图层", RoomStateManager.outfit_layer_paths().is_empty())
	var res := RoomStateManager.set_layer_ex("hat", "")
	_check("点不穿切入混搭成功", bool(res.get("ok", false)))
	_check("切入混搭后 layer_mode 为真", RoomStateManager.is_layer_mode())
	_check("帽子已脱掉", RoomStateManager.effective_layer("hat") == "")
	for slot in ["top", "apron", "bottom", "shoes"]:
		_check("其余部位保持工匠套 %s" % slot, RoomStateManager.effective_layer(slot) == "artisan_suit")
	_check("混搭当前 id 是 custom_outfit", RoomStateManager.current_outfit_id() == "custom_outfit")
	_check("混搭底模切到中性底模", RoomStateManager.outfit_sprite() == RoomStateManager.LAYER_BASE_SPRITE)
	_check("混搭不二次染色", RoomStateManager.outfit_tint() == Color(1, 1, 1))
	var diff := _expect_layer_paths(["bottom", "shoes", "top", "apron"], ["artisan_suit", "artisan_suit", "artisan_suit", "artisan_suit"])
	_check("混搭图层按 下装→鞋→上装→围裙 顺序叠 4 层", diff == "", diff)
	_check("摘要不含已脱的帽子", not RoomStateManager.layer_summary_text().contains("亚麻布帽")
		and RoomStateManager.layer_summary_text().contains("工匠外套"))
	# 再穿回帽子，仍保持混搭模式而不是整装
	var back := RoomStateManager.set_layer_ex("hat", "artisan_suit")
	_check("单层穿回成功", bool(back.get("ok", false)) and bool(back.get("changed", false)))
	_check("穿回后仍混搭模式", RoomStateManager.is_layer_mode())
	_check("五层齐全且顺序正确", _expect_layer_paths(
		["bottom", "shoes", "top", "apron", "hat"],
		["artisan_suit", "artisan_suit", "artisan_suit", "artisan_suit", "artisan_suit"]) == "")
	_check("摘要列全五件", RoomStateManager.layer_summary_text() == "亚麻布帽 + 工匠外套 + 亚麻围裙 + 工作裤 + 耐磨靴",
		RoomStateManager.layer_summary_text())
	_check("整装卡片仍提示可穿", RoomStateManager.current_outfit().get("name", "") == "混搭造型")


func _test_cross_suit_mix() -> void:
	_reset_all()
	PlayerProfileStore.unlock_cosmetic("cos_artisan")
	PlayerProfileStore.unlock_cosmetic("cos_festival")
	RoomStateManager.set_outfit(4)
	var r1 := RoomStateManager.set_layer_ex("hat", "artisan_suit")
	_check("整装庆典上换工匠帽成功", bool(r1.get("ok", false)))
	_check("上一件是深色毡帽", String(r1.get("previous", "")) == "festival_suit")
	_check("提示新部件名称", String(r1.get("message", "")).contains("亚麻布帽"))
	var r2 := RoomStateManager.set_layer_ex("apron", "artisan_suit")
	_check("混搭中换工匠围裙成功", bool(r2.get("ok", false)))
	_check("跨套混搭：帽子/围裙=工匠，其余=庆典",
		RoomStateManager.effective_layer("hat") == "artisan_suit"
		and RoomStateManager.effective_layer("top") == "festival_suit"
		and RoomStateManager.effective_layer("apron") == "artisan_suit"
		and RoomStateManager.effective_layer("bottom") == "festival_suit"
		and RoomStateManager.effective_layer("shoes") == "festival_suit")
	var diff := _expect_layer_paths(
		["bottom", "shoes", "top", "apron", "hat"],
		["festival_suit", "festival_suit", "festival_suit", "artisan_suit", "artisan_suit"])
	_check("混搭路径按渲染顺序交错正确", diff == "", diff)
	_check("混搭摘要按部位顺序列出", RoomStateManager.layer_summary_text()
		== "亚麻布帽 + 正式外套 + 亚麻围裙 + 长裤 + 皮靴", RoomStateManager.layer_summary_text())
	var same := RoomStateManager.set_layer_ex("hat", "artisan_suit")
	_check("重复选同一件 changed=false", bool(same.get("ok", false)) and not bool(same.get("changed", true)))
	var back := RoomStateManager.set_layer_ex("hat", "festival_suit")
	_check("帽子换回庆典", bool(back.get("ok", false)) and RoomStateManager.effective_layer("hat") == "festival_suit")
	_check("换回后路径更新", String(RoomStateManager.outfit_layer_paths()[4])
		== RoomStateManager.layer_piece_sprite("hat", "festival_suit"))
	_check("summary 随之更新", RoomStateManager.layer_summary_text().contains("深色毡帽")
		and not RoomStateManager.layer_summary_text().contains("亚麻布帽"))


func _test_unset_and_clear() -> void:
	_reset_all()
	PlayerProfileStore.unlock_cosmetic("cos_festival")
	RoomStateManager.set_outfit(4)
	var c := RoomStateManager.clear_layers()
	_check("全部脱掉成功", bool(c.get("ok", false)))
	_check("全脱后仍是混搭模式", RoomStateManager.is_layer_mode())
	_check("五个部位都为空", RoomStateManager.outfit_layer_paths().is_empty())
	_check("effective 全部为空", RoomStateManager.effective_layer("hat") == ""
		and RoomStateManager.effective_layer("top") == ""
		and RoomStateManager.effective_layer("apron") == ""
		and RoomStateManager.effective_layer("bottom") == ""
		and RoomStateManager.effective_layer("shoes") == "")
	_check("全脱摘要写素色内衣", RoomStateManager.layer_summary_text() == "全部脱下（素色内衣）",
		RoomStateManager.layer_summary_text())
	_check("全脱后贴图仍是底模", RoomStateManager.outfit_sprite() == RoomStateManager.LAYER_BASE_SPRITE)
	var none := RoomStateManager.set_layer_ex("hat", "")
	_check("空部位再脱不报错", bool(none.get("ok", false)) and not bool(none.get("changed", true)))
	var one := RoomStateManager.set_layer_ex("shoes", "festival_suit")
	_check("全脱后单穿一双鞋成功", bool(one.get("ok", false)))
	_check("只叠一层鞋", _expect_layer_paths(["shoes"], ["festival_suit"]) == "")
	_check("单层摘要只有皮靴", RoomStateManager.layer_summary_text() == "皮靴", RoomStateManager.layer_summary_text())


func _test_preset_resets_layers() -> void:
	_reset_all()
	PlayerProfileStore.unlock_cosmetic("cos_artisan")
	PlayerProfileStore.unlock_cosmetic("cos_festival")
	RoomStateManager.set_outfit(4)
	RoomStateManager.set_layer_ex("hat", "artisan_suit")
	_check("混搭状态就绪", RoomStateManager.is_layer_mode())
	var res := RoomStateManager.set_outfit_ex(3)
	_check("点整装工匠卡片成功", bool(res.get("ok", false)))
	_check("整装卡片退出混搭模式", not RoomStateManager.is_layer_mode())
	_check("整装当前 id=artisan_suit", RoomStateManager.current_outfit_id() == "artisan_suit")
	_check("整装贴图切回 player_artisan", RoomStateManager.outfit_sprite() == "res://art/player_artisan.png")
	_check("整装不叠图层", RoomStateManager.outfit_layer_paths().is_empty())
	_check("effective 按整装给五件工匠", RoomStateManager.effective_layer("hat") == "artisan_suit"
		and RoomStateManager.effective_layer("shoes") == "artisan_suit")
	# 从混搭态再点衣柜循环，应回到整装预设而不是卡在 custom
	RoomStateManager.set_layer_ex("hat", "")
	_check("再次进入混搭", RoomStateManager.is_layer_mode())
	var nxt := RoomStateManager.cycle_outfit()
	_check("混搭态循环到下一套庆典", String(nxt.get("outfit", "")) == "festival_suit", String(nxt.get("outfit", "")))
	_check("循环后退出混搭", not RoomStateManager.is_layer_mode())
	_check("循环后贴图是庆典整装", RoomStateManager.outfit_sprite() == "res://art/player_festival.png")


func _test_save_roundtrip() -> void:
	_reset_all()
	PlayerProfileStore.unlock_cosmetic("cos_artisan")
	PlayerProfileStore.unlock_cosmetic("cos_festival")
	RoomStateManager.set_outfit(4)
	RoomStateManager.set_layer_ex("hat", "artisan_suit")
	RoomStateManager.set_layer_ex("shoes", "")
	var data := RoomStateManager.serialize()
	_check("序列化写 layer_mode=true", bool(data.get("layer_mode", false)))
	var layers: Dictionary = data.get("layers", {})
	_check("序列化写 layers.hat=artisan_suit", String(layers.get("hat", "")) == "artisan_suit")
	_check("序列化写 layers.top=festival_suit", String(layers.get("top", "")) == "festival_suit")
	_check("序列化写 layers.shoes 空", String(layers.get("shoes", "x")) == "")
	_check("序列化 outfit=custom_outfit", String(data.get("outfit", "")) == "custom_outfit")
	_check("序列化保留 outfit_index=4（下一套预设定位不回 0）", int(data.get("outfit_index", -1)) == 4)
	var summary_before := RoomStateManager.layer_summary_text()
	RoomStateManager.reset_new_game()
	_check("重置后回到整装", not RoomStateManager.is_layer_mode())
	RoomStateManager.deserialize(data)
	_check("读档恢复混搭模式", RoomStateManager.is_layer_mode())
	_check("读档恢复 hat=artisan", RoomStateManager.effective_layer("hat") == "artisan_suit")
	_check("读档恢复 top=festival", RoomStateManager.effective_layer("top") == "festival_suit")
	_check("读档恢复 shoes 空", RoomStateManager.effective_layer("shoes") == "")
	_check("读档后图层路径 4 层", _expect_layer_paths(
		["bottom", "top", "apron", "hat"],
		["festival_suit", "festival_suit", "festival_suit", "artisan_suit"]) == "")
	_check("读档后摘要一致", RoomStateManager.layer_summary_text() == summary_before, RoomStateManager.layer_summary_text())
	_check("读档后底模正确", RoomStateManager.outfit_sprite() == RoomStateManager.LAYER_BASE_SPRITE)


func _test_load_validation() -> void:
	_reset_all()
	PlayerProfileStore.unlock_cosmetic("cos_festival")
	var old_save := {"outfit": "festival_suit", "outfit_index": 4, "rooms": {}}
	RoomStateManager.deserialize(old_save)
	_check("旧档无 layer_mode 读成整装", not RoomStateManager.is_layer_mode())
	_check("旧档整装庆典贴图不变", RoomStateManager.outfit_sprite() == "res://art/player_festival.png")
	_check("旧档整装不叠图层", RoomStateManager.outfit_layer_paths().is_empty())
	# 存档写了混搭，但本机档案没有这些外观（换设备/清档）→ 锁定部件被剔除，不画错也不崩
	var data := {"outfit": "custom_outfit", "outfit_index": 4, "layer_mode": true,
		"layers": {"hat": "festival_suit", "top": "artisan_suit", "apron": "", "bottom": "festival_suit", "shoes": "bogus", "cuff": "festival_suit"},
		"rooms": {}}
	RoomStateManager.deserialize(data)
	_check("混搭存档读入仍处于混搭模式", RoomStateManager.is_layer_mode())
	_check("已解锁的 hat 保留", RoomStateManager.effective_layer("hat") == "festival_suit")
	_check("未解锁的 top 被剔除", RoomStateManager.effective_layer("top") == "")
	_check("未知套装 shoes 被剔除", RoomStateManager.effective_layer("shoes") == "")
	_check("未知部位 cuff 不污染状态", not RoomStateManager.worn_layers.has("cuff"))
	_check("锁定的部件不会进图层路径", _expect_layer_paths(
		["bottom", "hat"], ["festival_suit", "festival_suit"]) == "")
	# 老档整装但对照账号已锁：退回工装
	_reset_all()
	RoomStateManager.deserialize({"outfit": "artisan_suit", "outfit_index": 3, "rooms": {}})
	_check("未解锁套装旧档退回工装", RoomStateManager.current_outfit_id() == "work_clothes")
	# 坏结构不崩
	RoomStateManager.deserialize({"outfit": "custom_outfit", "outfit_index": 0, "layer_mode": true, "layers": "oops", "rooms": {}})
	_check("坏 layers 字段不崩且无图层", RoomStateManager.is_layer_mode() and RoomStateManager.outfit_layer_paths().is_empty())
	_reset_all()


func _visible_layers(node: Node) -> Array:
	var out: Array = []
	for raw in node.get("layer_sprites"):
		var s: Sprite2D = raw
		if s.visible:
			out.append(s)
	return out


func _test_player_overlays() -> void:
	_reset_all()
	PlayerProfileStore.unlock_cosmetic("cos_artisan")
	PlayerProfileStore.unlock_cosmetic("cos_festival")
	RoomStateManager.set_outfit(4)
	var node: Node = load("res://scripts/world/player.gd").new()
	add_child(node)
	var spr: Sprite2D = node.get("sprite")
	_check("玩家有 5 个图层槽位", (node.get("layer_sprites") as Array).size() == 5)
	_check("整装模式不显示任何图层", _visible_layers(node).is_empty())
	_check("整装模式主贴图仍是庆典整装", String(spr.texture.resource_path).ends_with("art/player_festival.png"))
	# 混搭：工匠帽子 + 庆典上装/围裙/下装/鞋
	RoomStateManager.set_layer_ex("hat", "artisan_suit")
	RoomStateManager.set_layer_ex("top", "artisan_suit")
	node.call("refresh_outfit")
	_check("混搭主贴图切到中性底模", String(spr.texture.resource_path).ends_with("art/player_layer_base.png"),
		String(spr.texture.resource_path))
	var vis := _visible_layers(node)
	_check("混搭显示 5 个图层 sprite", vis.size() == 5, str(vis.size()))
	var expected := [
		RoomStateManager.layer_piece_sprite("bottom", "festival_suit"),
		RoomStateManager.layer_piece_sprite("shoes", "festival_suit"),
		RoomStateManager.layer_piece_sprite("top", "artisan_suit"),
		RoomStateManager.layer_piece_sprite("apron", "festival_suit"),
		RoomStateManager.layer_piece_sprite("hat", "artisan_suit"),
	]
	for i in vis.size():
		var ls: Sprite2D = vis[i]
		_check("第 %d 层贴图正确" % i, ls.texture != null and String(ls.texture.resource_path) == String(expected[i]),
			"%s vs %s" % [String(ls.texture.resource_path) if ls.texture != null else "null", expected[i]])
		_check("第 %d 层 4×4 帧且位置对齐" % i, ls.hframes == 4 and ls.vframes == 4 and ls.position == Vector2(0, -16))
		_check("第 %d 层不染色" % i, ls.modulate == Color(1, 1, 1))
	# 朝向/行走帧同步
	node.set("facing", 1)
	node.call("_animate", 0.0, false)
	_check("主贴图帧号=4（左向站立）", spr.frame == 4, str(spr.frame))
	var synced := true
	for raw in vis:
		var ls: Sprite2D = raw
		if ls.frame != 4 or ls.flip_h:
			synced = false
	_check("五层帧号与主贴图同步且不翻转", synced)
	node.set("facing", 3)
	node.call("_animate", 0.0, false)
	var synced_up := true
	for raw in vis:
		var ls: Sprite2D = raw
		if ls.frame != 12:
			synced_up = false
	_check("转背时五层同步到帧 12", synced_up and spr.frame == 12)
	# 脱掉全部图层 → 底模无叠加
	RoomStateManager.clear_layers()
	node.call("refresh_outfit")
	_check("全脱后不显示图层", _visible_layers(node).is_empty())
	_check("全脱后只剩中性底模", String(spr.texture.resource_path).ends_with("art/player_layer_base.png"))
	# 回到整装 → 叠层隐藏、整装贴图回来
	RoomStateManager.set_outfit(3)
	node.call("refresh_outfit")
	_check("回整装工匠后图层隐藏", _visible_layers(node).is_empty())
	_check("回整装工匠后贴图切回整装图", String(spr.texture.resource_path).ends_with("art/player_artisan.png"))
	node.queue_free()
	_reset_all()


func _all_text(node: Node) -> String:
	var s := ""
	if node is Label:
		s += (node as Label).text + "\n"
	if node is Button:
		s += (node as Button).text + "\n"
	for c in node.get_children():
		s += _all_text(c)
	return s


func _test_ui_panel() -> void:
	_reset_all()
	var main: Node = load("res://main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	await get_tree().process_frame
	TimeManager.running = false
	var hud: CanvasLayer = main.get("hud")
	var panels: Control = hud.get("panels")
	_check("主场景加载出 HUD", hud != null and panels != null)
	# 主场景启动可能按档案/自动存档重置房间状态，这里在打开面板前重新布置测试状态
	_reset_all()
	PlayerProfileStore.unlock_cosmetic("cos_artisan")
	PlayerProfileStore.unlock_cosmetic("cos_festival")
	RoomStateManager.set_outfit(3)
	hud.call("open_panel", "wardrobe")
	await get_tree().process_frame
	panels.call("_rebuild")
	await get_tree().process_frame
	var t := _all_text(panels.get("body"))
	for key in ["套装图层（混搭）", "帽子", "上装", "围裙 / 内搭", "下装", "鞋", "全部脱掉", "整装预设中"]:
		_check("衣柜面板含「%s」" % key, t.contains(key), t.substr(0, 300))
	for key in ["亚麻布帽", "深色毡帽", "工匠外套", "正式外套", "亚麻围裙", "奶油白衬衫", "工作裤", "长裤", "耐磨靴", "皮靴"]:
		_check("衣柜面板列出部件「%s」" % key, t.contains(key), t.substr(0, 400))
	_check("整装时三处显示当前造型=整装", t.contains("当前造型：乡间工匠") or t.contains("当前造型：%s" % RoomStateManager.layer_summary_text()))
	_check("已解锁部件没有未解锁标记", not t.contains("（未解锁）"), t.substr(0, 300))
	# 在面板上直接调用图层回调：混搭工匠帽 + 庆典其余
	panels.call("_on_layer_pressed", "hat", "festival_suit")
	await get_tree().process_frame
	t = _all_text(panels.get("body"))
	_check("面板改层后进入混搭", RoomStateManager.is_layer_mode())
	_check("面板显示混搭中 5 个部位", t.contains("混搭中：已穿 5 个部位"), t.substr(t.find("当前造型"), 120))
	_check("面板摘要反映混搭结果", t.contains("深色毡帽") and t.contains("工匠外套")
		and RoomStateManager.layer_summary_text().contains("深色毡帽"), RoomStateManager.layer_summary_text())
	# 全部脱掉按钮
	panels.call("_on_clear_layers_pressed")
	await get_tree().process_frame
	t = _all_text(panels.get("body"))
	_check("面板全脱后显示 0 个部位", t.contains("混搭中：已穿 0 个部位（剩素色内衣）"), t.substr(0, 300))
	_check("面板全脱摘要正确", t.contains("当前造型：全部脱下（素色内衣）"), t.substr(0, 300))
	# 未解锁状态：两张卡/图层按钮标未解锁，点锁层被拒
	PlayerProfileStore.reset_profile()
	panels.call("_rebuild")
	await get_tree().process_frame
	t = _all_text(panels.get("body"))
	_check("未解锁时图层按钮标未解锁", t.contains("亚麻布帽（未解锁）") and t.contains("深色毡帽（未解锁）"), t.substr(0, 300))
	var before := RoomStateManager.layer_summary_text()
	panels.call("_on_layer_pressed", "hat", "artisan_suit")
	await get_tree().process_frame
	_check("面板点锁定图层被拒，造型不变", RoomStateManager.layer_summary_text() == before)
	main.queue_free()
	_reset_all()
