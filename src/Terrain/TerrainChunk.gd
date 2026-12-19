extends StaticBody3D
class_name TerrainChunk
## 高度场地形区块：32×32 m 平滑网格 + 顶点色 + 三角网格碰撞（策划 ⚡.3 / ⚡.5）
##
## 继承 StaticBody3D：区块自身即静态物理体（碰撞形状直接生效）
## 数据层：heights（33×33 顶点高度）+ paint（顶点地表类型索引）
## 渲染层：连续平滑网格（法线连续、无方块缝隙），顶点色来自 terrains 配色
## 编辑层：笔刷直接改 heights/paint 后由 TerrainWorld 重建本区块
## 注意：Godot 正面三角形为顺时针（CW）缠绕，渲染索引与碰撞面同向（CLAUDE.md 编码规范）

const QUADS: int = 32			# 每边格子数（米）
const CELL: float = 1.0			# 格子边长（米）
const VERTS: int = QUADS + 1	# 每边顶点数 33

static var _shared_material: StandardMaterial3D = null

var coords: Vector2i = Vector2i.ZERO
var terrain_world: TerrainWorld = null
var heights: PackedFloat32Array = PackedFloat32Array()
var paint: PackedByteArray = PackedByteArray()
var dirty: bool = false

var _mesh_instance: MeshInstance3D = null
var _collision_shape: CollisionShape3D = null


func setup(world: TerrainWorld, chunk_coords: Vector2i) -> void:
	terrain_world = world
	coords = chunk_coords
	heights.resize(VERTS * VERTS)
	paint.resize(VERTS * VERTS)
	position = Vector3(float(coords.x * QUADS), 0.0, float(coords.y * QUADS))


func _idx(x: int, z: int) -> int:
	return z * VERTS + x


func get_height_local(x: int, z: int) -> float:
	## 局部顶点高度（越界钳制到边缘）
	x = clampi(x, 0, VERTS - 1)
	z = clampi(z, 0, VERTS - 1)
	return heights[_idx(x, z)]


func set_height_local(x: int, z: int, h: float) -> void:
	x = clampi(x, 0, VERTS - 1)
	z = clampi(z, 0, VERTS - 1)
	heights[_idx(x, z)] = h
	dirty = true


func set_paint_local(x: int, z: int, type_index: int) -> void:
	x = clampi(x, 0, VERTS - 1)
	z = clampi(z, 0, VERTS - 1)
	paint[_idx(x, z)] = type_index
	dirty = true


func generate_data() -> void:
	## 从 TerrainWorld 基础高度函数生成初始高度与地表类型
	for z in VERTS:
		for x in VERTS:
			var wx: int = coords.x * QUADS + x
			var wz: int = coords.y * QUADS + z
			var h: float = terrain_world.get_base_height(wx, wz)
			heights[_idx(x, z)] = h
			paint[_idx(x, z)] = terrain_world.default_paint_at(float(wx), float(wz), h)
	# 悬崖/陡坡着色（worldgen.cliffs.slope_paint）：相邻顶点高差超阈值 → 刷 slope_paint；
	# slope_paint 为空 = 崖壁跟随所在地块类型（不强制改色）
	var slope_threshold: float = terrain_world.cliff_slope_paint_threshold()
	var slope_paint_name: String = terrain_world.cliff_slope_paint_name()
	if slope_threshold > 0.0 and slope_paint_name != "":
		var cliff_paint: int = terrain_world.cliff_paint_index()
		for z in VERTS:
			for x in VERTS:
				var h: float = heights[_idx(x, z)]
				var max_diff: float = 0.0
				for off in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
					var nx: int = x + off.x
					var nz: int = z + off.y
					if nx < 0 or nz < 0 or nx > VERTS - 1 or nz > VERTS - 1:
						continue
					max_diff = maxf(max_diff, absf(heights[_idx(nx, nz)] - h))
				if max_diff > slope_threshold:
					paint[_idx(x, z)] = cliff_paint
	dirty = true


func rebuild_mesh() -> void:
	## 重建平滑网格与碰撞。脏标记在此清除。
	dirty = false
	if terrain_world == null:
		return
	var verts: PackedVector3Array = PackedVector3Array()
	var normals: PackedVector3Array = PackedVector3Array()
	var colors: PackedColorArray = PackedColorArray()
	var indices: PackedInt32Array = PackedInt32Array()
	var collision_faces: PackedVector3Array = PackedVector3Array()

	# 状态着色：直接读取 MapGrid 块数组（避免逐顶点字典/函数调用；每块只取一次）
	var use_tint: bool = false
	var moist_arr: PackedFloat32Array = PackedFloat32Array()
	var poll_arr: PackedFloat32Array = PackedFloat32Array()
	var wet_color: Color = Color(1, 1, 1)
	var polluted_color: Color = Color(1, 1, 1)
	var moist_full: float = 100.0
	var poll_full: float = 100.0
	var map_grid: MapGrid = terrain_world.map_grid
	if map_grid != null:
		var rules: Dictionary = terrain_world.get_terrain_rules()
		var tc_v = rules.get("tint", null)
		if tc_v is Dictionary and not (tc_v as Dictionary).is_empty():
			var tint: Dictionary = tc_v
			var chunk_data: Dictionary = map_grid.get_chunk_cell_arrays(coords)
			if not chunk_data.is_empty():
				moist_arr = chunk_data.get("moist", PackedFloat32Array())
				poll_arr = chunk_data.get("poll", PackedFloat32Array())
				var wc_v = tint.get("wet_color", null)
				if wc_v is Array and (wc_v as Array).size() >= 3:
					wet_color = Color(float((wc_v as Array)[0]), float((wc_v as Array)[1]), float((wc_v as Array)[2]))
				var pc_v = tint.get("polluted_color", null)
				if pc_v is Array and (pc_v as Array).size() >= 3:
					polluted_color = Color(float((pc_v as Array)[0]), float((pc_v as Array)[1]), float((pc_v as Array)[2]))
				moist_full = maxf(float(tint.get("moisture_full", 100.0)), 1.0)
				poll_full = maxf(float(tint.get("pollution_full", 100.0)), 1.0)
				use_tint = moist_arr.size() >= MapGrid.CHUNK_SIZE * MapGrid.CHUNK_SIZE \
					and poll_arr.size() >= MapGrid.CHUNK_SIZE * MapGrid.CHUNK_SIZE
	for z in VERTS:
		var gz: int = mini(z, MapGrid.CHUNK_SIZE - 1) * MapGrid.CHUNK_SIZE
		for x in VERTS:
			verts.append(Vector3(x * CELL, heights[_idx(x, z)], z * CELL))
			normals.append(_normal_at(x, z))
			var type_index: int = paint[_idx(x, z)]
			var base_color: Color = terrain_world.get_paint_color(type_index)
			if use_tint:
				var gidx: int = gz + mini(x, MapGrid.CHUNK_SIZE - 1)
				var wet_t: float = clampf(moist_arr[gidx] / moist_full, 0.0, 1.0)
				var poll_t: float = clampf(poll_arr[gidx] / poll_full, 0.0, 1.0)
				var tint_c := Color(
					lerpf(1.0, wet_color.r, wet_t) * lerpf(1.0, polluted_color.r, poll_t),
					lerpf(1.0, wet_color.g, wet_t) * lerpf(1.0, polluted_color.g, poll_t),
					lerpf(1.0, wet_color.b, wet_t) * lerpf(1.0, polluted_color.b, poll_t))
				colors.append(base_color * tint_c)
			else:
				colors.append(base_color)

	# 每个格子两个三角形；缠绕取 (a,c,d)/(a,b,c)：Godot CW 正面朝 +Y（与 voxel 版实证一致）
	# 世界边界：界外格子不生成（避免边界外仍有地形网格/碰撞）
	var max_wx: int = 1 << 30
	var max_wz: int = 1 << 30
	if terrain_world.has_bounds():
		max_wx = terrain_world.world_bounds.x
		max_wz = terrain_world.world_bounds.y
	for z in QUADS:
		for x in QUADS:
			var wx: int = coords.x * QUADS + x
			var wz: int = coords.y * QUADS + z
			if wx >= max_wx or wz >= max_wz:
				continue
			var a: int = _idx(x, z)				# (x, z)
			var b: int = _idx(x + 1, z)			# (x+1, z)
			var c: int = _idx(x + 1, z + 1)		# (x+1, z+1)
			var d: int = _idx(x, z + 1)			# (x, z+1)
			indices.append(a)
			indices.append(c)
			indices.append(d)
			indices.append(a)
			indices.append(b)
			indices.append(c)
			for vi in [a, c, d, a, b, c]:
				collision_faces.append(verts[vi])

	var arr_mesh: ArrayMesh = ArrayMesh.new()
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	arr_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	if _shared_material == null:
		_shared_material = StandardMaterial3D.new()
		_shared_material.vertex_color_use_as_albedo = true
		SmartMaterial.apply_to(_shared_material, "terrain")
		_shared_material.cull_mode = BaseMaterial3D.CULL_BACK
	arr_mesh.surface_set_material(0, _shared_material)

	if _mesh_instance == null:
		_mesh_instance = MeshInstance3D.new()
		_mesh_instance.name = "Mesh"
		add_child(_mesh_instance)
	_mesh_instance.mesh = arr_mesh

	if _collision_shape == null:
		_collision_shape = CollisionShape3D.new()
		_collision_shape.name = "Collision"
		add_child(_collision_shape)
	var shape: ConcavePolygonShape3D = ConcavePolygonShape3D.new()
	shape.set_faces(collision_faces)
	_collision_shape.shape = shape


func _normal_at(x: int, z: int) -> Vector3:
	## 中央差分法线；区块边缘钳制（跨区块法线接缝 Phase 2 再优化）
	var h_left: float = get_height_local(x - 1, z)
	var h_right: float = get_height_local(x + 1, z)
	var h_back: float = get_height_local(x, z - 1)
	var h_front: float = get_height_local(x, z + 1)
	var n: Vector3 = Vector3(h_left - h_right, 2.0 * CELL, h_back - h_front)
	return n.normalized()
