extends RefCounted
## ARTGEN Atlas Manifest v1 —— 生成图集的帧表与校验。
## 只校验内存里的 manifest + 已生成 Image，不读写文件；写盘与哈希由执行器负责。

const SCHEMA_VERSION := 1
const DEFAULT_MIN_OPAQUE := 0.02


## 返回错误列表；空数组表示通过。
static func validate(manifest: Dictionary, images: Dictionary) -> Array[String]:
	var errors: Array[String] = []
	if int(manifest.get("schema_version", 0)) != SCHEMA_VERSION:
		errors.append("manifest schema_version 必须是 %d" % SCHEMA_VERSION)
	var atlases: Array = manifest.get("atlases", [])
	if atlases.is_empty():
		errors.append("manifest 至少需要一张图集")
	var seen_files := {}
	for raw in atlases:
		if typeof(raw) != TYPE_DICTIONARY:
			errors.append("atlas 条目必须是对象")
			continue
		var atlas: Dictionary = raw
		var file := String(atlas.get("file", ""))
		if file == "":
			errors.append("atlas.file 不能为空")
			continue
		if seen_files.has(file):
			errors.append("atlas 文件重复：%s" % file)
		seen_files[file] = true
		var image: Image = images.get(file)
		if image == null:
			errors.append("manifest 引用了未生成的图：%s" % file)
			continue
		var cell: Dictionary = atlas.get("cell", {})
		var cw := int(cell.get("w", 0))
		var ch := int(cell.get("h", 0))
		if cw <= 0 or ch <= 0:
			errors.append("%s cell 尺寸非法" % file)
			continue
		var cols := int(atlas.get("columns", 0))
		var rows := int(atlas.get("rows", 0))
		if cols <= 0 or rows <= 0:
			errors.append("%s 行列非法" % file)
			continue
		if image.get_width() != cols * cw or image.get_height() != rows * ch:
			errors.append("%s 图像 %dx%d 与 %d×%d 格 %dpx 不符" % [
				file, image.get_width(), image.get_height(), cols, rows, cw])
			continue
		var frames: Array = atlas.get("frames", [])
		if frames.size() != cols * rows:
			errors.append("%s 帧数 %d，应为 %d（每格一帧）" % [file, frames.size(), cols * rows])
		var ids := {}
		var covered := {}
		for raw_frame in frames:
			if typeof(raw_frame) != TYPE_DICTIONARY:
				errors.append("%s 帧条目必须是对象" % file)
				continue
			var frame: Dictionary = raw_frame
			var fid := String(frame.get("id", ""))
			if fid == "":
				errors.append("%s 有帧缺少 id" % file)
			elif ids.has(fid):
				errors.append("%s 帧 id 重复：%s" % [file, fid])
			ids[fid] = true
			var col := int(frame.get("col", -1))
			var row := int(frame.get("row", -1))
			if col < 0 or row < 0 or col >= cols or row >= rows:
				errors.append("%s 帧 %s 坐标越界 (%d,%d)" % [file, fid, col, row])
				continue
			var key := "%d,%d" % [col, row]
			if covered.has(key):
				errors.append("%s 格子 (%d,%d) 被多帧占用" % [file, col, row])
			covered[key] = true
			var ratio := float(frame.get("min_opaque_ratio", atlas.get("min_opaque_ratio", DEFAULT_MIN_OPAQUE)))
			if _opaque_ratio(image, col * cw, row * ch, cw, ch) < ratio:
				errors.append("%s 帧 %s 近乎空白（透明占比过高）" % [file, fid])
		if covered.size() != cols * rows:
			errors.append("%s 只覆盖 %d/%d 格" % [file, covered.size(), cols * rows])
	var inputs: Array = manifest.get("inputs", [])
	for raw in inputs:
		if typeof(raw) != TYPE_DICTIONARY:
			errors.append("manifest.inputs 条目必须是对象")
			continue
		var p := String((raw as Dictionary).get("path", ""))
		var sha := String((raw as Dictionary).get("sha256", ""))
		if p == "" or sha.length() != 64:
			errors.append("manifest 输入哈希条目非法：%s" % p)
	return errors


static func frame_count(manifest: Dictionary) -> int:
	var n := 0
	for raw in manifest.get("atlases", []):
		if typeof(raw) == TYPE_DICTIONARY:
			n += int(((raw as Dictionary).get("frames", []) as Array).size())
	return n


static func _opaque_ratio(image: Image, ox: int, oy: int, w: int, h: int) -> float:
	var total := maxi(1, w * h)
	var opaque := 0
	for y in range(oy, oy + h):
		for x in range(ox, ox + w):
			if image.get_pixel(x, y).a > 0.04:
				opaque += 1
	return float(opaque) / float(total)
