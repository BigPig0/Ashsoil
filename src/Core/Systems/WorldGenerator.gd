extends Node
class_name WorldGenerator
## 世界生成器
## 根据配置生成地形、资源、生物群系

# ============================================================
# Signals
# ============================================================
signal generation_progress(percent: float, stage: String)
signal generation_complete

# ============================================================
# State
# ============================================================
var _seed: int = 0
var _world_size: Vector2 = Vector2(500, 500)
var _rng: RandomNumberGenerator

# ============================================================
# Public API
# ============================================================
func generate_world(config: Dictionary) -> Dictionary:
	## 生成世界数据，返回 { tiles: {}, spawn_point: Vector2, biomes: {} }
	_seed = config.get("seed", randi())
	_world_size = config.get("world_size", Vector2(500, 500))
	_rng = RandomNumberGenerator.new()
	_rng.seed = _seed

	var world_data := {}

	generation_progress.emit(0.0, "terrain")
	world_data["tiles"] = _generate_terrain()

	generation_progress.emit(0.3, "biomes")
	world_data["biomes"] = _generate_biomes()

	generation_progress.emit(0.5, "resources")
	world_data["resources"] = _generate_resources(world_data["biomes"])

	generation_progress.emit(0.7, "spawn")
	world_data["spawn_point"] = _find_spawn_point(world_data["tiles"])

	generation_progress.emit(0.9, "finalize")
	world_data["seed"] = _seed
	world_data["size"] = _world_size
	world_data["death_rule"] = config.get("death_rule", "hotbar")
	world_data["day_duration"] = config.get("day_duration", 600.0)
	world_data["night_duration"] = config.get("night_duration", 300.0)

	generation_progress.emit(1.0, "complete")
	generation_complete.emit()
	return world_data

# ============================================================
# Terrain Generation
# ============================================================
var _terrain_noise_table: Array = []  # [{ type, min, max }] 按 layer 排序，生成时查表

func _build_terrain_noise_table() -> void:
	## 从 DataRegistry 读取所有启用地形的 noise_range，构建噪声→类型查找表
	## 按 layer 升序排列，遍历时第一个匹配的区间决定 tile 类型
	_terrain_noise_table.clear()
	for terrain in DataRegistry.get_enabled_terrains():
		var ttype: String = String(terrain.get("id", "")).substr("terrain.".length())  # "terrain.grass" → "grass"
		if ttype.is_empty():
			continue
		var nr = terrain.get("noise_range", null)
		if not (nr is Array) or nr.size() < 2:
			continue
		_terrain_noise_table.append({
			"type": ttype,
			"min": float(nr[0]),
			"max": float(nr[1])
		})
	# 按 min 升序排序（小值优先匹配）
	_terrain_noise_table.sort_custom(func(a, b): return a["min"] < b["min"])

func _generate_terrain() -> Dictionary:
	## 使用简单的噪声生成地形
	## tile 类型由 DataRegistry 中启用地形的 noise_range 字段决定（数据驱动）
	if _terrain_noise_table.is_empty():
		_build_terrain_noise_table()
	var tiles := {}
	var noise := FastNoiseLite.new()
	noise.seed = _seed
	noise.frequency = 0.01

	for x in range(int(_world_size.x)):
		for y in range(int(_world_size.y)):
			var noise_val := noise.get_noise_2d(x, y)
			var tile_type := _noise_to_tile(noise_val)
			tiles[Vector2(x, y)] = {
				"type": tile_type,
				"layer": 0
			}
	return tiles

func _noise_to_tile(noise_val: float) -> String:
	## 按 noise_range 查表返回 tile 类型（数据驱动）
	## _terrain_noise_table 已按 min 升序排列，取第一个匹配区间
	## 未匹配任何区间时返回 ""（空 tile，会被视为空白）
	for entry in _terrain_noise_table:
		if noise_val >= float(entry["min"]) and noise_val < float(entry["max"]):
			return String(entry["type"])
	# 噪声值正好等于最大值时，回退到最后一个区间
	if not _terrain_noise_table.is_empty():
		return String(_terrain_noise_table[-1]["type"])
	return ""

# ============================================================
# Biome Generation
# ============================================================
func _generate_biomes() -> Dictionary:
	## 根据噪声和规则生成生物群系
	var biomes := {}
	var noise := FastNoiseLite.new()
	noise.seed = _seed + 1000
	noise.frequency = 0.005

	# 加载群系数据
	var biome_data: Array = DataRegistry.get_all("biomes")

	for x in range(int(_world_size.x)):
		for y in range(int(_world_size.y)):
			var noise_val := noise.get_noise_2d(x, y)
			var biome := _select_biome(noise_val, x, y, biome_data)
			if biome != "":
				biomes[Vector2(x, y)] = biome

	return biomes

func _select_biome(noise_val: float, x: int, y: int, biome_data: Array) -> String:
	# 简单规则：中心区域为森林，边缘为沙漠/冻原
	var center_x := _world_size.x / 2.0
	var center_y := _world_size.y / 2.0
	var dist_from_center := Vector2(x, y).distance_to(Vector2(center_x, center_y))
	var max_dist := Vector2(0, 0).distance_to(Vector2(center_x, center_y))

	if dist_from_center < max_dist * 0.3:
		return "forest"
	elif dist_from_center < max_dist * 0.6:
		if noise_val > 0.2:
			return "forest"
		elif noise_val > -0.2:
			return "plains"
		else:
			return "swamp"
	else:
		if noise_val > 0:
			return "desert"
		else:
			return "tundra"

# ============================================================
# Resource Generation
# ============================================================
func _generate_resources(biomes: Dictionary) -> Dictionary:
	## 根据群系和深度生成资源（树木、石头、矿石）
	var resources := {}
	var noise := FastNoiseLite.new()
	noise.seed = _seed + 2000
	noise.frequency = 0.1

	for x in range(int(_world_size.x)):
		for y in range(int(_world_size.y)):
			var pos := Vector2(x, y)
			var biome: String = biomes.get(pos, "plains")
			var noise_val := noise.get_noise_2d(x, y)

			# 地表层资源（树木、石头）
			if noise_val > 0.6:
				var resource := _select_surface_resource(biome)
				if resource != "":
					resources[pos] = {"type": resource, "layer": 2}

			# 地下层资源（矿石）
			if noise_val > 0.7:
				for depth in range(-1, -9, -1):
					var ore := _select_ore(depth, noise_val)
					if ore != "":
						var underground_pos := Vector2(x, y)  # 简化：同xy，不同层
						resources[underground_pos] = {"type": ore, "layer": depth}
						break

	return resources

func _select_surface_resource(biome: String) -> String:
	match biome:
		"forest": return "tree" if randf() > 0.3 else "stone"
		"desert": return "stone" if randf() > 0.7 else "tree"
		"tundra": return "stone" if randf() > 0.5 else ""
		"swamp": return "tree" if randf() > 0.5 else ""
		_: return "tree" if randf() > 0.5 else "stone"

func _select_ore(depth: int, noise_val: float) -> String:
	var abs_depth: int = abs(depth)
	if abs_depth <= 4 and noise_val > 0.75:
		return "coal"
	elif abs_depth <= 5 and abs_depth >= 2 and noise_val > 0.8:
		return "iron"
	elif abs_depth <= 8 and abs_depth >= 4 and noise_val > 0.85:
		return "adamantite"
	return ""

# ============================================================
# Spawn Point
# ============================================================
func _find_spawn_point(tiles: Dictionary) -> Vector2:
	## 找到合适的地面作为出生点（中心区域，非水域）
	var center_x := int(_world_size.x / 2)
	var center_y := int(_world_size.y / 2)

	for radius in range(20):
		for dx in range(-radius, radius + 1):
			for dy in range(-radius, radius + 1):
				var pos := Vector2(center_x + dx, center_y + dy)
				if tiles.has(pos) and tiles[pos].get("type") == "grass":
					return pos
	return Vector2(center_x, center_y)  # 回退到中心
