extends Node
class_name MapGrid
## 地图网格系统（V4.0 Phase 6）：1m 网格 + 逐格属性（肥力 / 湿度 / 建筑占用）
##
## 用途：
## - 建筑按网格占地（与 TerrainWorld 的 1m 地块对齐，放置吸附、占用判定都走网格）
## - 种植/农业按格读写肥力与湿度（施肥、灌溉、作物需求等后续功能）
## - 其他需要"地面格子属性"的系统（陷阱、领地、寻路代价）统一从这里取数
##
## 存储：
## - 属性按 32×32 分块惰性生成（与地形 Chunk 同尺寸），默认值由世界种子 + 地表类型 + 高度确定性生成
## - 修改值以稀疏覆盖表保存（get_save_snapshot / restore_from_snapshot），只持久化被改过的格子
## - 建筑占用为稀疏字典；世界实体恢复时由 Main3D 重建，不写入存档

signal cell_attribute_changed(cell: Vector2i, field: String, value: float)

const CHUNK_SIZE: int = 32				## 每块 32×32 格
const CELL_SIZE: float = 1.0			## 一格 1m（与地形地块/建筑 size 对齐）

## 地表类型 → 基础肥力/湿度（索引与 TerrainWorld.PAINT_TYPES 对齐）
const PAINT_FERTILITY: Array[float] = [0.88, 0.72, 0.30, 0.08, 0.84, 0.80]
const PAINT_MOISTURE: Array[float] = [0.55, 0.42, 0.22, 0.12, 0.85, 0.96]

var _terrain: TerrainWorld = null
var _seed: int = 0
var _fert_noise: FastNoiseLite = null
var _moist_noise: FastNoiseLite = null

## 块缓存：Vector2i → { "fert": PackedFloat32Array, "moist": PackedFloat32Array }
var _chunks: Dictionary = {}
## 修改覆盖：Vector2i → { "fert": float, "moist": float }（只存被显式设置过的字段）
var _overrides: Dictionary = {}
## 建筑占用：Vector2i → 建筑 id
var _occupancy: Dictionary = {}


func setup(terrain: TerrainWorld, world_seed: int) -> void:
	_terrain = terrain
	_seed = world_seed
	_fert_noise = FastNoiseLite.new()
	_fert_noise.seed = world_seed + 101
	_fert_noise.frequency = 0.035
	_fert_noise.fractal_octaves = 3
	_moist_noise = FastNoiseLite.new()
	_moist_noise.seed = world_seed + 509
	_moist_noise.frequency = 0.03
	_moist_noise.fractal_octaves = 2


# ============================================================
# 坐标换算
# ============================================================

func world_to_cell(pos: Vector3) -> Vector2i:
	return Vector2i(floori(pos.x / CELL_SIZE), floori(pos.z / CELL_SIZE))


func cell_to_world(cell: Vector2i) -> Vector3:
	## 格子中心（贴地高度）
	var x: float = (float(cell.x) + 0.5) * CELL_SIZE
	var z: float = (float(cell.y) + 0.5) * CELL_SIZE
	var y: float = _terrain.get_height(x, z) if _terrain != null else 0.0
	return Vector3(x, y, z)


func cell_center_2d(cell: Vector2i) -> Vector2:
	return Vector2((float(cell.x) + 0.5) * CELL_SIZE, (float(cell.y) + 0.5) * CELL_SIZE)


# ============================================================
# 属性读写
# ============================================================

func get_fertility_cell(cell: Vector2i) -> float:
	var chunk: Dictionary = _ensure_chunk(_chunk_coords(cell))
	return float((chunk["fert"] as PackedFloat32Array)[_local_index(cell)])


func get_moisture_cell(cell: Vector2i) -> float:
	var chunk: Dictionary = _ensure_chunk(_chunk_coords(cell))
	return float((chunk["moist"] as PackedFloat32Array)[_local_index(cell)])


func get_fertility(wx: float, wz: float) -> float:
	return get_fertility_cell(world_to_cell(Vector3(wx, 0, wz)))


func get_moisture(wx: float, wz: float) -> float:
	return get_moisture_cell(world_to_cell(Vector3(wx, 0, wz)))


func get_cell_info(wx: float, wz: float) -> Dictionary:
	## 单格完整信息（供 UI / 种植系统查询）
	var cell: Vector2i = world_to_cell(Vector3(wx, 0, wz))
	return {
		"cell": cell,
		"fertility": get_fertility_cell(cell),
		"moisture": get_moisture_cell(cell),
		"occupant": get_occupant(cell),
	}


func set_fertility_cell(cell: Vector2i, value: float) -> void:
	_write_attribute(cell, "fert", clampf(value, 0.0, 1.0))


func set_moisture_cell(cell: Vector2i, value: float) -> void:
	_write_attribute(cell, "moist", clampf(value, 0.0, 1.0))


func set_fertility(wx: float, wz: float, value: float) -> void:
	set_fertility_cell(world_to_cell(Vector3(wx, 0, wz)), value)


func set_moisture(wx: float, wz: float, value: float) -> void:
	set_moisture_cell(world_to_cell(Vector3(wx, 0, wz)), value)


func _write_attribute(cell: Vector2i, field: String, value: float) -> void:
	var chunk: Dictionary = _ensure_chunk(_chunk_coords(cell))
	var arr: PackedFloat32Array = chunk["fert"] if field == "fert" else chunk["moist"]
	arr[_local_index(cell)] = value
	chunk["fert" if field == "fert" else "moist"] = arr
	var ov: Dictionary = _overrides.get(cell, {})
	ov[field] = value
	_overrides[cell] = ov
	cell_attribute_changed.emit(cell, field, value)


# ============================================================
# 建筑占用
# ============================================================

func get_occupant(cell: Vector2i) -> String:
	return String(_occupancy.get(cell, ""))


func is_occupied(cell: Vector2i) -> bool:
	return _occupancy.has(cell)


func occupy_cells(cells: Array, building_id: String) -> void:
	for cell in cells:
		_occupancy[Vector2i(cell)] = building_id


func free_cells(cells: Array) -> void:
	for cell in cells:
		_occupancy.erase(Vector2i(cell))


func clear_occupancy() -> void:
	_occupancy.clear()


# ============================================================
# 网格线（批量建造）
# ============================================================

func line_cells(from_cell: Vector2i, to_cell: Vector2i, max_cells: int = 64) -> Array:
	## Bresenham 直线：返回 from→to 经过的所有格子（含两端，最多 max_cells 格）
	var cells: Array = []
	var x0: int = from_cell.x
	var z0: int = from_cell.y
	var x1: int = to_cell.x
	var z1: int = to_cell.y
	var dx: int = absi(x1 - x0)
	var dz: int = absi(z1 - z0)
	var sx: int = 1 if x0 < x1 else -1
	var sz: int = 1 if z0 < z1 else -1
	var err: int = dx - dz
	while true:
		cells.append(Vector2i(x0, z0))
		if cells.size() >= max_cells:
			break
		if x0 == x1 and z0 == z1:
			break
		var e2: int = err * 2
		if e2 > -dz:
			err -= dz
			x0 += sx
		if e2 < dx:
			err += dx
			z0 += sz
	return cells


# ============================================================
# 生成 / 持久化
# ============================================================

func _chunk_coords(cell: Vector2i) -> Vector2i:
	return Vector2i(int(floor(float(cell.x) / float(CHUNK_SIZE))), int(floor(float(cell.y) / float(CHUNK_SIZE))))


func _local_index(cell: Vector2i) -> int:
	var lx: int = posmod(cell.x, CHUNK_SIZE)
	var lz: int = posmod(cell.y, CHUNK_SIZE)
	return lz * CHUNK_SIZE + lx


func _ensure_chunk(chunk_coords: Vector2i) -> Dictionary:
	if _chunks.has(chunk_coords):
		return _chunks[chunk_coords]
	var fert: PackedFloat32Array = PackedFloat32Array()
	var moist: PackedFloat32Array = PackedFloat32Array()
	fert.resize(CHUNK_SIZE * CHUNK_SIZE)
	moist.resize(CHUNK_SIZE * CHUNK_SIZE)
	for lz in CHUNK_SIZE:
		for lx in CHUNK_SIZE:
			var cell: Vector2i = Vector2i(chunk_coords.x * CHUNK_SIZE + lx, chunk_coords.y * CHUNK_SIZE + lz)
			var idx: int = lz * CHUNK_SIZE + lx
			var values: Vector2 = _generate_cell_values(cell)
			fert[idx] = values.x
			moist[idx] = values.y
			# 覆盖值优先（跨会话保留的修改）
			if _overrides.has(cell):
				var ov: Dictionary = _overrides[cell]
				if ov.has("fert"):
					fert[idx] = float(ov["fert"])
				if ov.has("moist"):
					moist[idx] = float(ov["moist"])
	var chunk: Dictionary = {"fert": fert, "moist": moist}
	_chunks[chunk_coords] = chunk
	return chunk


func _generate_cell_values(cell: Vector2i) -> Vector2:
	## 确定性生成：地表类型给基础值，噪声给斑块差异，靠近海平面更湿润
	var wx: float = (float(cell.x) + 0.5) * CELL_SIZE
	var wz: float = (float(cell.y) + 0.5) * CELL_SIZE
	var paint_index: int = _terrain.get_paint_index_at(wx, wz) if _terrain != null else 0
	var base_fert: float = PAINT_FERTILITY[clampi(paint_index, 0, PAINT_FERTILITY.size() - 1)]
	var base_moist: float = PAINT_MOISTURE[clampi(paint_index, 0, PAINT_MOISTURE.size() - 1)]
	var height: float = _terrain.get_height(wx, wz) if _terrain != null else 0.0
	var lowland: float = clampf(1.0 - (height - (TerrainWorld.SEA_LEVEL + 0.5)) / 10.0, 0.0, 1.0)
	var nf: float = _fert_noise.get_noise_2d(wx, wz)			# -1..1
	var nm: float = _moist_noise.get_noise_2d(wx, wz)
	var fert: float = clampf(base_fert * 0.82 + 0.10 + nf * 0.12 + lowland * 0.05, 0.0, 1.0)
	var moist: float = clampf(base_moist * 0.62 + lowland * 0.42 + nm * 0.10, 0.0, 1.0)
	return Vector2(fert, moist)


func get_save_snapshot() -> Dictionary:
	## 只保存被修改过的格子属性（默认值由种子确定性重建）
	var cells: Array = []
	for cell in _overrides.keys():
		var ov: Dictionary = _overrides[cell]
		cells.append([cell.x, cell.y, float(ov.get("fert", -1.0)), float(ov.get("moist", -1.0))])
	return {"cells": cells}


func restore_from_snapshot(snapshot: Dictionary) -> void:
	## 恢复被修改过的格子属性；-1 表示该字段未修改
	if not (snapshot is Dictionary):
		return
	var cells: Array = snapshot.get("cells", [])
	for entry in cells:
		if not (entry is Array) or (entry as Array).size() < 4:
			continue
		var cell: Vector2i = Vector2i(int(entry[0]), int(entry[1]))
		var ov: Dictionary = _overrides.get(cell, {})
		var fert: float = float(entry[2])
		var moist: float = float(entry[3])
		if fert >= 0.0:
			ov["fert"] = clampf(fert, 0.0, 1.0)
		if moist >= 0.0:
			ov["moist"] = clampf(moist, 0.0, 1.0)
		if not ov.is_empty():
			_overrides[cell] = ov
	# 使已生成的块重新读取覆盖值
	for chunk_coords in _chunks.keys():
		var chunk: Dictionary = _chunks[chunk_coords]
		var fert_arr: PackedFloat32Array = chunk["fert"]
		var moist_arr: PackedFloat32Array = chunk["moist"]
		for lz in CHUNK_SIZE:
			for lx in CHUNK_SIZE:
				var cell: Vector2i = Vector2i(chunk_coords.x * CHUNK_SIZE + lx, chunk_coords.y * CHUNK_SIZE + lz)
				if not _overrides.has(cell):
					continue
				var ov: Dictionary = _overrides[cell]
				var idx: int = lz * CHUNK_SIZE + lx
				if ov.has("fert"):
					fert_arr[idx] = float(ov["fert"])
				if ov.has("moist"):
					moist_arr[idx] = float(ov["moist"])
		chunk["fert"] = fert_arr
		chunk["moist"] = moist_arr
