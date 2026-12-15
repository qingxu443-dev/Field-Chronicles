extends Node
## 存档迁移与安全写入的专项测试（D2）
## 运行：godot --headless --path <project> res://tests/test_migration.tscn

var passed := 0
var failed := 0
var lines: Array = []

const SLOT := 1


func _ready() -> void:
	print("======== 沃野纪事 存档迁移测试 ========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	_cleanup()
	_test_migration_is_pure()
	_test_v1_load_migrates_and_persists()
	_test_repeat_migration_same_result()
	_test_v26_backfills_default_buildings()
	_test_reject_too_new()
	_test_reject_missing_key()
	_test_reject_corrupt_keeps_bytes()
	_test_backup_created()
	_test_write_failure_keeps_old()
	_test_migration_write_failure_keeps_v1()
	_test_daily_report_payload_atomic_save()
	_test_day_settled_barrier()
	_cleanup()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 迁移通过 %d / 失败 %d ========" % [passed, failed])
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
	EconomyManager.reset()


func _read_raw(path: String) -> String:
	if not FileAccess.file_exists(path):
		return ""
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var t := f.get_as_text()
	f.close()
	return t


func _write_raw(path: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.flush()
	f.close()


func _read_dict(path: String) -> Dictionary:
	var text := _read_raw(path)
	if text == "":
		return {}
	var d: Variant = JSON.parse_string(text)
	return d if typeof(d) == TYPE_DICTIONARY else {}


## 造一份「真实结构的 v1 存档」：先正常保存，再把版本降回 1、删掉 v2 新字段
func _make_v1_on_disk() -> Dictionary:
	_fresh()
	InventoryManager.add_item("crop_potato", 3)
	EconomyManager.money = 999
	TimeManager.day_index = 3
	TimeManager.day = 4
	TimeManager.season = 1
	TimeManager.total_minutes = 420
	TimeManager.world_minutes_total = 3 * 1440 + 420
	SaveManager.save_game(SLOT, true)
	var d := _read_dict(SaveManager.slot_path(SLOT))
	if d.is_empty():
		return {}
	d["version"] = 1
	d.erase("containers")
	d.erase("batches")
	d.erase("daily_reports")
	var cal: Dictionary = d.get("calendar", {})
	cal["total_minutes"] = 420
	cal["day_index"] = 3
	cal["day"] = 4
	cal["season"] = 1
	cal.erase("world_minutes_total")
	d["calendar"] = cal
	_write_raw(SaveManager.slot_path(SLOT), JSON.stringify(d, "\t"))
	return d


func _cleanup() -> void:
	for p in [SaveManager.slot_path(SLOT), SaveManager.backup_path(SLOT), SaveManager.slot_path(SLOT) + ".tmp"]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(p))
	SaveManager.fail_next_write = false


# ---------------------------------------------------------------- 1. 纯函数迁移
func _test_migration_is_pure() -> void:
	print("[M1] 迁移函数纯函数性与字段补齐")
	var v1 := _make_v1_on_disk()
	if v1.is_empty():
		_check("能造出 v1 样本", false)
		return
	var snapshot := JSON.stringify(v1)
	var m := SaveManager.migrate(v1)
	_check("迁移结果版本为当前版本", int(m.get("version", 0)) == SaveManager.SAVE_VERSION, str(m.get("version", 0)))
	var cal: Dictionary = m.get("calendar", {})
	var expect := 3 * TimeManager.MINUTES_PER_DAY + 420
	_check("旧档补上累计世界分钟", int(cal.get("world_minutes_total", -1)) == expect,
		"%d vs %d" % [int(cal.get("world_minutes_total", -1)), expect])
	_check("迁移不修改入参", JSON.stringify(v1) == snapshot)
	_check("补齐容器与批次占位块", m.has("containers") and m.has("batches"))
	_check("补齐加工生产队列占位块", m.has("production") and (m.get("production", {}) as Dictionary).has("queues"))
	_check("加工块补齐输出槽与 v2 标记", (m.get("production", {}) as Dictionary).has("buffers")
		and int((m.get("production", {}) as Dictionary).get("version", 0)) == 2)
	_check("原档字段全部保留", m.get("economy", {}).get("money", 0) == 999 and m.has("soil") and m.has("buildings"))
	var reports: Dictionary = m.get("daily_reports", {})
	_check("旧档迁移补齐日报存档块", reports.has("storage_version") and reports.has("pending_jobs"))
	_check("旧档不伪造过去日报", reports.get("reports", []).is_empty() and int(reports.get("last_generated_day_index", -1)) == 2)


# ---------------------------------------------------------------- 2. 读档即迁移并写回
func _test_v1_load_migrates_and_persists() -> void:
	print("[M2] v1 存档读入后迁移并写回磁盘")
	_make_v1_on_disk()
	_fresh()
	EconomyManager.money = 1
	var r := SaveManager.load_game(SLOT)
	_check("v1 存档能读入", bool(r.get("ok", false)), str(r))
	_check("返回值标明迁移来源 v1", int(r.get("migrated_from", 0)) == 1, str(r.get("migrated_from", -1)))
	_check("迁移记录挂到 SaveManager 上", SaveManager.migrated_from == 1)
	_check("资金恢复", EconomyManager.money == 999, str(EconomyManager.money))
	_check("日历恢复", TimeManager.day_index == 3 and TimeManager.total_minutes == 420,
		"day=%d min=%d" % [TimeManager.day_index, TimeManager.total_minutes])
	_check("累计分钟按日历推导", TimeManager.world_minutes_total == 3 * 1440 + 420,
		str(TimeManager.world_minutes_total))
	var disk := _read_dict(SaveManager.slot_path(SLOT))
	_check("磁盘存档升级为当前版本", int(disk.get("version", 0)) == SaveManager.SAVE_VERSION, str(disk.get("version", 0)))
	_check("磁盘存档带上累计分钟",
		int(disk.get("calendar", {}).get("world_minutes_total", -1)) == 3 * 1440 + 420)
	var again := SaveManager.load_game(SLOT)
	_check("迁移后的存档再读不再迁移", bool(again.get("ok", false)) and SaveManager.migrated_from == 0)


# ---------------------------------------------------------------- 3. 重复迁移一致
## v26 → v27：v1.3.2 的演示档丢了农舍/仓库/商店，迁移必须补回来，且不能动玩家自建的。
func _test_v26_backfills_default_buildings() -> void:
	print("[M9] v26 → v27 补回默认建筑")
	var src := {"version": 26, "buildings": {"instances": [], "placements": [], "next_instance_seq": 1}}
	var snapshot := JSON.stringify(src)
	var out := SaveManager.migrate(src)
	var b: Dictionary = out.get("buildings", {})
	var ids := {}
	for raw in (b.get("instances", []) as Array):
		ids[String((raw as Dictionary).get("definition_id", ""))] = true
	_check("补回农舍 / 仓库 / 种子商店", ids.has("house") and ids.has("warehouse") and ids.has("shop"), str(ids.keys()))
	_check("迁移不修改入参", JSON.stringify(src) == snapshot)
	var seeds := SaveManager.default_building_seeds()
	_check("默认建筑种子读到三栋及以上", seeds.size() >= 3, "%d" % seeds.size())
	var cell_ok := true
	for raw_seed in seeds:
		var seed: Dictionary = raw_seed
		var got: Array = []
		var want: Array = seed.get("cell", [])
		for inst in (b.get("instances", []) as Array):
			if String((inst as Dictionary).get("definition_id", "")) == String(seed.get("id", "")):
				got = (inst as Dictionary).get("cell", [])
		# JSON 里数字是 float，迁移写回的是 int，比坐标值而不是比数组类型
		if got.size() != 2 or want.size() != 2 or int(got[0]) != int(want[0]) or int(got[1]) != int(want[1]):
			cell_ok = false
	_check("落位与 buildings.json 的 default_cell 一致", cell_ok)
	var p_ids := {}
	for raw in (b.get("placements", []) as Array):
		p_ids[String((raw as Dictionary).get("id", ""))] = true
	_check("兼容投影 placements 同步补上", p_ids.has("house") and p_ids.has("shop"))
	var again := SaveManager.migrate(out)
	_check("重复迁移结果一致（幂等）", JSON.stringify(again) == JSON.stringify(out))

	# 旧演示档里已经有畜舍：补默认建筑不能把它们清掉
	var src2 := {"version": 26, "buildings": {"instances": [
		{"instance_id": "x1", "definition_id": "cow_barn", "cell": [15, 26], "orientation": 0, "state": "active"}],
		"placements": [{"id": "cow_barn", "definition_id": "cow_barn", "cell": [15, 26]}], "next_instance_seq": 2}}
	var b2: Dictionary = SaveManager.migrate(src2).get("buildings", {})
	var ids2 := {}
	for raw in (b2.get("instances", []) as Array):
		ids2[String((raw as Dictionary).get("definition_id", ""))] = true
	_check("玩家已有畜舍保留", ids2.has("cow_barn"))
	_check("补完是 1 畜舍 + 3 默认建筑", (b2.get("instances", []) as Array).size() == 4,
		"%d" % (b2.get("instances", []) as Array).size())

	# 三栋都在的档不该被重复补
	var src3 := {"version": 26, "buildings": {"instances": [
		{"instance_id": "h", "definition_id": "house", "cell": [3, 4], "orientation": 0, "state": "active"},
		{"instance_id": "w", "definition_id": "warehouse", "cell": [29, 6], "orientation": 0, "state": "active"},
		{"instance_id": "s", "definition_id": "shop", "cell": [6, 26], "orientation": 0, "state": "active"}],
		"placements": [], "next_instance_seq": 4}}
	var b3: Dictionary = SaveManager.migrate(src3).get("buildings", {})
	_check("已有默认建筑不重复补", (b3.get("instances", []) as Array).size() == 3,
		"%d" % (b3.get("instances", []) as Array).size())


func _test_repeat_migration_same_result() -> void:
	print("[M3] 重复迁移结果一致（幂等）")
	var v1 := _make_v1_on_disk()
	if v1.is_empty():
		_check("能造出 v1 样本", false)
		return
	var once := JSON.stringify(SaveManager.migrate(v1))
	var twice := JSON.stringify(SaveManager.migrate(SaveManager.migrate(v1)))
	var thrice := JSON.stringify(SaveManager.migrate(SaveManager.migrate(v1)))
	_check("对迁移结果再迁移不变", twice == once)
	_check("多次迁移结果彼此一致", thrice == twice)
	var m: Dictionary = JSON.parse_string(once)
	_check("重复迁移不会累加累计分钟",
		int(m.get("calendar", {}).get("world_minutes_total", -1)) == 3 * 1440 + 420)


# ---------------------------------------------------------------- 4-6. 拒绝路径
func _test_reject_too_new() -> void:
	print("[M4] 版本过新的存档被拒绝且不改原档")
	var d := _make_v1_on_disk()
	d["version"] = 99
	_write_raw(SaveManager.slot_path(SLOT), JSON.stringify(d, "\t"))
	var before := _read_raw(SaveManager.slot_path(SLOT))
	var r := SaveManager.load_game(SLOT)
	_check("未来版本被拒绝", not bool(r.get("ok", false)))
	_check("未来版本原档字节未变", _read_raw(SaveManager.slot_path(SLOT)) == before)


func _test_reject_missing_key() -> void:
	print("[M5] 缺关键字段的存档被拒绝且不改原档")
	var d := _make_v1_on_disk()
	d.erase("economy")
	_write_raw(SaveManager.slot_path(SLOT), JSON.stringify(d, "\t"))
	var before := _read_raw(SaveManager.slot_path(SLOT))
	var r := SaveManager.load_game(SLOT)
	_check("缺字段被拒绝", not bool(r.get("ok", false)))
	_check("缺字段原档字节未变", _read_raw(SaveManager.slot_path(SLOT)) == before)


func _test_reject_corrupt_keeps_bytes() -> void:
	print("[M6] 损坏 JSON 被拒绝且原文件保留")
	_write_raw(SaveManager.slot_path(SLOT), "{ this is not json ")
	var before := _read_raw(SaveManager.slot_path(SLOT))
	var r := SaveManager.load_game(SLOT)
	_check("损坏存档被拒绝", not bool(r.get("ok", false)))
	_check("损坏存档字节未变", _read_raw(SaveManager.slot_path(SLOT)) == before)
	_check("损坏存档仍占着槽位", FileAccess.file_exists(SaveManager.slot_path(SLOT)))


# ---------------------------------------------------------------- 7. 备份
func _test_backup_created() -> void:
	print("[M7] 覆盖保存时生成上一版备份")
	_cleanup()
	_fresh()
	EconomyManager.money = 111
	SaveManager.save_game(SLOT, true)
	EconomyManager.money = 222
	SaveManager.save_game(SLOT, true)
	_check("第二次保存生成 .bak", FileAccess.file_exists(SaveManager.backup_path(SLOT)))
	var bak := _read_dict(SaveManager.backup_path(SLOT))
	_check("备份是上一版内容", int(bak.get("economy", {}).get("money", 0)) == 111,
		str(bak.get("economy", {}).get("money", -1)))
	var cur := _read_dict(SaveManager.slot_path(SLOT))
	_check("正式档是最新内容", int(cur.get("economy", {}).get("money", 0)) == 222)


# ---------------------------------------------------------------- 8. 写入失败
func _test_write_failure_keeps_old() -> void:
	print("[M8] 写入失败不覆盖原档")
	var before := _read_raw(SaveManager.slot_path(SLOT))
	SaveManager.fail_next_write = true
	EconomyManager.money = 333
	var r := SaveManager.save_game(SLOT, true)
	_check("注入写入失败时保存报错", not bool(r.get("ok", false)), str(r))
	_check("写入失败原档字节未变", _read_raw(SaveManager.slot_path(SLOT)) == before)
	_check("写入失败不留临时文件", not FileAccess.file_exists(SaveManager.slot_path(SLOT) + ".tmp"))
	_check("故障注入只生效一次", bool(SaveManager.fail_next_write) == false)


# ---------------------------------------------------------------- 9. 迁移写回失败
func _test_migration_write_failure_keeps_v1() -> void:
	print("[M9] 迁移写回失败时磁盘仍是 v1，但游戏可继续")
	_make_v1_on_disk()
	var before := _read_raw(SaveManager.slot_path(SLOT))
	_fresh()
	SaveManager.fail_next_write = true
	var r := SaveManager.load_game(SLOT)
	_check("迁移写回失败仍能读入", bool(r.get("ok", false)), str(r))
	_check("内存已应用迁移后的时间", TimeManager.world_minutes_total == 3 * 1440 + 420,
		str(TimeManager.world_minutes_total))
	_check("迁移写回失败时磁盘仍是 v1", _read_raw(SaveManager.slot_path(SLOT)) == before)
	var disk := _read_dict(SaveManager.slot_path(SLOT))
	_check("磁盘上仍缺累计分钟字段", not disk.get("calendar", {}).has("world_minutes_total"))


# ---------------------------------------------------------------- DR-17 日报数据块原子写入
func _test_daily_report_payload_atomic_save() -> void:
	print("[DR17] 日报数据块进入正式自动存档并保持原子写入")
	for p in [SaveManager.slot_path(0), SaveManager.backup_path(0), SaveManager.slot_path(0) + ".tmp"]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(p))
	var candidate := {"storage_version": 1, "last_generated_day_index": 4, "reports": [], "pending_jobs": []}
	var saved := SaveManager.save_daily_report_payload(candidate)
	_check("日报 payload 可写入自动存档", bool(saved.get("ok", false)), str(saved))
	var disk := _read_dict(SaveManager.slot_path(0))
	var saved_reports: Dictionary = disk.get("daily_reports", {}) if disk.get("daily_reports", {}) is Dictionary else {}
	_check("自动存档包含日报数据块", saved_reports.has("storage_version") and int(saved_reports.get("storage_version", -1)) == 1 and int(saved_reports.get("last_generated_day_index", -1)) == 4 and saved_reports.get("reports", null) is Array and saved_reports.get("pending_jobs", null) is Array, str(saved_reports))
	var before := _read_raw(SaveManager.slot_path(0))
	SaveManager.fail_next_write = true
	var failed_save := SaveManager.save_daily_report_payload({"storage_version": 1, "last_generated_day_index": 5, "reports": [], "pending_jobs": []})
	_check("日报原子写入故障会返回失败", not bool(failed_save.get("ok", true)))
	_check("日报写入失败不破坏旧自动存档", _read_raw(SaveManager.slot_path(0)) == before)
	for p in [SaveManager.slot_path(0), SaveManager.backup_path(0), SaveManager.slot_path(0) + ".tmp"]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(p))


# ---------------------------------------------------------------- DR-17 统一日结算屏障
func _test_day_settled_barrier() -> void:
	print("[DR17] day_settled 必须晚于全部同步 day_started 监听器")
	var events: Array = []
	var on_started := func(day_index: int) -> void:
		events.append({"type": "started", "day_index": day_index})
	var on_settled := func(day_index: int) -> void:
		events.append({"type": "settled", "day_index": day_index})
	TimeManager.day_started.connect(on_started)
	TimeManager.day_settled.connect(on_settled)
	TimeManager.total_minutes = TimeManager.MINUTES_PER_DAY - 1
	TimeManager.world_minutes_total = TimeManager.MINUTES_PER_DAY - 1
	TimeManager.day_index = 0
	TimeManager.day = 1
	TimeManager.season = 0
	TimeManager.year = 1
	TimeManager._sim_accum = 0
	TimeManager.advance_minutes(1)
	TimeManager.day_started.disconnect(on_started)
	TimeManager.day_settled.disconnect(on_settled)
	_check("跨日先发 day_started 再发 day_settled",
		events.size() == 2 and String(events[0].type) == "started" and String(events[1].type) == "settled",
		str(events))
	_check("两个结算事件使用相同的新游戏日",
		events.size() == 2 and int(events[0].day_index) == 1 and int(events[1].day_index) == 1,
		str(events))

	# 再验证 Autoload 日报管理器确实订阅该屏障并冻结当日快照。
	var old_world: Node2D = GameManager.world
	var old_player: Node2D = GameManager.player
	var old_time: Dictionary = TimeManager.serialize()
	var dummy_world := Node2D.new()
	var dummy_player := Node2D.new()
	GameManager.world = dummy_world
	GameManager.player = dummy_player
	DailyReportManager.reset_new_game()
	TimeManager.day_index = 2
	TimeManager.world_minutes_total = 2880
	TimeManager.day_settled.emit(2)
	var pending_block: Dictionary = DailyReportManager.serialize()
	var pending_jobs: Array = pending_block.get("pending_jobs", [])
	_check("日报管理器订阅 day_settled 并冻结上一游戏日", pending_jobs.size() == 1 and int(pending_jobs[0].get("day_index", -1)) == 1)
	if pending_jobs.size() == 1:
		var frozen: Dictionary = pending_jobs[0].get("snapshots", {})
		_check("结算时快照包含账本日记市场和订单数据", frozen.has("ledger_entries") and frozen.has("journal_entries") and frozen.has("market_trade_entries") and frozen.has("quote_history_entries") and frozen.has("order_views"))
	DailyReportManager.reset_new_game()
	GameManager.world = old_world
	GameManager.player = old_player
	dummy_world.free()
	dummy_player.free()
	TimeManager.deserialize(old_time)
