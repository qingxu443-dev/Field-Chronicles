extends Node
## 账号级声望与等级成长（ReputationManager）。
##
## 规则来源：《账号级声望与等级成长系统规格》§3 §4 §15。
##   - total_xp 是唯一事实，等级与进度由 data/reputation.json 计算，代码里不散落阈值常量。
##   - 每级一份奖励包，达成时逐级生成奖励记录，不跳级、不合并。
##   - 所有奖励事件带 event_id，落进 PlayerProfileStore 的事件账本，重复结算直接拒绝。
##   - 奖励物品只使用已注册 item_id；配置里出现未知 ID 会在 validate_config() 里报错。
##
## 注意：本类只负责"给多少经验 / 生成与结算奖励"，不负责农场统计。
## 农场累计量（收获多少、卖了多少）由 FarmStatisticsService 记账。

signal level_up(level: int, title: String)
signal rewards_changed

const CONFIG_PATH := "res://data/reputation.json"

var config: Dictionary = {}
var levels: Array = []
var max_level := 10
var config_errors: Array = []
## 日常经验池：种植/畜牧/加工/交易四个小池，各自有上限，合计不超过总上限；跨天补满
var _daily_day: int = -1
var _daily_used: Dictionary = {}   # pool_id -> 今天已用
var _daily_total_used: int = 0
var _daily_save_ms: int = 0
const DAILY_SAVE_INTERVAL_MS := 15000

func _ready() -> void:
	load_config()

# ---------------------------------------------------------------- 配置

func load_config() -> void:
	config = {}
	levels = []
	var f := FileAccess.open(CONFIG_PATH, FileAccess.READ)
	if f == null:
		push_warning("ReputationManager: 读不到 %s" % CONFIG_PATH)
		return
	var parsed = JSON.parse_string(f.get_as_text())
	f.close()
	if typeof(parsed) != TYPE_DICTIONARY:
		push_warning("ReputationManager: 配置不是字典")
		return
	config = parsed
	max_level = int(config.get("max_level", 10))
	var raw: Array = config.get("levels", [])
	levels = []
	for e in raw:
		if typeof(e) == TYPE_DICTIONARY:
			levels.append(e)
	levels.sort_custom(func(a, b): return int(a.get("level", 0)) < int(b.get("level", 0)))
	config_errors = validate_config()

## 配置体检：等级编号连续、阈值递增、物品 ID 已注册、数量为正。
func validate_config() -> Array:
	var errs: Array = []
	if levels.is_empty():
		errs.append("等级配置为空")
		return errs
	var prev_xp := -1
	var expect := 1
	for e in levels:
		var lv := int(e.get("level", 0))
		if lv != expect:
			errs.append("等级编号不连续：期望 %d，实际 %d" % [expect, lv])
		expect = lv + 1
		var need := int(e.get("total_xp_required", 0))
		if need < prev_xp:
			errs.append("Lv.%d 阈值 %d 小于上一级 %d" % [lv, need, prev_xp])
		prev_xp = need
		if String(e.get("reward_bundle_id", "")) == "":
			errs.append("Lv.%d 缺 reward_bundle_id" % lv)
		var r: Dictionary = e.get("reward", {})
		if int(r.get("money", 0)) < 0:
			errs.append("Lv.%d 货币为负" % lv)
		for it in r.get("items", []):
			var iid := String((it as Dictionary).get("item", ""))
			var cnt := int((it as Dictionary).get("count", 0))
			if cnt <= 0:
				errs.append("Lv.%d 物品 %s 数量非法" % [lv, iid])
			if iid != "" and InventoryManager != null and InventoryManager.item_defs.size() > 0:
				if not InventoryManager.item_defs.has(iid):
					errs.append("Lv.%d 物品 %s 未注册" % [lv, iid])
		var an: Dictionary = r.get("animal", {})
		if not an.is_empty():
			var sp := String(an.get("species", ""))
			if AnimalManager != null and AnimalManager.get_def(sp).is_empty():
				errs.append("Lv.%d 动物 %s 未注册" % [lv, sp])
	return errs

func level_config(level: int) -> Dictionary:
	for e in levels:
		if int(e.get("level", 0)) == level:
			return e
	return {}

func title_of(level: int) -> String:
	var c := level_config(level)
	return String(c.get("title", "Lv.%d" % level))

func xp_rule(key: String) -> int:
	var s: Dictionary = config.get("xp_sources", {})
	return int(s.get(key, 0))

# ---------------------------------------------------------------- 等级计算

func level_for_xp(xp: int) -> int:
	var lv := 1
	for e in levels:
		if xp >= int(e.get("total_xp_required", 0)):
			lv = int(e.get("level", 1))
	return clampi(lv, 1, max_level)

func total_xp() -> int:
	return PlayerProfileStore.total_xp()

func current_level() -> int:
	return level_for_xp(total_xp())

func progress() -> Dictionary:
	var xp := total_xp()
	var lv := current_level()
	var cur_floor := int(level_config(lv).get("total_xp_required", 0))
	var next_cfg := level_config(lv + 1)
	var out := {
		"level": lv,
		"title": title_of(lv),
		"xp": xp,
		"floor": cur_floor,
		"maxed": next_cfg.is_empty(),
		"next_xp": -1,
		"ratio": 1.0,
		"into_level": xp - cur_floor
	}
	if not next_cfg.is_empty():
		var next_floor := int(next_cfg.get("total_xp_required", cur_floor))
		out["next_xp"] = next_floor
		var span := maxi(1, next_floor - cur_floor)
		out["ratio"] = clampf(float(xp - cur_floor) / float(span), 0.0, 1.0)
	return out

# ---------------------------------------------------------------- 经验发放

## 通用经验入口。event_id 必须全局唯一（建议 系统:对象:序号）。
func award(event_id: String, source: String, xp: int, label: String = "") -> Dictionary:
	if event_id == "":
		return {"ok": false, "reason": "empty_event"}
	if xp <= 0:
		return {"ok": false, "reason": "zero_xp"}
	if PlayerProfileStore.has_event(event_id):
		return {"ok": false, "reason": "duplicate"}
	var before := current_level()
	PlayerProfileStore.mark_event(event_id, xp, source)
	PlayerProfileStore.add_xp(xp, source)
	var gained := sync_level()
	PlayerProfileStore.save_now()
	var after := current_level()
	if after > before:
		rewards_changed.emit()
		for l in gained:
			level_up.emit(int(l), title_of(int(l)))
	return {"ok": true, "xp": xp, "level": after, "gained": gained, "label": label}

## 用配置里的来源键发放（首次收获、首次配方……）。
func award_rule(event_id: String, source: String, label: String = "") -> Dictionary:
	return award(event_id, source, xp_rule(source), label)

## 日常经验：收割、畜产、起鱼、加工、料理、成交各给一点，全池共享每日上限。
## 不写事件账本（那是里程碑级的东西），只累加 total_xp，跨天自动补满。
## 返回实际获得的经验（0 表示今天这个池子已经用完了）。
func award_daily(rule: String, count: int = 1) -> int:
	if count <= 0:
		return 0
	var daily: Dictionary = config.get("daily_xp", {})
	var per := daily_rule_xp(rule)
	if per <= 0:
		return 0
	_rollover_daily()
	var pool_id := daily_pool_of(rule)
	var pool_cap := daily_pool_cap(pool_id)
	var total_cap := daily_total_cap()
	if pool_cap <= 0 or total_cap <= 0:
		return 0
	var pool_left := pool_cap - int(_daily_used.get(pool_id, 0))
	var total_left := total_cap - _daily_total_used
	var gain := mini(per * count, mini(pool_left, total_left))
	if gain <= 0:
		return 0
	_daily_used[pool_id] = int(_daily_used.get(pool_id, 0)) + gain
	_daily_total_used += gain
	var before := current_level()
	PlayerProfileStore.add_xp(gain, "daily_%s" % rule)
	var gained := sync_level()
	# 日常经验来得频繁，节流落盘；下一次 award() 的 save_now 会一并写下去
	var now := Time.get_ticks_msec()
	if now - _daily_save_ms >= DAILY_SAVE_INTERVAL_MS:
		_daily_save_ms = now
		PlayerProfileStore.save_now()
	if current_level() > before:
		rewards_changed.emit()
		for l in gained:
			level_up.emit(int(l), title_of(int(l)))
	return gain


## 某条日常规则给多少经验（不在任何池里返回 0）
func daily_rule_xp(rule: String) -> int:
	var pools: Dictionary = (config.get("daily_xp", {}) as Dictionary).get("pools", {})
	for pid in pools.keys():
		var rules: Dictionary = (pools[pid] as Dictionary).get("rules", {})
		if rules.has(rule):
			return int(rules[rule])
	return 0


## 某条日常规则属于哪个池
func daily_pool_of(rule: String) -> String:
	var pools: Dictionary = (config.get("daily_xp", {}) as Dictionary).get("pools", {})
	for pid in pools.keys():
		var rules: Dictionary = (pools[pid] as Dictionary).get("rules", {})
		if rules.has(rule):
			return String(pid)
	return ""


func daily_pool_cap(pool_id: String) -> int:
	var pools: Dictionary = (config.get("daily_xp", {}) as Dictionary).get("pools", {})
	if not pools.has(pool_id):
		return 0
	return int((pools[pool_id] as Dictionary).get("cap", 0))


func daily_total_cap() -> int:
	var daily: Dictionary = config.get("daily_xp", {})
	var cap := int(daily.get("cap_per_day", 0))
	if cap > 0:
		return cap
	var pools: Dictionary = daily.get("pools", {})
	var sum := 0
	for pid in pools.keys():
		sum += int((pools[pid] as Dictionary).get("cap", 0))
	return sum


func _rollover_daily() -> void:
	var day := int(TimeManager.day_index)
	if _daily_day != day:
		_daily_day = day
		_daily_used = {}
		_daily_total_used = 0


## 清空今日日常经验池：新档 / 重置档案时调用，避免沿用上一局的已用额度
func reset_daily() -> void:
	_daily_day = -1
	_daily_used = {}
	_daily_total_used = 0
	_daily_save_ms = 0


## 今天的日常经验还剩多少（总数，面板展示用）
func daily_xp_left() -> int:
	var cap := daily_total_cap()
	if _daily_day != int(TimeManager.day_index):
		return cap
	return maxi(0, cap - _daily_total_used)


## 四个小池的今日进度：[{id, name, used, cap, left}]
func daily_pools_view() -> Array:
	var daily: Dictionary = config.get("daily_xp", {})
	var pools: Dictionary = daily.get("pools", {})
	var out: Array = []
	var fresh := _daily_day != int(TimeManager.day_index)
	for pid in pools.keys():
		var p: Dictionary = pools[pid]
		var cap := int(p.get("cap", 0))
		var used := 0 if fresh else int(_daily_used.get(pid, 0))
		out.append({
			"id": String(pid),
			"name": String(p.get("name", pid)),
			"used": mini(used, cap),
			"cap": cap,
			"left": maxi(0, cap - used),
		})
	return out


## 按等级同步奖励记录。返回本次新解锁的等级列表（逐级，不跳级）。## 按等级同步奖励记录。返回本次新解锁的等级列表（逐级，不跳级）。
func sync_level() -> Array:
	var lv := current_level()
	var stored := PlayerProfileStore.stored_level()
	var out: Array = []
	if stored < 1:
		stored = 1
		PlayerProfileStore.set_level(1)
	# 初始等级奖励：Lv.1 也要有一份记录
	ensure_reward_record(1)
	for l in range(stored + 1, lv + 1):
		ensure_reward_record(l)
		out.append(l)
	if lv != stored:
		PlayerProfileStore.set_level(lv)
	return out

# ---------------------------------------------------------------- 奖励记录

func ensure_reward_record(level: int) -> Dictionary:
	var existing := PlayerProfileStore.reward_record(level)
	if not existing.is_empty():
		return existing
	var lc := level_config(level)
	if lc.is_empty():
		return {}
	var bundle := String(lc.get("reward_bundle_id", "rep_lv%02d" % level))
	var reward: Dictionary = lc.get("reward", {})
	var has_payload := _payload_has_content(reward)
	var rec := {
		"level": level,
		"title": String(lc.get("title", "")),
		"bundle_id": bundle,
		"bundle_version": int(config.get("version", 1)),
		"status": "READY" if has_payload else "PENDING_CONFIG",
		"created_at": int(Time.get_unix_time_from_system()),
		"claimed_at": 0,
		"delivered_at": 0,
		"idempotency_key": "%s:%d:%s" % [PlayerProfileStore.profile_id(), level, bundle],
		"delivered": {},
		"pending_items": []
	}
	PlayerProfileStore.put_reward_record(level, rec)
	PlayerProfileStore.dirty = true
	return rec

func _payload_has_content(reward: Dictionary) -> bool:
	if int(reward.get("money", 0)) > 0:
		return true
	if not (reward.get("items", []) as Array).is_empty():
		return true
	if not (reward.get("animal", {}) as Dictionary).is_empty():
		return true
	if String(reward.get("cosmetic", "")) != "":
		return true
	return false

func reward_of(level: int) -> Dictionary:
	return (level_config(level).get("reward", {}) as Dictionary).duplicate(true)

func record_status(level: int) -> String:
	var rec := PlayerProfileStore.reward_record(level)
	if rec.is_empty():
		return "LOCKED"
	return String(rec.get("status", "LOCKED"))

## 可领取的等级列表（READY 且还有未交付子项）。
func claimable_levels() -> Array:
	var out: Array = []
	for e in levels:
		var lv := int(e.get("level", 0))
		if lv > current_level():
			continue
		var rec := PlayerProfileStore.reward_record(lv)
		if rec.is_empty():
			continue
		if String(rec.get("status", "")) != "READY":
			continue
		if _remaining_parts(lv).is_empty():
			continue
		out.append(lv)
	return out

## 某级还没交付的子项清单：[{"kind":"money"|"item"|"animal"|"cosmetic", ...}]
func _remaining_parts(level: int) -> Array:
	var rec := PlayerProfileStore.reward_record(level)
	var reward := reward_of(level)
	var done: Dictionary = rec.get("delivered", {})
	var out: Array = []
	var money := int(reward.get("money", 0))
	if money > 0 and not bool(done.get("money", false)):
		out.append({"kind": "money", "amount": money})
	var items_done: Dictionary = done.get("items", {})
	for it in reward.get("items", []):
		var iid := String((it as Dictionary).get("item", ""))
		if iid == "":
			continue
		if not bool(items_done.get(iid, false)):
			out.append({"kind": "item", "item": iid, "count": int((it as Dictionary).get("count", 0))})
	var an: Dictionary = reward.get("animal", {})
	if not an.is_empty() and not bool(done.get("animal", false)):
		out.append({"kind": "animal", "species": String(an.get("species", "")), "count": int(an.get("count", 1))})
	var cos := String(reward.get("cosmetic", ""))
	if cos != "" and not bool(done.get("cosmetic", false)):
		out.append({"kind": "cosmetic", "id": cos})
	return out

## 领取一级奖励。支持拆分交付：容量不足的子项留在记录里，下次可继续领。
func claim(level: int) -> Dictionary:
	var rec := PlayerProfileStore.reward_record(level)
	if rec.is_empty():
		return {"ok": false, "reason": "no_record"}
	if String(rec.get("status", "")) == "PENDING_CONFIG":
		return {"ok": false, "reason": "pending_config"}
	if String(rec.get("status", "")) == "DELIVERED":
		return {"ok": false, "reason": "already_delivered"}
	var parts := _remaining_parts(level)
	if parts.is_empty():
		return {"ok": false, "reason": "nothing_left"}
	var delivered: Dictionary = rec.get("delivered", {})
	var items_done: Dictionary = delivered.get("items", {})
	var ok_names: Array = []
	var blocked: Array = []
	var failed := false
	for p in parts:
		var kind := String(p.get("kind", ""))
		match kind:
			"money":
				var amount := int(p.get("amount", 0))
				if amount > 0:
					EconomyManager.earn(amount, "声望奖励 Lv.%d" % level, "rep:%d:money" % level)
					delivered["money"] = true
					ok_names.append("榆叶 %d" % amount)
				else:
					delivered["money"] = true
			"item":
				var iid := String(p.get("item", ""))
				var cnt := int(p.get("count", 0))
				if InventoryManager.can_add_to("warehouse", iid, cnt):
					var added := InventoryManager.add_to_warehouse(iid, cnt)
					if added >= cnt:
						items_done[iid] = true
						ok_names.append("%s ×%d" % [InventoryManager.item_name(iid), cnt])
					elif added > 0:
						items_done[iid] = false
						blocked.append("%s 仓库只收下 %d/%d" % [InventoryManager.item_name(iid), added, cnt])
				else:
					blocked.append("%s 仓库放不下，先留在奖励箱" % InventoryManager.item_name(iid))
			"animal":
				var species := String(p.get("species", ""))
				PlayerProfileStore.add_voucher(species, level, String(rec.get("bundle_id", "")))
				delivered["animal"] = true
				var sp_name := species
				var sp_def := AnimalManager.get_def(species)
				if not sp_def.is_empty():
					sp_name = String(sp_def.get("name", species))
				ok_names.append("%s 交付凭证（到畜栏认领）" % sp_name)
			"cosmetic":
				var cid := String(p.get("id", ""))
				PlayerProfileStore.unlock_cosmetic(cid)
				delivered["cosmetic"] = true
				ok_names.append("外观「%s」" % cosmetic_name(cid))
			_:
				failed = true
	delivered["items"] = items_done
	rec["delivered"] = delivered
	rec["pending_items"] = blocked
	var remaining := _remaining_parts(level)
	if remaining.is_empty():
		rec["status"] = "DELIVERED"
		rec["delivered_at"] = int(Time.get_unix_time_from_system())
	elif blocked.is_empty() and not failed:
		rec["status"] = "READY"
	else:
		rec["status"] = "DELIVERY_PENDING" if failed else "READY"
	rec["claimed_at"] = int(rec.get("claimed_at", 0)) if int(rec.get("claimed_at", 0)) > 0 else int(Time.get_unix_time_from_system())
	PlayerProfileStore.put_reward_record(level, rec)
	PlayerProfileStore.save_now()
	rewards_changed.emit()
	return {
		"ok": true,
		"delivered": ok_names,
		"blocked": blocked,
		"all_done": remaining.is_empty()
	}

func cosmetic_name(id: String) -> String:
	for c in config.get("cosmetics", []):
		if String((c as Dictionary).get("id", "")) == id:
			return String((c as Dictionary).get("name", id))
	return id

func cosmetic_def(id: String) -> Dictionary:
	for c in config.get("cosmetics", []):
		if String((c as Dictionary).get("id", "")) == id:
			return (c as Dictionary).duplicate(true)
	return {}

## 奖励清单给 UI 用的只读视图。
func levels_view() -> Array:
	var out: Array = []
	var lv_now := current_level()
	for e in levels:
		var lv := int(e.get("level", 0))
		var rec := PlayerProfileStore.reward_record(lv)
		var st := "LOCKED"
		if not rec.is_empty():
			st = String(rec.get("status", "LOCKED"))
		elif lv == 1:
			st = "LOCKED"
		var row := {
			"level": lv,
			"title": String(e.get("title", "")),
			"required": int(e.get("total_xp_required", 0)),
			"milestone": bool(e.get("milestone", false)),
			"reached": total_xp() >= int(e.get("total_xp_required", 0)) and lv <= lv_now,
			"status": st,
			"reward": reward_of(lv)
		}
		out.append(row)
	return out

# ---------------------------------------------------------------- 无农场时

func reset_for_new_game() -> void:
	# 声望属于账号，不随新档清空；这里只确保 1 级记录存在。
	ensure_reward_record(1)
	PlayerProfileStore.save_now()