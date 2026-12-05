extends StaticBody3D
class_name VoxelChunk
## voxel 区块：16×64×16 方块数据 + 合并网格渲染 + 三角网格碰撞（V4.0 变更总纲 ⚡.5）
##
## 继承 StaticBody3D：区块自身即静态物理体，CollisionShape3D 直接生效
## 数据层：PackedByteArray 存储 voxel_id（0=空气），索引布局 x + z*16 + y*256
## 渲染层：仅生成与空气/液体交界的面，顶点色着色（Low-Poly），含简易逐顶点 AO
## 碰撞层：仅 solid 方块生成 ConcavePolygonShape3D（水不参与碰撞）

const SIZE_X: int = 16
const SIZE_Y: int = 64
const SIZE_Z: int = 16

## 面基础明暗（上亮下暗，X/Z 侧面区分，强化 Low-Poly 立体感）
const FACE_SHADE: Dictionary = {
	"top": 1.0, "bottom": 0.55, "x": 0.8, "z": 0.7
}

## 6 个面的定义：normal + 4 个顶点（逆时针，从面外侧看）
## 三角形拆分为 (v0,v1,v2) 与 (v0,v2,v3)
const FACES: Array = [
	# top (+Y)
	{"n": Vector3i(0, 1, 0), "v": [Vector3i(0,1,0), Vector3i(0,1,1), Vector3i(1,1,1), Vector3i(1,1,0)], "shade": "top"},
	# bottom (-Y)
	{"n": Vector3i(0,-1,0), "v": [Vector3i(0,0,0), Vector3i(1,0,0), Vector3i(1,0,1), Vector3i(0,0,1)], "shade": "bottom"},
	# left (-X)
	{"n": Vector3i(-1,0,0), "v": [Vector3i(0,0,0), Vector3i(0,0,1), Vector3i(0,1,1), Vector3i(0,1,0)], "shade": "x"},
	# right (+X)
	{"n": Vector3i(1,0,0), "v": [Vector3i(1,0,1), Vector3i(1,0,0), Vector3i(1,1,0), Vector3i(1,1,1)], "shade": "x"},
	# back (-Z)
	{"n": Vector3i(0,0,-1), "v": [Vector3i(1,0,0), Vector3i(0,0,0), Vector3i(0,1,0), Vector3i(1,1,0)], "shade": "z"},
	# front (+Z)
	{"n": Vector3i(0,0,1), "v": [Vector3i(0,0,1), Vector3i(1,0,1), Vector3i(1,1,1), Vector3i(0,1,1)], "shade": "z"},
]

## AO 亮度查找：遮挡数 0~3 → 明度乘子
const AO_LEVELS: PackedFloat32Array = [0.55, 0.72, 0.86, 1.0]

var coords: Vector3i = Vector3i.ZERO
var voxel_world: VoxelWorld = null
var data: PackedByteArray = PackedByteArray()
var dirty: bool = false

var _mesh_instance: MeshInstance3D = null
var _collision_shape: CollisionShape3D = null


func setup(world: VoxelWorld, chunk_coords: Vector3i) -> void:
	## 由 VoxelWorld 创建后调用：绑定归属与坐标，分配数据并定位节点
	voxel_world = world
	coords = chunk_coords
	data.resize(SIZE_X * SIZE_Y * SIZE_Z)
	data.fill(0)
	position = Vector3(coords.x * SIZE_X, coords.y * SIZE_Y, coords.z * SIZE_Z)


func _index(x: int, y: int, z: int) -> int:
	return x + z * SIZE_X + y * SIZE_X * SIZE_Z


func get_voxel_local(x: int, y: int, z: int) -> int:
	## 局部坐标取方块（越界返回 0=空气，越界面由 VoxelWorld 处理）
	if x < 0 or x >= SIZE_X or y < 0 or y >= SIZE_Y or z < 0 or z >= SIZE_Z:
		return 0
	return data[_index(x, y, z)]


func set_voxel_local(x: int, y: int, z: int, block_id: int) -> void:
	## 局部坐标写方块并标记脏（越界静默忽略，由调用方跨界处理）
	if x < 0 or x >= SIZE_X or y < 0 or y >= SIZE_Y or z < 0 or z >= SIZE_Z:
		return
	data[_index(x, y, z)] = block_id
	dirty = true


func is_in_bounds_local(x: int, y: int, z: int) -> bool:
	return x >= 0 and x < SIZE_X and y >= 0 and y < SIZE_Y and z >= 0 and z < SIZE_Z


func rebuild_mesh() -> void:
	## 重建合并网格与碰撞（仅生成暴露面）。脏标记在此清除。
	dirty = false
	if voxel_world == null:
		return
	var verts: PackedVector3Array = PackedVector3Array()
	var normals: PackedVector3Array = PackedVector3Array()
	var colors: PackedColorArray = PackedColorArray()
	var indices: PackedInt32Array = PackedInt32Array()
	var collision_faces: PackedVector3Array = PackedVector3Array()

	for y in SIZE_Y:
		for z in SIZE_Z:
			for x in SIZE_X:
				var block_id: int = data[_index(x, y, z)]
				if block_id == 0:
					continue
				var def: Dictionary = voxel_world.get_block_def(block_id)
				if def.is_empty():
					continue
				var block_color: Color = voxel_world.get_block_color(block_id)
				var is_liquid: bool = bool(def.get("liquid", false))
				var is_solid: bool = bool(def.get("solid", true))
				for face in FACES:
					var n: Vector3i = face["n"]
					var nx: int = x + n.x
					var ny: int = y + n.y
					var nz: int = z + n.z
					var neighbor_id: int = _neighbor_block_id(nx, ny, nz)
					if not _face_visible(block_id, is_liquid, neighbor_id):
						continue
					var neighbor_def: Dictionary = voxel_world.get_block_def(neighbor_id) if neighbor_id != 0 else {}
					var shade_base: float = FACE_SHADE[face["shade"]]
					# 水面整体降低明度并压暗，区分于实体地形
					var water_tint: float = 0.85 if is_liquid else 1.0
					var base: int = verts.size()
					var vlist: Array = face["v"]
					for vi in 4:
						var v: Vector3i = vlist[vi]
						var world_corner: Vector3 = Vector3(x + v.x, y + v.y, z + v.z)
						verts.append(world_corner)
						normals.append(Vector3(n.x, n.y, n.z))
						var ao: float = _vertex_ao(x, y, z, n, v, is_liquid)
						var brightness: float = shade_base * ao * water_tint
						colors.append(Color(block_color.r * brightness, block_color.g * brightness, block_color.b * brightness))
					indices.append(base)
					indices.append(base + 2)
					indices.append(base + 1)
					indices.append(base)
					indices.append(base + 3)
					indices.append(base + 2)
					if is_solid:
						# Godot 正面为顺时针缠绕（与 OpenGL 相反），碰撞面须与渲染面同向
						for vi in [0, 2, 1, 0, 3, 2]:
							var v: Vector3i = vlist[vi]
							collision_faces.append(Vector3(x + v.x, y + v.y, z + v.z))

	var arr_mesh: ArrayMesh = ArrayMesh.new()
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	if verts.size() > 0:
		arr_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		var mat: StandardMaterial3D = StandardMaterial3D.new()
		mat.vertex_color_use_as_albedo = true
		mat.roughness = 1.0
		mat.cull_mode = BaseMaterial3D.CULL_BACK
		arr_mesh.surface_set_material(0, mat)

	if _mesh_instance == null:
		_mesh_instance = MeshInstance3D.new()
		_mesh_instance.name = "Mesh"
		add_child(_mesh_instance)
	_mesh_instance.mesh = arr_mesh

	if _collision_shape == null:
		_collision_shape = CollisionShape3D.new()
		_collision_shape.name = "Collision"
		add_child(_collision_shape)
	if collision_faces.size() > 0:
		var shape: ConcavePolygonShape3D = ConcavePolygonShape3D.new()
		shape.set_faces(collision_faces)
		_collision_shape.shape = shape
	else:
		_collision_shape.shape = null


func _face_visible(block_id: int, is_liquid: bool, neighbor_id: int) -> bool:
	## 面可见性：邻居是空气必画；邻居是液体且自身不是液体必画（水下地形可见）；同液体之间不画
	if neighbor_id == 0:
		return true
	if neighbor_id == block_id:
		return false
	var neighbor_def: Dictionary = voxel_world.get_block_def(neighbor_id)
	if neighbor_def.is_empty():
		return true
	if bool(neighbor_def.get("liquid", false)) and not is_liquid:
		return true
	return false


func _neighbor_block_id(x: int, y: int, z: int) -> int:
	## 越出本区块的邻居查询走 VoxelWorld（跨区块连续性）
	if is_in_bounds_local(x, y, z):
		return data[_index(x, y, z)]
	var world_pos: Vector3i = Vector3i(
		coords.x * SIZE_X + x,
		coords.y * SIZE_Y + y,
		coords.z * SIZE_Z + z
	)
	return voxel_world.get_voxel(world_pos)


func _vertex_ao(x: int, y: int, z: int, n: Vector3i, corner: Vector3i, is_liquid: bool) -> float:
	## 简易逐顶点 AO：采样面外侧与该顶点相接的 3 个方块（两条边 + 角）
	if is_liquid:
		return 1.0
	# 面法线轴 a，另两个切向轴 b/c；顶点在切向轴上的 0/1 → ±1 方向
	var a: int = 0
	if n.x != 0:
		a = 0
	elif n.y != 0:
		a = 1
	else:
		a = 2
	var b: int = (a + 1) % 3
	var c: int = (a + 2) % 3
	var corner_arr: Array = [corner.x, corner.y, corner.z]
	var db: int = 1 if corner_arr[b] == 1 else -1
	var dc: int = 1 if corner_arr[c] == 1 else -1
	var base: Vector3i = Vector3i(x + n.x, y + n.y, z + n.z)
	# 按切向轴构造 ±1 偏移向量，采样边1 / 边2 / 角三个邻居
	var db_vec: Vector3i = Vector3i.ZERO
	db_vec[b] = db
	var dc_vec: Vector3i = Vector3i.ZERO
	dc_vec[c] = dc
	var side_b: Vector3i = base + db_vec
	var side_c: Vector3i = base + dc_vec
	var side_bc: Vector3i = base + db_vec + dc_vec
	var solid_b: bool = _is_solid_for_ao(_neighbor_block_id(side_b.x, side_b.y, side_b.z))
	var solid_c: bool = _is_solid_for_ao(_neighbor_block_id(side_c.x, side_c.y, side_c.z))
	var solid_bc: bool = _is_solid_for_ao(_neighbor_block_id(side_bc.x, side_bc.y, side_bc.z))
	if solid_b and solid_c:
		return AO_LEVELS[0]
	var occlusion: int = int(solid_b) + int(solid_c) + int(solid_bc)
	return AO_LEVELS[clampi(3 - occlusion, 0, 3)]


func _is_solid_for_ao(block_id: int) -> bool:
	if block_id == 0:
		return false
	var def: Dictionary = voxel_world.get_block_def(block_id)
	if def.is_empty():
		return false
	return bool(def.get("solid", true))
