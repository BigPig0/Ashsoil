extends Node
class_name CellTemperatureSystem
## 单元格温度系统（worldgen.cell_temperature 数据驱动）
##
## 职责：
## ① 每 1m 格子拥有独立温度（惰性缓存 + 时间步进），外部气温由 TimeSystem 提供为全局基准；
## ② 本地差异：地形热响应（石头变化更快、更冷/更热）、湿度阻尼（高湿变化更慢）与蒸发降温（天热时蒸发水分降温）、
##    水体热缓冲与热天降温、浅水/深水结冰阈值（默认 -10°C / -50°C）；
## ③ 角色/单位/作物通过 get_temperature_at_world / get_temperature_cell 读取所在格温度；
## ④ 数据与计算由 worldgen.cell_temperature 配置驱动：MOD 可覆盖参数、地形热属性、水体与单位环境伤害。
## 存储：按格惰性记录 {温度, 上次时间, 热配置, 地形, 湿度, 水深, 水体类型}，查询即推进该格；邻域活跃格定时批量推进。

var terrain_world: TerrainWorld = null
var map_grid: MapGrid = null
var time_system: TimeSystem = null
var player: Node3D = null

var _cfg: Dictionary = {}
var _model: Dictionary = {}
var _terrain_thermal: Dictionary = {}
var _unit_effects: Dictionary = {}
var _signals_connected: bool = false
var _events_bound: bool = false
var _setup_done: bool = false
var _enabled: bool = true
var _tick_seconds: float = 0.1
var _max_sync_cells: int = 4096
var _active_radius_chunks: int = 4

var _clock: float = 0.0
var _tick_accum: float = 0.0
var _cells: Dictionary = {}			## Vector2i → 单元格温度记录（惰性）
var _air_override_on: bool = false
var _air_override: float = 20.0


func _ready() -> void:
	add_to_group("cell_temperature")
	_ensure_setup()


func _exit_tree() -> void:
	_disconnect_terrain_signals()
	if _events_bound:
		EventBus.unsubscribe("day_changed", _on_day_changed)
		_events_bound = false


func _ensure_setup() -> void:
	if _setup_done:
		if not _signals_connected:
			_connect_terrain_signals()
		return
	_setup_done = true
	_load_config()
	_connect_terrain_signals()
	if not _events_bound:
		EventBus.subscribe("day_changed", _on_day_changed)
		_events_bound = true


func _load_config() -> void:
	var cfg_v = DataRegistry.get_data("worldgen", "worldgen.cell_temperature")
	_cfg = cfg_v if cfg_v is Dictionary else {}
	_enabled = bool(_cfg.get("enabled", true))
	_tick_seconds = maxf(float(_cfg.get("tick_seconds", 0.1)), 0.02)
	_max_sync_cells = maxi(int(_cfg.get("max_sync_cells", 4096)), 1)
	_active_radius_chunks = maxi(int(_cfg.get("active_radius_chunks", 4)), 0)
	var water_v = _cfg.get("water", {})
	var water: Dictionary = water_v if water_v is Dictionary else {}
	_unit_effects = {}
	var ue_v = _cfg.get("unit_effects", {})
	if ue_v is Dictionary:
		_unit_effects = ue_v
	_terrain_thermal = {}
	var tt_v = _cfg.get("terrain_thermal", {})
	if tt_v is Dictionary:
		for k in (tt_v as Dictionary).keys():
			if (tt_v as Dictionary)[k] is Dictionary:
				_terrain_thermal[String(k)] = ((tt_v as Dictionary)[k] as Dictionary).duplicate(true)
	_model = {
		"neutral": float(_cfg.get("neutral_temperature_c", 20.0)),
		"base_response": float(_cfg.get("base_response_per_sec", 0.18)),
		"moisture_slowness": float(_cfg.get("moisture_slowness_per_100", 1.0)),
		"default_moisture": float(_cfg.get("default_moisture", 50.0)),
		"evap_start": float(_cfg.get("evap_cooling_start_c", 22.0)),
		"evap_span": maxf(float(_cfg.get("evap_full_span_c", 23.0)), 0.1),
		"evap_coeff": float(_cfg.get("evap_cooling_c_at_ref_moist", 12.0)),
		"evap_ref_moist": maxf(float(_cfg.get("evap_reference_moisture", 100.0)), 0.1),
		"evap_cap_mult": float(_cfg.get("evap_moisture_cap_mult", 1.5)),
		"evap_min_moist": float(_cfg.get("evap_min_moisture", 5.0)),
		"evap_cap": float(_cfg.get("evap_cooling_cap_c", 15.0)),
		"min_water_depth": float(_cfg.get("min_water_depth_m", 0.05)),
		"shallow_depth": float(water.get("shallow_depth_m", 2.0)),
		"shallow_freeze": float(water.get("shallow_freeze_c", -10.0)),
		"deep_freeze": float(water.get("deep_freeze_c", -50.0)),
		"shallow_response": float(water.get("shallow_response_mult", 0.45)),
		"deep_response": float(water.get("deep_response_mult", 0.28)),
		"water_hot_start": float(water.get("hot_cooling_start_c", 20.0)),
		"water_hot_per_deg": float(water.get("hot_cooling_per_deg", 0.4)),
		"water_hot_cap": float(water.get("hot_cooling_cap_c", 14.0)),
		"min_t": float(_cfg.get("temperature_min_c", -120.0)),
		"max_t": float(_cfg.get("temperature_max_c", 120.0)),
	}


func _connect_terrain_signals() -> void:
	if _signals_connected or terrain_world == null or not terrain_world.is_inside_tree():
		return
	if terrain_world.has_signal("terrain_region_edited"):
		terrain_world.terrain_region_edited.connect(_on_terrain_region_edited)
		_signals_connected = true


func _disconnect_terrain_signals() -> void:
	if _signals_connected and terrain_world != null and is_instance_valid(terrain_world):
		if terrain_world.is_connected("terrain_region_edited", _on_terrain_region_edited):
			terrain_world.terrain_region_edited.disconnect(_on_terrain_region_edited)
	_signals_connected = false


func _on_terrain_region_edited(center: Vector3, radius_m: float, _mode: String) -> void:
	invalidate_region(center, radius_m)


func _on_day_changed(_data = null) -> void:
	## 每日湿度变化后刷新已缓存单元格的热配置（保留当前温度状态）
	if _cells.is_empty():
		return
	for cell_v in _cells.keys():
		refresh_cell_profile(cell_v as Vector2i)


# ---------- 外部气温与热模型（静态纯函数：同时供后台区块线程复用） ----------

func get_external_temperature() -> float:
	if _air_override_on:
		return _air_override
	if time_system != null:
		return time_system.get_current_temperature()
	return 20.0


func set_air_temperature_override(temp_c: float) -> void:
	## 测试/调试：强制外部气温（优先于 TimeSystem 当前气温）
	_air_override_on = true
	_air_override = temp_c


func clear_air_temperature_override() -> void:
	_air_override_on = false


func get_worker_model_params() -> Dictionary:
	_ensure_setup()
	return _model.duplicate(true)


func get_unit_effects_cfg() -> Dictionary:
	_ensure_setup()
	return _unit_effects


static func target_temperature_static(air_temp: float, profile: Array, model: Dictionary) -> float:
	## 单元格目标温度：外部气温 + 地形极端偏移 - 蒸发降温 / 水体热天降温
	var min_t: float = float(model.get("min_t", -120.0))
	var max_t: float = float(model.get("max_t", 120.0))
	var kind: int = int(profile[4]) if profile.size() > 4 else 0
	if kind > 0:
		var wt: float = air_temp
		var hs: float = float(model.get("water_hot_start", 20.0))
		if air_temp > hs:
			wt -= minf(float(model.get("water_hot_cap", 14.0)), (air_temp - hs) * float(model.get("water_hot_per_deg", 0.4)))
		return clampf(wt, min_t, max_t)
	var extreme: float = float(profile[1]) if profile.size() > 1 else 1.0
	var intercept: float = float(profile[2]) if profile.size() > 2 else 0.0
	var target: float = intercept + extreme * air_temp
	var evap_max: float = float(profile[3]) if profile.size() > 3 else 0.0
	var evap_start: float = float(model.get("evap_start", 22.0))
	if air_temp > evap_start and evap_max > 0.0:
		var hot_factor: float = clampf((air_temp - evap_start) / maxf(float(model.get("evap_span", 23.0)), 0.1), 0.0, 1.0)
		target -= minf(evap_max * hot_factor, float(model.get("evap_cap", 15.0)))
	return clampf(target, min_t, max_t)


static func step_temperature_static(temp: float, profile: Array, air_temp: float, dt: float, model: Dictionary) -> float:
	## 一阶热响应解析步进：T += (target - T) * (1 - exp(-r*dt))；石头 r 大变化快、高湿 r 小变化慢
	if dt <= 0.0:
		return temp
	var min_t: float = float(model.get("min_t", -120.0))
	var max_t: float = float(model.get("max_t", 120.0))
	var target: float = target_temperature_static(air_temp, profile, model)
	var r: float = float(profile[0]) if profile.size() > 0 else 0.0
	if r <= 0.000001:
		return clampf(target, min_t, max_t)
	var alpha: float = 1.0 - exp(-r * dt)
	return clampf(temp + (target - temp) * alpha, min_t, max_t)


func _compute_cell_properties(cell: Vector2i, moisture_override: float = NAN) -> Dictionary:
	## 计算单元格静态热属性（地形/湿度/水深 → 热响应 r、极端倍率、拦截项、最大蒸发降温、水体类型）
	var wx: float = float(cell.x) + 0.5
	var wz: float = float(cell.y) + 0.5
	var height: float = terrain_world.get_height(wx, wz) if terrain_world != null else 0.0
	var depth: float = maxf(TerrainWorld.SEA_LEVEL - height, 0.0) if terrain_world != null else 0.0
	var base_r: float = float(_model.get("base_response", 0.18))
	if depth > float(_model.get("min_water_depth", 0.05)):
		var shallow: bool = depth <= float(_model.get("shallow_depth", 2.0))
		var kind: int = 1 if shallow else 2
		var resp: float = base_r * (float(_model.get("shallow_response", 0.45)) if shallow else float(_model.get("deep_response", 0.28)))
		return {
			"profile": [resp, 1.0, 0.0, 0.0, kind],
			"terrain": "water",
			"moisture": 0.0,
			"water_depth": depth,
			"water_kind": kind,
		}
	var paint: String = terrain_world.get_paint_type_at(wx, wz) if terrain_world != null else ""
	if paint.is_empty():
		paint = "grass"
	var tcfg_v = _terrain_thermal.get(paint, _terrain_thermal.get("grass", {}))
	var tcfg: Dictionary = tcfg_v if tcfg_v is Dictionary else {}
	var extreme: float = float(tcfg.get("extreme_mult", 1.0))
	var resp_mult: float = float(tcfg.get("response_mult", 1.0))
	var offset: float = float(tcfg.get("base_offset", 0.0))
	var evap_mult: float = float(tcfg.get("evap_mult", 1.0))
	var moist: float = 0.0
	if is_nan(moisture_override):
		if map_grid != null:
			moist = float(map_grid.peek_moisture_cell(cell))
		else:
			moist = float(_model.get("default_moisture", 50.0))
	else:
		moist = float(moisture_override)
	var slowness: float = float(_model.get("moisture_slowness", 1.0))
	var moist_factor: float = 1.0 / (1.0 + maxf(moist, 0.0) / 100.0 * slowness)
	var r: float = base_r * resp_mult * moist_factor
	var neutral: float = float(_model.get("neutral", 20.0))
	var intercept: float = neutral * (1.0 - extreme) + offset
	var evap_max: float = 0.0
	if moist >= float(_model.get("evap_min_moist", 5.0)):
		evap_max = float(_model.get("evap_coeff", 12.0)) \
			* minf(moist / float(_model.get("evap_ref_moist", 100.0)), float(_model.get("evap_cap_mult", 1.5))) \
			* evap_mult
	return {
		"profile": [r, extreme, intercept, evap_max, 0],
		"terrain": paint,
		"moisture": moist,
		"water_depth": depth,
		"water_kind": 0,
	}


func _ensure_cell(cell: Vector2i, moisture_override: float = NAN) -> Dictionary:
	_ensure_setup()
	var rec_v = _cells.get(cell, null)
	if rec_v is Dictionary:
		return rec_v as Dictionary
	var props: Dictionary = _compute_cell_properties(cell, moisture_override)
	var profile: Array = props.get("profile", [])
	var air: float = get_external_temperature()
	var temp: float = target_temperature_static(air, profile, _model)
	var rec: Dictionary = {
		"t": temp,
		"last": _clock,
		"profile": profile,
		"terrain": str(props.get("terrain", "")),
		"moisture": float(props.get("moisture", 0.0)),
		"water_depth": float(props.get("water_depth", 0.0)),
		"water_kind": int(props.get("water_kind", 0)),
	}
	_cells[cell] = rec
	return rec


func _advance_cell(rec: Dictionary) -> float:
	var dt: float = _clock - float(rec.get("last", _clock))
	if dt <= 0.0:
		return float(rec.get("t", 0.0))
	var profile_v = rec.get("profile", null)
	if not (profile_v is Array):
		return float(rec.get("t", 0.0))
	var new_t: float = step_temperature_static(float(rec.get("t", 0.0)), profile_v as Array,
		get_external_temperature(), dt, _model)
	rec["t"] = new_t
	rec["last"] = _clock
	return new_t


func _simulate_cells_active() -> void:
	if _cells.is_empty():
		return
	var update_all: bool = player == null or not is_instance_valid(player) or _cells.size() <= _max_sync_cells
	var pchunk: Vector2i = Vector2i.ZERO
	if not update_all:
		pchunk = Vector2i(int(floor(player.global_position.x / 32.0)), int(floor(player.global_position.z / 32.0)))
	for cell_v in _cells.keys():
		var cell: Vector2i = cell_v
		if not update_all:
			var cc: Vector2i = Vector2i(int(floor(float(cell.x) / 32.0)), int(floor(float(cell.y) / 32.0)))
			if absi(cc.x - pchunk.x) > _active_radius_chunks or absi(cc.y - pchunk.y) > _active_radius_chunks:
				continue
		_advance_cell(_cells[cell])


func _process(delta: float) -> void:
	if not _enabled:
		return
	_ensure_setup()
	_clock += delta
	_tick_accum += delta
	if _tick_accum >= _tick_seconds:
		_tick_accum = 0.0
		_simulate_cells_active()


func step(delta: float) -> void:
	## 手动推进温度模拟（测试/调试）：推进所有已缓存单元格
	if not _enabled or delta <= 0.0:
		return
	_ensure_setup()
	_clock += delta
	for cell_v in _cells.keys():
		_advance_cell(_cells[cell_v])


# ---------- 查询 API ----------

func get_temperature_cell(cell: Vector2i) -> float:
	if not _enabled:
		return get_external_temperature()
	var rec: Dictionary = _ensure_cell(cell)
	return _advance_cell(rec)


func get_temperature_at(wx: float, wz: float) -> float:
	return get_temperature_cell(Vector2i(int(floor(wx)), int(floor(wz))))


func get_temperature_at_world(pos: Vector3) -> float:
	return get_temperature_at(pos.x, pos.z)


func get_temperature(wx: float, wz: float) -> float:
	return get_temperature_at(wx, wz)


func get_cell_temperature(wx: float, wz: float) -> float:
	return get_temperature_at(wx, wz)


func get_profile_at_world(wx: float, wz: float, moisture_override: float = NAN) -> Array:
	## 供后台作物分块模拟等处读取单元格热配置（不创建缓存记录）
	_ensure_setup()
	var cell: Vector2i = Vector2i(int(floor(wx)), int(floor(wz)))
	return _compute_cell_properties(cell, moisture_override).get("profile", [])


func get_cell_profile_at_world(wx: float, wz: float, moisture_override: float = NAN) -> Array:
	return get_profile_at_world(wx, wz, moisture_override)


func get_water_freeze_threshold_cell(cell: Vector2i) -> float:
	_ensure_setup()
	var rec: Dictionary = _ensure_cell(cell)
	var kind: int = int(rec.get("water_kind", 0))
	if kind == 1:
		return float(_model.get("shallow_freeze", -10.0))
	if kind == 2:
		return float(_model.get("deep_freeze", -50.0))
	return -INF


func is_water_frozen_cell(cell: Vector2i) -> bool:
	if not _enabled:
		return false
	var rec: Dictionary = _ensure_cell(cell)
	var kind: int = int(rec.get("water_kind", 0))
	if kind <= 0:
		return false
	var t: float = _advance_cell(rec)
	var threshold: float = float(_model.get("shallow_freeze", -10.0)) if kind == 1 else float(_model.get("deep_freeze", -50.0))
	return t <= threshold


func is_water_frozen_at(wx: float, wz: float) -> bool:
	return is_water_frozen_cell(Vector2i(int(floor(wx)), int(floor(wz))))


func is_water_frozen(wx: float, wz: float) -> bool:
	return is_water_frozen_at(wx, wz)


func get_water_state_at(wx: float, wz: float) -> String:
	## 水域状态：land / shallow_water / deep_water / shallow_frozen / deep_frozen
	var cell: Vector2i = Vector2i(int(floor(wx)), int(floor(wz)))
	var rec: Dictionary = _ensure_cell(cell)
	var kind: int = int(rec.get("water_kind", 0))
	if kind <= 0:
		return "land"
	var t: float = _advance_cell(rec)
	var frozen: bool = false
	if kind == 1:
		frozen = t <= float(_model.get("shallow_freeze", -10.0))
		return "shallow_frozen" if frozen else "shallow_water"
	frozen = t <= float(_model.get("deep_freeze", -50.0))
	return "deep_frozen" if frozen else "deep_water"


func get_cell_info(wx: float, wz: float) -> Dictionary:
	var cell: Vector2i = Vector2i(int(floor(wx)), int(floor(wz)))
	var rec: Dictionary = _ensure_cell(cell)
	var t: float = _advance_cell(rec)
	var air: float = get_external_temperature()
	var profile: Array = rec.get("profile", [])
	var kind: int = int(rec.get("water_kind", 0))
	var frozen: bool = kind > 0 and t <= (
		float(_model.get("shallow_freeze", -10.0)) if kind == 1 else float(_model.get("deep_freeze", -50.0)))
	return {
		"cell": cell,
		"temperature": t,
		"external_temperature": air,
		"target_temperature": target_temperature_static(air, profile, _model),
		"terrain": str(rec.get("terrain", "")),
		"moisture": float(rec.get("moisture", 0.0)),
		"water_depth": float(rec.get("water_depth", 0.0)),
		"water_kind": "land" if kind == 0 else ("shallow" if kind == 1 else "deep"),
		"frozen": frozen,
	}


func invalidate_cell(cell: Vector2i) -> void:
	_cells.erase(cell)


func refresh_cell_profile(cell: Vector2i) -> void:
	## 湿度/地形变化后刷新单元格热配置，保留当前温度状态
	if not _cells.has(cell):
		return
	var rec: Dictionary = _cells[cell]
	var props: Dictionary = _compute_cell_properties(cell)
	rec["profile"] = props.get("profile", rec.get("profile", []))
	rec["terrain"] = str(props.get("terrain", rec.get("terrain", "")))
	rec["moisture"] = float(props.get("moisture", rec.get("moisture", 0.0)))
	rec["water_depth"] = float(props.get("water_depth", rec.get("water_depth", 0.0)))
	rec["water_kind"] = int(props.get("water_kind", rec.get("water_kind", 0)))


func invalidate_region(center: Vector3, radius: float) -> void:
	if _cells.is_empty():
		return
	var r2: float = radius * radius
	for cell_v in _cells.keys():
		var cell: Vector2i = cell_v
		var dx: float = float(cell.x) + 0.5 - center.x
		var dz: float = float(cell.y) + 0.5 - center.z
		if dx * dx + dz * dz <= r2:
			_cells.erase(cell)


func get_cached_cell_count() -> int:
	return _cells.size()
