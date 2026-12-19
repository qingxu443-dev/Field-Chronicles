extends Node
## 旧书摊配方书（v1.51.0）：五本书的覆盖范围、买书解锁、书页内容（原料 / 步骤 / 酒谱）
## 运行：godot --headless --path <project> res://tests/test_recipe_books.tscn

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 配方书测试 ========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	SaveManager.suppress_auto_save = true
	_test_defs()
	_test_coverage()
	_test_buy()
	_test_pages()
	_test_brewing()
	_test_save()
	_test_bag_item()
	_test_shelf()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 配方书通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _fresh() -> void:
	RecipeBookManager.reset_new_game()
	_clear_bag()
	EconomyManager.money = 5000


## 每段测试前把背包清空：书是实物，不清理会互相串味（上一段买的书还在包里）
func _clear_bag() -> void:
	for cid in ["bag", "warehouse"]:
		var entries: Array = InventoryManager.list_container(cid)
		for raw in entries:
			var e: Dictionary = raw
			InventoryManager.remove_from(cid, String(e.get("id", "")), int(e.get("count", 0)))


func _all_owned() -> void:
	for bid in RecipeBookManager.book_ids():
		RecipeBookManager.owned[String(bid)] = true


func _test_defs() -> void:
	_fresh()
	_check("五本书", RecipeBookManager.book_ids().size() == 5, str(RecipeBookManager.book_ids()))
	var low_ok := true
	for bid in RecipeBookManager.book_ids():
		var p := RecipeBookManager.book_price(String(bid))
		if p <= 0 or p > 60:
			low_ok = false
	_check("定价都很低（≤60 金）", low_ok)
	_check("摊主名字存在", RecipeBookManager.vendor_name() != "")
	_check("初始一本没买", not RecipeBookManager.is_owned("book_counter_stove"))


func _test_coverage() -> void:
	_fresh()
	# 所有做菜菜的菜谱都必须至少属于一本书
	var covered: Dictionary = {}
	for bid in RecipeBookManager.book_ids():
		for rid in RecipeBookManager.recipe_ids(String(bid)):
			covered[String(rid)] = true
	var missing: Array = []
	for raw in KitchenManager.recipes:
		var r: Dictionary = raw
		if not covered.has(String(r.get("id", ""))):
			missing.append(String(r.get("id", "")))
	_check("全部菜谱都被书覆盖", missing.is_empty(), str(missing))
	_check("覆盖数量等于菜谱总数", covered.size() == KitchenManager.recipes.size(),
		"%d/%d" % [covered.size(), KitchenManager.recipes.size()])
	_check("书摊有 5 本（4 菜 1 酒）", RecipeBookManager.item_count("book_cask_notes") == 6,
		str(RecipeBookManager.item_count("book_cask_notes")))


func _test_buy() -> void:
	_fresh()
	EconomyManager.money = 10
	var r := RecipeBookManager.buy("book_counter_stove")
	_check("钱不够买不了", not bool(r.get("ok", true)))
	_check("钱没扣", EconomyManager.money == 10)
	EconomyManager.money = 500
	var r2 := RecipeBookManager.buy("book_counter_stove")
	_check("买书成功", bool(r2.get("ok", false)), String(r2.get("message", "")))
	_check("扣了 45 金", EconomyManager.money == 455, str(EconomyManager.money))
	_check("标记已拥有", RecipeBookManager.is_owned("book_counter_stove"))
	var again := RecipeBookManager.buy("book_counter_stove")
	_check("重复买拒绝", not bool(again.get("ok", true)))
	var st := RecipeBookManager.learn_stats("book_counter_stove")
	_check("这本书菜谱全解锁", int(st.get("known", 0)) == int(st.get("total", -1)),
		"%d/%d" % [int(st.get("known", 0)), int(st.get("total", 0))])
	_check("解锁数量大于 0", int(st.get("total", 0)) > 0)


func _test_pages() -> void:
	_fresh()
	_all_owned()
	var ids := RecipeBookManager.recipe_ids("book_oven")
	_check("烤箱书有菜", ids.size() > 0)
	var pg := RecipeBookManager.recipe_page(String(ids[0]))
	_check("书页有菜名", String(pg.get("name", "")) != "")
	_check("书页列了原料", (pg.get("ingredients", []) as Array).size() > 0)
	_check("书页有四个步骤", (pg.get("steps", []) as Array).size() == 4, str((pg.get("steps", []) as Array).size()))
	var steps_text := ""
	for s in pg.get("steps", []):
		steps_text += String(s)
	_check("步骤里写了设备", steps_text.find("烤炉") >= 0, steps_text)
	_check("步骤里写了分钟", steps_text.find("分钟") >= 0)
	_check("设备中文名映射", RecipeBookManager._facility_name("stove") == "灶台")


func _test_brewing() -> void:
	_fresh()
	var wines := RecipeBookManager.wine_ids("book_cask_notes")
	_check("酒谱覆盖 6 款", wines.size() == 6, str(wines))
	var pg := RecipeBookManager.wine_page("wine_red_reserve")
	_check("酒谱有名字", String(pg.get("name", "")) == "赤岩珍藏", String(pg.get("name", "")))
	_check("酒谱有工序", (pg.get("steps", []) as Array).size() >= 5, str((pg.get("steps", []) as Array).size()))
	var text := ""
	for s in pg.get("steps", []):
		text += String(s)
	_check("写了入桶天数", text.find("42") >= 0, text)
	_check("写了装瓶 12 瓶", text.find("12") >= 0, text)
	_check("珍藏要求新桶", bool(pg.get("need_new", false)))
	var mead := RecipeBookManager.wine_page("mead_honey")
	var mtext := ""
	for s in mead.get("steps", []):
		mtext += String(s)
	_check("蜂蜜酒写蜂蜜", mtext.find("蜂蜜") >= 0, mtext)


func _test_save() -> void:
	_fresh()
	EconomyManager.money = 500
	RecipeBookManager.buy("book_fruit_herb")
	var data := RecipeBookManager.serialize()
	_check("存档记录已买", (data.get("owned", []) as Array).size() == 1)
	RecipeBookManager.reset_new_game()
	_check("重置清空", not RecipeBookManager.is_owned("book_fruit_herb"))
	RecipeBookManager.deserialize(data)
	_check("读档恢复", RecipeBookManager.is_owned("book_fruit_herb"))
	RecipeBookManager.deserialize({"owned": ["book_nope", "book_oven"]})
	_check("脏数据被清洗", not RecipeBookManager.is_owned("book_nope")
		and RecipeBookManager.is_owned("book_oven"))


## v1.57.0：书是背包里的实物——买下进包、背包满了不扣钱、丢档能补、翻开有页
func _test_bag_item() -> void:
	_fresh()
	# 1) 物品表里真有这本书，类型是 book（市场只收 produce/crafted，卖不掉）
	var def := InventoryManager.get_def("book_oven")
	_check("书登记为物品", String(def.get("type", "")) == "book", String(def.get("type", "")))
	_check("书名与书摊一致", String(def.get("name", "")) == RecipeBookManager.book_name("book_oven"),
		String(def.get("name", "")))
	# 2) 买下 = 花一次钱、包里多一本、解锁照旧
	EconomyManager.money = 500
	var r := RecipeBookManager.buy("book_oven")
	_check("买书成功", bool(r.get("ok", false)), String(r.get("message", "")))
	_check("书进了背包", InventoryManager.count_in("bag", "book_oven") == 1,
		str(InventoryManager.count_in("bag", "book_oven")))
	var again := RecipeBookManager.buy("book_oven")
	_check("重复买不再加书", InventoryManager.count_in("bag", "book_oven") == 1)
	_check("重复买被拒", not bool(again.get("ok", true)))
	# 3) 背包腾不出格子：不扣钱、不解锁、不给书
	_fresh()
	EconomyManager.money = 500
	var slots := InventoryManager.bag_slots()
	var filled := 0
	for crop_id in CropManager.order:
		if filled >= slots:
			break
		var sid := CropManager.get_seed_item(String(crop_id))
		if InventoryManager.can_add_to("bag", sid, 1):
			InventoryManager.add_item(sid, 1)
			filled += 1
	_check("背包被塞满（%d 格）" % slots, filled == slots, "%d/%d" % [filled, slots])
	var full := RecipeBookManager.buy("book_counter_stove")
	_check("塞满时买不了", not bool(full.get("ok", true)), String(full.get("message", "")))
	_check("塞满时不扣钱", EconomyManager.money == 500, str(EconomyManager.money))
	_check("塞满时不解锁", not RecipeBookManager.is_owned("book_counter_stove"))
	_check("塞满时包里没有书", InventoryManager.count_in("bag", "book_counter_stove") == 0)
	# 4) 老档/丢档补书：只记了 owned、包里没书 → 补一本，且补一次就够
	_fresh()
	RecipeBookManager.owned["book_fruit_herb"] = true
	var added := RecipeBookManager.restore_items()
	_check("丢档能补回书", added == 1, str(added))
	_check("补进背包是一本", InventoryManager.count_in("bag", "book_fruit_herb") == 1)
	_check("再补不会多给", RecipeBookManager.restore_items() == 0)
	# 5) 翻开：只翻自己买过的书，页数与收录一致
	_fresh()
	_check("没买就翻不出页", RecipeBookManager.reader_pages("book_cask_notes").is_empty())
	_all_owned()
	var baking := RecipeBookManager.reader_pages("book_oven")
	_check("烤箱书页数 = 收录菜数", baking.size() == RecipeBookManager.item_count("book_oven"),
		"%d/%d" % [baking.size(), RecipeBookManager.item_count("book_oven")])
	var wines := RecipeBookManager.reader_pages("book_cask_notes")
	_check("酒书页数 = 6 款", wines.size() == 6, str(wines.size()))
	var first: Dictionary = wines[0]
	_check("酒页带工序", (first.get("steps", []) as Array).size() >= 5)
	_check("书页标题用书名", RecipeBookManager.reader_title("book_cask_notes") == "《橡木桶笔记》",
		RecipeBookManager.reader_title("book_cask_notes"))
	# 6) 存档口径：书本身落在 inventory（bag 字典）里，owned 落在 recipe_books 块里
	_fresh()
	EconomyManager.money = 500
	RecipeBookManager.buy("book_kettle_teapot")
	_check("数量写进背包字典（存档来源）", InventoryManager.bag.has("book_kettle_teapot"),
		str(InventoryManager.bag.keys()))
	_check("owned 写进配方书块", RecipeBookManager.serialize().get("owned", []).has("book_kettle_teapot"))
	_clear_bag()


## v1.58.0：旧木书架——买下才 12 格、只收书、能一键归架、归架后还能读
func _test_shelf() -> void:
	_fresh()
	var shelf = InventoryManager.get_container(RecipeBookManager.SHELF_CONTAINER)
	_check("书架容器在册", shelf != null)
	_check("没买陈设时 0 格", int(shelf.slots) == 0, str(shelf.slots))
	_check("shelf_ready 为假", not RecipeBookManager.shelf_ready())
	_all_owned()
	RecipeBookManager.restore_items()  # 解锁了但没实物：补进背包
	var n := RecipeBookManager.shelve_all()
	_check("没地方放书时不硬塞", n == 0, str(n))
	# 买陈设 → 12 格
	EconomyManager.money = 20000
	var bought := FurnitureManager.buy("house_book_shelf")
	_check("买下旧木书架", bool(bought.get("ok", false)), String(bought.get("message", "")))
	_check("书架 12 格", int(shelf.slots) == 12, str(shelf.slots))
	_check("shelf_ready 为真", RecipeBookManager.shelf_ready())
	_check("只收书", shelf.allows("book") and not shelf.allows("food") and not shelf.allows("produce"))
	var in_bag := InventoryManager.count_in("bag", "book_oven")
	var moved := RecipeBookManager.shelve_all()
	_check("五本全归架", moved == 5, str(moved))
	_check("包里不剩书", InventoryManager.count_in("bag", "book_oven") == 0 and in_bag == 1, str(in_bag))
	_check("架上有五本", InventoryManager.count_in(RecipeBookManager.SHELF_CONTAINER, "book_oven") == 1)
	RecipeBookManager.restore_items()
	_check("补齐后再归架能搬（书回包）", RecipeBookManager.shelve_all() == 5, "补书后应可再搬")
	_check("再归架没有可搬的", RecipeBookManager.shelve_all() == 0)
	_check("归架不影响解锁与翻页", RecipeBookManager.is_owned("book_cask_notes")
		and RecipeBookManager.reader_pages("book_cask_notes").size() == 6)
	_clear_bag()
