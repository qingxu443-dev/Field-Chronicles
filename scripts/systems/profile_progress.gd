extends RefCounted
class_name ProfileProgress
## 统一埋点层（ProfileProgress）。
##
## 业务代码只调这里的一个方法，由它同时完成三件事：
##   1. FarmStatisticsService 记账（这个农场收了多少、卖了多少）
##   2. MilestoneLedger 首次历程（第一次收胡萝卜、第一次剪毛……）
##   3. ReputationManager 发声望经验（账号级，带 event_id 去重）
##
## 为什么集中在一处：规格要求"只在业务事务成功后提交"，散落埋点最容易记重或记漏。
## 这里的每个方法都必须由调用方在事务成功之后调用（物品已进包、钱已到账）。

const XP_FIRST_CROP := "first_crop"
const XP_FIRST_ANIMAL := "first_animal_product"
const XP_FIRST_RECIPE := "first_recipe"
const XP_FIRST_FISH := "first_fish"
const XP_FIRST_BUILD := "first_facility_type"
const XP_ORDER_NORMAL := "order_normal"
const XP_ORDER_BULK := "order_bulk"
const XP_ORDER_SPECIAL := "order_special"

# ---------------------------------------------------------------- 农业

static func crop_planted(crop_id: String) -> void:
	if crop_id == "":
		return
	FarmStatisticsService.record("crop_planted", 1, "")
	_first_season("crop_plant", crop_id, "第一次下种", "种下了第一批 %s" % crop_id)

static func crop_harvested(crop_id: String, count: int = 1) -> void:
	if crop_id == "" or count <= 0:
		return
	FarmStatisticsService.record("crop_harvest", count, "")
	ReputationManager.award_daily("crop_harvest", count)
	var cname := _item_name(crop_id)
	var first := MilestoneLedger.unlock(
		"first_crop:%s" % crop_id,
		"第一次收获 %s" % cname,
		"收获了第一批自己种的 %s" % cname,
		"farm")
	if first:
		ReputationManager.award_rule("first_crop:%s" % crop_id, XP_FIRST_CROP, "首次收获 %s" % cname)

# ---------------------------------------------------------------- 畜牧

static func animal_product(species: String, item_id: String, count: int = 1) -> void:
	if species == "" or count <= 0:
		return
	FarmStatisticsService.record("animal_product", count, "")
	ReputationManager.award_daily("animal_product", count)
	var sname := _species_name(species)
	var first := MilestoneLedger.unlock(
		"first_product:%s" % species,
		"第一次收获 %s 的产物" % sname,
		"从 %s 身上第一次收到 %s" % [sname, _item_name(item_id)],
		"farm")
	if first:
		ReputationManager.award_rule("first_product:%s" % species, XP_FIRST_ANIMAL, "首次畜产品 %s" % sname)

static func animal_born(species: String, count: int = 1) -> void:
	if species == "" or count <= 0:
		return
	FarmStatisticsService.record("animal_born", count, "")
	MilestoneLedger.unlock("first_birth:%s" % species, "第一次迎来新生命",
		"农场里第一次有小%s出生" % _species_name(species), "farm")

static func animal_slaughtered(species: String, count: int = 1) -> void:
	if species == "" or count <= 0:
		return
	FarmStatisticsService.record("animal_slaughter", count, "")
	MilestoneLedger.unlock("first_slaughter", "第一次屠宰处理",
		"开始自己处理肉与副产物", "farm")

# ---------------------------------------------------------------- 水产

static func fish_caught(species: String, count: int = 1) -> void:
	if species == "" or count <= 0:
		return
	FarmStatisticsService.record("fish_catch", count, "")
	ReputationManager.award_daily("fish_catch", count)
	var fname := String(species)
	var first := MilestoneLedger.unlock(
		"first_fish:%s" % species,
		"第一次起鱼：%s" % fname,
		"鱼塘第一次出成鱼", "farm")
	if first:
		ReputationManager.award_rule("first_fish:%s" % species, XP_FIRST_FISH, "首次捕捞 %s" % fname)

# ---------------------------------------------------------------- 加工与料理

static func production_done(recipe_id: String, count: int = 1) -> void:
	FarmStatisticsService.record("production_batch", maxi(1, count), "")
	ReputationManager.award_daily("production_batch", maxi(1, count))
	var first := MilestoneLedger.unlock(
		"first_recipe:%s" % recipe_id,
		"第一次加工：%s" % recipe_id,
		"加工设施出了第一批成品", "craft")
	if first:
		ReputationManager.award_rule("first_recipe:%s" % recipe_id, XP_FIRST_RECIPE, "首次加工 %s" % recipe_id)

static func cook_done(recipe_id: String, count: int = 1) -> void:
	FarmStatisticsService.record("cook_batch", maxi(1, count), "")
	ReputationManager.award_daily("cook_batch", maxi(1, count))
	var first := MilestoneLedger.unlock(
		"first_cook:%s" % recipe_id,
		"第一次下厨：%s" % recipe_id,
		"厨房第一次做出这道菜", "craft")
	if first:
		ReputationManager.award_rule("first_cook:%s" % recipe_id, XP_FIRST_RECIPE, "首次料理 %s" % recipe_id)

# ---------------------------------------------------------------- 市场与订单

static func trade_done(money_delta: int, side: String = "sell") -> void:
	if money_delta == 0:
		return
	FarmStatisticsService.record("trade_count", 1, "")
	ReputationManager.award_daily("trade", 1)
	if money_delta > 0:
		FarmStatisticsService.record("sale_amount", money_delta, "")
		MilestoneLedger.unlock("first_sale", "第一笔卖出", "把农产品换成了第一笔榆叶", "market")
	else:
		FarmStatisticsService.record("purchase_amount", -money_delta, "")
		MilestoneLedger.unlock("first_purchase", "第一笔采购", "第一次花钱买生产物资", "market")
	var _unused := side

static func purchase_done(money_delta: int) -> void:
	if money_delta <= 0:
		return
	FarmStatisticsService.record("purchase_amount", money_delta, "")
	MilestoneLedger.unlock("first_purchase", "第一笔采购", "第一次花钱买生产物资", "market")

static func order_done(order_id: String, tier: String = "normal") -> void:
	FarmStatisticsService.record("order_done", 1, "")
	MilestoneLedger.unlock("first_order", "第一份订单交付", "按时把货交给了收货人", "market")
	if order_id == "":
		return
	var rule := XP_ORDER_NORMAL
	match tier:
		"bulk":
			rule = XP_ORDER_BULK
		"special":
			rule = XP_ORDER_SPECIAL
	ReputationManager.award("order:%s" % order_id, rule, ReputationManager.xp_rule(rule), "完成订单")

# ---------------------------------------------------------------- 建设

static func build_done(def_id: String) -> void:
	if def_id == "":
		return
	FarmStatisticsService.record("build_done", 1, "")
	var dname := def_id
	if FacilityRegistry.has(def_id):
		dname = String(FacilityRegistry.definition(def_id).get("name", def_id))
	var first := MilestoneLedger.unlock(
		"first_build:%s" % def_id,
		"第一次建成 %s" % dname,
		"农场里多了第一座 %s" % dname, "build")
	if first:
		ReputationManager.award_rule("first_build:%s" % def_id, XP_FIRST_BUILD, "首次建成 %s" % dname)

# ---------------------------------------------------------------- 探索

static func region_unlocked(region_id: String) -> void:
	if region_id == "":
		return
	var first := MilestoneLedger.unlock(
		"first_region:%s" % region_id,
		"解锁新区域：%s" % region_id,
		"第一次踏进这片地方", "explore")
	if first:
		ReputationManager.award_rule("first_region:%s" % region_id, "first_region", "解锁区域")

# ---------------------------------------------------------------- 工具

static func _first_season(prefix: String, key: String, title: String, detail: String) -> void:
	MilestoneLedger.unlock("%s:%s" % [prefix, key], title, detail, "farm")

static func _item_name(id: String) -> String:
	if InventoryManager != null and InventoryManager.get_def(id) != null and not InventoryManager.get_def(id).is_empty():
		return InventoryManager.item_name(id)
	return id

static func _species_name(id: String) -> String:
	if AnimalManager != null:
		var d := AnimalManager.get_def(id)
		if not d.is_empty():
			return String(d.get("name", id))
	return id