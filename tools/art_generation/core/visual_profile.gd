extends RefCounted
## ARTGEN VisualProfile —— 把通过校验的 profile 字典变成类型化只读访问器。
## 不读文件、不校验；校验由 artgen_config_loader.gd 负责。

var data: Dictionary


func _init(source: Dictionary) -> void:
	data = source.duplicate(true)


func profile_id() -> String:
	return String(data.get("profile_id", ""))


func tile_px() -> int:
	return int(data.get("base_tile_px", 32))


func object_px() -> int:
	return int(data.get("large_object_cell_px", 64))


func outline_mode() -> String:
	return String(data.get("outline_mode", "none"))


func contrast() -> String:
	return String(data.get("contrast", "medium"))


func shading_steps() -> int:
	return int(data.get("shading_steps", 3))


func texture_density() -> float:
	return float(data.get("texture_density", 0.0))


func pixel_cluster_scale() -> int:
	return maxi(1, int(data.get("pixel_cluster_scale", 1)))


## 季节覆盖只替换存在同名键的颜色；返回 HTML 颜色字符串。
func color(key: String, season: String = "") -> String:
	var seasonal: Dictionary = data.get("seasonal_palette_overrides", {}) as Dictionary
	if season != "" and seasonal.has(season):
		var over: Dictionary = seasonal[season] as Dictionary
		if over.has(key):
			return String(over[key])
	var palette: Dictionary = data.get("palette", {}) as Dictionary
	return String(palette.get(key, "#FF00FF"))


func color_value(key: String, season: String = "") -> Color:
	return Color.html(color(key, season))
