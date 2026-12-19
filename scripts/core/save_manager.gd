extends Node
## 测试专用：为真时不落盘（避免跑测试把玩家存档覆盖掉）。默认 false，不影响游戏。
var suppress_auto_save := false
## SaveManager —— 多槽位存档（版本迁移 / 安全写入 / 损坏检测 / 自动保存）
## 槽位：0 = 自动存档，1~3 = 手动存档
##
## S0 安全加固后的写入事务（任一阶段失败都不会破坏原存档）：
##   PREPARE        写 slot_N.json.tmp → flush → 长度校验
##   VALIDATE_TEMP  读回解析，确认是合法字典且带版本号
##   BACKUP_OLD     旧档存在时复制为 .bak，并读回校验（长度 + 内容逐字一致）
##   STAGE_OLD      旧档改名为 .rollback（同目录，避免跨卷 rename）
##   PROMOTE_NEW    tmp 提升为正式文件
##   VERIFY_FINAL   重新读取正式文件并解析校验
##   COMMIT         删除 .rollback 与 tmp，保留 .bak
##   ROLLBACK       任一阶段失败：删掉无效新档，按 .rollback → .bak 的顺序恢复旧档并读回校验
##
## 读档顺序：读字节 → decode（解析/版本闸门/关键字段/纯函数迁移，零副作用）→ validate → apply → 迁移结果写回
## 所有面向调用方的结果统一为 {ok, code, message, details}；旧调用方只读 ok/message 仍然可用。

signal saved(slot: int)
signal deleted(slot: int)
signal loaded(slot: int)

const SAVE_VERSION := 40
## 支持从哪些旧版本迁移（低于此版本一律当 v1 处理）
const MIN_MIGRATABLE_VERSION := 1
const SAVE_DIR := "user://saves"
const SLOT_COUNT := 4
## 迁移后必须存在的数据块；缺任意一个都拒绝读取，不覆盖原文件
const REQUIRED_KEYS := ["calendar", "economy", "inventory", "soil", "buildings"]
## 单槽位允许的最大字节数（正常存档远小于此值，用于拒绝异常文件）
const MAX_SLOT_BYTES := 64 * 1024 * 1024

## 多个 day_started 在同一批量时间推进中触发时，只排入一次自动存档。
var _day_autosave_queued := false

## 稳定错误码（UI 按 code 分支，不解析中文文案）
const CODE_OK := "OK"
const CODE_INVALID_SLOT := "INVALID_SLOT"
const CODE_SLOT_EMPTY := "SLOT_EMPTY"
const CODE_READ_FAILED := "READ_FAILED"
const CODE_JSON_INVALID := "JSON_INVALID"
const CODE_SCHEMA_TOO_NEW := "SCHEMA_TOO_NEW"
const CODE_SCHEMA_TOO_OLD := "SCHEMA_TOO_OLD"
const CODE_REQUIRED_FIELD_MISSING := "REQUIRED_FIELD_MISSING"
const CODE_DATA_INVALID := "DATA_INVALID"
const CODE_MIGRATION_FAILED := "MIGRATION_FAILED"
const CODE_TEMP_WRITE_FAILED := "TEMP_WRITE_FAILED"
const CODE_TEMP_VERIFY_FAILED := "TEMP_VERIFY_FAILED"
const CODE_BACKUP_CREATE_FAILED := "BACKUP_CREATE_FAILED"
const CODE_BACKUP_VERIFY_FAILED := "BACKUP_VERIFY_FAILED"
const CODE_BACKUP_MISSING := "BACKUP_MISSING"
const CODE_BACKUP_CORRUPT := "BACKUP_CORRUPT"
const CODE_REPLACE_FAILED := "REPLACE_FAILED"
const CODE_FINAL_VERIFY_FAILED := "FINAL_VERIFY_FAILED"
const CODE_ROLLBACK_FAILED := "ROLLBACK_FAILED"

## 上一次 load_game 实际迁移自哪个版本（0 表示没有发生迁移），给 UI/日志用
var migrated_from: int = 0
## 单农场稳定标识：账号档案用它索引"我有哪些农场"，跨存档不改名
var farm_id: String = ""
## 故障注入：下一次写入/替换整体失败（保留 D2 起的旧语义，测试 M8 依赖它）
var fail_next_write: bool = false
## 故障注入：下一次备份复制失败（验证“备份失败绝不替换正式档”）
var fail_next_backup: bool = false
## 故障注入：下一次最终读回校验失败（验证回滚路径）
var fail_next_verify: bool = false


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SAVE_DIR))
	TimeManager.day_started.connect(_on_day_started)


func _on_day_started(_day_index: int) -> void:
	# DailyReportManager 会在 day_settled 冻结本日快照；延迟保存会包含 pending_jobs。
	if GameManager.world != null and GameManager.player != null and not _day_autosave_queued:
		_day_autosave_queued = true
		call_deferred("_save_day_autosave")


func _save_day_autosave() -> void:
	if not _day_autosave_queued:
		return
	_day_autosave_queued = false
	if GameManager.world != null and GameManager.player != null:
		save_game(0, true)


# ---------------------------------------------------------------- 结果与槽位校验
func _res(ok: bool, code: String, message: String, details: Dictionary = {}) -> Dictionary:
	return {"ok": ok, "code": code, "message": message, "details": details}


## 槽位范围唯一校验入口：0 <= slot < SLOT_COUNT
func _is_valid_slot(slot: int) -> bool:
	return slot >= 0 and slot < SLOT_COUNT


func slot_path(slot: int) -> String:
	# 非法槽位不拼接任何路径（调用方拿到空串，写入路径会先被 _is_valid_slot 拦住）
	if not _is_valid_slot(slot):
		return ""
	return "%s/slot_%d.json" % [SAVE_DIR, slot]


func backup_path(slot: int) -> String:
	if not _is_valid_slot(slot):
		return ""
	return slot_path(slot) + ".bak"


## 事务中间文件路径：与正式档同目录，避免跨卷 rename
func _temp_path(slot: int) -> String:
	return "%s.tmp" % slot_path(slot)


func _rollback_path(slot: int) -> String:
	return "%s.rollback" % slot_path(slot)


func has_save(slot: int) -> bool:
	if not _is_valid_slot(slot):
		return false
	return FileAccess.file_exists(slot_path(slot))


## 启动时该读哪个槽：显式请求优先；否则自动存档槽（0）有档就续上，没档才开新农场。
## 单独抽出来是为了能测——启动逻辑以前写死在 main._bootstrap 里，没有续档，
## 每次重进都开新档（安卓大退尤其明显）。
func startup_slot(preferred: int = -1) -> int:
	if _is_valid_slot(preferred):
		return preferred
	return 0 if has_save(0) else -1


# ---------------------------------------------------------------- 收集状态
## 收集全部可存档状态
func _collect(daily_report_override: Dictionary = {}) -> Dictionary:
	var player_pos := {"x": 0.0, "y": 0.0}
	if GameManager.player != null:
		# 在室内存档时记录进屋前的室外位置，读档后回到门口而不是室内的坐标
		var pos: Vector2 = GameManager.exterior_pos if GameManager.is_inside() else GameManager.player.position
		player_pos = {"x": pos.x, "y": pos.y}
	# Alderbrook v30：多地图身份。地图卸载不能丢「我在哪张图」，只存在 player 坐标里不够。
	var world_location := {
		"map_id": MapRouter.current_map if MapRouter != null else "central_farm",
		"x": float(player_pos["x"]),
		"y": float(player_pos["y"]),
		"last_entry_id": MapRouter.current_entry if MapRouter != null else "farm_spawn",
	}
	return {
		"version": SAVE_VERSION,
		"saved_at": Time.get_datetime_string_from_system(false, true),
		"farm_id": ensure_farm_id(),
		"calendar": TimeManager.serialize(),
		"weather": WeatherManager.serialize(),
		"economy": EconomyManager.serialize(),
		"inventory": InventoryManager.serialize(),
		"kitchen": KitchenManager.serialize(),
		"community_kitchen": CommunityKitchenManager.serialize(),
		# v1.35.0：炉边小馆（是否买下 / 橱窗六格 / 收银台待领 / 账本）
		"town_shop": TownShopManager.serialize(),
		"tavern": TavernManager.serialize(),
		"furniture": FurnitureManager.serialize(),
		# v1.56.0：旅店上门推销（今天聊过 / 卖过、累计件数与收入）
		"inn_pitch": InnPitchManager.serialize(),
		"recipe_books": RecipeBookManager.serialize(),
		# v1.40.0：蜂业地基（蜂箱等级/健康/花蜜/积压/最近结算与收获时间）
		"beekeeping": BeekeepingManager.serialize(),
		# v1.43.0：全局物流（在途/等待/历史单、已购载具、累计流水）
		"logistics": LogisticsManager.serialize(),
		# 村镇节庆：按年份记交了什么、发没发回礼；老档没有这块就是"今年还没赶上"
		"festivals": FestivalManager.serialize(),
		"orchard": OrchardManager.serialize(),
		# v1.47.0：葡萄园（每格一株 + 架面 + 栽种日 + 已采次数）
		"vineyard": VineyardManager.serialize(),
		# v1.49.0：酿酒棚（压榨进度 + 三个发酵罐）
		"winery": WineryManager.serialize(),
		"breeding": BreedingManager.serialize(),
		# P1：土地产权 / Parcel 用途 / Estate / 交易流水（旧档缺省时全部未购买）
		"land": LandService.serialize(),
		# 产业设施（木材场/采石场/采铁场）：站点、等级、现场库存、累计日进度
		"industry": IndustryManager.serialize(),
		# 精力：干活成本与吃饭收益，缺省时按满精力给（老档不吃亏）
		"vitality": VitalityManager.serialize(),
		"animals": AnimalManager.serialize(),
		# P4：牲畜市场当日库存与在途运输订单
		"livestock_trade": LivestockTradeService.serialize(),
		# P5：待宰队列与当日处理额度
		"slaughter": SlaughterService.serialize(),
		# P7：鱼塘账本（水量/水质/鱼群批次/特殊鱼）
		"aquaculture": PondManager.serialize(),
		# D23：农场经营统计 / 历程 / 真实游玩时长（档案页数据源，均为单农场口径）
		"statistics": FarmStatisticsService.serialize(),
		"milestones": MilestoneLedger.serialize(),
		"play_session": PlaySessionTracker.serialize(),
		"regions": RegionManager.serialize(),
		"forage": ForageManager.serialize(),
		# v1.34.0：南境荒野区块世界的清理格与探索记录（视觉 Chunk 可卸载，数据不丢）
		"stream_world": StreamWorldState.serialize(),
		"soil": SoilManager.serialize(),
		"buildings": BuildingManager.serialize(),
		# P6/P8：水网账本、泵/箱/阀状态与设施建设操作幂等窗口
		"water": WaterNetwork.serialize(),
		"facility_operations": FacilityBuildService.serialize(),
		# D6：房间生活状态（壁炉 / 摆设家具 / 外观）
		"room_state": RoomStateManager.serialize(),
		# D22：衣柜装备（衣服 / 手套 / 鞋子，各槽一件）
		"equipment": EquipmentManager.serialize(),
		# D7：NPC 关系 / 已完成对话 / 事件标记 / 委托状态
		"npcs": NpcManager.serialize(),
		# D8：农场日记（重要事件 + 每日汇总）/ 图鉴发现 / 研究进度
		"journal": JournalManager.serialize(),
		"codex": CodexManager.serialize(),
		"research": ResearchManager.serialize(),
		# D9：宠物实例（亲密度 / 饥饿表现 / 冷却 / 当日次数 / 行为）
		"pets": PetManager.serialize(),
		# D10：商店库存 / 收购订单 / 交易日志（资金与报价仍只在 economy 块）
		"market": MarketManager.serialize(),
		"households": HouseholdManager.serialize(),
		# D11：室内环境（灯具开关 / 住宅扩建等级）；季节与天气仍只在 calendar / weather 块
		"environment": InteriorEnvironment.serialize(),
		# D12：施工订单（备料/施工中/已完成）+ 工坊加工队列与待领取成品
		"construction": ConstructionManager.serialize(),
		# 工坊阶段（W0–W4）：只有等级这一份权威状态，施工记录仍由 construction 块保存
		"workshop": WorkshopManager.serialize(),
		"crafting": CraftingManager.serialize(),
		# P3：加工设施生产队列（磨坊垂直切片）
		"production": ProductionManager.serialize(),
		# D16：野外树石的已清理格子（捡走的石头、清掉的树不会重新长出来）
		"world_objects": WorldObjectManager.serialize(),
		# D18：工具耐久 / 水壶水量 / 快捷栏种子引用与当前选择（唯一权威状态在各自服务里）
		"tool_states": ToolStateService.serialize(),
		"hotbar": HotbarService.serialize(),
		# DR-17：最近五份日报、已读状态与可恢复的结算快照队列。
		"daily_reports": daily_report_override.duplicate(true) if not daily_report_override.is_empty() else DailyReportManager.serialize(),
		# 容器数据块（D3）：数量与旧 inventory 块一致，额外记录来源/品质元信息、预留与产出批次
		"containers": InventoryManager.serialize_containers(),
		"batches": {},
		"player": player_pos,
		"world_location": world_location,
		"touch_mode": GameManager.touch_mode,
	}


# ---------------------------------------------------------------- 迁移（纯函数）
## 把任意旧版本存档迁移到当前版本；不修改入参，重复调用结果一致（幂等）
func migrate(data: Dictionary) -> Dictionary:
	var out: Dictionary = data.duplicate(true)
	var v := int(out.get("version", 0))
	if v < MIN_MIGRATABLE_VERSION:
		# 没有版本号的老档按 v1 处理
		v = MIN_MIGRATABLE_VERSION
		out["version"] = v
	while v < SAVE_VERSION:
		out = _migrate_step(out, v)
		v += 1
	out["version"] = SAVE_VERSION
	return out


## v2 → v3：补 room_state 块（壁炉/家具/外观）。老档一律从“炉子熄着、屋里没有摆放家具、穿工装”开始。
func _migrate_2_to_3(data: Dictionary) -> Dictionary:
	var out: Dictionary = data.duplicate(true)
	if not out.has("room_state"):
		out["room_state"] = {"outfit": "work_clothes", "outfit_index": 0, "rooms": {}}
	out["version"] = 3
	return out


## v3 → v4：补 npcs 块（关系 / 已完成对话 / 事件标记 / 委托）。老档一律从「刚认识、没做过任何事」开始。
func _migrate_3_to_4(data: Dictionary) -> Dictionary:
	var out: Dictionary = data.duplicate(true)
	if not out.has("npcs"):
		out["npcs"] = {"version": 1, "npcs": {}, "quests": {}}
	out["version"] = 4
	return out


## v4 → v5：补 journal / codex / research 三块。老档一律从「没有日记、没有发现记录、没做过研究」开始，
## 不补造历史发现（D8 规格 §7：旧档没有数据时初始化为空）。
func _migrate_4_to_5(data: Dictionary) -> Dictionary:
	var out: Dictionary = data.duplicate(true)
	if not out.has("journal"):
		out["journal"] = {"version": 1, "seq": 0, "events": [], "daily": {}}
	if not out.has("codex"):
		out["codex"] = {"version": 1, "discovered": {}}
	if not out.has("research"):
		out["research"] = {"version": 1, "done": {}, "flags": {}}
	out["version"] = 5
	return out


## v5 → v6：补 pets 块。老档一律从「刚认识、吃饱、没互动过」开始，不补造互动记录。
func _migrate_5_to_6(data: Dictionary) -> Dictionary:
	var out: Dictionary = data.duplicate(true)
	if not out.has("pets"):
		out["pets"] = {"version": 1, "pets": {}}
	out["version"] = 6
	return out


## v6 → v7：补 market 块（商店库存 / 收购订单 / 交易日志）。老档一律按「今天刚补过货、没接任何订单」开始。
func _migrate_6_to_7(data: Dictionary) -> Dictionary:
	var out: Dictionary = data.duplicate(true)
	if not out.has("market"):
		out["market"] = {"version": 1, "stock": {}, "orders": {}, "log": [], "tx_seq": 0}
	out["version"] = 7
	return out


## v10 → v11：补工具状态与快捷栏块。真正数值由 ToolStateService / HotbarService 的
## deserialize 给默认值（核心工具满耐久、水壶满水、背包种子生成默认快捷栏），此处只保证块存在。
func _migrate_10_to_11(data: Dictionary) -> Dictionary:
	var out: Dictionary = data.duplicate(true)
	if not out.has("tool_states"):
		out["tool_states"] = {}
	if not out.has("hotbar"):
		out["hotbar"] = {}
	return out


## v9 → v10：补 world_objects 块（已清理的树石格子）。老档按「地图还是原样」初始化。
func _migrate_9_to_10(data: Dictionary) -> Dictionary:
	var out: Dictionary = data.duplicate(true)
	if not out.has("world_objects"):
		out["world_objects"] = {"cleared": []}
	out["version"] = 10
	return out


## v8 → v9：补 construction / crafting 块。老档按「没有在建工程、没有加工任务」初始化，
## 已经扩建过农舍的老档由 ConstructionManager.reconcile() 补记完工。
func _migrate_8_to_9(data: Dictionary) -> Dictionary:
	var out: Dictionary = data.duplicate(true)
	if not out.has("construction"):
		out["construction"] = {"orders": {}, "completed": {}, "refunds": [], "seq": 0}
	if not out.has("crafting"):
		out["crafting"] = {"tasks": [], "outputs": [], "seq": 0}
	out["version"] = 9
	return out


## v7 → v8：补 environment 块（灯具开关 / 扩建等级）。老档按「灯全亮、未扩建」初始化。
func _migrate_7_to_8(data: Dictionary) -> Dictionary:
	var out: Dictionary = data.duplicate(true)
	if not out.has("environment"):
		out["environment"] = {"version": 1, "lights": {}, "house_level": 0}
	out["version"] = 8
	return out


func _migrate_step(data: Dictionary, from_version: int) -> Dictionary:
	var out: Dictionary = data.duplicate(true)
	match from_version:
		1:
			out = _migrate_1_to_2(out)
		2:
			out = _migrate_2_to_3(out)
		3:
			out = _migrate_3_to_4(out)
		4:
			out = _migrate_4_to_5(out)
		5:
			out = _migrate_5_to_6(out)
		6:
			out = _migrate_6_to_7(out)
		7:
			out = _migrate_7_to_8(out)
		8:
			out = _migrate_8_to_9(out)
		9:
			out = _migrate_9_to_10(out)
		10:
			out = _migrate_10_to_11(out)
		11:
			out = _migrate_11_to_12(out)
		12:
			out = _migrate_12_to_13(out)
		13:
			out = _migrate_13_to_14(out)
		14:
			out = _migrate_14_to_15(out)
		15:
			out = _migrate_15_to_16(out)
		16:
			out = _migrate_16_to_17(out)
		17:
			out = _migrate_17_to_18(out)
		18:
			out = _migrate_18_to_19(out)
		19:
			out = _migrate_19_to_20(out)
		20:
			out = _migrate_20_to_21(out)
		21:
			out = _migrate_21_to_22(out)
		22:
			out = _migrate_22_to_23(out)
		23:
			out = _migrate_23_to_24(out)
		24:
			out = _migrate_24_to_25(out)
		25:
			out = _migrate_25_to_26(out)
		26:
			out = _migrate_26_to_27(out)
		27:
			out = _migrate_27_to_28(out)
		28:
			out = _migrate_28_to_29(out)
		29:
			out = _migrate_29_to_30(out)
		30:
			out = _migrate_30_to_31(out)
		31:
			out = _migrate_31_to_32(out)
		32:
			out = _migrate_32_to_33(out)
	return out


## v27 → v28：补厨房大型扩展的六个存档块（厨房扩建 / 设施实例 / 生产任务 / 果园植株 / 烹饪熟练度 / 家庭用餐史）。
## 老档一律从「厨房没扩建、没有设施实例、没有果园」开始，不补造历史，也不改写旧的 kitchen 块
## （旧的 counter/stove 单槽任务继续由 KitchenManager 读，读档时不迁移位置）。
func _migrate_27_to_28(data: Dictionary) -> Dictionary:
	var out: Dictionary = data.duplicate(true)
	if not out.has("kitchen_expansion") or typeof(out.get("kitchen_expansion")) != TYPE_DICTIONARY:
		out["kitchen_expansion"] = {"version": 1, "level": 0, "size": [12, 8], "purchased_day": 0}
	if not out.has("kitchen_facilities") or typeof(out.get("kitchen_facilities")) != TYPE_DICTIONARY:
		out["kitchen_facilities"] = {"version": 1, "instances": []}
	if not out.has("production_jobs") or typeof(out.get("production_jobs")) != TYPE_DICTIONARY:
		out["production_jobs"] = {"version": 1, "jobs": []}
	if not out.has("orchard_plants") or typeof(out.get("orchard_plants")) != TYPE_DICTIONARY:
		out["orchard_plants"] = {"version": 1, "plants": {}}
	if not out.has("kitchen_skill") or typeof(out.get("kitchen_skill")) != TYPE_DICTIONARY:
		out["kitchen_skill"] = {"version": 1, "level": 1, "exp": 0, "recipes": {}}
	if not out.has("family_meal_history") or typeof(out.get("family_meal_history")) != TYPE_ARRAY:
		out["family_meal_history"] = []
	out["version"] = 28
	return out


## 存档里的数字字段可能是字符串（手改档、早期版本写坏）：只认数字，其他一律给默认值
func _safe_int(v: Variant, fallback: int = 0) -> int:
	match typeof(v):
		TYPE_INT, TYPE_FLOAT:
			return int(v)
		TYPE_STRING, TYPE_STRING_NAME:
			var t := String(v).strip_edges()
			return int(t) if t.is_valid_int() else fallback
	return fallback


## v28 → v29：装修模式与精力定型。
## 1) 补 vitality 块（v1.10.0 起写，但 v28 号段里有些档没有，读档一律按满精力给，不吃亏）
## 2) 家具补 rot（v27 老档只有 cell；默认横放 0，不然读进来会变成"竖着的床"）
## 3) 土壤 harvest_round 归一到 [0, 上限]，旧档没有 hr 字段时按 0（第一轮）
## 4) 任务状态归一：未知 state 落回 AVAILABLE，非法时间戳落回 -1；已从数据里删掉的旧任务 id
##    不静默丢弃，原样保留（进度还在，只是不再触发对话），避免"读档掉任务"
## 5) industry 块缺失时补空账本
## v29 → v30：补 world_location（多地图身份）。老档一律回中央农场，
## 旧坐标在农场有效范围内就保留，越界（或坏数据）落到安全出生点。
## 幂等：已有 world_location 的老档只补版本号，不改坐标。
func _migrate_29_to_30(data: Dictionary) -> Dictionary:
	var out: Dictionary = data.duplicate(true)
	var wl: Variant = out.get("world_location", null)
	if typeof(wl) != TYPE_DICTIONARY:
		var p: Variant = out.get("player", {})
		var px := 0.0
		var py := 0.0
		if typeof(p) == TYPE_DICTIONARY:
			px = float((p as Dictionary).get("x", 0.0))
			py = float((p as Dictionary).get("y", 0.0))
		var cell := Vector2i(int(floor(px / 32.0)), int(floor(py / 32.0)))
		if cell.x < 0 or cell.y < 0 or cell.x >= 80 or cell.y >= 60:
			var sp := WorldManager.SPAWN_CELL
			px = float(sp.x * 32 + 16)
			py = float(sp.y * 32 + 16)
		out["world_location"] = {
			"map_id": "central_farm",
			"x": px,
			"y": py,
			"last_entry_id": "farm_spawn",
		}
	out["version"] = 30
	return out


## v30 → v31：货币统一为「金」。旧版 1 榆叶 = 1 金、1 榆冠 = 100 金，金额数值不缩放；
## 只把 economy 元数据从 ALF/ACR 归一为 GOLD，历史流水键 delta_alf 保留兼容日报读取。
## v31 → v32：补空的蜂业块。旧档不白送蜂箱、不补造花蜜/统计。
func _migrate_31_to_32(data: Dictionary) -> Dictionary:
	var out: Dictionary = data.duplicate(true)
	if not out.has("beekeeping") or typeof(out.get("beekeeping")) != TYPE_DICTIONARY:
		out["beekeeping"] = {"version": 1, "hives": {}, "stats": {"harvests": 0, "cycles": 0, "harvested": {}}}
	else:
		var b: Dictionary = (out["beekeeping"] as Dictionary).duplicate(true)
		if not b.has("hives") or typeof(b.get("hives")) != TYPE_DICTIONARY:
			b["hives"] = {}
		if not b.has("stats") or typeof(b.get("stats")) != TYPE_DICTIONARY:
			b["stats"] = {"harvests": 0, "cycles": 0, "harvested": {}}
		b["version"] = 1
		out["beekeeping"] = b
	out["version"] = 32
	return out


## v32 → v33：补空的物流块。旧档一律「没有任何载具、没有在途单」，不补造历史、不白送手推车。
func _migrate_32_to_33(data: Dictionary) -> Dictionary:
	var out: Dictionary = data.duplicate(true)
	if not out.has("logistics") or typeof(out.get("logistics")) != TYPE_DICTIONARY:
		out["logistics"] = {"version": 1, "orders": [], "history": [], "vehicles": {},
			"stats": {"dispatched": 0, "arrived": 0, "returned": 0, "cancelled": 0,
				"units_moved": 0, "fees_paid": 0, "fees_refunded": 0}, "seq": 0}
	out["version"] = 33
	return out


func _migrate_30_to_31(data: Dictionary) -> Dictionary:
	var out: Dictionary = data.duplicate(true)
	var eco: Variant = out.get("economy", {})
	var e: Dictionary = (eco as Dictionary).duplicate(true) if typeof(eco) == TYPE_DICTIONARY else {}
	e["money"] = maxi(int(e.get("money", EconomyManager.START_MONEY)), 0)
	e["currency"] = EconomyManager.CURRENCY_CODE
	e["currency_name"] = EconomyManager.CURRENCY_NAME
	e["legacy_alf_to_gold"] = EconomyManager.LEGACY_ALF_TO_GOLD
	e["legacy_acr_to_gold"] = EconomyManager.LEGACY_ACR_TO_GOLD
	e["legacy_migrated"] = true
	e.erase("alf_per_acr")
	e.erase("legacy_coin_to_alf")
	out["economy"] = e
	out["version"] = 31
	return out


func _migrate_28_to_29(data: Dictionary) -> Dictionary:
	var out: Dictionary = data.duplicate(true)
	if typeof(out.get("vitality", null)) != TYPE_DICTIONARY:
		out["vitality"] = {"energy": 100.0, "max_bonus": 0, "ate_today": {}, "last_reset_day": -1}
	if typeof(out.get("industry", null)) != TYPE_DICTIONARY:
		out["industry"] = {"version": 1, "sites": {}}
	# 家具：补 rot，cell 必须是两个整数（老档里出现过 "4,5" 字符串，读出来会是 (4,0)）
	var rs: Variant = out.get("room_state", {})
	if typeof(rs) == TYPE_DICTIONARY:
		var rooms: Variant = (rs as Dictionary).get("rooms", {})
		if typeof(rooms) == TYPE_DICTIONARY:
			for rid in (rooms as Dictionary).keys():
				var st: Variant = (rooms as Dictionary)[rid]
				if typeof(st) != TYPE_DICTIONARY:
					continue
				var fs: Variant = (st as Dictionary).get("furniture", [])
				if typeof(fs) != TYPE_ARRAY:
					(st as Dictionary)["furniture"] = []
					continue
				var fixed: Array = []
				for raw in (fs as Array):
					if typeof(raw) != TYPE_DICTIONARY:
						continue
					var e: Dictionary = (raw as Dictionary).duplicate(true)
					e["rot"] = int(e.get("rot", 0)) % 2
					var c: Variant = e.get("cell", [0, 0])
					if typeof(c) == TYPE_ARRAY and (c as Array).size() >= 2:
						e["cell"] = [int((c as Array)[0]), int((c as Array)[1])]
					else:
						continue   # 坐标坏掉的家具直接丢，别在屋里留一个点不到的幽灵
					fixed.append(e)
				(st as Dictionary)["furniture"] = fixed
	# 土壤轮次：soil.cells 是数组，每项 {c:[x,y], hr:n}
	var soil: Variant = out.get("soil", {})
	if typeof(soil) == TYPE_DICTIONARY:
		var cells: Variant = (soil as Dictionary).get("cells", [])
		if typeof(cells) == TYPE_ARRAY:
			for cell in (cells as Array):
				if typeof(cell) != TYPE_DICTIONARY:
					continue
				var hr := int((cell as Dictionary).get("hr", 0))
				(cell as Dictionary)["hr"] = clampi(hr, 0, 99)
	# 任务状态
	var npcs: Variant = out.get("npcs", {})
	if typeof(npcs) == TYPE_DICTIONARY:
		var qs: Variant = (npcs as Dictionary).get("quests", {})
		if typeof(qs) == TYPE_DICTIONARY:
			var valid := ["AVAILABLE", "ACCEPTED", "IN_PROGRESS", "COMPLETED", "EXPIRED", "CANCELLED"]
			for qid in (qs as Dictionary).keys():
				var q: Variant = (qs as Dictionary)[qid]
				if typeof(q) != TYPE_DICTIONARY:
					(qs as Dictionary)[qid] = {"state": "AVAILABLE", "accepted_at": -1,
						"completed_at": -1, "baseline": {}}
					continue
				var st_s := str((q as Dictionary).get("state", "AVAILABLE"))
				if not valid.has(st_s):
					(q as Dictionary)["state"] = "AVAILABLE"
				(q as Dictionary)["accepted_at"] = _safe_int((q as Dictionary).get("accepted_at", -1), -1)
				(q as Dictionary)["completed_at"] = _safe_int((q as Dictionary).get("completed_at", -1), -1)
				if typeof((q as Dictionary).get("baseline", null)) != TYPE_DICTIONARY:
					(q as Dictionary)["baseline"] = {}
	out["version"] = 29
	return out


## v24 → v25：补 aquaculture 块（P7 鱼塘）。老档没有鱼塘，空账本即可。
func _migrate_24_to_25(data: Dictionary) -> Dictionary:
	var out: Dictionary = data.duplicate(true)
	if not out.has("aquaculture") or typeof(out.get("aquaculture")) != TYPE_DICTIONARY:
		out["aquaculture"] = {"version": 1, "ponds": {}}
	out["version"] = 25
	return out


## v25 → v26：补档案页三块（统计 / 历程 / 游玩时长）。老档没有历史账本，
## 一律从空开始并标记统计起点，不用当前库存反推"你收过多少菜"。
func _migrate_25_to_26(data: Dictionary) -> Dictionary:
	var out: Dictionary = data.duplicate(true)
	if not out.has("statistics") or typeof(out.get("statistics")) != TYPE_DICTIONARY:
		out["statistics"] = {"version": 1, "counters": {}, "money": {}, "since_version": "1.1.0"}
	if not out.has("milestones") or typeof(out.get("milestones")) != TYPE_DICTIONARY:
		out["milestones"] = {"version": 1, "entries": {}}
	if not out.has("play_session") or typeof(out.get("play_session")) != TYPE_DICTIONARY:
		out["play_session"] = {"version": 1, "has_record": false}
	out["version"] = 26
	return out


## v26 → v27：补回默认建筑（农舍 / 仓库 / 种子商店）。
## v1.3.2 的演示存档生成器先 force_place 了畜舍，spawn_all 里"只有空档才铺默认建筑"
## 的判断因此没命中，整档没有这三栋：进不了屋、开不了仓库、买不了种子。
## 这里只补缺的那几栋，玩家已有的建筑一律不动；坐标取 buildings.json 的 default_cell，
## 与开新档落位完全一致。
func _migrate_26_to_27(data: Dictionary) -> Dictionary:
	var out: Dictionary = data.duplicate(true)
	var raw_buildings: Variant = out.get("buildings", {})
	var buildings: Dictionary = raw_buildings if raw_buildings is Dictionary else {}
	var raw_instances: Variant = buildings.get("instances", null)
	var inst_list: Array = raw_instances if raw_instances is Array else []
	var raw_placements: Variant = buildings.get("placements", null)
	var p_list: Array = raw_placements if raw_placements is Array else []
	var have: Dictionary = {}
	for raw in inst_list:
		if typeof(raw) == TYPE_DICTIONARY:
			have[String((raw as Dictionary).get("definition_id", ""))] = true
	for raw in p_list:
		if typeof(raw) == TYPE_DICTIONARY:
			have[String((raw as Dictionary).get("id", ""))] = true
	var seq := int(buildings.get("next_instance_seq", 1))
	for raw_seed in default_building_seeds():
		var seed: Dictionary = raw_seed
		var def_id := String(seed.get("id", ""))
		if def_id == "" or have.has(def_id):
			continue
		var cell: Array = seed.get("cell", [0, 0])
		var iid := "bldg_%s" % def_id
		var inst := {
			"instance_id": iid,
			"definition_id": def_id,
			"definition_version": 1,
			"cell": [int(cell[0]), int(cell[1])],
			"orientation": 0,
			"state": "active",
			"configuration": {},
			"created_world_minutes": 0,
			"last_changed_world_minutes": 0,
		}
		inst_list.append(inst)
		# placements 是兼容投影（旧工具读它），漏了会让旧代码以为房子不存在
		var legacy: Dictionary = inst.duplicate(true)
		legacy["id"] = def_id
		p_list.append(legacy)
		have[def_id] = true
		seq = maxi(seq + 1, 1)
	buildings["instances"] = inst_list
	buildings["placements"] = p_list
	buildings["next_instance_seq"] = seq
	out["buildings"] = buildings
	out["version"] = 27
	return out


## 默认建筑种子（id + 落位）：直接读 data/buildings.json 的 default_cell，
## 免得迁移里再写一份坐标、以后改布局两边不一致。
static func default_building_seeds() -> Array:
	var out: Array = []
	if not FileAccess.file_exists("res://data/buildings.json"):
		return out
	var f := FileAccess.open("res://data/buildings.json", FileAccess.READ)
	if f == null:
		return out
	var text := f.get_as_text()
	f.close()
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Array):
		return out
	for raw in parsed:
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		var d: Dictionary = raw
		if not bool(d.get("default_enabled", true)):
			continue
		if not d.has("default_cell"):
			continue
		out.append({"id": String(d.get("id", "")), "cell": d.get("default_cell", [0, 0])})
	return out


## v23 → v24：土壤加有机质与 pH（P4h）。老档没有这两个数，按土类基准回填，
## 不能让旧档一进门就背着"盐碱地"或者"酸土"的惩罚。
func _migrate_23_to_24(data: Dictionary) -> Dictionary:
	var out: Dictionary = data.duplicate(true)
	var soil: Dictionary = out.get("soil", {})
	if typeof(soil) != TYPE_DICTIONARY:
		soil = {"cells": []}
	var rows: Array = soil.get("cells", [])
	if typeof(rows) != TYPE_ARRAY:
		rows = []
	for raw in rows:
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		var e: Dictionary = raw
		if not e.has("om"):
			e["om"] = 30.0
		if not e.has("ph"):
			e["ph"] = 6.5
	soil["cells"] = rows
	out["soil"] = soil
	out["version"] = 24
	return out


## v14 → v15：补 workshop 块（工坊阶段 W0–W4）。老档按「工坊还在 W0」初始化；
## 如果老档已经完成了升级工程，ConstructionManager.reconcile() 会把等级补上来，不重置。
func _migrate_14_to_15(data: Dictionary) -> Dictionary:
	var out: Dictionary = data.duplicate(true)
	if not out.has("workshop"):
		out["workshop"] = {"version": 1, "level": 0}
	out["version"] = 15
	return out


## v16 → v17：加工块升级到 v2，补输出槽 buffers（老档输出槽为空，不动队列与库存）
func _migrate_16_to_17(data: Dictionary) -> Dictionary:
	var out: Dictionary = data.duplicate(true)
	var prod: Variant = out.get("production", {})
	if not (prod is Dictionary):
		prod = {"version": 1, "queues": {}, "recent": [], "seq": 0, "tx": {}}
	var p: Dictionary = prod
	if not p.has("buffers"):
		p["buffers"] = {}
	p["version"] = 2
	out["production"] = p
	out["version"] = 17
	return out


## v20 → v21：新增探索区域与野外采集点。旧档从“只发现农场”开始。
func _migrate_20_to_21(data: Dictionary) -> Dictionary:
	var out: Dictionary = data.duplicate(true)
	if not out.has("regions"):
		out["regions"] = {"version": 1, "discovered": {"farm": true}}
	if not out.has("forage"):
		out["forage"] = {"version": 1, "picked_day": {}}
	if not out.has("stream_world"):
		out["stream_world"] = {"version": 1, "cleared": [], "visited": []}
	out["version"] = 21
	return out


## v21 → v22：新增衣柜装备块。老档按「什么都没穿」开始，不补造衣物。
func _migrate_21_to_22(data: Dictionary) -> Dictionary:
	var out: Dictionary = data.duplicate(true)
	if not out.has("equipment"):
		out["equipment"] = {"version": 1, "equipped": {"body": "", "hands": "", "feet": ""}, "wear_seq": 0}
	out["version"] = 22
	return out


## v22 → v23：装备块加耐久（wear）与帽子槽。老档按「全新未磨损」开始。
func _migrate_22_to_23(data: Dictionary) -> Dictionary:
	var out: Dictionary = data.duplicate(true)
	var eq: Dictionary = out.get("equipment", {})
	if typeof(eq) != TYPE_DICTIONARY:
		eq = {}
	if not eq.has("equipped"):
		eq["equipped"] = {}
	for slot in ["head", "body", "hands", "feet"]:
		if not (eq["equipped"] as Dictionary).has(slot):
			(eq["equipped"] as Dictionary)[slot] = ""
	if not eq.has("wear") or typeof(eq["wear"]) != TYPE_DICTIONARY:
		eq["wear"] = {"head": 0, "body": 0, "hands": 0, "feet": 0}
	else:
		for slot in ["head", "body", "hands", "feet"]:
			if not (eq["wear"] as Dictionary).has(slot):
				(eq["wear"] as Dictionary)[slot] = 0
	eq["version"] = 2
	out["equipment"] = eq
	out["version"] = 23
	return out


## v19 → v20：新增畜栏块。旧档按空畜栏开始，不补造动物。
func _migrate_19_to_20(data: Dictionary) -> Dictionary:
	var out: Dictionary = data.duplicate(true)
	if not out.has("animals"):
		out["animals"] = {"version": 1, "next_id": 1, "animals": []}
	out["version"] = 20
	return out


## v18 → v19：新增育种谱系块。旧档只生成当前作物的原种，不伪造已育成品种。
func _migrate_18_to_19(data: Dictionary) -> Dictionary:
	var out: Dictionary = data.duplicate(true)
	if not out.has("breeding"):
		out["breeding"] = BreedingManager.base_serialize()
	out["version"] = 19
	return out


## v17 → v18：新增日报数据块。旧档不补造历史日报，只把水位设为当前已结束日。
func _migrate_17_to_18(data: Dictionary) -> Dictionary:
	var out: Dictionary = data.duplicate(true)
	if not out.has("daily_reports"):
		var calendar: Dictionary = out.get("calendar", {}) if out.get("calendar", {}) is Dictionary else {}
		var current_day := int(calendar.get("day_index", 0))
		out["daily_reports"] = {
			"storage_version": 1,
			"last_generated_day_index": maxi(current_day - 1, -1),
			"reports": [],
			"pending_jobs": [],
		}
	out["version"] = 18
	return out


## v15 → v16：补 production 块（加工设施生产队列）。老档按「所有设施空闲、无历史产出」初始化，
## 旧库存与批次一律不动；已完成但仍在面板展示的 recent 允许为空。
func _migrate_15_to_16(data: Dictionary) -> Dictionary:
	var out: Dictionary = data.duplicate(true)
	if not out.has("production"):
		out["production"] = {"version": 1, "queues": {}, "recent": [], "seq": 0, "tx": {}}
	out["version"] = 16
	return out


## v11 → v12：补 water / facility_operations。老档没有水网状态时按空账本初始化；
## 已建设施由 BuildingManager 的 instances 恢复，水网随后 sync 并接管设备状态。
func _migrate_11_to_12(data: Dictionary) -> Dictionary:
	var out: Dictionary = data.duplicate(true)
	if not out.has("water"):
		out["water"] = {"schema_version": 1, "tanks": {}, "pump_sources": {}}
	if not out.has("facility_operations"):
		out["facility_operations"] = {"schema_version": 1, "op_seq": 0, "operations": {}, "demolished": {}}
	out["version"] = 12
	return out


## v13 → v14：补 households 块。老档没有居民家庭时给空块，由 HouseholdManager 按配置初始化；
## 不在迁移函数里凭空给家庭发钱，初始公账与预算在运行时按 households.json 建立。
func _migrate_13_to_14(data: Dictionary) -> Dictionary:
	var out: Dictionary = data.duplicate(true)
	if not out.has("households"):
		out["households"] = {"version": 1, "village_fund": 0, "households": {}}
	out["version"] = 14
	return out


## v12 → v13：货币语义改为整数 ALF。历史旧币金额按 1:1 保留，旧金额数值不缩放；
## 只补货币元数据与空流水，避免静默改变购买力。
func _migrate_12_to_13(data: Dictionary) -> Dictionary:
	var out: Dictionary = data.duplicate(true)
	var eco: Dictionary = out.get("economy", {})
	eco = eco.duplicate(true)
	eco["money"] = maxi(int(eco.get("money", EconomyManager.START_MONEY)), 0)
	eco["currency"] = "ALF"
	eco["alf_per_acr"] = 100
	eco["legacy_coin_to_alf"] = 1
	eco["legacy_migrated"] = true
	if not eco.has("ledger"):
		eco["ledger"] = []
	if not eco.has("ledger_seq"):
		eco["ledger_seq"] = 0
	if not eco.has("tx_cache"):
		eco["tx_cache"] = {}
	if not eco.has("tx_order"):
		eco["tx_order"] = []
	out["economy"] = eco
	out["version"] = 13
	return out


## v1 → v2：时间系统改为统一累计世界分钟，补上 calendar.world_minutes_total；
## 同时补齐容器/批次占位块。已存在的字段一律不覆盖，保证重复迁移不变。
func _migrate_1_to_2(data: Dictionary) -> Dictionary:
	var out: Dictionary = data.duplicate(true)
	var cal: Dictionary = out.get("calendar", {})
	cal = cal.duplicate(true)
	if not cal.has("world_minutes_total"):
		var day_index := int(cal.get("day_index", 0))
		var total := int(cal.get("total_minutes", TimeManager.START_CLOCK))
		cal["world_minutes_total"] = day_index * TimeManager.MINUTES_PER_DAY + total
	out["calendar"] = cal
	if not out.has("containers"):
		out["containers"] = {}
	if not out.has("batches"):
		out["batches"] = {}
	if not out.has("weather"):
		out["weather"] = {}
	if not out.has("kitchen"):
		out["kitchen"] = {}
	if not out.has("community_kitchen"):
		out["community_kitchen"] = {}
	out["version"] = 2
	return out


# ---------------------------------------------------------------- 安全写入
## 删除槽位：存档、备份与事务中间文件一起清理；不触碰设置文件
func delete_slot(slot: int) -> Dictionary:
	if not _is_valid_slot(slot):
		return _res(false, CODE_INVALID_SLOT, "存档槽位不合法（%d）" % slot, {"slot": slot})
	var path := slot_path(slot)
	if not FileAccess.file_exists(path):
		return _res(false, CODE_SLOT_EMPTY, "该槽位没有存档", {"slot": slot})
	_remove(path)
	_remove(backup_path(slot))
	_remove(_temp_path(slot))
	_remove(_rollback_path(slot))
	deleted.emit(slot)
	return _res(true, CODE_OK, "已删除存档 %s" % _slot_name(slot), {"slot": slot})


func save_game(slot: int, silent: bool = false) -> Dictionary:
	if not _is_valid_slot(slot):
		return _res(false, CODE_INVALID_SLOT, "存档槽位不合法（%d）" % slot, {"slot": slot})
	var result := _write_slot(slot, _collect(), silent)
	if slot == 0 and bool(result.get("ok", false)):
		_day_autosave_queued = false
	if bool(result.get("ok", false)):
		# 存档成功后才登记账号档案，写盘失败不会留下幽灵农场
		PlayerProfileStore.register_farm_save(ensure_farm_id(), "河谷农场", int(TimeManager.day_index))
		PlayerProfileStore.save_now()
	return result


## 农场标识：首次生成后跟随存档走；没有存档时也稳定（同一进程内不变）。
func ensure_farm_id() -> String:
	if farm_id == "":
		farm_id = "farm_%d" % int(Time.get_unix_time_from_system())
	return farm_id


## 日报事务专用：将候选日报历史与待处理队列写入自动存档槽。
## 只有原子写入成功，DailyReportManager 才会推进内存水位并移除待处理任务。
func save_daily_report_payload(payload: Dictionary) -> Dictionary:
	for key in ["storage_version", "last_generated_day_index", "reports", "pending_jobs"]:
		if not payload.has(key):
			return _res(false, CODE_DATA_INVALID, "日报存档块缺少字段：%s" % key, {"key": key})
	if not payload.reports is Array or not payload.pending_jobs is Array:
		return _res(false, CODE_DATA_INVALID, "日报存档块结构无效")
	var data := _collect(payload)
	var result := _write_slot(0, data, true)
	if bool(result.get("ok", false)):
		_day_autosave_queued = false
	return result


## 供导入/迁移使用：把已解码校验的数据写到指定槽位（保留事务备份与回滚）
func write_save_data(slot: int, data: Dictionary, silent: bool = true) -> Dictionary:
	var v := validate_save_data(data)
	if not v.get("ok", false):
		return v
	var copy: Dictionary = data.duplicate(true)
	copy["version"] = SAVE_VERSION
	return _write_slot(slot, copy, silent)


## 校验后的安全写入；失败不会留下半截文件，也不会破坏原存档
func _write_slot(slot: int, data: Dictionary, silent: bool, skip_backup: bool = false) -> Dictionary:
	if not _is_valid_slot(slot):
		return _res(false, CODE_INVALID_SLOT, "存档槽位不合法（%d）" % slot, {"slot": slot})
	if fail_next_write:
		fail_next_write = false
		return _res(false, CODE_TEMP_WRITE_FAILED, "写入失败（故障注入），原存档未改动")

	var path := slot_path(slot)
	var tmp := _temp_path(slot)
	var text := JSON.stringify(data, "\t")

	var pre := _stage_write_temp(tmp, text)
	if not pre.get("ok", false):
		return pre

	var had_old := FileAccess.file_exists(path)
	if had_old and not skip_backup:
		var bak := backup_path(slot)
		var b := _stage_backup(path, bak)
		if not b.get("ok", false):
			_remove(tmp)
			return b

	var promote := _promote(slot, had_old)
	if not promote.get("ok", false):
		return promote

	# COMMIT：清理事务中间文件，.bak 保留
	_remove(_rollback_path(slot))
	_remove(tmp)
	saved.emit(slot)
	if not silent:
		GameManager.notify("已保存到存档 %s" % _slot_name(slot))
	return _res(true, CODE_OK, "保存成功", {"slot": slot})


## PREPARE + VALIDATE_TEMP
func _stage_write_temp(tmp: String, text: String) -> Dictionary:
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return _res(false, CODE_TEMP_WRITE_FAILED, "无法写入存档文件（磁盘或权限问题），原存档未改动")
	f.store_string(text)
	f.flush()
	var written := f.get_length()
	f.close()
	if written <= 0:
		_remove(tmp)
		return _res(false, CODE_TEMP_WRITE_FAILED, "临时文件写入为空，原存档未改动")

	var check := FileAccess.open(tmp, FileAccess.READ)
	if check == null or check.get_length() != written:
		if check != null:
			check.close()
		_remove(tmp)
		return _res(false, CODE_TEMP_VERIFY_FAILED, "写入校验失败（长度不符），原存档未改动")
	var back := check.get_as_text()
	check.close()
	if not _parses_to_dict(back):
		_remove(tmp)
		return _res(false, CODE_TEMP_VERIFY_FAILED, "写入校验失败（内容损坏），原存档未改动")
	return _res(true, CODE_OK, "")


## BACKUP_OLD：先复制到 .bak.new 并读回校验（长度 + 内容逐字一致），确认有效后才替换旧 .bak。
## 任何一步失败都不会动到上一份有效备份，也绝不进入替换阶段。
func _stage_backup(path: String, bak: String) -> Dictionary:
	var bak_new := bak + ".new"
	_remove(bak_new)
	var err := DirAccess.copy_absolute(ProjectSettings.globalize_path(path), ProjectSettings.globalize_path(bak_new))
	if err != OK or fail_next_backup:
		fail_next_backup = false
		_remove(bak_new)
		return _res(false, CODE_BACKUP_CREATE_FAILED, "备份创建失败，已取消保存，原存档未改动")
	if not _files_identical(path, bak_new):
		_remove(bak_new)
		return _res(false, CODE_BACKUP_VERIFY_FAILED, "备份校验失败，已取消保存，原存档未改动")
	# 新备份已验证有效，才替换旧 .bak
	if FileAccess.file_exists(bak):
		var stale := DirAccess.remove_absolute(ProjectSettings.globalize_path(bak))
		if stale != OK:
			_remove(bak_new)
			return _res(false, CODE_BACKUP_CREATE_FAILED, "旧备份无法清理，已取消保存，原存档未改动")
	var mv := DirAccess.rename_absolute(ProjectSettings.globalize_path(bak_new), ProjectSettings.globalize_path(bak))
	if mv != OK:
		_remove(bak_new)
		return _res(false, CODE_BACKUP_CREATE_FAILED, "备份无法落盘，已取消保存，原存档未改动")
	if not _files_identical(path, bak):
		return _res(false, CODE_BACKUP_VERIFY_FAILED, "备份校验失败，已取消保存，原存档未改动")
	return _res(true, CODE_OK, "")


## STAGE_OLD + PROMOTE_NEW + VERIFY_FINAL；失败自动回滚
func _promote(slot: int, had_old: bool) -> Dictionary:
	var path := slot_path(slot)
	var tmp := _temp_path(slot)
	var roll := _rollback_path(slot)
	_remove(roll)

	if had_old:
		var mv := DirAccess.rename_absolute(ProjectSettings.globalize_path(path), ProjectSettings.globalize_path(roll))
		if mv != OK:
			# 有些平台 rename 到已存在目标会失败；兜底：先删正式档（此时 .bak 已校验通过）
			var rm := DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
			if rm != OK:
				_remove(tmp)
				return _res(false, CODE_REPLACE_FAILED, "旧存档无法暂存，已取消保存，原存档未改动")

	var err := DirAccess.rename_absolute(ProjectSettings.globalize_path(tmp), ProjectSettings.globalize_path(path))
	if err != OK:
		_remove(tmp)
		return _rollback(slot, had_old, CODE_REPLACE_FAILED, "存档替换失败（错误码 %d）" % err)

	if fail_next_verify:
		fail_next_verify = false
		return _rollback(slot, had_old, CODE_FINAL_VERIFY_FAILED, "写入后读回校验失败")

	var ok_final := _verify_slot_file(path)
	if not ok_final:
		return _rollback(slot, had_old, CODE_FINAL_VERIFY_FAILED, "写入后读回校验失败")
	return _res(true, CODE_OK, "")


## ROLLBACK：按 .rollback → .bak 的顺序恢复旧档，并读回校验
func _rollback(slot: int, had_old: bool, code: String, message: String) -> Dictionary:
	var path := slot_path(slot)
	var roll := _rollback_path(slot)
	var bak := backup_path(slot)
	if not had_old:
		# 原来没有正式档：删掉半成品，回到“空槽位”
		_remove(path)
		return _res(false, code, "%s，原槽位为空" % message)
	var restored := false
	if FileAccess.file_exists(roll):
		var e1 := DirAccess.rename_absolute(ProjectSettings.globalize_path(roll), ProjectSettings.globalize_path(path))
		restored = e1 == OK and _verify_slot_file(path)
	if not restored and FileAccess.file_exists(bak):
		var e2 := DirAccess.copy_absolute(ProjectSettings.globalize_path(bak), ProjectSettings.globalize_path(path))
		restored = e2 == OK and _verify_slot_file(path)
	if restored:
		_remove(roll)
		return _res(false, code, "%s，已恢复原存档" % message)
	return _res(false, CODE_ROLLBACK_FAILED, "%s，且回滚失败，请从 .bak 手动恢复" % message)


## 从 .bak 安全还原槽位（A4：校验 → 暂存 → 事务替换 → 读回验证）
func restore_backup(slot: int) -> bool:
	return bool(restore_backup_result(slot).get("ok", false))


func restore_backup_result(slot: int) -> Dictionary:
	if not _is_valid_slot(slot):
		return _res(false, CODE_INVALID_SLOT, "存档槽位不合法（%d）" % slot)
	var bak := backup_path(slot)
	if not FileAccess.file_exists(bak):
		return _res(false, CODE_BACKUP_MISSING, "该槽位没有可恢复的备份")
	var text := _read_text(bak)
	if text == "" or not _parses_to_dict(text):
		return _res(false, CODE_BACKUP_CORRUPT, "备份文件已损坏，未执行恢复")
	var parsed: Variant = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		return _res(false, CODE_BACKUP_CORRUPT, "备份文件已损坏，未执行恢复")
	for key in REQUIRED_KEYS:
		if not (parsed as Dictionary).has(key):
			return _res(false, CODE_BACKUP_CORRUPT, "备份缺少关键数据：%s，未执行恢复" % key)

	# 用同一套事务写回：先暂存，再走替换/校验；不覆盖 .bak（备份本身就是这次恢复的源）
	return _write_slot(slot, parsed as Dictionary, true, true)


# ---------------------------------------------------------------- 读取（B1：read / decode / validate / apply 分离）
## 只读原始字节；不解析、不碰任何运行态
func read_slot_bytes(slot: int) -> Dictionary:
	if not _is_valid_slot(slot):
		return _res(false, CODE_INVALID_SLOT, "存档槽位不合法（%d）" % slot)
	var path := slot_path(slot)
	if not FileAccess.file_exists(path):
		return _res(false, CODE_SLOT_EMPTY, "该槽位没有存档")
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return _res(false, CODE_READ_FAILED, "存档无法读取")
	var size := f.get_length()
	if size <= 0 or size > MAX_SLOT_BYTES:
		f.close()
		return _res(false, CODE_READ_FAILED, "存档大小异常（%d 字节）" % size)
	var text := f.get_as_text()
	f.close()
	return _res(true, CODE_OK, "", {"text": text, "size": size})


## 纯解码：解析 → 版本闸门 → 关键字段 → validate → 在副本上迁移。
## 不触碰任何 Autoload、不写盘、不改槽位字节。
func decode_save_text(text: String) -> Dictionary:
	var json := JSON.new()
	if json.parse(text) != OK or typeof(json.data) != TYPE_DICTIONARY:
		return _res(false, CODE_JSON_INVALID, "存档已损坏，无法解析，请更换槽位（原文件已保留）")
	var data: Dictionary = json.data
	var raw_version := int(data.get("version", 0))
	if raw_version > SAVE_VERSION:
		return _res(false, CODE_SCHEMA_TOO_NEW,
			"存档版本过新（存档 v%d / 当前 v%d），已阻止读取" % [raw_version, SAVE_VERSION],
			{"version": raw_version})
	# 没有版本号（或 v0）的老档一律按 v1 处理，与 migrate() 的兼容口径保持一致
	if raw_version < MIN_MIGRATABLE_VERSION:
		raw_version = MIN_MIGRATABLE_VERSION
	for key in REQUIRED_KEYS:
		if not data.has(key):
			return _res(false, CODE_REQUIRED_FIELD_MISSING, "存档缺少关键数据：%s" % key, {"key": key})
	var v := validate_save_data(data)
	if not v.get("ok", false):
		return v
	var migrated := migrate(data)
	var m := validate_save_data(migrated)
	if not m.get("ok", false):
		return _res(false, CODE_MIGRATION_FAILED, "存档迁移后校验失败：%s" % String(m.get("message", "")))
	return _res(true, CODE_OK, "", {
		"data": migrated,
		"raw_version": raw_version,
		"from_version": maxi(raw_version, MIN_MIGRATABLE_VERSION),
	})


## 纯数据校验：类型、数量级与关键索引范围；不修改入参
func validate_save_data(data: Dictionary) -> Dictionary:
	for key in REQUIRED_KEYS:
		if not data.has(key):
			return _res(false, CODE_REQUIRED_FIELD_MISSING, "存档缺少关键数据：%s" % key, {"key": key})
	for key in ["calendar", "economy", "inventory", "soil", "buildings"]:
		if typeof(data[key]) != TYPE_DICTIONARY:
			return _res(false, CODE_DATA_INVALID, "存档数据块类型错误：%s" % key, {"key": key})
	var cal: Dictionary = data.get("calendar", {})
	for field in ["total_minutes", "world_minutes_total", "day_index", "day", "season", "year"]:
		if cal.has(field):
			var t := typeof(cal[field])
			if t != TYPE_INT and t != TYPE_FLOAT:
				return _res(false, CODE_DATA_INVALID, "日历字段类型错误：%s" % field, {"key": field})
			if float(cal[field]) < 0.0 or float(cal[field]) > 100000000.0:
				return _res(false, CODE_DATA_INVALID, "日历字段越界：%s" % field, {"key": field})
	var eco: Dictionary = data.get("economy", {})
	if eco.has("money"):
		var t2 := typeof(eco["money"])
		if t2 != TYPE_INT and t2 != TYPE_FLOAT:
			return _res(false, CODE_DATA_INVALID, "资金字段类型错误")
		if float(eco["money"]) < 0.0 or float(eco["money"]) > 1000000000.0:
			return _res(false, CODE_DATA_INVALID, "资金数值越界")
	for optional in ["winery", "vineyard", "containers", "room_state", "equipment", "demo_profile", "weather", "kitchen", "community_kitchen", "town_shop", "tavern", "furniture", "inn_pitch", "recipe_books", "orchard", "batches", "npcs", "journal", "codex", "research", "pets", "market", "environment", "construction", "crafting", "workshop", "production", "world_objects", "tool_states", "hotbar", "water", "facility_operations", "daily_reports", "festivals", "beekeeping", "logistics", "breeding", "animals", "regions", "forage", "stream_world", "livestock_trade", "slaughter", "aquaculture", "statistics", "milestones", "play_session"]:
		if data.has(optional) and typeof(data[optional]) != TYPE_DICTIONARY:
			return _res(false, CODE_DATA_INVALID, "存档数据块类型错误：%s" % optional, {"key": optional})
	return _res(true, CODE_OK, "")


## 只读预览：给 UI 展示，不迁移、不写盘、不改世界
func build_save_preview(data: Dictionary, extra: Dictionary = {}) -> Dictionary:
	var cal: Dictionary = data.get("calendar", {})
	var eco: Dictionary = data.get("economy", {})
	var seasons := ["春", "夏", "秋", "冬"]
	return {
		"exist": true,
		"year": int(cal.get("year", 1)),
		"season": clampi(int(cal.get("season", 0)), 0, 3),
		"day": int(cal.get("day", 1)),
		"date": "第 %d 年 %s季 第 %d 天" % [
			int(cal.get("year", 1)), seasons[clampi(int(cal.get("season", 0)), 0, 3)], int(cal.get("day", 1))],
		"money": int(eco.get("money", 0)),
		"saved_at": String(data.get("saved_at", "")),
		"version": int(data.get("version", 0)),
		"extra": extra,
	}


## 演示档账号快照：只补不扣。把存档里带的演示经验/外观解锁合进本机账号档案，
## 让"导入一个 .fcsave 就是满声望 + 两套套装可穿"跨设备也成立（账号档案本身不入存档）。
func apply_demo_profile(snapshot: Dictionary) -> Dictionary:
	if snapshot.is_empty():
		return {"ok": true, "applied": false, "xp_added": 0, "unlocked": []}
	var target_xp := int(snapshot.get("xp", 0))
	var added := 0
	var cur := ReputationManager.total_xp()
	if target_xp > cur:
		added = target_xp - cur
		PlayerProfileStore.add_xp(added, "demo_snapshot")
	var unlocked: Array = []
	for raw in snapshot.get("cosmetics", []):
		var cid := String(raw)
		if cid != "" and PlayerProfileStore.unlock_cosmetic(cid):
			unlocked.append(cid)
	var changed := added > 0 or not unlocked.is_empty()
	if changed:
		ReputationManager.sync_level()
		PlayerProfileStore.save_now()
	return {"ok": true, "applied": changed, "xp_added": added, "unlocked": unlocked}


## apply：唯一把存档写进运行世界的入口；先整体校验，再逐系统反序列化
func apply_save_data(data: Dictionary) -> Dictionary:
	var v := validate_save_data(data)
	if not v.get("ok", false):
		return v
	TimeManager.deserialize(data.get("calendar", {}))
	farm_id = String(data.get("farm_id", ""))
	if farm_id == "":
		farm_id = ensure_farm_id()
	WeatherManager.deserialize(data.get("weather", {}))
	# P4b：育种谱系必须先于地块恢复，老地块才能回填当前品种 ID
	BreedingManager.deserialize(data.get("breeding", {}))
	# P1：土地先于建筑/动物恢复，建筑落位才能按已购 Parcel 校验
	LandService.deserialize(data.get("land", {}))
	# P5：畜栏（老档没有这块时为空畜栏）
	AnimalManager.deserialize(data.get("animals", {}))
	# P4：牲畜市场库存与在途订单（老档没有这块时按每日满库存起）
	LivestockTradeService.deserialize(data.get("livestock_trade", {}))
	SlaughterService.deserialize(data.get("slaughter", {}))
	PondManager.deserialize(data.get("aquaculture", {}))
	# D23：档案页数据（统计 / 历程 / 游玩时长）——时间轴已先恢复，统计的"当日"才能对齐
	FarmStatisticsService.deserialize(data.get("statistics", {}))
	MilestoneLedger.deserialize(data.get("milestones", {}))
	PlaySessionTracker.deserialize(data.get("play_session", {}))
	RegionManager.deserialize(data.get("regions", {}))
	ForageManager.deserialize(data.get("forage", {}))
	StreamWorldState.deserialize(data.get("stream_world", {}))
	SoilManager.deserialize(data.get("soil", {}))
	InventoryManager.deserialize(data.get("inventory", {}))
	InventoryManager.deserialize_containers(data.get("containers", {}))
	KitchenManager.deserialize(data.get("kitchen", {}))
	CommunityKitchenManager.deserialize(data.get("community_kitchen", {}))
	TownShopManager.deserialize(data.get("town_shop", {}))
	TavernManager.deserialize(data.get("tavern", {}))
	FurnitureManager.deserialize(data.get("furniture", {}))
	InnPitchManager.deserialize(data.get("inn_pitch", {}))
	InventoryManager.refresh_furniture_slots()
	RecipeBookManager.deserialize(data.get("recipe_books", {}))
	# v1.57.0：书是背包里的实物，老档（v36–v40）只记了 owned，没给过书，这里补回背包
	RecipeBookManager.restore_items()
	FestivalManager.deserialize(data.get("festivals", {}))
	OrchardManager.deserialize(data.get("orchard", {}))
	VineyardManager.deserialize(data.get("vineyard", {}))
	# D4：老档只有 kitchen.made_at（没有批次信息），迁移时补一条 legacy 批次，created 沿用旧记录、不伪造历史
	InventoryManager.apply_legacy_made_at(KitchenManager.made_at)
	EconomyManager.deserialize(data.get("economy", {}))
	BuildingManager.deserialize(data.get("buildings", {}))
	# v1.40.0：蜂业状态必须在建筑实例恢复后读入，再补登记缺失蜂箱
	BeekeepingManager.deserialize(data.get("beekeeping", {}))
	WineryManager.deserialize(data.get("winery", {}))
	LogisticsManager.deserialize(data.get("logistics", {}))
	BeekeepingManager.reconcile_buildings()
	# 产业设施必须在地块与建筑之后恢复：站位要能对上已经落下去的建筑实例
	IndustryManager.deserialize(data.get("industry", {}))
	VitalityManager.deserialize(data.get("vitality", {}))
	# 老档（1.9.1 之前买的果园）没有告示牌：地块已恢复，这里补一次
	LandService.ensure_orchard_signs()
	# 1.9.3 之前买下的地没有地界桩：地块与建筑都恢复好了，这里补一次
	LandService.ensure_land_posts()
	# P8：水网必须在设施实例恢复后重建；设备状态读取自独立 water 块。
	WaterNetwork.deserialize(data.get("water", {}))
	# 建设操作幂等窗口必须在 BuildingManager.clear_all 触发的 clear_history 之后恢复。
	FacilityBuildService.deserialize(data.get("facility_operations", {}))
	# 演示档携带的账号级快照（满声望 + 两套套装解锁）：必须在 RoomStateManager 之前同步，
	# 否则存档里穿着声望套装也会因为本机档案还没解锁而被回退成工装。
	if data.has("demo_profile"):
		apply_demo_profile(data.get("demo_profile", {}))
	# D6：房间状态（老档没有这块时给空状态，不猜任何家具/壁炉）
	RoomStateManager.deserialize(data.get("room_state", {}))
	# D22：衣柜装备（老档没有这块时按「什么都没穿」处理）
	EquipmentManager.deserialize(data.get("equipment", {}))
	# D7：NPC 状态（老档没有这块时按「全都刚认识」处理）
	NpcManager.deserialize(data.get("npcs", {}))
	# D8：日记 / 图鉴 / 研究（老档没有这三块时一律空初始化，不补造历史）
	JournalManager.deserialize(data.get("journal", {}))
	CodexManager.deserialize(data.get("codex", {}))
	ResearchManager.deserialize(data.get("research", {}))
	# D9：宠物（老档没有这块时按「刚认识、吃饱」处理）
	PetManager.deserialize(data.get("pets", {}))
	# D10：商店库存 / 收购订单 / 交易日志（老档没有这块时按「今天刚补货、没有订单」处理）
	MarketManager.deserialize(data.get("market", {}))
	# M4：居民家庭（老档没有这块时由 HouseholdManager 初始化户册与有限公账）
	HouseholdManager.deserialize(data.get("households", {}))
	# D11：室内环境（老档没有这块时按「灯全亮、未扩建」处理）
	InteriorEnvironment.deserialize(data.get("environment", {}))
	# D12：施工订单与加工队列（老档没有时为空，并把已扩建/已落位的工程补记为完工）
	WorldObjectManager.deserialize(data.get("world_objects", {}))
	ConstructionManager.deserialize(data.get("construction", {}))
	# 工坊等级必须先于施工对账读入，reconcile 只做「只前进」的补齐
	WorkshopManager.deserialize(data.get("workshop", {}))
	ConstructionManager.reconcile()
	CraftingManager.deserialize(data.get("crafting", {}))
	# P3：加工生产队列（老档为空队列，不改变已有库存）
	ProductionManager.deserialize(data.get("production", {}))
	# D18：工具状态与快捷栏（必须在 InventoryManager 之后，种子引用要按真实背包校验）
	ToolStateService.deserialize(data.get("tool_states", {}))
	HotbarService.deserialize(data.get("hotbar", {}))
	# DR-17：日报块为可选兼容数据；损坏时不阻止主存档加载，也不伪造历史。
	var report_restore: Dictionary = DailyReportManager.restore(data.get("daily_reports", {}), TimeManager.day_index)
	if not bool(report_restore.get("ok", false)):
		push_warning("[daily-report] 存档日报块未能恢复：%s" % String(report_restore.get("reason", "unknown")))
	GameManager.touch_mode = bool(data.get("touch_mode", false))
	var p: Dictionary = data.get("player", {})
	if GameManager.player != null:
		GameManager.player.position = Vector2(float(p.get("x", 0.0)), float(p.get("y", 0.0)))
	# 多地图：地图身份与坐标分开存。读档后由 Main 按 pending_world_location 重建场景，
	# 这里只做「数据落位」，不在这里切图（避免读档过程中弹 UI / 改摄像机）
	var wl: Variant = data.get("world_location", {})
	if typeof(wl) == TYPE_DICTIONARY and not (wl as Dictionary).is_empty():
		var map_id := String((wl as Dictionary).get("map_id", "central_farm"))
		if not MapRegistry.has_map(map_id):
			map_id = "central_farm"
		var wx := float((wl as Dictionary).get("x", p.get("x", 0.0)))
		var wy := float((wl as Dictionary).get("y", p.get("y", 0.0)))
		GameManager.pending_world_location = {
			"map_id": map_id, "x": wx, "y": wy,
			"entry_id": String((wl as Dictionary).get("last_entry_id", "")),
		}
		if GameManager.player != null:
			GameManager.player.position = Vector2(wx, wy)
	if GameManager.world != null:
		GameManager.world.call_deferred("refresh_all_visuals")
	return _res(true, CODE_OK, "")


func load_game(slot: int) -> Dictionary:
	migrated_from = 0
	if not _is_valid_slot(slot):
		return _res(false, CODE_INVALID_SLOT, "存档槽位不合法（%d）" % slot)
	var read := read_slot_bytes(slot)
	if not read.get("ok", false):
		return _res(false, String(read.get("code", CODE_READ_FAILED)), String(read.get("message", "读取失败")))
	var decoded := decode_save_text(String(read.get("details", {}).get("text", "")))
	if not decoded.get("ok", false):
		return _res(false, String(decoded.get("code", CODE_JSON_INVALID)), String(decoded.get("message", "读取失败")))
	var det: Dictionary = decoded.get("details", {})
	# 迁移前先看原始档里有没有农舍：v26 及更早的演示档可能三栋默认建筑全缺，
	# 迁移会补上，但玩家打开游戏会突然多出房子，得说一句。
	# decode_save_text 内部已经迁移过，所以这里要看磁盘上的原始 JSON，不是 det.data。
	var raw_text := String(read.get("details", {}).get("text", ""))
	var raw_data_for_note: Dictionary = {}
	if raw_text.begins_with("{"):
		var parsed_raw: Variant = JSON.parse_string(raw_text)
		if parsed_raw is Dictionary:
			raw_data_for_note = parsed_raw
	var had_house := _raw_has_building(raw_data_for_note, "house")
	var applied := apply_save_data(det.get("data", {}))
	if not applied.get("ok", false):
		return _res(false, String(applied.get("code", CODE_DATA_INVALID)),
			"存档数据校验未通过：%s" % String(applied.get("message", "")))
	loaded.emit(slot)

	var old_version := int(det.get("from_version", SAVE_VERSION))
	var note := ""
	if old_version < SAVE_VERSION:
		migrated_from = old_version
		var w := _write_slot(slot, det.get("data", {}), true)
		if bool(w.get("ok", false)):
			note = "（已从 v%d 迁移到 v%d）" % [old_version, SAVE_VERSION]
		else:
			note = "（v%d 存档已按 v%d 读入，但迁移写回失败：%s）" % [old_version, SAVE_VERSION, String(w.get("message", ""))]
	if not raw_data_for_note.is_empty() and not had_house \
			and _raw_has_building({"buildings": BuildingManager.serialize()}, "house"):
		note += "（已补回农舍 / 仓库 / 种子商店）"
	GameManager.notify("已读取存档 %s%s" % [_slot_name(slot), note])
	# 兼容旧调用方：迁移来源既在 details 里，也挂在顶层
	var result := _res(true, CODE_OK, "读取成功%s" % note, {"migrated_from": migrated_from, "slot": slot})
	result["migrated_from"] = migrated_from
	return result


## 存档数据里有没有某栋建筑（只看 buildings.instances 与兼容投影 placements）
func _raw_has_building(data: Dictionary, def_id: String) -> bool:
	var raw_buildings: Variant = data.get("buildings", {})
	if raw_buildings is not Dictionary:
		return false
	var b: Dictionary = raw_buildings
	for raw in (b.get("instances", []) as Array):
		if typeof(raw) == TYPE_DICTIONARY and String((raw as Dictionary).get("definition_id", "")) == def_id:
			return true
	for raw in (b.get("placements", []) as Array):
		if typeof(raw) == TYPE_DICTIONARY:
			var d: Dictionary = raw
			if String(d.get("id", d.get("definition_id", ""))) == def_id:
				return true
	return false


## 读取槽位摘要（不改变当前状态；展示用不触发迁移写回）
func slot_info(slot: int) -> Dictionary:
	if not _is_valid_slot(slot):
		return {"exists": false, "slot": slot, "name": "", "code": CODE_INVALID_SLOT}
	if not has_save(slot):
		return {"exists": false, "slot": slot, "name": _slot_name(slot)}
	var read := read_slot_bytes(slot)
	if not read.get("ok", false):
		return {"exists": true, "slot": slot, "name": _slot_name(slot), "corrupt": true,
			"code": String(read.get("code", CODE_READ_FAILED))}
	var d: Variant = JSON.parse_string(String(read.get("details", {}).get("text", "")))
	if typeof(d) != TYPE_DICTIONARY:
		return {"exists": true, "slot": slot, "name": _slot_name(slot), "corrupt": true,
			"code": CODE_JSON_INVALID}
	var info: Dictionary = build_save_preview(d)
	info["exists"] = true
	info["slot"] = slot
	info["name"] = _slot_name(slot)
	info["migratable"] = info["version"] <= SAVE_VERSION and info["version"] >= MIN_MIGRATABLE_VERSION
	return info


func _slot_name(slot: int) -> String:
	return "自动存档" if slot == 0 else "存档 %d" % slot


# ---------------------------------------------------------------- 文件工具
func _read_text(path: String) -> String:
	if not FileAccess.file_exists(path):
		return ""
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var t := f.get_as_text()
	f.close()
	return t


func _parses_to_dict(text: String) -> bool:
	var json := JSON.new()
	if json.parse(text) != OK:
		return false
	return typeof(json.data) == TYPE_DICTIONARY


## 逐字比对两个文件（长度 + 内容），任一侧读不出来即视为不一致
func _files_identical(a: String, b: String) -> bool:
	if not FileAccess.file_exists(a) or not FileAccess.file_exists(b):
		return false
	var fa := FileAccess.open(a, FileAccess.READ)
	var fb := FileAccess.open(b, FileAccess.READ)
	if fa == null or fb == null:
		if fa != null:
			fa.close()
		if fb != null:
			fb.close()
		return false
	var la := fa.get_length()
	var lb := fb.get_length()
	if la != lb:
		fa.close()
		fb.close()
		return false
	var ta := fa.get_as_text()
	var tb := fb.get_as_text()
	fa.close()
	fb.close()
	return ta == tb


func _verify_slot_file(path: String) -> bool:
	var text := _read_text(path)
	if text == "":
		return false
	if not _parses_to_dict(text):
		return false
	var d: Variant = JSON.parse_string(text)
	if typeof(d) != TYPE_DICTIONARY:
		return false
	return (d as Dictionary).has("version")


func _remove(path: String) -> void:
	if path == "" or not FileAccess.file_exists(path):
		return
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


## 新游戏时清空运行态（不删除磁盘存档）
func start_new_game() -> void:
	TimeManager.reset_to_new_game()
	EconomyManager.reset()
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	# v1.59.0：物品栏是真东西，新游戏必须清空（只留工具格），否则上一局的堆叠会跟着计数
	HotbarService.deserialize({})
	KitchenManager.reset_new_game()
	CommunityKitchenManager.reset_new_game()
	TownShopManager.reset_new_game()
	BeekeepingManager.reset_new_game()
	LogisticsManager.reset_new_game()
	OrchardManager.reset_new_game()
	VineyardManager.reset_new_game()
	WineryManager.reset_new_game()
	TavernManager.reset_new_game()
	FurnitureManager.reset_new_game()
	InnPitchManager.reset_new_game()
	RecipeBookManager.reset_new_game()
	SoilManager.build_farm(WorldManager.FARM_RECT)
	WeatherManager.roll_for_today()
	# D6：新游戏清空房间状态（炉子熄着、没摆家具、穿工装）
	RoomStateManager.reset_new_game()
	# D7：新游戏清空 NPC 关系、对话标记与委托
	NpcManager.reset_new_game()
	# D8：新游戏清空日记、图鉴发现与研究进度（图鉴保留初始已解锁食谱）
	JournalManager.reset_new_game()
	CodexManager.reset_new_game()
	ResearchManager.reset_new_game()
	# D9：新游戏清空宠物亲密度、饥饿表现、冷却与当日次数
	PetManager.reset_new_game()
	# D10：新游戏恢复商店满库存、清空订单与交易日志
	MarketManager.reset()
	DailyReportManager.reset_new_game()
	# P4b：新游戏回到每种作物的原种，清空已育成谱系
	BreedingManager.reset_new_game()
	# P1：新游戏只保留老农场，四块新地未购
	LandService.reset_new_game()
	# P5：新游戏清空畜栏
	AnimalManager.reset_new_game()
	RegionManager.reset_new_game()
	ForageManager.reset_new_game()
	StreamWorldState.reset_new_game()
	# D11：新游戏灯全亮、农舍未扩建
	InteriorEnvironment.reset()
	# D19：新游戏工坊回到 W0（未建成时不谈等级，建成后即为 W0）
	WorkshopManager.reset()
	# D23：新农场从零统计、零历程、重新计时（账号声望不重置，属账号档案）
	farm_id = ""
	FarmStatisticsService.reset_new_game()
	MilestoneLedger.reset_new_game()
	PlaySessionTracker.reset_new_game()
	ReputationManager.reset_for_new_game()
	InventoryManager.add_item("seed_wheat", 6)
	InventoryManager.add_item("seed_carrot", 4)
	InventoryManager.add_item("seed_lettuce", 4)
