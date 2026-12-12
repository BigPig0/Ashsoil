extends Node
## 临时校验脚本（用后删除）：建造放置虚影——面板收起 / 绿红合法性 / 按住旋转 / 松开确认 / 右键取消

var _main: Main3D = null
var _fails: int = 0


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		print("PASS  %s %s" % [name, detail])
	else:
		_fails += 1
		print("FAIL  %s %s" % [name, detail])


func _mouse_event(button: int, pressed: bool) -> InputEventMouseButton:
	var ev: InputEventMouseButton = InputEventMouseButton.new()
	ev.button_index = button
	ev.pressed = pressed
	return ev


func _ready() -> void:
	SaveSystem.use_test_storage("build_placement")
	SaveSystem.save_character({
		"char_id": "char_build_test",
		"name": "建造测试",
		"created_at": 1,
		"appearance": {},
		"attributes": {},
		"skills": [],
	})
	SaveSystem.save_world_meta("world_build_test", {
		"world_name": "建造测试世界",
		"seed": 7,
		"created_at": 1,
		"last_played_at": 1,
		"game_day": 1,
		"difficulty": 1,
		"world_size": [96, 96],
	})
	GameManager.current_character = SaveSystem.load_character("char_build_test")
	GameManager.current_world_meta = SaveSystem.load_world_meta("world_build_test")
	GameManager.current_world_meta["world_id"] = "world_build_test"
	GameManager.current_world_meta["creative_mode"] = true
	EventBus.subscribe("mods_loaded", _on_mods_loaded)


func _on_mods_loaded(_data = null) -> void:
	EventBus.unsubscribe("mods_loaded", _on_mods_loaded)
	_main = Main3D.new()
	add_child(_main)
	for i in 20:
		await get_tree().process_frame
	await _run_checks()


func _run_checks() -> void:
	var player: Player3D = _main.player
	var terrain: TerrainWorld = _main.terrain_world
	# 清空演示实体，保证能找到合法放置点
	for node in get_tree().get_nodes_in_group("world_props"):
		node.queue_free()
	for node in get_tree().get_nodes_in_group("buildings3d"):
		node.queue_free()
	await get_tree().process_frame
	var wall: Dictionary = DataRegistry.get_data("buildings", "building.wall")
	_check("wall data available", not wall.is_empty(), "")

	# 在出生点附近找一个合法点（坡度/占位都通过）
	var origin: Vector3 = player.global_position
	var target: Vector3 = Vector3.ZERO
	var found: bool = false
	for radius in range(3, 14):
		for angle_deg in range(0, 360, 20):
			var angle: float = deg_to_rad(float(angle_deg))
			var x: float = floorf(origin.x + cos(angle) * float(radius)) + 0.5
			var z: float = floorf(origin.z + sin(angle) * float(radius)) + 0.5
			var p: Vector3 = Vector3(x, terrain.get_height(x, z), z)
			if _main._can_place_at(p, wall, 0.0):
				target = p
				found = true
				break
		if found:
			break
	_check("found valid ground", found, str(target))

	# ① 打开建造面板 → 点条目：面板收起 + 虚影出现
	_main._set_build_mode(true)
	_check("build panel opens", _main._build_panel.visible, "")
	_main._on_build_entry_pressed("building.wall")
	_check("panel hides after picking", not _main._build_panel.visible, "")
	_check("ghost spawned", _main._placement_active and _main._placement_ghost != null, "")

	# ② 合法点：绿色；玩家脚下：红色
	_main._placement_base = target
	_main._update_placement_validity()
	_check("valid spot is green", _main._placement_valid and _main._placement_ghost.is_valid(), "")
	_main._placement_base = player.global_position
	_main._update_placement_validity()
	_check("player spot is red", not _main._placement_valid and not _main._placement_ghost.is_valid(), "")

	# ③ 左键按下锁位 → 拖动旋转 → 松开确认（走真实输入路径）
	_main._placement_base = target
	_main._update_placement_validity()
	_main._unhandled_input(_mouse_event(MOUSE_BUTTON_LEFT, true))
	_check("LMB press locks position", _main._placement_dragging and _main._placement_locked.is_equal_approx(target), str(_main._placement_locked))
	var yaw_before: float = _main._placement_yaw
	var motion: InputEventMouseMotion = InputEventMouseMotion.new()
	motion.relative = Vector2(100, 0)
	_main._unhandled_input(motion)
	_check("drag rotates ghost", absf(_main._placement_yaw - yaw_before) > 0.5, "yaw=%.2f" % _main._placement_yaw)
	_main._unhandled_input(_mouse_event(MOUSE_BUTTON_LEFT, false))
	# 放置动作在事件帧结算，等待片刻
	for i in 60:
		await get_tree().process_frame
	var built: BuildingProp = null
	for node in get_tree().get_nodes_in_group("buildings3d"):
		if node is BuildingProp and str((node as BuildingProp).building_data.get("id", "")) == "building.wall" \
				and (node as Node3D).global_position.distance_to(target) < 0.1:
			built = node
			break
	_check("release confirms placement", built != null, "")
	_check("rotation applied to building", built != null and absf(angle_difference(built.rotation.y, _main._placement_yaw)) < 0.05,
		"rot=%.2f" % (built.rotation.y if built else 0.0))
	_check("build mode ends after place", not _main.build_mode and not _main._placement_active and _main._placement_ghost == null, "")

	# ④ 右键取消：虚影消失、退出建造模式、不产生建筑
	var wall_count_before: int = _main._count_placed_buildings("building.wall")
	_main._set_build_mode(true)
	_main._on_build_entry_pressed("building.wall")
	var ghost_ref: BuildingPlacementPreview = _main._placement_ghost
	_main._unhandled_input(_mouse_event(MOUSE_BUTTON_RIGHT, true))
	await get_tree().process_frame
	_check("RMB cancels placement", not _main._placement_active and not _main.build_mode, "")
	_check("ghost freed on cancel", not is_instance_valid(ghost_ref), "")
	_check("cancel places nothing", _main._count_placed_buildings("building.wall") == wall_count_before, "")

	# ⑤ 非法位置按下不发：保持跟随，不锁定
	_main._set_build_mode(true)
	_main._on_build_entry_pressed("building.wall")
	_main._placement_base = player.global_position
	_main._update_placement_validity()
	_main._unhandled_input(_mouse_event(MOUSE_BUTTON_LEFT, true))
	_check("invalid spot does not lock", not _main._placement_dragging, "")
	# 收尾：右键取消
	_main._unhandled_input(_mouse_event(MOUSE_BUTTON_RIGHT, true))
	await get_tree().process_frame
	_check("cleanup ok", not _main._placement_active, "")

	print("RESULT: %s (%d fails)" % ["ALL PASS" if _fails == 0 else "HAS FAILS", _fails])
	get_tree().quit(0 if _fails == 0 else 1)
