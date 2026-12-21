extends Node
## 游泳 / 下蹲回归：水深阈值、空格上浮 / Alt 下沉、游泳体力消耗、Alt 下蹲（普通+创意）

var _main: Main3D = null
var _player: Player3D = null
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
	for i in 3:
		await get_tree().process_frame
	await _run_checks()
	print("RESULT swim_crouch fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _find_deep_water(center: Vector3, min_depth: float) -> Vector3:
	for i in 800:
		var p: Vector3 = center + Vector3(randf_range(-120, 120), 0, randf_range(-120, 120))
		if not _main.terrain_world.is_inside_bounds(p.x, p.z):
			continue
		var h: float = _main.terrain_world.get_height(p.x, p.z)
		if TerrainWorld.SEA_LEVEL - h >= min_depth:
			return Vector3(p.x, TerrainWorld.SEA_LEVEL - 0.5, p.z)
	return Vector3.ZERO


func _find_land(center: Vector3) -> Vector3:
	## 随机探测**平缓**陆地（高差 <1m/2m）；半径逐步扩大（60→150→300），避免深海外围找不到陆地时误回 (0,0,0)
	for radius: float in [60.0, 150.0, 300.0, 450.0, 600.0]:
		for i in 1600:
			var p: Vector3 = center + Vector3(randf_range(-radius, radius), 0, randf_range(-radius, radius))
			if not _main.terrain_world.is_inside_bounds(p.x, p.z):
				continue
			var h: float = _main.terrain_world.get_height(p.x, p.z)
			if h < TerrainWorld.SEA_LEVEL + 1.5:
				continue
			# 平缓检查：四向 1.5m 高差 <1.0（悬崖/陡坡不适合下蹲与行走测试）
			var flat: bool = true
			for off in [Vector2(1.5, 0), Vector2(-1.5, 0), Vector2(0, 1.5), Vector2(0, -1.5)]:
				if absf(_main.terrain_world.get_height(p.x + off.x, p.z + off.y) - h) > 1.0:
					flat = false
					break
			if flat:
				# 落点可能远离已加载区块：同步生成周围 3×3 区块保证落地碰撞
				var lc: Vector2i = Vector2i(int(floor(p.x / float(TerrainWorld.CHUNK_SIZE))),
					int(floor(p.z / float(TerrainWorld.CHUNK_SIZE))))
				for ldz in range(-1, 2):
					for ldx in range(-1, 2):
						_main.terrain_world.create_chunk(lc + Vector2i(ldx, ldz))
				return Vector3(p.x, h + 0.8, p.z)		# +0.8 防嵌入三角网格碰撞面
	return Vector3.ZERO


func _run_checks() -> void:
	var cfg = DataRegistry.get_data("worldgen", "worldgen.environment.default")
	var bt_cfg = DataRegistry.get_data("worldgen", "worldgen.basic_talents")
	var st_cfg = DataRegistry.get_data("worldgen", "worldgen.stamina")
	_check("swim config loaded", cfg is Dictionary and (cfg as Dictionary).has("swim_depth_m")
		and not (cfg as Dictionary).has("swim_stamina_per_sec")
		and bt_cfg is Dictionary and ((bt_cfg as Dictionary).get("entries", []) as Array).size() >= 3
		and st_cfg is Dictionary and (st_cfg as Dictionary).has("walk_per_sec"), "")
	_check("descend input action exists", InputMap.has_action("descend"), "")

	_main = Main3D.new()
	add_child(_main)
	for i in 10:
		await get_tree().process_frame
	_player = _main.player
	if _player == null:
		_check("player exists", false)
		return
	# 游泳为基础天赋：本回归赋予固定倍率
	_player.set_basic_talents({"swim": {"speed_mult": 0.6, "stamina_mult": 8.0}})

	# ① 进入深水 → 游泳（半人高阈值 0.9m）
	var water: Vector3 = _find_deep_water(_player.global_position, 1.2)
	if water == Vector3.ZERO:
		_check("deep water found", false)
		return
	_player.global_position = water
	_player.velocity = Vector3.ZERO
	for i in 30:
		await get_tree().physics_frame
	_check("deep water triggers swimming", _player.is_swimming,
		"depth=%.1f y=%.1f" % [_player._water_depth, _player.global_position.y])
	_check("swim pose applied", _player._model != null and _player._model._torso_mesh != null
		and _player._model._torso_mesh.rotation.x < -0.2,
		"torso=%.2f" % (_player._model._torso_mesh.rotation.x if _player._model != null and _player._model._torso_mesh != null else 0.0))
	_check("swim pose arms/body not overridden by hold IK", _player._model != null
		and _player._model.arm_right != null and _player._model.arm_right.rotation.x > 0.8
		and _player._model._model_root != null and _player._model._model_root.rotation.x < -0.5,
		"arm=%.2f root=%.2f" % [_player._model.arm_right.rotation.x if _player._model != null and _player._model.arm_right != null else 0.0,
			_player._model._model_root.rotation.x if _player._model != null and _player._model._model_root != null else 0.0])
	var float_y: float = _player.global_position.y
	_check("buoyancy keeps body near surface", float_y > TerrainWorld.SEA_LEVEL - 1.2,
		"y=%.2f" % float_y)

	# ② 空格上浮 / Alt 下沉
	Input.action_press("jump")
	for i in 20:
		await get_tree().physics_frame
	Input.action_release("jump")
	var up_y: float = _player.global_position.y
	_check("space ascends in water", up_y > float_y, "%.2f→%.2f" % [float_y, up_y])
	Input.action_press("descend")
	for i in 20:
		await get_tree().physics_frame
	Input.action_release("descend")
	var down_y: float = _player.global_position.y
	_check("alt dives in water", down_y < up_y, "%.2f→%.2f" % [up_y, down_y])

	# ③ 游泳体力消耗 > 走路
	_player.stamina = 100.0
	for i in 60:
		await get_tree().physics_frame
	var swim_stamina: float = _player.stamina
	var land: Vector3 = _find_land(_player.global_position)
	_player.global_position = land
	_player.velocity = Vector3.ZERO
	for i in 60:
		await get_tree().physics_frame
		if _player.is_on_floor():
			break
	for i in 10:
		await get_tree().physics_frame
	_check("land stops swimming", not _player.is_swimming, "depth=%.1f" % _player._water_depth)
	_player.stamina = 100.0
	Input.action_press("move_up")
	for i in 60:
		await get_tree().physics_frame
	Input.action_release("move_up")
	var walk_stamina: float = _player.stamina
	_check("swim drains more stamina than walking", swim_stamina < walk_stamina,
		"swim=%.1f walk=%.1f" % [swim_stamina, walk_stamina])

	# ④ Alt 在地面 = 下蹲（普通模式）
	var land2: Vector3 = _find_land(_player.global_position)
	_player.global_position = land2
	_player.velocity = Vector3.ZERO
	for i in 90:
		await get_tree().physics_frame
		if _player.is_on_floor():
			break
	var base_speed: float = _player.get_move_speed_multiplier()
	Input.action_press("descend")
	for i in 30:
		await get_tree().physics_frame
	_check("alt crouches on ground", _player.is_crouching, "floor=%s pos=%s" % [_player.is_on_floor(), str(_player.global_position)])
	var crouch_speed: float = _player.get_move_speed_multiplier()
	_check("crouch slows movement", crouch_speed < base_speed * 0.7,
		"%.2f vs %.2f" % [crouch_speed, base_speed])
	_check("crouch lowers model", _player._model != null and _player._model.scale.y < 0.95,
		"scale=%.2f" % (_player._model.scale.y if _player._model != null else 0.0))
	Input.action_release("descend")
	for i in 30:
		await get_tree().physics_frame
	_check("release alt stands up", not _player.is_crouching
		and _player._model.scale.y > 0.95, "scale=%.2f" % (_player._model.scale.y if _player._model != null else 0.0))

	# ⑤ 创意模式：空中 Alt 下降，落地后 Alt 下蹲
	_player.set_creative_mode(true)
	_player.global_position = land2 + Vector3(0, 6.0, 0)
	_player.velocity = Vector3.ZERO
	for i in 10:
		await get_tree().physics_frame
	var air_y: float = _player.global_position.y
	Input.action_press("descend")
	for i in 40:
		await get_tree().physics_frame
	var landed_y: float = _player.global_position.y
	_check("creative alt descends", landed_y < air_y, "%.2f→%.2f" % [air_y, landed_y])
	for i in 30:
		await get_tree().physics_frame
	Input.action_release("descend")
	_check("creative lands and crouches", _player.is_on_floor() and _player.is_crouching,
		"floor=%s crouch=%s" % [_player.is_on_floor(), _player.is_crouching])
	_player.set_creative_mode(false)
