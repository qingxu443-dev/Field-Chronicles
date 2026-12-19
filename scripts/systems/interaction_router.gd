extends Node
## InteractionRouter —— D5 统一交互路由
## 目标：action_id / action_type / 目标定义 / 条件校验 / 成功失败反馈全部集中在这里。
## UI 与玩家只发起 request，不直接改资金、库存、时间；业务由这里调用各系统服务。
##
## 交互目标分两类：
##   functional —— 真正改状态（睡眠、进厨房、开容器、商店、出门）
##   narrative  —— 只给叙述反馈（衣柜、壁炉、钢琴、宠物、对话…）
## 装饰物（没有 action_id 的 prop）不注册，因此永远不会有交互提示。

signal interaction_done(action_id: String, ok: bool, category: String)

const DATA_PATH := "res://data/interiors.json"
const L2_DATA_PATH := "res://data/interiors_l2.json"
const CATEGORY_FUNCTIONAL := "functional"
const CATEGORY_NARRATIVE := "narrative"
## 旅店住一晚的房费（金）。写死一个数而不是走《07》定价，是因为它不参与商品价格体系
const INN_FEE := 25

## action_type → 业务元信息（业务描述 / 存档字段 / 成功反馈 / 失败反馈 / 分类）
const TYPE_DEFS := {
	"exit": {
		"category": "functional",
		"business": "离开室内，回到进来的那扇门口",
		"save": "player",
		"ok": "推门出去了",
		"fail": "门被挡住了，出不去",
	},
	"sleep": {
		"category": "functional",
		"business": "推进到次日 06:00 并自动存档",
		"save": "calendar",
		"ok": "一觉睡到第二天早上 6:00",
		"fail": "这里没有床，得回农舍睡",
	},
	"kitchen": {
		"category": "functional",
		"business": "按设施（料理台/炉灶）打开厨房面板并领取台面成品",
		"save": "kitchen",
		"ok": "打开了厨房",
		"fail": "这个设施现在用不了",
	},
	"community_kitchen": {
		"category": "functional",
		"business": "会堂公共灶台：用背包食材做社区餐食，并交付本周社区餐桌订单",
		"save": "community_kitchen",
		"ok": "打开了社区厨房",
		"fail": "公共灶台现在腾不出手",
	},
	"container": {
		"category": "functional",
		"business": "打开容器面板（仓库/背包/冰箱/粮桶）",
		"save": "containers",
		"ok": "打开了容器",
		"fail": "这个容器打不开",
	},
	"shop": {
		"category": "functional",
		"business": "打开商店面板买卖种子与农产品",
		"save": "economy",
		"ok": "打开了商店",
		"fail": "商店现在没开门",
	},
	"seed_bin": {
		"category": "functional",
		"business": "打开种子柜（复用商店面板）",
		"save": "economy",
		"ok": "打开了种子柜",
		"fail": "种子柜锁着",
	},
	"fertilizer_catalog": {
		"category": "functional",
		"business": "翻看肥料目录（复用商店面板）",
		"save": "economy",
		"ok": "翻开了肥料目录",
		"fail": "肥料目录暂时看不了",
	},
	"ledger": {
		"category": "functional",
		"business": "查看仓库台账（复用仓库面板）",
		"save": "economy",
		"ok": "翻开了台账",
		"fail": "台账打不开",
	},
	"grain_storage": {
		"category": "functional",
		"business": "打开粮桶（复用仓库面板）",
		"save": "containers",
		"ok": "撩开了粮桶",
		"fail": "粮桶打不开",
	},
	"deed_archive": {
		"category": "functional",
		"business": "看地契箱里的扩建图纸，确认住宅扩建（D11，预设升级）",
		"save": "environment",
		"ok": "翻开了扩建图纸",
		"fail": "图纸现在翻不开",
	},
	"house_plan": {
		"category": "functional",
		"business": "东厢书桌：铺开住宅规划与施工订单，确认扩建项目（D20）",
		"save": "construction",
		"ok": "在书桌上铺开了住宅图纸",
		"fail": "桌上的图纸收起来了",
	},
	"research_desk": {
		"category": "functional",
		"business": "东厢书架：整理已发现的资料，进入研究台（D20）",
		"save": "none",
		"ok": "把散着的资料按类归好",
		"fail": "资料被压在箱子底下了",
	},
	"facility_station": {
		"category": "functional",
		"business": "工坊管理站：统一查看设施状态、位置、网络、产能与统计（W-9）",
		"save": "buildings",
		"ok": "翻开了设施台账",
		"fail": "台账现在翻不开",
	},
	"crafting": {
		"category": "functional",
		"business": "打开工坊木工台：选配方、看加工队列、取走成品（D12）",
		"save": "crafting",
		"ok": "木工台的刨花还没扫",
		"fail": "木工台现在用不了，得先盖好工坊",
	},
	"lamp": {
		"category": "functional",
		"business": "开关室内灯具：只改局部光效，不耗燃料也不推进时间（D11）",
		"save": "environment",
		"ok": "",
		"fail": "这盏灯现在点不着",
	},
	"knowledge": {
		"category": "functional",
		"business": "打开农事手册与作物图鉴（codex 面板）",
		"save": "none",
		"ok": "翻开了农事手册",
		"fail": "书现在翻不开",
	},
	"wardrobe": {
		"category": "functional",
		"business": "打开衣柜换衣：衣服 / 手套 / 鞋子各一件，另有只改颜色的外观",
		"save": "room_state",
		"ok": "",
		"fail": "衣柜打不开",
	},
	"fireplace": {
		"category": "functional",
		"business": "点着 / 熄灭壁炉，改变室内环境光",
		"save": "room_state",
		"ok": "",
		"fail": "炉子点不着",
	},
	"furniture": {
		"category": "functional",
		"business": "把摆出来的家具收回背包",
		"save": "room_state",
		"ok": "",
		"fail": "这件家具搬不动",
	},
	"music": {
		"category": "narrative",
		"business": "钢琴演奏氛围反馈",
		"save": "none",
		"ok": "",
		"fail": "琴键按不动",
	},
	"journal": {
		"category": "functional",
		"business": "打开农场日记（真实事件记录）",
		"save": "none",
		"ok": "翻开了农场日记",
		"fail": "桌面被占着",
	},
	"pet": {
		"category": "functional",
		"business": "照料宠物（抚摸 / 喂食 / 玩耍 / 休息）",
		"save": "pets",
		"ok": "",
		"fail": "它跑开了",
	},
	"dialogue": {
		"category": "narrative",
		"business": "NPC 条件对话（在场校验 / 日程 / 关系 / 委托）",
		"save": "npcs",
		"ok": "",
		"fail": "对方没空理你",
	},
	"say": {
		"category": "narrative",
		"business": "对物件的一句感想",
		"save": "none",
		"ok": "",
		"fail": "没什么可说的",
	},
	"market_board": {
		"category": "functional",
		"business": "看行情板：今日报价、商店库存与收购订单（D10）",
		"save": "market",
		"ok": "翻开了价目册，行情和收购单都在上面",
		"fail": "行情板被收起来了",
	},
	"bakery_counter": {
		"category": "functional",
		"business": "借用面包房烤炉：打开厨房面板，用同一套料理与品质规则",
		"save": "kitchen",
		"ok": "炉子还热着，案板空出来了",
		"fail": "炉子凉了，今天不烤了",
	},
	"inn_bed": {
		"category": "functional",
		"business": "旅店付费住一晚：扣房费后推进到次日 06:00、恢复体力并自动存档",
		"save": "calendar",
		"ok": "在旅店睡了一晚",
		"fail": "这张床今晚有人了",
	},
	# v1.56.0：给旅店老板娘兜售成菜与酒（量很小，一天一趟）
	"inn_pitch": {
		"category": "functional",
		"business": "向旅店老板娘推销几份成菜或酒：先听她要什么，再搭一次话成交，钱当场结",
		"save": "inn_pitch",
		"ok": "跟老板娘谈了这一趟",
		"fail": "这趟没谈成",
	},
	"festival_stall": {
		"category": "functional",
		"business": "秋收节的长桌：交祭品、领回礼（只在节庆当天的白天开）",
		"save": "festivals",
		"ok": "长桌上摆满了今年最好的东西",
		"fail": "摊子已经收了",
	},
	"town_notice": {
		"category": "functional",
		"business": "读村镇公告墙：打开奥德布鲁克公告栏（与广场公告栏同一份数据）",
		"save": "market",
		"ok": "公告墙上的纸被风吹得轻轻响",
		"fail": "公告墙被布盖上了",
	},
	"variety_showcase": {
		"category": "narrative",
		"business": "看品种展示柜",
		"save": "none",
		"ok": "",
		"fail": "展示柜锁着",
	},
	"town_shop_display": {
		"category": "functional",
		"business": "炉边小馆六格橱窗：从背包上架成品食物、改定价档、取出橱窗存货",
		"save": "town_shop",
		"ok": "打开橱窗陈列台",
		"fail": "陈列台还没归你，先买下炉边小馆",
	},
	"town_shop_register": {
		"category": "functional",
		"business": "炉边小馆收银台：查看昨日结算明细并领取待收货款",
		"save": "town_shop",
		"ok": "打开收银台账本",
		"fail": "收银台还没归你，先买下炉边小馆",
	},
	# v1.52.0：酒馆室内四处独立交互物 + 四件可解锁陈设
	"tavern_wall": {
		"category": "functional",
		"business": "酒馆酒墙：上架/换格/取下瓶装酒",
		"save": "tavern",
		"ok": "走到酒墙前",
		"fail": "酒墙还没钉好，先把店装修起来",
	},
	"tavern_bar": {
		"category": "functional",
		"business": "吧台：看今晚定价档与客流预估",
		"save": "tavern",
		"ok": "扶着吧台",
		"fail": "吧台还没装好",
	},
	"tavern_cellar": {
		"category": "functional",
		"business": "后窖：存放不衰减的酒、与酒墙互搬",
		"save": "tavern",
		"ok": "掀开后窖的活板门",
		"fail": "后窖还锁着",
	},
	"tavern_register": {
		"category": "functional",
		"business": "酒馆收银台：领取昨晚营业额与近 7 日账本",
		"save": "tavern",
		"ok": "开收银台",
		"fail": "收银台还没摆上",
	},
	"tavern_unlock": {
		"category": "functional",
		"business": "买下一件店内陈设（壁炉 / 音乐角 / 长条卡座 / 后窖酒桶架）",
		"save": "tavern",
		"ok": "添了一件陈设",
		"fail": "这件东西现在还添不了",
	},
	# v1.53.0：农舍 / 仓库 / 作坊里的可解锁陈设（木箱围挡 → 真家具）
	"furniture_unlock": {
		"category": "functional",
		"business": "买下一件屋里的陈设（壁炉 / 衣柜 / 货架 / 工具墙 / 记账台）",
		"save": "furniture",
		"ok": "添了一件陈设",
		"fail": "这件东西现在还添不了",
	},
	# v1.54.0：晚上守在酒馆门口收货的商人（人在店里才聊得上）
	# v1.55.0：第一次搭话报行情，再搭一次话就能还价（一晚一次，谈成当晚每瓶加价）
	"tavern_merchant": {
		"category": "functional",
		"business": "跟商人聊今晚这一单：收几瓶、什么价、钱进收银台；再搭一次话可以还价",
		"save": "tavern",
		"ok": "跟商人聊了两句",
		"fail": "这会儿门口没人",
	},
	# v1.54.0：小店 / 储藏间的陈设沿用 furniture_unlock（FurnitureManager 按房间判定）
}

## 存档字段 → 允许的映射（"none" 表示不依赖存档块）
const SAVE_FIELDS := ["calendar", "economy", "inventory", "kitchen", "community_kitchen", "town_shop", "tavern", "furniture", "inn_pitch", "soil", "buildings", "containers", "room_state", "player", "npcs", "pets", "market", "environment", "construction", "crafting", "world_objects", "none"]

## 门在房间里自动生成；每间可进入的房都要登记在这里，check_all_rooms 会逐间体检
const ROOM_IDS := ["house", "warehouse", "shop", "workshop", "storage", "workroom", "bakery", "inn", "hall", "town_shop", "tavern"]

## 容器类交互点 → 真实容器 ID（其余走通用仓库面板）
const CONTAINER_BY_ACTION := {
	"house_pantry": "warehouse",
	"house_fridge": "fridge",
	"warehouse_crate": "warehouse",
	"warehouse_grain": "grain_bin",
	"house_storage": "house_storage",
	"workshop_stock": "workshop_stock",
	"cabinet_storage": "house_cabinet",
	"cellar_storage": "house_cellar",
}

var _defs: Dictionary = {}          # action_id -> definition
var _order: Array = []              # 注册顺序，测试用
var _dup_ids: Array = []
var _loaded := false

## 测试注入：open_panel 的替身（UI 冒烟里用真实 HUD）
var panel_spy: Callable = Callable()


func _ready() -> void:
	ensure_loaded()


# ---------------------------------------------------------------- 装载
func ensure_loaded() -> void:
	if _loaded:
		return
	reload()


func reload() -> void:
	_defs.clear()
	_order.clear()
	_dup_ids.clear()
	_loaded = true
	var f := FileAccess.open(DATA_PATH, FileAccess.READ)
	if f == null:
		push_error("[interaction] 读不到 %s" % DATA_PATH)
		return
	var data: Variant = JSON.parse_string(f.get_as_text())
	if typeof(data) != TYPE_DICTIONARY:
		push_error("[interaction] interiors.json 解析失败")
		return
	for room_id in (data as Dictionary).keys():
		var room: Dictionary = (data as Dictionary)[room_id]
		_register_room(String(room_id), room)
		_register_door(String(room_id), room)
	# D20：扩建后的预设房间（house_l2 等）单独一份，只登记家具目标，不重复登记门
	# （门由 InteriorWorld 按房间现生成，这里多登记会让 exit 目标撞 id）
	var l2 := FileAccess.open(L2_DATA_PATH, FileAccess.READ)
	if l2 != null:
		var extra: Variant = JSON.parse_string(l2.get_as_text())
		if typeof(extra) == TYPE_DICTIONARY:
			for room_id in (extra as Dictionary).keys():
				_register_room(String(room_id), (extra as Dictionary)[room_id], true)


func _register_room(room_id: String, room: Dictionary, skip_existing: bool = false) -> void:
	for p in room.get("props", []):
		var item: Dictionary = p
		if item.has("npc"):
			# D7：NPC 不注册静态目标，对话入口按日程现算（<npc_id>_talk）
			continue
		if not item.has("action_id"):
			continue
		var aid := String(item.get("action_id", ""))
		if aid == "":
			continue
		# D20：扩建房间复用主屋的同一张床/衣柜等目标时，沿用已经登记的定义，不制造重复 id
		if skip_existing and _defs.has(aid):
			continue
		var atype := String(item.get("action_type", item.get("action", "")))
		if atype == "":
			# 有 action_id 却没有类型：视为配置错误，登记为未知类型，测试会抓到
			atype = "unknown"
		var meta: Dictionary = TYPE_DEFS.get(atype, {})
		var cell: Array = item.get("cell", [0, 0])
		var def := {
			"action_id": aid,
			"action_type": atype,
			"category": String(meta.get("category", CATEGORY_NARRATIVE)),
			"room": room_id,
			"prop": String(item.get("name", "")),
			"cell": Vector2i(int(cell[0]), int(cell[1])),
			"prompt": String(item.get("prompt", "")),
			"text": String(item.get("text", "")),
			"facility": String(item.get("facility", "")),
			"container": String(CONTAINER_BY_ACTION.get(aid, "")),
			"npc": String(item.get("npc", "")),
			"business": String(meta.get("business", "")),
			"save_field": String(meta.get("save", "none")),
			"ok_text": String(meta.get("ok", "")),
			"fail_text": String(meta.get("fail", "")),
			"known_type": TYPE_DEFS.has(atype),
		}
		_add(def)


func _register_door(room_id: String, room: Dictionary) -> void:
	var d: Array = room.get("door", [0, 0])
	var meta: Dictionary = TYPE_DEFS["exit"]
	_add({
		"action_id": "%s_door" % room_id,
		"action_type": "exit",
		"category": CATEGORY_FUNCTIONAL,
		"room": room_id,
		"prop": "door",
		"cell": Vector2i(int(d[0]), int(d[1])),
		"prompt": "离开这间屋",
		"text": "",
		"facility": "",
		"container": "",
		"business": String(meta.get("business", "")),
		"save_field": String(meta.get("save", "player")),
		"ok_text": String(meta.get("ok", "")),
		"fail_text": String(meta.get("fail", "")),
		"known_type": true,
	})


func _add(def: Dictionary) -> void:
	var aid := String(def["action_id"])
	if _defs.has(aid):
		_dup_ids.append(aid)
		return
	_defs[aid] = def
	_order.append(aid)


# ---------------------------------------------------------------- 查询
func definitions() -> Array:
	ensure_loaded()
	var out: Array = []
	for aid in _order:
		out.append((_defs[aid] as Dictionary).duplicate(true))
	return out


func definition(action_id: String) -> Dictionary:
	ensure_loaded()
	var d: Dictionary = _defs.get(action_id, {})
	if not d.is_empty():
		return d.duplicate(true)
	# 摆件家具与 NPC 对话是按现场状态现算的目标
	return _dynamic_def(action_id)


func has(action_id: String) -> bool:
	ensure_loaded()
	return _defs.has(action_id)


## 房间里的摆件不是配置表里的静态目标，按 action_id 现算一条定义
func _dynamic_def(action_id: String) -> Dictionary:
	# D7：NPC 对话目标 `<npc_id>_talk` 由日程现算（NPC 在哪个房间就在哪里可对话）
	if action_id.ends_with("_talk"):
		var nid := action_id.trim_suffix("_talk")
		if NpcManager.has_npc(nid):
			var room := NpcManager.current_room(nid)
			var meta: Dictionary = TYPE_DEFS["dialogue"]
			return {
				"action_id": action_id,
				"action_type": "dialogue",
				"category": String(meta.get("category", CATEGORY_NARRATIVE)),
				"room": room,
				"prop": NpcManager.sprite_of(nid),
				"cell": NpcManager.spot_in(nid, room),
				"prompt": "和%s说话" % NpcManager.display_name(nid),
				"text": "",
				"facility": "",
				"container": "",
				"npc": nid,
				"business": String(meta.get("business", "")),
				"save_field": String(meta.get("save", "npcs")),
				"ok_text": String(meta.get("ok", "")),
				"fail_text": String(meta.get("fail", "")),
				"known_type": true,
			}
	if not RoomStateManager.is_furniture_action(action_id):
		return {}
	var p := RoomStateManager.parse_furniture_action(action_id)
	if p.is_empty():
		return {}
	var room := String(p["room"])
	var cell: Vector2i = p["cell"]
	var placed := RoomStateManager.furniture_at(room, cell)
	if placed.is_empty():
		return {}
	var item_id := String(placed.get("item", ""))
	var meta: Dictionary = TYPE_DEFS["furniture"]
	return {
		"action_id": action_id,
		"action_type": "furniture",
		"category": String(meta.get("category", CATEGORY_FUNCTIONAL)),
		"room": room,
		"prop": item_id,
		"cell": cell,
		"prompt": "搬走%s" % InventoryManager.item_name(item_id),
		"text": "",
		"facility": "",
		"container": "",
		"business": String(meta.get("business", "")),
		"save_field": String(meta.get("save", "room_state")),
		"ok_text": String(meta.get("ok", "")),
		"fail_text": String(meta.get("fail", "")),
		"known_type": true,
	}


func action_ids() -> Array:
	ensure_loaded()
	return _order.duplicate()


func duplicate_ids() -> Array:
	ensure_loaded()
	return _dup_ids.duplicate()


func known_types() -> Array:
	return TYPE_DEFS.keys()


## 当前房间的交互点（含门），给提示与调试用
func for_room(room_id: String) -> Array:
	ensure_loaded()
	var out: Array = []
	for aid in _order:
		if String(_defs[aid].get("room", "")) == room_id:
			out.append((_defs[aid] as Dictionary).duplicate(true))
	return out


func find_by_type(room_id: String, action_type: String) -> Dictionary:
	ensure_loaded()
	for aid in _order:
		var d: Dictionary = _defs[aid]
		if String(d.get("room", "")) == room_id and String(d.get("action_type", "")) == action_type:
			return d.duplicate(true)
	for aid in _order:
		var d: Dictionary = _defs[aid]
		if String(d.get("action_type", "")) == action_type:
			return d.duplicate(true)
	return {}


## 装饰物永远没有提示：只有注册过的 action_id 才有 prompt
func prompt_for(target: Dictionary) -> String:
	var aid := String(target.get("action_id", ""))
	if aid == "" or not has(aid):
		return ""
	return String(definition(aid).get("prompt", ""))


## 27 个目标的矩阵表格（静态 NPC 目标改由日程现算，故比 29 少两个）
func matrix() -> Array:
	ensure_loaded()
	var rows: Array = []
	for aid in _order:
		var d: Dictionary = _defs[aid]
		rows.append({
			"action_id": aid,
			"action_type": String(d.get("action_type", "")),
			"category": String(d.get("category", "")),
			"room": String(d.get("room", "")),
			"business": String(d.get("business", "")),
			"service": _service_of(String(d.get("action_type", ""))),
			"prerequisite": _prerequisite_text(d),
			"ok_feedback": _ok_text_of(d),
			"fail_feedback": _fail_text_of(d),
			"save_field": String(d.get("save_field", "none")),
		})
	return rows


func _service_of(action_type: String) -> String:
	match action_type:
		"exit":
			return "GameManager/室内场景"
		"sleep":
			return "TimeManager + SaveManager"
		"kitchen":
			return "KitchenManager + HUD"
		"community_kitchen":
			return "CommunityKitchenManager + HUD"
		"town_shop_display", "town_shop_register":
			return "TownShopManager + HUD"
		"tavern_wall", "tavern_bar", "tavern_cellar", "tavern_register", "tavern_unlock":
			return "TavernManager + HUD"
		"tavern_merchant":
			return "TavernManager（营业时段 / 今晚那一单）"
		"inn_pitch":
			return "InnPitchManager（营业时段 / 当天的收购单）"
		"furniture_unlock":
			return "FurnitureManager + InteriorWorld"
		"container", "grain_storage":
			return "InventoryManager + HUD"
		"shop", "seed_bin", "fertilizer_catalog", "ledger":
			return "EconomyManager + InventoryManager + HUD"
		"knowledge":
			return "CropManager（图鉴）"
		"wardrobe":
			return "EquipmentManager（装备）+ RoomStateManager（外观）"
		"fireplace", "furniture":
			return "RoomStateManager"
		"pet":
			return "PetManager（状态 / 亲密 / 冷却）"
		"dialogue":
			return "NpcManager（日程 / 关系 / 委托）"
		"market_board":
			return "EconomyManager（统一报价）+ MarketManager（库存 / 订单）"
		"lamp":
			return "InteriorEnvironment（灯具光效，不耗燃料）"
		"deed_archive":
			return "ConstructionManager（施工订单 / 工期推进）"
		"facility_station":
			return "FacilityAdmin + BuildingManager（设施台账 / 状态 / 统计）"
		"crafting":
			return "CraftingManager（配方队列 / 木工台）"
		"journal":
			return "日记（D8）"
		_:
			return "叙述反馈"


func _prerequisite_text(d: Dictionary) -> String:
	var t := String(d.get("action_type", ""))
	match t:
		"sleep":
			return "房间必须是农舍"
		"kitchen":
			return "设施必须是料理台或炉灶"
		"community_kitchen":
			return "房间必须是奥德布鲁克社区会堂；食材放在背包里，每天最多开 2 锅"
		"town_shop_display", "town_shop_register":
			return "房间必须是炉边小馆，且小馆已购买"
		"tavern_wall", "tavern_bar", "tavern_cellar", "tavern_register", "tavern_unlock":
			return "房间必须是橡木塞酒馆，且酒馆已买下并装修"
		"tavern_merchant":
			return "须在酒馆内、营业时段（18:00–02:00），且今晚这单非空"
		"inn_pitch":
			return "须在 Fox & Thistle 旅店内、07:00–22:00，且手里有成菜或酒"
		"furniture_unlock":
			return "这一件事必须摆在它自己那间房里"
		"container", "grain_storage":
			return "容器已开放"
		"fireplace":
			return "房间必须有壁炉"
		"furniture":
			return "这一格确实摆着家具"
		"dialogue":
			return "NPC 此刻必须在这一间房（按日程）"
		"pet":
			return "宠物必须在当前房间且已经认识"
		"market_board":
			return "行情每天刷新；订单过期作废且不扣物品"
		"lamp":
			return "这一间房必须真的装着这盏灯"
		"deed_archive":
			return "住宅还没到最大规模；扩建前会先展示新边界、费用与材料"
		_:
			return "无"


func _ok_text_of(d: Dictionary) -> String:
	var t := String(d.get("ok_text", ""))
	if t != "":
		return t
	var text := String(d.get("text", ""))
	return text if text != "" else "（已触发）"


func _fail_text_of(d: Dictionary) -> String:
	var t := String(d.get("fail_text", ""))
	return t if t != "" else "现在用不了"


# ---------------------------------------------------------------- 校验
func validate(action_id: String, ctx: Dictionary = {}) -> Dictionary:
	ensure_loaded()
	if not _defs.has(action_id):
		var dyn := _dynamic_def(action_id)
		if dyn.is_empty():
			if RoomStateManager.is_furniture_action(action_id):
				return {"ok": false, "reason": "这里没有摆家具"}
			return {"ok": false, "reason": "没有这个交互目标：%s" % action_id}
		return _validate_def(dyn, ctx)
	return _validate_def(_defs[action_id], ctx)


func _validate_def(d: Dictionary, ctx: Dictionary) -> Dictionary:
	if not bool(d.get("known_type", true)):
		return {"ok": false, "reason": "未知的交互类型：%s" % String(d.get("action_type", ""))}
	var t := String(d.get("action_type", ""))
	match t:
		"dialogue":
			var nid := _npc_of(d, ctx)
			if nid == "":
				return {"ok": false, "reason": "这里没有这个人"}
			var room := String(ctx.get("room", d.get("room", "")))
			var pc := NpcManager.presence_check(nid, room)
			if not bool(pc.get("ok", false)):
				return {"ok": false, "reason": String(pc.get("reason", d.get("fail_text", "对方没空理你")))}
		"sleep":
			if String(ctx.get("room", d.get("room", ""))) != "house":
				return {"ok": false, "reason": String(d.get("fail_text", "这里没有床，得回农舍睡"))}
		"inn_bed":
			var iroom := String(ctx.get("room", d.get("room", "")))
			if iroom != "inn":
				return {"ok": false, "reason": String(d.get("fail_text", "这不是旅店的床"))}
			# 房费在这里先判，避免「睡完才发现钱不够」这种扣不动又推进了时间的半成品状态
			if int(EconomyManager.money) < INN_FEE:
				return {"ok": false, "reason": "住一晚要 %d 金，你现在不够（还有 %d 金）" % [INN_FEE, int(EconomyManager.money)]}
		"inn_pitch":
			var proom2 := String(ctx.get("room", d.get("room", "")))
			if proom2 != "inn":
				return {"ok": false, "reason": String(d.get("fail_text", "旅店柜台在 Fox & Thistle 里"))}
			if not InnPitchManager.is_open_now():
				return {"ok": false, "reason": "老板娘这会儿不在柜台后（07:00–22:00 收货）"}
		"fireplace":
			var froom := String(ctx.get("room", d.get("room", "")))
			if not RoomStateManager.has_fireplace(froom):
				return {"ok": false, "reason": String(d.get("fail_text", "这里没有壁炉"))}
		"kitchen":
			var fac := String(ctx.get("facility", d.get("facility", "")))
			if fac == "":
				fac = "counter"
			if not KitchenManager.FACILITY_NAMES.has(fac):
				return {"ok": false, "reason": "不认识的厨房设施：%s" % fac}
		"community_kitchen":
			var croom := String(ctx.get("room", d.get("room", "")))
			if croom != "" and croom != "hall":
				return {"ok": false, "reason": String(d.get("fail_text", "社区厨房在社区会堂里"))}
		"town_shop_display", "town_shop_register":
			var sroom := String(ctx.get("room", d.get("room", "")))
			if sroom != "town_shop":
				return {"ok": false, "reason": "这里不是炉边小馆"}
			if not TownShopManager.is_owned():
				return {"ok": false, "reason": String(d.get("fail_text", "先买下炉边小馆"))}
		"tavern_wall", "tavern_bar", "tavern_cellar", "tavern_register", "tavern_unlock":
			var troom := String(ctx.get("room", d.get("room", "")))
			if troom != "tavern":
				return {"ok": false, "reason": "这里不是橡木塞酒馆"}
			if not TavernManager.can_open():
				return {"ok": false, "reason": String(d.get("fail_text", "先把酒馆买下并装修"))}
			if t == "tavern_unlock":
				var uid_v := String(d.get("action_id", "")).trim_prefix("tavern_unlock_")
				if uid_v == "" or TavernManager.interior_def(uid_v).is_empty():
					return {"ok": false, "reason": "没有这件陈设"}
			if t == "tavern_merchant" and not TavernManager.merchant_visiting():
				return {"ok": false, "reason": "这会儿门口没人"}
		"furniture_unlock":
			var fuid := String(d.get("action_id", d.get("unlock", ""))).trim_prefix("furniture_unlock_")
			if fuid == "" or FurnitureManager.def_by_uid(fuid).is_empty():
				return {"ok": false, "reason": "没有这件陈设"}
			var froom := String(ctx.get("room", d.get("room", "")))
			var fdef := FurnitureManager.def_by_uid(fuid)
			if froom != "" and froom != String(fdef.get("room", "")):
				return {"ok": false, "reason": "这件东西不摆在这一间房"}
		"pet":
			var pid := _pet_of(d, ctx)
			if pid == "" or not PetManager.has_pet(pid):
				return {"ok": false, "reason": String(d.get("fail_text", "它跑开了"))}
			var proom := String(ctx.get("room", d.get("room", "")))
			if proom != "" and PetManager.current_room(pid) != proom:
				return {"ok": false, "reason": "%s这会儿不在这一间房" % PetManager.display_name(pid)}
		"lamp":
			var lroom := String(ctx.get("room", d.get("room", "")))
			if not InteriorEnvironment.has_light(lroom, String(d.get("action_id", ""))):
				return {"ok": false, "reason": String(d.get("fail_text", "这里没有这盏灯"))}
		"container", "grain_storage":
			var cid := String(ctx.get("container", d.get("container", "")))
			if cid != "":
				if not InventoryManager.has_container(cid):
					return {"ok": false, "reason": "没有这个容器：%s" % cid}
				if not InventoryManager.is_container_open(cid):
					return {"ok": false, "reason": "%s还没开放" % cid}
	return {"ok": true, "reason": ""}


## 宠物目标属于哪只宠物：优先 ctx，其次按 action_id 反查 pets.json
func _pet_of(d: Dictionary, ctx: Dictionary) -> String:
	var pid := String(ctx.get("pet", ""))
	if pid != "":
		return pid
	return PetManager.by_action(String(d.get("action_id", "")))


## 宠物面板：把要点开的那一只交给 HUD
func _open_pet(pet_id: String) -> void:
	if panel_spy.is_valid():
		panel_spy.call("pet:%s" % pet_id)
		return
	if GameManager.hud != null and GameManager.hud.has_method("open_pet"):
		GameManager.hud.call("open_pet", pet_id)
		return
	GameManager.notify("（调试环境）这里会打开「%s」的面板" % PetManager.display_name(pet_id))


## 对话目标属于哪个 NPC：优先 ctx，其次配置字段，最后从 `<npc_id>_talk` 解析
func _npc_of(d: Dictionary, ctx: Dictionary) -> String:
	var nid := String(ctx.get("npc", d.get("npc", "")))
	if nid != "":
		return nid
	var aid := String(d.get("action_id", ""))
	if aid.ends_with("_talk"):
		return aid.trim_suffix("_talk")
	return ""


# ---------------------------------------------------------------- 请求（唯一入口）
## target 可以直接给 action_id，也可以只给 action_type（旧调用方兼容）
func request_by(target: Dictionary, ctx: Dictionary = {}) -> Dictionary:
	var aid := String(target.get("action_id", ""))
	if aid != "" and (has(aid) or RoomStateManager.is_furniture_action(aid) or not _dynamic_def(aid).is_empty()):
		return request(aid, ctx)
	var atype := String(target.get("action_type", target.get("action", "")))
	var room := String(ctx.get("room", target.get("room", "")))
	var d := find_by_type(room, atype)
	if d.is_empty():
		var msg := "这个还用不了：%s" % atype
		GameManager.notify(msg)
		return {"ok": false, "action_id": "", "message": msg, "category": "", "handled": false}
	if String(target.get("text", "")) != "":
		ctx = ctx.duplicate(true)
		ctx["text"] = String(target.get("text", ""))
	if String(target.get("facility", "")) != "":
		ctx = ctx.duplicate(true)
		ctx["facility"] = String(target.get("facility", ""))
	return request(String(d["action_id"]), ctx)


func request(action_id: String, ctx: Dictionary = {}) -> Dictionary:
	ensure_loaded()
	var chk := validate(action_id, ctx)
	var d := definition(action_id)
	if d.is_empty():
		d = _dynamic_def(action_id)
	if not bool(chk.get("ok", false)):
		var fail := String(chk.get("reason", "现在用不了"))
		if fail == "":
			fail = _fail_text_of(d)
		GameManager.notify(fail)
		interaction_done.emit(action_id, false, String(d.get("category", "")))
		return {"ok": false, "action_id": action_id, "message": fail, "category": String(d.get("category", "")), "handled": false}
	var res := _dispatch(d, ctx)
	var ok := bool(res.get("ok", false))
	if ok:
		interaction_done.emit(action_id, true, String(d.get("category", "")))
	return res


## 容器面板：能开独立容器就开，不能就退回仓库面板（保持旧行为）
func _open_container(cid: String) -> bool:
	if panel_spy.is_valid():
		panel_spy.call("container:%s" % cid)
		return true
	if GameManager.hud != null and GameManager.hud.has_method("open_container"):
		GameManager.hud.call("open_container", cid)
		return true
	return false


## 其他系统（对话效果等）打开面板也走这里，保证测试与真实 UI 同一入口
func open_panel(mode: String) -> void:
	_open_panel(mode)


## UI 只发这个：打开面板一律通过这里，避免 UI 直接改业务数据
func _open_panel(mode: String) -> void:
	if panel_spy.is_valid():
		panel_spy.call(mode)
		return
	if GameManager.hud != null and GameManager.hud.has_method("open_panel"):
		GameManager.hud.call("open_panel", mode)
	else:
		GameManager.notify("（调试环境）这里会打开「%s」面板" % mode)


func _say(msg: String) -> void:
	if msg != "":
		GameManager.notify(msg)


func _ok(d: Dictionary, msg: String = "") -> Dictionary:
	var text := msg if msg != "" else _ok_text_of(d)
	_say(text)
	return {"ok": true, "action_id": String(d.get("action_id", "")), "message": text, "category": String(d.get("category", "")), "handled": true}


func _dispatch(d: Dictionary, ctx: Dictionary) -> Dictionary:
	var t := String(d.get("action_type", ""))
	match t:
		"exit":
			# 借来的炉子跟着屋子走：出了门就不再是你的
			KitchenManager.clear_borrowed()
			var cb: Callable = ctx.get("on_exit", Callable())
			if cb.is_valid():
				cb.call()
			return _ok(d)
		"sleep":
			TimeManager.sleep_until_morning()
			VitalityManager.sleep_reset()
			var saved: Dictionary = {"ok": true, "message": ""}
			if not SaveManager.suppress_auto_save:
				saved = SaveManager.save_game(0, true)
			var msg := _ok_text_of(d)
			var c := RoomStateManager.comfort("house")
			var cb := int(c.get("bonus", 0))
			if cb > 0:
				msg = "%s（卧室舒适度 %d · %s，今天精力上限 +%d）" % [msg,
					int(c.get("score", 0)), String(c.get("tier", "")), cb]
			elif int(c.get("count", 0)) == 0:
				msg = "%s（卧室还空着：摆上床、桌子、沙发，睡得舒服第二天精力上限更高）" % msg
			else:
				msg = "%s（卧室舒适度 %d · %s，摆放更多更好的家具能提高第二天的精力上限）" % [msg,
					int(c.get("score", 0)), String(c.get("tier", ""))]
			if not bool(saved.get("ok", false)):
				msg = "%s（自动存档失败：%s）" % [msg, String(saved.get("message", ""))]
			return _ok(d, msg)
		"kitchen":
			var fac := String(ctx.get("facility", d.get("facility", "")))
			if fac == "":
				fac = "counter"
			KitchenManager.set_facility(fac)
			KitchenManager.collect_pending()
			_open_panel("kitchen")
			return _ok(d)
		"town_shop_display":
			_open_panel("town_shop_display")
			return _ok(d)
		"town_shop_register":
			_open_panel("town_shop_register")
			return _ok(d)
		"tavern_wall":
			_open_panel("tavern_wall")
			return _ok(d)
		"tavern_bar":
			_open_panel("tavern_bar")
			return _ok(d)
		"tavern_cellar":
			_open_panel("tavern_cellar")
			return _ok(d)
		"tavern_register":
			_open_panel("tavern_register")
			return _ok(d)
		"tavern_merchant":
			# v1.55.0：第一次是行情，再搭一次话就是还价（一晚一次）
			var brief: Dictionary = TavernManager.merchant_talk()
			if not bool(brief.get("ok", false)):
				return {"ok": false, "action_id": String(d.get("action_id", "")),
					"message": String(brief.get("text", "这会儿门口没人")),
					"category": String(d.get("category", "")), "handled": false}
			return _ok(d, String(brief.get("text", "")))
		"tavern_unlock":
			var uid := String(d.get("action_id", "")).trim_prefix("tavern_unlock_")
			if TavernManager.has_interior(uid):
				var seen := TavernManager.interior_def(uid)
				return _ok(d, "%s已经摆在这儿了：%s" % [String(seen.get("name", "")), String(seen.get("desc", ""))])
			var bought: Dictionary = TavernManager.buy_interior(uid)
			if not bool(bought.get("ok", false)):
				return {"ok": false, "action_id": String(d.get("action_id", "")),
					"message": String(bought.get("message", "添不了")), "category": String(d.get("category", "")),
					"handled": false}
			return _ok(d, String(bought.get("message", "")))
		"furniture_unlock":
			var fuid2 := String(d.get("action_id", d.get("unlock", ""))).trim_prefix("furniture_unlock_")
			if FurnitureManager.has(fuid2):
				var fseen: Dictionary = FurnitureManager.def_by_uid(fuid2)
				# v1.58.0：带 open_container 的陈设（如旧木书架）买过之后再按一次就是打开它
				var fbox := String(fseen.get("open_container", ""))
				if fbox != "" and _open_container(fbox):
					return _ok(d, "拉开%s" % String(fseen.get("name", "柜子")))
				return _ok(d, "%s已经摆在这儿了：%s" % [String(fseen.get("name", "")), String(fseen.get("desc", ""))])
			var fbought: Dictionary = FurnitureManager.buy(fuid2)
			if not bool(fbought.get("ok", false)):
				return {"ok": false, "action_id": String(d.get("action_id", "")),
					"message": String(fbought.get("message", "添不了")), "category": String(d.get("category", "")),
					"handled": false}
			return _ok(d, String(fbought.get("message", "")))
		"community_kitchen":
			_open_panel("community_kitchen")
			return _ok(d)
		"container":
			var cid := String(d.get("container", ""))
			if cid == "":
				cid = String(ctx.get("container", ""))
			if cid != "" and _open_container(cid):
				return _ok(d, "打开%s" % _container_name(cid))
			_open_panel("warehouse")
			return _ok(d)
		"grain_storage":
			GameManager.notify("打开%s" % _container_name("grain_bin"))
			_open_panel("warehouse")
			return _ok(d)
		"shop", "seed_bin", "fertilizer_catalog":
			_open_panel("shop")
			return _ok(d)
		"ledger":
			_open_panel("warehouse")
			return _ok(d)
		"knowledge":
			_open_panel("codex")
			return _ok(d)
		"market_board":
			_open_panel("market")
			return _ok(d)
		"bakery_counter":
			# 面包房不新造一套烘焙规则：借用同一套厨房系统，炉子是人家砌在墙里的砖炉——
			# 这里不要求玩家自己扩建，出了门立刻还回去
			KitchenManager.set_facility("oven", true)
			KitchenManager.collect_pending()
			_open_panel("kitchen")
			return _ok(d)
		"inn_bed":
			EconomyManager.money -= INN_FEE
			TimeManager.sleep_until_morning()
			VitalityManager.sleep_reset()
			var inn_saved: Dictionary = {"ok": true, "message": ""}
			if not SaveManager.suppress_auto_save:
				inn_saved = SaveManager.save_game(0, true)
			var inn_msg := "%s（房费 %d 金），一觉到早上 6:00" % [String(d.get("ok_text", "在旅店睡了一晚")), INN_FEE]
			if not bool(inn_saved.get("ok", false)):
				inn_msg = "%s（自动存档失败：%s）" % [inn_msg, String(inn_saved.get("message", ""))]
			return _ok(d, inn_msg)
		"inn_pitch":
			var pr: Dictionary = InnPitchManager.talk()
			if not bool(pr.get("ok", false)):
				return {"ok": false, "action_id": String(d.get("action_id", "")),
					"message": String(pr.get("text", "这趟没谈成")),
					"category": String(d.get("category", "")), "handled": false}
			return _ok(d, String(pr.get("text", "")))
		"festival_stall":
			_open_panel("festival")
			return _ok(d)
		"town_notice":
			_open_panel("town_board")
			return _ok(d)
		"deed_archive":
			_open_panel("expand")
			return _ok(d)
		"house_plan":
			_open_panel("expand")
			return _ok(d)
		"research_desk":
			_open_panel("research")
			return _ok(d)
		"facility_station":
			_open_panel("workshop_station")
			return _ok(d)
		"crafting":
			_open_panel("craft")
			return _ok(d)
		"lamp":
			var lamp_room := String(ctx.get("room", d.get("room", "")))
			var lit := InteriorEnvironment.toggle_light(lamp_room, String(d.get("action_id", "")))
			if not bool(lit.get("ok", false)):
				GameManager.notify(String(lit.get("message", "这盏灯现在点不着")))
				return {"ok": false, "action_id": String(d.get("action_id", "")), "message": String(lit.get("message", "")),
					"category": String(d.get("category", "")), "handled": false}
			return _ok(d, String(lit.get("message", "")))
		"pet":
			var pid := _pet_of(d, ctx)
			_open_pet(pid)
			return _ok(d, "蹲下来看了看%s" % PetManager.display_name(pid))
		"journal":
			_open_panel("journal")
			return _ok(d)
		"wardrobe":
			# 衣柜改成打开换装面板：衣服/手套/鞋子 + 外观染色都在面板里选
			_open_panel("wardrobe")
			return _ok(d, "")
		"fireplace":
			var room := String(ctx.get("room", d.get("room", "")))
			var lit := RoomStateManager.toggle_fireplace(room)
			if not bool(lit.get("ok", false)):
				return {"ok": false, "action_id": String(d.get("action_id", "")), "message": String(lit.get("message", "")), "category": String(d.get("category", "")), "handled": false}
			return _ok(d, String(lit.get("message", "")))
		"furniture":
			var moved := RoomStateManager.remove_furniture_action(String(d.get("action_id", "")))
			if not bool(moved.get("ok", false)):
				return {"ok": false, "action_id": String(d.get("action_id", "")), "message": String(moved.get("message", "")), "category": String(d.get("category", "")), "handled": false}
			return _ok(d, String(moved.get("message", "")))
		"dialogue":
			var nid := _npc_of(d, ctx)
			var room := String(ctx.get("room", d.get("room", "")))
			var talk := NpcManager.talk(nid, room)
			if not bool(talk.get("ok", false)):
				var fm := String(talk.get("message", "对方没空理你"))
				GameManager.notify(fm)
				return {"ok": false, "action_id": String(d.get("action_id", "")), "message": fm,
					"category": String(d.get("category", "")), "handled": false}
			_open_panel("dialogue")
			return {"ok": true, "action_id": String(d.get("action_id", "")),
				"message": String(talk.get("message", "")), "category": String(d.get("category", "")),
				"handled": true}
		_:
			# narrative：只给配置文案，绝不改库存/资金/时间
			var text := String(ctx.get("text", d.get("text", "")))
			return _ok(d, text if text != "" else _ok_text_of(d))


func _container_name(cid: String) -> String:
	var def := InventoryManager.container_def(cid)
	return String(def.get("name", cid))


# ---------------------------------------------------------------- 房间结构检查（出口保护 / 家具占位）
## 出口保护 + 基本结构：门必须在底行、门两格不能被实心家具占用、每间房恰好一个出口目标
func check_room(room_id: String) -> Dictionary:
	ensure_loaded()
	var room: Dictionary = InteriorEnvironment.layout_room(room_id)
	if room.is_empty():
		return {"ok": false, "problems": ["没有房间 %s" % room_id]}
	var problems: Array = []
	var sz: Array = room.get("size", [20, 11])
	var w := int(sz[0])
	var h := int(sz[1])
	var d: Array = room.get("door", [int(w / 2) - 1, h - 1])
	var door := Vector2i(int(d[0]), int(d[1]))
	if door.y != h - 1:
		problems.append("门不在底行")
	if door.x < 1 or door.x + 1 > w - 2:
		problems.append("门超出可通行范围")

	var door_cells := [door, door + Vector2i(1, 0)]
	for p in room.get("props", []):
		var item: Dictionary = p
		var cell: Array = item.get("cell", [0, 0])
		var c := Vector2i(int(cell[0]), int(cell[1]))
		if c.x < 0 or c.y < 0 or c.x >= w or c.y >= h:
			problems.append("家具越界：%s" % String(item.get("name", "")))
		if bool(item.get("solid", true)) and door_cells.has(c):
			problems.append("门口被实心家具挡住：%s" % String(item.get("name", "")))

	var exits := 0
	for aid in _order:
		var def: Dictionary = _defs[aid]
		if String(def.get("room", "")) == room_id and String(def.get("action_type", "")) == "exit":
			exits += 1
	if exits != 1:
		problems.append("出口目标数量异常：%d" % exits)
	return {"ok": problems.is_empty(), "problems": problems}


func check_all_rooms() -> Dictionary:
	var out: Dictionary = {}
	var all_ok := true
	for rid in ROOM_IDS:
		var r := check_room(String(rid))
		out[String(rid)] = r
		if not bool(r.get("ok", false)):
			all_ok = false
	return {"ok": all_ok, "rooms": out}


## 家具占位：不能放在门口两格、不能和已有家具同格、不能出界
## item_id 为空时按 1×1 判（老调用点/老测试仍然成立）；
## 给了 item_id 就按这件家具的占地逐个格子查，宽件不会压到人。
func can_place_furniture(room_id: String, cell: Vector2i, item_id: String = "", rotation: int = 0) -> Dictionary:
	ensure_loaded()
	var room: Dictionary = InteriorEnvironment.layout_room(room_id)
	if room.is_empty():
		return {"ok": false, "reason": "没有房间 %s" % room_id}
	var sz: Array = room.get("size", [20, 11])
	if cell.x < 0 or cell.y < 0 or cell.x >= int(sz[0]) or cell.y >= int(sz[1]):
		return {"ok": false, "reason": "超出房间范围"}
	var d: Array = room.get("door", [int(sz[0]) / 2 - 1, int(sz[1]) - 1])
	var door := Vector2i(int(d[0]), int(d[1]))
	if cell == door or cell == door + Vector2i(1, 0):
		return {"ok": false, "reason": "门口两格要留出来"}
	for p in room.get("props", []):
		var item: Dictionary = p
		var pc: Array = item.get("cell", [0, 0])
		if Vector2i(int(pc[0]), int(pc[1])) == cell:
			return {"ok": false, "reason": "这一格已经有 %s" % String(item.get("name", ""))}
	# 宽件：把每一格都过一遍，别出现"床的一头插进墙里也能摆"的漏洞
	if item_id != "":
		var fs := RoomStateManager.furniture_size(item_id, rotation)
		for dy in range(fs.y):
			for dx in range(fs.x):
				var target := cell + Vector2i(dx, dy)
				if target.x < 0 or target.y < 0 or target.x >= int(sz[0]) or target.y >= int(sz[1]):
					return {"ok": false, "reason": "家具超出房间"}
				if target == door or target == door + Vector2i(1, 0):
					return {"ok": false, "reason": "门口两格要留出来"}
				var hit := RoomStateManager.cell_blocked(room_id, target)
				if bool(hit.get("blocked", false)):
					if String(hit.get("by", "")) == "furniture":
						return {"ok": false, "reason": "这里已经摆了一件家具"}
					return {"ok": false, "reason": "这一格已经有 %s" % String(hit.get("item", ""))}
	return {"ok": true, "reason": ""}
