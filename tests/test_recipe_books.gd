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
	EconomyManager.money = 5000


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