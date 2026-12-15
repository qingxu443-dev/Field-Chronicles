extends Node
## 衣柜与两套声望套装测试：解锁判定 / 换装拒绝 / 循环跳过锁定 / 贴图切换 /
## 存档往返 / 读档回退 / 账号级解锁跨档保留
## 运行：godot --headless --path <project> res://tests/test_wardrobe.tscn

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 衣柜与套装测试 ========")
	TimeManager.running = false
	_test_outfit_table()
	_test_locked_rejected()
	_test_unlock_then_wear()
	_test_cycle_skips_locked()
	_test_player_sprite()
	_test_serialize_roundtrip()
	_test_load_fallback()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 衣柜通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _reset_profile() -> void:
	PlayerProfileStore.reset_profile()


func _test_outfit_table() -> void:
	_check("外观表至少 5 套", RoomStateManager.OUTFITS.size() >= 5,
		"实际 %d" % RoomStateManager.OUTFITS.size())
	var artisan := RoomStateManager.outfit_at(3)
	_check("工匠套有专属贴图", String(artisan.get("sprite", "")) != "")
	_check("工匠套贴图文件存在", ResourceLoader.exists(String(artisan.get("sprite", ""))))
	_check("工匠套挂 cos_artisan", String(artisan.get("unlock", "")) == "cos_artisan")
	var festival := RoomStateManager.outfit_at(4)
	_check("庆典套挂 cos_festival", String(festival.get("unlock", "")) == "cos_festival")
	_check("庆典套贴图文件存在", ResourceLoader.exists(String(festival.get("sprite", ""))))
	_check("初始外观无解锁门槛", String(RoomStateManager.outfit_at(0).get("unlock", "")) == "")
	_check("基础外观都算已解锁",
		RoomStateManager.outfit_unlocked(0) and RoomStateManager.outfit_unlocked(1)
		and RoomStateManager.outfit_unlocked(2))


func _test_locked_rejected() -> void:
	_reset_profile()
	RoomStateManager.outfit_index = 0
	var res := RoomStateManager.set_outfit_ex(3)
	_check("未解锁时换工匠套被拒", not bool(res.get("ok", true)))
	_check("拒绝原因是 locked", String(res.get("reason", "")) == "locked")
	_check("拒绝时带上解锁条件", String(res.get("unlock_text", "")).contains("Lv.5"))
	_check("被拒后仍穿原外观", int(RoomStateManager.outfit_index) == 0)
	_check("set_outfit 旧接口同样返回 false", not RoomStateManager.set_outfit(4))


func _test_unlock_then_wear() -> void:
	_reset_profile()
	PlayerProfileStore.unlock_cosmetic("cos_artisan")
	_check("解锁后判定为可穿", RoomStateManager.outfit_unlocked(3))
	var res := RoomStateManager.set_outfit_ex(3)
	_check("解锁后能换上工匠套", bool(res.get("ok", false)))
	_check("当前外观 id 正确", String(RoomStateManager.current_outfit_id()) == "artisan_suit")
	_check("current_outfit 带贴图路径",
		String(RoomStateManager.outfit_sprite()) == "res://art/player_artisan.png")
	_check("套装 tint 为白色（贴图自带配色，不再二次染色）",
		RoomStateManager.outfit_tint() == Color(1, 1, 1))
	# 未解锁的庆典仍然不能穿
	_check("另一套仍锁定", not bool(RoomStateManager.set_outfit_ex(4).get("ok", true)))
	_reset_profile()
	_check("档案重置后套装重新锁定", not RoomStateManager.outfit_unlocked(3))


func _test_cycle_skips_locked() -> void:
	_reset_profile()
	RoomStateManager.outfit_index = 0
	var seen: Array = []
	for i in 5:
		var o := RoomStateManager.cycle_outfit()
		if not seen.has(String(o.get("outfit", ""))):
			seen.append(String(o.get("outfit", "")))
	_check("无解锁时循环只走 3 套基础外观", seen.size() == 3, str(seen))
	PlayerProfileStore.unlock_cosmetic("cos_artisan")
	RoomStateManager.outfit_index = 2
	var nxt := RoomStateManager.cycle_outfit()
	_check("解锁后循环能走到工匠套", String(nxt.get("outfit", "")) == "artisan_suit",
		String(nxt.get("outfit", "")))
	RoomStateManager.outfit_index = 3
	var back := RoomStateManager.cycle_outfit()
	_check("从工匠套再循环回到工装（跳过锁定的庆典）",
		String(back.get("outfit", "")) == "work_clothes", String(back.get("outfit", "")))
	_reset_profile()


func _test_player_sprite() -> void:
	_reset_profile()
	RoomStateManager.outfit_index = 0
	var node: Node = load("res://scripts/world/player.gd").new()
	if node == null:
		_check("玩家节点可实例化", false)
		return
	add_child(node)
	var spr: Sprite2D = node.get("sprite")
	_check("玩家有 sprite", spr != null)
	if spr == null:
		node.queue_free()
		return
	_check("初始穿工装贴图",
		String(spr.texture.resource_path).ends_with("art/player.png"),
		String(spr.texture.resource_path))
	PlayerProfileStore.unlock_cosmetic("cos_artisan")
	RoomStateManager.set_outfit(3)
	node.call("refresh_outfit")
	_check("换工匠套后贴图切到 player_artisan.png",
		String(spr.texture.resource_path).ends_with("art/player_artisan.png"),
		String(spr.texture.resource_path))
	_check("换装后帧数仍是 4×4", spr.hframes == 4 and spr.vframes == 4)
	PlayerProfileStore.unlock_cosmetic("cos_festival")
	RoomStateManager.set_outfit(4)
	node.call("refresh_outfit")
	_check("换庆典套后贴图切到 player_festival.png",
		String(spr.texture.resource_path).ends_with("art/player_festival.png"),
		String(spr.texture.resource_path))
	RoomStateManager.set_outfit(0)
	node.call("refresh_outfit")
	_check("换回工装贴图恢复默认",
		String(spr.texture.resource_path).ends_with("art/player.png"),
		String(spr.texture.resource_path))
	node.queue_free()
	_reset_profile()


func _test_serialize_roundtrip() -> void:
	_reset_profile()
	PlayerProfileStore.unlock_cosmetic("cos_festival")
	RoomStateManager.set_outfit(4)
	var data := RoomStateManager.serialize()
	_check("序列化写入 outfit_index=4", int(data.get("outfit_index", -1)) == 4)
	_check("序列化写入 outfit id", String(data.get("outfit", "")) == "festival_suit")
	RoomStateManager.outfit_index = 0
	RoomStateManager.deserialize(data)
	_check("反序列化读回庆典套", int(RoomStateManager.outfit_index) == 4)
	_check("反序列化后贴图路径正确",
		String(RoomStateManager.outfit_sprite()) == "res://art/player_festival.png")
	_reset_profile()


func _test_load_fallback() -> void:
	# 存档里写着穿套装，但账号档案里没有这件外观（换设备 / 清档）→ 退回工装
	_reset_profile()
	var data := {"outfit": "artisan_suit", "outfit_index": 3, "rooms": {}}
	RoomStateManager.deserialize(data)
	_check("未解锁存档里的套装退回工装", int(RoomStateManager.outfit_index) == 0,
		str(RoomStateManager.outfit_index))
	_check("退回后外观 id 是 work_clothes",
		String(RoomStateManager.current_outfit_id()) == "work_clothes")
	# 越界索引同样安全
	RoomStateManager.deserialize({"outfit_index": 99, "rooms": {}})
	_check("越界索引被夹到合法范围", int(RoomStateManager.outfit_index) < RoomStateManager.OUTFITS.size())
	_reset_profile()