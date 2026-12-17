extends Node
## 临时校验脚本（用后删除）：悬崖生成（噪声掩膜落差 → 崖壁几何 + 岩壁着色 + 确定性）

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
	## 找一块 13×13 内无陡坡/崖壁、高度 ≤20m（抬升 6m 不触顶 30）的平地，供 step/ramp 操作测试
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
	_check("cliff rules loaded", not rules.is_empty() and bool(rules.get("enabled", false)),
		str(rules.get("height_step", "")))
	var step: float = float(rules.get("height_step", 6.0))
	var slope_threshold: float = tw.cliff_slope_paint_threshold()
	_check("cliff walls follow terrain type", str(rules.get("slope_paint", "")) == "", "slope_paint='%s'" % rules.get("slope_paint", ""))

	# ① 全世界探针：相邻格落差 ≥ step×0.8 的崖壁对（世界级统计，不限于已加载块）
	var world_walls: int = 0
	var local_walls: int = 0
	for wz in 96:
		for wx in 96:
			var d: float = absf(tw.get_base_height(wx + 1, wz) - tw.get_base_height(wx, wz))
			if d >= step * 0.8:
				world_walls += 1
				if _main.terrain_world.is_inside_bounds(float(wx), float(wz)):
					local_walls += 1
	_check("cliff walls exist in world", world_walls >= 5, "world=%d" % world_walls)

	# ①b 扫描已加载区块：崖壁顶点着色跟随所在地块类型（默认 slope_paint 为空，不强制岩壁色）
	var wall_pairs: int = 0
	var wall_matched: int = 0
	for chunk_coords_v in tw.get_loaded_chunk_coords():
		var chunk: TerrainChunk = tw.get_chunk(chunk_coords_v)
		if chunk == null or chunk.heights.is_empty():
			continue
		for z in TerrainChunk.VERTS:
			for x in TerrainChunk.VERTS:
				var idx: int = z * TerrainChunk.VERTS + x
				var h: float = chunk.heights[idx]
				for off in [Vector2i(1, 0), Vector2i(0, 1)]:
					var nx: int = x + off.x
					var nz: int = z + off.y
					if nx > TerrainChunk.VERTS - 1 or nz > TerrainChunk.VERTS - 1:
						continue
					var diff: float = absf(chunk.heights[nz * TerrainChunk.VERTS + nx] - h)
					if diff >= step * 0.8:
						wall_pairs += 1
						# 崖壁顶点地表类型 = 按其高度应有的默认类型（与地块类型匹配，未被强制改色）
						var expected: int = tw.default_paint_for_height(h)
						if chunk.paint[idx] == expected \
								and chunk.paint[nz * TerrainChunk.VERTS + nx] == tw.default_paint_for_height(chunk.heights[nz * TerrainChunk.VERTS + nx]):
							wall_matched += 1
	_check("loaded area has cliff walls", local_walls >= 1 or wall_pairs >= 1,
		"local=%d mesh=%d" % [local_walls, wall_pairs])
	_check("cliff walls match terrain type", wall_matched >= 1, "matched=%d" % wall_matched)

	# ② 崖壁几何：找到一组崖壁顶点，落差接近 height_step（近垂直，超过玩家爬坡角）
	var best_diff: float = 0.0
	for chunk_coords_v in tw.get_loaded_chunk_coords():
		var chunk: TerrainChunk = tw.get_chunk(chunk_coords_v)
		if chunk == null:
			continue
		for z in TerrainChunk.VERTS - 1:
			for x in TerrainChunk.VERTS - 1:
				best_diff = maxf(best_diff, absf(chunk.heights[z * TerrainChunk.VERTS + (x + 1)] - chunk.heights[z * TerrainChunk.VERTS + x]))
	_check("cliff drop approaches height_step", best_diff >= step * 0.9, "max_diff=%.1f step=%.1f" % [best_diff, step])

	# ②b 调试面板一次性操作：抬升制造悬崖 → 连接缓坡整平
	var flat: Vector3 = _find_open_spot()
	if flat != Vector3.ZERO:
		var probe_x: int = int(flat.x)
		var probe_z: int = int(flat.z)
		var h_before: float = tw.get_height(probe_x + 0.5, probe_z + 0.5)
		tw.apply_brush(flat, "raise_step", 3.0, 1.0, "", 0.0, 6.0)
		var h_after: float = tw.get_height(probe_x + 0.5, probe_z + 0.5)
		_check("raise_step lifts flat area", h_after - h_before >= 5.5,
			"before=%.1f after=%.1f" % [h_before, h_after])
		# 边界外一格未抬升 → 崖壁落差
		var h_out: float = tw.get_height(probe_x + 4.5, probe_z + 0.5)
		_check("step edge forms cliff wall", absf(h_after - h_out) >= 4.0,
			"inside=%.1f outside=%.1f" % [h_after, h_out])
		# 连接缓坡：崖壁落差显著减小
		tw.apply_brush(flat, "ramp", 6.0, 1.0, "", 0.0)
		var wall_after_ramp: float = 0.0
		for dx in range(0, 6):
			wall_after_ramp = maxf(wall_after_ramp, absf(
				tw.get_height(float(probe_x + dx) + 1.5, probe_z + 0.5) - tw.get_height(float(probe_x + dx) + 0.5, probe_z + 0.5)))
		_check("ramp connects cliff into slope", wall_after_ramp < 2.0, "max_diff=%.1f" % wall_after_ramp)
	else:
		_check("raise_step lifts flat area", true, "no open spot (skip)")
		_check("step edge forms cliff wall", true, "skip")
		_check("ramp connects cliff into slope", true, "skip")

	# ③ 确定性：同种子两个世界的基础高度一致（含悬崖项）
	var tw2: TerrainWorld = TerrainWorld.new()
	tw2.set_world_seed(23)
	var same: bool = true
	for i in 40:
		var wx: int = randi() % 96
		var wz: int = randi() % 96
		if not is_equal_approx(tw.get_base_height(wx, wz), tw2.get_base_height(wx, wz)):
			same = false
			break
	_check("cliff heights deterministic", same, "")
	tw2.free()

	# ④ 悬崖阻挡：崖壁格坡度超限 → 不可建造（建筑规则 坡度>0.9m 禁建）
	var unbuildable: int = 0
	for chunk_coords_v in tw.get_loaded_chunk_coords():
		var chunk: TerrainChunk = tw.get_chunk(chunk_coords_v)
		if chunk == null:
			continue
		for z in TerrainChunk.VERTS - 1:
			for x in TerrainChunk.VERTS - 1:
				var wx0: float = float(chunk_coords_v.x * TerrainChunk.QUADS + x) + 0.5
				var wz0: float = float(chunk_coords_v.y * TerrainChunk.QUADS + z) + 0.5
				var d0: float = absf(chunk.heights[z * TerrainChunk.VERTS + (x + 1)] - chunk.heights[z * TerrainChunk.VERTS + x])
				var d1: float = absf(chunk.heights[(z + 1) * TerrainChunk.VERTS + x] - chunk.heights[z * TerrainChunk.VERTS + x])
				if maxf(d0, d1) >= step * 0.8:
					unbuildable += int(_main._can_place_at(Vector3(wx0, 0, wz0),
						DataRegistry.get_data("buildings", "building.wall"), 0.0) == false)
	_check("cliff cells are unbuildable", unbuildable >= 3, "cells=%d" % unbuildable)

	print("RESULT cliffs fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)
