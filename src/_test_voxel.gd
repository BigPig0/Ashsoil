extends Node
## 临时校验场景脚本：VoxelWorld/VoxelChunk/Player3D Phase 1 回归（headless 跑法见末尾注释）

var _world: VoxelWorld = null
var _fails: int = 0


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		print("PASS  %s %s" % [name, detail])
	else:
		_fails += 1
		print("FAIL  %s %s" % [name, detail])


func _ready() -> void:
	# ModManager 数据延迟加载：等待 mods_loaded 事件
	EventBus.subscribe("mods_loaded", _on_mods_loaded)


func _on_mods_loaded(_data = null) -> void:
	EventBus.unsubscribe("mods_loaded", _on_mods_loaded)
	var host: Node3D = Node3D.new()
	add_child(host)
	_world = VoxelWorld.new()
	_world.set_world_seed(42)
	host.add_child(_world)
	# 手动生成出生区块（绕过流式加载，走 create_chunk 统一入口）
	for cz in range(-1, 2):
		for cx in range(-1, 2):
			_world.create_chunk(Vector3i(cx, 0, cz))
	_run_checks()


func _run_checks() -> void:
	# ① 方块注册表：blocks 类别已加载，含水与木板
	var water_id: int = _world.get_block_id_by_name("block.water")
	var planks_id: int = _world.get_block_id_by_name("block.planks")
	_check("blocks loaded", water_id > 0 and planks_id > 0, "water=%d planks=%d total=%d" % [water_id, planks_id, _world.get_placeable_block_ids().size()])

	# ② 地表高度与表层方块：找一块陆地，表层应是草或沙
	var land_x: int = 5
	var land_z: int = 5
	var surface: int = _world.get_surface_height(land_x, land_z)
	var top_id: int = _world.get_voxel(Vector3i(land_x, surface - 1, land_z))
	var top_def: Dictionary = _world.get_block_def(top_id)
	var top_ok: bool = surface > 0 and top_id != 0 and bool(top_def.get("solid", false)) and surface - 1 < _world.SEA_LEVEL == false
	_check("surface height", surface > _world.SEA_LEVEL, "surface=%d top=%s" % [surface, str(top_def.get("id", "?"))])
	_check("top block solid", top_ok, "")

	# ③ 网格：出生区块网格已生成且含碰撞
	var chunk: VoxelChunk = _world.get_chunk(Vector3i(0, 0, 0))
	var mesh_inst: MeshInstance3D = chunk.get_node_or_null("Mesh")
	var mesh_ok: bool = mesh_inst != null and mesh_inst.mesh != null and mesh_inst.mesh.get_surface_count() > 0
	var col_inst: CollisionShape3D = chunk.get_node_or_null("Collision")
	var col_ok: bool = col_inst != null and col_inst.shape != null
	_check("chunk mesh built", mesh_ok, "surfaces=%d" % (mesh_inst.mesh.get_surface_count() if mesh_inst.mesh else 0))
	_check("chunk collision", col_ok, "")

	# ④ 射线：从陆地上空垂直向下应命中表层，法线 +Y
	var from: Vector3 = Vector3(land_x + 0.5, 40.0, land_z + 0.5)
	var hit: Dictionary = _world.raycast(from, Vector3(0, -1, 0), 40.0)
	_check("raycast down hits", not hit.is_empty() and hit["voxel"] == Vector3i(land_x, surface - 1, land_z) and hit["normal"] == Vector3i(0, 1, 0), str(hit))

	# ⑤ 挖/放：挖掉表层 → 变空气；放回 → 恢复；重复放置失败
	var target: Vector3i = Vector3i(land_x, surface - 1, land_z)
	var dig_ok: bool = _world.break_voxel(target) and _world.get_voxel(target) == 0
	var place_ok: bool = _world.place_voxel(target, planks_id) and _world.get_voxel(target) == planks_id
	var dup_fail: bool = not _world.place_voxel(target, planks_id)
	_check("break -> air", dig_ok, "")
	_check("place -> planks", place_ok, "")
	_check("place on occupied rejected", dup_fail, "")

	# ⑥ 水不可破坏
	var water_pos: Vector3i = Vector3i(-1, -1, -1)
	for z in range(-16, 16, 2):
		for x in range(-16, 16, 2):
			var h: int = _world._column_height(x, z)
			if h <= _world.SEA_LEVEL:
				water_pos = Vector3i(x, _world.SEA_LEVEL, z)
				break
		if water_pos.x != -1:
			break
	_check("water unbreakable", water_pos.x == -1 or not _world.break_voxel(water_pos), str(water_pos))
	# ⑦ Player3D 脚本可实例化（编译 + 节点构建无错）
	var player: Player3D = Player3D.new()
	add_child(player)
	_check("player3d instantiable", player.get_node_or_null("Head") != null and player.get_node_or_null("BodyPlaceholder") != null, "")
	player.queue_free()

	# ⑧ Main3D 脚本编译
	var main3d_script: Script = load("res://Scenes/Main3D.gd")
	_check("main3d script compiles", main3d_script != null and main3d_script.can_instantiate(), "")

	print("RESULT: %s (%d fails)" % ["ALL PASS" if _fails == 0 else "HAS FAILS", _fails])
	get_tree().quit(0 if _fails == 0 else 1)
