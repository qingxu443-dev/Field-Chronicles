extends Node
## P1 数据契约守卫测试：ID 空间 / 引用完整性 / 设施端口 / 统一时间入口 / 存档块
## 运行：godot --headless --path <project> res://tests/test_datacontract.tscn
##
## 目的不是"验证某个功能能不能用"，而是把 data/*.json 与代码之间已经形成的
## 隐式约定固化成可执行的断言：以后谁改了 ID、删了物品、动了存档块，
## 这里会先红，而不是等到某个系统在真机上静默坏掉。

var passed := 0
var failed := 0
var lines: Array = []

const ITEM_FILES := [
	"res://data/items.json",
	"res://data/crops.json",
	"res://data/tools.json",
	"res://data/buildings.json",
	"res://data/containers.json",
	"res://data/recipes.json",
	"res://data/crafting_recipes.json",
	"res://data/construction_projects.json",
	"res://data/market.json",
	"res://data/processing_recipes.json",
	"res://data/industry.json",
]
## 建筑/设施上所有已实现的交互动作，新增动作必须同步登记
const KNOWN_INTERACTIONS := [
	"enter", "open_seed_drill", "open_tank", "operate_pump", "rotate_sprinkler", "toggle_valve", "open_mill", "open_processor", "open_animals", "open_slaughter", "open_pond",
	"open_orchard", "open_industry", "open_land", "open_beehive", "open_winery",
]


func _ready() -> void:
	print("======== 沃野纪事 数据契约测试（P1）========")
	_test_files_parse()
	_test_crop_contract()
	_test_item_contract()
	_test_building_contract()
	_test_container_contract()
	_test_recipe_contract()
	_test_processing_contract()
	_test_project_contract()
	_test_market_contract()
	_test_time_entry_point()
	_test_save_blocks()
	print("======== 数据契约通过 %d / 失败 %d ========" % [passed, failed])
	if failed > 0:
		get_tree().quit(1)
	else:
		get_tree().quit(0)


func _check(title: String, ok: bool, detail: String = "") -> void:
	if ok:
		passed += 1
		print("  [PASS] %s" % title)
	else:
		failed += 1
		print("  [FAIL] %s%s" % [title, ("：" + detail) if detail != "" else ""])


func _load(path: String) -> Variant:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return null
	return JSON.parse_string(f.get_as_text())


# ---------------------------------------------------------------- 文件层
func _test_files_parse() -> void:
	var bad: Array = []
	for p in ITEM_FILES:
		if _load(p) == null:
			bad.append(p)
	_check("10 份数据 JSON 全部可解析", bad.is_empty(), str(bad))


# ---------------------------------------------------------------- 作物
func _test_crop_contract() -> void:
	var crops: Array = _load("res://data/crops.json")
	var ids: Array = []
	var problems: Array = []
	for c in crops:
		var cid := String(c.get("id", ""))
		ids.append(cid)
		if cid == "":
			problems.append("空 id")
		for key in ["name", "season", "grow_days", "sell_price", "seed_price", "stages"]:
			if not c.has(key):
				problems.append("%s 缺 %s" % [cid, key])
		if (c.get("stages", []) as Array).size() < 3:
			problems.append("%s 生长阶段不足 3 段" % cid)
	_check("作物 id 无重复", ids.size() == _unique(ids).size(), str(ids))
	_check("29 种作物字段齐备", crops.size() == 29 and problems.is_empty(), str(problems))

	# 运行时物品 ID 派生规则：seed_<crop_id> / crop_<crop_id>，必须能被库存系统解析
	var unresolved: Array = []
	for cid in ids:
		var seed_item := "seed_" + String(cid)
		var prod_item := "crop_" + String(cid)
		if InventoryManager.get_def(seed_item).is_empty():
			unresolved.append(seed_item)
		if InventoryManager.get_def(prod_item).is_empty():
			unresolved.append(prod_item)
	_check("每种作物的种子/产物都能解析", unresolved.is_empty(), str(unresolved))


# ---------------------------------------------------------------- 物品/工具
func _test_item_contract() -> void:
	var data: Dictionary = _load("res://data/items.json")
	var all_ids: Array = []
	for section in ["tools", "special", "furniture"]:
		for it in data.get(section, []):
			all_ids.append(String(it.get("id", "")))
	var dup: Array = []
	var seen := {}
	for i in all_ids:
		if seen.has(i):
			dup.append(i)
		seen[i] = true
	_check("items.json 三组 id 全局唯一", dup.is_empty(), str(dup))
	_check("items.json 无空 id", not seen.has(""), str(all_ids))

	var tools: Dictionary = _load("res://data/tools.json")
	var tool_ids: Array = []
	var bad_tool: Array = []
	for t in tools.get("tools", []):
		tool_ids.append(String(t.get("tool_id", "")))
		if String(t.get("action_id", "")) == "":
			bad_tool.append(String(t.get("tool_id", "")))
		# 4 把工具的运行时 id 必须与 items.json 里的工具 id 对齐（tool_ 前缀 + 裸 id）
		if InventoryManager.get_def(String(t.get("tool_id", "")).trim_prefix("tool_")).is_empty():
			bad_tool.append("%s 未登记到物品表" % String(t.get("tool_id", "")))
	_check("工具 id 无重复", tool_ids.size() == _unique(tool_ids).size(), str(tool_ids))
	_check("%d 把工具都带 action_id 且登记进物品表" % tool_ids.size(),
		tool_ids.size() >= 4 and bad_tool.is_empty(), str(bad_tool))


# ---------------------------------------------------------------- 建筑/设施
func _test_building_contract() -> void:
	var buildings: Array = _load("res://data/buildings.json")
	var ids: Array = []
	var problems: Array = []
	var ports_needed: Array = []
	for b in buildings:
		var bid := String(b.get("id", ""))
		ids.append(bid)
		if (b.get("size", []) as Array).size() != 2:
			problems.append("%s size 不是 [w,h]" % bid)
		var inter := String(b.get("interact", ""))
		if inter != "" and not KNOWN_INTERACTIONS.has(inter):
			problems.append("%s 交互 %s 未登记" % [bid, inter])
		for p in b.get("ports", []):
			if String(p.get("port_id", "")) == "":
				problems.append("%s 端口空 id" % bid)
			if not ["input", "output", "bidirectional"].has(String(p.get("direction", ""))):
				problems.append("%s 端口方向非法" % bid)
			ports_needed.append(bid)
	_check("建筑/设施 id 无重复", ids.size() == _unique(ids).size(), str(ids))
	# 数量只锁下限：新增建筑不该让契约测试红，删掉才该红
	_check("%d 个建筑尺寸合法、交互动作全部已登记" % ids.size(), problems.is_empty() and ids.size() >= 27,
		"%d 个 · %s" % [ids.size(), str(problems)])
	_check("%d 个带端口的设施端口定义完整" % _unique(ports_needed).size(), _unique(ports_needed).size() >= 8,
		str(_unique(ports_needed)))


# ---------------------------------------------------------------- 容器
func _test_container_contract() -> void:
	var data: Dictionary = _load("res://data/containers.json")
	var ids: Array = []
	var problems: Array = []
	for c in data.get("containers", []):
		var cid := String(c.get("id", ""))
		ids.append(cid)
		# 旧木书架这类"全靠陈设加格"的容器允许基础 0 格，但要显式标注
		if int(c.get("slots", 0)) <= 0 and not bool(c.get("grows_with_furniture", false)):
			problems.append("%s slots 非法" % cid)
		if not data.has("_note"):
			pass
	_check("容器 id 无重复", ids.size() == _unique(ids).size(), str(ids))
	_check("20 个容器 slots 合法（含 v1.58 旧木书架）", ids.size() == 20 and problems.is_empty(), str(problems))
	# 存档里出现的容器 id 必须是已定义容器
	var undeclared: Array = []
	for cid in InventoryManager.container_ids():
		if not InventoryManager.container_def(cid).is_empty():
			continue
		undeclared.append(cid)
	_check("运行时容器都有定义", undeclared.is_empty(), str(undeclared))


# ---------------------------------------------------------------- 配方
func _test_recipe_contract() -> void:
	var k: Dictionary = _load("res://data/recipes.json")
	var ids: Array = []
	var problems: Array = []
	for r in k.get("recipes", []):
		var rid := String(r.get("id", ""))
		ids.append(rid)
		var out_item := String(r.get("item", ""))
		if InventoryManager.get_def(out_item).is_empty():
			problems.append("%s 产物 %s 未登记" % [rid, out_item])
		for inp in r.get("inputs", []):
			if InventoryManager.get_def(String(inp.get("item", ""))).is_empty():
				problems.append("%s 输入 %s 未登记" % [rid, String(inp.get("item", ""))])
		if int(r.get("minutes", 0)) <= 0:
			problems.append("%s 制作时长非法" % rid)
	_check("厨房配方 id 无重复", ids.size() == _unique(ids).size(), str(ids))
	_check("%d 道厨房配方输入/产物/时长合法" % ids.size(), ids.size() >= 12 and problems.is_empty(), str(problems))

	var c: Dictionary = _load("res://data/crafting_recipes.json")
	var cids: Array = []
	var cproblems: Array = []
	for r in c.get("recipes", []):
		var rid := String(r.get("id", ""))
		cids.append(rid)
		for cost in r.get("cost", []):
			if InventoryManager.get_def(String(cost.get("item", ""))).is_empty():
				cproblems.append("%s 材料 %s 未登记" % [rid, String(cost.get("item", ""))])
		var out: Dictionary = r.get("out", {})
		if InventoryManager.get_def(String(out.get("item", ""))).is_empty():
			cproblems.append("%s 产物 %s 未登记" % [rid, String(out.get("item", ""))])
	_check("工坊配方 id 无重复", cids.size() == _unique(cids).size(), str(cids))
	_check("11 道工坊配方材料/产物合法", cids.size() == 11 and cproblems.is_empty(), str(cproblems))


# ---------------------------------------------------------------- 加工配方（P3）
func _test_processing_contract() -> void:
	var d: Dictionary = _load("res://data/processing_recipes.json")
	var problems: Array = []
	var facilities: Array = []
	for r in d.get("recipes", []):
		var rid := String(r.get("id", ""))
		facilities.append(String(r.get("facility", "")))
		for inp in r.get("inputs", []):
			if InventoryManager.get_def(String(inp.get("item", ""))).is_empty():
				problems.append("%s 输入 %s 未登记" % [rid, String(inp.get("item", ""))])
		for o in r.get("outputs", []):
			if InventoryManager.get_def(String(o.get("item", ""))).is_empty():
				problems.append("%s 产物 %s 未登记" % [rid, String(o.get("item", ""))])
		if int(r.get("minutes", 0)) <= 0:
			problems.append("%s 时长非法" % rid)
		if not BuildingManager.defs.has(String(r.get("facility", ""))):
			problems.append("%s 设施 %s 未定义" % [rid, String(r.get("facility", ""))])
	_check("%d 条加工配方输入/产物/设施合法" % (d.get("recipes", []) as Array).size(),
		problems.is_empty() and (d.get("recipes", []) as Array).size() >= 16, str(problems))
	var mill: Dictionary = BuildingManager.defs.get("mill", {})
	_check("磨坊已登记且可交互", String(mill.get("interact", "")) == "open_mill" and mill.has("build_cost"))
	for fid in ["jam_workshop", "dryer"]:
		var f: Dictionary = BuildingManager.defs.get(fid, {})
		_check("%s 已登记为加工设施" % fid, String(f.get("interact", "")) == "open_processor" and int(f.get("output_capacity", 0)) > 0)


# ---------------------------------------------------------------- 建造项目
func _test_project_contract() -> void:
	var p: Dictionary = _load("res://data/construction_projects.json")
	var ids: Array = []
	var problems: Array = []
	for pr in p.get("projects", []):
		var pid := String(pr.get("id", ""))
		ids.append(pid)
		if not ["house", "building", "farm", "workshop"].has(String(pr.get("category", ""))):
			problems.append("%s category 非法" % pid)
		for m in pr.get("materials", []):
			if InventoryManager.get_def(String(m.get("item", ""))).is_empty():
				problems.append("%s 材料 %s 未登记" % [pid, String(m.get("item", ""))])
		if float(pr.get("base_days", 0.0)) <= 0.0:
			problems.append("%s 工期非法" % pid)
	_check("建造项目 id 无重复", ids.size() == _unique(ids).size(), str(ids))
	_check("%d 个建造项目字段合法" % ids.size(), ids.size() >= 13 and problems.is_empty(), str(problems))


# ---------------------------------------------------------------- 市场
func _test_market_contract() -> void:
	var m: Dictionary = _load("res://data/market.json")
	var oids: Array = []
	var problems: Array = []
	for o in m.get("orders", []):
		var oid := String(o.get("id", ""))
		oids.append(oid)
		if InventoryManager.get_def(String(o.get("item", ""))).is_empty():
			problems.append("%s 交付物 %s 未登记" % [oid, String(o.get("item", ""))])
		if int(o.get("count", 0)) <= 0 or int(o.get("reward", 0)) <= 0:
			problems.append("%s 数量/奖励非法" % oid)
		if int(o.get("days", 0)) <= 0:
			problems.append("%s 期限非法" % oid)
	_check("收购订单 id 无重复", oids.size() == _unique(oids).size(), str(oids))
	_check("%d 条订单交付物/数量/奖励/期限合法" % oids.size(), oids.size() >= 6 and problems.is_empty(), str(problems))
	_check("订单状态机入口齐全", MarketManager.has_method("accept_order") and MarketManager.has_method("deliver_order"),
		"缺 accept/deliver")


# ---------------------------------------------------------------- 统一时间入口
func _test_time_entry_point() -> void:
	# 时间只能经 TimeManager.advance_minutes 推进；任何脚本直接写 total_minutes 都是绕过统一入口
	var offenders: Array = []
	var files: Array = []
	_collect_scripts("res://scripts", files)
	for path in files:
		if path.ends_with("time_manager.gd"):
			continue
		var f := FileAccess.open(path, FileAccess.READ)
		if f == null:
			continue
		var text := f.get_as_text()
		if text.find("total_minutes =") != -1 or text.find("total_minutes +=") != -1:
			offenders.append(path)
	_check("时间累计值只由 TimeManager 写入", offenders.is_empty(), str(offenders))
	_check("倍速只有 暂停/1x/2x 三档", TimeManager.SPEED_VALUES.size() == 3, str(TimeManager.SPEED_VALUES))
	_check("单帧推进上限为 480 分钟", TimeManager.MAX_MINUTES_PER_FRAME == 480, str(TimeManager.MAX_MINUTES_PER_FRAME))


# ---------------------------------------------------------------- 存档块
func _test_save_blocks() -> void:
	_check("存档版本 >= 20", SaveManager.SAVE_VERSION >= 20, "%d" % SaveManager.SAVE_VERSION)
	var required: Array = SaveManager.REQUIRED_KEYS
	for key in ["calendar", "economy", "inventory", "soil", "buildings"]:
		_check("必需存档块 %s 仍在" % key, required.has(key))
	# 批次与生产队列必须进档，否则读档后腐败/制作进度归零
	var fresh: Dictionary = SaveManager.call("_collect") as Dictionary
	_check("存档含 batches 块", fresh.has("batches"), str(fresh.keys()))
	_check("存档含 crafting 生产队列", fresh.has("crafting"), str(fresh.get("crafting", {}).keys()))
	_check("存档含 kitchen 制作队列", fresh.has("kitchen"), str(fresh.get("kitchen", {}).keys()))
	_check("存档含 production 加工队列", fresh.has("production"), str(fresh.get("production", {}).keys()))
	_check("存档含 breeding 育种谱系", fresh.has("breeding"), str(fresh.get("breeding", {}).keys()))
	_check("存档含 animals 畜栏", fresh.has("animals"), str(fresh.get("animals", {}).keys()))
	var animal_data: Variant = _load("res://data/animals.json")
	_check("畜牧数据可解析", typeof(animal_data) == TYPE_DICTIONARY)
	if typeof(animal_data) == TYPE_DICTIONARY:
		_check("畜牧包含母鸡与奶牛", (animal_data.get("species", []) as Array).size() >= 2)
	var breed_data: Variant = _load("res://data/breeding.json")
	_check("育种数据可解析", typeof(breed_data) == TYPE_DICTIONARY)
	if typeof(breed_data) == TYPE_DICTIONARY:
		_check("育种位点不少于 4", (breed_data.get("loci", []) as Array).size() >= 4)
		_check("原种 ID 前缀固定", BreedingManager.active_variety("wheat") == "base:wheat")


# ---------------------------------------------------------------- 工具
func _unique(arr: Array) -> Array:
	var out: Array = []
	for v in arr:
		if not out.has(v):
			out.append(v)
	return out


func _collect_scripts(dir_path: String, out: Array) -> void:
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		if not name.begins_with("."):
			var full := dir_path.path_join(name)
			if dir.current_is_dir():
				_collect_scripts(full, out)
			elif name.ends_with(".gd"):
				out.append(full)
		name = dir.get_next()
	dir.list_dir_end()
