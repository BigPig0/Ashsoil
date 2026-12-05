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

signal terrain_edited(world_pos: Vector3, mode: String)

var world_seed: int = 12345
var render_radius: int = LOAD_RADIUS

## 地表类型调色板（索引与 core/data/terrains 对应，颜色取自 terrains JSON）
const PAINT_TYPES: Array[String] = ["grass", "dirt", "sand", "stone", "mud", "swamp"]

var _chunks: Dictionary = {}
var _edited_chunks: Dictionary = {}		## 编辑过的区块数据（Vector2i → {heights, paint}），卸载不丢，供存档
var _noise: FastNoiseLite = FastNoiseLite.new()
var _paint_colors: PackedColorArray = PackedColorArray()
var _paint_defaults: Dictionary = {}		# 地表类型索引 → 配色
var _mesh_task_queue: Array[Vector2i] = []
var _follow_target: Node3D = null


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
	var to_remove: Array[Vector2i] = []
	for coords in _chunks.keys():
		var diff: Vector2i = coords - center
		if absi(diff.x) > UNLOAD_RADIUS or absi(diff.y) > UNLOAD_RADIUS:
			to_remove.append(coords)
	for coords in to_remove:
		_chunks[coords].queue_free()
		_chunks.erase(coords)
	var missing: Array[Vector2i] = []
	for dz in range(-render_radius, render_radius + 1):
		for dx in range(-render_radius, render_radius + 1):
			var coords: Vector2i = center + Vector2i(dx, dz)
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


# ---------- 2D 存档迁移（V4.0 §11 存档格式迁移） ----------

func migrate_paint_from_tiles(tiles: Dictionary) -> void:
	## 2D 存档 tiles（"(tx, ty)" → 地形短名）→ 每 chunk 顶点涂刷编辑记录
	## 映射：1 tile = 1 m（2D 32px 格）；水瓦片涂沙（3D 水面为全局海平面）
	for key in tiles.keys():
		var parts: PackedStringArray = String(key).replace("(", "").replace(")", "").split(",")
		if parts.size() != 2:
			continue
		var tx: int = int(parts[0])
		var ty: int = int(parts[1])
		var tile_value = tiles[key]
		var terrain_name: String = ""
		if tile_value is Dictionary:
			terrain_name = str((tile_value as Dictionary).get("type", ""))
		else:
			terrain_name = str(tile_value)
		var type_index: int = _paint_index(terrain_name)
		if terrain_name == "water":
			type_index = _paint_index("sand")
		if type_index < 0:
			continue
		var chunk_coords: Vector2i = _chunk_coords_at(float(tx), float(ty))
		if not _edited_chunks.has(chunk_coords):
			_edited_chunks[chunk_coords] = {"paint": PackedByteArray()}
		var record: Dictionary = _edited_chunks[chunk_coords]
		if not record.has("paint") or not (record["paint"] is PackedByteArray) or (record["paint"] as PackedByteArray).size() != TerrainChunk.VERTS * TerrainChunk.VERTS:
			# 初始化为该区块默认涂刷（基于噪声基础高度的默认地表类型）
			var paint: PackedByteArray = PackedByteArray()
			paint.resize(TerrainChunk.VERTS * TerrainChunk.VERTS)
			for vz in TerrainChunk.VERTS:
				for vx in TerrainChunk.VERTS:
					paint[vz * TerrainChunk.VERTS + vx] = default_paint_for_height(get_base_height(chunk_coords.x * CHUNK_SIZE + vx, chunk_coords.y * CHUNK_SIZE + vz))
			record["paint"] = paint
		# tile 网格 → 顶点：tile (tx,ty) 影响顶点 (tx%32, ty%32) 及其相邻（涂刷平滑填充 2×2）
		var lx: int = posmod(tx, CHUNK_SIZE)
		var lz: int = posmod(ty, CHUNK_SIZE)
		var paint_arr: PackedByteArray = record["paint"]
		for dz in 2:
			for dx in 2:
				var vx: int = clampi(lx + dx, 0, TerrainChunk.VERTS - 1)
				var vz: int = clampi(lz + dz, 0, TerrainChunk.VERTS - 1)
				paint_arr[vz * TerrainChunk.VERTS + vx] = type_index
	# 已加载区块立即应用涂刷
	for coords in _chunks.keys():
		if _edited_chunks.has(coords):
			var chunk: TerrainChunk = _chunks[coords]
			var migrated: PackedByteArray = _edited_chunks[coords].get("paint", PackedByteArray())
			if (migrated is PackedByteArray) and migrated.size() == TerrainChunk.VERTS * TerrainChunk.VERTS:
				chunk.paint = migrated.duplicate()
				chunk.rebuild_mesh()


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
