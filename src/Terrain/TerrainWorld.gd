extends Node3D
class_name TerrainWorld
## 高度场地形世界管理器（策划 ⚡.3 / ⚡.5）
##
## 职责：
## ① 基础高度函数：FastNoiseLite（同种子同世界），水下洼地 + 起伏丘陵
## ② Chunk 流式加载：只加载玩家周围 Chunk，超出视距卸载；每帧预算
## ③ 高度查询：优先读已加载区块的实时高度（含编辑），未加载回退基础函数
## ④ 地形笔刷：抬升/下压/平滑/涂刷（魔兽编辑器式改造，作用于顶点，非方块）
## ⑤ 地形射线：物理空间 intersect_ray（命中地形三角网格）

const CHUNK_SIZE: int = 32			# 区块边长（米）
const SEA_LEVEL: float = 8.0		# 海平面（米）
const LOAD_RADIUS: int = 6
const UNLOAD_RADIUS: int = LOAD_RADIUS + 2
const MESH_BUDGET_PER_FRAME: int = 2
const BRUSH_RATE: float = 2.5		# 抬升/下压中心速率（米/秒，乘强度）
const EXPLORE_CELL: float = 8.0		# 战争迷雾探索格边长（米）
const EXPLORE_RADIUS: float = 44.0	# 玩家探索揭示半径（米）

signal terrain_edited(world_pos: Vector3, mode: String)

var world_seed: int = 12345
var render_radius: int = LOAD_RADIUS
## 世界边界（创建世界表单的 world_size，米：1 tile = 1 m）；0 = 无边界
var world_bounds: Vector2i = Vector2i.ZERO

## 地表类型调色板（索引与 core/data/terrains 对应，颜色取自 terrains JSON）
const PAINT_TYPES: Array[String] = ["grass", "dirt", "sand", "stone", "mud", "swamp"]

var _chunks: Dictionary = {}
var _edited_chunks: Dictionary = {}		## 编辑过的区块数据（Vector2i → {heights, paint}），卸载不丢，供存档
var _noise: FastNoiseLite = FastNoiseLite.new()
var _paint_colors: PackedColorArray = PackedColorArray()
var _paint_defaults: Dictionary = {}		# 地表类型索引 → 配色
var _mesh_task_queue: Array[Vector2i] = []
var _follow_target: Node3D = null
## 战争迷雾：已探索格（Vector2i 格坐标 → true）；世界级持久化，与角色无关
var _explored_cells: Dictionary = {}


# ---------- 世界边界 ----------

func has_bounds() -> bool:
	return world_bounds.x > 0 and world_bounds.y > 0


func is_inside_bounds(wx: float, wz: float) -> bool:
	## 世界边界内判定（无边界世界恒为 true）
	if not has_bounds():
		return true
	return wx >= 0.0 and wz >= 0.0 and wx < float(world_bounds.x) and wz < float(world_bounds.y)


func clamp_to_bounds(pos: Vector3, margin: float = 1.0) -> Vector3:
	## 将平面坐标钳制在世界边界内（保留 y）；无边界原样返回
	if not has_bounds():
		return pos
	var m: float = minf(margin, minf(world_bounds.x, world_bounds.y) * 0.5)
	var out: Vector3 = pos
	out.x = clampf(out.x, m, float(world_bounds.x) - m)
	out.z = clampf(out.z, m, float(world_bounds.y) - m)
	return out


func get_max_chunk_coords() -> Vector2i:
	## 世界边界内的最大区块坐标；无边界返回极大值
	if not has_bounds():
		return Vector2i(99999, 99999)
	return Vector2i(
		int(ceil(float(world_bounds.x) / CHUNK_SIZE)) - 1,
		int(ceil(float(world_bounds.y) / CHUNK_SIZE)) - 1
	)


func get_world_rect() -> Rect2:
	## 世界平面范围（x/z）；无边界时返回以原点为中心的 600×600（调用方按玩家调整）
	if has_bounds():
		return Rect2(Vector2.ZERO, Vector2(world_bounds.x, world_bounds.y))
	return Rect2(Vector2(-300, -300), Vector2(600, 600))


# ---------- 战争迷雾（探索记录） ----------

func reveal_around(pos: Vector3, radius: float = EXPLORE_RADIUS) -> bool:
	## 揭示玩家周围探索格；返回是否有新格（用于触发地图刷新）
	var changed: bool = false
	var min_cx: int = int(floor((pos.x - radius) / EXPLORE_CELL))
	var max_cx: int = int(floor((pos.x + radius) / EXPLORE_CELL))
	var min_cz: int = int(floor((pos.z - radius) / EXPLORE_CELL))
	var max_cz: int = int(floor((pos.z + radius) / EXPLORE_CELL))
	for cz in range(min_cz, max_cz + 1):
		for cx in range(min_cx, max_cx + 1):
			var center_x: float = (float(cx) + 0.5) * EXPLORE_CELL
			var center_z: float = (float(cz) + 0.5) * EXPLORE_CELL
			if not is_inside_bounds(center_x, center_z):
				continue
			var key: Vector2i = Vector2i(cx, cz)
			if not _explored_cells.has(key):
				_explored_cells[key] = true
				changed = true
	return changed


func is_explored(wx: float, wz: float) -> bool:
	return _explored_cells.has(Vector2i(int(floor(wx / EXPLORE_CELL)), int(floor(wz / EXPLORE_CELL))))


func get_explored_snapshot() -> Dictionary:
	## 探索格序列化（[[cx, cz], ...]；世界级存档，跨会话/换角色保持）
	var cells: Array = []
	for key in _explored_cells.keys():
		cells.append([key.x, key.y])
	return {"cell_size": EXPLORE_CELL, "cells": cells}


func restore_explored_snapshot(data: Dictionary) -> void:
	_explored_cells.clear()
	if not (data is Dictionary):
		return
	var cells: Array = data.get("cells", [])
	for entry in cells:
		if entry is Array and entry.size() == 2:
			_explored_cells[Vector2i(int(entry[0]), int(entry[1]))] = true


func _ready() -> void:
	_setup_noise()
	_load_palette()
	if not DataRegistry.is_ready():
		EventBus.subscribe("mods_loaded", _on_mods_loaded)


func _exit_tree() -> void:
	if not DataRegistry.is_ready():
		EventBus.unsubscribe("mods_loaded", _on_mods_loaded)


func _on_mods_loaded(_data = null) -> void:
	_load_palette()


func _setup_noise() -> void:
	_noise.seed = world_seed
	_noise.noise_type = FastNoiseLite.TYPE_PERLIN
	_noise.frequency = 0.012
	_noise.fractal_octaves = 4


func set_world_seed(seed_value: int) -> void:
	world_seed = seed_value
	_setup_noise()


func _load_palette() -> void:
	## 从 DataRegistry「terrains」取配色；缺失回退内置色
	_paint_colors.resize(PAINT_TYPES.size())
	for i in PAINT_TYPES.size():
		var type: String = PAINT_TYPES[i]
		var color: Color = Color(0.4, 0.6, 0.3)
		if DataRegistry.is_ready():
			var data: Dictionary = DataRegistry.get_terrain(type)
			var rgb: Array = data.get("color", [])
			if rgb.size() == 3:
				color = Color(float(rgb[0]) / 255.0, float(rgb[1]) / 255.0, float(rgb[2]) / 255.0)
		_paint_colors[i] = color


# ---------- 基础高度与默认地表类型 ----------

func get_base_height(wx: int, wz: int) -> float:
	var n: float = _noise.get_noise_2d(wx, wz)
	# 归一化噪声 [-1,1] → 高度 [3, 14]，海平面 8：低洼成水域，高处为丘陵
	return clampf(8.0 + n * 6.0, 2.0, 30.0)


func default_paint_for_height(h: float) -> int:
	if h < SEA_LEVEL + 0.6:
		return _paint_index("sand")		# 水缘沙地
	if h > SEA_LEVEL + 4.5:
		return _paint_index("stone")	# 高地岩石
	return _paint_index("grass")


func _paint_index(type: String) -> int:
	var idx: int = PAINT_TYPES.find(type)
	return idx if idx >= 0 else 0


func get_paint_color(type_index: int) -> Color:
	if type_index >= 0 and type_index < _paint_colors.size():
		return _paint_colors[type_index]
	return Color(0.5, 0.5, 0.5)


# ---------- Chunk 流式加载 ----------

func set_follow_target(target: Node3D) -> void:
	_follow_target = target


func _process(_delta: float) -> void:
	_update_loaded_chunks()
	_process_mesh_queue()


func _chunk_coords_at(wx: float, wz: float) -> Vector2i:
	return Vector2i(int(floor(wx / CHUNK_SIZE)), int(floor(wz / CHUNK_SIZE)))


func get_chunk(chunk_coords: Vector2i) -> TerrainChunk:
	return _chunks.get(chunk_coords, null)


func create_chunk(chunk_coords: Vector2i) -> TerrainChunk:
	## 构建、注册并网格化一个区块（流式加载与出生点同步生成共用入口）；有编辑记录则恢复编辑
	if _chunks.has(chunk_coords):
		return _chunks[chunk_coords]
	# 世界边界：界外不生成
	if has_bounds():
		var max_chunk: Vector2i = get_max_chunk_coords()
		if chunk_coords.x < 0 or chunk_coords.y < 0 or chunk_coords.x > max_chunk.x or chunk_coords.y > max_chunk.y:
			return null
	var chunk: TerrainChunk = TerrainChunk.new()
	chunk.setup(self, chunk_coords)
	chunk.generate_data()
	if _edited_chunks.has(chunk_coords):
		var record: Dictionary = _edited_chunks[chunk_coords]
		if record.has("heights") and (record["heights"] is PackedFloat32Array) and (record["heights"] as PackedFloat32Array).size() == TerrainChunk.VERTS * TerrainChunk.VERTS:
			chunk.heights = (record["heights"] as PackedFloat32Array).duplicate()
		if record.has("paint") and (record["paint"] is PackedByteArray) and (record["paint"] as PackedByteArray).size() == TerrainChunk.VERTS * TerrainChunk.VERTS:
			chunk.paint = (record["paint"] as PackedByteArray).duplicate()
	add_child(chunk)
	chunk.rebuild_mesh()
	_chunks[chunk_coords] = chunk
	return chunk


func _update_loaded_chunks() -> void:
	if _follow_target == null:
		return
	var center: Vector2i = _chunk_coords_at(_follow_target.global_position.x, _follow_target.global_position.z)
	# 世界边界（创建世界大小）：中心钳制在世界范围内，界外区块不生成
	if has_bounds():
		var max_chunk: Vector2i = get_max_chunk_coords()
		center = Vector2i(clampi(center.x, 0, max_chunk.x), clampi(center.y, 0, max_chunk.y))
	var to_remove: Array[Vector2i] = []
	for coords in _chunks.keys():
		var diff: Vector2i = coords - center
		if absi(diff.x) > UNLOAD_RADIUS or absi(diff.y) > UNLOAD_RADIUS:
			to_remove.append(coords)
	for coords in to_remove:
		_chunks[coords].queue_free()
		_chunks.erase(coords)
	var missing: Array[Vector2i] = []
	var max_chunk: Vector2i = get_max_chunk_coords()
	for dz in range(-render_radius, render_radius + 1):
		for dx in range(-render_radius, render_radius + 1):
			var coords: Vector2i = center + Vector2i(dx, dz)
			# 边界外不排队（否则 create_chunk 反复返回 null，队列无限增长）
			if has_bounds() and (coords.x < 0 or coords.y < 0 or coords.x > max_chunk.x or coords.y > max_chunk.y):
				continue
			if not _chunks.has(coords) and not _mesh_task_queue.has(coords):
				missing.append(coords)
	missing.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return _chunk_dist2(a, center) < _chunk_dist2(b, center))
	for coords in missing:
		_mesh_task_queue.append(coords)


func _chunk_dist2(coords: Vector2i, center: Vector2i) -> int:
	var d: Vector2i = coords - center
	return d.x * d.x + d.y * d.y


func _process_mesh_queue() -> void:
	var budget: int = MESH_BUDGET_PER_FRAME
	while budget > 0 and not _mesh_task_queue.is_empty():
		var coords: Vector2i = _mesh_task_queue.pop_front()
		if not _chunks.has(coords):
			create_chunk(coords)
		budget -= 1
	for coords in _chunks.keys():
		var chunk: TerrainChunk = _chunks[coords]
		if chunk.dirty:
			chunk.rebuild_mesh()
			break	# 每帧最多重建 1 个脏区块（笔刷编辑通常只影响 1~4 个）


# ---------- 高度查询 ----------

func get_height(wx: float, wz: float) -> float:
	## 双线性插值取实时高度；未加载区块回退基础函数
	var chunk_coords: Vector2i = _chunk_coords_at(wx, wz)
	var chunk: TerrainChunk = get_chunk(chunk_coords)
	if chunk == null:
		return get_base_height(int(floor(wx)), int(floor(wz)))
	var local_x: float = wx - float(chunk_coords.x * CHUNK_SIZE)
	var local_z: float = wz - float(chunk_coords.y * CHUNK_SIZE)
	var x0: int = clampi(int(floor(local_x)), 0, TerrainChunk.VERTS - 1)
	var z0: int = clampi(int(floor(local_z)), 0, TerrainChunk.VERTS - 1)
	var x1: int = clampi(x0 + 1, 0, TerrainChunk.VERTS - 1)
	var z1: int = clampi(z0 + 1, 0, TerrainChunk.VERTS - 1)
	var fx: float = local_x - float(x0)
	var fz: float = local_z - float(z0)
	var h00: float = chunk.get_height_local(x0, z0)
	var h10: float = chunk.get_height_local(x1, z0)
	var h01: float = chunk.get_height_local(x0, z1)
	var h11: float = chunk.get_height_local(x1, z1)
	return lerpf(lerpf(h00, h10, fx), lerpf(h01, h11, fx), fz)


func get_paint_index_at(wx: float, wz: float) -> int:
	## 取世界坐标处的地表类型索引（TerrainWorld.PAINT_TYPES）；区块未加载时按高度推断
	var chunk_coords: Vector2i = _chunk_coords_at(wx, wz)
	var chunk: TerrainChunk = get_chunk(chunk_coords)
	if chunk == null or chunk.paint.is_empty():
		return default_paint_for_height(get_height(wx, wz))
	var local_x: int = clampi(int(round(wx - float(chunk_coords.x * CHUNK_SIZE))), 0, TerrainChunk.VERTS - 1)
	var local_z: int = clampi(int(round(wz - float(chunk_coords.y * CHUNK_SIZE))), 0, TerrainChunk.VERTS - 1)
	return int(chunk.paint[local_z * TerrainChunk.VERTS + local_x])


# ---------- 地形笔刷（编辑面板驱动） ----------

func apply_brush(center: Vector3, mode: String, radius: float, strength: float, paint_type: String = "", delta: float = 0.016) -> void:
	## 对以 center.xz 为圆心、radius 为半径的顶点施加笔刷
	## mode: raise / lower / smooth / paint；paint_type 仅 paint 模式使用
	var affected: Dictionary = {}		# chunk_coords → true
	var cx: float = center.x
	var cz: float = center.z
	var min_chunk: Vector2i = _chunk_coords_at(cx - radius, cz - radius)
	var max_chunk: Vector2i = _chunk_coords_at(cx + radius, cz + radius)
	var type_index: int = _paint_index(paint_type) if paint_type != "" else -1
	for ccy in range(min_chunk.y, max_chunk.y + 1):
		for ccx in range(min_chunk.x, max_chunk.x + 1):
			var chunk: TerrainChunk = get_chunk(Vector2i(ccx, ccy))
			if chunk == null:
				continue
			affected[Vector2i(ccx, ccy)] = true
			for vz in TerrainChunk.VERTS:
				for vx in TerrainChunk.VERTS:
					var wx: float = float(chunk.coords.x * CHUNK_SIZE + vx)
					var wz: float = float(chunk.coords.y * CHUNK_SIZE + vz)
					var d: float = Vector2(wx - cx, wz - cz).length()
					if d > radius:
						continue
					var falloff: float = smoothstep(0.0, 1.0, 1.0 - d / radius)
					match mode:
						"raise":
							chunk.set_height_local(vx, vz, chunk.get_height_local(vx, vz) + BRUSH_RATE * strength * falloff * delta)
						"lower":
							chunk.set_height_local(vx, vz, chunk.get_height_local(vx, vz) - BRUSH_RATE * strength * falloff * delta)
						"smooth":
							var target: float = (get_height(wx - 1.0, wz) + get_height(wx + 1.0, wz) + get_height(wx, wz - 1.0) + get_height(wx, wz + 1.0)) * 0.25
							var h: float = chunk.get_height_local(vx, vz)
							chunk.set_height_local(vx, vz, lerpf(h, target, clampf(strength * falloff, 0.0, 1.0)))
						"paint":
							if falloff > 0.45:
								chunk.set_paint_local(vx, vz, type_index)
	# 立即重建受影响区块并记录编辑数据（卸载后可恢复，存档可序列化）
	for coords in affected:
		var chunk: TerrainChunk = get_chunk(coords)
		if chunk != null:
			chunk.rebuild_mesh()
			_edited_chunks[coords] = {
				"heights": chunk.heights.duplicate(),
				"paint": chunk.paint.duplicate(),
			}
	terrain_edited.emit(center, mode)


# ---------- 编辑持久化（策划 ⚡.6 Phase 4） ----------

func get_save_snapshot() -> Dictionary:
	## 序列化全部地形编辑（JSON 友好：heights/paint 转 Array）
	var out: Dictionary = {"seed": world_seed, "chunks": {}}
	for coords in _edited_chunks:
		var record: Dictionary = _edited_chunks[coords]
		out["chunks"]["%d,%d" % [coords.x, coords.y]] = {
			"heights": Array(record["heights"]),
			"paint": Array(record["paint"]),
		}
	return out


func restore_from_snapshot(snapshot: Dictionary) -> void:
	## 从存档恢复地形编辑；已加载区块立即应用，未加载的由 create_chunk 恢复
	_edited_chunks.clear()
	var chunks: Dictionary = snapshot.get("chunks", {})
	for key in chunks:
		var parts: PackedStringArray = String(key).split(",")
		if parts.size() != 2:
			continue
		var coords: Vector2i = Vector2i(int(parts[0]), int(parts[1]))
		var record: Dictionary = chunks[key]
		_edited_chunks[coords] = {
			"heights": PackedFloat32Array(record.get("heights", [])),
			"paint": PackedByteArray(record.get("paint", [])),
		}
		set_world_seed(int(snapshot.get("seed", world_seed)))
	for coords in _chunks.keys():
		if _edited_chunks.has(coords):
			var chunk: TerrainChunk = _chunks[coords]
			chunk.heights = (_edited_chunks[coords]["heights"] as PackedFloat32Array).duplicate()
			chunk.paint = (_edited_chunks[coords]["paint"] as PackedByteArray).duplicate()
			chunk.rebuild_mesh()


# ---------- 小地图取色（移植 2D MiniMap 数据源） ----------

func get_map_color(wx: float, wz: float) -> Color:
	## 小地图/大地图采样：世界边界外为虚空色；水面蓝色 / 地表涂刷色（按顶点色）
	if not is_inside_bounds(wx, wz):
		return Color(0.015, 0.015, 0.025)
	var h: float = get_height(wx, wz)
	if h < SEA_LEVEL:
		return Color(0.16, 0.39, 0.75)
	var chunk_coords: Vector2i = _chunk_coords_at(wx, wz)
	var chunk: TerrainChunk = get_chunk(chunk_coords)
	if chunk == null:
		return Color(0.3, 0.45, 0.25)
	var local_x: int = clampi(int(floor(wx - chunk_coords.x * CHUNK_SIZE)), 0, TerrainChunk.VERTS - 1)
	var local_z: int = clampi(int(floor(wz - chunk_coords.y * CHUNK_SIZE)), 0, TerrainChunk.VERTS - 1)
	return get_paint_color(int(chunk.paint[local_z * TerrainChunk.VERTS + local_x]))


# ---------- 射线 ----------

func raycast_terrain(from: Vector3, dir: Vector3, max_dist: float, exclude_rid: RID = RID()) -> Dictionary:
	## 物理射线命中地形/地表实体；返回 {position, normal, collider}
	var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	if space == null:
		return {}
	var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(from, from + dir.normalized() * max_dist)
	if exclude_rid != RID():
		query.exclude = [exclude_rid]
	return space.intersect_ray(query)
