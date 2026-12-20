extends Node3D
class_name TerrainWorld
## 高度场地形世界管理器（策划 ⚡.3 / ⚡.5）
##
## 职责：
## ① 基础高度函数：FastNoiseLite（同种子同世界），水下洼地 + 起伏丘陵
## ② Chunk 流式加载：只加载玩家周围 Chunk，超出视距卸载；每帧预算
## ③ 高度查询：优先读已加载区块的实时高度（含编辑），未加载回退基础函数
## ④ 地形笔刷：抬升/下压/平滑/涂刷（魔兽编辑器式改造，作用于顶点，非方块）
## ⑤ 地形射线：物理空间 intersect_ray（命中地形三角网格）

const CHUNK_SIZE: int = 32			# 区块边长（米）
const SEA_LEVEL: float = 8.0		# 海平面（米）
const LOAD_RADIUS: int = 4
const UNLOAD_RADIUS: int = LOAD_RADIUS + 1
const MESH_BUDGET_PER_FRAME: int = 2
const BRUSH_RATE: float = 2.5		# 抬升/下压中心速率（米/秒，乘强度）
const EXPLORE_CELL: float = 8.0		# 战争迷雾探索格边长（米）
const EXPLORE_RADIUS: float = 44.0	# 玩家探索揭示半径（米）

signal terrain_edited(world_pos: Vector3, mode: String)
signal terrain_region_edited(center: Vector3, radius_m: float, mode: String)

var world_seed: int = 12345
var render_radius: int = LOAD_RADIUS
## 世界边界（创建世界表单的 world_size，米：1 tile = 1 m）；0 = 无边界
var world_bounds: Vector2i = Vector2i.ZERO

## 地表类型调色板（索引与 core/data/terrains 对应，颜色取自 terrains JSON）
const PAINT_TYPES: Array[String] = ["grass", "dirt", "sand", "stone", "mud", "swamp"]

var _chunks: Dictionary = {}
var _edited_chunks: Dictionary = {}		## 编辑过的区块数据（Vector2i → {heights, paint}），卸载不丢，供存档
var _noise: FastNoiseLite = FastNoiseLite.new()
var _paint_colors: PackedColorArray = PackedColorArray()
var _paint_defaults: Dictionary = {}		# 地表类型索引 → 配色
var _mesh_task_queue: Array[Vector2i] = []
var _follow_target: Node3D = null
## 战争迷雾：已探索格（Vector2i 格坐标 → true）；世界级持久化，与角色无关
var _explored_cells: Dictionary = {}
## 地图网格（1m 格子属性：湿度/保水度/污染度/肥力）；Main3D 创建后注入，供状态着色与地形演化
var map_grid: MapGrid = null
## 单元格温度系统（Main3D 注入；TerrainWorld 提供便捷转发查询）
var cell_temperature = null
## 地形演化规则（worldgen.terrain.rules，懒加载缓存）
var _terrain_rules: Dictionary = {}
var _terrain_rules_loaded: bool = false
## 分阶段世界生成管线（worldgen.terrain 数据驱动：宏观形态→地貌→海平面→区域；细节丘陵沿用 _noise）
var _continent_noise: FastNoiseLite = null
var _island_noise: FastNoiseLite = null
var _mountain_noise: FastNoiseLite = null
var _district_noise: FastNoiseLite = null
var _climate_noise: FastNoiseLite = null
var _terrain_pipeline: Dictionary = {}
var _terrain_pipeline_loaded: bool = false
## 世界创建时选择的地形类型（multiselect：mountains/rainforest/desert/coast/island/archipelago）
var terrain_types: Array[String] = []
var _feature_regions: Array[Dictionary] = []		## 保证存在的强制地形区域（确定性：种子+边界+已选类型）
var _feature_regions_built: bool = false
var _feature_cfg: Dictionary = {}
var _feature_type_cfg: Dictionary = {}
## 演化批量写 paint 挂起的区块（flush_paint_edits 统一重建）
var _pending_paint: Dictionary = {}
## 未加载区块的批量涂刷（道路等）：chunk_coords → {local_index: paint_type}，创建区块时应用
var _deferred_paint: Dictionary = {}
## 基础高度缓存（世界种子/地形管线不变时可靠；大幅加速全图扫描/区块/散布/高度查询）
var _base_height_cache: Dictionary = {}
var _dirty_chunks: Dictionary = {}			## 状态着色等标脏区块队列（每帧限额重建）
var _last_center_chunk: Vector2i = Vector2i(2147483647, 2147483647)
const BASE_HEIGHT_CACHE_MAX: int = 160000
const MESH_CHUNK_BUDGET_USEC: int = 3500	## 每帧区块生成/重建时间预算（微秒）
const MESH_CHUNK_MAX_PER_FRAME: int = 3


# ---------- 世界边界 ----------

func has_bounds() -> bool:
	return world_bounds.x > 0 and world_bounds.y > 0


func is_inside_bounds(wx: float, wz: float) -> bool:
	## 世界边界内判定（无边界世界恒为 true）
	if not has_bounds():
		return true
	return wx >= 0.0 and wz >= 0.0 and wx < float(world_bounds.x) and wz < float(world_bounds.y)


func clamp_to_bounds(pos: Vector3, margin: float = 1.0) -> Vector3:
	## 将平面坐标钳制在世界边界内（保留 y）；无边界原样返回
	if not has_bounds():
		return pos
	var m: float = minf(margin, minf(world_bounds.x, world_bounds.y) * 0.5)
	var out: Vector3 = pos
	out.x = clampf(out.x, m, float(world_bounds.x) - m)
	out.z = clampf(out.z, m, float(world_bounds.y) - m)
	return out


func get_max_chunk_coords() -> Vector2i:
	## 世界边界内的最大区块坐标；无边界返回极大值
	if not has_bounds():
		return Vector2i(99999, 99999)
	return Vector2i(
		int(ceil(float(world_bounds.x) / CHUNK_SIZE)) - 1,
		int(ceil(float(world_bounds.y) / CHUNK_SIZE)) - 1
	)


func get_world_rect() -> Rect2:
	## 世界平面范围（x/z）；无边界时返回以原点为中心的 600×600（调用方按玩家调整）
	if has_bounds():
		return Rect2(Vector2.ZERO, Vector2(world_bounds.x, world_bounds.y))
	return Rect2(Vector2(-300, -300), Vector2(600, 600))


# ---------- 战争迷雾（探索记录） ----------

func reveal_around(pos: Vector3, radius: float = EXPLORE_RADIUS) -> bool:
	## 揭示玩家周围探索格；返回是否有新格（用于触发地图刷新）
	var changed: bool = false
	var min_cx: int = int(floor((pos.x - radius) / EXPLORE_CELL))
	var max_cx: int = int(floor((pos.x + radius) / EXPLORE_CELL))
	var min_cz: int = int(floor((pos.z - radius) / EXPLORE_CELL))
	var max_cz: int = int(floor((pos.z + radius) / EXPLORE_CELL))
	for cz in range(min_cz, max_cz + 1):
		for cx in range(min_cx, max_cx + 1):
			var center_x: float = (float(cx) + 0.5) * EXPLORE_CELL
			var center_z: float = (float(cz) + 0.5) * EXPLORE_CELL
			if not is_inside_bounds(center_x, center_z):
				continue
			var key: Vector2i = Vector2i(cx, cz)
			if not _explored_cells.has(key):
				_explored_cells[key] = true
				changed = true
	return changed


func is_explored(wx: float, wz: float) -> bool:
	return _explored_cells.has(Vector2i(int(floor(wx / EXPLORE_CELL)), int(floor(wz / EXPLORE_CELL))))


func get_explored_snapshot() -> Dictionary:
	## 探索格序列化（[[cx, cz], ...]；世界级存档，跨会话/换角色保持）
	var cells: Array = []
	for key in _explored_cells.keys():
		cells.append([key.x, key.y])
	return {"cell_size": EXPLORE_CELL, "cells": cells}


func restore_explored_snapshot(data: Dictionary) -> void:
	_explored_cells.clear()
	if not (data is Dictionary):
		return
	var cells: Array = data.get("cells", [])
	for entry in cells:
		if entry is Array and entry.size() == 2:
			_explored_cells[Vector2i(int(entry[0]), int(entry[1]))] = true


func _ready() -> void:
	_setup_noise()
	_load_palette()
	if not DataRegistry.is_ready():
		EventBus.subscribe("mods_loaded", _on_mods_loaded)


func _exit_tree() -> void:
	if not DataRegistry.is_ready():
		EventBus.unsubscribe("mods_loaded", _on_mods_loaded)


func _on_mods_loaded(_data = null) -> void:
	_load_palette()


func _setup_noise() -> void:
	_noise.seed = world_seed
	_noise.noise_type = FastNoiseLite.TYPE_PERLIN
	_noise.frequency = 0.007
	_noise.fractal_octaves = 1


func set_world_seed(seed_value: int) -> void:
	world_seed = seed_value
	_base_height_cache.clear()
	_forest_noise = null
	_forest_cfg = {}
	_feature_regions.clear()
	_feature_regions_built = false
	_setup_noise()


func set_terrain_types(types: Array) -> void:
	## 设置创建世界时勾选的地形类型（去重保序）；重建强制区域与基础高度缓存
	var normalized: Array[String] = []
	for t_v in types:
		var tid: String = str(t_v)
		if not tid.is_empty() and not normalized.has(tid):
			normalized.append(tid)
	if normalized == terrain_types:
		return
	terrain_types = normalized
	_base_height_cache.clear()
	_feature_regions.clear()
	_feature_regions_built = false


func get_feature_type_defs() -> Array:
	## 可供世界创建界面选择的地形类型定义（worldgen.terrain.feature_regions.types，按 order 排序）
	var pipeline := get_terrain_pipeline()
	var fr_v = pipeline.get("feature_regions", {})
	if not (fr_v is Dictionary):
		return []
	var tv = (fr_v as Dictionary).get("types", [])
	if not (tv is Array):
		return []
	var defs: Array = []
	for d in (tv as Array):
		if d is Dictionary:
			defs.append((d as Dictionary).duplicate(true))
	defs.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a.get("order", 999.0)) < float(b.get("order", 999.0)))
	return defs


func get_feature_type_config(type_id: String) -> Dictionary:
	_ensure_feature_regions()
	return _feature_type_cfg.get(type_id, {})


func _ensure_feature_regions() -> void:
	## 依据已选 terrain_types 在确定性格子内放置至少一块对应区域（不依赖地形修改，避免递归）
	if _feature_regions_built:
		return
	_feature_regions_built = true
	_feature_regions.clear()
	_feature_type_cfg.clear()
	_feature_cfg = {}
	if terrain_types.is_empty():
		return
	var pipeline := get_terrain_pipeline()
	var fr_v = pipeline.get("feature_regions", {})
	if not (fr_v is Dictionary):
		return
	_feature_cfg = fr_v
	var cfg_types_v = _feature_cfg.get("types", [])
	if not (cfg_types_v is Array):
		return
	var cfg_by_id: Dictionary = {}
	for td_v in (cfg_types_v as Array):
		if td_v is Dictionary:
			var td: Dictionary = td_v
			var tid: String = str(td.get("id", ""))
			if not tid.is_empty():
				cfg_by_id[tid] = td.duplicate(true)
				_feature_type_cfg[tid] = cfg_by_id[tid]
	# 过滤未勾选类型并按配置 order 排序
	var selected: Array[Dictionary] = []
	for td2_v in (cfg_types_v as Array):
		if td2_v is Dictionary:
			var td2: Dictionary = td2_v
			var tid2: String = str(td2.get("id", ""))
			if terrain_types.has(tid2) and cfg_by_id.has(tid2):
				selected.append(cfg_by_id[tid2])
	if selected.is_empty():
		return
	selected.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a.get("order", 999.0)) < float(b.get("order", 999.0)))
	# 每种类型分配独立格子，区域内缩保证至少一块区域不与其它强制区域重叠
	var rect: Rect2 = _feature_world_rect()
	var count: int = selected.size()
	var cols: int = int(ceil(sqrt(float(count))))
	var rows: int = int(ceil(float(count) / float(cols)))
	var cell: Vector2 = Vector2(rect.size.x / float(cols), rect.size.y / float(rows))
	var margin_ratio: float = clampf(float(_feature_cfg.get("cell_margin_ratio", 0.12)), 0.0, 0.4)
	for i in selected.size():
		var td3: Dictionary = selected[i]
		var type_id: String = str(td3.get("id", ""))
		var rng: RandomNumberGenerator = RandomNumberGenerator.new()
		rng.seed = world_seed + int(_feature_cfg.get("seed_offset", 1907)) + (i + 1) * 7919 + int(td3.get("order", i)) * 131
		var cell_origin: Vector2 = rect.position + Vector2(float(i % cols) * cell.x, float(i / cols) * cell.y)
		var min_cell: float = minf(cell.x, cell.y)
		var desired: float = float(_feature_cfg.get("radius", 48.0))
		var radius: float = clampf(desired, 6.0, maxf(min_cell * 0.42, 6.0))
		var margin: float = maxf(min_cell * margin_ratio, 1.0)
		var lo: Vector2 = Vector2(margin, margin)
		var hi: Vector2 = Vector2(maxf(cell.x - margin, margin + 0.01), maxf(cell.y - margin, margin + 0.01))
		var local_center: Vector2 = Vector2(rng.randf_range(lo.x, hi.x), rng.randf_range(lo.y, hi.y))
		var center: Vector2 = cell_origin + local_center
		if has_bounds():
			center.x = clampf(center.x, minf(radius * 0.6, float(world_bounds.x) * 0.5), maxf(float(world_bounds.x) - radius * 0.6, float(world_bounds.x) * 0.5))
			center.y = clampf(center.y, minf(radius * 0.6, float(world_bounds.y) * 0.5), maxf(float(world_bounds.y) - radius * 0.6, float(world_bounds.y) * 0.5))
		var region: Dictionary = {
			"type": type_id,
			"center": center,
			"radius": radius,
			"sub_islands": [],
			"sea_dir": Vector2(cos(rng.randf() * TAU), sin(rng.randf() * TAU)),
		}
		var mode: String = str(td3.get("mode", "land"))
		if mode == "island":
			(region["sub_islands"] as Array).append(center)
		elif mode == "archipelago":
			var sub_n: int = clampi(int(td3.get("sub_island_count", 4)), 2, 8)
			var orbit: float = radius * clampf(float(td3.get("sub_island_orbit_ratio", 0.48)), 0.2, 0.7)
			var base_ang: float = rng.randf() * TAU
			(region["sub_islands"] as Array).append(center)
			var orbit_n: int = sub_n - 1
			for s_i in orbit_n:
				var ang: float = base_ang + TAU * float(s_i) / float(orbit_n)
				(region["sub_islands"] as Array).append(center + Vector2(cos(ang), sin(ang)) * orbit)
		_feature_regions.append(region)


func _feature_world_rect() -> Rect2:
	if has_bounds():
		return Rect2(Vector2.ZERO, Vector2(world_bounds.x, world_bounds.y))
	return Rect2(Vector2(-300, -300), Vector2(600, 600))


func get_terrain_feature_at(wx: float, wz: float) -> String:
	## 该点所属强制地形区域类型（未勾选/不在区域内 → 空字符串）
	_ensure_feature_regions()
	if _feature_regions.is_empty():
		return ""
	var p: Vector2 = Vector2(wx, wz)
	for region_v in _feature_regions:
		var region: Dictionary = region_v
		var c: Vector2 = region.get("center", Vector2.ZERO)
		var r: float = float(region.get("radius", 0.0))
		if p.distance_to(c) <= r:
			return str(region.get("type", ""))
	return ""


func has_feature_region(type_id: String) -> bool:
	_ensure_feature_regions()
	for region_v in _feature_regions:
		if str((region_v as Dictionary).get("type", "")) == type_id:
			return true
	return false


func get_feature_region_center(type_id: String) -> Vector2:
	_ensure_feature_regions()
	for region_v in _feature_regions:
		if str((region_v as Dictionary).get("type", "")) == type_id:
			return (region_v as Dictionary).get("center", Vector2.ZERO)
	return Vector2(-1, -1)


func _apply_feature_height(wx: float, wz: float, h: float) -> float:
	## 强制地形区域对基础高度的塑形（山体抬升 / 雨林沙漠陆地 / 海滨海陆过渡 / 岛屿与群岛）
	_ensure_feature_regions()
	if _feature_regions.is_empty():
		return h
	var p: Vector2 = Vector2(float(wx), float(wz))
	for region_v in _feature_regions:
		var region: Dictionary = region_v
		var c: Vector2 = region.get("center", Vector2.ZERO)
		var r: float = maxf(float(region.get("radius", 0.0)), 0.001)
		var d: float = p.distance_to(c)
		if d >= r:
			continue
		var tc: Dictionary = _feature_type_cfg.get(str(region.get("type", "")), {})
		if tc.is_empty():
			continue
		var influence: float = 1.0 - smoothstep(r * 0.68, r, d)
		if influence <= 0.0:
			continue
		match str(tc.get("mode", "land")):
			"mountain":
				var target: float = SEA_LEVEL + float(tc.get("height_above_sea", 11.5))
				var ridge: float = 1.0 - absf(_mountain_noise.get_noise_2d(float(wx), float(wz))) if _mountain_noise != null else 1.0
				target += ridge * float(tc.get("ridge_amplitude", 1.8))
				h = lerpf(h, maxf(h, target), influence)
			"coast":
				var dir: Vector2 = region.get("sea_dir", Vector2.RIGHT)
				if dir.length_squared() < 0.001:
					dir = Vector2.RIGHT
				var s: float = (p - c).dot(dir.normalized()) / r
				var coast_h: float = clampf(SEA_LEVEL + 0.9 - s * 3.2, SEA_LEVEL - 2.4, SEA_LEVEL + 4.0)
				h = lerpf(h, coast_h, influence)
			"island", "archipelago":
				var water_h: float = SEA_LEVEL - 2.2
				h = lerpf(h, water_h, influence)
				var subs: Array = region.get("sub_islands", [])
				var land_ratio: float = float(tc.get("island_radius_ratio", 0.42 if str(tc.get("mode", "")) == "island" else 0.2))
				var land_r: float = r * clampf(land_ratio, 0.08, 0.6)
				var best_bump: float = 0.0
				for sv in subs:
					if not (sv is Vector2):
						continue
					var sd: float = p.distance_to(sv as Vector2)
					var bump: float = 1.0 - smoothstep(land_r * 0.55, land_r * 1.25, sd)
					if bump > best_bump:
						best_bump = bump
				if best_bump > 0.0:
					var island_h: float = lerpf(SEA_LEVEL - 2.2, SEA_LEVEL + float(tc.get("height_above_sea", 2.2)), best_bump)
					h = maxf(h, island_h)
			_:
				var min_target: float = SEA_LEVEL + float(tc.get("min_height_above_sea", 2.0))
				if h < min_target:
					h = lerpf(h, min_target, influence)
	var pipeline := get_terrain_pipeline()
	return clampf(h, float(pipeline.get("height_min", 2.0)), float(pipeline.get("height_max", 30.0)))


# ---------- 悬崖生成（worldgen.cliffs 数据驱动：噪声掩膜落差 → 近垂直崖壁） ----------

var _cliff_noise: FastNoiseLite = null
var _cliff_rules_loaded: bool = false
var _cliff_rules: Dictionary = {}


func get_cliff_rules() -> Dictionary:
	## 悬崖生成规则（worldgen.cliffs；未配置或 enabled=false 时无悬崖）
	if _cliff_rules_loaded:
		return _cliff_rules
	_cliff_rules_loaded = true
	if DataRegistry.is_ready():
		var v = DataRegistry.get_data("worldgen", "worldgen.cliffs")
		if v is Dictionary and bool(v.get("enabled", true)):
			_cliff_rules = v
			_cliff_noise = FastNoiseLite.new()
			_cliff_noise.noise_type = FastNoiseLite.TYPE_PERLIN
			_cliff_noise.seed = world_seed + int(_cliff_rules.get("mask_seed_offset", 1337))
			_cliff_noise.frequency = float(_cliff_rules.get("mask_frequency", 0.018))
			_cliff_noise.fractal_octaves = 2
	return _cliff_rules


func cliff_slope_paint_threshold() -> float:
	## 顶点最大邻差超过该值（米/格）→ 崖壁着色为 slope_paint；<0 关闭着色
	var rules := get_cliff_rules()
	if rules.is_empty():
		return -1.0
	return float(rules.get("slope_paint_threshold", -1.0))


func cliff_slope_paint_name() -> String:
	## 崖壁强制地表类型（空串 = 跟随所在地块类型，不强制改色）
	return str(get_cliff_rules().get("slope_paint", ""))


func cliff_paint_index() -> int:
	return _paint_index(str(get_cliff_rules().get("slope_paint", "stone")))


func _load_palette() -> void:
	## 从 DataRegistry「terrains」取配色；缺失回退内置色
	_paint_colors.resize(PAINT_TYPES.size())
	for i in PAINT_TYPES.size():
		var type: String = PAINT_TYPES[i]
		var color: Color = Color(0.4, 0.6, 0.3)
		if DataRegistry.is_ready():
			var data: Dictionary = DataRegistry.get_terrain(type)
			var rgb: Array = data.get("color", [])
			if rgb.size() == 3:
				color = Color(float(rgb[0]) / 255.0, float(rgb[1]) / 255.0, float(rgb[2]) / 255.0)
		_paint_colors[i] = color


func get_temperature_cell(cell: Vector2i) -> float:
	if cell_temperature != null:
		return float(cell_temperature.get_temperature_cell(cell))
	if map_grid != null:
		return float(map_grid.get_temperature_cell(cell))
	return 0.0


func get_temperature_at(wx: float, wz: float) -> float:
	return get_temperature_cell(Vector2i(int(floor(wx)), int(floor(wz))))


func get_temperature(wx: float, wz: float) -> float:
	return get_temperature_at(wx, wz)


func is_water_frozen_at(wx: float, wz: float) -> bool:
	if cell_temperature != null:
		return bool(cell_temperature.is_water_frozen_at(wx, wz))
	return false


func is_water_frozen(wx: float, wz: float) -> bool:
	return is_water_frozen_at(wx, wz)


func get_water_state_at(wx: float, wz: float) -> String:
	if cell_temperature != null:
		return str(cell_temperature.get_water_state_at(wx, wz))
	return "land"


func get_walk_surface_height(wx: float, wz: float) -> float:
	## 可行走表面高度：结冰水面视作海平面高度的冰面，其余为地形高度
	if is_water_frozen_at(wx, wz):
		return SEA_LEVEL
	return get_height(wx, wz)


func get_walk_water_depth(wx: float, wz: float) -> float:
	## 可行走位置的水深：结冰水面为 0（冰面行走，不触发游泳/涉水）
	if is_water_frozen_at(wx, wz):
		return 0.0
	return maxf(SEA_LEVEL - get_height(wx, wz), 0.0)


# ---------- 基础高度与默认地表类型 ----------

func _height_key(wx: int, wz: int) -> int:
	return ((wx & 0xFFFFF) << 20) | (wz & 0xFFFFF)


func get_base_height(wx: int, wz: int) -> float:
	# 先加载管线配置（会配置 _noise 频率并清空缓存），避免首个缓存点用旧频率噪声
	var pipeline := get_terrain_pipeline()
	var key: int = _height_key(wx, wz)
	var cached_v = _base_height_cache.get(key, null)
	if cached_v != null:
		return float(cached_v)
	var n: float = _noise.get_noise_2d(wx, wz)
	var out_h: float = 8.0
	if pipeline.is_empty():
		# 无管线配置（worldgen.terrain 未启用）：回退旧单层噪声
		out_h = clampf(8.0 + n * 6.0, 2.0, 30.0)
	else:
		# ① 宏观形态：低频大陆噪声 → 大区域连贯高度（低增益避免频繁突变）
		var gain: float = float(pipeline.get("continent", {}).get("gain", 1.0)) if pipeline.get("continent", null) is Dictionary else 1.0
		var t: float = clampf(0.5 + _continent_noise.get_noise_2d(float(wx), float(wz)) * gain, 0.0, 1.0)
		var h: float = _shape_curve_h(t)
		# 群岛：外海带内的岛屿噪声抬升（露出海面）
		var isl_v = pipeline.get("islands", {})
		if isl_v is Dictionary:
			var isl: Dictionary = isl_v
			if t < float(isl.get("band_max", 0.34)):
				var iv: float = (_island_noise.get_noise_2d(float(wx), float(wz)) + 1.0) * 0.5
				var thr: float = float(isl.get("threshold", 0.62))
				if iv > thr:
					# 宽缓坡抬升：从海面以下 base_depth 平滑升到岛屿高度（smoothstep 起点斜率为 0，消除断崖海岸）
					var f_isl: float = smoothstep(thr, 1.0, iv)
					var base_floor: float = TerrainWorld.SEA_LEVEL - float(isl.get("base_depth", 2.5))
					h = maxf(h, lerpf(base_floor, float(isl.get("height", 10.6)), f_isl))
		# ② 细微起伏：丘陵只保留一点点局部起伏（小振幅 + 低八度）
		var hills_v = pipeline.get("hills", {})
		if hills_v is Dictionary:
			h += n * float((hills_v as Dictionary).get("amplitude", 0.55))
		# 山脉：低频、平滑抬升、少而低（不再生成大量高尖峰）
		var m_v = pipeline.get("mountains", {})
		if m_v is Dictionary and t >= float((m_v as Dictionary).get("band_min", 0.58)):
			var m: Dictionary = m_v
			var ridge: float = 1.0 - absf(_mountain_noise.get_noise_2d(float(wx), float(wz)))
			var mthr: float = float(m.get("threshold", 0.82))
			if ridge > mthr:
				h += smoothstep(mthr, 1.0, ridge) * float(m.get("amplitude", 1.8))
		# ④ 区域整平（城市/乡村，仅在陆地带；带内整平 + 宽边缘 smoothstep 渐变）
		var region_kind := "wild"
		var d_v = pipeline.get("districts", {})
		if d_v is Dictionary:
			var d_cfg: Dictionary = d_v
			if t >= float(d_cfg.get("band_min", 0.42)):
				var d_gain: float = float(d_cfg.get("gain", 1.0))
				var d: float = clampf(0.5 + _district_noise.get_noise_2d(float(wx), float(wz)) * d_gain, 0.0, 1.0)
				var edge: float = maxf(float(d_cfg.get("band_edge", 0.15)), 0.001)
				var best_influence: float = 0.0
				var best_target: float = 0.0
				for band_def in [[d_cfg.get("city_band", null), float(d_cfg.get("city_height", 9.5)), "city"],
						[d_cfg.get("village_band", null), float(d_cfg.get("village_height", 10.5)), "village"]]:
					var band = band_def[0]
					if not (band is Array) or (band as Array).size() < 2:
						continue
					var lo: float = float(band[0])
					var hi: float = float(band[1])
					var target: float = float(band_def[1])
					var influence: float = 0.0
					if d >= lo and d <= hi:
						influence = 1.0
						region_kind = str(band_def[2])
					elif d > lo - edge and d < lo:
						influence = smoothstep(0.0, 1.0, (d - (lo - edge)) / edge)
					elif d >= hi and d < hi + edge:
						influence = 1.0 - smoothstep(0.0, 1.0, (d - hi) / edge)
					if influence > best_influence:
						best_influence = influence
						best_target = target
				if best_influence > 0.0:
					# 海岸/海面附近不做区域整平（避免把海洋/海岸线强行抬成平台形成环岸断崖）：随高度平滑介入
					var coastal_gate: float = smoothstep(TerrainWorld.SEA_LEVEL - 0.5, TerrainWorld.SEA_LEVEL + 2.5, h)
					var flatten_infl: float = clampf(float(d_cfg.get("flatten_strength", 0.85))
						* best_influence * coastal_gate, 0.0, 1.0)
					h = lerpf(h, best_target, flatten_infl)
		# 强制地形区域（创建世界勾选的地形类型，保证至少一块对应区域存在）
		h = _apply_feature_height(float(wx), float(wz), h)
		# ③ 海平面：最终钳制
		h = clampf(h, float(pipeline.get("height_min", 2.0)), float(pipeline.get("height_max", 30.0)))
		# 悬崖（默认关闭；仅当 worldgen.cliffs enabled 时启用，MOD/调试可开）
		var rules := get_cliff_rules()
		if not rules.is_empty() and region_kind != "city" and region_kind != "village":
			var m2: float = absf(_cliff_noise.get_noise_2d(float(wx), float(wz)))
			if m2 > float(rules.get("mask_threshold", 0.6)) \
					and h >= float(rules.get("min_base_height", 0.0)) \
					and h <= float(rules.get("max_base_height", 30.0)):
				h = minf(h + float(rules.get("height_step", 6.0)), 30.0)
		out_h = h
	if _base_height_cache.size() < BASE_HEIGHT_CACHE_MAX:
		_base_height_cache[key] = out_h
	return out_h


func _shape_curve_h(t: float) -> float:
	## 海平面高度曲线（shape_curve 分段线性：t 0=深海 → 1=内陆高地）
	var curve_v = get_terrain_pipeline().get("shape_curve", null)
	if not (curve_v is Array) or (curve_v as Array).is_empty():
		return 8.0
	var curve: Array = curve_v
	if t <= float(curve[0].get("t", 0.0)):
		return float(curve[0].get("h", 8.0))
	for i in range(curve.size() - 1):
		var a: Dictionary = curve[i]
		var b: Dictionary = curve[i + 1]
		if t >= float(a.get("t", 0.0)) and t <= float(b.get("t", 0.0)):
			var f: float = (t - float(a.get("t", 0.0))) / maxf(float(b.get("t", 0.0)) - float(a.get("t", 0.0)), 0.0001)
			return lerpf(float(a.get("h", 8.0)), float(b.get("h", 8.0)), f)
	return float(curve[curve.size() - 1].get("h", 8.0))


func get_region_at(wx: float, wz: float) -> String:
	## 区域判定（世界生成 §④）：ocean / city / village / wild（确定性噪声，同种子一致）
	var pipeline := get_terrain_pipeline()
	if pipeline.is_empty():
		return "wild"
	var h := get_base_height(int(wx), int(wz))
	if h < TerrainWorld.SEA_LEVEL - 0.2:
		return "ocean"
	if not get_terrain_feature_at(wx, wz).is_empty():
		return "wild"
	var d_v = pipeline.get("districts", {})
	if d_v is Dictionary:
		var d_cfg: Dictionary = d_v
		# 与 get_base_height 的整平门控一致：大陆 t < band_min 不算区域（否则报告 village 但未整平/仍生成悬崖）
		var cont_v = pipeline.get("continent", {})
		var gain: float = float((cont_v as Dictionary).get("gain", 1.0)) if cont_v is Dictionary else 1.0
		var t: float = clampf(0.5 + _continent_noise.get_noise_2d(wx, wz) * gain, 0.0, 1.0)
		if t < float(d_cfg.get("band_min", 0.45)):
			return "wild"
		var d: float = clampf(0.5 + _district_noise.get_noise_2d(wx, wz) * float(d_cfg.get("gain", 1.0)), 0.0, 1.0)
		var city_band = d_cfg.get("city_band", null)
		if city_band is Array and (city_band as Array).size() >= 2 \
				and d >= float(city_band[0]) and d <= float(city_band[1]):
			return "city"
		var village_band = d_cfg.get("village_band", null)
		if village_band is Array and (village_band as Array).size() >= 2 \
				and d >= float(village_band[0]) and d <= float(village_band[1]):
			return "village"
	return "wild"


func get_terrain_pipeline() -> Dictionary:
	## 分阶段生成管线配置（worldgen.terrain；enabled=false 回退单层噪声）
	if _terrain_pipeline_loaded:
		return _terrain_pipeline
	_terrain_pipeline_loaded = true
	if DataRegistry.is_ready():
		var v = DataRegistry.get_data("worldgen", "worldgen.terrain")
		if v is Dictionary and bool(v.get("enabled", true)):
			_terrain_pipeline = v
			_continent_noise = FastNoiseLite.new()
			_continent_noise.noise_type = FastNoiseLite.TYPE_PERLIN
			_continent_noise.seed = world_seed + int(v.get("continent", {}).get("seed_offset", 401))
			_continent_noise.frequency = float(v.get("continent", {}).get("frequency", 0.004))
			_continent_noise.fractal_octaves = int(v.get("continent", {}).get("octaves", 3))
			_island_noise = FastNoiseLite.new()
			_island_noise.noise_type = FastNoiseLite.TYPE_PERLIN
			_island_noise.seed = world_seed + int(v.get("islands", {}).get("seed_offset", 577))
			_island_noise.frequency = float(v.get("islands", {}).get("frequency", 0.012))
			_mountain_noise = FastNoiseLite.new()
			_mountain_noise.noise_type = FastNoiseLite.TYPE_PERLIN
			_mountain_noise.seed = world_seed + int(v.get("mountains", {}).get("seed_offset", 613))
			_mountain_noise.frequency = float(v.get("mountains", {}).get("frequency", 0.010))
			_district_noise = FastNoiseLite.new()
			_district_noise.noise_type = FastNoiseLite.TYPE_PERLIN
			_district_noise.seed = world_seed + int(v.get("districts", {}).get("seed_offset", 821))
			_district_noise.frequency = float(v.get("districts", {}).get("frequency", 0.02))
			var cl_v = v.get("climate", null)
			if cl_v is Dictionary:
				_climate_noise = FastNoiseLite.new()
				_climate_noise.noise_type = FastNoiseLite.TYPE_PERLIN
				_climate_noise.seed = world_seed + int((cl_v as Dictionary).get("seed_offset", 977))
				_climate_noise.frequency = float((cl_v as Dictionary).get("frequency", 0.0035))
				_climate_noise.fractal_octaves = int((cl_v as Dictionary).get("octaves", 2))
			var hills_v = v.get("hills", null)
			if hills_v is Dictionary:
				_noise.frequency = float((hills_v as Dictionary).get("frequency", 0.007))
				_noise.fractal_octaves = int((hills_v as Dictionary).get("octaves", 1))
			_base_height_cache.clear()
	return _terrain_pipeline


func get_continent_t(wx: float, wz: float) -> float:
	## 宏观大陆噪声值（0=外海 → 1=内陆；与 get_base_height 同公式，供群岛判定）
	var pipeline := get_terrain_pipeline()
	if pipeline.is_empty() or _continent_noise == null:
		return 0.5
	var cont_v = pipeline.get("continent", null)
	var gain: float = float((cont_v as Dictionary).get("gain", 1.0)) if cont_v is Dictionary else 1.0
	return clampf(0.5 + _continent_noise.get_noise_2d(wx, wz) * gain, 0.0, 1.0)


func is_island_land(wx: float, wz: float) -> bool:
	## 小岛：位于外海群岛带（continent t < islands.band_max）或勾选的岛屿/群岛强制区域，且露出海面的陆地
	var pipeline := get_terrain_pipeline()
	if pipeline.is_empty():
		return false
	var ft: String = get_terrain_feature_at(wx, wz)
	if ft == "island" or ft == "archipelago":
		return get_base_height(int(floor(wx)), int(floor(wz))) >= SEA_LEVEL + 0.8
	var isl_v = pipeline.get("islands", null)
	var band_max: float = float((isl_v as Dictionary).get("band_max", 0.34)) if isl_v is Dictionary else 0.34
	return get_continent_t(wx, wz) < band_max and get_base_height(int(floor(wx)), int(floor(wz))) >= SEA_LEVEL + 0.8


func get_climate_at(wx: float, wz: float) -> String:
	## 气候带（worldgen.terrain.climate：干旱噪声 > desert_threshold → desert，其余 temperate；强制区域可指定 desert/rainforest）
	var ft: String = get_terrain_feature_at(wx, wz)
	if not ft.is_empty():
		var ft_climate: String = str(_feature_type_cfg.get(ft, {}).get("climate", ""))
		if not ft_climate.is_empty():
			return ft_climate
	var pipeline := get_terrain_pipeline()
	var cl_v = pipeline.get("climate", null)
	if pipeline.is_empty() or _climate_noise == null or not (cl_v is Dictionary):
		return "temperate"
	var th_v = (cl_v as Dictionary).get("desert_threshold", 0.22)
	var th: float = float(th_v) if (th_v is float or th_v is int) else 0.22
	return "desert" if _climate_noise.get_noise_2d(wx, wz) > th else "temperate"


# ---------- 区域内容：森林密度因子（worldgen.region_content.forest 数据驱动） ----------

var _forest_noise: FastNoiseLite = null
var _forest_cfg: Dictionary = {}


func _ensure_forest_noise() -> void:
	if _forest_noise != null:
		return
	if not DataRegistry.is_ready():
		return
	var v = DataRegistry.get_data("worldgen", "worldgen.region_content")
	if not (v is Dictionary):
		return
	var f_v = (v as Dictionary).get("forest", {})
	if not (f_v is Dictionary) or not bool((f_v as Dictionary).get("enabled", true)):
		return
	_forest_cfg = f_v
	_forest_noise = FastNoiseLite.new()
	_forest_noise.noise_type = FastNoiseLite.TYPE_PERLIN
	_forest_noise.seed = world_seed + int(_forest_cfg.get("seed_offset", 4011))
	_forest_noise.frequency = float(_forest_cfg.get("frequency", 0.014))
	_forest_noise.fractal_octaves = int(_forest_cfg.get("octaves", 2))


func get_forest_factor_at(wx: float, wz: float) -> float:
	## 森林密度因子 0..1：仅野外(wild)陆地；由 region_content.forest 噪声阈值/柔化带驱动；
	## 勾选的地形区域按配置 forest_factor 保底/提升（雨林高覆盖、海滨/岛屿棕榈等）
	_ensure_forest_noise()
	if _forest_noise == null:
		return 0.0
	if get_region_at(wx, wz) != "wild":
		return 0.0
	var h: float = get_height(wx, wz)
	if h < SEA_LEVEL + float(_forest_cfg.get("min_height_above_sea", 0.8)):
		return 0.0
	var thr: float = float(_forest_cfg.get("threshold", -0.05))
	var soft: float = maxf(float(_forest_cfg.get("softness", 0.30)), 0.001)
	var base: float = smoothstep(thr, thr + soft, _forest_noise.get_noise_2d(wx, wz))
	var ft: String = get_terrain_feature_at(wx, wz)
	if not ft.is_empty():
		var boost: float = clampf(float(_feature_type_cfg.get(ft, {}).get("forest_factor", 0.0)), 0.0, 1.0)
		if boost >= 0.99:
			return 1.0
		return clampf(maxf(base, boost), 0.0, 1.0)
	return base


func default_paint_at(wx: float, wz: float, h: float) -> int:
	## 初始地表类型（与高度/气候/强制区域数据驱动）：水缘沙地 / 高地岩石 / 沙漠沙地 / 海滨沙滩 / 其余草地
	if h < SEA_LEVEL + 0.6:
		return _paint_index("sand")		# 水缘沙地
	if h > SEA_LEVEL + 4.5:
		return _paint_index("stone")	# 高地岩石
	var ft: String = get_terrain_feature_at(wx, wz)
	if ft == "coast" or ((ft == "island" or ft == "archipelago") and h < SEA_LEVEL + 1.4):
		return _paint_index("sand")		# 海滨/岛屿沙滩
	if get_climate_at(wx, wz) == "desert":
		return _paint_index("sand")		# 沙漠
	return _paint_index("grass")


func default_paint_for_height(h: float) -> int:
	if h < SEA_LEVEL + 0.6:
		return _paint_index("sand")		# 水缘沙地
	if h > SEA_LEVEL + 4.5:
		return _paint_index("stone")	# 高地岩石
	return _paint_index("grass")


func _paint_index(type: String) -> int:
	var idx: int = PAINT_TYPES.find(type)
	return idx if idx >= 0 else 0


func get_paint_color(type_index: int) -> Color:
	if type_index >= 0 and type_index < _paint_colors.size():
		return _paint_colors[type_index]
	return Color(0.5, 0.5, 0.5)


# ---------- 地块状态着色 / 地形演化（数据驱动：worldgen.terrain.rules） ----------

func get_terrain_rules() -> Dictionary:
	## 地形演化规则配置（worldgen.terrain.rules；缺失回退空表）
	if _terrain_rules_loaded:
		return _terrain_rules
	_terrain_rules_loaded = true
	if DataRegistry.is_ready():
		var v = DataRegistry.get_data("worldgen", "worldgen.terrain.rules")
		if v is Dictionary:
			_terrain_rules = v
	return _terrain_rules


func get_paint_type_at(wx: float, wz: float) -> String:
	## 地表类型短名（如 "dirt"/"swamp"），供演化规则比对
	var idx := get_paint_index_at(wx, wz)
	if idx >= 0 and idx < PAINT_TYPES.size():
		return PAINT_TYPES[idx]
	return ""


func set_paint_at(wx: float, wz: float, type_name: String, rebuild: bool = true) -> bool:
	## 写入单点地表类型（演化引擎调用）：paint 落盘；
	## rebuild=true 立即重建并记录编辑数据（单点）；false 仅标脏挂起，由 flush_paint_edits 批量重建（演化成片）
	var idx := _paint_index(type_name)
	var chunk_coords := _chunk_coords_at(wx, wz)
	var local_x: int = clampi(int(round(wx - float(chunk_coords.x * CHUNK_SIZE))), 0, TerrainChunk.VERTS - 1)
	var local_z: int = clampi(int(round(wz - float(chunk_coords.y * CHUNK_SIZE))), 0, TerrainChunk.VERTS - 1)
	var chunk: TerrainChunk = get_chunk(chunk_coords)
	if chunk == null:
		if not rebuild:
			# 生成期批量铺路/演化：未加载区块仅记录延迟 paint，不同步生成整块网格（避免进入地图卡顿）
			if not _deferred_paint.has(chunk_coords):
				_deferred_paint[chunk_coords] = {}
			(_deferred_paint[chunk_coords] as Dictionary)[local_z * TerrainChunk.VERTS + local_x] = idx
			return true
		chunk = create_chunk(chunk_coords)
	if chunk == null:
		return false
	chunk.set_paint_local(local_x, local_z, idx)
	if rebuild:
		chunk.rebuild_mesh()
		_dirty_chunks.erase(chunk_coords)
		_edited_chunks[chunk_coords] = {
			"heights": chunk.heights.duplicate(),
			"paint": chunk.paint.duplicate(),
		}
	else:
		chunk.dirty = true
		_pending_paint[chunk_coords] = true
	return true


func flush_paint_edits() -> void:
	## 演化引擎批量写完 paint 后统一重建受影响区块并记录编辑数据（避免逐格全量重建卡顿）
	for coords_v in _pending_paint.keys():
		var coords: Vector2i = coords_v
		var chunk: TerrainChunk = get_chunk(coords)
		if chunk == null:
			continue
		chunk.rebuild_mesh()
		_dirty_chunks.erase(coords)
		_edited_chunks[coords] = {
			"heights": chunk.heights.duplicate(),
			"paint": chunk.paint.duplicate(),
		}
	_pending_paint.clear()


func mark_chunk_dirty_at(wx: float, wz: float) -> void:
	## 状态变化（湿度/污染）后标脏对应区块，重建顶点色（入队限额重建）
	var coords := _chunk_coords_at(wx, wz)
	var chunk := get_chunk(coords)
	if chunk != null:
		chunk.dirty = true
		_dirty_chunks[coords] = true


func get_loaded_chunk_coords() -> Array:
	## 已加载区块坐标（演化引擎按块遍历格子，卸载区域不模拟）
	return _chunks.keys()


func get_state_tint_at(wx: float, wz: float) -> Color:
	## 状态着色：湿度（湿 → 偏暗偏蓝）与污染（偏灰绿）按 worldgen.terrain.rules 的 tint 配置插值
	var rules := get_terrain_rules()
	var tint_cfg = rules.get("tint", {})
	if not (tint_cfg is Dictionary) or map_grid == null:
		return Color.WHITE
	var tint: Dictionary = tint_cfg
	var cell: Vector2i = map_grid.world_to_cell(Vector3(wx, 0, wz))
	var wet_color: Color = Color(1, 1, 1)
	var wet_cfg = tint.get("wet_color", null)
	if wet_cfg is Array and (wet_cfg as Array).size() >= 3:
		wet_color = Color(float(wet_cfg[0]), float(wet_cfg[1]), float(wet_cfg[2]))
	var polluted_color: Color = Color(1, 1, 1)
	var poll_cfg = tint.get("polluted_color", null)
	if poll_cfg is Array and (poll_cfg as Array).size() >= 3:
		polluted_color = Color(float(poll_cfg[0]), float(poll_cfg[1]), float(poll_cfg[2]))
	var moist_full: float = maxf(float(tint.get("moisture_full", 100.0)), 1.0)
	var poll_full: float = maxf(float(tint.get("pollution_full", 100.0)), 1.0)
	var wet_t: float = clampf(map_grid.get_moisture_cell(cell) / moist_full, 0.0, 1.0)
	var poll_t: float = clampf(map_grid.get_pollution_cell(cell) / poll_full, 0.0, 1.0)
	return Color(
		lerpf(1.0, wet_color.r, wet_t) * lerpf(1.0, polluted_color.r, poll_t),
		lerpf(1.0, wet_color.g, wet_t) * lerpf(1.0, polluted_color.g, poll_t),
		lerpf(1.0, wet_color.b, wet_t) * lerpf(1.0, polluted_color.b, poll_t))


# ---------- Chunk 流式加载 ----------

func set_follow_target(target: Node3D) -> void:
	_follow_target = target


func _process(_delta: float) -> void:
	_update_loaded_chunks()
	_process_mesh_queue()


func _chunk_coords_at(wx: float, wz: float) -> Vector2i:
	return Vector2i(int(floor(wx / CHUNK_SIZE)), int(floor(wz / CHUNK_SIZE)))


func get_chunk(chunk_coords: Vector2i) -> TerrainChunk:
	return _chunks.get(chunk_coords, null)


func create_chunk(chunk_coords: Vector2i) -> TerrainChunk:
	## 构建、注册并网格化一个区块（流式加载与出生点同步生成共用入口）；有编辑记录则恢复编辑
	if _chunks.has(chunk_coords):
		return _chunks[chunk_coords]
	# 世界边界：界外不生成
	if has_bounds():
		var max_chunk: Vector2i = get_max_chunk_coords()
		if chunk_coords.x < 0 or chunk_coords.y < 0 or chunk_coords.x > max_chunk.x or chunk_coords.y > max_chunk.y:
			return null
	var chunk: TerrainChunk = TerrainChunk.new()
	chunk.setup(self, chunk_coords)
	chunk.generate_data()
	if _edited_chunks.has(chunk_coords):
		var record: Dictionary = _edited_chunks[chunk_coords]
		if record.has("heights") and (record["heights"] is PackedFloat32Array) and (record["heights"] as PackedFloat32Array).size() == TerrainChunk.VERTS * TerrainChunk.VERTS:
			chunk.heights = (record["heights"] as PackedFloat32Array).duplicate()
		if record.has("paint") and (record["paint"] is PackedByteArray) and (record["paint"] as PackedByteArray).size() == TerrainChunk.VERTS * TerrainChunk.VERTS:
			chunk.paint = (record["paint"] as PackedByteArray).duplicate()
	# 未加载区块的延迟涂刷（道路等）
	if _deferred_paint.has(chunk_coords):
		var dmap: Dictionary = _deferred_paint[chunk_coords]
		for idx_v in dmap.keys():
			var li: int = int(idx_v)
			if li >= 0 and li < chunk.paint.size():
				chunk.paint[li] = int(dmap[idx_v])
		_deferred_paint.erase(chunk_coords)
		_edited_chunks[chunk_coords] = {
			"heights": chunk.heights.duplicate(),
			"paint": chunk.paint.duplicate(),
		}
	add_child(chunk)
	# 先注册再建网格：MapGrid 惰性生成状态值时可命中本区块高度/地表，避免回退基础函数重复采样
	_chunks[chunk_coords] = chunk
	chunk.rebuild_mesh()
	_dirty_chunks.erase(chunk_coords)
	return chunk


func _update_loaded_chunks() -> void:
	if _follow_target == null:
		return
	var center: Vector2i = _chunk_coords_at(_follow_target.global_position.x, _follow_target.global_position.z)
	# 世界边界（创建世界大小）：中心钳制在世界范围内，界外区块不生成
	if has_bounds():
		var max_chunk: Vector2i = get_max_chunk_coords()
		center = Vector2i(clampi(center.x, 0, max_chunk.x), clampi(center.y, 0, max_chunk.y))
	if center == _last_center_chunk:
		return		# 仅在跨区块时重算队列，避免每帧 13×13 扫描与排序
	_last_center_chunk = center
	var to_remove: Array[Vector2i] = []
	for coords in _chunks.keys():
		var diff: Vector2i = coords - center
		if absi(diff.x) > UNLOAD_RADIUS or absi(diff.y) > UNLOAD_RADIUS:
			to_remove.append(coords)
	for coords in to_remove:
		_chunks[coords].queue_free()
		_chunks.erase(coords)
		_dirty_chunks.erase(coords)
	_mesh_task_queue.clear()
	var missing: Array[Vector2i] = []
	var max_chunk: Vector2i = get_max_chunk_coords()
	for dz in range(-render_radius, render_radius + 1):
		for dx in range(-render_radius, render_radius + 1):
			var coords: Vector2i = center + Vector2i(dx, dz)
			# 边界外不排队（否则 create_chunk 反复返回 null，队列无限增长）
			if has_bounds() and (coords.x < 0 or coords.y < 0 or coords.x > max_chunk.x or coords.y > max_chunk.y):
				continue
			if not _chunks.has(coords):
				missing.append(coords)
	missing.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return _chunk_dist2(a, center) < _chunk_dist2(b, center))
	for coords in missing:
		_mesh_task_queue.append(coords)


func _chunk_dist2(coords: Vector2i, center: Vector2i) -> int:
	var d: Vector2i = coords - center
	return d.x * d.x + d.y * d.y


func _process_mesh_queue() -> void:
	## 帧时间预算切片：进入地图/移动时逐帧平滑生成区块（避免 2 块/帧硬预算造成长帧卡顿）
	var start_us: int = Time.get_ticks_usec()
	var made: int = 0
	while made < MESH_CHUNK_MAX_PER_FRAME and not _mesh_task_queue.is_empty() \
			and (made == 0 or Time.get_ticks_usec() - start_us < MESH_CHUNK_BUDGET_USEC):
		var coords: Vector2i = _mesh_task_queue.pop_front()
		if not _chunks.has(coords):
			create_chunk(coords)
		made += 1
	if not _dirty_chunks.is_empty() and Time.get_ticks_usec() - start_us < MESH_CHUNK_BUDGET_USEC * 2:
		var keys: Array = _dirty_chunks.keys()
		var coords_d: Vector2i = keys[0]
		_dirty_chunks.erase(coords_d)
		var chunk: TerrainChunk = get_chunk(coords_d)
		if chunk != null and chunk.dirty:
			chunk.rebuild_mesh()
	else:
		for coords_v in _dirty_chunks.keys():
			var chunk2: TerrainChunk = get_chunk(coords_v)
			if chunk2 == null or not chunk2.dirty:
				_dirty_chunks.erase(coords_v)


# ---------- 高度查询 ----------

func get_height(wx: float, wz: float) -> float:
	## 双线性插值取实时高度；未加载区块回退基础函数
	var chunk_coords: Vector2i = _chunk_coords_at(wx, wz)
	var chunk: TerrainChunk = get_chunk(chunk_coords)
	if chunk == null:
		return get_base_height(int(floor(wx)), int(floor(wz)))
	var local_x: float = wx - float(chunk_coords.x * CHUNK_SIZE)
	var local_z: float = wz - float(chunk_coords.y * CHUNK_SIZE)
	var x0: int = clampi(int(floor(local_x)), 0, TerrainChunk.VERTS - 1)
	var z0: int = clampi(int(floor(local_z)), 0, TerrainChunk.VERTS - 1)
	var x1: int = clampi(x0 + 1, 0, TerrainChunk.VERTS - 1)
	var z1: int = clampi(z0 + 1, 0, TerrainChunk.VERTS - 1)
	var fx: float = local_x - float(x0)
	var fz: float = local_z - float(z0)
	var h00: float = chunk.get_height_local(x0, z0)
	var h10: float = chunk.get_height_local(x1, z0)
	var h01: float = chunk.get_height_local(x0, z1)
	var h11: float = chunk.get_height_local(x1, z1)
	return lerpf(lerpf(h00, h10, fx), lerpf(h01, h11, fx), fz)


func get_paint_index_at(wx: float, wz: float) -> int:
	## 取世界坐标处的地表类型索引（TerrainWorld.PAINT_TYPES）；区块未加载时按高度推断
	var chunk_coords: Vector2i = _chunk_coords_at(wx, wz)
	var chunk: TerrainChunk = get_chunk(chunk_coords)
	if chunk == null or chunk.paint.is_empty():
		return default_paint_at(wx, wz, get_height(wx, wz))
	var local_x: int = clampi(int(round(wx - float(chunk_coords.x * CHUNK_SIZE))), 0, TerrainChunk.VERTS - 1)
	var local_z: int = clampi(int(round(wz - float(chunk_coords.y * CHUNK_SIZE))), 0, TerrainChunk.VERTS - 1)
	return int(chunk.paint[local_z * TerrainChunk.VERTS + local_x])


# ---------- 地形笔刷（编辑面板驱动） ----------

func apply_brush(center: Vector3, mode: String, radius: float, strength: float, paint_type: String = "", delta: float = 0.016, amount: float = 6.0) -> void:
	## 对以 center.xz 为圆心、radius 为半径的顶点施加笔刷
	## mode: raise / lower / smooth / paint / raise_step / lower_step / ramp
	## paint_type 仅 paint 模式使用；amount 为 step/ramp 一次性模式的高度（米）
	var affected: Dictionary = {}		# chunk_coords → true
	var cx: float = center.x
	var cz: float = center.z
	var min_chunk: Vector2i = _chunk_coords_at(cx - radius, cz - radius)
	var max_chunk: Vector2i = _chunk_coords_at(cx + radius, cz + radius)
	var type_index: int = _paint_index(paint_type) if paint_type != "" else -1
	# ramp 预计算：笔刷范围内高度均值（悬崖 → 连接缓坡的插值目标）
	var ramp_target: float = 0.0
	if mode == "ramp":
		var total: float = 0.0
		var count: int = 0
		for ccy in range(min_chunk.y, max_chunk.y + 1):
			for ccx in range(min_chunk.x, max_chunk.x + 1):
				var chunk: TerrainChunk = get_chunk(Vector2i(ccx, ccy))
				if chunk == null:
					continue
				for vz in TerrainChunk.VERTS:
					for vx in TerrainChunk.VERTS:
						var wx: float = float(chunk.coords.x * CHUNK_SIZE + vx)
						var wz: float = float(chunk.coords.y * CHUNK_SIZE + vz)
						if Vector2(wx - cx, wz - cz).length() <= radius:
							total += chunk.get_height_local(vx, vz)
							count += 1
		if count > 0:
			ramp_target = total / float(count)
	for ccy in range(min_chunk.y, max_chunk.y + 1):
		for ccx in range(min_chunk.x, max_chunk.x + 1):
			var chunk: TerrainChunk = get_chunk(Vector2i(ccx, ccy))
			if chunk == null:
				continue
			affected[Vector2i(ccx, ccy)] = true
			for vz in TerrainChunk.VERTS:
				for vx in TerrainChunk.VERTS:
					var wx: float = float(chunk.coords.x * CHUNK_SIZE + vx)
					var wz: float = float(chunk.coords.y * CHUNK_SIZE + vz)
					var d: float = Vector2(wx - cx, wz - cz).length()
					if d > radius:
						continue
					var falloff: float = smoothstep(0.0, 1.0, 1.0 - d / radius)
					match mode:
						"raise":
							chunk.set_height_local(vx, vz, chunk.get_height_local(vx, vz) + BRUSH_RATE * strength * falloff * delta)
						"lower":
							chunk.set_height_local(vx, vz, chunk.get_height_local(vx, vz) - BRUSH_RATE * strength * falloff * delta)
						"smooth":
							var target: float = (get_height(wx - 1.0, wz) + get_height(wx + 1.0, wz) + get_height(wx, wz - 1.0) + get_height(wx, wz + 1.0)) * 0.25
							var h: float = chunk.get_height_local(vx, vz)
							chunk.set_height_local(vx, vz, lerpf(h, target, clampf(strength * falloff, 0.0, 1.0)))
						"paint":
							if falloff > 0.45:
								chunk.set_paint_local(vx, vz, type_index)
						"raise_step":
							# 一次性整体抬升（平顶、圆形边界 = 竖直崖壁）：制造悬崖
							chunk.set_height_local(vx, vz, minf(chunk.get_height_local(vx, vz) + amount, 30.0))
						"lower_step":
							# 一次性整体下陷
							chunk.set_height_local(vx, vz, maxf(chunk.get_height_local(vx, vz) - amount, 1.0))
						"ramp":
							# 连接缓坡：向笔刷区域平均高度强插值（悬崖边缘 → 行走坡道）
							var hr: float = chunk.get_height_local(vx, vz)
							chunk.set_height_local(vx, vz, lerpf(hr, ramp_target, 0.85))
	# 立即重建受影响区块并记录编辑数据（卸载后可恢复，存档可序列化）
	for coords in affected:
		var chunk: TerrainChunk = get_chunk(coords)
		if chunk != null:
			chunk.rebuild_mesh()
			_edited_chunks[coords] = {
				"heights": chunk.heights.duplicate(),
				"paint": chunk.paint.duplicate(),
			}
	terrain_edited.emit(center, mode)
	terrain_region_edited.emit(center, radius, mode)


func flatten_rect(center: Vector3, size: Vector2, yaw: float, target_y: float, margin: float = 0.8) -> int:
	## 建筑放置自动填平：旋转矩形 footprint 内地形顶点压平到 target_y，边缘 margin 内 smoothstep 过渡
	## 返回修改的顶点数量；同步重建受影响区块并记录编辑（存档可恢复）
	if _edited_chunks == null:
		return 0
	var half_w: float = maxf(size.x * 0.5, 0.5)
	var half_d: float = maxf(size.y * 0.5, 0.5)
	var reach: float = maxf(half_w, half_d) + maxf(margin, 0.0)
	var min_chunk: Vector2i = _chunk_coords_at(center.x - reach, center.z - reach)
	var max_chunk: Vector2i = _chunk_coords_at(center.x + reach, center.z + reach)
	var affected: Dictionary = {}
	var c: float = cos(yaw)
	var s: float = sin(yaw)
	var modified: int = 0
	for ccy in range(min_chunk.y, max_chunk.y + 1):
		for ccx in range(min_chunk.x, max_chunk.x + 1):
			var chunk: TerrainChunk = get_chunk(Vector2i(ccx, ccy))
			if chunk == null:
				continue
			for vz in TerrainChunk.VERTS:
				for vx in TerrainChunk.VERTS:
					var wx: float = float(chunk.coords.x * CHUNK_SIZE + vx)
					var wz: float = float(chunk.coords.y * CHUNK_SIZE + vz)
					var dx: float = wx - center.x
					var dz: float = wz - center.z
					var lx: float = dx * c + dz * s
					var lz: float = -dx * s + dz * c
					var out_x: float = maxf(absf(lx) - half_w, 0.0)
					var out_z: float = maxf(absf(lz) - half_d, 0.0)
					var dist: float = sqrt(out_x * out_x + out_z * out_z)
					if dist > margin:
						continue
					var weight: float = 1.0 if dist <= 0.001 else 1.0 - smoothstep(0.0, margin, dist)
					var old_h: float = chunk.get_height_local(vx, vz)
					var new_h: float = lerpf(old_h, target_y, weight)
					if absf(new_h - old_h) < 0.0005:
						continue
					chunk.set_height_local(vx, vz, new_h)
					affected[Vector2i(ccx, ccy)] = true
					modified += 1
	for coords in affected:
		var chunk2: TerrainChunk = get_chunk(coords)
		if chunk2 != null:
			chunk2.rebuild_mesh()
			_edited_chunks[coords] = {
				"heights": chunk2.heights.duplicate(),
				"paint": chunk2.paint.duplicate(),
			}
	if modified > 0:
		terrain_edited.emit(center, "flatten")
		terrain_region_edited.emit(center, reach, "flatten")
	return modified


# ---------- 编辑持久化（策划 ⚡.6 Phase 4） ----------

func get_save_snapshot() -> Dictionary:
	## 序列化全部地形编辑（JSON 友好：heights/paint 转 Array；未加载区块延迟涂刷单独保存）
	var out: Dictionary = {"seed": world_seed, "chunks": {}, "deferred_paint": {}}
	for coords in _edited_chunks:
		var record: Dictionary = _edited_chunks[coords]
		out["chunks"]["%d,%d" % [coords.x, coords.y]] = {
			"heights": Array(record["heights"]),
			"paint": Array(record["paint"]),
		}
	for coords in _deferred_paint:
		var dmap: Dictionary = _deferred_paint[coords]
		var lst: Array = []
		for li in dmap.keys():
			lst.append([int(li), int(dmap[li])])
		out["deferred_paint"]["%d,%d" % [coords.x, coords.y]] = lst
	return out


func restore_from_snapshot(snapshot: Dictionary) -> void:
	## 从存档恢复地形编辑；已加载区块立即应用，未加载的由 create_chunk 恢复
	if not (snapshot is Dictionary):
		return
	_edited_chunks.clear()
	_deferred_paint.clear()
	if snapshot.has("seed"):
		set_world_seed(int(snapshot.get("seed", world_seed)))
	var chunks: Dictionary = snapshot.get("chunks", {})
	for key in chunks:
		var parts: PackedStringArray = String(key).split(",")
		if parts.size() != 2:
			continue
		var coords: Vector2i = Vector2i(int(parts[0]), int(parts[1]))
		var record: Dictionary = chunks[key]
		_edited_chunks[coords] = {
			"heights": PackedFloat32Array(record.get("heights", [])),
			"paint": PackedByteArray(record.get("paint", [])),
		}
	var def_v = snapshot.get("deferred_paint", {})
	if def_v is Dictionary:
		for key in (def_v as Dictionary).keys():
			var parts2: PackedStringArray = String(key).split(",")
			if parts2.size() != 2:
				continue
			var coords2: Vector2i = Vector2i(int(parts2[0]), int(parts2[1]))
			var dmap: Dictionary = {}
			var list_v = (def_v as Dictionary)[key]
			if list_v is Array:
				for pair in (list_v as Array):
					if pair is Array and (pair as Array).size() == 2:
						dmap[int((pair as Array)[0])] = int((pair as Array)[1])
			_deferred_paint[coords2] = dmap
	for coords in _chunks.keys():
		if _edited_chunks.has(coords):
			var chunk: TerrainChunk = _chunks[coords]
			chunk.heights = (_edited_chunks[coords]["heights"] as PackedFloat32Array).duplicate()
			chunk.paint = (_edited_chunks[coords]["paint"] as PackedByteArray).duplicate()
			chunk.rebuild_mesh()


# ---------- 小地图取色（移植 2D MiniMap 数据源） ----------

func get_map_color(wx: float, wz: float) -> Color:
	## 小地图/大地图采样：世界边界外为虚空色；水面蓝色 / 地表涂刷色（按顶点色）
	if not is_inside_bounds(wx, wz):
		return Color(0.015, 0.015, 0.025)
	var h: float = get_height(wx, wz)
	if h < SEA_LEVEL:
		return Color(0.16, 0.39, 0.75)
	var chunk_coords: Vector2i = _chunk_coords_at(wx, wz)
	var chunk: TerrainChunk = get_chunk(chunk_coords)
	if chunk == null:
		return Color(0.3, 0.45, 0.25)
	var local_x: int = clampi(int(floor(wx - chunk_coords.x * CHUNK_SIZE)), 0, TerrainChunk.VERTS - 1)
	var local_z: int = clampi(int(floor(wz - chunk_coords.y * CHUNK_SIZE)), 0, TerrainChunk.VERTS - 1)
	return get_paint_color(int(chunk.paint[local_z * TerrainChunk.VERTS + local_x]))


# ---------- 射线 ----------

func raycast_terrain(from: Vector3, dir: Vector3, max_dist: float, exclude_rid: RID = RID()) -> Dictionary:
	## 物理射线命中地形/地表实体；返回 {position, normal, collider}
	var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	if space == null:
		return {}
	var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(from, from + dir.normalized() * max_dist)
	if exclude_rid != RID():
		query.exclude = [exclude_rid]
	return space.intersect_ray(query)
