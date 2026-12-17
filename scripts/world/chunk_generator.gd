extends RefCounted
## ChunkGenerator —— 512×512 南境荒野的纯数据生成器（不创建任何节点）
##
## 地图按 64×64 格切成 8×8 共 64 个 Chunk。所有地形/物件只由 (格坐标 + 世界 seed)
## 计算得出：同一个 seed 永远生成同一份世界；节点卸载后无需保留任何「地图数据副本」，
## 重新载入 Chunk 时再次调用本生成器即可恢复原貌（动态改动只存于 StreamWorldState）。
##
## 性能：生成结果按 Chunk 缓存在本对象内（纯逻辑数组，不含节点）；每个 Chunk 一次
## 单遍扫描把地形/装饰/树石一起算完，避免 4096 格逐项重复函数调用导致卡顿。

const TILE := 32
const MAP_SIZE := 512
const CHUNK_SIZE := 64
const CHUNKS_PER_SIDE := 8
const TOTAL_CHUNKS := 64
const GEN_SEED := 20261217
const GEN_VERSION := 1

# terrain.png 图集坐标（与 FarmWorld / TownWorld 保持同一套地表语言）
const T_GRASS_A := Vector2i(0, 0)
const T_GRASS_B := Vector2i(1, 0)
const T_GRASS_C := Vector2i(2, 0)
const T_DIRT := Vector2i(3, 0)
const T_PATH := Vector2i(4, 0)
const T_WATER_A := Vector2i(5, 0)
const T_WATER_B := Vector2i(6, 0)
const T_SAND := Vector2i(7, 0)
const T_FOREST_A := Vector2i(1, 1)
const T_FOREST_B := Vector2i(2, 1)
const T_WOOD := Vector2i(6, 1)
const T_FLOWER := Vector2i(4, 1)
const T_GRASS_BRIGHT := Vector2i(0, 3)
const T_GRASS_MID := Vector2i(1, 3)
const T_GRASS_SOFT := Vector2i(2, 3)
const T_GRASS_FOREST_FLOOR := Vector2i(3, 3)
const T_GRASS_FLOWERFIELD := Vector2i(4, 3)
const T_GRASS_SPARSE := Vector2i(5, 3)
const T_WATER_C := Vector2i(4, 2)

# 主路：南北纵贯 x=255..257；东西横穿 y=255..257（路口在 256,256），跨河处自动成木桥
const TRAIL_X0 := 255
const TRAIL_X1 := 257
const TRAIL_Y0 := 255
const TRAIL_Y1 := 257

# 湖塘：[中心x, 中心y, 半径x, 半径y]（椭圆）
const PONDS := [
	[92, 404, 34, 27],
	[160, 478, 15, 12],
	[468, 70, 17, 14],
	[452, 468, 22, 16],
	[58, 92, 16, 15],
]

# objects.png 变体表（与 FarmWorld 的树石语义一致）
const VARIANTS := {
	0: [0, 6, 7],      # 大树
	1: [1],            # 小树
	2: [2, 8, 10],     # 灌木
	3: [3, 9],         # 大石（可采集）
	4: [4],            # 碎石（可采集）
	5: [5, 11],        # 树桩 / 原木（可采集）
}

const BIOME_WOOD := 0
const BIOME_MEADOW := 1
const BIOME_HIGHLAND := 2
const BIOME_GRASS := 3

var world_seed: int = GEN_SEED
var _cache: Dictionary = {}   # chunk -> {terrain: PackedInt32Array, decor, kinds, objects}


func _init(p_seed: int = GEN_SEED) -> void:
	world_seed = p_seed


func in_bounds(cell: Vector2i) -> bool:
	return cell.x >= 0 and cell.y >= 0 and cell.x < MAP_SIZE and cell.y < MAP_SIZE


func chunk_of(cell: Vector2i) -> Vector2i:
	var cx := int(floor(float(cell.x) / float(CHUNK_SIZE)))
	var cy := int(floor(float(cell.y) / float(CHUNK_SIZE)))
	return Vector2i(cx, cy)


func chunk_in_bounds(chunk: Vector2i) -> bool:
	return chunk.x >= 0 and chunk.y >= 0 and chunk.x < CHUNKS_PER_SIDE and chunk.y < CHUNKS_PER_SIDE


func chunk_origin(chunk: Vector2i) -> Vector2i:
	return Vector2i(chunk.x * CHUNK_SIZE, chunk.y * CHUNK_SIZE)


func chunk_cell_rect(chunk: Vector2i) -> Rect2i:
	return Rect2i(chunk_origin(chunk), Vector2i(CHUNK_SIZE, CHUNK_SIZE))


func chunk_at_index(index: int) -> Vector2i:
	if index < 0 or index >= TOTAL_CHUNKS:
		return Vector2i(-1, -1)
	return Vector2i(index % CHUNKS_PER_SIDE, int(floor(float(index) / float(CHUNKS_PER_SIDE))))


func _hash_xy(x: int, y: int, salt: int = 0) -> int:
	var n: int = x * 374761393 + y * 668265263 + world_seed * 982451653 + salt * 2246822519
	n = (n ^ (n >> 13)) * 1274126177
	n = n ^ (n >> 16)
	return absi(n)


func hash_at(cell: Vector2i, salt: int = 0) -> int:
	return _hash_xy(cell.x, cell.y, salt)


# ---------------------------------------------------------------- 地形规则（公开查询）
func river_center_x(y: int) -> int:
	return 396 + int(round(11.0 * sin(float(y) * 0.055)))


func _in_pond_xy(x: int, y: int) -> bool:
	for raw in PONDS:
		var p: Array = raw
		var dx := float(x - int(p[0])) / float(p[2])
		if dx > 1.0 or dx < -1.0:
			continue
		var dy := float(y - int(p[1])) / float(p[3])
		if dy > 1.0 or dy < -1.0:
			continue
		if dx * dx + dy * dy <= 1.0:
			return true
	return false


func _natural_water_xy(x: int, y: int, rx: int) -> bool:
	if x >= 360 and x <= 432 and absi(x - rx) <= 4:
		return true
	return _in_pond_xy(x, y)


func is_natural_water(cell: Vector2i) -> bool:
	if not in_bounds(cell):
		return false
	return _natural_water_xy(cell.x, cell.y, river_center_x(cell.y))


func is_path(cell: Vector2i) -> bool:
	if not in_bounds(cell):
		return false
	var vertical := cell.x >= TRAIL_X0 and cell.x <= TRAIL_X1
	var horizontal := cell.y >= TRAIL_Y0 and cell.y <= TRAIL_Y1
	return vertical or horizontal


func is_bridge(cell: Vector2i) -> bool:
	return is_path(cell) and is_natural_water(cell)


func is_water(cell: Vector2i) -> bool:
	if not in_bounds(cell):
		return false
	return is_natural_water(cell) and not is_path(cell)


func is_solid(cell: Vector2i) -> bool:
	return not in_bounds(cell) or is_water(cell)


func biome_of(cell: Vector2i) -> String:
	match _biome_id(cell.x, cell.y, river_center_x(cell.y)):
		BIOME_WOOD:
			return "woodland"
		BIOME_MEADOW:
			return "meadow"
		BIOME_HIGHLAND:
			return "highland"
		_:
			return "grassland"


func _biome_id(x: int, y: int, rx: int) -> int:
	if x < 150 and y < 310:
		return BIOME_WOOD
	if y > 330 and x > 250 and x < 386:
		return BIOME_WOOD
	if y < 72 or (x > 420 and y < 190):
		return BIOME_HIGHLAND
	if x > rx + 6 and y >= 72 and y <= 390:
		return BIOME_MEADOW
	if y >= 130 and y <= 250 and x >= 170 and x <= 340:
		return BIOME_MEADOW
	return BIOME_GRASS


func _enc(c: Vector2i) -> int:
	return c.x + c.y * 8


func _dec(code: int) -> Vector2i:
	return Vector2i(code % 8, int(floor(float(code) / 8.0)))


# ---------------------------------------------------------------- 单 Chunk 数据生成
func _ensure_chunk(chunk: Vector2i) -> Dictionary:
	if _cache.has(chunk):
		return _cache[chunk]
	if not chunk_in_bounds(chunk):
		return {}
	var origin := chunk_origin(chunk)
	var terrain := PackedInt32Array()
	terrain.resize(CHUNK_SIZE * CHUNK_SIZE)
	var decor := PackedInt32Array()
	decor.resize(CHUNK_SIZE * CHUNK_SIZE)
	decor.fill(-1)
	var kinds := PackedInt32Array()
	kinds.resize(CHUNK_SIZE * CHUNK_SIZE)
	kinds.fill(-1)
	var objects: Array = []

	# 先算带 1 格外扩边的自然水面表（66×66），供水岸/物件判断直接查表
	var side := CHUNK_SIZE + 2
	var water_grid := PackedByteArray()
	water_grid.resize(side * side)
	var wx0 := origin.x - 1
	for gy_i in side:
		var gy := origin.y - 1 + gy_i
		var rx := river_center_x(gy)
		var row_base := gy_i * side
		for gx_i in side:
			var gx := wx0 + gx_i
			if _natural_water_xy(gx, gy, rx):
				water_grid[row_base + gx_i] = 1

	var seed_mix := world_seed * 982451653
	for ly in CHUNK_SIZE:
		var gy := origin.y + ly
		var rx := river_center_x(gy)
		var gy_in_y_range := gy >= 72 and gy <= 390
		var gy_high := gy < 72
		var gy_wood_band := gy > 330
		var gy_meadow_band := gy >= 130 and gy <= 250
		var gy_near_trail := gy >= TRAIL_Y0 - 1 and gy <= TRAIL_Y1 + 1
		var row_off := ly * CHUNK_SIZE
		var g_off := (ly + 1) * side
		for lx in CHUNK_SIZE:
			var gx := origin.x + lx
			var idx := row_off + lx
			var nat := water_grid[g_off + lx + 1] == 1
			var path_cell := (gx >= TRAIL_X0 and gx <= TRAIL_X1) \
				or (gy >= TRAIL_Y0 and gy <= TRAIL_Y1)
			var bridge := path_cell and nat
			var water := nat and not path_cell
			var shore := false
			if not path_cell and not water:
				shore = water_grid[g_off + lx] == 1 or water_grid[g_off + lx + 2] == 1 \
					or water_grid[ly * side + lx + 1] == 1 or water_grid[(ly + 2) * side + lx + 1] == 1

			# 每格只算一次基础 hash，其余用途派生
			var h: int = gx * 374761393 + gy * 668265263 + seed_mix
			h = (h ^ (h >> 13)) * 1274126177
			h = h ^ (h >> 16)
			h = absi(h)

			# ---- 地形
			var code := 0
			if bridge:
				code = _enc(T_WOOD)
			elif path_cell:
				code = _enc(T_DIRT if h % 5 == 0 else T_PATH)
			elif water:
				if h % 11 == 0:
					code = _enc(T_WATER_C)
				elif h % 7 == 0:
					code = _enc(T_WATER_B)
				else:
					code = _enc(T_WATER_A)
			elif shore:
				code = _enc(T_SAND)
			else:
				var biome := BIOME_GRASS
				if (gx < 150 and gy < 310) or (gy_wood_band and gx > 250 and gx < 386):
					biome = BIOME_WOOD
				elif gy_high or (gx > 420 and gy < 190):
					biome = BIOME_HIGHLAND
				elif (gx > rx + 6 and gy_in_y_range) or (gy_meadow_band and gx >= 170 and gx <= 340):
					biome = BIOME_MEADOW
				var h2 := absi((h ^ (h >> 7)) * 2654435761 + 97)
				match biome:
					BIOME_WOOD:
						if h2 % 19 == 0:
							code = _enc(T_GRASS_FOREST_FLOOR)
						elif h2 % 7 == 0:
							code = _enc(T_GRASS_SPARSE)
						elif h2 % 2 == 0:
							code = _enc(T_GRASS_FOREST_FLOOR)
						else:
							code = _enc(T_GRASS_MID)
					BIOME_MEADOW:
						if h2 % 23 == 0:
							code = _enc(T_FLOWER)
						elif h2 % 9 == 0:
							code = _enc(T_GRASS_FLOWERFIELD)
						elif h2 % 4 == 0:
							code = _enc(T_GRASS_BRIGHT)
						elif h2 % 2 == 0:
							code = _enc(T_GRASS_A)
						else:
							code = _enc(T_GRASS_SOFT)
					BIOME_HIGHLAND:
						if h2 % 17 == 0:
							code = _enc(T_GRASS_SPARSE)
						elif h2 % 5 == 0:
							code = _enc(T_GRASS_C)
						elif h2 % 2 == 0:
							code = _enc(T_GRASS_SOFT)
						else:
							code = _enc(T_GRASS_MID)
					_:
						if h2 % 29 == 0:
							code = _enc(T_FLOWER)
						elif h2 % 11 == 0:
							code = _enc(T_GRASS_BRIGHT)
						elif h2 % 6 == 0:
							code = _enc(T_GRASS_MID)
						elif h2 % 2 == 0:
							code = _enc(T_GRASS_A)
						else:
							code = _enc(T_GRASS_B)
				# ---- 小型地表装饰
				if h2 % (34 if biome == BIOME_WOOD else 47) == 0:
					if h2 % 5 == 0:
						decor[idx] = _enc(T_FOREST_A if biome == BIOME_WOOD else T_FLOWER)
					elif biome == BIOME_WOOD:
						decor[idx] = _enc(T_FOREST_B)
				# ---- 树石物件（避开主路及其两侧 1 格）
				if not (gy_near_trail or (gx >= TRAIL_X0 - 1 and gx <= TRAIL_X1 + 1)):
					var h3 := absi((h ^ (h >> 11)) * 2246822519 + 33)
					var r := h3 % 10000
					var kind := -1
					match biome:
						BIOME_WOOD:
							if r < 180:
								kind = 0
							elif r < 220:
								kind = 1
							elif r < 255:
								kind = 2
							elif r < 265:
								kind = 3
							elif r < 285:
								kind = 4
							elif r < 297:
								kind = 5
						BIOME_MEADOW:
							if r < 22:
								kind = 1
							elif r < 52:
								kind = 2
							elif r < 61:
								kind = 3
							elif r < 83:
								kind = 4
							elif r < 95:
								kind = 5
						BIOME_HIGHLAND:
							if r < 28:
								kind = 0
							elif r < 46:
								kind = 2
							elif r < 72:
								kind = 3
							elif r < 98:
								kind = 4
							elif r < 108:
								kind = 5
						_:
							if r < 26:
								kind = 0
							elif r < 42:
								kind = 1
							elif r < 66:
								kind = 2
							elif r < 76:
								kind = 3
							elif r < 98:
								kind = 4
							elif r < 110:
								kind = 5
					if kind >= 0:
						var vs: Array = VARIANTS.get(kind, [kind])
						kinds[idx] = kind
						objects.append({
							"cell": Vector2i(gx, gy),
							"kind": kind,
							"variant": int(vs[(h3 >> 4) % vs.size()]),
							"flip": bool(h3 % 2 == 0),
							"id": "wild_%d_%d" % [gx, gy],
						})
			terrain[idx] = code
	var data := {"terrain": terrain, "decor": decor, "kinds": kinds, "objects": objects}
	_cache[chunk] = data
	return data


func terrain_coords(cell: Vector2i) -> Vector2i:
	if not in_bounds(cell):
		return T_GRASS_A
	var chunk := chunk_of(cell)
	var data := _ensure_chunk(chunk)
	var origin := chunk_origin(chunk)
	var idx := (cell.y - origin.y) * CHUNK_SIZE + (cell.x - origin.x)
	return _dec(int((data["terrain"] as PackedInt32Array)[idx]))


func decor_coords(cell: Vector2i) -> Vector2i:
	if not in_bounds(cell):
		return Vector2i(-1, -1)
	var chunk := chunk_of(cell)
	var data := _ensure_chunk(chunk)
	var origin := chunk_origin(chunk)
	var idx := (cell.y - origin.y) * CHUNK_SIZE + (cell.x - origin.x)
	var code := int((data["decor"] as PackedInt32Array)[idx])
	return Vector2i(-1, -1) if code < 0 else _dec(code)


func object_kind_at(cell: Vector2i) -> int:
	if not in_bounds(cell):
		return -1
	var chunk := chunk_of(cell)
	var data := _ensure_chunk(chunk)
	var origin := chunk_origin(chunk)
	var idx := (cell.y - origin.y) * CHUNK_SIZE + (cell.x - origin.x)
	return int((data["kinds"] as PackedInt32Array)[idx])


func chunk_data(chunk: Vector2i) -> Dictionary:
	if not chunk_in_bounds(chunk):
		return {"terrain": PackedInt32Array(), "decor": PackedInt32Array(), "kinds": PackedInt32Array(), "objects": []}
	return _ensure_chunk(chunk)


func objects_in_chunk(chunk: Vector2i) -> Array:
	if not chunk_in_bounds(chunk):
		return []
	var data := _ensure_chunk(chunk)
	return (data["objects"] as Array).duplicate(true)


func terrain_hash(chunk: Vector2i) -> int:
	if not chunk_in_bounds(chunk):
		return 0
	var data := _ensure_chunk(chunk)
	var terrain: PackedInt32Array = data["terrain"]
	var acc := 17
	for i in [0, 31, 63, 1024, 2048, 4095]:
		acc = (acc * 31 + int(terrain[i])) & 0x7fffffff
	return acc