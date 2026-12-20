extends Node
## MarketManager —— D10 商业、订单与市场交互
## 分工：EconomyManager 唯一负责资金与报价（quote）；这里只负责「商店库存 / 收购订单 / 交易日志」，
## 所有改钱的地方都调用 EconomyManager.spend / earn，所有改货的地方都调用 InventoryManager。
##
## 关键口径（规格 07）：
## · 商店库存按世界日刷新（固定事件结算），售罄有明确状态，购买先验资金和库存再同时扣
## · 收购订单是一次性订单：AVAILABLE → ACCEPTED → COMPLETED / EXPIRED，交付只扣一次、奖励只发一次
## · 过期订单不扣物品，且订单会随冷却再次出现，不会永久阻断
## · 同一请求带 transaction_id 即幂等，重复点击 / 重复事件不会重复结算

signal market_changed
signal orders_changed

const DATA_PATH := "res://data/market.json"
const CONTRACT_PATH := "res://data/contracts.json"
const MERCHANT_PATH := "res://data/merchants.json"
const SAVE_BLOCK_VERSION := 9
const QUOTE_HISTORY_CAP := 512
const QUOTE_HISTORY_PER_ITEM := 48
const CLAIM_CAP := 128
const LOG_CAP := 200
const TX_CACHE_CAP := 64
const DEFAULT_COOLDOWN_DAYS := 2
## 同时进行中的收购订单上限：手上一堆单子没交完会让「接单」变成无成本占坑，
## 上限值可由 market.json 的 order_limits.max_active 覆盖（缺省 2）
const DEFAULT_MAX_ACTIVE_ORDERS := 2
const DEFAULT_SHOP_FUNDS := 50000
const STATUS_NAMES := {
	"AVAILABLE": "可接",
	"ACCEPTED": "进行中",
	"IN_PROGRESS": "进行中",
	"COMPLETED": "已完成",
	"EXPIRED": "已过期",
	"CANCELLED": "已取消",
}

var shop_id: String = "seed_shop"
var shop_name: String = "种子商店"
var shop_kind: String = "seller"
var stock: Dictionary = {}        # 当前商户 item_id -> {qty, max, restock}
var _shops: Array = []             # 商户配置（只读）
var _stocks: Dictionary = {}       # shop_id -> 库存账本
var _funds: Dictionary = {}        # shop_id -> 商户资金（金），交易守恒的另一侧
var _wholesale_stock: Dictionary = {}  # 批发行 item_id -> {qty, max}
var _wholesale_funds: int = 0
var _wholesale_name: String = "河湾区批发行"
var _wholesale_margin: float = 0.6
var restock_log: Array = []        # 最近补货采购（审计用，不是权威库存）
var stall_open: bool = false
var stall_stock: Dictionary = {}    # item_id -> qty，玩家摊位上的自有货物
var stall_prices: Dictionary = {}   # item_id -> 金单价
var stall_revenue: int = 0
var contracts: Dictionary = {}      # template_id -> 合同记录
var contract_templates: Dictionary = {}
var orders: Dictionary = {}       # order_id -> {status, accepted_day, deadline_day, completed_day, delivered, tx}
var log: Array = []               # 交易日志（审计 / 日记摘要用，不作为真实状态）
var templates: Array = []         # 订单模板（只读配置）

var _config: Dictionary = {}
var _tx_cache: Dictionary = {}    # tx_id -> 结果（随存档持久化，跨重启幂等）
var _tx_order: Array = []
var _tx_seq: int = 0
var _loaded := false

# 商户经营配置（营业时间 / 雇员 / 自动补货）
var _merchant_cfg: Dictionary = {}
var _merchant_profiles: Dictionary = {}
var _wage_paid_total: int = 0
var _wage_day: int = -1
var _wage_unpaid_total: int = 0
var _restock_spend: Dictionary = {}   # shop_id -> 当日补货支出
var _restock_day: int = -1
var restock_failures: Array = []      # 审计：补货未完成原因
# 雇员服务吞吐：按世界日统计已服务件数，容量来自当班雇员 service_capacity
var _service_day: int = -1
var _service_used: Dictionary = {}    # shop_id -> 当日已服务件数

# 报价历史：只记录真实 quote 结果，不作为第二价格权威
var quote_history: Dictionary = {}    # item_id -> Array[entry]
var _history_seen: Dictionary = {}    # signature -> true

# 合同信用与追偿
var credit_profiles: Dictionary = {}
var claims: Dictionary = {}
## 终态统计：关闭总额与坏账核销额（只记账面，不动玩家余额）
var claim_closed_total: int = 0
var bad_debt_total: int = 0
var _claim_seq: int = 0
var _claim_order: Array = []
var _settlement_cfg: Dictionary = {}  # 合同宽限/利息/争议/恢复参数（待平衡）


func _ready() -> void:
	ensure_loaded()
	if not TimeManager.day_started.is_connected(_on_day_started):
		TimeManager.day_started.connect(_on_day_started)


# ---------------------------------------------------------------- 装载与重置
func ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	_load_config()
	reset()


func _load_config() -> void:
	_config = {}
	templates = []
	var f := FileAccess.open(DATA_PATH, FileAccess.READ)
	if f == null:
		push_error("[market] 读不到 %s" % DATA_PATH)
		return
	var data: Variant = JSON.parse_string(f.get_as_text())
	if typeof(data) != TYPE_DICTIONARY:
		push_error("[market] market.json 解析失败")
		return
	_config = data
	_shops = []
	var shop: Dictionary = _config.get("shop", {})
	if not shop.is_empty():
		_shops.append(shop.duplicate(true))
	for raw in _config.get("extra_shops", []):
		if raw is Dictionary:
			_shops.append((raw as Dictionary).duplicate(true))
	if _shops.is_empty():
		_shops.append({"shop_id": "seed_shop", "name": "种子商店", "stock": []})
	_apply_shop_config(String(_shops[0].get("shop_id", "seed_shop")))
	for t in _config.get("orders", []):
		if typeof(t) == TYPE_DICTIONARY:
			templates.append((t as Dictionary).duplicate(true))
	_load_contract_templates()
	_load_merchants()


func _load_merchants() -> void:
	_merchant_cfg = {}
	_merchant_profiles = {}
	var f := FileAccess.open(MERCHANT_PATH, FileAccess.READ)
	if f == null:
		push_warning("[market] 读不到 %s，商户营业与雇员使用默认开放" % MERCHANT_PATH)
		return
	var data: Variant = JSON.parse_string(f.get_as_text())
	if typeof(data) != TYPE_DICTIONARY:
		push_warning("[market] merchants.json 解析失败")
		return
	_merchant_cfg = data
	var profiles: Variant = (data as Dictionary).get("profiles", {})
	if profiles is Dictionary:
		for pid in (profiles as Dictionary).keys():
			if (profiles as Dictionary)[pid] is Dictionary:
				_merchant_profiles[String(pid)] = ((profiles as Dictionary)[pid] as Dictionary).duplicate(true)


func _load_contract_templates() -> void:
	contract_templates.clear()
	var f := FileAccess.open(CONTRACT_PATH, FileAccess.READ)
	if f == null:
		push_warning("[market] 读不到 %s" % CONTRACT_PATH)
		return
	var data: Variant = JSON.parse_string(f.get_as_text())
	if typeof(data) != TYPE_DICTIONARY:
		return
	var raw_settle: Variant = (data as Dictionary).get("settlement", {})
	_settlement_cfg = (raw_settle as Dictionary).duplicate(true) if raw_settle is Dictionary else {}
	for raw in (data as Dictionary).get("templates", []):
		if typeof(raw) == TYPE_DICTIONARY:
			var t: Dictionary = raw
			var tid := String(t.get("id", ""))
			if tid != "":
				contract_templates[tid] = t.duplicate(true)


func reset() -> void:
	if _config.is_empty():
		_load_config()
	_stocks.clear()
	_funds.clear()
	for raw in _shops:
		var shop: Dictionary = raw
		var sid := String(shop.get("shop_id", ""))
		if sid == "":
			continue
		var ledger: Dictionary = {}
		for s in shop.get("stock", []):
			if typeof(s) != TYPE_DICTIONARY:
				continue
			var e: Dictionary = s
			var iid := String(e.get("item", ""))
			if iid == "":
				continue
			var mx := maxi(1, int(e.get("max", 30)))
			var entry := {
				"qty": clampi(int(e.get("qty", mx)), 0, mx),
				"max": mx,
				"restock": maxi(0, int(e.get("restock", mx))),
			}
			# side="sell_only"：只收购、不上卖货架，避免出现点了买不了的空按钮
			if String(e.get("side", "")) == "sell_only":
				entry["side"] = "sell_only"
			ledger[iid] = entry
		_stocks[sid] = ledger
		_funds[sid] = maxi(0, int(shop.get("funds_alf", DEFAULT_SHOP_FUNDS)))
	_wholesale_stock.clear()
	_wholesale_funds = 0
	restock_log.clear()
	stall_open = false
	stall_stock.clear()
	stall_prices.clear()
	stall_revenue = 0
	var whole: Dictionary = _config.get("wholesale", {}) if typeof(_config.get("wholesale", {})) == TYPE_DICTIONARY else {}
	_wholesale_name = String(whole.get("name", "河湾区批发行"))
	_wholesale_margin = clampf(float(whole.get("margin", 0.6)), 0.1, 1.0)
	_wholesale_funds = maxi(0, int(whole.get("funds_alf", 0)))
	for raw in whole.get("stock", []):
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		var we: Dictionary = raw
		var wiid := String(we.get("item", ""))
		if wiid == "":
			continue
		var wmx := maxi(1, int(we.get("max", 9999)))
		_wholesale_stock[wiid] = {"qty": clampi(int(we.get("qty", wmx)), 0, wmx), "max": wmx}
	var default_sid := String((_shops[0] as Dictionary).get("shop_id", shop_id))
	_apply_shop_config(default_sid)
	orders.clear()
	contracts.clear()
	credit_profiles.clear()
	claims.clear()
	_claim_order.clear()
	_claim_seq = 0
	claim_closed_total = 0
	bad_debt_total = 0
	quote_history.clear()
	_history_seen.clear()
	_wage_paid_total = 0
	_wage_unpaid_total = 0
	_wage_day = -1
	_restock_spend.clear()
	_restock_day = -1
	restock_failures.clear()
	_service_day = -1
	_service_used.clear()
	log.clear()
	_tx_cache.clear()
	_tx_order.clear()
	_tx_seq = 0
	market_changed.emit()
	orders_changed.emit()


# ---------------------------------------------------------------- 商户经营
func merchant_config(sid: String) -> Dictionary:
	var all: Variant = _merchant_cfg.get("merchants", {})
	if all is Dictionary and (all as Dictionary).has(sid):
		return ((all as Dictionary)[sid] as Dictionary).duplicate(true)
	return {}


func merchant_profile(sid: String) -> Dictionary:
	var cfg := merchant_config(sid)
	var pid := String(cfg.get("profile", "general"))
	var p: Variant = _merchant_profiles.get(pid, {})
	var out: Dictionary = (p as Dictionary).duplicate(true) if p is Dictionary else {}
	# 店铺级轮休：同一套档案（如 general）可能被几家店共用，
	# 轮休日必须按店算，所以商家条目里可以覆盖 closed_weekdays。
	if cfg.has("closed_weekdays"):
		# JSON 数字会解析成 float（0.0），这里统一成 int，
		# 否则 closed_days.has(weekday) 会静默不命中，轮休日形同虚设。
		var days: Array = []
		for raw in cfg["closed_weekdays"]:
			days.append(int(raw))
		out["closed_weekdays"] = days
	if cfg.has("open_minute"):
		out["open_minute"] = int(cfg["open_minute"])
	if cfg.has("close_minute"):
		out["close_minute"] = int(cfg["close_minute"])
	return out


## 0=周一 … 6=周日；只用于营业日规则，不替代世界时间。
func world_weekday() -> int:
	return posmod(int(TimeManager.day_index) + 1, 7)


## 营业状态由世界时间与 merchants.json 计算；UI 只读，不自行判断。
func shop_status(sid: String = "") -> Dictionary:
	var key := sid if sid != "" else shop_id
	var profile := merchant_profile(key)
	if profile.is_empty():
		return {"open": true, "reason": "未配置营业时间，默认开放", "next_open_minutes": -1,
			"on_duty": _on_duty_employees(key).size(), "profile_id": ""}
	var open_min := posmod(int(profile.get("open_minute", 0)), 1440)
	var close_min := posmod(int(profile.get("close_minute", 1440)), 1440)
	var now := posmod(int(TimeManager.total_minutes), 1440)
	var closed_days: Array = profile.get("closed_weekdays", [])
	var weekday := world_weekday()
	if closed_days.has(weekday):
		return {"open": false, "reason": "今日休息", "next_open_minutes": _minutes_until_open(open_min, true),
			"on_duty": 0, "profile_id": String(profile.get("label", ""))}
	var is_open := false
	if open_min == close_min:
		is_open = true
	elif open_min < close_min:
		is_open = now >= open_min and now < close_min
	else:
		is_open = now >= open_min or now < close_min
	if is_open:
		return {"open": true, "reason": "营业中", "next_open_minutes": 0,
			"on_duty": _on_duty_employees(key).size(), "profile_id": String(profile.get("label", ""))}
	var reason := "尚未开门" if now < open_min else "今日已闭店"
	return {"open": false, "reason": reason, "next_open_minutes": _minutes_until_open(open_min, now >= close_min),
		"on_duty": 0, "profile_id": String(profile.get("label", ""))}


func _minutes_until_open(open_min: int, tomorrow: bool) -> int:
	var now := posmod(int(TimeManager.total_minutes), 1440)
	var delta := posmod(open_min - now, 1440)
	if delta == 0:
		return 0
	if tomorrow:
		return delta
	return delta


func next_open_text(sid: String = "") -> String:
	var st := shop_status(sid)
	if bool(st.get("open", false)):
		return "营业中"
	var mins := int(st.get("next_open_minutes", -1))
	if mins < 0:
		return String(st.get("reason", "休息"))
	return "%s · %d 小时 %d 分后开门" % [String(st.get("reason", "闭店")), int(mins / 60), mins % 60]


func _employee_list(sid: String) -> Array:
	var cfg := merchant_config(sid)
	var out: Array = cfg.get("employees", [])
	return out


func _on_duty_employees(sid: String) -> Array:
	var out: Array = []
	var now := posmod(int(TimeManager.total_minutes), 1440)
	for raw in _employee_list(sid):
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		var e: Dictionary = raw
		if String(e.get("status", "active")) != "active":
			continue
		var a := posmod(int(e.get("shift_start", 0)), 1440)
		var b := posmod(int(e.get("shift_end", 1440)), 1440)
		var on := (now >= a and now < b) if a < b else (now >= a or now < b)
		if on:
			out.append(e.duplicate(true))
	return out


func employee_roster(sid: String = "") -> Array:
	var key := sid if sid != "" else shop_id
	var out: Array = []
	for raw in _employee_list(key):
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		var e: Dictionary = (raw as Dictionary).duplicate(true)
		e["on_duty"] = false
		for on in _on_duty_employees(key):
			if String((on as Dictionary).get("id", "")) == String(e.get("id", "")):
				e["on_duty"] = true
		e["shop_id"] = key
		out.append(e)
	return out


func wage_report() -> Dictionary:
	return {"paid_total": _wage_paid_total, "unpaid_total": _wage_unpaid_total}


## 服务吞吐参数：均为待平衡参数，集中在 data/merchants.json 的 service 块。
func service_config() -> Dictionary:
	var raw: Variant = _merchant_cfg.get("service", {})
	return (raw as Dictionary).duplicate(true) if raw is Dictionary else {}


## 当日服务容量：基础额度 + 当班雇员 service_capacity × 每点折算件数。
## 商户配置可用 service_capacity_override 覆盖，仅用于调参与验收。
func service_capacity(sid: String = "") -> int:
	var key := sid if sid != "" else shop_id
	var cfg := merchant_config(key)
	if cfg.has("service_capacity_override"):
		return maxi(0, int(cfg.get("service_capacity_override", 0)))
	var sc := service_config()
	var base := maxi(0, int(sc.get("base_units_per_day", 120)))
	var per := maxi(0, int(sc.get("units_per_capacity", 60)))
	var slots := 0
	for raw in _on_duty_employees(key):
		slots += maxi(0, int((raw as Dictionary).get("service_capacity", 0)))
	return base + slots * per


func _service_sync_day() -> void:
	var today := int(TimeManager.day_index)
	if _service_day == today:
		return
	_service_day = today
	_service_used.clear()


func service_used(sid: String = "") -> int:
	_service_sync_day()
	var key := sid if sid != "" else shop_id
	return maxi(0, int(_service_used.get(key, 0)))


func service_report(sid: String = "") -> Dictionary:
	var key := sid if sid != "" else shop_id
	var cap := service_capacity(key)
	var used := service_used(key)
	return {"shop_id": key, "capacity": cap, "used": used,
		"remaining": maxi(0, cap - used), "on_duty": _on_duty_employees(key).size()}


## 交易前检查吞吐，不写入用量；返回空字符串表示可以服务。
func _service_check(sid: String, qty: int) -> String:
	var rep := service_report(sid)
	if qty <= int(rep.get("remaining", 0)):
		return ""
	return "%s今日服务吞吐只剩 %d 件（当班 %d 人，容量 %d 件），请减少数量或等明日" % [
		shop_name if sid == shop_id else shop_label(sid), int(rep.get("remaining", 0)),
		int(rep.get("on_duty", 0)), int(rep.get("capacity", 0))]


## 成功交易后记账；失败交易不得调用。
func _service_commit(sid: String, qty: int) -> void:
	_service_sync_day()
	var key := sid if sid != "" else shop_id
	_service_used[key] = maxi(0, int(_service_used.get(key, 0))) + maxi(0, qty)


## 工资进入系统账本（不是玩家钱包），守恒核对时单独计入。
func wage_pool_total() -> int:
	return _wage_paid_total


## 每日工资：从商户资金扣到系统工资账本，不进入玩家钱包；资金不足记未付，不产生负余额。
func pay_wages() -> Array:
	var results: Array = []
	var today := int(TimeManager.day_index)
	if _wage_day == today:
		return results
	_wage_day = today
	for sid in shop_ids():
		for raw in _employee_list(String(sid)):
			if typeof(raw) != TYPE_DICTIONARY:
				continue
			var e: Dictionary = raw if raw is Dictionary else {}
			if String(e.get("status", "active")) != "active":
				continue
			var wage := maxi(0, int(e.get("wage_alf", 0)))
			if wage <= 0:
				continue
			if shop_funds(String(sid)) >= wage:
				_add_shop_funds(-wage, String(sid))
				_wage_paid_total += wage
				results.append({"shop": sid, "employee": String(e.get("id", "")), "paid": wage, "unpaid": 0})
			else:
				_wage_unpaid_total += wage
				results.append({"shop": sid, "employee": String(e.get("id", "")), "paid": 0, "unpaid": wage})
	if not results.is_empty():
		market_changed.emit()
	return results


# ---------------------------------------------------------------- 每日刷新
func _on_day_started(day_index: int) -> void:
	_restock_day = -1
	_service_day = -1
	_service_used.clear()
	accrue_claim_interest(day_index)
	resolve_disputes(day_index)
	pay_wages()
	restock_all()
	settle_contracts(day_index)
	expire_due_orders(day_index)
	market_changed.emit()
	orders_changed.emit()


## 每日补货：按商户规则向批发行采购；库存、资金、预算、阈值同时约束。
## 失败只记录原因，不凭空生成库存；同一世界日重复调用不会重复扣预算。
func restock_all(force: bool = false) -> void:
	var today := int(TimeManager.day_index)
	if int(_restock_day) != today:
		_restock_day = today
		_restock_spend.clear()
	for sid_v in _stocks.keys():
		var sid := String(sid_v)
		var cfg := merchant_config(sid)
		var rule: Dictionary = cfg.get("restock", {}) if cfg.get("restock", {}) is Dictionary else {}
		var enabled := bool(rule.get("enabled", true))
		if not enabled and not force:
			_note_restock_fail(sid, "", "规则停用")
			continue
		var budget := maxi(0, int(rule.get("daily_budget_alf", 20000)))
		var spent := int(_restock_spend.get(sid, 0))
		var threshold := clampf(float(rule.get("threshold_ratio", 0.0)), 0.0, 1.0)
		var ledger: Dictionary = _stocks[sid]
		for iid_v in ledger.keys():
			var iid := String(iid_v)
			var e: Dictionary = ledger[iid]
			# 收购位（sell_only）不需要补货：它只记录玩家卖进来的东西
			if String(e.get("side", "")) == "sell_only":
				continue
			var mx := maxi(1, int(e.get("max", 1)))
			var qty := int(e.get("qty", 0))
			if float(qty) / float(mx) >= threshold and qty >= mx:
				continue
			if qty >= mx:
				continue
			var want := mini(mx - qty, int(e.get("restock", 0)))
			if want <= 0:
				_note_restock_fail(sid, iid, "未配置补货量")
				continue
			var cost_unit := wholesale_cost(iid)
			if cost_unit <= 0:
				_note_restock_fail(sid, iid, "没有批发报价")
				continue
			var funds := shop_funds(sid)
			var affordable := int(funds / cost_unit) if cost_unit > 0 else 0
			var budget_left := maxi(0, budget - spent)
			var budget_affordable := int(budget_left / cost_unit)
			var whole_qty := wholesale_stock_of(iid)
			var n := mini(want, mini(affordable, mini(whole_qty, budget_affordable)))
			if n <= 0:
				var why := "采购预算不足"
				if affordable <= 0:
					why = "商户资金不足"
				elif whole_qty <= 0:
					why = "批发行缺货"
				elif budget_affordable <= 0:
					why = "当日补货预算不足"
				_note_restock_fail(sid, iid, why)
				continue
			var total := cost_unit * n
			ledger[iid]["qty"] = qty + n
			_wholesale_stock[iid]["qty"] = whole_qty - n
			_add_shop_funds(-total, sid)
			_wholesale_funds += total
			_restock_spend[sid] = spent + total
			spent += total
			restock_log.append({"day": today, "shop": sid, "item": iid, "qty": n,
				"unit": cost_unit, "total": total})
	while restock_log.size() > 256:
		restock_log.pop_front()
	while restock_failures.size() > 128:
		restock_failures.pop_front()
	market_changed.emit()


func _note_restock_fail(sid: String, item_id: String, reason: String) -> void:
	restock_failures.append({"day": int(TimeManager.day_index), "shop": sid,
		"item": item_id, "reason": reason})
	# 同一商户同一天同一原因只留一条，避免 UI 日志膨胀
	var seen := 0
	for raw in restock_failures:
		var f: Dictionary = raw
		if int(f.get("day", -1)) == int(TimeManager.day_index) and String(f.get("shop", "")) == sid \
				and String(f.get("item", "")) == item_id and String(f.get("reason", "")) == reason:
			seen += 1
	if seen > 1:
		restock_failures.pop_back()


## 批发行供货价：目录买入基准价 × 批发折扣，至少 1 金。
func wholesale_cost(item_id: String) -> int:
	var q := EconomyManager.quote(item_id, 1, "buy")
	var base := int(q.get("base", q.get("unit", 0)))
	if base <= 0:
		base = int(q.get("unit", 0))
	return maxi(1, int(round(float(base) * _wholesale_margin)))


func stock_of_shop(sid: String, item_id: String) -> int:
	var ledger: Dictionary = _stocks.get(sid, {})
	var e: Dictionary = ledger.get(item_id, {})
	return int(e.get("qty", 0))


func stock_items_of(sid: String) -> Array:
	var ledger: Dictionary = _stocks.get(sid, {})
	var out: Array = ledger.keys()
	out.sort()
	return out


func wholesale_items() -> Array:
	var out: Array = _wholesale_stock.keys()
	out.sort()
	return out


func wholesale_stock_of(item_id: String) -> int:
	var e: Dictionary = _wholesale_stock.get(item_id, {})
	return int(e.get("qty", 0)) if not e.is_empty() else 0


func wholesale_funds() -> int:
	return _wholesale_funds


func wholesale_name() -> String:
	return _wholesale_name


## ---------------------------------------------------------------- 玩家摊位
func stock_stall(item_id: String, qty: int, unit_price: int = -1) -> Dictionary:
	if qty <= 0:
		return _fail("数量不对")
	var have := InventoryManager.count_in("bag", item_id)
	if have < qty:
		return _fail("背包里只有 %d 份%s" % [have, InventoryManager.item_name(item_id)])
	var removed := InventoryManager.remove_from("bag", item_id, qty)
	if removed < qty:
		if removed > 0:
			InventoryManager.add_item(item_id, removed)
		return _fail("上架失败，物品未扣除")
	stall_stock[item_id] = int(stall_stock.get(item_id, 0)) + qty
	if unit_price > 0:
		stall_prices[item_id] = unit_price
	market_changed.emit()
	return {"ok": true, "message": "上架 %s x%d" % [InventoryManager.item_name(item_id), qty]}


func withdraw_stall(item_id: String, qty: int) -> Dictionary:
	var have := int(stall_stock.get(item_id, 0))
	if qty <= 0 or have < qty:
		return _fail("摊位上的%s不够" % InventoryManager.item_name(item_id))
	var added := InventoryManager.add_item(item_id, qty)
	if added < qty:
		if added > 0:
			InventoryManager.remove_from("bag", item_id, added)
		return _fail("背包放不下，未下架")
	stall_stock[item_id] = have - qty
	if int(stall_stock[item_id]) <= 0:
		stall_stock.erase(item_id)
	market_changed.emit()
	return {"ok": true, "message": "下架 %s x%d" % [InventoryManager.item_name(item_id), qty]}


func set_stall_price(item_id: String, unit_price: int) -> bool:
	if unit_price <= 0 or not stall_stock.has(item_id):
		return false
	stall_prices[item_id] = unit_price
	market_changed.emit()
	return true


func stall_price(item_id: String) -> int:
	return int(stall_prices.get(item_id, 0))


## 家庭从摊位购买：摊位库存减少、玩家资金增加；tx 幂等。
func buy_from_stall(item_id: String, qty: int, max_unit: int, tx_id: String = "") -> Dictionary:
	var tx := _tx_id(tx_id)
	var cached := _tx_lookup(tx)
	if not cached.is_empty():
		return cached
	var res := _do_stall_buy(item_id, qty, max_unit, tx)
	_tx_store(tx, res)
	return res


func _do_stall_buy(item_id: String, qty: int, max_unit: int, tx: String) -> Dictionary:
	var have := int(stall_stock.get(item_id, 0))
	var unit := stall_price(item_id)
	if qty <= 0 or have < qty or unit <= 0:
		return _fail("摊位上没有足够的%s" % InventoryManager.item_name(item_id))
	if max_unit > 0 and unit > max_unit:
		return _fail("摊位价格高于家庭接受上限")
	var total := unit * qty
	var credit := EconomyManager.credit(total, "stall_sale", tx)
	if not bool(credit.get("ok", false)):
		return _fail("摊位结算失败")
	stall_stock[item_id] = have - qty
	if int(stall_stock[item_id]) <= 0:
		stall_stock.erase(item_id)
	stall_revenue += total
	_log_trade("stall", item_id, qty, {"unit": unit, "total": total}, total, "摊位售出")
	market_changed.emit()
	return {"ok": true, "message": "摊位售出 %s x%d，收入 %s" % [InventoryManager.item_name(item_id), qty,
		EconomyManager.format_money(total)], "total": total, "unit": unit, "qty": qty}


## 家庭从商户购买：商户库存减少、商户资金增加；tx 幂等。
func sell_to_household(shop_sid: String, item_id: String, qty: int, max_unit: int, tx_id: String = "", unit_price: int = -1) -> Dictionary:
	var tx := _tx_id(tx_id)
	var cached := _tx_lookup(tx)
	if not cached.is_empty():
		return cached
	var res := _do_household_buy(shop_sid, item_id, qty, max_unit, tx, unit_price)
	_tx_store(tx, res)
	return res


func _do_household_buy(shop_sid: String, item_id: String, qty: int, max_unit: int, tx: String, unit_price: int = -1) -> Dictionary:
	if qty <= 0 or not _stocks.has(shop_sid):
		return _fail("购买参数不对")
	var ledger: Dictionary = _stocks[shop_sid]
	if not ledger.has(item_id) or int((ledger[item_id] as Dictionary).get("qty", 0)) < qty:
		return _fail("%s 没有足够的%s" % [shop_label(shop_sid), InventoryManager.item_name(item_id)])
	var q := quote(item_id, qty, "buy")
	var unit := unit_price if unit_price > 0 else int(q.get("unit", 0))
	if unit <= 0:
		return _fail("没有有效报价")
	if max_unit > 0 and unit > max_unit:
		return _fail("价格高于家庭接受上限")
	(ledger[item_id] as Dictionary)["qty"] = int((ledger[item_id] as Dictionary).get("qty", 0)) - qty
	_add_shop_funds(unit * qty, shop_sid)
	market_changed.emit()
	return {"ok": true, "unit": unit, "total": unit * qty, "qty": qty,
		"message": "家庭从%s购入 %s x%d" % [shop_label(shop_sid), InventoryManager.item_name(item_id), qty]}


## 商户间转移：库存与资金同时移动，任一侧不足整笔失败。
func transfer_stock(from_sid: String, to_sid: String, item_id: String, qty: int, unit_price: int) -> Dictionary:
	if qty <= 0 or unit_price < 0:
		return _fail("转移参数不对")
	if from_sid == to_sid or not _stocks.has(from_sid) or not _stocks.has(to_sid):
		return _fail("商户不存在或相同")
	var src: Dictionary = _stocks[from_sid]
	var dst: Dictionary = _stocks[to_sid]
	if not src.has(item_id) or int((src[item_id] as Dictionary).get("qty", 0)) < qty:
		return _fail("调出方库存不足")
	if not dst.has(item_id):
		dst[item_id] = {"qty": 0, "max": int((src[item_id] as Dictionary).get("max", qty)), "restock": 0}
	var total := qty * unit_price
	if shop_funds(to_sid) < total:
		return _fail("调入方资金不足")
	(src[item_id] as Dictionary)["qty"] = int((src[item_id] as Dictionary).get("qty", 0)) - qty
	(dst[item_id] as Dictionary)["qty"] = int((dst[item_id] as Dictionary).get("qty", 0)) + qty
	_add_shop_funds(total, from_sid)
	_add_shop_funds(-total, to_sid)
	_log_trade("transfer", item_id, qty, {"unit": unit_price, "total": total}, 0, "商户调拨")
	market_changed.emit()
	return {"ok": true, "message": "%s → %s：%s x%d，%s" % [shop_label(from_sid), shop_label(to_sid),
		InventoryManager.item_name(item_id), qty, EconomyManager.format_money(total)],
		"total": total, "qty": qty}


# ---------------------------------------------------------------- 商户
func _apply_shop_config(sid: String) -> void:
	for raw in _shops:
		var shop: Dictionary = raw
		if String(shop.get("shop_id", "")) != sid:
			continue
		shop_id = sid
		shop_name = String(shop.get("name", sid))
		shop_kind = String(shop.get("kind", "seller"))
		stock = _stocks.get(sid, {})
		return


func shop_ids() -> Array:
	var out: Array = []
	for raw in _shops:
		out.append(String((raw as Dictionary).get("shop_id", "")))
	return out


## 商户可用资金：玩家买入时流入，玩家卖出/订单结算时流出。
func shop_funds(sid: String = "") -> int:
	var key := sid if sid != "" else shop_id
	return int(_funds.get(key, 0))


func _add_shop_funds(delta: int, sid: String = "") -> void:
	var key := sid if sid != "" else shop_id
	_funds[key] = int(_funds.get(key, 0)) + delta


func shop_label(sid: String = "") -> String:
	var target := sid if sid != "" else shop_id
	for raw in _shops:
		var shop: Dictionary = raw
		if String(shop.get("shop_id", "")) == target:
			return String(shop.get("name", target))
	return target


func is_buyer_shop() -> bool:
	return shop_kind == "buyer"


## 入口 → 商户：同一间「shop」室内在农场与村镇是两家不同的店。
## 映射写在 market.json 的 entry{map_id,room}，不在玩家脚本里写死，
## 这样加第三家店只改配置，不改代码。
func shop_for_entry(map_id: String, room: String) -> String:
	ensure_loaded()
	for raw in _shops:
		var shop: Dictionary = raw
		var e: Variant = shop.get("entry", {})
		if typeof(e) != TYPE_DICTIONARY:
			continue
		var em := String((e as Dictionary).get("map_id", ""))
		var er := String((e as Dictionary).get("room", ""))
		if em == map_id and er == room:
			return String(shop.get("shop_id", ""))
	return ""


## 进屋前定商户：查不到映射就保持当前商户，不强行切换。
func enter_shop_for(map_id: String, room: String) -> bool:
	var sid := shop_for_entry(map_id, room)
	if sid == "":
		return false
	return select_shop(sid)


## 切换当前商户：只切账本视图，不改资金、订单或交易日志。
func select_shop(sid: String) -> bool:
	if not _stocks.has(sid):
		return false
	_apply_shop_config(sid)
	market_changed.emit()
	return true


# ---------------------------------------------------------------- 库存查询
func stock_entry(item_id: String) -> Dictionary:
	return stock.get(item_id, {})


func is_tracked(item_id: String) -> bool:
	return stock.has(item_id)


func stock_of(item_id: String) -> int:
	var e := stock_entry(item_id)
	if e.is_empty():
		return -1  # 不限量（家具等目录商品）
	return int(e.get("qty", 0))


func is_sold_out(item_id: String) -> bool:
	var e := stock_entry(item_id)
	return not e.is_empty() and int(e.get("qty", 0)) <= 0


func stock_text(item_id: String) -> String:
	var e := stock_entry(item_id)
	if e.is_empty():
		return "不限量"
	if int(e.get("qty", 0)) <= 0:
		return "售罄"
	return "库存 %d/%d" % [int(e.get("qty", 0)), int(e.get("max", 0))]


## 货架商品（有库存登记的那些），行情板 / 商店用
func shop_items() -> Array:
	var out: Array = []
	for iid in stock.keys():
		var e0: Dictionary = stock[iid]
		if String(e0.get("side", "")) == "sell_only":
			continue
		out.append(String(iid))
	out.sort()
	return out


## 供需系数：库存越少，买价越高、收购价越低（可解释，不用随机数）
func supply_factor(item_id: String, side: String) -> float:
	var e := stock_entry(item_id)
	if e.is_empty():
		return 1.0
	var mx := maxi(1, int(e.get("max", 1)))
	var ratio := clampf(float(e.get("qty", 0)) / float(mx), 0.0, 1.0)
	var span := 0.10
	var price_cfg: Dictionary = _config.get("price", {})
	if price_cfg.has("supply_span"):
		span = float(price_cfg.get("supply_span", 0.10))
	if side == "buy":
		return clampf(1.0 + span * (1.0 - ratio), 0.85, 1.15)
	return clampf(1.0 - span * 0.8 * (1.0 - ratio), 0.85, 1.15)


# ---------------------------------------------------------------- 报价（统一入口，实现在 EconomyManager）
func quote(item_id: String, qty: int = 1, side: String = "sell", extra: Dictionary = {}) -> Dictionary:
	var q := EconomyManager.quote(item_id, qty, side, extra)
	# v1.53.0：仓库记账台 / 作坊样品架这类陈设抬高卖出价（预览与成交走同一条路，不会对不上）
	if side != "buy" and not q.is_empty():
		var mult := 1.0
		if FurnitureManager != null and FurnitureManager.has_method("sell_mult"):
			mult = float(FurnitureManager.sell_mult())
		if mult > 1.0:
			var unit0 := int(q.get("unit", 0))
			var total0 := int(q.get("total", 0))
			var unit1 := int(round(float(unit0) * mult))
			q = q.duplicate(true)
			q["unit_base"] = unit0
			q["unit"] = unit1
			q["total"] = unit1 * maxi(1, qty)
			q["furniture_mult"] = mult
			if total0 == 0:
				q["total"] = 0
	_record_quote(item_id, q, side)
	return q


## 报价历史只记录 EconomyManager 真实返回的报价；按 quote_id 去重，不补造旧数据。
func _record_quote(item_id: String, q: Dictionary, side: String) -> void:
	if q.is_empty():
		return
	var qid := String(q.get("quote_id", ""))
	if qid == "":
		return
	var key := "%s|%s|%s|%s" % [shop_id, item_id, side, qid]
	if _history_seen.has(key):
		return
	_history_seen[key] = true
	var entry := {
		"item_id": item_id,
		"shop_id": shop_id,
		"world_minutes": int(TimeManager.world_minutes_total),
		"day_index": int(TimeManager.day_index),
		"unit": int(q.get("unit", 0)),
		"version": int(q.get("version", 0)),
		"side": "buy" if side == "buy" else "sell",
		"quote_id": qid,
		"source": "quote",
	}
	var arr: Array = quote_history.get(item_id, [])
	arr.append(entry)
	while arr.size() > QUOTE_HISTORY_PER_ITEM:
		var old: Dictionary = arr.pop_front()
		_history_seen.erase("%s|%s|%s|%s" % [String(old.get("shop_id", "")), item_id,
			String(old.get("side", "")), String(old.get("quote_id", ""))])
	quote_history[item_id] = arr
	while _quote_history_count() > QUOTE_HISTORY_CAP:
		_trim_oldest_history()


func _quote_history_count() -> int:
	var n := 0
	for k in quote_history.keys():
		n += (quote_history[k] as Array).size()
	return n


func _trim_oldest_history() -> void:
	var oldest_item := ""
	var oldest_at := 1 << 60
	for k in quote_history.keys():
		var arr: Array = quote_history[k]
		if arr.is_empty():
			quote_history.erase(k)
			continue
		if int((arr[0] as Dictionary).get("world_minutes", 0)) < oldest_at:
			oldest_at = int((arr[0] as Dictionary).get("world_minutes", 0))
			oldest_item = String(k)
	if oldest_item == "":
		return
	var a: Array = quote_history[oldest_item]
	if not a.is_empty():
		var old: Dictionary = a.pop_front()
		_history_seen.erase("%s|%s|%s|%s" % [String(old.get("shop_id", "")), oldest_item,
			String(old.get("side", "")), String(old.get("quote_id", ""))])
	if a.is_empty():
		quote_history.erase(oldest_item)
	else:
		quote_history[oldest_item] = a


## 报价历史视图：只读，区分买入/卖出；当前价另由 quote() 返回。
func quote_history_view(item_id: String, limit: int = 12) -> Array:
	var arr: Array = quote_history.get(item_id, [])
	var out: Array = []
	var i := arr.size() - 1
	while i >= 0 and out.size() < maxi(1, limit):
		out.append((arr[i] as Dictionary).duplicate(true))
		i -= 1
	return out


# ---------------------------------------------------------------- 交易（幂等）
func _tx_id(tx_id: String) -> String:
	if tx_id != "":
		return tx_id
	_tx_seq += 1
	return "t_%d_%d_%d" % [int(TimeManager.day_index), int(TimeManager.world_minutes_total), _tx_seq]


func _tx_lookup(tx: String) -> Dictionary:
	var cached: Dictionary = _tx_cache.get(tx, {})
	if cached.is_empty():
		return {}
	var out := cached.duplicate(true)
	out["repeat"] = true
	out["message"] = "%s（重复请求已忽略）" % String(out.get("message", ""))
	return out


func _tx_store(tx: String, res: Dictionary) -> void:
	_tx_cache[tx] = res.duplicate(true)
	_tx_order.append(tx)
	while _tx_order.size() > TX_CACHE_CAP:
		var old := String(_tx_order.pop_front())
		_tx_cache.erase(old)


func _fail(msg: String) -> Dictionary:
	return {"ok": false, "message": msg, "gained": 0, "spent": 0}


## 目录已登记的商品必须同时满足 enabled / tradeable / 方向能力；未登记旧物品沿用原逻辑。
func _catalog_allows(item_id: String, side: String) -> bool:
	if not EconomyManager.is_registered(item_id):
		return true
	return EconomyManager.is_tradeable(item_id, side)


## 买入：先验库存与资金，任一步失败都不产生部分交易
func buy(item_id: String, qty: int = 1, tx_id: String = "") -> Dictionary:
	var tx := _tx_id(tx_id)
	var cached := _tx_lookup(tx)
	if not cached.is_empty():
		return cached
	var res := _do_buy(item_id, qty, tx)
	res["tx"] = tx
	_tx_store(tx, res)
	return res


func _do_buy(item_id: String, qty: int, tx: String = "") -> Dictionary:
	if qty <= 0:
		return _fail("数量不对")
	var st := shop_status()
	if not bool(st.get("open", true)):
		return _fail("%s现在%s，%s" % [shop_name, String(st.get("reason", "闭店")), next_open_text()])
	var svc := _service_check(shop_id, qty)
	if svc != "":
		return _fail(svc)
	var d := InventoryManager.get_def(item_id)
	if d.is_empty():
		return _fail("商店没有这件东西：%s" % item_id)
	if not _catalog_allows(item_id, "buy"):
		return _fail("%s 未开放购买" % InventoryManager.item_name(item_id))
	var nm := InventoryManager.item_name(item_id)
	if is_sold_out(item_id):
		return _fail("%s 今天已售罄，等明天补货" % nm)
	var e := stock_entry(item_id)
	if not e.is_empty() and int(e.get("qty", 0)) < qty:
		return _fail("%s 只剩 %d 件" % [nm, int(e.get("qty", 0))])
	var q := quote(item_id, qty, "buy")
	var total := int(q.get("total", 0))
	if total <= 0:
		return _fail("%s 没有有效报价" % nm)
	if not EconomyManager.can_afford(total):
		return _fail("资金不足：需要 %s" % EconomyManager.format_money(total))
	if not EconomyManager.spend(total, "market_buy", tx):
		return _fail("资金不足：需要 %s" % EconomyManager.format_money(total))
	var added := InventoryManager.add_item(item_id, qty)
	if added < qty:
		# 背包放不下：整笔回滚，不留部分交易
		if added > 0:
			InventoryManager.remove_from("bag", item_id, added)
		EconomyManager.earn(total, "market_refund")
		return _fail("背包放不下 %s x%d" % [nm, qty])
	if not e.is_empty():
		e["qty"] = maxi(0, int(e.get("qty", 0)) - qty)
	_add_shop_funds(total)
	_service_commit(shop_id, qty)
	var msg := "买入 %s x%d，花费 %s" % [nm, qty, EconomyManager.format_money(total)]
	GameManager.notify(msg)
	_log_trade("shop", item_id, qty, q, -total, "买入")
	market_changed.emit()
	return {"ok": true, "message": msg, "gained": 0, "spent": total, "quote": q, "added": added}


## 卖出：只收农产品；报价由 EconomyManager 统一给，卖出后回补商店库存
func sell(item_id: String, qty: int = 1, tx_id: String = "") -> Dictionary:
	var tx := _tx_id(tx_id)
	var cached := _tx_lookup(tx)
	if not cached.is_empty():
		return cached
	var res := _do_sell(item_id, qty, tx)
	res["tx"] = tx
	_tx_store(tx, res)
	return res


func _do_sell(item_id: String, qty: int, tx: String = "") -> Dictionary:
	if qty <= 0:
		return _fail("数量不对")
	var st := shop_status()
	if not bool(st.get("open", true)):
		return _fail("%s现在%s，%s" % [shop_name, String(st.get("reason", "闭店")), next_open_text()])
	var svc := _service_check(shop_id, qty)
	if svc != "":
		return _fail(svc)
	var d := InventoryManager.get_def(item_id)
	var dtype := String(d.get("type", ""))
	if dtype != "produce" and dtype != "crafted":
		return _fail("这里只收农产品与加工品")  # 种子/工具/家具不回收
	if not _catalog_allows(item_id, "sell"):
		return _fail("%s 未开放收购" % InventoryManager.item_name(item_id))
	var have := InventoryManager.count_in("bag", item_id)
	if have <= 0:
		return _fail("背包里没有%s" % InventoryManager.item_name(item_id))
	if have < qty:
		return _fail("背包里只有 %d 份%s，整笔交易已取消" % [have, InventoryManager.item_name(item_id)])
	var n := qty
	# M3：商户收货架有上限。剩余位置不够就整笔拒绝，绝不允许「货被吞、钱照给」
	var rack := stock_entry(item_id)
	if not rack.is_empty():
		var room := int(rack.get("max", 1)) - int(rack.get("qty", 0))
		if room < n:
			return _fail("%s 的%s收货架只剩 %d 个位置，整笔交易已取消" % [shop_name, InventoryManager.item_name(item_id), maxi(0, room)])
	# 品质进价：卖出的是背包里最好那一档；未定级商品系数为 1.0，行为与旧版一致
	var q_rank := InventoryManager.quality_in("bag", item_id)
	var q := quote(item_id, n, "sell", {"quality_mult": InventoryManager.quality_price_factor(q_rank)})
	var gained := int(q.get("total", 0))
	if gained > 0 and shop_funds() < gained:
		return _fail("%s 资金周转不足，暂时收不了这么多" % shop_name)
	var removed := InventoryManager.remove_from("bag", item_id, n)
	if removed < n:
		if removed > 0:
			InventoryManager.add_item(item_id, removed)
		return _fail("扣除失败，交易已取消")
	if gained > 0:
		EconomyManager.earn(gained, "market_sell", tx)
		_add_shop_funds(-gained)
	var e := stock_entry(item_id)
	if not e.is_empty():
		e["qty"] = mini(int(e.get("max", 1)), int(e.get("qty", 0)) + n)
	_service_commit(shop_id, n)
	var msg := "售出 %s x%d，收入 %s" % [InventoryManager.item_name(item_id), n, EconomyManager.format_money(gained)]
	GameManager.notify(msg)
	_log_trade("shop", item_id, n, q, gained, "售出")
	market_changed.emit()
	return {"ok": true, "message": msg, "gained": gained, "spent": 0, "quote": q, "sold": n}


# ---------------------------------------------------------------- 多商品批量交易
## 把 [{id, qty}] 合并成唯一商品清单；同一商品重复出现按数量相加。
## 任一数量非法、商品为空，整笔请求直接拒绝。
func normalize_batch(items: Array) -> Dictionary:
	var qty_by_id: Dictionary = {}
	var order: Array = []
	for raw in items:
		if typeof(raw) != TYPE_DICTIONARY:
			return {"ok": false, "message": "批量条目格式不对"}
		var d: Dictionary = raw
		var iid := String(d.get("id", ""))
		var qty := int(d.get("qty", 0))
		if iid == "":
			return {"ok": false, "message": "批量条目缺少商品 ID"}
		if qty <= 0:
			return {"ok": false, "message": "%s 的数量必须大于 0" % InventoryManager.item_name(iid)}
		if not qty_by_id.has(iid):
			qty_by_id[iid] = 0
			order.append(iid)
		qty_by_id[iid] = int(qty_by_id[iid]) + qty
	return {"ok": true, "order": order, "qty": qty_by_id, "message": ""}


## 统一预检：营业状态、商品、目录方向、库存/背包、总价、资金/商户周转。
## 不扣钱、不扣货，可安全用于 UI 预览。
func preview_batch(items: Array, side: String = "buy") -> Dictionary:
	var norm := normalize_batch(items)
	if not bool(norm.get("ok", false)):
		return _fail(String(norm.get("message", "批量请求无效")))
	if side != "buy" and side != "sell":
		return _fail("批量方向只能是 buy 或 sell")
	var st := shop_status()
	if not bool(st.get("open", true)):
		return _fail("%s现在%s，%s" % [shop_name, String(st.get("reason", "闭店")), next_open_text()])
	var batch_qty := 0
	for raw_q in norm.get("qty", {}).values():
		batch_qty += int(raw_q)
	var svc := _service_check(shop_id, batch_qty)
	if svc != "":
		return _fail(svc)
	var order: Array = norm.get("order", [])
	var qty_by_id: Dictionary = norm.get("qty", {})
	var lines: Array = []
	var total := 0
	var total_qty := 0
	for raw_id in order:
		var iid := String(raw_id)
		var qty := int(qty_by_id.get(iid, 0))
		var d := InventoryManager.get_def(iid)
		var nm := InventoryManager.item_name(iid)
		if d.is_empty():
			return _fail("商店没有这件东西：%s" % iid)
		if not _catalog_allows(iid, side):
			return _fail("%s 未开放%s" % [nm, "购买" if side == "buy" else "收购"])
		if side == "buy":
			if is_sold_out(iid):
				return _fail("%s 今天已售罄，整笔交易已取消" % nm)
			var e := stock_entry(iid)
			if not e.is_empty() and int(e.get("qty", 0)) < qty:
				return _fail("%s 只剩 %d 件，整笔交易已取消" % [nm, int(e.get("qty", 0))])
		else:
			var dtype := String(d.get("type", ""))
			if dtype != "produce" and dtype != "crafted":
				return _fail("%s 不在这里收购" % nm)
			var have := InventoryManager.count_in("bag", iid)
			if have < qty:
				return _fail("背包里只有 %d 份%s，整笔交易已取消" % [have, nm])
		var q := quote(iid, qty, side)
		if q.is_empty():
			return _fail("%s 没有有效报价" % nm)
		var line_total := int(q.get("total", 0))
		total += line_total
		total_qty += qty
		lines.append({"id": iid, "name": nm, "qty": qty, "unit": int(q.get("unit", 0)),
			"total": line_total, "quote": q})
	if side == "buy":
		if not EconomyManager.can_afford(total):
			return _fail("资金不足：需要 %s" % EconomyManager.format_money(total))
	else:
		if total > 0 and shop_funds() < total:
			return _fail("%s 资金周转不足，暂时收不了这么多" % shop_name)
	return {"ok": true, "side": side, "lines": lines, "total": total,
		"total_qty": total_qty, "item_count": lines.size(), "message": ""}


## 批量购买：一次扣款、一次交货；任一商品放不下就整笔回滚。
func buy_batch(items: Array, tx_id: String = "") -> Dictionary:
	var tx := _tx_id(tx_id)
	var cached := _tx_lookup(tx)
	if not cached.is_empty():
		return cached
	var p := preview_batch(items, "buy")
	if not bool(p.get("ok", false)):
		var bad := _fail(String(p.get("message", "批量购买失败")))
		bad["tx"] = tx
		_tx_store(tx, bad)
		return bad
	var total := int(p.get("total", 0))
	if not EconomyManager.spend(total, "market_buy_batch", tx):
		var no_money := _fail("资金不足：需要 %s" % EconomyManager.format_money(total))
		no_money["tx"] = tx
		_tx_store(tx, no_money)
		return no_money
	var added: Array = []
	for raw_line in p.get("lines", []):
		var line: Dictionary = raw_line
		var iid := String(line.get("id", ""))
		var qty := int(line.get("qty", 0))
		var got := InventoryManager.add_item(iid, qty)
		if got < qty:
			if got > 0:
				InventoryManager.remove_from("bag", iid, got)
			for raw_a in added:
				var a: Dictionary = raw_a
				InventoryManager.remove_from("bag", String(a.get("id", "")), int(a.get("qty", 0)))
			EconomyManager.earn(total, "market_refund_batch")
			var res := _fail("背包放不下 %s，整笔交易已取消" % InventoryManager.item_name(iid))
			res["tx"] = tx
			_tx_store(tx, res)
			return res
		added.append({"id": iid, "qty": qty})
	for raw_line2 in p.get("lines", []):
		var line2: Dictionary = raw_line2
		var e2 := stock_entry(String(line2.get("id", "")))
		if not e2.is_empty():
			e2["qty"] = maxi(0, int(e2.get("qty", 0)) - int(line2.get("qty", 0)))
	_add_shop_funds(total)
	_service_commit(shop_id, int(p.get("total_qty", 0)))
	var msg := "批量买入 %d 种 / %d 件，共 %s" % [int(p.get("item_count", 0)),
		int(p.get("total_qty", 0)), EconomyManager.format_money(total)]
	GameManager.notify(msg)
	_log_batch("buy", p, -total)
	market_changed.emit()
	var ok := {"ok": true, "message": msg, "gained": 0, "spent": total,
		"total": total, "lines": p.get("lines", []), "tx": tx}
	_tx_store(tx, ok)
	return ok


## 批量出售：先把所有商品从背包扣除，任一失败即回滚；再一次入账、一次回补商户库存。
func sell_batch(items: Array, tx_id: String = "") -> Dictionary:
	var tx := _tx_id(tx_id)
	var cached := _tx_lookup(tx)
	if not cached.is_empty():
		return cached
	var p := preview_batch(items, "sell")
	if not bool(p.get("ok", false)):
		var bad := _fail(String(p.get("message", "批量出售失败")))
		bad["tx"] = tx
		_tx_store(tx, bad)
		return bad
	var removed: Array = []
	for raw_line in p.get("lines", []):
		var line: Dictionary = raw_line
		var iid := String(line.get("id", ""))
		var qty := int(line.get("qty", 0))
		var took := InventoryManager.remove_from("bag", iid, qty)
		if took < qty:
			for raw_r in removed:
				var r: Dictionary = raw_r
				InventoryManager.add_item(String(r.get("id", "")), int(r.get("qty", 0)))
			if took > 0:
				InventoryManager.add_item(iid, took)
			var res := _fail("扣除 %s 失败，整笔交易已取消" % InventoryManager.item_name(iid))
			res["tx"] = tx
			_tx_store(tx, res)
			return res
		removed.append({"id": iid, "qty": qty})
	var total := int(p.get("total", 0))
	if total > 0:
		EconomyManager.earn(total, "market_sell_batch", tx)
		_add_shop_funds(-total)
	for raw_line2 in p.get("lines", []):
		var line2: Dictionary = raw_line2
		var e2 := stock_entry(String(line2.get("id", "")))
		if not e2.is_empty():
			e2["qty"] = mini(int(e2.get("max", 1)), int(e2.get("qty", 0)) + int(line2.get("qty", 0)))
	_service_commit(shop_id, int(p.get("total_qty", 0)))
	var msg := "批量出售 %d 种 / %d 件，收入 %s" % [int(p.get("item_count", 0)),
		int(p.get("total_qty", 0)), EconomyManager.format_money(total)]
	GameManager.notify(msg)
	_log_batch("sell", p, total)
	market_changed.emit()
	var ok := {"ok": true, "message": msg, "gained": total, "spent": 0,
		"total": total, "lines": p.get("lines", []), "tx": tx}
	_tx_store(tx, ok)
	return ok


func _log_batch(side: String, preview: Dictionary, money_delta: int) -> void:
	var lines: Array = []
	for raw in preview.get("lines", []):
		var l: Dictionary = raw
		lines.append({"item": String(l.get("id", "")), "count": int(l.get("qty", 0)),
			"unit": int(l.get("unit", 0)), "total": int(l.get("total", 0))})
	_log_trade("shop", "", int(preview.get("total_qty", 0)),
		{"unit": 0, "total": absi(money_delta), "quote_id": ""}, money_delta,
		"批量买入" if side == "buy" else "批量出售", lines)


# ---------------------------------------------------------------- 收购订单
func _template(order_id: String) -> Dictionary:
	for t in templates:
		var d: Dictionary = t
		if String(d.get("id", "")) == order_id:
			return d.duplicate(true)
	return {}


## 已接受订单的权威条款：优先读接受时快照；旧档无快照才回退当前模板。
func _order_data(order_id: String) -> Dictionary:
	var rec: Dictionary = orders.get(order_id, {})
	if rec.has("snapshot") and rec["snapshot"] is Dictionary:
		return (rec["snapshot"] as Dictionary).duplicate(true)
	return _template(order_id)


func template_ids() -> Array:
	var out: Array = []
	for t in templates:
		out.append(String((t as Dictionary).get("id", "")))
	return out


func order_title(order_id: String) -> String:
	var rec: Dictionary = orders.get(order_id, {})
	if rec.has("snapshot") and rec["snapshot"] is Dictionary:
		var snap_title := String((rec["snapshot"] as Dictionary).get("title", ""))
		if snap_title != "":
			return snap_title
	var t := _template(order_id)
	if t.is_empty():
		return order_id
	var title := String(t.get("title", ""))
	if title != "":
		return title
	return "%s收购%s" % [String(t.get("publisher", "镇上")), InventoryManager.item_name(String(t.get("item", "")))]


func can_repeat(order_id: String) -> bool:
	return bool(_order_data(order_id).get("repeat", true))


func cooldown_of(order_id: String) -> int:
	var t := _order_data(order_id)
	return maxi(0, int(t.get("cooldown_days", DEFAULT_COOLDOWN_DAYS)))


## 订单状态：存档里只存接受/完成记录，过期与再次可接由当前世界日现算
func status_of(order_id: String) -> String:
	var t := _order_data(order_id)
	if t.is_empty():
		return ""
	var rec: Dictionary = orders.get(order_id, {})
	if rec.is_empty():
		return "AVAILABLE"
	var st := String(rec.get("status", "AVAILABLE"))
	var today := int(TimeManager.day_index)
	match st:
		"ACCEPTED", "IN_PROGRESS":
			if today > int(rec.get("deadline_day", 0)):
				return "EXPIRED"
			return st
		"COMPLETED":
			if can_repeat(order_id) and today >= int(rec.get("completed_day", 0)) + cooldown_of(order_id):
				return "AVAILABLE"
			return "COMPLETED"
		"EXPIRED":
			var since := int(rec.get("expired_day", rec.get("deadline_day", today)))
			if can_repeat(order_id) and today >= since + cooldown_of(order_id):
				return "AVAILABLE"
			return "EXPIRED"
		"CANCELLED":
			if can_repeat(order_id) and today >= int(rec.get("cancelled_day", today)) + cooldown_of(order_id):
				return "AVAILABLE"
			return "CANCELLED"
		_:
			return st


func status_name(st: String) -> String:
	return String(STATUS_NAMES.get(st, st))


## 单个订单的展示数据（含真实进度）
func order_view(order_id: String) -> Dictionary:
	var t := _order_data(order_id)
	if t.is_empty():
		return {}
	var item := String(t.get("item", ""))
	var need := maxi(1, int(t.get("count", 1)))
	var rec: Dictionary = orders.get(order_id, {})
	var st := status_of(order_id)
	var have := InventoryManager.count_in("bag", item)
	var delivered := clampi(int(rec.get("delivered", 0)), 0, need)
	var remaining := maxi(0, need - delivered)
	var out := {
		"id": order_id,
		"title": order_title(order_id),
		"publisher": String(t.get("publisher", "")),
		"item": item,
		"item_name": InventoryManager.item_name(item),
		"need": need,
		"reward": int(t.get("reward", 0)),
		"days": int(t.get("days", 3)),
		"status": st,
		"status_name": status_name(st),
		"have": have,
		"delivered": delivered,
		"remaining": remaining,
		"ready": remaining > 0 and have >= remaining,
		"reward_paid": maxi(0, int(rec.get("paid_reward", 0))),
		"deadline_day": int(rec.get("deadline_day", -1)),
		"days_left": int(rec.get("deadline_day", -1)) - int(TimeManager.day_index),
		"repeat": can_repeat(order_id),
	}
	return out


## 当前允许同时进行中的订单数（配置缺失时用默认 2）
func max_active_orders() -> int:
	var limits: Dictionary = _config.get("order_limits", {})
	return maxi(1, int(limits.get("max_active", DEFAULT_MAX_ACTIVE_ORDERS)))


## 已经接下、尚未交付完 / 未过期的订单数
func active_order_count() -> int:
	var n := 0
	for oid in orders.keys():
		var st := status_of(String(oid))
		if st == "ACCEPTED" or st == "IN_PROGRESS":
			n += 1
	return n


func can_accept_more() -> bool:
	return active_order_count() < max_active_orders()


## 订单板三栏：可接 / 进行中 / 已完成或过期
func orders_view() -> Dictionary:
	var out := {"available": [], "active": [], "done": [],
		"limit": max_active_orders(), "active_count": active_order_count(),
		"full": not can_accept_more()}
	for t in templates:
		var oid := String((t as Dictionary).get("id", ""))
		if oid == "":
			continue
		var v := order_view(oid)
		match String(v.get("status", "")):
			"AVAILABLE":
				out["available"].append(v)
			"ACCEPTED", "IN_PROGRESS":
				out["active"].append(v)
			_:
				if not orders.has(oid):
					out["available"].append(v)  # 未接过的订单一律可接
				else:
					out["done"].append(v)
	return out


func accept_order(order_id: String, tx_id: String = "") -> Dictionary:
	var tx := _tx_id(tx_id)
	var cached := _tx_lookup(tx)
	if not cached.is_empty():
		return cached
	var t := _template(order_id)
	if t.is_empty():
		return _fail("没有这个订单")
	var st := status_of(order_id)
	if st != "AVAILABLE":
		return _fail("这个订单现在接不了（%s）" % status_name(st))
	# 并发上限：先算已有进行中订单（当前这单还没写进 orders，不会被算进去）
	var active := active_order_count()
	var limit := max_active_orders()
	if active >= limit:
		return _fail("手上有 %d 单没交完（上限 %d），先交一单或取消一单再来接" % [active, limit])
	var days := maxi(1, int(t.get("days", 3)))
	orders[order_id] = {
		"status": "ACCEPTED",
		"accepted_day": int(TimeManager.day_index),
		"accepted_minutes": int(TimeManager.world_minutes_total),
		"deadline_day": int(TimeManager.day_index) + days,
		"completed_day": -1,
		"delivered": 0,
		"tx": tx,
		# 接单即锁定商品、数量、奖励、期限和配置版本，后续模板改价不影响本单。
		"snapshot": {
			"order_id": order_id,
			"title": order_title(order_id),
			"publisher": String(t.get("publisher", "")),
			"item": String(t.get("item", "")),
			"count": maxi(1, int(t.get("count", 1))),
			"reward": maxi(0, int(t.get("reward", 0))),
			"days": days,
			"repeat": bool(t.get("repeat", true)),
			"cooldown_days": maxi(0, int(t.get("cooldown_days", DEFAULT_COOLDOWN_DAYS))),
			"config_version": int(_config.get("version", 1)),
		},
	}
	var msg := "接下了%s：%s x%d（%d 天内交付）" % [
		order_title(order_id), InventoryManager.item_name(String(t.get("item", ""))), int(t.get("count", 1)), days]
	GameManager.notify(msg)
	JournalManager.log_event("order", "order_accepted", {"a": order_title(order_id)}, order_id, true,
		"order_accept:%s:%d" % [order_id, int(TimeManager.day_index)])
	orders_changed.emit()
	var res := {"ok": true, "message": msg, "order": order_view(order_id), "tx": tx}
	_tx_store(tx, res)
	return res


## 交付：只扣一次背包、只发一次奖励；过期不扣物品
func deliver_order(order_id: String, tx_id: String = "", qty: int = 0) -> Dictionary:
	var tx := _tx_id(tx_id)
	var cached := _tx_lookup(tx)
	if not cached.is_empty():
		return cached
	var res := _do_deliver(order_id, tx, qty)
	_tx_store(tx, res)
	return res


func _do_deliver(order_id: String, tx: String, qty: int = 0) -> Dictionary:
	var t := _order_data(order_id)
	if t.is_empty():
		return _fail("没有这个订单")
	var st := status_of(order_id)
	if st == "EXPIRED":
		orders[order_id]["status"] = "EXPIRED"
		orders[order_id]["expired_day"] = int(TimeManager.day_index)
		orders_changed.emit()
		return _fail("订单已过期，物品不会被扣")
	if st != "ACCEPTED" and st != "IN_PROGRESS":
		return _fail("这个订单现在不能交付（%s）" % status_name(st))
	var item := String(t.get("item", ""))
	var need := maxi(1, int(t.get("count", 1)))
	var rec: Dictionary = orders.get(order_id, {})
	var delivered_before := clampi(int(rec.get("delivered", 0)), 0, need)
	var remaining := need - delivered_before
	if remaining <= 0:
		return _fail("这个订单已经交付完")
	var n := remaining if qty <= 0 else clampi(qty, 1, remaining)
	var have := InventoryManager.count_in("bag", item)
	if have < n:
		return _fail("背包里只有 %d 份%s，这次要交 %d 份" % [have, InventoryManager.item_name(item), n])
	# 品质/耐储溢价：良种收成在订单里更值钱；完成「选种」研究后再加一档
	var quality := InventoryManager.quality_in("bag", item)
	var keep := InventoryManager.keeping_in("bag", item)
	var premium_rate := 0.0
	match quality:
		"prime": premium_rate += 0.20
		"fine": premium_rate += 0.08
	if keep > 1.0:
		premium_rate += minf((keep - 1.0) * 0.20, 0.04)
	if ResearchManager.is_done("research_seed_selection"):
		premium_rate += 0.05
	var removed := InventoryManager.remove_from("bag", item, n)
	if removed < n:
		if removed > 0:
			InventoryManager.add_item(item, removed)
		return _fail("扣除失败，订单未结算")
	var total_reward := maxi(0, int(t.get("reward", 0)))
	var paid_before := maxi(0, int(rec.get("paid_reward", 0)))
	var delivered_after := delivered_before + n
	var target_paid := total_reward if delivered_after >= need else int(floor(float(total_reward) * float(delivered_after) / float(need)))
	var reward := maxi(0, target_paid - paid_before)
	var premium := 0
	if premium_rate > 0.0 and reward > 0:
		premium = int(round(float(reward) * premium_rate))
		reward += premium
	if reward > 0:
		EconomyManager.earn(reward, "market_order", tx)
		_add_shop_funds(-reward)
	var complete := delivered_after >= need
	rec["status"] = "COMPLETED" if complete else "IN_PROGRESS"
	rec["completed_day"] = int(TimeManager.day_index) if complete else -1
	rec["delivered"] = delivered_after
	rec["paid_reward"] = paid_before + reward
	rec["tx"] = tx
	orders[order_id] = rec
	if complete:
		AudioManager.play_ui("ui.quest_complete")
		AudioManager.play_ui("ui.coin")
	var msg := "交付%s x%d，获得 %s%s（进度 %d/%d）" % [InventoryManager.item_name(item), n,
		EconomyManager.format_money(reward), "（含品质溢价 %s）" % EconomyManager.format_money(premium) if premium > 0 else "",
		delivered_after, need]
	GameManager.notify(msg)
	_log_trade("order", item, n, quote(item, n, "sell", {"order_bonus": 1.0}), reward, "订单交付")
	if complete:
		JournalManager.log_event("order", "order_done", {"a": order_title(order_id), "b": total_reward}, order_id, true,
			"order_done:%s:%d" % [order_id, int(TimeManager.day_index)])
		var tier := "normal"
		if need >= 8:
			tier = "bulk"
		elif int(t.get("days", 4)) <= 3:
			tier = "special"
		ProfileProgress.order_done("%s@%d" % [order_id, int(TimeManager.world_minutes_total)], tier)
	orders_changed.emit()
	return {"ok": true, "message": msg, "gained": reward, "spent": 0, "delivered": n,
		"complete": complete, "order": order_view(order_id), "tx": tx,
		"quality": quality, "premium": premium}


## 取消：只改状态，不扣物品、不发奖励；可重复订单按冷却回到可接。
func cancel_order(order_id: String, tx_id: String = "") -> Dictionary:
	var tx := _tx_id(tx_id)
	var cached := _tx_lookup(tx)
	if not cached.is_empty():
		return cached
	var res := _do_cancel(order_id, tx)
	res["tx"] = tx
	_tx_store(tx, res)
	return res


func _do_cancel(order_id: String, tx: String) -> Dictionary:
	var t := _order_data(order_id)
	if t.is_empty():
		return _fail("没有这个订单")
	var st := status_of(order_id)
	if st != "ACCEPTED" and st != "IN_PROGRESS":
		return _fail("这个订单现在不能取消（%s）" % status_name(st))
	var rec: Dictionary = orders.get(order_id, {})
	rec["status"] = "CANCELLED"
	rec["cancelled_day"] = int(TimeManager.day_index)
	rec["tx"] = tx
	orders[order_id] = rec
	var msg := "已取消订单「%s」，物品没有被扣除" % order_title(order_id)
	GameManager.notify(msg)
	JournalManager.log_event("order", "order_cancelled", {"a": order_title(order_id)}, order_id, true,
		"order_cancel:%s:%d" % [order_id, int(TimeManager.day_index)])
	orders_changed.emit()
	return {"ok": true, "message": msg, "gained": 0, "spent": 0, "order": order_view(order_id), "tx": tx}


## 把到期未交付的订单标成 EXPIRED（每天结算一次；不扣任何物品）
func expire_due_orders(day_index: int = -1) -> int:
	var today := day_index if day_index >= 0 else int(TimeManager.day_index)
	var n := 0
	for oid in orders.keys():
		var rec: Dictionary = orders[oid]
		var st := String(rec.get("status", ""))
		if st != "ACCEPTED" and st != "IN_PROGRESS":
			continue
		if today > int(rec.get("deadline_day", today)):
			rec["status"] = "EXPIRED"
			rec["expired_day"] = today
			orders[oid] = rec
			n += 1
			# 每张订单每次过期只记一条，dedupe 键带具体世界日，重复调用不会翻倍
			JournalManager.log_event("order", "order_expired", {"a": order_title(String(oid))}, String(oid), true,
				"order_expired:%s:%d" % [oid, today])
	if n > 0:
		GameManager.notify("有 %d 张收购订单到期作废（物品没有被扣）" % n)
		orders_changed.emit()
	return n


# ---------------------------------------------------------------- 合同信用与追偿
func _credit(key: String = "player") -> Dictionary:
	if not credit_profiles.has(key):
		credit_profiles[key] = {
			"counterparty_id": key, "contract_days": 0, "fulfilled_days": 0,
			"partial_days": 0, "missed_days": 0, "breach_events": 0,
			"missed_units": 0, "outstanding_alf": 0, "last_event_day": -1,
			"status": "neutral", "fulfilled_streak": 0, "best_streak": 0,
			"credit_score": int(_settlement_cfg.get("credit_score_start", 60)),
			"bonus_total": 0, "last_bonus_day": -1,
		}
	return credit_profiles[key]


func settlement_config() -> Dictionary:
	return _settlement_cfg.duplicate(true)


func claim_total(cl: Dictionary) -> int:
	return maxi(0, int(cl.get("amount", 0)) + int(cl.get("interest_alf", 0)))


func claim_outstanding(cl: Dictionary) -> int:
	return maxi(0, claim_total(cl) - int(cl.get("paid", 0)))


func _refresh_credit_status(key: String = "player") -> void:
	var c := _credit(key)
	var outstanding := 0
	for cid in claims.keys():
		var cl: Dictionary = claims[cid]
		if String(cl.get("counterparty_id", "player")) == key and String(cl.get("status", "")) != "SETTLED":
			outstanding += claim_outstanding(cl)
	c["outstanding_alf"] = outstanding
	var score := clampi(int(c.get("credit_score", 60)), 0, 100)
	var status := "neutral"
	if outstanding > 0:
		status = "restricted" if int(c.get("breach_events", 0)) >= 2 or score < 30 else "watch"
	elif int(c.get("missed_days", 0)) > 0 or score < 50:
		status = "watch"
	elif score >= 75 or int(c.get("fulfilled_days", 0)) >= 3:
		status = "trusted"
	c["status"] = status
	c["recovery_progress"] = int(c.get("fulfilled_streak", 0))
	c["recovery_target"] = maxi(1, int(_settlement_cfg.get("recovery_fulfilled_days", 3)))
	credit_profiles[key] = c


func credit_view(key: String = "player") -> Dictionary:
	_refresh_credit_status(key)
	var c: Dictionary = _credit(key).duplicate(true)
	c["recovery_hint"] = _credit_recovery_hint(c)
	var open_claims: Array = []
	for cid in claims.keys():
		var cl: Dictionary = claims[cid]
		if String(cl.get("counterparty_id", "player")) == key and String(cl.get("status", "")) != "SETTLED":
			open_claims.append(cl.duplicate(true))
	c["open_claims"] = open_claims
	return c


func _credit_recovery_hint(c: Dictionary) -> String:
	var target := maxi(1, int(c.get("recovery_target", 3)))
	var streak := int(c.get("fulfilled_streak", 0))
	if int(c.get("outstanding_alf", 0)) > 0:
		return "先结清未付追偿；已连续按期 %d / %d 天，达到目标后恢复信用。" % [streak, target]
	if int(c.get("missed_days", 0)) > 0:
		return "连续按期交付 %d 天可恢复信用；当前连续 %d 天。" % [target, streak]
	if streak >= target:
		return "履约稳定（连续 %d 天）；继续按期交付保持信用与履约奖励。" % streak
	return "尚无足够履约记录；连续按期 %d 天可建立信用。" % target


func _record_contract_day(tid: String, day: int, deliver: int, need: int, missing: int,
		want_penalty: int, paid_penalty: int, item: String, penalty_per_unit: int = 0) -> void:
	var c := _credit("player")
	c["contract_days"] = int(c.get("contract_days", 0)) + 1
	c["last_event_day"] = day
	var score_delta := 0
	if missing <= 0:
		c["fulfilled_days"] = int(c.get("fulfilled_days", 0)) + 1
		c["fulfilled_streak"] = int(c.get("fulfilled_streak", 0)) + 1
		c["best_streak"] = maxi(int(c.get("best_streak", 0)), int(c["fulfilled_streak"]))
		score_delta += int(_settlement_cfg.get("credit_score_fulfilled_delta", 2))
	elif deliver > 0:
		c["partial_days"] = int(c.get("partial_days", 0)) + 1
		c["fulfilled_streak"] = 0
		score_delta += int(_settlement_cfg.get("credit_score_missed_delta", -8))
	else:
		c["missed_days"] = int(c.get("missed_days", 0)) + 1
		c["fulfilled_streak"] = 0
		score_delta += int(_settlement_cfg.get("credit_score_missed_delta", -8))
	if missing > 0:
		c["breach_events"] = int(c.get("breach_events", 0)) + 1
		c["missed_units"] = int(c.get("missed_units", 0)) + missing
	c["credit_score"] = clampi(int(c.get("credit_score", 60)) + score_delta, 0, 100)
	# 连续按期奖励：从合同商户资金支付，不凭空生成。
	var target := maxi(1, int(_settlement_cfg.get("recovery_fulfilled_days", 3)))
	var bonus := maxi(0, int(_settlement_cfg.get("fulfilled_streak_bonus_alf", 0)))
	if missing <= 0 and bonus > 0 and int(c.get("fulfilled_streak", 0)) % target == 0:
		var cshop := String((contracts.get(tid, {}) as Dictionary).get("shop_id", "grain_exchange"))
		if shop_funds(cshop) >= bonus:
			EconomyManager.credit(bonus, "contract_bonus", "contract_bonus_%s_%d" % [tid, day])
			_add_shop_funds(-bonus, cshop)
			c["bonus_total"] = int(c.get("bonus_total", 0)) + bonus
			c["last_bonus_day"] = day
	credit_profiles["player"] = c
	if want_penalty > 0:
		_create_claim(tid, day, item, missing, want_penalty, paid_penalty, penalty_per_unit)
	_refresh_credit_status("player")


func _create_claim(tid: String, day: int, item: String, missing: int, amount: int, paid: int,
		penalty_per_unit: int = 0) -> void:
	var claim_id := "claim_%s_%d" % [tid, day]
	if claims.has(claim_id):
		return
	var outstanding := maxi(0, amount - paid)
	var grace := maxi(0, int(_settlement_cfg.get("grace_days", 0)))
	var due_day := day + grace
	var cl := {
		"claim_id": claim_id, "contract_id": tid, "counterparty_id": "player",
		"item": item, "missing_units": missing, "amount": amount, "paid": paid,
		"principal_alf": amount, "interest_alf": 0,
		"penalty_per_unit": maxi(0, penalty_per_unit),
		"created_day": day, "due_day": due_day, "last_interest_day": due_day,
		"status": "SETTLED" if outstanding <= 0 else ("GRACE" if grace > 0 else "OPEN"),
		"source": "contract_penalty_snapshot", "last_action_day": day,
	}
	claims[claim_id] = cl
	_claim_order.append(claim_id)
	_claim_seq += 1
	while _claim_order.size() > CLAIM_CAP:
		var old := String(_claim_order.pop_front())
		claims.erase(old)
	_refresh_credit_status("player")


## 逾期计息：宽限期后按未结余额逐日计息，争议中冻结；只改 claim，不动玩家余额。
func accrue_claim_interest(day: int = -1) -> void:
	var today := day if day >= 0 else int(TimeManager.day_index)
	var bps := maxi(0, int(_settlement_cfg.get("interest_daily_bps", 0)))
	var changed := false
	for cid in claims.keys():
		var cl: Dictionary = claims[cid]
		var st := String(cl.get("status", ""))
		if st == "SETTLED" or st == "DISPUTED" or st == "WAIVED" or st == "CLOSED_UNCOLLECTIBLE":
			continue
		var due := int(cl.get("due_day", cl.get("created_day", today)))
		if today >= due and st == "GRACE":
			cl["status"] = "OPEN"
			changed = true
		if bps <= 0 or today <= due:
			claims[cid] = cl
			continue
		var last := maxi(due, int(cl.get("last_interest_day", due)))
		if today <= last:
			claims[cid] = cl
			continue
		for d in range(last + 1, today + 1):
			var out := claim_outstanding(cl)
			if out <= 0:
				break
			var it := int(round(float(out) * float(bps) / 10000.0))
			if it > 0:
				cl["interest_alf"] = int(cl.get("interest_alf", 0)) + it
		cl["last_interest_day"] = today
		claims[cid] = cl
		changed = true
	if changed:
		_refresh_credit_status("player")
		market_changed.emit()


## 争议：在窗口内冻结计息，等待复核；不会单方面免除债务。
func dispute_claim(claim_id: String, reason: String = "", day: int = -1) -> Dictionary:
	if not claims.has(claim_id):
		return _fail("没有这条追偿记录")
	var today := day if day >= 0 else int(TimeManager.day_index)
	var cl: Dictionary = claims[claim_id]
	var st := String(cl.get("status", ""))
	if st == "SETTLED":
		return _fail("该追偿已结清，不能再争议")
	if st == "DISPUTED":
		return _fail("该追偿已在争议复核中")
	var window := maxi(0, int(_settlement_cfg.get("dispute_window_days", 0)))
	if today - int(cl.get("created_day", today)) > window:
		return _fail("已超过争议窗口（%d 天）" % window)
	cl["status"] = "DISPUTED"
	cl["disputed_day"] = today
	cl["dispute_reason"] = reason
	cl["last_action_day"] = today
	claims[claim_id] = cl
	_refresh_credit_status("player")
	market_changed.emit()
	return {"ok": true, "message": "已提交争议，复核期间暂停计息", "claim": cl}


## 复核：按缺货件数×单件违约金校验；只在原金额高于上限时下调，不凭空减免本金。
func resolve_dispute(claim_id: String, day: int = -1) -> Dictionary:
	if not claims.has(claim_id):
		return _fail("没有这条追偿记录")
	var today := day if day >= 0 else int(TimeManager.day_index)
	var cl: Dictionary = claims[claim_id]
	if String(cl.get("status", "")) != "DISPUTED":
		return _fail("该追偿不在争议状态")
	var cap := int(cl.get("missing_units", 0)) * int(cl.get("penalty_per_unit", 0))
	var result := "rejected"
	if int(cl.get("penalty_per_unit", 0)) > 0 and int(cl.get("amount", 0)) > cap:
		cl["amount"] = cap
		result = "reduced"
	cl["dispute_resolution"] = result
	cl["resolved_day"] = today
	cl["last_action_day"] = today
	var due := int(cl.get("due_day", cl.get("created_day", today)))
	cl["status"] = "SETTLED" if claim_outstanding(cl) <= 0 else ("GRACE" if today < due else "OPEN")
	claims[claim_id] = cl
	_refresh_credit_status("player")
	market_changed.emit()
	return {"ok": true, "message": "复核完成：%s" % ("金额已按缺货件数下调" if result == "reduced" else "维持原追偿"),
		"result": result, "claim": cl}


## 自动复核到期争议；由日切调用，玩家也能手动提前复核。
func resolve_disputes(day: int = -1) -> Array:
	var today := day if day >= 0 else int(TimeManager.day_index)
	var days := maxi(1, int(_settlement_cfg.get("dispute_review_days", 1)))
	var out: Array = []
	for cid in _claim_order:
		if not claims.has(cid):
			continue
		var cl: Dictionary = claims[cid]
		if String(cl.get("status", "")) != "DISPUTED":
			continue
		if today - int(cl.get("disputed_day", today)) >= days:
			out.append(resolve_dispute(cid, today))
	return out


## 清偿追偿：只走 EconomyManager.debit 与统一资金流水；资金不足时部分支付，不产生负余额。
func pay_claim(claim_id: String, tx_id: String = "") -> Dictionary:
	var tx := _tx_id(tx_id)
	var cached := _tx_lookup(tx)
	if not cached.is_empty():
		return cached
	var res := _do_pay_claim(claim_id, tx)
	_tx_store(tx, res)
	return res


func _do_pay_claim(claim_id: String, tx: String) -> Dictionary:
	if not claims.has(claim_id):
		return _fail("没有这条追偿记录")
	accrue_claim_interest()
	var cl: Dictionary = claims[claim_id]
	if String(cl.get("status", "")) == "DISPUTED":
		return _fail("该追偿正在争议复核，暂不能清偿")
	if String(cl.get("status", "")) in ["WAIVED", "CLOSED_UNCOLLECTIBLE"]:
		return _fail("该追偿已关闭（%s），不能再清偿" % claim_status_name(String(cl.get("status", ""))))
	var outstanding := claim_outstanding(cl)
	if outstanding <= 0:
		cl["status"] = "SETTLED"
		claims[claim_id] = cl
		return {"ok": true, "message": "该追偿已结清", "paid": 0, "outstanding": 0}
	var pay := mini(outstanding, maxi(0, int(EconomyManager.money)))
	if pay <= 0:
		return _fail("资金不足，未结金额 %s" % EconomyManager.format_money(outstanding))
	var r := EconomyManager.debit(pay, "claim_payment", tx)
	if not bool(r.get("ok", false)):
		return _fail("追偿扣款失败，未结金额 %s" % EconomyManager.format_money(outstanding))
	cl["paid"] = int(cl.get("paid", 0)) + pay
	cl["last_action_day"] = int(TimeManager.day_index)
	var left := claim_outstanding(cl)
	cl["status"] = "SETTLED" if left <= 0 else "OPEN"
	if left <= 0 and not bool(cl.get("settled_credit_applied", false)):
		var c := _credit("player")
		c["credit_score"] = clampi(int(c.get("credit_score", 60))
			+ int(_settlement_cfg.get("credit_score_settled_delta", 4)), 0, 100)
		credit_profiles["player"] = c
		cl["settled_credit_applied"] = true
	claims[claim_id] = cl
	_refresh_credit_status("player")
	market_changed.emit()
	return {"ok": true, "message": "已清偿 %s，未结 %s" % [EconomyManager.format_money(pay),
		EconomyManager.format_money(left)], "paid": pay, "outstanding": left, "tx": tx}


func claims_view(open_only: bool = false) -> Array:
	var out: Array = []
	for cid in _claim_order:
		if not claims.has(cid):
			continue
		var cl: Dictionary = claims[cid]
		if open_only and String(cl.get("status", "")) in ["SETTLED", "WAIVED", "CLOSED_UNCOLLECTIBLE"]:
			continue
		out.append(cl.duplicate(true))
	return out


## 终态 A：玩家主动放弃这笔应付（规格未定信用后果，所以这里只改状态、不动信用分）
func waive_claim(claim_id: String, reason: String = "", day: int = -1) -> Dictionary:
	return _close_claim(claim_id, "WAIVED", reason, day)


## 终态 B：账务核销（判定收不回来，作为坏账处理；钱没有凭空产生或消失）
func write_off_claim(claim_id: String, reason: String = "", day: int = -1) -> Dictionary:
	return _close_claim(claim_id, "CLOSED_UNCOLLECTIBLE", reason, day)


func _close_claim(claim_id: String, target: String, reason: String, day: int) -> Dictionary:
	if not claims.has(claim_id):
		return _fail("没有这条追偿记录")
	accrue_claim_interest(day)
	var cl: Dictionary = claims[claim_id]
	var st := String(cl.get("status", ""))
	if st == "SETTLED":
		return _fail("该追偿已结清，不能再改状态")
	if st == "WAIVED" or st == "CLOSED_UNCOLLECTIBLE":
		return _fail("该追偿已经关闭（%s）" % claim_status_name(st))
	if st == "DISPUTED":
		return _fail("该追偿正在争议复核，先复核再决定关闭")
	var outstanding := claim_outstanding(cl)
	if outstanding <= 0:
		cl["status"] = "SETTLED"
		claims[claim_id] = cl
		return _fail("该追偿已无未结金额")
	var today := day if day >= 0 else int(TimeManager.day_index)
	cl["status"] = target
	cl["closed_day"] = today
	cl["close_reason"] = reason
	cl["written_off_alf"] = outstanding
	claim_closed_total += outstanding
	if target == "CLOSED_UNCOLLECTIBLE":
		bad_debt_total += outstanding
	claims[claim_id] = cl
	_refresh_credit_status("player")
	market_changed.emit()
	return {"ok": true, "message": "%s：核销未结 %s" % [claim_status_name(target),
		EconomyManager.format_money(outstanding)], "closed": outstanding, "status": target}


func claim_status_name(st: String) -> String:
	match st:
		"OPEN": return "待清偿"
		"GRACE": return "宽限期"
		"DISPUTED": return "争议中"
		"SETTLED": return "已结清"
		"WAIVED": return "已放弃"
		"CLOSED_UNCOLLECTIBLE": return "已核销（收不回）"
	return st


func bad_debt() -> int:
	return bad_debt_total


func closed_claims_total() -> int:
	return claim_closed_total


# ---------------------------------------------------------------- 长期合同
func contract_template(tid: String) -> Dictionary:
	return (contract_templates.get(tid, {}) as Dictionary).duplicate(true)


func contract_template_ids() -> Array:
	var out: Array = contract_templates.keys()
	out.sort()
	return out


func active_contract(tid: String) -> Dictionary:
	var c: Dictionary = contracts.get(tid, {})
	return c if String(c.get("status", "")) == "ACTIVE" else {}


## 接合同：次日起按日结算；同一模板不能同时接两份。tx 幂等。
func accept_contract(tid: String, tx_id: String = "") -> Dictionary:
	var tx := _tx_id(tx_id)
	var cached := _tx_lookup(tx)
	if not cached.is_empty():
		return cached
	var res := _do_accept_contract(tid, tx)
	_tx_store(tx, res)
	return res


func _do_accept_contract(tid: String, tx: String) -> Dictionary:
	var t := contract_template(tid)
	if t.is_empty():
		return _fail("没有这个合同")
	if not active_contract(tid).is_empty():
		return _fail("这份合同已经在执行")
	var today := int(TimeManager.day_index)
	var days := maxi(1, int(t.get("days", 7)))
	contracts[tid] = {
		"id": tid, "title": String(t.get("title", tid)), "publisher": String(t.get("publisher", "镇上")),
		"shop_id": String(t.get("shop_id", "grain_exchange")), "item": String(t.get("item", "")),
		"qty_per_day": maxi(1, int(t.get("qty_per_day", 1))), "days": days,
		"unit_price": maxi(1, int(t.get("unit_price", 1))),
		"penalty_per_missing": maxi(0, int(t.get("penalty_per_missing", 0))),
		"start_day": today + 1, "end_day": today + days, "last_settled_day": today,
		"delivered_total": 0, "paid_total": 0, "missed_total": 0, "penalty_total": 0,
		"unpaid_penalty": 0, "status": "ACTIVE", "tx": tx,
	}
	market_changed.emit()
	return {"ok": true, "message": "已接下合同「%s」，明日起每日交 %d 份" % [
		String(t.get("title", tid)), int(t.get("qty_per_day", 1))], "contract": contracts[tid]}


## 每日结算：先交当日份额，再按交付量付款；缺货按单位扣违约金，玩家余额不足时不产生负余额。
func settle_contracts(day_index: int = -1) -> Array:
	var today := day_index if day_index >= 0 else int(TimeManager.day_index)
	var results: Array = []
	for tid in contracts.keys():
		var c: Dictionary = contracts[tid]
		if String(c.get("status", "")) != "ACTIVE":
			continue
		if today < int(c.get("start_day", today)) or int(c.get("last_settled_day", -1)) >= today:
			continue
		var item := String(c.get("item", ""))
		var need := maxi(0, int(c.get("qty_per_day", 0)))
		var have := InventoryManager.count_in("bag", item)
		var deliver := mini(need, have)
		if deliver > 0:
			var removed := InventoryManager.remove_from("bag", item, deliver)
			deliver = removed
		var unit := maxi(0, int(c.get("unit_price", 0)))
		var reward := deliver * unit
		if reward > 0:
			EconomyManager.credit(reward, "contract", "contract_pay_%s_%d" % [tid, today])
			_add_shop_funds(-reward, String(c.get("shop_id", "grain_exchange")))
		if deliver > 0:
			_log_trade("contract", item, deliver, {"unit": unit, "total": reward}, reward, "合同交付")
		var missing := need - deliver
		var want_penalty := missing * maxi(0, int(c.get("penalty_per_missing", 0)))
		var paid_penalty := 0
		if want_penalty > 0:
			paid_penalty = mini(want_penalty, EconomyManager.money)
			if paid_penalty > 0 and EconomyManager.debit(paid_penalty, "contract_penalty",
				"contract_pen_%s_%d" % [tid, today]).get("ok", false):
				_add_shop_funds(paid_penalty, String(c.get("shop_id", "grain_exchange")))
			else:
				paid_penalty = 0
			c["unpaid_penalty"] = int(c.get("unpaid_penalty", 0)) + (want_penalty - paid_penalty)
		c["delivered_total"] = int(c.get("delivered_total", 0)) + deliver
		c["paid_total"] = int(c.get("paid_total", 0)) + reward
		c["missed_total"] = int(c.get("missed_total", 0)) + missing
		c["penalty_total"] = int(c.get("penalty_total", 0)) + paid_penalty
		c["last_settled_day"] = today
		_record_contract_day(tid, today, deliver, need, missing, want_penalty, paid_penalty, item,
			maxi(0, int(c.get("penalty_per_missing", 0))))
		if today >= int(c.get("end_day", today)):
			c["status"] = "COMPLETED" if int(c.get("missed_total", 0)) == 0 else "BREACHED"
		contracts[tid] = c
		results.append({"id": tid, "day": today, "delivered": deliver, "reward": reward,
			"missing": missing, "penalty": paid_penalty, "status": String(c.get("status", ""))})
	if not results.is_empty():
		market_changed.emit()
	return results


func contracts_view() -> Array:
	var out: Array = []
	for tid in contracts.keys():
		var c: Dictionary = contracts[tid]
		out.append({
			"id": tid, "title": String(c.get("title", tid)), "publisher": String(c.get("publisher", "")),
			"item": String(c.get("item", "")), "qty_per_day": int(c.get("qty_per_day", 0)),
			"unit_price": int(c.get("unit_price", 0)), "days": int(c.get("days", 0)),
			"start_day": int(c.get("start_day", 0)), "end_day": int(c.get("end_day", 0)),
			"delivered_total": int(c.get("delivered_total", 0)),
			"paid_total": int(c.get("paid_total", 0)),
			"missed_total": int(c.get("missed_total", 0)),
			"penalty_total": int(c.get("penalty_total", 0)),
			"unpaid_penalty": int(c.get("unpaid_penalty", 0)),
			"status": String(c.get("status", "")),
		})
	return out


## 经营报表：按最近 N 天交易日志汇总玩家视角的收入/支出/净额与商品流水。
## 只读日志与当前状态，不改任何资金或库存。
func report(days: int = 7) -> Dictionary:
	var span := maxi(1, days)
	var today := int(TimeManager.day_index)
	var since := today - span + 1
	var income := 0
	var expense := 0
	var count := 0
	var items: Dictionary = {}
	var by_kind: Dictionary = {}
	for raw in log:
		var e: Dictionary = raw
		var d := int(e.get("day_index", today))
		if d < since:
			continue
		count += 1
		var delta := int(e.get("money_delta", 0))
		if delta > 0:
			income += delta
		elif delta < 0:
			expense += -delta
		var iid := String(e.get("item", ""))
		if iid != "":
			items[iid] = int(items.get(iid, 0)) + int(e.get("count", 0))
		var batch_lines: Array = e.get("lines", [])
		for raw_line in batch_lines:
			var line: Dictionary = raw_line
			var lid := String(line.get("item", ""))
			if lid != "":
				items[lid] = int(items.get(lid, 0)) + int(line.get("count", 0))
		var kind := String(e.get("kind", "other"))
		if not by_kind.has(kind):
			by_kind[kind] = {"count": 0, "income": 0, "expense": 0}
		var bk: Dictionary = by_kind[kind]
		bk["count"] = int(bk.get("count", 0)) + 1
		if delta > 0:
			bk["income"] = int(bk.get("income", 0)) + delta
		elif delta < 0:
			bk["expense"] = int(bk.get("expense", 0)) + (-delta)
		by_kind[kind] = bk
	var stock_value := 0
	for iid in stock.keys():
		var e2: Dictionary = stock[iid]
		var q := quote(String(iid), 1, "sell")
		stock_value += int(e2.get("qty", 0)) * int(q.get("unit", 0))
	var active_contracts := 0
	for tid in contracts.keys():
		if String((contracts[tid] as Dictionary).get("status", "")) == "ACTIVE":
			active_contracts += 1
	var unmet := 0
	if HouseholdManager != null:
		for hid in HouseholdManager.household_ids():
			unmet += int(HouseholdManager.household(String(hid)).get("unmet_today", 0))
	return {"days": span, "from_day": since, "to_day": today, "trade_count": count,
		"income": income, "expense": expense, "net": income - expense,
		"items": items, "by_kind": by_kind, "stock_value": stock_value,
		"merchant_funds": shop_funds(), "stall_revenue": stall_revenue,
		"active_contracts": active_contracts, "household_unmet": unmet}


# ---------------------------------------------------------------- 交易日志
func _log_trade(kind: String, item_id: String, qty: int, q: Dictionary, money_delta: int, result: String, batch_lines: Array = []) -> void:
	var entry := {
		"trade_id": "tr_%06d" % (log.size() + 1),
		"kind": kind,                    # shop / order
		"shop_id": shop_id,
		"world_minutes": int(TimeManager.world_minutes_total),
		"day_index": int(TimeManager.day_index),
		"item": item_id,
		"count": qty,
		"quote": {
			"unit": int(q.get("unit", 0)),
			"total": int(q.get("total", 0)),
			"base": float(q.get("base", 0.0)),
			"season": float(q.get("season", 1.0)),
			"supply": float(q.get("supply", 1.0)),
			"version": int(q.get("version", 0)),
			"quote_id": String(q.get("quote_id", "")),
		},
		"money_delta": money_delta,
		"result": result,
	}
	if not batch_lines.is_empty():
		entry["lines"] = batch_lines
	log.append(entry)
	# D23：档案统计（销售额/采购额/交易笔数）。订单只算"卖"，且订单完成时另有订单计数
	if money_delta != 0 and kind != "order":
		if money_delta > 0:
			ProfileProgress.trade_done(money_delta, "sell")
		else:
			ProfileProgress.purchase_done(-money_delta)
	if log.size() > LOG_CAP:
		log = log.slice(log.size() - LOG_CAP, log.size())


func trade_log(n: int = 5) -> Array:
	var out: Array = []
	var i := log.size() - 1
	while i >= 0 and out.size() < n:
		out.append((log[i] as Dictionary).duplicate(true))
		i -= 1
	return out


func trade_count() -> int:
	return log.size()


func total_logged_delta() -> int:
	var total := 0
	for e in log:
		total += int((e as Dictionary).get("money_delta", 0))
	return total


# ---------------------------------------------------------------- 存档
func serialize() -> Dictionary:
	return {
		"version": SAVE_BLOCK_VERSION,
		"shop_id": shop_id,
		"shop_kind": shop_kind,
		"stock": stock.duplicate(true),
		"stocks": _stocks.duplicate(true),
		"funds": _funds.duplicate(true),
		"wholesale": {"funds": _wholesale_funds, "stock": _wholesale_stock.duplicate(true)},
		"stall": {"open": stall_open, "stock": stall_stock.duplicate(true),
			"prices": stall_prices.duplicate(true), "revenue": stall_revenue},
		"contracts": contracts.duplicate(true),
		"restock_log": restock_log.duplicate(true),
		"restock_failures": restock_failures.duplicate(true),
		"restock_spend": _restock_spend.duplicate(true),
		"restock_day": _restock_day,
		"wages": {"paid_total": _wage_paid_total, "unpaid_total": _wage_unpaid_total, "day": _wage_day},
		"service": {"day": _service_day, "used": _service_used.duplicate(true)},
		"quote_history": quote_history.duplicate(true),
		"credit_profiles": credit_profiles.duplicate(true),
		"claims": claims.duplicate(true),
		"claim_order": _claim_order.duplicate(true),
		"claim_seq": _claim_seq,
		"claim_closed_total": claim_closed_total,
		"bad_debt_total": bad_debt_total,
		"orders": orders.duplicate(true),
		"log": log.duplicate(true),
		"tx_seq": _tx_seq,
		"tx_cache": _tx_cache.duplicate(true),
		"tx_order": _tx_order.duplicate(true),
	}


func deserialize(d: Dictionary) -> void:
	if _config.is_empty():
		_load_config()
	if stock.is_empty():
		reset()
	orders = {}
	log = []
	_tx_cache.clear()
	_tx_order.clear()
	if typeof(d) != TYPE_DICTIONARY:
		orders_changed.emit()
		return
	var all_stocks: Variant = d.get("stocks", {})
	if all_stocks is Dictionary and not (all_stocks as Dictionary).is_empty():
		for sid in (all_stocks as Dictionary).keys():
			if not _stocks.has(String(sid)):
				continue
			var raw_ledger: Variant = (all_stocks as Dictionary)[sid]
			if raw_ledger is not Dictionary:
				continue
			var ledger: Dictionary = _stocks[String(sid)]
			for iid in (raw_ledger as Dictionary).keys():
				if not ledger.has(String(iid)):
					continue
				var raw_e: Variant = (raw_ledger as Dictionary)[iid]
				if raw_e is Dictionary:
					var cur0: Dictionary = ledger[String(iid)]
					cur0["qty"] = clampi(int((raw_e as Dictionary).get("qty", cur0.get("qty", 0))), 0, int(cur0.get("max", 1)))
					ledger[String(iid)] = cur0
			_stocks[String(sid)] = ledger
		var saved_sid := String(d.get("shop_id", shop_id))
		if _stocks.has(saved_sid):
			_apply_shop_config(saved_sid)
		else:
			stock = _stocks.get(shop_id, {})
		# 旧 v2 块没有 stocks：回退到单商户 stock
	var saved_funds: Variant = d.get("funds", {})
	if saved_funds is Dictionary:
		for sid in (saved_funds as Dictionary).keys():
			if _funds.has(String(sid)):
				_funds[String(sid)] = maxi(0, int((saved_funds as Dictionary)[sid]))
	var wh: Variant = d.get("wholesale", {})
	if wh is Dictionary:
		_wholesale_funds = maxi(0, int((wh as Dictionary).get("funds", _wholesale_funds)))
		var wstock: Variant = (wh as Dictionary).get("stock", {})
		if wstock is Dictionary:
			for wiid in (wstock as Dictionary).keys():
				if not _wholesale_stock.has(String(wiid)):
					continue
				var we0: Dictionary = _wholesale_stock[String(wiid)]
				var raw_w: Variant = (wstock as Dictionary)[wiid]
				if raw_w is Dictionary:
					we0["qty"] = clampi(int((raw_w as Dictionary).get("qty", we0.get("qty", 0))), 0, int(we0.get("max", 1)))
					_wholesale_stock[String(wiid)] = we0
	contracts = {}
	var cs: Variant = d.get("contracts", {})
	if cs is Dictionary:
		for tid in (cs as Dictionary).keys():
			if (cs as Dictionary)[tid] is Dictionary:
				contracts[String(tid)] = ((cs as Dictionary)[tid] as Dictionary).duplicate(true)
	var stl: Variant = d.get("stall", {})
	if stl is Dictionary:
		stall_open = bool((stl as Dictionary).get("open", false))
		stall_stock = {}
		var ss: Variant = (stl as Dictionary).get("stock", {})
		if ss is Dictionary:
			for iid in (ss as Dictionary).keys():
				stall_stock[String(iid)] = maxi(0, int((ss as Dictionary)[iid]))
		stall_prices = {}
		var sp: Variant = (stl as Dictionary).get("prices", {})
		if sp is Dictionary:
			for iid in (sp as Dictionary).keys():
				stall_prices[String(iid)] = maxi(0, int((sp as Dictionary)[iid]))
		stall_revenue = maxi(0, int((stl as Dictionary).get("revenue", 0)))
	restock_log.clear()
	for re in d.get("restock_log", []):
		if typeof(re) == TYPE_DICTIONARY:
			restock_log.append((re as Dictionary).duplicate(true))
	restock_failures.clear()
	for rf in d.get("restock_failures", []):
		if typeof(rf) == TYPE_DICTIONARY:
			restock_failures.append((rf as Dictionary).duplicate(true))
	_restock_spend.clear()
	var rs: Variant = d.get("restock_spend", {})
	if rs is Dictionary:
		for sid in (rs as Dictionary).keys():
			_restock_spend[String(sid)] = maxi(0, int((rs as Dictionary)[sid]))
	_restock_day = int(d.get("restock_day", -1))
	var wg: Variant = d.get("wages", {})
	if wg is Dictionary:
		_wage_paid_total = maxi(0, int((wg as Dictionary).get("paid_total", 0)))
		_wage_unpaid_total = maxi(0, int((wg as Dictionary).get("unpaid_total", 0)))
		_wage_day = int((wg as Dictionary).get("day", -1))
	_service_day = -1
	_service_used.clear()
	var sv: Variant = d.get("service", {})
	if sv is Dictionary:
		_service_day = int((sv as Dictionary).get("day", -1))
		var raw_used: Variant = (sv as Dictionary).get("used", {})
		if raw_used is Dictionary:
			for sid in (raw_used as Dictionary).keys():
				if shop_ids().has(String(sid)):
					_service_used[String(sid)] = maxi(0, int((raw_used as Dictionary)[sid]))
	quote_history.clear()
	_history_seen.clear()
	var qh: Variant = d.get("quote_history", {})
	if qh is Dictionary:
		for iid in (qh as Dictionary).keys():
			var arr: Array = []
			for raw_e in (qh as Dictionary)[iid]:
				if typeof(raw_e) == TYPE_DICTIONARY:
					var entry: Dictionary = (raw_e as Dictionary).duplicate(true)
					arr.append(entry)
					_history_seen["%s|%s|%s|%s" % [String(entry.get("shop_id", "")), String(iid),
						String(entry.get("side", "")), String(entry.get("quote_id", ""))]] = true
			quote_history[String(iid)] = arr
	credit_profiles.clear()
	var cp: Variant = d.get("credit_profiles", {})
	if cp is Dictionary:
		for key in (cp as Dictionary).keys():
			if (cp as Dictionary)[key] is Dictionary:
				credit_profiles[String(key)] = ((cp as Dictionary)[key] as Dictionary).duplicate(true)
	claims.clear()
	_claim_order.clear()
	var clm: Variant = d.get("claims", {})
	if clm is Dictionary:
		for cid in (clm as Dictionary).keys():
			if (clm as Dictionary)[cid] is Dictionary:
				claims[String(cid)] = ((clm as Dictionary)[cid] as Dictionary).duplicate(true)
	for raw_cid in d.get("claim_order", []):
		_claim_order.append(String(raw_cid))
	_claim_seq = int(d.get("claim_seq", 0))
	claim_closed_total = maxi(0, int(d.get("claim_closed_total", 0)))
	bad_debt_total = maxi(0, int(d.get("bad_debt_total", 0)))
	var st: Dictionary = d.get("stock", {}) if typeof(d.get("stock", {})) == TYPE_DICTIONARY else {}
	for iid in st.keys():
		var e: Dictionary = st[iid]
		if not stock.has(String(iid)):
			continue
		var cur: Dictionary = stock[String(iid)]
		cur["qty"] = clampi(int(e.get("qty", cur.get("qty", 0))), 0, int(cur.get("max", 1)))
		stock[String(iid)] = cur
	var od: Dictionary = d.get("orders", {}) if typeof(d.get("orders", {})) == TYPE_DICTIONARY else {}
	for oid in od.keys():
		if typeof(od[oid]) == TYPE_DICTIONARY:
			orders[String(oid)] = (od[oid] as Dictionary).duplicate(true)
	for e in d.get("log", []):
		if typeof(e) == TYPE_DICTIONARY:
			log.append((e as Dictionary).duplicate(true))
	if log.size() > LOG_CAP:
		log = log.slice(log.size() - LOG_CAP, log.size())
	_tx_seq = int(d.get("tx_seq", 0))
	var tx_cache: Variant = d.get("tx_cache", {})
	if tx_cache is Dictionary:
		for key in (tx_cache as Dictionary).keys():
			var value: Variant = (tx_cache as Dictionary)[key]
			if value is Dictionary:
				_tx_cache[String(key)] = (value as Dictionary).duplicate(true)
	for raw_tx in d.get("tx_order", []):
		_tx_order.append(String(raw_tx))
	market_changed.emit()
	orders_changed.emit()
