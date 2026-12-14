extends Node
## P6g 音频事件一致性测试
## 目标：代码里每一处 play_ui / play_sfx / play_music 的事件 ID 都必须在
## data/audio_manifest.json 注册，否则运行时只会静默失败（曾出现 ui.craft_done 无映射）。
## 运行：godot --headless --path <project> res://tests/test_audio_events.tscn

const MANIFEST := "res://data/audio_manifest.json"
const SCAN_DIRS := ["res://scripts"]
const CALL_RE := "play_(?:ui|sfx|music)\\(\\s*\"([^\"]+)\""

var passed := 0
var failed := 0


func _ready() -> void:
	print("======== 沃野纪事 音频事件一致性测试（P6g）========")
	var manifest := _load_manifest()
	_check("清单可读", not manifest.is_empty(), str(manifest.size()))
	_check("清单条目 >= 40", manifest.size() >= 40, str(manifest.size()))

	var missing: Array = []
	var scanned := 0
	for path in _gd_files("res://scripts"):
		var src := _read(path)
		if src == "":
			continue
		var re := RegEx.new()
		re.compile(CALL_RE)
		for m in re.search_all(src):
			var id := m.get_string(1)
			scanned += 1
			# 动态拼接的 ID（footstep_%s）跳过静态校验，由运行期兜底
			if id.contains("%"):
				continue
			if not manifest.has(id):
				missing.append("%s -> %s" % [path.get_file(), id])

	_check("至少扫到 20 处调用", scanned >= 20, str(scanned))
	_check("所有音效事件都已注册", missing.is_empty(), ", ".join(missing))

	# 关键事件必须在场，防止有人删条目导致静默丢音
	for id in ["ui.open", "ui.close", "ui.confirm", "ui.error", "sfx.farming.plant",
			"sfx.farming.harvest", "sfx.farming.water", "sfx.animal.chicken",
			"sfx.animal.cow", "music.farm", "amb.spring_day"]:
		_check("注册 %s" % id, manifest.has(id), "")

	print("======== 音频事件一致性 通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _load_manifest() -> Dictionary:
	var out := {}
	var txt := _read(MANIFEST)
	if txt == "":
		return out
	var data = JSON.parse_string(txt)
	if typeof(data) != TYPE_DICTIONARY:
		return out
	for e in (data as Dictionary).get("entries", []):
		if typeof(e) == TYPE_DICTIONARY:
			out[String((e as Dictionary).get("id", ""))] = true
	return out


func _read(path: String) -> String:
	if not FileAccess.file_exists(path):
		return ""
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	return f.get_as_text()


func _gd_files(dir: String) -> Array:
	var out: Array = []
	var d := DirAccess.open(dir)
	if d == null:
		return out
	d.list_dir_begin()
	var name := d.get_next()
	while name != "":
		if name.begins_with("."):
			name = d.get_next()
			continue
		var full := dir.path_join(name)
		if d.current_is_dir():
			out.append_array(_gd_files(full))
		elif name.ends_with(".gd"):
			out.append(full)
		name = d.get_next()
	d.list_dir_end()
	return out


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		passed += 1
		print("  [PASS] %s" % name)
	else:
		failed += 1
		print("  [FAIL] %s %s" % [name, detail])