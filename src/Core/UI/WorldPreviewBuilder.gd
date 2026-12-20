extends RefCounted
class_name WorldPreviewBuilder
## 世界创建分步预览图生成器：按阶段把真实地形高度/地表/区域/地域内容（城市/乡村/森林/单位）绘制到俯视预览图
## 使用与进游戏同一 TerrainWorld 高度/区域函数与 worldgen 配置（worldgen.terrain / worldgen.region_content / worldgen.population）

const RES: int = 256

var _tw: TerrainWorld = null
var _image: Image = null
var _seed: int = 0
var _bounds: Vector2i = Vector2i(512, 512)
var _heights: PackedFloat32Array = PackedFloat32Array()
var _region_cfg: Dictionary = {}
var _forest_cfg: Dictionary = {}
var _city_cfg: Dictionary = {}
var _village_cfg: Dictionary = {}


func setup(world_seed: int, world_bounds: Vector2i, terrain_types: Array = []) -> void:
	_seed = world_seed
	_bounds = world_bounds if world_bounds.x > 0 and world_bounds.y > 0 else Vector2i(1024, 1024)
	_tw = TerrainWorld.new()
	_tw.set_world_seed(world_seed)
	_tw.world_bounds = _bounds
	_tw.set_terrain_types(terrain_types)
	_tw.get_terrain_pipeline()
	_tw._load_palette()
	_image = Image.create(RES, RES, false, Image.FORMAT_RGBA8)
	_image.fill(Color(0.08, 0.22, 0.48))
	_heights.resize(RES * RES)
	var cfg_v = DataRegistry.get_data("worldgen", "worldgen.region_content")
	_region_cfg = cfg_v if cfg_v is Dictionary else {}
	var f_v = _region_cfg.get("forest", {})
	_forest_cfg = f_v if f_v is Dictionary else {}
	var c_v = _region_cfg.get("city", {})
	_city_cfg = c_v if c_v is Dictionary else {}
	var v_v = _region_cfg.get("village", {})
	_village_cfg = v_v if v_v is Dictionary else {}


func cleanup() -> void:
	if _tw != null and is_instance_valid(_tw):
		_tw.free()
	_tw = null


func get_image() -> Image:
	return _image


func _hash01(gx: int, gz: int, salt: int) -> float:
	var h: int = (gx * 73856093) ^ (gz * 19349663) ^ ((_seed + salt) * 83492791)
	h = h & 0x7FFFFFFF
	h = ((h ^ (h >> 13)) * 1274126177) & 0x7FFFFFFF
	h = h ^ (h >> 16)
	return float(h & 0xFFFFFF) / 16777216.0


func _world_to_px(wx: float, wz: float) -> Vector2i:
	return Vector2i(
		clampi(int(floor(wx / float(_bounds.x) * float(RES))), 0, RES - 1),
		clampi(int(floor(wz / float(_bounds.y) * float(RES))), 0, RES - 1))


func _dot(px: int, py: int, color: Color, radius: int = 0) -> void:
	for dy in range(-radius, radius + 1):
		for dx in range(-radius, radius + 1):
			var x: int = px + dx
			var y: int = py + dy
			if x >= 0 and y >= 0 and x < RES and y < RES:
				_image.set_pixel(x, y, color)


func _height_at_px(px: int, py: int) -> float:
	return _heights[py * RES + px]


func _land_at_px(px: int, py: int) -> bool:
	return _height_at_px(px, py) >= TerrainWorld.SEA_LEVEL


func build_terrain() -> Image:
	## 阶段①：地形高度/地表配色/水域
	for py in RES:
		var wz: float = (float(py) + 0.5) / float(RES) * float(_bounds.y)
		var iz: int = clampi(int(floor(wz)), 0, _bounds.y - 1)
		for px in RES:
			var wx: float = (float(px) + 0.5) / float(RES) * float(_bounds.x)
			var ix: int = clampi(int(floor(wx)), 0, _bounds.x - 1)
			var h: float = _tw.get_base_height(ix, iz)
			_heights[py * RES + px] = h
			var c: Color
			if h < TerrainWorld.SEA_LEVEL:
				var t: float = clampf(h / TerrainWorld.SEA_LEVEL, 0.0, 1.0)
				c = Color(0.07, 0.21, 0.46).lerp(Color(0.24, 0.52, 0.80), t)
			else:
				var idx: int = _tw.default_paint_at(wx, wz, h)
				c = _tw.get_paint_color(idx)
				var shade: float = 0.86 + 0.14 * clampf((h - TerrainWorld.SEA_LEVEL) / 7.0, 0.0, 1.0)
				c = Color(c.r * shade, c.g * shade, c.b * shade, 1.0)
				# 山脊/高地略提亮，低地略压暗，俯视更有层次
				if h > TerrainWorld.SEA_LEVEL + 5.0:
					c = c.lerp(Color(0.68, 0.64, 0.55), clampf((h - TerrainWorld.SEA_LEVEL - 5.0) / 5.0, 0.0, 0.35))
			_image.set_pixel(px, py, c)
	return _image


func build_regions() -> Image:
	## 阶段②：区域划分（城市/乡村/野外）
	for py in RES:
		var wz: float = (float(py) + 0.5) / float(RES) * float(_bounds.y)
		for px in RES:
			if not _land_at_px(px, py):
				continue
			var wx: float = (float(px) + 0.5) / float(RES) * float(_bounds.x)
			var reg: String = _tw.get_region_at(wx, wz)
			var c: Color = _image.get_pixel(px, py)
			if reg == "city":
				c = c.lerp(Color(0.68, 0.55, 0.42), 0.52)
			elif reg == "village":
				c = c.lerp(Color(0.72, 0.67, 0.32), 0.48)
			elif reg == "wild":
				c = c.lerp(Color(0.60, 0.72, 0.40), 0.10)
			var ft: String = _tw.get_terrain_feature_at(wx, wz)
			if not ft.is_empty():
				var ft_cfg: Dictionary = _tw.get_feature_type_config(ft)
				var rgb_v = ft_cfg.get("preview_color", null)
				if rgb_v is Array and (rgb_v as Array).size() >= 3:
					var fc: Color = Color(float((rgb_v as Array)[0]), float((rgb_v as Array)[1]), float((rgb_v as Array)[2]))
					c = c.lerp(fc, 0.44)
			_image.set_pixel(px, py, c)
	return _image


func build_city() -> Image:
	## 阶段③：城市建筑分布（配置密度/间距；浅色房屋点）
	if not bool(_city_cfg.get("enabled", true)):
		return _image
	var cell: float = maxf(float(_city_cfg.get("cell_size", 9.0)), 2.0)
	var density: float = clampf(float(_city_cfg.get("density", 0.55)), 0.0, 1.0)
	var span: float = maxf(cell, float(_bounds.x) / 110.0)
	var n: int = int(ceil(float(_bounds.x) / span))
	for gz in n:
		for gx in n:
			if _hash01(gx, gz, 6101) > density:
				continue
			var wx: float = (float(gx) + 0.5) * span
			var wz: float = (float(gz) + 0.5) * span
			if wx >= float(_bounds.x) or wz >= float(_bounds.y):
				continue
			var h: float = _tw.get_height(wx, wz)
			if h < TerrainWorld.SEA_LEVEL + 0.35 or _tw.get_region_at(wx, wz) != "city":
				continue
			var p: Vector2i = _world_to_px(wx, wz)
			_dot(p.x, p.y, Color(0.93, 0.85, 0.70), 1)
			_dot(p.x, p.y, Color(0.75, 0.52, 0.36), 0)
	return _image


func build_village() -> Image:
	## 阶段④：乡村农田与农舍（成片田块 + 作物点 + 少量农舍）
	if not bool(_village_cfg.get("enabled", true)):
		return _image
	var fcell: float = maxf(float(_village_cfg.get("field_cell_size", 13.0)), 4.0)
	var fdensity: float = clampf(float(_village_cfg.get("field_density", 0.42)), 0.0, 1.0)
	var span: float = maxf(fcell, float(_bounds.x) / 90.0)
	var n: int = int(ceil(float(_bounds.x) / span))
	for gz in n:
		for gx in n:
			if _hash01(gx, gz, 6203) > fdensity:
				continue
			var wx: float = (float(gx) + 0.5) * span
			var wz: float = (float(gz) + 0.5) * span
			if wx >= float(_bounds.x) or wz >= float(_bounds.y):
				continue
			var h: float = _tw.get_height(wx, wz)
			if h < TerrainWorld.SEA_LEVEL + 0.55 or _tw.get_region_at(wx, wz) != "village":
				continue
			var p: Vector2i = _world_to_px(wx, wz)
			# 农田土色块 + 作物黄绿点
			for dy in range(-1, 2):
				for dx in range(-1, 2):
					var x: int = p.x + dx
					var y: int = p.y + dy
					if x >= 0 and y >= 0 and x < RES and y < RES:
						_image.set_pixel(x, y, Color(0.56, 0.46, 0.27))
			_dot(p.x, p.y, Color(0.92, 0.84, 0.32), 0)
			_dot(p.x + 1, p.y, Color(0.78, 0.72, 0.25), 0)
	# 乡村建筑点
	var bcell: float = maxf(float(_village_cfg.get("building_cell_size", 18.0)), 4.0)
	var bchance: float = clampf(float(_village_cfg.get("building_chance", 0.42)), 0.0, 1.0)
	var bspan: float = maxf(bcell, float(_bounds.x) / 64.0)
	var bn: int = int(ceil(float(_bounds.x) / bspan))
	for gz in bn:
		for gx in bn:
			if _hash01(gx, gz, 6205) > bchance:
				continue
			var wx: float = (float(gx) + 0.5) * bspan
			var wz: float = (float(gz) + 0.5) * bspan
			if wx >= float(_bounds.x) or wz >= float(_bounds.y):
				continue
			var h: float = _tw.get_height(wx, wz)
			if h < TerrainWorld.SEA_LEVEL + 0.45 or _tw.get_region_at(wx, wz) != "village":
				continue
			var p: Vector2i = _world_to_px(wx, wz)
			_dot(p.x, p.y, Color(0.76, 0.36, 0.26), 0)
	return _image


func build_forest() -> Image:
	## 阶段⑤：森林分布（深绿林冠染色 + 密集树木点 + 林下植被点）
	if not bool(_forest_cfg.get("enabled", true)):
		return _image
	# 林冠染色
	for py in RES:
		var wz: float = (float(py) + 0.5) / float(RES) * float(_bounds.y)
		for px in RES:
			if not _land_at_px(px, py):
				continue
			var wx: float = (float(px) + 0.5) / float(RES) * float(_bounds.x)
			var f: float = _tw.get_forest_factor_at(wx, wz)
			if f <= 0.01:
				continue
			var c: Color = _image.get_pixel(px, py)
			c = c.lerp(Color(0.13, 0.34, 0.15), clampf(f * 0.62, 0.0, 0.7))
			_image.set_pixel(px, py, c)
	# 树木点（与运行时森林格点密度一致趋势）
	var cell: float = maxf(float(_forest_cfg.get("cell_size", 5.0)), 2.0)
	var density: float = clampf(float(_forest_cfg.get("density", 0.55)), 0.0, 1.0)
	var span: float = maxf(cell * 1.6, float(_bounds.x) / 95.0)
	var n: int = int(ceil(float(_bounds.x) / span))
	for gz in n:
		for gx in n:
			var wx: float = (float(gx) + 0.5) * span
			var wz: float = (float(gz) + 0.5) * span
			if wx >= float(_bounds.x) or wz >= float(_bounds.y):
				continue
			var f: float = _tw.get_forest_factor_at(wx, wz)
			if f <= 0.08:
				continue
			if _hash01(gx, gz, 6301) > density * f:
				continue
			var p: Vector2i = _world_to_px(wx, wz)
			_dot(p.x, p.y, Color(0.05, 0.22, 0.08), 1)
	return _image


func build_units() -> Image:
	## 阶段⑥：整图初始地表单位分布（按 worldgen.population.initial_surface 比例与阵营上限）
	var pop_v = DataRegistry.get_data("worldgen", "worldgen.population")
	if not (pop_v is Dictionary):
		return _image
	var init_v = (pop_v as Dictionary).get("initial_surface", {})
	if not (init_v is Dictionary) or not bool((init_v as Dictionary).get("enabled", false)):
		return _image
	var init_cfg: Dictionary = init_v
	var ratio: float = clampf(float(init_cfg.get("fill_ratio", 0.7)), 0.0, 1.0)
	var excluded_v = init_cfg.get("excluded_factions", [])
	var excluded: Array = excluded_v if excluded_v is Array else []
	var target: int = 0
	for f_v in DataRegistry.get_all("factions"):
		if not (f_v is Dictionary):
			continue
		var fid: String = str((f_v as Dictionary).get("id", ""))
		if fid.is_empty() or excluded.has(fid):
			continue
		var cap: int = int((f_v as Dictionary).get("unit_cap", 0))
		if cap <= 0:
			continue
		var cnt: int = mini(int(floor(float(cap) * ratio)), maxi(cap - 1, 0))
		target += maxi(cnt, 0)
	if target <= 0:
		return _image
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = _seed + int(init_cfg.get("seed_offset", 7919))
	var placed: int = 0
	var attempts: int = 0
	var max_attempts: int = target * 60
	while placed < target and attempts < max_attempts:
		attempts += 1
		var wx: float = rng.randf_range(0.0, float(_bounds.x))
		var wz: float = rng.randf_range(0.0, float(_bounds.y))
		if _tw.get_height(wx, wz) < TerrainWorld.SEA_LEVEL + 0.4:
			continue
		if _tw.get_region_at(wx, wz) == "ocean":
			continue
		var p: Vector2i = _world_to_px(wx, wz)
		_dot(p.x, p.y, Color(0.96, 0.40, 0.18), 1)
		_dot(p.x, p.y, Color(1.0, 0.86, 0.35), 0)
		placed += 1
	return _image
