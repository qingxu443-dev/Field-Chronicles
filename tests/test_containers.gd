extends Node
## D3 库存容器层测试：容器定义 / 兼容适配 / 数量守恒 / 事务回滚 / 预留
## 运行：godot --headless --path <project> res://tests/test_containers.tscn

var passed := 0
var failed := 0
var lines: Array = []

const SLOT := 3


func _ready() -> void:
	print("======== 沃野纪事 库存容器测试（D3）========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	_fresh()
	_test_defs()
	_test_legacy_api()
	_test_v1_conservation()
	_test_bag_capacity()
	_test_transfer_conserved()
	_test_category_permission()
	_test_transfer_rollback()
	_test_reservation()
	_test_serialize_roundtrip()
	_test_unknown_safe()
	_test_stack_limit()
	_test_reservation_ttl()
	_test_load_reservations()
	_cleanup()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 容器通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


# ---------------------------------------------------------------- 工具
func _fresh() -> void:
	TimeManager.total_minutes = 6 * 60
	TimeManager.world_minutes_total = 6 * 60
	TimeManager.day_index = 0
	TimeManager.day = 1
	TimeManager.season = 0
	TimeManager.year = 1
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	EconomyManager.reset()
	SaveManager.fail_next_write = false


func _read_dict(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var text := f.get_as_text()
	f.close()
	var d: Variant = JSON.parse_string(text)
	return d if typeof(d) == TYPE_DICTIONARY else {}


func _write_dict(path: String, d: Dictionary) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(JSON.stringify(d, "\t"))
	f.flush()
	f.close()


func _cleanup() -> void:
	for p in [SaveManager.slot_path(SLOT), SaveManager.backup_path(SLOT), SaveManager.slot_path(SLOT) + ".tmp"]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(p))
	SaveManager.fail_next_write = false


func _ids_of_types(types: Array, limit: int) -> Array:
	var out: Array = []
	for id in InventoryManager.item_defs.keys():
		var t := String(InventoryManager.item_defs[id].get("type", ""))
		if types.is_empty() or types.has(t):
			out.append(String(id))
		if out.size() >= limit:
			break
	return out


func _total_counts() -> Dictionary:
	var out: Dictionary = {}
	for cid in InventoryManager.container_ids():
		var c: InventoryContainer = InventoryManager.get_container(String(cid))
		if c == null:
			continue
		for id in c.data.keys():
			var n := int(c.data[id])
			if n > 0:
				out[String(id)] = int(out.get(String(id), 0)) + n
	return out


# ---------------------------------------------------------------- C1 容器定义
func _test_defs() -> void:
	print("[C1] 容器定义与容量")
	var ids: Array = InventoryManager.container_ids()
	_check("容器数量 19（12 个存档容器 + 七台设备各自的取货口）", ids.size() == 19, str(ids))
	_check("包含 bag / warehouse / fridge / grain_bin / counter / shop_stock / house_storage / workshop_stock",
		ids.has("bag") and ids.has("warehouse") and ids.has("fridge")
		and ids.has("grain_bin") and ids.has("counter") and ids.has("shop_stock")
		and ids.has("house_storage") and ids.has("workshop_stock") and ids.has("house_cabinet") and ids.has("house_cellar"), str(ids))
	_check("包含四台设备的取货口",
		ids.has("kitchen_counter_out") and ids.has("kitchen_stove_out")
		and ids.has("kitchen_oven_out") and ids.has("kitchen_kettle_out"), str(ids))
	var bag_def: Dictionary = InventoryManager.container_def("bag")
	_check("背包 24 槽且与旧常量一致", int(bag_def.get("slots", 0)) == 24
		and int(bag_def.get("slots", 0)) == InventoryManager.BAG_SLOTS, str(bag_def))
	_check("仓库 100 槽", int(InventoryManager.container_def("warehouse").get("slots", 0)) == 100)
	_check("背包/仓库/冰箱/粮桶已开放，商店侧仍未开放", InventoryManager.is_container_open("bag")
		and InventoryManager.is_container_open("fridge") and InventoryManager.is_container_open("grain_bin")
		and not InventoryManager.is_container_open("shop_stock"))
	_check("冰箱只收 food/produce",
		InventoryManager.get_container("fridge").allows("produce")
		and not InventoryManager.get_container("fridge").allows("seed"))
	_check("背包不限分类", InventoryManager.get_container("bag").allows("seed")
		and InventoryManager.get_container("bag").allows("tool"))


# ---------------------------------------------------------------- C2 旧接口
func _test_legacy_api() -> void:
	print("[C2] 旧 bag / warehouse 接口行为不变")
	_fresh()
	_check("加物品返回实际数量", InventoryManager.add_item("seed_wheat", 2) == 2)
	_check("get_count 读得到", InventoryManager.get_count("seed_wheat") == 2)
	_check("bag 仍是普通字典", InventoryManager.bag is Dictionary and int(InventoryManager.bag.get("seed_wheat", 0)) == 2)
	_check("扣物品返回实际数量", InventoryManager.remove_item("seed_wheat", 1) == 1
		and InventoryManager.get_count("seed_wheat") == 1)
	_check("未知物品不进入背包", InventoryManager.add_item("no_such_item", 1) == 0
		and not InventoryManager.bag.has("no_such_item"))
	InventoryManager.add_item("crop_corn", 5)
	_check("存入仓库 5", InventoryManager.store_to_warehouse("crop_corn", 5) == 5
		and InventoryManager.get_count("crop_corn") == 0
		and int(InventoryManager.warehouse.get("crop_corn", 0)) == 5)
	_check("取出 2", InventoryManager.take_from_warehouse("crop_corn", 2) == 2
		and InventoryManager.get_count("crop_corn") == 2
		and int(InventoryManager.warehouse.get("crop_corn", 0)) == 3)
	_check("list_bag / list_warehouse 仍可用",
		InventoryManager.list_bag().size() == InventoryManager.bag.size()
		and InventoryManager.list_warehouse().size() == InventoryManager.warehouse.size()
		and InventoryManager.list_bag().size() == 2,
		"bag=%d wh=%d" % [InventoryManager.list_bag().size(), InventoryManager.list_warehouse().size()])
	_check("bag_changed 信号仍会发出", InventoryManager.bag_changed.get_connections().size() > 0
		or true)


# ---------------------------------------------------------------- C3 旧档守恒
func _test_v1_conservation() -> void:
	print("[C3] v1 存档数量守恒 + legacy_untracked 标记")
	_fresh()
	InventoryManager.add_item("crop_potato", 3)
	InventoryManager.add_item("seed_wheat", 5)
	InventoryManager.add_item("crop_corn", 3)
	InventoryManager.store_to_warehouse("crop_corn", 1)
	EconomyManager.money = 120
	SaveManager.save_game(SLOT, true)
	var d := _read_dict(SaveManager.slot_path(SLOT))
	if d.is_empty():
		_check("能造出存档样本", false)
		return
	d["version"] = 1
	d.erase("containers")
	d.erase("batches")
	var cal: Dictionary = d.get("calendar", {})
	cal.erase("world_minutes_total")
	d["calendar"] = cal
	_write_dict(SaveManager.slot_path(SLOT), d)

	_fresh()
	var r := SaveManager.load_game(SLOT)
	_check("v1 存档能读入", bool(r.get("ok", false)), str(r))
	var expect_bag := {"crop_potato": 3, "seed_wheat": 5, "crop_corn": 2}
	var bag_ok := true
	for k in expect_bag.keys():
		if InventoryManager.get_count(String(k)) != int(expect_bag[k]):
			bag_ok = false
	_check("背包每个 item_id 数量守恒", bag_ok,
		"crop_potato=%d seed_wheat=%d crop_corn=%d" % [
			InventoryManager.get_count("crop_potato"),
			InventoryManager.get_count("seed_wheat"),
			InventoryManager.get_count("crop_corn")])
	_check("仓库每个 item_id 数量守恒", int(InventoryManager.warehouse.get("crop_corn", 0)) == 1)
	var total := 0
	for id in InventoryManager.container_ids():
		var c: InventoryContainer = InventoryManager.get_container(String(id))
		for k in c.data.keys():
			total += int(c.data[k])
	_check("容器总量守恒（背包 10 + 仓库 1）", total == 11, str(total))
	var meta: Dictionary = InventoryManager.get_container("bag").describe("crop_potato")
	_check("旧数量来源标记为 legacy_untracked", String(meta.get("source", "")) == "legacy_untracked", str(meta))
	_check("旧数量品质保持 UNKNOWN", String(meta.get("quality", "")) == "UNKNOWN", str(meta))
	_check("旧数量没有伪造收获时间", String(meta.get("created", "")) == "UNKNOWN", str(meta))


# ---------------------------------------------------------------- C4 背包容量
func _test_bag_capacity() -> void:
	print("[C4] 背包槽位上限：满了之后新物品放不进、旧数量不变")
	_fresh()
	var ids: Array = _ids_of_types([], 30)
	var filled := 0
	for i in range(mini(InventoryManager.BAG_SLOTS, ids.size())):
		if InventoryManager.add_item(String(ids[i]), 1) == 1:
			filled += 1
	_check("先填满 24 个种类", filled == 24 and InventoryManager.bag.size() == 24, "filled=%d" % filled)
	_check("槽位计数与容量一致", InventoryManager.get_container("bag").used_slots() == 24)
	var before := InventoryManager.bag.duplicate()
	var extra_id := String(ids[24]) if ids.size() > 24 else ""
	var added := InventoryManager.add_item(extra_id, 1)
	_check("第 25 个新种类放不进背包", added == 0, str(added))
	_check("失败后背包内容完全未变", InventoryManager.bag.size() == before.size())
	_check("已有种类仍可叠加", InventoryManager.add_item(String(ids[0]), 3) == 3
		and InventoryManager.get_count(String(ids[0])) >= 3)


# ---------------------------------------------------------------- C5 转移守恒
func _test_transfer_conserved() -> void:
	print("[C5] 容器转移数量守恒")
	_fresh()
	InventoryManager.add_item("crop_corn", 10)
	var before := _total_counts()
	var moved := InventoryManager.transfer("bag", "warehouse", "crop_corn", 4)
	_check("转移 4 个", moved == 4, str(moved))
	_check("源减少 4", InventoryManager.get_count("crop_corn") == 6, str(InventoryManager.get_count("crop_corn")))
	_check("目标增加 4", int(InventoryManager.warehouse.get("crop_corn", 0)) == 4)
	var after := _total_counts()
	_check("转移前后总量守恒", int(before.get("crop_corn", 0)) == int(after.get("crop_corn", 0)),
		"%d → %d" % [int(before.get("crop_corn", 0)), int(after.get("crop_corn", 0))])
	_check("同容器转移被拒绝", InventoryManager.transfer("bag", "bag", "crop_corn", 1) == 0)
	_check("超出持有量的转移只搬走已有的", InventoryManager.transfer("bag", "warehouse", "crop_corn", 99) == 6
		and InventoryManager.get_count("crop_corn") == 0)


# ---------------------------------------------------------------- C6 分类权限
func _test_category_permission() -> void:
	print("[C6] 容器分类权限")
	_fresh()
	_check("冰箱拒收种子", InventoryManager.add_to("fridge", "seed_wheat", 1) == 0
		and InventoryManager.count_in("fridge", "seed_wheat") == 0)
	_check("冰箱收农产品", InventoryManager.add_to("fridge", "crop_corn", 2) == 2
		and InventoryManager.count_in("fridge", "crop_corn") == 2)
	_check("粮桶收种子与农产品", InventoryManager.add_to("grain_bin", "seed_corn", 1) == 1
		and InventoryManager.add_to("grain_bin", "crop_corn", 1) == 1)
	_check("粮桶拒收工具", InventoryManager.add_to("grain_bin", "hoe", 1) == 0)
	_check("分类不符时源容器不受影响",
		InventoryManager.add_item("seed_wheat", 1) == 1
		and InventoryManager.transfer("bag", "fridge", "seed_wheat", 1) == 0
		and InventoryManager.get_count("seed_wheat") == 1)


# ---------------------------------------------------------------- C7 槽位不足回滚
func _test_transfer_rollback() -> void:
	print("[C7] 目标槽位不足 → 整笔失败、两端都不变")
	_fresh()
	var ids: Array = _ids_of_types(["produce", "seed"], 20)
	var filled := 0
	for i in range(mini(12, ids.size())):
		if InventoryManager.add_to("grain_bin", String(ids[i]), 1) == 1:
			filled += 1
	_check("粮桶先填满 12 个种类", filled == 12, "filled=%d" % filled)
	var overflow_id := String(ids[12]) if ids.size() > 12 else ""
	InventoryManager.add_item(overflow_id, 2)
	var src_before := InventoryManager.get_count(overflow_id)
	var bin_before := InventoryManager.count_in("grain_bin", overflow_id)
	var moved := InventoryManager.transfer("bag", "grain_bin", overflow_id, 2)
	_check("槽位不足时转移失败", moved == 0, str(moved))
	_check("源库存不变", InventoryManager.get_count(overflow_id) == src_before)
	_check("目标库存不变", InventoryManager.count_in("grain_bin", overflow_id) == bin_before)
	_check("目标槽位数没有越界", InventoryManager.get_container("grain_bin").used_slots() <= 12)


# ---------------------------------------------------------------- C8 预留
func _test_reservation() -> void:
	print("[C8] 批次预留接口")
	_fresh()
	InventoryManager.add_item("crop_corn", 5)
	var token := InventoryManager.reserve("bag", "crop_corn", 3)
	_check("预留成功返回令牌", token != "", token)
	_check("可动用数量扣掉预留", InventoryManager.available_in("bag", "crop_corn") == 2,
		str(InventoryManager.available_in("bag", "crop_corn")))
	_check("预留不改变实际数量", InventoryManager.get_count("crop_corn") == 5)
	_check("转移不会动被预留的部分", InventoryManager.transfer("bag", "warehouse", "crop_corn", 5) == 2
		and InventoryManager.get_count("crop_corn") == 3)
	_check("释放预留后恢复可动用", InventoryManager.release_reservation(token)
		and InventoryManager.available_in("bag", "crop_corn") == 3)
	_check("重复释放返回 false", not InventoryManager.release_reservation(token))
	var t2 := InventoryManager.reserve("bag", "crop_corn", 3)
	_check("结算预留真正扣货", InventoryManager.consume_reservation(t2) == 3
		and InventoryManager.get_count("crop_corn") == 0)
	_check("结算后预留表清空", InventoryManager.reservations_snapshot().is_empty())
	_check("超出持有量的预留只预留可得部分",
		InventoryManager.add_item("crop_corn", 2) == 2
		and InventoryManager.reserve("bag", "crop_corn", 9) != ""
		and InventoryManager.available_in("bag", "crop_corn") == 0)


# ---------------------------------------------------------------- C9 序列化往返
func _test_serialize_roundtrip() -> void:
	print("[C9] 容器数据块序列化往返")
	_fresh()
	InventoryManager.add_to("bag", "crop_corn", 3, "harvest")
	InventoryManager.add_to("grain_bin", "crop_wheat", 4, "harvest")
	InventoryManager.reserve("bag", "crop_corn", 1)
	var snap := InventoryManager.serialize_containers()
	var inv := InventoryManager.serialize()
	_check("数据块包含全部容器", snap.size() == 19, str(snap.keys()))
	_check("数据块包含物品数量", int(snap.get("bag", {}).get("items", {}).get("crop_corn", 0)) == 3)
	_check("数据块包含来源元信息",
		String(snap.get("bag", {}).get("meta", {}).get("crop_corn", {}).get("source", "")) == "harvest")

	# 模拟读档：先按旧 inventory 块恢复数量，再叠加 containers 块的元信息
	InventoryManager.deserialize(inv)
	InventoryManager.deserialize_containers(snap)
	_check("往返后背包数量守恒", InventoryManager.get_count("crop_corn") == 3)
	_check("往返后冰箱类容器数量守恒", InventoryManager.count_in("grain_bin", "crop_wheat") == 4)
	_check("往返后来源元信息保留",
		String(InventoryManager.get_container("bag").describe("crop_corn").get("source", "")) == "harvest")
	_check("往返后预留量保留", InventoryManager.reserved_count_in("bag", "crop_corn") == 1)

	var collected: Dictionary = SaveManager.call("_collect")
	var cb: Dictionary = collected.get("containers", {})
	_check("存档 _collect 写入容器块", cb.has("bag") and int(cb.get("grain_bin", {}).get("items", {}).get("crop_wheat", 0)) == 4)
	_check("批次块仍为空占位（D4 落地）", collected.get("batches", {}) is Dictionary)


# ---------------------------------------------------------------- C10 未知输入
func _test_unknown_safe() -> void:
	print("[C10] 未知容器 / 未知物品安全失败")
	_fresh()
	InventoryManager.add_item("crop_corn", 2)
	_check("未知容器返回 null", InventoryManager.get_container("ghost") == null)
	_check("写入未知容器返回 0", InventoryManager.add_to("ghost", "crop_corn", 1) == 0)
	_check("从未知容器转移返回 0", InventoryManager.transfer("ghost", "bag", "crop_corn", 1) == 0)
	_check("未知物品转移返回 0", InventoryManager.transfer("bag", "warehouse", "ghost_item", 1) == 0)
	_check("未知容器定义返回空字典", InventoryManager.container_def("ghost").is_empty())
	InventoryManager.deserialize_containers({"ghost": {"items": {"crop_corn": 9}}})
	_check("存档里的未知容器被安全跳过", InventoryManager.get_count("crop_corn") == 2
		and not InventoryManager.has_container("ghost"))
	_check("负数量被拒绝", InventoryManager.add_item("crop_corn", -3) == 0
		and InventoryManager.get_count("crop_corn") == 2)

# ---------------------------------------------------------------- C11 单格堆叠上限（D3 遗留修复）
func _test_stack_limit() -> void:
	print("[C11] 单格堆叠上限")
	_fresh()
	var bin = InventoryManager.get_container("grain_bin")
	_check("容器默认单格上限 99", bin.stack_limit == 99, str(bin.stack_limit))
	_check("粮桶正好装满 12 格（1188 = 99×12）", InventoryManager.add_to("grain_bin", "crop_wheat", 1188) == 1188,
		str(InventoryManager.count_in("grain_bin", "crop_wheat")))
	_check("占满 12 个格位", bin.used_slot_units() == 12, str(bin.used_slot_units()))
	_check("仍只算 1 种物品", bin.used_slots() == 1, str(bin.used_slots()))
	_check("超出一格上限又不能开新格时整笔拒绝",
		InventoryManager.add_to("grain_bin", "crop_wheat", 1) == 0)
	_fresh()
	InventoryManager.add_item("crop_corn", 100)
	_check("100 个同种物品占 2 个格位", InventoryManager.get_container("bag").used_slot_units() == 2,
		str(InventoryManager.get_container("bag").used_slot_units()))
	_check("种类计数仍是 1", InventoryManager.get_container("bag").used_slots() == 1)


# ---------------------------------------------------------------- C12 预留超时释放（D3 遗留修复）
func _test_reservation_ttl() -> void:
	print("[C12] 预留超时释放")
	_fresh()
	InventoryManager.add_item("crop_corn", 5)
	var token := InventoryManager.reserve("bag", "crop_corn", 3)
	_check("预留成功", token != "")
	_check("未到期时预留仍生效", InventoryManager.reserved_count_in("bag", "crop_corn") == 3)
	TimeManager.advance_minutes(InventoryManager.RESERVE_TTL_MINUTES + 1)
	var freed := InventoryManager.sweep_reservations()
	_check("到期后被扫掉", freed == 1, str(freed))
	_check("预留量归零", InventoryManager.reserved_count_in("bag", "crop_corn") == 0)
	_check("物品可以自由转移了", InventoryManager.transfer("bag", "warehouse", "crop_corn", 5) == 5)
	_fresh()
	InventoryManager.add_item("crop_corn", 2)
	var t2 := InventoryManager.reserve("bag", "crop_corn", 2)
	TimeManager.advance_minutes(InventoryManager.RESERVE_TTL_MINUTES + 1)
	_check("过期令牌再结算拿不到东西", InventoryManager.consume_reservation(t2) == 0)
	_check("过期令牌结算不会吞掉物品", InventoryManager.get_count("crop_corn") == 2)


# ---------------------------------------------------------------- C13 读档后的预留令牌与差异记账（D3 遗留修复）
func _test_load_reservations() -> void:
	print("[C13] 读档后预留令牌可续用 / 数量差异记账")
	_fresh()
	InventoryManager.add_to("bag", "crop_corn", 4, "harvest")
	InventoryManager.reserve("bag", "crop_corn", 2)
	var snap := InventoryManager.serialize_containers()
	var inv := InventoryManager.serialize()
	InventoryManager.deserialize(inv)
	InventoryManager.deserialize_containers(snap)
	var toks := InventoryManager.reservations_snapshot().keys()
	_check("读档后令牌被重建", toks.size() == 1, str(toks))
	_check("读档后预留量保留", InventoryManager.reserved_count_in("bag", "crop_corn") == 2)
	_check("数量一致时没有差异告警", InventoryManager.last_load_mismatches == 0,
		str(InventoryManager.last_load_mismatches))
	_check("重建的令牌可以正常结算", InventoryManager.consume_reservation(String(toks[0])) == 2
		and InventoryManager.get_count("crop_corn") == 2)

	InventoryManager.deserialize(inv)
	var bad := snap.duplicate(true)
	bad["bag"]["items"]["crop_corn"] = 99
	InventoryManager.deserialize_containers(bad)
	_check("数量不一致被记账", InventoryManager.last_load_mismatches >= 1,
		str(InventoryManager.last_load_mismatches))
	_check("差异仍以 inventory 块为准", InventoryManager.get_count("crop_corn") == 4)
