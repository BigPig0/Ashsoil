extends Node3D
class_name VoxelWorld
## voxel 世界管理器（V4.0 变更总纲 ⚡.3 / ⚡.5）
##
## 职责：
## ① 方块注册表：从 DataRegistry「blocks」类别加载方块定义（voxel_id 显式编号）
## ② 世界生成：FastNoiseLite 高度图（同种子同世界，映射策划 §2.1.3 地形类型）
## ③ Chunk 流式加载：只加载玩家周围 Chunk，超出视距卸载；每帧限制重建/创建预算
## ④ 射线拾取：Amanatides-Woo voxel DDA（准星挖/放）
## ⑤ 挖/放：破坏方块按 dig_drop 掉落映射，EventBus 广播 block_broken / block_placed

const CHUNK_SIZE: int = 16
const WORLD_HEIGHT: int = 64
const SEA_LEVEL: int = 10

## 流式加载参数（性能预算：每帧最多处理 2 个网格任务）
const LOAD_RADIUS: int = 6
const UNLOAD_RADIUS: int = LOAD_RADIUS + 2
const MESH_BUDGET_PER_FRAME: int = 2

signal block_broken(world_pos: Vector3i, block_id: int)
signal block_placed(world_pos: Vector3i, block_id: int)
signal block_defs_loaded

var world_seed: int = 12345
var render_radius: int = LOAD_RADIUS

var _chunks: Dictionary = {}
var _noise: FastNoiseLite = FastNoiseLite.new()
var _block_defs: Dictionary = {}
var _block_list: Array[Dictionary] = []
var _placeable_ids: Array[int] = []
var _mesh_task_queue: Array[Vector3i] = []
var _follow_target: Node3D = null


func _ready() -> void:
	_setup_noise()
	# ModManager 为 call_deferred 延迟加载：若数据未就绪则等待 mods_loaded
	if DataRegistry.is_ready():
		_load_block_defs()
	else:
		EventBus.subscribe("mods_loaded", _on_mods_loaded)


func _exit_tree() -> void:
	## 场景切换时清理 EventBus 订阅（CLAUDE.md 访问规则）
	if not DataRegistry.is_ready():
		EventBus.unsubscribe("mods_loaded", _on_mods_loaded)


func _on_mods_loaded(_data = null) -> void:
	EventBus.unsubscribe("mods_loaded", _on_mods_loaded)
	_load_block_defs()
	block_defs_loaded.emit()


func _load_block_defs() -> void:
	## 从 DataRegistry 加载 blocks 类别，按 voxel_id 建索引；MOD 可注册/覆盖新方块
	_block_defs.clear()
	_block_list.clear()
	var all_blocks: Array = DataRegistry.get_all("blocks")
	for def in all_blocks:
		if not (def is Dictionary):
			continue
		var vid: int = int(def.get("voxel_id", -1))
		if vid <= 0 or _block_defs.has(vid):
			push_warning("[VoxelWorld] 非法或重复的 voxel_id: %s" % str(def.get("id", "?")))
			continue
		_block_defs[vid] = def
	var ids: Array = _block_defs.keys()
	ids.sort()
	for vid in ids:
		_block_list.append(_block_defs[vid])
	# 可放置方块列表：solid 且非液体
	for def in _block_list:
		if bool(def.get("solid", true)) and not bool(def.get("liquid", false)):
			_placeable_ids.append(int(def.get("voxel_id", 0)))


func _setup_noise() -> void:
	_noise.seed = world_seed
	_noise.noise_type = FastNoiseLite.TYPE_PERLIN
	_noise.frequency = 0.015
	_noise.fractal_octaves = 4


func set_world_seed(seed_value: int) -> void:
	world_seed = seed_value
	_setup_noise()


func get_block_def(block_id: int) -> Dictionary:
	if _block_defs.has(block_id):
		return _block_defs[block_id]
	return {}


func get_block_color(block_id: int) -> Color:
	var def: Dictionary = get_block_def(block_id)
	var rgb: Array = def.get("color", [200, 0, 200])
	return Color(float(rgb[0]) / 255.0, float(rgb[1]) / 255.0, float(rgb[2]) / 255.0)


func get_block_name(block_id: int) -> String:
	var def: Dictionary = get_block_def(block_id)
	return str(def.get("name", "未知"))


func get_placeable_block_ids() -> Array[int]:
	return _placeable_ids


func get_block_id_by_name(data_id: String) -> int:
	## 按数据 id（如 "block.dirt"）查询 voxel_id
	for def in _block_list:
		if str(def.get("id", "")) == data_id:
			return int(def.get("voxel_id", 0))
	return 0


func get_surface_height(x: int, z: int) -> int:
	## 生成高度图的直接查询（用于出生点定位），从上向下找第一个 solid 方块
	for y in range(WORLD_HEIGHT - 1, -1, -1):
		var id: int = get_voxel(Vector3i(x, y, z))
		var def: Dictionary = get_block_def(id)
		if not def.is_empty() and bool(def.get("solid", true)):
			return y + 1
	return SEA_LEVEL + 1


# ---------- 世界数据访问 ----------

func get_chunk(chunk_coords: Vector3i) -> VoxelChunk:
	return _chunks.get(chunk_coords, null)


func get_voxel(world_pos: Vector3i) -> int:
	## 世界坐标取方块；未加载区块视为空气（边界连续性由加载半径保证）
	var chunk_coords: Vector3i = local_to_chunk_coords(world_pos)
	var chunk: VoxelChunk = get_chunk(chunk_coords)
	if chunk == null:
		return 0
	var local: Vector3i = world_to_local(world_pos)
	return chunk.get_voxel_local(local.x, local.y, local.z)


func set_voxel(world_pos: Vector3i, block_id: int) -> void:
	## 世界坐标写方块并标记脏；跨区块边界时同步标记邻区块脏
	var chunk_coords: Vector3i = local_to_chunk_coords(world_pos)
	var chunk: VoxelChunk = get_chunk(chunk_coords)
	if chunk == null:
		return
	var local: Vector3i = world_to_local(world_pos)
	chunk.set_voxel_local(local.x, local.y, local.z, block_id)
	_queue_mesh(chunk)
	# 边界方块：标记相邻区块脏，保证跨区块面正确重建
	if local.x == 0:
		_mark_neighbor_dirty(chunk_coords, Vector3i(-1, 0, 0))
	elif local.x == VoxelChunk.SIZE_X - 1:
		_mark_neighbor_dirty(chunk_coords, Vector3i(1, 0, 0))
	if local.z == 0:
		_mark_neighbor_dirty(chunk_coords, Vector3i(0, 0, -1))
	elif local.z == VoxelChunk.SIZE_Z - 1:
		_mark_neighbor_dirty(chunk_coords, Vector3i(0, 0, 1))


func local_to_chunk_coords(world_pos: Vector3i) -> Vector3i:
	var cx: int = int(floor(float(world_pos.x) / VoxelChunk.SIZE_X))
	var cy: int = int(floor(float(world_pos.y) / VoxelChunk.SIZE_Y))
	var cz: int = int(floor(float(world_pos.z) / VoxelChunk.SIZE_Z))
	return Vector3i(cx, cy, cz)


func world_to_local(world_pos: Vector3i) -> Vector3i:
	return Vector3i(
		posmod(world_pos.x, VoxelChunk.SIZE_X),
		posmod(world_pos.y, VoxelChunk.SIZE_Y),
		posmod(world_pos.z, VoxelChunk.SIZE_Z)
	)


func _mark_neighbor_dirty(chunk_coords: Vector3i, offset: Vector3i) -> void:
	var neighbor: VoxelChunk = get_chunk(chunk_coords + offset)
	if neighbor != null:
		_queue_mesh(neighbor)


# ---------- 世界生成 ----------

func generate_chunk_data(chunk_coords: Vector3i) -> PackedByteArray:
	## 高度图生成：石头主体 + 泥土层 + 表层（草/沙），水面以下填水（映射 §2.1.3）
	var out: PackedByteArray = PackedByteArray()
	out.resize(VoxelChunk.SIZE_X * VoxelChunk.SIZE_Y * VoxelChunk.SIZE_Z)
	out.fill(0)
	var base_x: int = chunk_coords.x * VoxelChunk.SIZE_X
	var base_z: int = chunk_coords.z * VoxelChunk.SIZE_Z
	for lz in VoxelChunk.SIZE_Z:
		for lx in VoxelChunk.SIZE_X:
			var wx: int = base_x + lx
			var wz: int = base_z + lz
			var h: int = _column_height(wx, wz)
			for y in range(0, h):
				var id: int = 0
				if y < h - 4:
					id = get_block_id_by_name("block.stone")
				elif y < h - 1:
					id = get_block_id_by_name("block.dirt")
				else:
					id = get_block_id_by_name("block.grass") if h > SEA_LEVEL + 1 else get_block_id_by_name("block.sand")
				out[lx + lz * VoxelChunk.SIZE_X + y * VoxelChunk.SIZE_X * VoxelChunk.SIZE_Z] = id
			if h <= SEA_LEVEL:
				var water_id: int = get_block_id_by_name("block.water")
				for y in range(h, SEA_LEVEL + 1):
					out[lx + lz * VoxelChunk.SIZE_X + y * VoxelChunk.SIZE_X * VoxelChunk.SIZE_Z] = water_id
	return out


func _column_height(wx: int, wz: int) -> int:
	var n: float = _noise.get_noise_2d(wx, wz)
	# 归一化噪声 [-1,1] → 高度 [6, 34]，保留水下洼地与起伏丘陵
	var h: float = 14.0 + n * 8.0
	return clampi(int(floor(h)), 5, WORLD_HEIGHT - 20)


# ---------- Chunk 流式加载 ----------

func set_follow_target(target: Node3D) -> void:
	_follow_target = target


func _process(_delta: float) -> void:
	_update_loaded_chunks()
	_process_mesh_queue()


func _update_loaded_chunks() -> void:
	if _follow_target == null:
		return
	var center: Vector3i = local_to_chunk_coords(Vector3i(_follow_target.global_position.floor()))
	# 卸载超出视距的区块
	var to_remove: Array[Vector3i] = []
	for coords in _chunks.keys():
		var diff: Vector3i = coords - center
		if absi(diff.x) > UNLOAD_RADIUS or absi(diff.z) > UNLOAD_RADIUS:
			to_remove.append(coords)
	for coords in to_remove:
		_chunks[coords].queue_free()
		_chunks.erase(coords)
	# 收集视距内缺失区块（水面层以上高度固定生成一层，y=0）
	var missing: Array[Vector3i] = []
	for dz in range(-render_radius, render_radius + 1):
		for dx in range(-render_radius, render_radius + 1):
			var coords: Vector3i = Vector3i(center.x + dx, 0, center.z + dz)
			if not _chunks.has(coords) and not _mesh_task_queue.has(coords):
				missing.append(coords)
	missing.sort_custom(func(a: Vector3i, b: Vector3i) -> bool:
		return _chunk_dist2(a, center) < _chunk_dist2(b, center))
	for coords in missing:
		_mesh_task_queue.append(coords)


func _chunk_dist2(coords: Vector3i, center: Vector3i) -> int:
	var d: Vector3i = coords - center
	return d.x * d.x + d.z * d.z


func _process_mesh_queue() -> void:
	var budget: int = MESH_BUDGET_PER_FRAME
	while budget > 0 and not _mesh_task_queue.is_empty():
		var coords: Vector3i = _mesh_task_queue.pop_front()
		if not _chunks.has(coords):
			create_chunk(coords)
		budget -= 1
	# 脏区块重建（挖/放后即时响应，不排序）
	var rebuilt: int = 0
	for coords in _chunks.keys():
		var chunk: VoxelChunk = _chunks[coords]
		if chunk.dirty:
			chunk.rebuild_mesh()
			rebuilt += 1
			if rebuilt >= MESH_BUDGET_PER_FRAME:
				break


func create_chunk(chunk_coords: Vector3i, gen_data: bool = true) -> VoxelChunk:
	## 构建、注册并网格化一个区块（流式加载与测试/存档共用入口）
	if _chunks.has(chunk_coords):
		return _chunks[chunk_coords]
	var chunk: VoxelChunk = VoxelChunk.new()
	chunk.setup(self, chunk_coords)
	if gen_data:
		chunk.data = generate_chunk_data(chunk_coords)
	add_child(chunk)
	chunk.rebuild_mesh()
	_chunks[chunk_coords] = chunk
	return chunk


func _queue_mesh(chunk: VoxelChunk) -> void:
	chunk.dirty = true


# ---------- 射线拾取与挖/放 ----------

func raycast(from: Vector3, dir: Vector3, max_dist: float = 6.0) -> Dictionary:
	## Amanatides-Woo voxel DDA；命中第一个非空气、非液体方块
	## 返回 {voxel: Vector3i, normal: Vector3i}，未命中返回 {}
	dir = dir.normalized()
	if dir.is_zero_approx():
		return {}
	var pos: Vector3i = Vector3i(from.floor())
	var step: Vector3i = Vector3i(signi(dir.x), signi(dir.y), signi(dir.z))
	var t_delta: Vector3 = Vector3.ZERO
	var t_max: Vector3 = Vector3.ZERO
	for axis in 3:
		var d: float = dir[axis]
		if absf(d) < 0.00001:
			t_max[axis] = INF
			t_delta[axis] = INF
		else:
			var boundary: float = float(pos[axis]) + (1.0 if d > 0.0 else 0.0)
			t_max[axis] = absf((boundary - from[axis]) / d)
			t_delta[axis] = absf(1.0 / d)
	var normal: Vector3i = Vector3i.ZERO
	var t: float = 0.0
	while t <= max_dist:
		var block_id: int = get_voxel(pos)
		if block_id != 0 and not bool(get_block_def(block_id).get("liquid", false)):
			return {"voxel": pos, "normal": normal}
		if t_max.x < t_max.y and t_max.x < t_max.z:
			pos.x += step.x
			t = t_max.x
			t_max.x += t_delta.x
			normal = Vector3i(-step.x, 0, 0)
		elif t_max.y < t_max.z:
			pos.y += step.y
			t = t_max.y
			t_max.y += t_delta.y
			normal = Vector3i(0, -step.y, 0)
		else:
			pos.z += step.z
			t = t_max.z
			t_max.z += t_delta.z
			normal = Vector3i(0, 0, -step.z)
	return {}


func break_voxel(world_pos: Vector3i) -> bool:
	## 挖掉方块：不可破坏（hardness<0）拒绝；按 dig_drop 广播掉落映射
	var block_id: int = get_voxel(world_pos)
	if block_id == 0:
		return false
	var def: Dictionary = get_block_def(block_id)
	if int(def.get("hardness", 1)) < 0:
		return false
	set_voxel(world_pos, 0)
	EventBus.emit("block_broken", {
		"position": world_pos,
		"voxel_id": block_id,
		"data_id": str(def.get("id", "")),
		"drop": def.get("dig_drop", null),
	})
	block_broken.emit(world_pos, block_id)
	return true


func place_voxel(world_pos: Vector3i, block_id: int) -> bool:
	## 放置方块：目标位置必须为空
	if get_voxel(world_pos) != 0:
		return false
	set_voxel(world_pos, block_id)
	EventBus.emit("block_placed", {
		"position": world_pos,
		"voxel_id": block_id,
		"data_id": str(get_block_def(block_id).get("id", "")),
	})
	block_placed.emit(world_pos, block_id)
	return true
