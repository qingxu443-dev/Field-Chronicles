extends RefCounted
class_name SaveArchive
## SaveArchive —— .fcsave 单文件封装的打包/解包与完整性校验（S1）
## 格式（自定义、无解压过程，避免 ZIP 炸弹）：magic(8) + header_len(u32 LE) + header_json + payload
## magic = "FCSAVE01"；header 是 manifest.json 的 UTF-8 内容；payload 是存档 JSON 原始字节。
## 摘要固定 SHA-256，只用于发现意外损坏，不是签名、不防人为篡改。

const MAGIC := "FCSAVE01"
const FORMAT_ID := "field_chronicles_save"
const GAME_ID := "field_chronicles"
const FORMAT_VERSION := 1
const MAX_TOTAL_BYTES := 64 * 1024 * 1024
const MAX_HEADER_BYTES := 64 * 1024

const CODE_OK := "OK"
const CODE_TOO_LARGE := "TOO_LARGE"
const CODE_MAGIC_INVALID := "MAGIC_INVALID"
const CODE_HEADER_INVALID := "HEADER_INVALID"
const CODE_FORMAT_UNSUPPORTED := "FORMAT_UNSUPPORTED"
const CODE_GAME_MISMATCH := "GAME_MISMATCH"
const CODE_PAYLOAD_MISSING := "PAYLOAD_MISSING"
const CODE_SIZE_MISMATCH := "SIZE_MISMATCH"
const CODE_CHECKSUM_MISMATCH := "CHECKSUM_MISMATCH"


static func sha256_hex(bytes: PackedByteArray) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(bytes)
	return ctx.finish().hex_encode()


static func _u32(v: int) -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(4)
	b.encode_u32(0, v)
	return b


## 打包：save_text 是槽位原始 JSON 文本；meta 至少包含 game_version / save_schema_version
static func pack(save_text: String, meta: Dictionary = {}) -> Dictionary:
	var payload := save_text.to_utf8_buffer()
	if payload.size() > MAX_TOTAL_BYTES:
		return {"ok": false, "code": CODE_TOO_LARGE, "message": "存档太大，无法导出"}
	var cal: Dictionary = {}
	var eco: Dictionary = {}
	var parsed: Variant = JSON.parse_string(save_text)
	if typeof(parsed) == TYPE_DICTIONARY:
		var cd = (parsed as Dictionary).get("calendar", {})
		var ed = (parsed as Dictionary).get("economy", {})
		if typeof(cd) == TYPE_DICTIONARY:
			cal = cd
		if typeof(ed) == TYPE_DICTIONARY:
			eco = ed
	var manifest := {
		"format_id": FORMAT_ID,
		"format_version": FORMAT_VERSION,
		"game_id": GAME_ID,
		"game_version": String(meta.get("game_version", "0.5.8-dev")),
		"save_schema_version": int(meta.get("save_schema_version", 0)),
		"created_at_utc": Time.get_datetime_string_from_system(true, true),
		"original_saved_at": String((parsed as Dictionary).get("saved_at", "")) if typeof(parsed) == TYPE_DICTIONARY else "",
		"payload_path": "save.json",
		"payload_size_bytes": payload.size(),
		"payload_sha256": sha256_hex(payload),
		"preview": {
			"year": int(cal.get("year", 1)),
			"season": clampi(int(cal.get("season", 0)), 0, 3),
			"day": int(cal.get("day", 1)),
			"money": int(eco.get("money", 0)),
		},
	}
	var header := JSON.stringify(manifest).to_utf8_buffer()
	if header.size() > MAX_HEADER_BYTES:
		return {"ok": false, "code": CODE_HEADER_INVALID, "message": "封装头过大"}
	var out := MAGIC.to_utf8_buffer()
	out.append_array(_u32(header.size()))
	out.append_array(header)
	out.append_array(payload)
	return {"ok": true, "code": CODE_OK, "message": "", "bytes": out, "manifest": manifest}


static func unpack(bytes: PackedByteArray) -> Dictionary:
	if bytes.size() > MAX_TOTAL_BYTES:
		return {"ok": false, "code": CODE_TOO_LARGE, "message": "文件超过 64 MiB，拒绝导入"}
	if bytes.size() < 12:
		return {"ok": false, "code": CODE_MAGIC_INVALID, "message": "不是有效的存档文件（长度不足）"}
	var magic := bytes.slice(0, 8).get_string_from_utf8()
	if magic != MAGIC:
		return {"ok": false, "code": CODE_MAGIC_INVALID, "message": "不是《沃野纪事》的存档文件"}
	var hlen := bytes.decode_u32(8)
	if hlen <= 0 or hlen > MAX_HEADER_BYTES or 12 + hlen > bytes.size():
		return {"ok": false, "code": CODE_HEADER_INVALID, "message": "存档封装头损坏"}
	var header_text := bytes.slice(12, 12 + hlen).get_string_from_utf8()
	var manifest: Variant = JSON.parse_string(header_text)
	if typeof(manifest) != TYPE_DICTIONARY:
		return {"ok": false, "code": CODE_HEADER_INVALID, "message": "存档清单无法解析"}
	var m: Dictionary = manifest
	if String(m.get("format_id", "")) != FORMAT_ID or String(m.get("game_id", "")) != GAME_ID:
		return {"ok": false, "code": CODE_GAME_MISMATCH, "message": "这不是本游戏的存档文件"}
	if int(m.get("format_version", 0)) != FORMAT_VERSION:
		return {"ok": false, "code": CODE_FORMAT_UNSUPPORTED, "message": "存档封装版本不受支持（v%d）" % int(m.get("format_version", 0))}
	if String(m.get("payload_path", "")) != "save.json":
		return {"ok": false, "code": CODE_HEADER_INVALID, "message": "存档载荷路径非法"}
	var payload := bytes.slice(12 + hlen)
	if payload.is_empty():
		return {"ok": false, "code": CODE_PAYLOAD_MISSING, "message": "存档没有数据"}
	if payload.size() != int(m.get("payload_size_bytes", -1)):
		return {"ok": false, "code": CODE_SIZE_MISMATCH, "message": "存档长度与清单不一致"}
	if sha256_hex(payload) != String(m.get("payload_sha256", "")).to_lower():
		return {"ok": false, "code": CODE_CHECKSUM_MISMATCH, "message": "存档校验失败（可能已损坏）"}
	return {"ok": true, "code": CODE_OK, "message": "", "manifest": m, "payload": payload, "payload_text": payload.get_string_from_utf8()}
