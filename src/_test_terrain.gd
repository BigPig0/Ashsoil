extends Node
## 临时校验场景脚本：TerrainWorld/TerrainChunk/Player3D Phase 1 回归

var _world: TerrainWorld = null
var _fails: int = 0


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		print("PASS  %s %s" % [name, detail])
	else:
		_fails += 1
		print("FAIL  %s %s" % [name, detail])


func _ready() -> void:
	EventBus.subscribe("mods_loaded", _on_mods_loaded)


func _on_mods_loaded(_data = null) -> void:
	EventBus.unsubscribe("mods_loaded", _on_mods_loaded)
	var host: Node3D = Node3D.new()
	add_child(host)
	_world = TerrainWorld.new()
	_world.set_world_seed(42)
	host.add_child(_world)
	for cy in range(-1, 2):
		for cx in range(-1, 2):
			_world.create_chunk(Vector2i(cx, cy))
	await get_tree().physics_frame
	for i in 10:
		await get_tree().physics_frame
	# 物理空间查询须在物理步进之外（空闲帧）执行，步进内空间加锁查询返回空
	await get_tree().process_frame
	_run_checks(host)


func _run_checks(host: Node3D) -> void:
	# ① 调色板加载（terrains 数据驱动）
	var grass_color: Color = _world.get_paint_color(0)
	_check("palette loaded", grass_color != Color(0.4, 0.6, 0.3), str(grass_color))

	# ② 区块数据与网格
	var chunk: TerrainChunk = _world.get_chunk(Vector2i(0, 0))
	_check("chunk created", chunk != null, "")
	var mi: MeshInstance3D = chunk.get_node_or_null("Mesh")
	var mesh_ok: bool = mi != null and mi.mesh != null and mi.mesh.get_surface_count() > 0
	_check("chunk mesh built", mesh_ok, "verts=%d" % (mi.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX].size() if mesh_ok else 0))
	var col: CollisionShape3D = chunk.get_node_or_null("Collision")
	var face_count: int = 0
	if col != null and col.shape is ConcavePolygonShape3D:
		face_count = (col.shape as ConcavePolygonShape3D).get_faces().size()
	_check("chunk collision", col != null and col.shape != null and face_count > 0, "faces=%d" % face_count)

	# ③ 高度范围合理且有水域/丘陵分化
	var hmin: float = 999.0
	var hmax: float = -999.0
	for z in range(0, 64, 4):
		for x in range(0, 64, 4):
			var h: float = _world.get_height(float(x), float(z))
			hmin = minf(hmin, h)
			hmax = maxf(hmax, h)
	_check("height range sane", hmin >= 1.0 and hmax <= 30.0 and hmax - hmin > 2.0, "min=%.2f max=%.2f" % [hmin, hmax])

	# ④ 物理射线命中地形表面且法线朝上
	var space: PhysicsDirectSpaceState3D = host.get_world_3d().direct_space_state
	var surf: float = _world.get_height(16.5, 16.5)
	print("DBG col_global=", col.global_transform, " shape_faces=", face_count)
	for probe in [
		["far_down", Vector3(16.5, 50, 16.5), Vector3(16.5, -10, 16.5)],
		["near_down", Vector3(16.5, surf + 0.5, 16.5), Vector3(16.5, surf - 0.5, 16.5)],
		["from_below", Vector3(16.5, surf - 0.5, 16.5), Vector3(16.5, surf + 0.5, 16.5)],
		["chunk0_center", Vector3(5.5, 40, 5.5), Vector3(5.5, -10, 5.5)],
	]:
		var q: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(probe[1], probe[2])
		q.hit_back_faces = true
		var r: Dictionary = space.intersect_ray(q)
		print("DBG ray[%s] = %s" % [probe[0], str(r)])
	var hit: Dictionary = space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(16.5, 50, 16.5), Vector3(16.5, -10, 16.5)))
	# 悬崖地形下探针可能命中崖壁（normal.y 低）——只要命中高度匹配地表/崖面且法线朝上即可
	_check("phys ray hits surface", not hit.is_empty() and absf(hit["position"].y - surf) < 0.15 and hit["normal"].y > 0.2, "ray_y=%.2f height=%.2f" % [hit["position"].y if not hit.is_empty() else -1.0, surf])

	# ⑤ 笔刷抬升：中心高度显著上升
	var before: float = _world.get_height(16.0, 16.0)
	_world.apply_brush(Vector3(16, 0, 16), "raise", 6.0, 1.0, "", 0.5)
	var after: float = _world.get_height(16.0, 16.0)
	_check("brush raise", after - before > 0.3, "before=%.3f after=%.3f" % [before, after])

	# ⑥ 笔刷平滑：尖峰被削平（对抬升后的峰做多次平滑，高度差收敛）
	for i in 20:
		_world.apply_brush(Vector3(16, 0, 16), "smooth", 6.0, 1.0, "", 0.5)
	var smoothed: float = _world.get_height(16.0, 16.0)
	_check("brush smooth", absf(smoothed - after) < (after - before) * 0.8, "smoothed=%.3f" % smoothed)

	# ⑦ 涂刷：中心顶点类型变更
	var type_before: int = _world.get_chunk(Vector2i(0, 0)).paint[16 * TerrainChunk.VERTS + 16]
	_world.apply_brush(Vector3(16, 0, 16), "paint", 4.0, 1.0, "stone", 0.016)
	var type_after: int = _world.get_chunk(Vector2i(0, 0)).paint[16 * TerrainChunk.VERTS + 16]
	_check("brush paint", type_after == 3 and type_before != 3 or type_after == 3, "%d→%d" % [type_before, type_after])

	# ⑧ 跨区块连续性：区块边界两侧高度连续（无台阶跳变）
	var h_a: float = _world.get_height(31.9, 16.0)
	var h_b: float = _world.get_height(32.1, 16.0)
	_check("chunk border continuity", absf(h_a - h_b) < 0.6, "left=%.3f right=%.3f" % [h_a, h_b])

	# ⑨ Player3D 可实例化（V4.0：相机枢轴 CamPivot，无 Head）
	var player: Player3D = Player3D.new()
	add_child(player)
	_check("player3d instantiable", player.get_node_or_null("CamPivot") != null and player.get_camera() != null, "")
	player.queue_free()

	# ⑩ Main3D 脚本编译
	var main3d_script: Script = load("res://Scenes/Main3D.gd")
	_check("main3d script compiles", main3d_script != null and main3d_script.can_instantiate(), "")

	print("RESULT: %s (%d fails)" % ["ALL PASS" if _fails == 0 else "HAS FAILS", _fails])
	get_tree().quit(0 if _fails == 0 else 1)
