extends Node
## WorldObjectManager —— 野外树石的清理状态与采集掉落
##
## 地图上的树石是固定 seed 生成的，位置可复现；玩家清掉一棵树、撬走一块石头之后，
## 只把这个格子的「已清理」标记存进存档，重进游戏就不会再长出来。

signal changed

## 可徒手/用工具采集的物件：3 大石、4 碎石、5 树桩（0/1 大树要工地清障，2 灌木纯装饰）
const LOOT := {
	3: {"item": "stone", "n": 2, "prompt": "撬开大石", "verb": "撬下碎石"},
	4: {"item": "stone", "n": 1, "prompt": "捡碎石", "verb": "捡起碎石"},
	5: {"item": "timber", "n": 1, "prompt": "收走树桩", "verb": "劈下木料"},
}

## 清障单价：每处树石 80 金币，按实际占地的数量计价
const CLEAR_COST_PER_OBJECT := 80

var cleared: Dictionary = {}   # "x,y" -> true
var _loaded := false


func key_of(cell: Vector2i) -> String:
	return "%d,%d" % [cell.x, cell.y]


func is_cleared(cell: Vector2i) -> bool:
	return cleared.has(key_of(cell))


func mark_cleared(cell: Vector2i) -> void:
	cleared[key_of(cell)] = true
	changed.emit()


func cleared_count() -> int:
	return cleared.size()


func loot_for(kind: int) -> Dictionary:
	return LOOT.get(kind, {})


func is_harvestable(kind: int) -> bool:
	return LOOT.has(kind)


func prompt_for(kind: int) -> String:
	return String(LOOT.get(kind, {}).get("prompt", ""))


func reset() -> void:
	cleared.clear()
	changed.emit()


func serialize() -> Dictionary:
	return {"cleared": cleared.keys()}


func deserialize(d: Dictionary) -> void:
	cleared.clear()
	for k in d.get("cleared", []):
		cleared[String(k)] = true
	changed.emit()
