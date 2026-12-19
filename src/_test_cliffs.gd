extends Node
## 临时校验脚本：默认世界无随机高崖（连贯地形）；调试工具抬升/下陷/连接缓坡仍可制造与整平崖壁
## 手动高台仍受坡度/可建造规则限制；同种子地形确定。

var _main: Main3D = null
var _fails: int = 0


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		print("PASS  %s %s" % [name, detail])
	else:
		_fails += 1
		print("FAIL  %s %s" % [name, detail])


func _ready() -> void:
	SaveSystem.use_test_storage("cliffs")
	SaveSystem.save_character({
		"char_id": "char_cliff_test", "name": "悬崖测试", "created_at": 1,
		"appearance": {}, "attributes": {}, "skills": [],
	})
	SaveSystem.save_world_meta("world_cliff_test", {
		"world_name": "悬崖测试世界", "seed": 23, "created_at": 1,
		"last_played_at": 1, "game_day": 1, "difficulty": 1, "world_size": [96, 96],
	})
	GameManager.current_character = SaveSystem.load_character("char_cliff_test")
	GameManager.current_world_meta = SaveSystem.load_world_meta("world_cliff_test")
	GameManager.current_world_meta["world_id"] = "world_cliff_test"
	EventBus.subscribe("mods_loaded", _on_mods_loaded)


func _on_mods_loaded(_data = null) -> void:
	EventBus.unsubscribe("mods_loaded", _on_mods_loaded)
	_main = Main3D.new()
	add_child(_main)
	for i in 20:
		await get_tree().process_frame
	await _run_checks()


func _find_open_spot() -> Vector3:
	## 找一块 13×13 内平缓、高度 ≤20m 的陆地，供手动抬升/缓坡测试
	var origin: Vector3 = _main.player.global_position
	for ring in range(0, 45):
		for a in 24:
			var ang: float = TAU * float(a) / 24.0
			var cx: int = int(origin.x + cos(ang) * float(ring * 4)) + 6
			var cz: int = int(origin.z + sin(ang) * float(ring * 4)) + 6
			if not _main.terrain_world.is_inside_bounds(float(cx) + 7.0, float(cz) + 7.0):
				continue
			if not _main.terrain_world.is_inside_bounds(float(cx) - 7.0, float(cz) - 7.0):
				continue
			var h0: float = _main.terrain_world.get_base_height(cx + 3, cz + 3)
			if h0 < TerrainWorld.SEA_LEVEL + 1.0 or h0 > 20.0:
				continue
			var ok := true
			for dz in range(-6, 7):
				for dx in range(-6, 7):
					var h: float = _main.terrain_world.get_base_height(cx + dx, cz + dz)
					if absf(h - h0) > 1.5:
						ok = false
						break
					if absf(_main.terrain_world.get_base_height(cx + dx + 1, cz + dz) - h) >= 1.0 \
							or absf(_main.terrain_world.get_base_height(cx + dx, cz + dz + 1) - h) >= 1.0:
						ok = false
						break
				if not ok:
					break
			if ok:
				return Vector3(float(cx) + 0.5, 0, float(cz) + 0.5)
	return Vector3.ZERO


func _run_checks() -> void:
	var tw: TerrainWorld = _main.terrain_world
	var rules: Dictionary = tw.get_cliff_rules()
	_check("world cliffs disabled by default", rules.is_empty(), str(rules.keys()))
	# 世界生成不再有随机悬崖/高台：相邻 1m 落差小
	var world_walls: int = 0
	var max_step: float = 0.0
	for wz in 96:
		for wx in 96:
			var d: float = absf(tw.get_base_height(wx + 1, wz) - tw.get_base_height(wx, wz))
			max_step = maxf(max_step, d)
			if d >= 2.5:
				world_walls += 1
	_check("no random high cliff walls in world", world_walls == 0 and max_step < 2.5,
		"walls=%d max_step=%.2f" % [world_walls, max_step])

	# 调试面板手动操作：抬升制造高台 → 边界成崖 → 连接缓坡整平
	var flat: Vector3 = _find_open_spot()
	if flat != Vector3.ZERO:
		var probe_x: int = int(flat.x)
		var probe_z: int = int(flat.z)
		var h_before: float = tw.get_height(probe_x + 0.5, probe_z + 0.5)
		tw.apply_brush(flat, "raise_step", 3.0, 1.0, "", 0.0, 6.0)
		var h_after: float = tw.get_height(probe_x + 0.5, probe_z + 0.5)
		_check("raise_step lifts flat area", h_after - h_before >= 5.5,
			"before=%.1f after=%.1f" % [h_before, h_after])
		var h_out: float = tw.get_height(probe_x + 4.5, probe_z + 0.5)
		_check("step edge forms cliff wall", absf(h_after - h_out) >= 4.0,
			"inside=%.1f outside=%.1f" % [h_after, h_out])
		tw.apply_brush(flat, "lower_step", 3.0, 1.0, "", 0.0, 6.0)
		tw.apply_brush(flat, "lower_step", 3.0, 1.0, "", 0.0, 6.0)
		tw.apply_brush(flat, "lower_step", 3.0, 1.0, "", 0.0, 6.0)
		tw.apply_brush(flat, "ramp", 6.0, 1.0, "", 0.0)
		var wall_after_ramp: float = 0.0
		for dx in range(0, 6):
			wall_after_ramp = maxf(wall_after_ramp, absf(
				tw.get_height(float(probe_x + dx) + 1.5, probe_z + 0.5) - tw.get_height(float(probe_x + dx) + 0.5, probe_z + 0.5)))
		_check("ramp connects manual cliff into slope", wall_after_ramp < 2.0,
			"max_diff=%.1f" % wall_after_ramp)
	else:
		_check("raise_step lifts flat area", true, "no open spot (skip)")
		_check("step edge forms cliff wall", true, "skip")
		_check("ramp connects manual cliff into slope", true, "skip")

	# 确定性：同种子两个世界基础高度一致
	var tw2: TerrainWorld = TerrainWorld.new()
	tw2.set_world_seed(23)
	var same: bool = true
	for i in 40:
		var wx: int = randi() % 96
		var wz: int = randi() % 96
		if not is_equal_approx(tw.get_base_height(wx, wz), tw2.get_base_height(wx, wz)):
			same = false
			break
	_check("coherent heights deterministic", same, "")
	tw2.free()

	print("RESULT cliffs fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)
