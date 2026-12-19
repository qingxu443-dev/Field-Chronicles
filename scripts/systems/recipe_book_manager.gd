extends Node
## RecipeBookManager —— v1.51.0 旧书摊「麦穗与墨」
## 卖的是手抄配方书：每本按厨房设施分组，买下就把这一组菜谱全解锁，并把原料与步骤抄进书页；
## 《橡木桶笔记》覆盖全部 6 款酒的整套酿法（不额外解锁，酒本来就都能酿）。
## 价格压得很低（40–55 金），让玩家可以用钱换时间，而不是被种植进度卡死。

signal books_changed

const DATA_PATH := "res://data/recipe_books.json"

var cfg: Dictionary = {}
var owned: Dictionary = {}      # book_id -> true
var _loaded := false


func _ready() -> void:
	ensure_loaded()
	reset_new_game()


func ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	var f := FileAccess.open(DATA_PATH, FileAccess.READ)
	if f == null:
		push_error("[recipe_books] 读不到 %s" % DATA_PATH)
		cfg = {}
	else:
		var parsed: Variant = JSON.parse_string(f.get_as_text())
		f.close()
		cfg = parsed if typeof(parsed) == TYPE_DICTIONARY else {}


func reset_new_game() -> void:
	ensure_loaded()
	owned.clear()
	books_changed.emit()


func vendor_name() -> String:
	return String((cfg.get("vendor", {}) as Dictionary).get("name", "旧书摊"))


func book_ids() -> Array:
	var out: Array = []
	for raw in cfg.get("books", []):
		out.append(String((raw as Dictionary).get("id", "")))
	return out


func book_def(book_id: String) -> Dictionary:
	for raw in cfg.get("books", []):
		var b: Dictionary = raw
		if String(b.get("id", "")) == book_id:
			return b
	return {}


func book_name(book_id: String) -> String:
	return String(book_def(book_id).get("name", book_id))


func book_price(book_id: String) -> int:
	return int(book_def(book_id).get("price", 0))


func is_owned(book_id: String) -> bool:
	return owned.has(book_id)


## 这本书里的菜谱 id（按设施分组实时算，菜谱表加了新菜自动进书）
func recipe_ids(book_id: String) -> Array:
	var out: Array = []
	var def := book_def(book_id)
	if String(def.get("kind", "")) == "brewing":
		return out
	var facs: Array = def.get("facilities", [])
	for raw in KitchenManager.recipes:
		var r: Dictionary = raw
		if facs.has(String(r.get("facility", ""))):
			out.append(String(r.get("id", "")))
	return out


func wine_ids(book_id: String) -> Array:
	var def := book_def(book_id)
	if String(def.get("kind", "")) != "brewing":
		return []
	var out: Array = []
	if WineryManager != null:
		for raw in WineryManager.style_ids():
			out.append(String(raw))
	return out


func item_count(book_id: String) -> int:
	var def := book_def(book_id)
	if String(def.get("kind", "")) == "brewing":
		return wine_ids(book_id).size()
	return recipe_ids(book_id).size()


## 已会做 / 未会做的数量（书页上标状态）
func learn_stats(book_id: String) -> Dictionary:
	var ids := recipe_ids(book_id)
	var known := 0
	for raw in ids:
		if KitchenManager.is_unlocked(String(raw)):
			known += 1
	return {"total": ids.size(), "known": known}


func buy(book_id: String) -> Dictionary:
	ensure_loaded()
	var def := book_def(book_id)
	if def.is_empty():
		return {"ok": false, "message": "没有这本书"}
	if is_owned(book_id):
		return {"ok": false, "message": "这本已经在你书架上了"}
	var price := book_price(book_id)
	if not EconomyManager.can_afford(price):
		return {"ok": false, "message": "%s 要 %d 金，钱不够" % [book_name(book_id), price]}
	# v1.57.0：书是实物，先看背包腾不腾得出一格；腾不出来就不扣钱、不解锁
	if not can_take(book_id):
		return {"ok": false, "code": "BAG_FULL",
			"message": "背包腾不出一格放 %s，先收拾一下再来" % book_name(book_id)}
	EconomyManager.spend(price, "recipe_book:%s" % book_id)
	owned[book_id] = true
	var packed := InventoryManager.add_item(book_id, 1)
	if packed <= 0:
		# 万一真塞不下（并发占格），钱退回去，别让玩家花钱买空气
		EconomyManager.earn(price, "recipe_book_refund:%s" % book_id)
		owned.erase(book_id)
		return {"ok": false, "code": "BAG_FULL", "message": "背包满了，钱没扣，先腾一格再来"}
	var learned := 0
	for raw in recipe_ids(book_id):
		var rid := String(raw)
		if KitchenManager.is_unlocked(rid):
			continue
		var r := KitchenManager.grant_recipe(rid, "旧书摊")
		if bool(r.get("ok", false)) or String(r.get("code", "")) == "ALREADY":
			learned += 1
	books_changed.emit()
	var msg := "买下 %s（已放进背包，随时能翻）" % book_name(book_id)
	if learned > 0:
		msg += "，新学会 %d 道" % learned
	return {"ok": true, "learned": learned, "message": msg}


## ---------------------------------------------------------------- v1.57.0：书是背包里的实物
## 买下之后书会进背包（item_id 就是 book_id），玩家在背包里点它就能翻开看；
## 书不消耗、不卖钱（市场只收 produce/crafted），丢了也能靠 restore_items() 补回来。

func item_id(book_id: String) -> String:
	return book_id


## 背包或仓库里有没有这本书的实体
func has_item(book_id: String) -> bool:
	return InventoryManager.count_in("bag", book_id) + InventoryManager.count_in("warehouse", book_id) > 0


## 背包还塞得下这本书吗（买之前先问，塞不下就不花钱）
func can_take(book_id: String) -> bool:
	return InventoryManager.can_add_to("bag", book_id, 1)


## 读档/重置后把「已买但背包里没有」的书补回背包；返回补了几本
func restore_items() -> int:
	ensure_loaded()
	var added := 0
	for raw in owned.keys():
		var bid := String(raw)
		if bid == "" or has_item(bid):
			continue
		if not InventoryManager.can_add_to("bag", bid, 1):
			continue
		if InventoryManager.add_item(bid, 1) > 0:
			added += 1
	return added


## v1.58.0：书架容器 id（旧木书架买下后 12 格，只收 book）
const SHELF_CONTAINER := "book_shelf"


## 书架有没有造出来（0 格 = 没买）
func shelf_ready() -> bool:
	var c = InventoryManager.get_container(SHELF_CONTAINER)
	return c != null and int(c.slots) > 0


## 把背包里的书全部归架，返回搬了几本
func shelve_all() -> int:
	if not shelf_ready():
		return 0
	var moved := 0
	for bid in book_ids():
		var n := InventoryManager.count_in("bag", String(bid))
		if n <= 0:
			continue
		var got := InventoryManager.transfer("bag", SHELF_CONTAINER, String(bid), n)
		if got > 0:
			moved += got
	return moved


## 翻开一本书：返回这本书所有书页（菜谱页 / 酒谱页），面板与测试共用
func reader_pages(book_id: String) -> Array:
	var out: Array = []
	if not is_owned(book_id):
		return out
	for raw in recipe_ids(book_id):
		out.append(recipe_page(String(raw)))
	for raw in wine_ids(book_id):
		out.append(wine_page(String(raw)))
	return out


func reader_title(book_id: String) -> String:
	return book_name(book_id)


## 菜谱的「原料 + 步骤」文本，面板与测试都用这一份
func recipe_page(recipe_id: String) -> Dictionary:
	var r := KitchenManager.get_recipe(recipe_id)
	if r.is_empty():
		return {}
	var ings: Array = []
	for raw in r.get("inputs", []):
		var i: Dictionary = raw
		ings.append("%s ×%d" % [InventoryManager.item_name(String(i.get("item", ""))), int(i.get("count", 0))])
	var fac := String(r.get("facility", ""))
	var minutes := int(r.get("minutes", 0))
	var steps: Array = []
	steps.append("备料：%s" % "、".join(PackedStringArray(ings)))
	steps.append("下锅：把料放进%s" % _facility_name(fac))
	steps.append("火候：等 %d 分钟，期间别开盖" % minutes)
	steps.append("出锅：装盘，定价 %d 金，%d 小时内卖掉最新鲜" % [
		int(r.get("price", 0)), int(r.get("shelf_hours", 0))])
	return {
		"id": recipe_id, "name": String(r.get("name", recipe_id)),
		"facility": fac, "facility_name": _facility_name(fac),
		"minutes": minutes, "price": int(r.get("price", 0)),
		"ingredients": ings, "steps": steps, "desc": String(r.get("desc", "")),
		"known": KitchenManager.is_unlocked(recipe_id),
	}


func _facility_name(fac: String) -> String:
	match fac:
		"counter": return "料理台"
		"stove": return "灶台"
		"oven": return "烤炉"
		"kettle": return "汤锅"
		"teapot": return "茶壶"
		"juicer": return "榨汁机"
		"herb_drying_rack": return "晾晒架"
	return fac


## 酒的整套酿法（书页用）
func wine_page(style_id: String) -> Dictionary:
	if WineryManager == null:
		return {}
	var st: Dictionary = WineryManager.cfg.get("styles", {}).get(style_id, {})
	if st.is_empty():
		return {}
	var grape := String(st.get("grape", ""))
	var mode := String(st.get("mode", ""))
	var steps: Array = []
	if grape == "honey":
		steps.append("备料：蜂蜜 ×%d，拌成一桶蜜醪" % int((WineryManager.cfg.get("mead", {}) as Dictionary).get("honey", 12)))
	else:
		var gname := InventoryManager.item_name(grape)
		var mode_text := "早收" if mode == "early" else "正常采收"
		steps.append("备料：%s 10 串，%s（成色越好出汁越多）" % [gname, mode_text])
		steps.append("压榨：上压榨机 2 小时，出汁率按成色 70%–92%")
		steps.append("发酵：装罐 %d 天，罐温别超 26℃，低了会停 3 天" % 7)
	steps.append("入桶：%s，桶陈 %d 天%s" % [
		"新桶（一次性 +1 档成色）" if bool(st.get("need_new", false)) else "新桶或旧桶都可以",
		int(st.get("min_days", 28)),
		"，每 7 天尝一口" if true else ""])
	steps.append("装瓶：备 12 个空瓶，一桶装 12 瓶")
	steps.append("瓶陈：%d 天后进入适饮期，窗口 %d–%d 天" % [
		int(st.get("ready", 14)),
		int((st.get("window", [0, 0]) as Array)[0]) if (st.get("window", []) as Array).size() > 0 else 0,
		int((st.get("window", [0, 0]) as Array)[1]) if (st.get("window", []) as Array).size() > 1 else 0])
	return {
		"id": style_id, "name": String(st.get("name", style_id)),
		"grape": grape, "grape_name": InventoryManager.item_name(grape) if grape != "honey" else "蜂蜜",
		"min_days": int(st.get("min_days", 28)), "price": int(st.get("price", 0)),
		"window": st.get("window", []), "steps": steps,
		"need_new": bool(st.get("need_new", false)),
	}


func serialize() -> Dictionary:
	return {"version": 1, "owned": owned.keys()}


func deserialize(data: Variant) -> void:
	ensure_loaded()
	owned.clear()
	if typeof(data) != TYPE_DICTIONARY:
		return
	for raw in (data as Dictionary).get("owned", []):
		var id := String(raw)
		if not book_def(id).is_empty():
			owned[id] = true
	books_changed.emit()