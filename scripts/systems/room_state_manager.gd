extends Node
## RoomStateManager —— D6 室内生活状态
## 负责：壁炉明暗、玩家外观（衣柜）、摆设家具，以及室内环境光。
## 独立存档块 room_state（存档版本 v3），老档迁移时补空块，不覆盖原字段。
##
## 交互入口仍然只有 InteractionRouter 一个：
##   wardrobe  -> cycle_outfit()
##   fireplace -> toggle_fireplace()
##   furniture -> remove_furniture_action()

signal room_state_changed(room_id: String)
signal outfit_changed(outfit_id: String)

## 可换的外观（纯数据，玩家贴图用 modulate 染色，不新增美术资源）
const OUTFITS := [
	{
		"id": "work_clothes",
		"name": "粗布工装",
		"tint": Color(1.0, 1.0, 1.0),
		"desc": "耐磨，下地干活穿它正好。",
	},
	{
		"id": "winter_coat",
		"name": "过冬厚外套",
		"tint": Color(0.86, 0.92, 1.0),
		"desc": "柜子里压了一整年，还带着樟木味。",
	},
	{
		"id": "old_vest",
		"name": "旧背心",
		"tint": Color(1.0, 0.9, 0.82),
		"desc": "洗得发白，夏天穿最凉快。",
	},
	# 两套声望里程碑套装：纯外观，不带任何数值加成，不占背包格子。
	# 解锁记在账号档案（PlayerProfileStore.cosmetics），换农场也还在。
	{
		"id": "artisan_suit",
		"name": "乡间工匠",
		"tint": Color(1.0, 1.0, 1.0),
		"sprite": "res://art/player_artisan.png",
		"unlock": "cos_artisan",
		"unlock_text": "账号声望 Lv.5 奖励",
		"theme": "暖棕 / 亚麻米白 / 低饱和橄榄绿",
		"parts": ["亚麻布帽", "工匠外套", "亚麻围裙", "工作裤", "耐磨靴"],
		"layer_art": {
			"hat": "res://art/outfit_artisan_hat.png",
			"top": "res://art/outfit_artisan_top.png",
			"apron": "res://art/outfit_artisan_apron.png",
			"bottom": "res://art/outfit_artisan_bottom.png",
			"shoes": "res://art/outfit_artisan_shoes.png",
		},
		"desc": "朴素、耐用、补过几针的乡村工作装。",
	},
	{
		"id": "festival_suit",
		"name": "庄园庆典",
		"tint": Color(1.0, 1.0, 1.0),
		"sprite": "res://art/player_festival.png",
		"unlock": "cos_festival",
		"unlock_text": "账号声望 Lv.10 奖励",
		"theme": "深森林绿 / 奶油白 / 古铜金",
		"parts": ["深色毡帽", "正式外套", "奶油白衬衫", "长裤", "皮靴"],
		"layer_art": {
			"hat": "res://art/outfit_festival_hat.png",
			"top": "res://art/outfit_festival_top.png",
			"apron": "res://art/outfit_festival_apron.png",
			"bottom": "res://art/outfit_festival_bottom.png",
			"shoes": "res://art/outfit_festival_shoes.png",
		},
		"desc": "去集市、丰收庆典和邻居婚礼才舍得穿的那一套。",
	},
]

## v1.29.0：可混搭图层。两套声望套装的每个部位都能单独穿脱/跨套混搭。
## 图层贴图仍为 128×128（4×4 帧），与整装同一帧序；整装预设保留，旧存档不受影响。
const LAYER_BASE_SPRITE := "res://art/player_layer_base.png"
const OUTFIT_LAYER_SLOTS := [
	{"id": "hat", "name": "帽子", "part": 0},
	{"id": "top", "name": "上装", "part": 1},
	{"id": "apron", "name": "围裙 / 内搭", "part": 2},
	{"id": "bottom", "name": "下装", "part": 3},
	{"id": "shoes", "name": "鞋", "part": 4},
]
## 渲染叠放顺序：底模 → 下装 → 鞋 → 上装 → 围裙/内搭 → 帽子
const LAYER_DRAW_ORDER := ["bottom", "shoes", "top", "apron", "hat"]

## 可摆放的家具：物品 ID -> 室内图集里的贴图名
## 家具目录。size 是占地格数 [宽, 高]：宽件（床/沙发/桌子）占两格，
## 摆的时候要么转成横的要么转成竖的，屋里才摆得下。
## sprite 一律指向 art/interior.png 的图集键，宽件用 `#wide` 那张两格宽的图。
const FURNITURE := {
	"furniture_stool": {"sprite": "chair_wood", "name": "木凳", "size": [1, 1], "price": 60},
	"furniture_lamp": {"sprite": "nightstand_lamp", "name": "落地灯", "size": [1, 1], "price": 140},
	"furniture_table": {"sprite": "table_wood#wide", "name": "木桌", "size": [2, 1], "price": 220},
	"furniture_dining": {"sprite": "dining_table_set#wide", "name": "餐桌", "size": [2, 1], "price": 380},
	"furniture_bed": {"sprite": "bed_red#wide", "name": "木床", "size": [2, 1], "price": 460},
	"furniture_bed_blue": {"sprite": "bed_blue#wide", "name": "蓝布床", "size": [2, 1], "price": 520},
	"furniture_sofa": {"sprite": "sofa_red#wide", "name": "红布沙发", "size": [2, 1], "price": 420},
	"furniture_sofa_blue": {"sprite": "sofa_blue#wide", "name": "蓝布沙发", "size": [2, 1], "price": 420},
	"furniture_rug_red": {"sprite": "rug_red#wide", "name": "红地毯", "size": [2, 1], "price": 160},
	"furniture_rug_blue": {"sprite": "rug_blue#wide", "name": "蓝地毯", "size": [2, 1], "price": 160},
	"furniture_bookshelf": {"sprite": "bookshelf", "name": "书架", "size": [1, 1], "price": 300},
	"furniture_wardrobe": {"sprite": "wardrobe", "name": "衣柜", "size": [1, 1], "price": 340},
	"furniture_dresser": {"sprite": "dresser", "name": "梳妆台", "size": [1, 1], "price": 260},
	"furniture_fireplace": {"sprite": "fireplace", "name": "小壁炉", "size": [1, 1], "price": 480},
	"furniture_painting": {"sprite": "painting_landscape", "name": "风景画", "size": [1, 1], "price": 180},
	"furniture_clock": {"sprite": "wall_clock", "name": "挂钟", "size": [1, 1], "price": 200},
	"furniture_plant": {"sprite": "potted_plant", "name": "盆栽", "size": [1, 1], "price": 90},
	"furniture_piano": {"sprite": "piano#wide", "name": "立式钢琴", "size": [2, 1], "price": 1600},
	"furniture_candle": {"sprite": "candle_bee", "name": "蜂蜡烛", "size": [1, 1], "price": 120},
}

const ACTION_PREFIX := "furniture:"

var rooms: Dictionary = {}
var outfit_index: int = 0
var worn_layers: Dictionary = {}
var layer_mode: bool = false
var _loaded := false


func _ready() -> void:
	reset_new_game()


func reset_new_game() -> void:
	rooms.clear()
	outfit_index = 0
	worn_layers.clear()
	layer_mode = false
	_loaded = true
	outfit_changed.emit(current_outfit_id())


# ---------------------------------------------------------------- 外观
func outfit_at(index: int) -> Dictionary:
	if index < 0 or index >= OUTFITS.size():
		return {}
	return (OUTFITS[index] as Dictionary).duplicate(true)


## 这套外观现在能不能穿：没有 unlock 字段的是初始外观；有的话要账号档案里已解锁。
func outfit_unlocked(index: int) -> bool:
	var o := outfit_at(index)
	if o.is_empty():
		return false
	var key := String(o.get("unlock", ""))
	if key == "":
		return true
	return PlayerProfileStore.has_cosmetic(key)


func current_outfit() -> Dictionary:
	if layer_mode:
		return {
			"id": "custom_outfit",
			"name": "混搭造型",
			"desc": layer_summary_text(),
			"tint": Color(1, 1, 1),
			"parts": [],
		}
	if outfit_index < 0 or outfit_index >= OUTFITS.size():
		outfit_index = 0
	return (OUTFITS[outfit_index] as Dictionary).duplicate(true)


## 当前外观对应的玩家贴图；空字符串代表用默认 art/player.png。
func outfit_sprite() -> String:
	# 混搭模式：底模用中性素体（不含工装帽/衣/裤/鞋），部件全靠图层叠上去
	if layer_mode:
		return LAYER_BASE_SPRITE
	return String((OUTFITS[outfit_index] as Dictionary).get("sprite", ""))


func current_outfit_id() -> String:
	if layer_mode:
		return "custom_outfit"
	return String((OUTFITS[outfit_index] as Dictionary).get("id", "work_clothes"))


func outfit_tint() -> Color:
	if layer_mode:
		return Color(1, 1, 1)
	return outfit_tint_of(outfit_index)


func outfit_tint_of(index: int) -> Color:
	if index < 0 or index >= OUTFITS.size():
		index = 0
	return (OUTFITS[index] as Dictionary).get("tint", Color(1, 1, 1))


## 衣柜：按顺序换下一套，返回 {ok, index, outfit, name, desc}
func cycle_outfit() -> Dictionary:
	# 锁定套装直接跳过：衣柜里"按一下换下一套"不该卡在买不到的衣服上
	for step in range(1, OUTFITS.size() + 1):
		var idx := (outfit_index + step) % OUTFITS.size()
		if outfit_unlocked(idx):
			outfit_index = idx
			break
	layer_mode = false
	worn_layers.clear()
	var o := current_outfit()
	outfit_changed.emit(current_outfit_id())
	var msg := "%s：%s" % [String(o.get("name", "")), String(o.get("desc", ""))]
	return {"ok": true, "index": outfit_index, "outfit": current_outfit_id(), "name": String(o.get("name", "")), "message": msg}


func set_outfit(index: int) -> bool:
	return bool(set_outfit_ex(index).get("ok", false))


## 带原因的换装：UI 要能告诉玩家"这套还没解锁、去哪儿拿"。
func set_outfit_ex(index: int) -> Dictionary:
	if index < 0 or index >= OUTFITS.size():
		return {"ok": false, "reason": "unknown_outfit"}
	if not outfit_unlocked(index):
		var o := outfit_at(index)
		return {"ok": false, "reason": "locked",
			"name": String(o.get("name", "")),
			"unlock_text": String(o.get("unlock_text", ""))}
	outfit_index = index
	layer_mode = false
	worn_layers.clear()
	outfit_changed.emit(current_outfit_id())
	return {"ok": true, "outfit": current_outfit_id(),
		"name": String(current_outfit().get("name", ""))}


# ---------------------------------------------------------------- 套装图层（v1.29.0）
func is_layer_mode() -> bool:
	return layer_mode


func layer_slot_ids() -> Array:
	var out: Array = []
	for raw in OUTFIT_LAYER_SLOTS:
		out.append(String((raw as Dictionary).get("id", "")))
	return out


func is_layer_slot(slot_id: String) -> bool:
	for raw in OUTFIT_LAYER_SLOTS:
		if String((raw as Dictionary).get("id", "")) == slot_id:
			return true
	return false


func layer_suit_index(suit_id: String) -> int:
	for i in OUTFITS.size():
		if String((OUTFITS[i] as Dictionary).get("id", "")) == suit_id:
			return i
	return -1


func is_layer_suit(suit_id: String) -> bool:
	var idx := layer_suit_index(suit_id)
	if idx < 0:
		return false
	var art: Dictionary = (OUTFITS[idx] as Dictionary).get("layer_art", {})
	return not art.is_empty()


func layer_piece_name(slot_id: String, suit_id: String) -> String:
	var idx := layer_suit_index(suit_id)
	if idx < 0:
		return ""
	var o: Dictionary = OUTFITS[idx]
	var part_idx := -1
	for raw in OUTFIT_LAYER_SLOTS:
		if String((raw as Dictionary).get("id", "")) == slot_id:
			part_idx = int((raw as Dictionary).get("part", -1))
			break
	var parts: Array = o.get("parts", [])
	if part_idx < 0 or part_idx >= parts.size():
		return ""
	return String(parts[part_idx])


func layer_piece_sprite(slot_id: String, suit_id: String) -> String:
	var idx := layer_suit_index(suit_id)
	if idx < 0:
		return ""
	var art: Dictionary = (OUTFITS[idx] as Dictionary).get("layer_art", {})
	return String(art.get(slot_id, ""))


func layer_suit_unlocked(suit_id: String) -> bool:
	var idx := layer_suit_index(suit_id)
	if idx < 0:
		return false
	return outfit_unlocked(idx)


## 某个部位当前实际穿的是哪套（整装预设时按预设取值；混搭时按 worn_layers）
func effective_layer(slot_id: String) -> String:
	if not is_layer_slot(slot_id):
		return ""
	if layer_mode:
		return String(worn_layers.get(slot_id, ""))
	var cur := current_outfit_id()
	var idx := layer_suit_index(cur)
	if idx < 0:
		return ""
	var art: Dictionary = (OUTFITS[idx] as Dictionary).get("layer_art", {})
	return cur if art.has(slot_id) else ""


func _ensure_layers_from_preset() -> void:
	if layer_mode:
		return
	worn_layers.clear()
	for raw in OUTFIT_LAYER_SLOTS:
		var slot := String((raw as Dictionary).get("id", ""))
		worn_layers[slot] = effective_layer(slot)
	layer_mode = true


## 单独穿/脱一个部位：suit_id 为空 = 脱掉；切进混搭模式时先把整装预设的五个部位拆进来。
func set_layer_ex(slot_id: String, suit_id: String) -> Dictionary:
	if not is_layer_slot(slot_id):
		return {"ok": false, "reason": "unknown_slot"}
	if suit_id != "":
		var idx := layer_suit_index(suit_id)
		if idx < 0:
			return {"ok": false, "reason": "unknown_suit"}
		var art: Dictionary = (OUTFITS[idx] as Dictionary).get("layer_art", {})
		if not art.has(slot_id):
			return {"ok": false, "reason": "unsupported_slot", "name": String((OUTFITS[idx] as Dictionary).get("name", ""))}
		if not outfit_unlocked(idx):
			var o: Dictionary = OUTFITS[idx]
			return {"ok": false, "reason": "locked",
				"name": String(o.get("name", "")),
				"unlock_text": String(o.get("unlock_text", ""))}
	_ensure_layers_from_preset()
	var prev := String(worn_layers.get(slot_id, ""))
	worn_layers[slot_id] = suit_id
	outfit_changed.emit(current_outfit_id())
	var msg := ""
	var piece := layer_piece_name(slot_id, suit_id)
	if suit_id == "":
		msg = ("脱下了「%s」" % layer_piece_name(slot_id, prev)) if prev != "" else "这个部位本来就是空的"
	else:
		msg = "换上了「%s」" % piece
	return {"ok": true, "slot": slot_id, "suit": suit_id, "piece": piece,
		"previous": prev, "changed": prev != suit_id, "message": msg}


func set_layer(slot_id: String, suit_id: String) -> bool:
	return bool(set_layer_ex(slot_id, suit_id).get("ok", false))


## 全部脱掉：保留混搭模式，只穿中性素体
func clear_layers() -> Dictionary:
	_ensure_layers_from_preset()
	for raw in OUTFIT_LAYER_SLOTS:
		worn_layers[String((raw as Dictionary).get("id", ""))] = ""
	outfit_changed.emit(current_outfit_id())
	return {"ok": true, "message": "把套装图层全脱了，只剩素色内衣。"}


## 当前要叠在底模上的图层贴图（按渲染顺序；非混搭模式返回空）
func outfit_layer_paths() -> Array:
	var out: Array = []
	if not layer_mode:
		return out
	for slot in LAYER_DRAW_ORDER:
		var suit := String(worn_layers.get(slot, ""))
		if suit == "":
			continue
		var path := layer_piece_sprite(slot, suit)
		if path != "" and ResourceLoader.exists(path):
			out.append(path)
	return out


func layer_summary_text() -> String:
	if not layer_mode:
		return String((OUTFITS[outfit_index] as Dictionary).get("name", ""))
	var names: Array = []
	for raw in OUTFIT_LAYER_SLOTS:
		var slot := String((raw as Dictionary).get("id", ""))
		var suit := String(worn_layers.get(slot, ""))
		if suit == "":
			continue
		var nm := layer_piece_name(slot, suit)
		if nm != "":
			names.append(nm)
	if names.is_empty():
		return "全部脱下（素色内衣）"
	return " + ".join(names)


# ---------------------------------------------------------------- 房间状态
func ensure_room(room_id: String) -> Dictionary:
	if not rooms.has(room_id):
		rooms[room_id] = {"fireplace": false, "furniture": []}
	var st: Dictionary = rooms[room_id]
	if not st.has("furniture"):
		st["furniture"] = []
	if not st.has("fireplace"):
		st["fireplace"] = false
	return st


func room_state(room_id: String) -> Dictionary:
	return ensure_room(room_id).duplicate(true)


func is_fireplace_lit(room_id: String) -> bool:
	return bool(ensure_room(room_id).get("fireplace", false))


## 只有农舍有壁炉；其它房间返回失败原因，保持“设备决定能力”的口径
func has_fireplace(room_id: String) -> bool:
	return room_id == "house"


func set_fireplace(room_id: String, on: bool) -> Dictionary:
	if not has_fireplace(room_id):
		return {"ok": false, "message": "这里没有壁炉"}
	var st := ensure_room(room_id)
	if bool(st.get("fireplace", false)) == on:
		return {"ok": true, "lit": on, "message": "炉火已经很旺了" if on else "炉子早就熄了"}
	st["fireplace"] = on
	room_state_changed.emit(room_id)
	return {"ok": true, "lit": on, "message": "炉火噼啪烧起来了" if on else "把炉火压灭了"}


func toggle_fireplace(room_id: String) -> Dictionary:
	return set_fireplace(room_id, not is_fireplace_lit(room_id))


# ---------------------------------------------------------------- 环境光
## 室内环境光：夜里更暗；壁炉点着时偏暖且提亮
func ambient(room_id: String) -> Color:
	var hour := int(float(TimeManager.total_minutes) / 60.0) % 24
	var base := 1.0
	var tint := Color(1, 1, 1)
	if hour >= 20 or hour < 5:
		base = 0.62
		tint = Color(0.78, 0.84, 1.0)
	elif hour >= 18 or hour < 6:
		base = 0.8
		tint = Color(0.9, 0.93, 1.0)
	elif hour >= 17:
		base = 0.92
		tint = Color(1.0, 0.95, 0.88)
	if is_fireplace_lit(room_id):
		base = minf(1.0, base + 0.16)
		tint = Color(minf(1.0, tint.r * 1.12), minf(1.0, tint.g * 1.02), minf(1.0, tint.b * 0.86))
	return Color(base * tint.r, base * tint.g, base * tint.b, 1.0)


# ---------------------------------------------------------------- 家具
## 房间舒适度档位：从低到高。bonus 是「睡一觉后当天精力上限」的加成，
## 只给到 15，和全家共餐的 +20 上限错开，避免两套加成叠成无限精力。
const COMFORT_TIERS := [
	{"min": 90, "label": "考究", "bonus": 15},
	{"min": 70, "label": "雅致", "bonus": 10},
	{"min": 45, "label": "舒适", "bonus": 5},
	{"min": 20, "label": "朴素", "bonus": 0},
	{"min": 0, "label": "简陋", "bonus": 0},
]


## 一件家具值多少舒适度：按售价折算基础分（贵的东西天然更舒服），再乘品质倍率。
## 倍率直接复用卖价那套（1.00–1.50），不另造一张表——同一件东西不该有两套"好不好"。
func furniture_comfort(item_id: String, quality: String) -> float:
	var price := float(furniture_def(item_id).get("price", 60))
	var base := clampf(round(price / 60.0), 1.0, 10.0)
	return base * InventoryManager.quality_price_factor(quality)


## 房间舒适度：全部家具的舒适度之和，封顶 100。
## 老档家具没有 quality 字段，按未定级读（倍率 1.0），不会凭空变差。
func comfort(room_id: String) -> Dictionary:
	var list: Array = ensure_room(room_id).get("furniture", [])
	var raw := 0.0
	# v1.53.0：屋里买下的固定陈设（壁炉之类）也算这间房的舒适度，家具一件没摆也生效
	var bonus_fix := 0.0
	if FurnitureManager != null and FurnitureManager.has_method("comfort_bonus"):
		bonus_fix = float(FurnitureManager.comfort_bonus(room_id))
		raw += bonus_fix
	for raw_entry in list:
		if typeof(raw_entry) != TYPE_DICTIONARY:
			continue  # 脏档条目当作不存在，不让整间屋子的舒适度读取崩掉
		var e: Dictionary = raw_entry
		raw += furniture_comfort(String(e.get("item", "")), String(e.get("quality", InventoryManager.UNKNOWN)))
	var score := int(round(minf(raw, 100.0)))
	var tier: Dictionary = COMFORT_TIERS[COMFORT_TIERS.size() - 1]
	for t in COMFORT_TIERS:
		if score >= int((t as Dictionary).get("min", 0)):
			tier = t
			break
	return {
		"score": score,
		"tier": String(tier.get("label", "简陋")),
		"bonus": int(tier.get("bonus", 0)),
		"count": list.size(),
		"fixture_bonus": int(round(bonus_fix)),
	}


func comfort_text(room_id: String) -> String:
	var c := comfort(room_id)
	if int(c.get("count", 0)) == 0:
		return "这个房间还空着"
	return "舒适度 %d（%s）· %d 件家具" % [int(c.get("score", 0)), String(c.get("tier", "")), int(c.get("count", 0))]


func is_furniture(item_id: String) -> bool:
	return FURNITURE.has(item_id)


func furniture_def(item_id: String) -> Dictionary:
	return (FURNITURE.get(item_id, {}) as Dictionary).duplicate(true)


## 家具的占地格数（考虑当前朝向）
func furniture_size(item_id: String, rotation: int = 0) -> Vector2i:
	var sz: Array = (FURNITURE.get(item_id, {}) as Dictionary).get("size", [1, 1])
	var w := int(sz[0])
	var h := int(sz[1]) if sz.size() > 1 else 1
	if rotation % 2 == 1:
		return Vector2i(h, w)
	return Vector2i(w, h)


## 一件已摆家具实际占用的所有格子（存档里只存左上角 + 朝向）
func occupied_cells(entry: Dictionary) -> Array:
	var item_id := String(entry.get("item", ""))
	var c: Array = entry.get("cell", [0, 0])
	var origin := Vector2i(int(c[0]), int(c[1]))
	var sz := furniture_size(item_id, int(entry.get("rot", 0)))
	var out: Array = []
	for y in range(sz.y):
		for x in range(sz.x):
			out.append(origin + Vector2i(x, y))
	return out


func furniture_sprites() -> Array:
	var out: Array = []
	for k in FURNITURE.keys():
		out.append(String(FURNITURE[k].get("sprite", "")))
	return out


func furniture_in(room_id: String) -> Array:
	return (ensure_room(room_id).get("furniture", []) as Array).duplicate(true)


## 按格子查家具：宽件占几格就几格都命中，点边角也能搬走它，
## 否则玩家会以为"这块地毯明明铺在这儿却点不动"。
func furniture_at(room_id: String, cell: Vector2i) -> Dictionary:
	for f in furniture_in(room_id):
		if occupied_cells(f).has(cell):
			return f
	return {}


## 这两格上有没有别的东西（家具或房间固有道具）
func cell_blocked(room_id: String, cell: Vector2i, ignore_origin: Vector2i = Vector2i(-9, -9)) -> Dictionary:
	for f in furniture_in(room_id):
		var c: Array = f.get("cell", [0, 0])
		if Vector2i(int(c[0]), int(c[1])) == ignore_origin:
			continue
		if occupied_cells(f).has(cell):
			return {"blocked": true, "by": "furniture", "item": String(f.get("item", ""))}
	var room: Dictionary = InteriorEnvironment.layout_room(room_id)
	for p in room.get("props", []):
		var pc: Array = (p as Dictionary).get("cell", [0, 0])
		if Vector2i(int(pc[0]), int(pc[1])) == cell:
			return {"blocked": true, "by": "prop", "item": String((p as Dictionary).get("name", ""))}
	return {"blocked": false}


## 旋转已摆的家具：横躺的床转成竖的。转不开就原样不动并说明原因。
func rotate_furniture(room_id: String, cell: Vector2i) -> Dictionary:
	var f := furniture_at(room_id, cell)
	if f.is_empty():
		return {"ok": false, "message": "这一格没有家具"}
	var item_id := String(f.get("item", ""))
	var sz := furniture_size(item_id, 0)
	if sz.x == sz.y:
		return {"ok": false, "message": "%s是方方正正的，转不转都一样" % InventoryManager.item_name(item_id)}
	var new_rot := (int(f.get("rot", 0)) + 1) % 2
	var origin: Array = f.get("cell", [0, 0])
	var origin_v := Vector2i(int(origin[0]), int(origin[1]))
	var new_size := furniture_size(item_id, new_rot)
	var room: Dictionary = InteriorEnvironment.layout_room(room_id)
	var rs: Array = room.get("size", [20, 11])
	for y in range(new_size.y):
		for x in range(new_size.x):
			var target := origin_v + Vector2i(x, y)
			if target.x < 0 or target.y < 0 or target.x >= int(rs[0]) or target.y >= int(rs[1]):
				return {"ok": false, "message": "转过来就顶到墙了"}
			if cell_blocked(room_id, target, origin_v).get("blocked", false):
				return {"ok": false, "message": "转过来会压到别的东西"}
	var list: Array = ensure_room(room_id).get("furniture", [])
	for i in list.size():
		var e: Dictionary = list[i]
		if Vector2i(int((e.get("cell", [0, 0]) as Array)[0]), int((e.get("cell", [0, 0]) as Array)[1])) == origin_v:
			e["rot"] = new_rot
			list[i] = e
			ensure_room(room_id)["furniture"] = list
			room_state_changed.emit(room_id)
			return {"ok": true, "message": "%s转过来了" % InventoryManager.item_name(item_id), "rot": new_rot}
	return {"ok": false, "message": "没找到这件家具"}


## 这两格上有没有别的东西（家具或房间固有道具）


func action_id_for(room_id: String, cell: Vector2i) -> String:
	return "%s%s:%d,%d" % [ACTION_PREFIX, room_id, cell.x, cell.y]


func is_furniture_action(action_id: String) -> bool:
	return action_id.begins_with(ACTION_PREFIX)


## 解析 furniture:<room>:<x>,<y>
func parse_furniture_action(action_id: String) -> Dictionary:
	if not is_furniture_action(action_id):
		return {}
	var body := action_id.substr(ACTION_PREFIX.length())
	var parts := body.split(":", false, 1)
	if parts.size() != 2:
		return {}
	var coord := String(parts[1]).split(",")
	if coord.size() != 2:
		return {}
	return {"room": String(parts[0]), "cell": Vector2i(int(coord[0]), int(coord[1]))}


## 摆放：门口两格 / 已有家具 / 越界 / 重叠都拒绝；成功后扣背包、写房间状态。
## cell 是家具占地左上角，rot=1 时横向/纵向对调（宽件转成竖的）。
func place_furniture(room_id: String, cell: Vector2i, item_id: String, rotation: int = 0) -> Dictionary:
	if not is_furniture(item_id):
		return {"ok": false, "message": "这个不能摆"}
	if InventoryManager.get_count(item_id) < 1:
		return {"ok": false, "message": "背包里没有%s" % InventoryManager.item_name(item_id)}
	var chk := InteractionRouter.can_place_furniture(room_id, cell, item_id, rotation)
	if not bool(chk.get("ok", false)):
		return {"ok": false, "message": String(chk.get("reason", "这里摆不下"))}
	# 摆下去之前取成色：这件家具从此代表它当初是用什么料做出来的
	var q_place := InventoryManager.quality_in("bag", item_id)
	var removed := InventoryManager.remove_item(item_id, 1)
	if removed <= 0:
		return {"ok": false, "message": "背包里没有%s" % InventoryManager.item_name(item_id)}
	var st := ensure_room(room_id)
	(st["furniture"] as Array).append({"item": item_id, "cell": [cell.x, cell.y], "rot": rotation % 2,
		"quality": q_place})
	room_state_changed.emit(room_id)
	return {"ok": true, "message": "把%s摆好了" % String(furniture_def(item_id).get("name", item_id)), "cell": cell}


## 自动找最近的空格（玩家脚下排除，门口两格排除），给背包里的“摆到房间”按钮用
func place_near_player(room_id: String, item_id: String) -> Dictionary:
	if not is_furniture(item_id):
		return {"ok": false, "message": "这个不能摆"}
	var origin := Vector2(5.0, 5.0)
	if GameManager.player != null:
		origin = GameManager.player.position / 32.0
	var best := Vector2i(-1, -1)
	var best_d := 1e9
	for y in range(2, 10):
		for x in range(1, 19):
			var cell := Vector2i(x, y)
			if not furniture_at(room_id, cell).is_empty():
				continue
			if not bool(InteractionRouter.can_place_furniture(room_id, cell).get("ok", false)):
				continue
			var d := Vector2(x + 0.5, y + 0.5).distance_to(origin)
			if d < best_d:
				best_d = d
				best = cell
	if best.x < 0:
		return {"ok": false, "message": "屋里已经没有空地了"}
	return place_furniture(room_id, best, item_id)


## 搬走：家具回背包，房间状态同步
func remove_furniture(room_id: String, cell: Vector2i) -> Dictionary:
	var st := ensure_room(room_id)
	var list: Array = st.get("furniture", [])
	for i in list.size():
		var f: Dictionary = list[i]
		# 覆盖命中：床占两格，点右边那一格也该能搬走
		if not occupied_cells(f as Dictionary).has(cell):
			continue
		var item_id := String(f.get("item", ""))
		if InventoryManager.add_item(item_id, 1) <= 0:
			return {"ok": false, "message": "背包放不下，先腾点地方"}
		list.remove_at(i)
		st["furniture"] = list
		room_state_changed.emit(room_id)
		return {"ok": true, "message": "把%s收回背包" % InventoryManager.item_name(item_id), "item": item_id}
	return {"ok": false, "message": "这里没有摆家具"}


func remove_furniture_action(action_id: String) -> Dictionary:
	var p := parse_furniture_action(action_id)
	if p.is_empty():
		return {"ok": false, "message": "这件家具找不到"}
	return remove_furniture(String(p["room"]), p["cell"])


# ---------------------------------------------------------------- 存档
func serialize() -> Dictionary:
	var out: Dictionary = {}
	for room_id in rooms.keys():
		var st: Dictionary = rooms[room_id]
		var fs: Array = []
		for f in st.get("furniture", []):
			var item: Dictionary = f
			var c: Array = item.get("cell", [0, 0])
			fs.append({"item": String(item.get("item", "")), "cell": [int(c[0]), int(c[1])],
				"rot": int(item.get("rot", 0)) % 2})
		out[String(room_id)] = {"fireplace": bool(st.get("fireplace", false)), "furniture": fs}
	var layers_out: Dictionary = {}
	if layer_mode:
		for raw in OUTFIT_LAYER_SLOTS:
			var slot := String((raw as Dictionary).get("id", ""))
			layers_out[slot] = String(worn_layers.get(slot, ""))
	return {"outfit": current_outfit_id(), "outfit_index": outfit_index, "rooms": out,
		"layer_mode": layer_mode, "layers": layers_out}


func deserialize(data: Dictionary) -> void:
	rooms.clear()
	var idx := int(data.get("outfit_index", -1))
	if idx < 0:
		idx = _index_of_outfit(str(data.get("outfit", "work_clothes")))
	outfit_index = clampi(idx, 0, OUTFITS.size() - 1)
	# 存档里的套装可能已经不可用（换设备、档案被重置），退回初始工装而不是穿一身空气
	if not outfit_unlocked(outfit_index):
		outfit_index = 0
	layer_mode = bool(data.get("layer_mode", false))
	worn_layers.clear()
	if layer_mode:
		var raw_layers: Variant = data.get("layers", {})
		if typeof(raw_layers) == TYPE_DICTIONARY:
			for raw in OUTFIT_LAYER_SLOTS:
				var slot := String((raw as Dictionary).get("id", ""))
				var suit := String((raw_layers as Dictionary).get(slot, ""))
				if suit == "":
					continue
				var sidx := layer_suit_index(suit)
				if sidx < 0:
					continue
				var art: Dictionary = (OUTFITS[sidx] as Dictionary).get("layer_art", {})
				if not art.has(slot) or not outfit_unlocked(sidx):
					continue
				worn_layers[slot] = suit
	var rs: Dictionary = data.get("rooms", {})
	for room_id in rs.keys():
		var raw: Dictionary = rs[room_id]
		var fs: Array = []
		for f in raw.get("furniture", []):
			var item: Dictionary = f
			if not is_furniture(String(item.get("item", ""))):
				continue
			var c: Array = item.get("cell", [0, 0])
			# v27 老档没有 rot：默认 0（横放），旧档读进来不会变成竖着的怪东西
			fs.append({"item": String(item.get("item", "")), "cell": [int(c[0]), int(c[1])],
				"rot": int(item.get("rot", 0)) % 2})
		rooms[String(room_id)] = {"fireplace": bool(raw.get("fireplace", false)), "furniture": fs}
	outfit_changed.emit(current_outfit_id())


func _index_of_outfit(outfit_id: String) -> int:
	for i in OUTFITS.size():
		if String((OUTFITS[i] as Dictionary).get("id", "")) == outfit_id:
			return i
	return 0
