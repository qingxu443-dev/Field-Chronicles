extends Node
## SaveTransferService —— 存档导出/导入/预览/目标槽安全写入（S2–S4）
## 纪律：导入只写目标槽，不把数据 apply 到当前世界；覆盖前必须建可验证备份；
## 任何一步失败都不破坏原槽位；.fcsave 解包不走 ZIP，天然没有路径穿越与解压炸弹。

const Archive := preload("res://scripts/core/save_archive.gd")
const MAX_IMPORT_BYTES := 64 * 1024 * 1024
const GAME_VERSION := "0.5.8-dev"

const CODE_OK := "OK"
const CODE_FILE_MISSING := "FILE_MISSING"
const CODE_FILE_UNREADABLE := "FILE_UNREADABLE"
const CODE_TOO_LARGE := "TOO_LARGE"
const CODE_TARGET_INVALID := "TARGET_INVALID"
const CODE_NEEDS_CONFIRM := "NEEDS_CONFIRM"
const CODE_WRITE_FAILED := "WRITE_FAILED"
const CODE_VERIFY_FAILED := "VERIFY_FAILED"

signal exported(slot: int, path: String)
signal imported(slot: int, path: String)


## 导出槽位到 .fcsave 字节（不落盘）
func export_slot_bytes(slot: int) -> Dictionary:
	var r := SaveManager.read_slot_bytes(slot)
	if not r.get("ok", false):
		return {"ok": false, "code": String(r.get("code", "")), "message": String(r.get("message", ""))}
	var d := SaveManager.decode_save_text(String((r.get("details", {}) as Dictionary).get("text", "")))
	if not d.get("ok", false):
		return {"ok": false, "code": String(d.get("code", "")), "message": "槽位存档无法解析：%s" % String(d.get("message", ""))}
	var meta := {
		"game_version": GAME_VERSION,
		"save_schema_version": SaveManager.SAVE_VERSION,
	}
	var packed := Archive.pack(String((r.get("details", {}) as Dictionary).get("text", "")), meta)
	if not packed.get("ok", false):
		return packed
	return {"ok": true, "code": CODE_OK, "bytes": packed["bytes"], "manifest": packed["manifest"],
		"preview": SaveManager.build_save_preview((d.get("details", {}) as Dictionary).get("data", {}), {"slot": slot})}


## 导出到指定路径：先写临时文件 → 读回逐字节比对 → rename；已存在且未允许覆盖则拒绝
func export_slot_to_file(slot: int, path: String, overwrite: bool = false) -> Dictionary:
	var e := export_slot_bytes(slot)
	if not e.get("ok", false):
		return e
	if FileAccess.file_exists(path) and not overwrite:
		return {"ok": false, "code": "FILE_EXISTS", "message": "目标文件已存在，未覆盖"}
	var tmp := path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return {"ok": false, "code": CODE_WRITE_FAILED, "message": "无法写入导出文件"}
	f.store_buffer(e["bytes"])
	f.close()
	var back := FileAccess.get_file_as_bytes(tmp)
	if back.size() != (e["bytes"] as PackedByteArray).size() or Archive.sha256_hex(back) != Archive.sha256_hex(e["bytes"]):
		DirAccess.remove_absolute(tmp)
		return {"ok": false, "code": CODE_VERIFY_FAILED, "message": "导出文件校验失败，已清理"}
	var err := DirAccess.rename_absolute(tmp, path)
	if err != OK:
		DirAccess.remove_absolute(tmp)
		return {"ok": false, "code": CODE_WRITE_FAILED, "message": "导出文件改名失败"}
	exported.emit(slot, path)
	return {"ok": true, "code": CODE_OK, "message": "导出成功", "path": path, "manifest": e.get("manifest", {})}


## 读取文件并校验为大档案（只读，不接触槽位）
func inspect_file(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {"ok": false, "code": CODE_FILE_MISSING, "message": "文件不存在"}
	var size := (FileAccess.open(path, FileAccess.READ)).get_length() if FileAccess.open(path, FileAccess.READ) != null else -1
	if size <= 0 or size > MAX_IMPORT_BYTES:
		return {"ok": false, "code": CODE_TOO_LARGE, "message": "文件为空或超过 64 MiB"}
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.is_empty():
		return {"ok": false, "code": CODE_FILE_UNREADABLE, "message": "文件无法读取"}
	return inspect_bytes(bytes)


## 只读预览导入文件：解包 → decode（纯函数）→ 预览；不写盘、不改世界
func inspect_bytes(bytes: PackedByteArray) -> Dictionary:
	var un := Archive.unpack(bytes)
	if not un.get("ok", false):
		return un
	var d := SaveManager.decode_save_text(String(un["payload_text"]))
	if not d.get("ok", false):
		return {"ok": false, "code": String(d.get("code", "")), "message": "存档内容校验失败：%s" % String(d.get("message", "")), "manifest": un["manifest"]}
	var data: Dictionary = (d.get("details", {}) as Dictionary).get("data", {})
	var preview := SaveManager.build_save_preview(data, {
		"from_version": int((d.get("details", {}) as Dictionary).get("from_version", 0)),
		"will_migrate": int((d.get("details", {}) as Dictionary).get("from_version", 0)) < SaveManager.SAVE_VERSION,
	})
	# 清单 preview 与真实载荷交叉校验，不一致只提示、不阻断（清单仅作展示）
	var mp: Dictionary = (un["manifest"] as Dictionary).get("preview", {})
	if not mp.is_empty() and (int(mp.get("year", -1)) != int(preview["year"]) or int(mp.get("money", -1)) != int(preview["money"])):
		preview["preview_mismatch"] = true
	return {"ok": true, "code": CODE_OK, "manifest": un["manifest"], "preview": preview,
		"data": data, "payload_text": String(un["payload_text"])}


## 导入到目标槽：先查目标状态（是否需二次确认）→ 解码 → 覆盖前备份 → 安全替换 → 读回校验。
## opts: require_confirm(bool 默认 true)、confirm_overwrite(bool)、confirm_auto_slot(bool)
func import_file(path: String, target_slot: int, opts: Dictionary = {}) -> Dictionary:
	if not SaveManager._is_valid_slot(target_slot):
		return {"ok": false, "code": CODE_TARGET_INVALID, "message": "目标槽位不合法"}
	if not FileAccess.file_exists(path):
		return {"ok": false, "code": CODE_FILE_MISSING, "message": "文件不存在"}
	if FileAccess.get_file_as_bytes(path).size() > MAX_IMPORT_BYTES:
		return {"ok": false, "code": CODE_TOO_LARGE, "message": "文件超过 64 MiB"}
	return import_bytes(FileAccess.get_file_as_bytes(path), target_slot, opts.merged({"source_path": path}, true))


func import_bytes(bytes: PackedByteArray, target_slot: int, opts: Dictionary = {}) -> Dictionary:
	if not SaveManager._is_valid_slot(target_slot):
		return {"ok": false, "code": CODE_TARGET_INVALID, "message": "目标槽位不合法"}
	var ins := inspect_bytes(bytes)
	if not ins.get("ok", false):
		return ins
	var existing := SaveManager.slot_info(target_slot)
	var target_has_save := bool(existing.get("exists", false))
	var require_confirm := bool(opts.get("require_confirm", true))
	if target_has_save and require_confirm and not bool(opts.get("confirm_overwrite", false)):
		return {"ok": false, "code": CODE_NEEDS_CONFIRM, "message": "目标槽位已有存档，需要确认覆盖",
			"preview": ins["preview"], "target": existing}
	if target_slot == 0 and require_confirm and not bool(opts.get("confirm_auto_slot", false)):
		return {"ok": false, "code": CODE_NEEDS_CONFIRM, "message": "槽位 0 是自动存档，导入需要额外确认",
			"preview": ins["preview"], "target": existing}

	# 以解码后的规范化数据写入；解码在副本上完成，已包含迁移
	var data: Dictionary = ins["data"]
	var w := SaveManager.write_save_data(target_slot, data)
	if not w.get("ok", false):
		return {"ok": false, "code": String(w.get("code", CODE_WRITE_FAILED)), "message": String(w.get("message", "写入失败"))}

	# 读回验证：槽位内容必须可解码且与写入数据的日历/资金一致
	var back := SaveManager.read_slot_bytes(target_slot)
	if not back.get("ok", false):
		return {"ok": false, "code": CODE_VERIFY_FAILED, "message": "写入后读回失败"}
	var bd := SaveManager.decode_save_text(String((back.get("details", {}) as Dictionary).get("text", "")))
	if not bd.get("ok", false):
		return {"ok": false, "code": CODE_VERIFY_FAILED, "message": "写入后内容校验失败"}
	var a: Dictionary = (bd.get("details", {}) as Dictionary).get("data", {})
	var ok_cal := int((a.get("calendar", {}) as Dictionary).get("day_index", -1)) == int((data.get("calendar", {}) as Dictionary).get("day_index", -2))
	var ok_money := int((a.get("economy", {}) as Dictionary).get("money", -1)) == int((data.get("economy", {}) as Dictionary).get("money", -2))
	if not ok_cal or not ok_money:
		return {"ok": false, "code": CODE_VERIFY_FAILED, "message": "写入后数据不一致（原备份仍保留）"}
	imported.emit(target_slot, String(opts.get("source_path", "")))
	return {"ok": true, "code": CODE_OK, "message": "已导入到槽位 %d，请到存档界面读取" % target_slot,
		"slot": target_slot, "preview": ins["preview"]}
