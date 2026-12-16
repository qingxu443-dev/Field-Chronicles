extends Node
## TownEventsManager —— 村镇日常事件与周期公告（Alderbrook 04 号规格首期落地）
##
## 设计口径：
## - 全部内容按「世界日」确定性派生：同一天读档、重进、跨设备结果一致，不占存档字段；
##   不设任务与奖励，因此不存在「重复领奖」或「错过就永久锁死」的问题。
## - 每 7 天一次集市日（第 3 天头集，即 day_index = 2，此后每 7 天）：
##   当天买卖报价的日浮动区间由 ±8% 放大到 ±14%（EconomyManager._day_factor 读这里）。
## - 其余日期从事件池按日期哈希抽至多 1 条：氛围事件只通报并明确标注「无奖励」；
##   行商/渔贩事件真实修改当日对应品类的收购价（EconomyManager.quote 读 price_mult）。
## - 村镇通知按周期轮换，带发布日、有效期与状态；过期后标「已过期」，不提供任何操作。
## - 节庆预告读 FestivalManager，雨天提醒读 WeatherManager，不另造第二套日历或天气。

signal town_changed

const EVENTS_PATH := "res://data/town_events.json"
const NOTICES_PATH := "res://data/town_notices.json"
const DAYS_PER_SEASON := 14
const DAYS_PER_YEAR := 56
const SEASON_NAMES := ["春", "夏", "秋", "冬"]
## 开春头两天村里安静，不排随机事件（也让新建档第一天的报价与教程口径一致）
const RANDOM_MIN_DAY := 3

var _events_cfg: Dictionary = {}
var _notices: Array = []
var _loaded := false


func _ready() -> void:
	ensure_loaded()
	if TimeManager != null and not TimeManager.day_started.is_connected(_on_day_started):
		TimeManager.day_started.connect(_on_day_started)


func ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	_events_cfg = _read_dict(EVENTS_PATH)
	var nd := _read_dict(NOTICES_PATH)
	for raw in nd.get("notices", []):
		if typeof(raw) == TYPE_DICTIONARY:
			_notices.append(raw)


func _read_dict(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		push_error("[town] 读不到 %s" % path)
		return {}
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	return parsed if typeof(parsed) == TYPE_DICTIONARY else {}


func _on_day_started(day_index: int) -> void:
	town_changed.emit()
	var evs := events_for_day(day_index)
	if evs.is_empty():
		return
	var titles: Array = []
	for raw in evs:
		titles.append(String((raw as Dictionary).get("title", "")))
	GameManager.notify("今日村镇动态：%s（详情看广场公告栏）" % "、".join(PackedStringArray(titles)))


# ---------------------------------------------------------------- 日历小工具
func _resolve_day(day: int) -> int:
	return int(TimeManager.day_index) if day < 0 else day


## 把 day_index 换算成「第 X 年 春季 第 Y 天」（与 TimeManager 的 14 天/季口径一致）
func date_text(day_index: int) -> String:
	var d := maxi(0, day_index)
	var year := d / DAYS_PER_YEAR + 1
	var season := (d / DAYS_PER_SEASON) % 4
	var day := d % DAYS_PER_SEASON + 1
	return "第%d年 %s季 第%d天" % [year, SEASON_NAMES[season], day]


# ---------------------------------------------------------------- 集市日
func fair_def() -> Dictionary:
	ensure_loaded()
	return (_events_cfg.get("fair", {}) as Dictionary).duplicate(true)


func is_fair_day(day: int = -1) -> bool:
	ensure_loaded()
	var d := _resolve_day(day)
	var f: Dictionary = _events_cfg.get("fair", {})
	var offset := int(f.get("offset_day", 0))
	var period := maxi(1, int(f.get("period_days", 7)))
	if d < offset:
		return false
	return (d - offset) % period == 0


## 距下一次集市日还有几天；今天就是则返回 0
func fair_left(day: int = -1) -> int:
	ensure_loaded()
	var d := _resolve_day(day)
	var f: Dictionary = _events_cfg.get("fair", {})
	var offset := int(f.get("offset_day", 0))
	var period := maxi(1, int(f.get("period_days", 7)))
	if d < offset:
		return offset - d
	var r := (d - offset) % period
	return 0 if r == 0 else period - r


## 当天报价日浮动区间的半宽：平日 0.08，集市日 0.14
func day_span(day: int = -1) -> float:
	ensure_loaded()
	var f: Dictionary = _events_cfg.get("fair", {})
	if is_fair_day(day):
		return float(f.get("fair_span", 0.14))
	return float(f.get("base_span", 0.08))


# ---------------------------------------------------------------- 日常事件
func _event_eligible(ev: Dictionary, season: int, weather: int) -> bool:
	# JSON 里的数字读进来是 float，这里统一按 int 比较，避免 0.0 与 0 对不上
	var seasons: Array = ev.get("seasons", [])
	if not seasons.is_empty():
		var hit := false
		for raw in seasons:
			if int(raw) == season:
				hit = true
				break
		if not hit:
			return false
	var weathers: Array = ev.get("weathers", [])
	if not weathers.is_empty():
		var hit_w := false
		for raw in weathers:
			if int(raw) == weather:
				hit_w = true
				break
		if not hit_w:
			return false
	return true


func _event_row(ev: Dictionary, day: int, kind: String) -> Dictionary:
	var eff: Dictionary = ev.get("effect", {})
	return {
		"id": String(ev.get("id", "")),
		"kind": kind,
		"title": String(ev.get("title", "")),
		"source": String(ev.get("source", "")),
		"location": String(ev.get("location", "")),
		"body": String(ev.get("body", "")),
		"effect": eff.duplicate(true),
		"effect_text": String(ev.get("effect_text", "")),
		"ambient": String(eff.get("type", "")) == "ambient",
		"date": day,
	}


## 某一天的事件列表（确定性）：集市日只排集市；其它日从事件池按日期哈希抽至多 1 条。
## season / weather 不传时读当前 TimeManager / WeatherManager。
func events_for_day(day: int = -1, season: int = -1, weather: int = -1) -> Array:
	ensure_loaded()
	var d := _resolve_day(day)
	var s := int(TimeManager.season) if season < 0 else season
	var w := int(WeatherManager.weather) if weather < 0 else weather
	var out: Array = []
	if is_fair_day(d):
		var f: Dictionary = _events_cfg.get("fair", {})
		out.append(_event_row(f, d, "fair"))
		return out
	if d < RANDOM_MIN_DAY:
		return out
	for raw in _events_cfg.get("events", []):
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		var ev: Dictionary = raw
		if not _event_eligible(ev, s, w):
			continue
		var h := absi(hash("%s|%d" % [String(ev.get("id", "")), d])) % 100
		if h < int(ev.get("chance", 0)):
			out.append(_event_row(ev, d, "event"))
			break
	return out


## 今天的村镇动态
func today_events() -> Array:
	return events_for_day(-1)


## 按 id 查事件定义（测试与 UI 说明用）：返回 {def, kind}，找不到为空字典
func event_by_id(event_id: String) -> Dictionary:
	ensure_loaded()
	var f: Dictionary = _events_cfg.get("fair", {})
	if String(f.get("id", "")) == event_id:
		return f.duplicate(true)
	for raw in _events_cfg.get("events", []):
		if typeof(raw) == TYPE_DICTIONARY and String((raw as Dictionary).get("id", "")) == event_id:
			return (raw as Dictionary).duplicate(true)
	return {}


func _category_of(item_id: String) -> String:
	var entry: Dictionary = EconomyManager.catalog_entry(item_id)
	return String(entry.get("category", ""))


## 当日事件对某个物品/交易方向的价格乘数（没有事件命中就是 1.0）
func price_mult(item_id: String, side: String = "sell") -> float:
	ensure_loaded()
	var s := "buy" if side == "buy" else "sell"
	var mult := 1.0
	var cat := ""
	var has_cat := false
	for raw in events_for_day(-1):
		var eff: Dictionary = (raw as Dictionary).get("effect", {})
		if String(eff.get("type", "")) != "price_mult":
			continue
		if String(eff.get("side", "")) != s:
			continue
		var want := String(eff.get("category", ""))
		if want != "":
			if not has_cat:
				cat = _category_of(item_id)
				has_cat = true
			if cat != want:
				continue
		mult *= float(eff.get("mult", 1.0))
	return mult


# ---------------------------------------------------------------- 公告栏 / 活动预告
func fair_preview_text(day: int = -1) -> String:
	ensure_loaded()
	var d := _resolve_day(day)
	var f: Dictionary = _events_cfg.get("fair", {})
	var period := maxi(1, int(f.get("period_days", 7)))
	var left := fair_left(d)
	if left == 0:
		return "今天就是集市日：广场摊位集中开张，买卖价浮动比平日大（±%d%%）。" % int(round(float(f.get("fair_span", 0.14)) * 100.0))
	return "下一次集市日还有 %d 天（每 %d 天一次，广场摊位集中开张）。" % [left, period]


## 最近一个节庆还有几天（-1 表示当前配置里没有节庆）
func _next_festival(day_index: int) -> Dictionary:
	var s := (day_index / DAYS_PER_SEASON) % 4
	var day_in_season := day_index % DAYS_PER_SEASON + 1
	var cur := s * DAYS_PER_SEASON + (day_in_season - 1)
	var best := 9999
	var best_def: Dictionary = {}
	if FestivalManager != null:
		for raw in FestivalManager.festivals:
			var f: Dictionary = raw
			var fpos := int(f.get("season", 0)) * DAYS_PER_SEASON + int(f.get("day", 1)) - 1
			var delta := (fpos - cur + DAYS_PER_YEAR) % DAYS_PER_YEAR
			if delta < best:
				best = delta
				best_def = f
	if best_def.is_empty():
		return {}
	return {"def": best_def, "days": best}


func festival_preview_text(day: int = -1) -> String:
	var d := _resolve_day(day)
	var nf := _next_festival(d)
	if nf.is_empty():
		return ""
	var f: Dictionary = nf.get("def", {})
	var delta := int(nf.get("days", 0))
	var nm := str(f.get("name", "节庆"))
	var open_h := int(f.get("open_minute", 480)) / 60
	var close_h := int(f.get("close_minute", 1140)) / 60
	if delta == 0:
		return "今天就是「%s」：%s（%02d:00–%02d:00 广场摆摊）。" % [nm, str(f.get("desc", "")), open_h, close_h]
	return "「%s」还有 %d 天（第 %d 季 第 %d 天，广场 %02d:00–%02d:00）。" % [
		nm, delta, int(f.get("season", 0)), int(f.get("day", 1)), open_h, close_h]


func activity_preview_text(day: int = -1) -> String:
	var lines: Array = [fair_preview_text(day)]
	var ft := festival_preview_text(day)
	if ft != "":
		lines.append(ft)
	return "\n".join(PackedStringArray(lines))


## 某一天的村镇通知：周期模板 + 动态通知（节庆预告 / 雨天提醒）。
## 每条带 publish_day / expire_day / status（active / expired）/ days_left / dynamic。
func notices_for_day(day: int = -1) -> Array:
	ensure_loaded()
	var d := _resolve_day(day)
	var out: Array = []
	for raw in _notices:
		var n: Dictionary = raw
		var period := maxi(1, int(n.get("period_days", 7)))
		var offset := int(n.get("offset_day", 0))
		if d < offset:
			continue
		var p := offset + int((d - offset) / period) * period
		var dur := maxi(1, int(n.get("duration_days", 1)))
		var keep := maxi(0, int(n.get("keep_after_days", 0)))
		var age := d - p
		var status := ""
		if age < dur:
			status = "active"
		elif age < dur + keep:
			status = "expired"
		else:
			continue
		out.append({
			"id": String(n.get("id", "")),
			"title": String(n.get("title", "")),
			"source": String(n.get("source", "")),
			"location": String(n.get("location", "")),
			"body": String(n.get("body", "")),
			"publish_day": p,
			"expire_day": p + dur - 1,
			"status": status,
			"days_left": maxi(0, p + dur - d),
			"dynamic": false,
		})
	out.append_array(_dynamic_notices(d))
	out.sort_custom(func(a, b):
		var aa := String((a as Dictionary).get("status", ""))
		var bb := String((b as Dictionary).get("status", ""))
		if aa != bb:
			return aa == "active"
		return int((a as Dictionary).get("publish_day", 0)) > int((b as Dictionary).get("publish_day", 0)))
	return out


func _dynamic_notices(d: int) -> Array:
	var out: Array = []
	# 1) 节庆预告：当天或前 3 天贴出，每天更新（有效期到当天）
	var nf := _next_festival(d)
	if not nf.is_empty():
		var f: Dictionary = nf.get("def", {})
		var delta := int(nf.get("days", 0))
		if delta <= 3:
			var nm := String(f.get("name", "节庆"))
			var title := "今天就是「%s」" % nm if delta == 0 else "「%s」还有 %d 天" % [nm, delta]
			out.append({
				"id": "dyn_festival_%s" % String(f.get("id", "")),
				"title": title,
				"source": "奥德布鲁克村公所",
				"location": "广场",
				"body": "%s（%s 第 %d 天）" % [String(f.get("desc", "")), SEASON_NAMES[clampi(int(f.get("season", 0)), 0, 3)], int(f.get("day", 1))],
				"publish_day": d,
				"expire_day": d,
				"status": "active",
				"days_left": 1,
				"dynamic": true,
			})
	# 2) 雨天提醒：只在当前真实日期、且正在下雨时出现
	if d == int(TimeManager.day_index) and WeatherManager != null and WeatherManager.is_raining():
		out.append({
			"id": "dyn_rain",
			"title": "今日有雨",
			"source": "村口茶摊",
			"location": "广场",
			"body": "今天%s（%d℃），出门带伞，路上慢些。" % [WeatherManager.get_weather_name(), int(round(WeatherManager.get_temperature()))],
			"publish_day": d,
			"expire_day": d,
			"status": "active",
			"days_left": 1,
			"dynamic": true,
		})
	return out