extends RefCounted
class_name DataSchema
## 数据契约校验器（v28 起）
##
## 目的：厨房大型扩展会把配方从 14 条推到 58 条、作物从 12 推到 29 种，
## 靠人眼核对「配方引用的 item 到底注册了没有」必然出错。
## 这里把契约写成可执行断言，任何一条不满足就返回错误，由调用方决定是
## 打日志还是让测试失败——校验器本身不打印、不改数据、不抛异常。
##
## 约定（与当前仓库真实情况一致，不假设文档里的未来结构）：
## - 普通物品注册在 data/items.json 的 tools / special / furniture 三组里
## - 作物产物是 crop_<crop_id>，由 CropManager 按 crops.json 动态注册
## - 料理成品是 food_<recipe_id 去掉 recipe_ 前缀>，由 KitchenManager 按 recipes.json 动态注册
## 因此「引用存在」允许三种来源：items.json、crops.json、recipes.json 自身。

const ITEMS_PATH := "res://data/items.json"
const RECIPES_PATH := "res://data/recipes.json"
const CROPS_PATH := "res://data/crops.json"
const CONTAINERS_PATH := "res://data/containers.json"


## 返回错误列表；空数组表示全部通过
static func validate() -> Array:
	var errors: Array = []
	var items := _load_json(ITEMS_PATH, errors, "items")
	var recipes := _load_json(RECIPES_PATH, errors, "recipes")
	var crops_raw = _load_any(CROPS_PATH, errors, "crops")
	var containers := _load_json(CONTAINERS_PATH, errors, "containers")
	if not errors.is_empty():
		return errors

	var item_ids := _item_ids(items, errors)
	var crop_ids := _crop_ids(_as_list_any(crops_raw, "crops"), errors)
	var recipe_list := _as_list(recipes, "recipes")
	var recipe_out_ids := {}
	for r in recipe_list:
		var rid := String(r.get("id", ""))
		if rid == "":
			errors.append("recipes: 有配方缺少 id")
			continue
		if recipe_out_ids.has(rid):
			errors.append("recipes: 配方 id 重复 %s" % rid)
		recipe_out_ids[rid] = true

	_check_recipes(recipe_list, item_ids, crop_ids, errors)
	_check_crops(crop_ids, item_ids, errors)
	_check_containers(containers, errors)
	return errors


# ---------------------------------------------------------------- 配方

static func _check_recipes(recipe_list: Array, item_ids: Dictionary, crop_ids: Dictionary, errors: Array) -> void:
	for r in recipe_list:
		var rid := String(r.get("id", "?"))
		var out_id := String(r.get("item", ""))
		if out_id == "":
			errors.append("recipes[%s]: 缺少产出 item 字段" % rid)
		elif not _is_food_id(out_id):
			errors.append("recipes[%s]: 产出 %s 不是 food_* 形式，厨房无法动态注册" % [rid, out_id])

		var inputs: Array = r.get("inputs", []) if r.get("inputs", null) != null else []
		if inputs.is_empty():
			errors.append("recipes[%s]: 没有任何输入原料" % rid)

		var facility := String(r.get("facility", ""))
		if not _is_known_facility(facility):
			errors.append("recipes[%s]: facility=%s 不在 kitchen_facilities.json 里" % [rid, facility])

		if int(r.get("minutes", 0)) <= 0:
			errors.append("recipes[%s]: minutes 必须为正整数" % rid)

		for raw in inputs:
			var i: Dictionary = raw
			var iid := String(i.get("item", ""))
			# 现有配方用 count；预留 n 作为别名，避免以后手写数据换名就静默失效
			var n := int(i.get("count", i.get("n", 0)))
			if n <= 0:
				errors.append("recipes[%s]: 原料 %s 数量必须为正" % [rid, iid])
			if iid == "":
				errors.append("recipes[%s]: 有空原料条目" % rid)
				continue
			if not _is_known_item(iid, item_ids, crop_ids):
				errors.append("recipes[%s]: 原料 %s 既不在 items.json 也不是合法 crop_*" % [rid, iid])


static func _is_food_id(id: String) -> bool:
	return id.begins_with("food_") and id.length() > 5


## 设施以 data/kitchen_facilities.json 为唯一来源：加设备只改数据，不用再来这里补一行，
## 否则迟早出现"数据里有、校验器不认"或反过来的静默失效。
static func _is_known_facility(f: String) -> bool:
	if f == "":
		return false
	var path := "res://data/kitchen_facilities.json"
	if not FileAccess.file_exists(path):
		return f == "counter" or f == "stove"
	var txt := FileAccess.get_file_as_string(path)
	var data: Variant = JSON.parse_string(txt)
	if typeof(data) != TYPE_DICTIONARY:
		return f == "counter" or f == "stove"
	for raw in data.get("facilities", []):
		if String((raw as Dictionary).get("id", "")) == f:
			return true
	return false


static func _is_known_item(id: String, item_ids: Dictionary, crop_ids: Dictionary) -> bool:
	if item_ids.has(id):
		return true
	if id.begins_with("crop_"):
		return crop_ids.has(id.substr(5))
	return false


# ---------------------------------------------------------------- 作物

static func _check_crops(crop_ids: Dictionary, item_ids: Dictionary, errors: Array) -> void:
	for cid in crop_ids.keys():
		var produce := "crop_%s" % cid
		# 产物由 CropManager 动态注册，这里只检查命名不会与静态物品撞车
		if item_ids.has(produce):
			errors.append("crops[%s]: 产物 %s 与 items.json 里的静态物品重名" % [cid, produce])


# ---------------------------------------------------------------- 容器

static func _check_containers(containers: Dictionary, errors: Array) -> void:
	var list := _as_list(containers, "containers")
	if list.is_empty():
		errors.append("containers: 没有任何容器定义")
		return
	for c in list:
		var cid := String(c.get("id", ""))
		if cid == "":
			errors.append("containers: 有容器缺少 id")
			continue
		# 靠陈设长格的容器（旧木书架）允许基础 0 格，必须显式标 grows_with_furniture
		if int(c.get("slots", 0)) <= 0 and not bool(c.get("grows_with_furniture", false)):
			errors.append("containers[%s]: slots 必须为正（零基础格需标 grows_with_furniture）" % cid)
		var ff := float(c.get("fresh_factor", 1.0))
		if ff <= 0.0 or ff > 1.0:
			errors.append("containers[%s]: fresh_factor 必须在 (0,1]" % cid)


# ---------------------------------------------------------------- 读取工具

static func _load_json(path: String, errors: Array, tag: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		errors.append("%s: 文件不存在 %s" % [tag, path])
		return {}
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		errors.append("%s: 打不开 %s" % [tag, path])
		return {}
	var txt := f.get_as_text()
	f.close()
	var parsed = JSON.parse_string(txt)
	if typeof(parsed) != TYPE_DICTIONARY:
		errors.append("%s: JSON 顶层不是对象" % tag)
		return {}
	return parsed


static func _as_list(d: Dictionary, key: String) -> Array:
	if d.has(key) and typeof(d[key]) == TYPE_ARRAY:
		return d[key]
	return []


## 有的数据文件顶层直接是数组（crops.json），有的包一层对象，这里统一拆平
static func _as_list_any(raw, key: String) -> Array:
	if typeof(raw) == TYPE_ARRAY:
		return raw
	if typeof(raw) == TYPE_DICTIONARY:
		return _as_list(raw, key)
	return []


static func _load_any(path: String, errors: Array, tag: String):
	if not FileAccess.file_exists(path):
		errors.append("%s: 文件不存在 %s" % [tag, path])
		return null
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		errors.append("%s: 打不开 %s" % [tag, path])
		return null
	var txt := f.get_as_text()
	f.close()
	var parsed = JSON.parse_string(txt)
	if typeof(parsed) != TYPE_DICTIONARY and typeof(parsed) != TYPE_ARRAY:
		errors.append("%s: JSON 顶层既不是对象也不是数组" % tag)
		return null
	return parsed


static func _item_ids(items: Dictionary, errors: Array) -> Dictionary:
	var ids := {}
	for g in ["tools", "special", "furniture"]:
		var arr := _as_list(items, g)
		for raw in arr:
			var it: Dictionary = raw
			var id := String(it.get("id", ""))
			if id == "":
				errors.append("items[%s]: 有物品缺少 id" % g)
				continue
			if ids.has(id):
				errors.append("items: 物品 id 重复 %s" % id)
			ids[id] = true
			if it.has("price") and int(it.get("price", 0)) < 0:
				errors.append("items[%s]: 价格不能为负" % id)
			if it.has("shelf_hours") and float(it.get("shelf_hours", 0)) < 0.0:
				errors.append("items[%s]: shelf_hours 不能为负" % id)
	return ids


static func _crop_ids(arr: Array, errors: Array) -> Dictionary:
	var ids := {}
	for raw in arr:
		var c: Dictionary = raw
		var id := String(c.get("id", ""))
		if id == "":
			errors.append("crops: 有作物缺少 id")
			continue
		if ids.has(id):
			errors.append("crops: 作物 id 重复 %s" % id)
		ids[id] = true
		if int(c.get("grow_days", 0)) <= 0:
			errors.append("crops[%s]: grow_days 必须为正" % id)
	return ids