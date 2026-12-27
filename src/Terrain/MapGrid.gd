extends Node
class_name MapGrid
## 地图网格系统（V4.0 Phase 6 / 地块状态扩展）：1m 网格 + 逐格属性
##
## 每格属性（单位见括号，全部可由 MOD 数据调整）：
## - fertility 肥沃度（0-100）：种植产出/生长加成
## - moisture 湿度（0~无限，100=饱和，更大为富余水量）：降雨+、蒸发-、临水补足
## - water_retention 保水度（0-100）：由地形类型默认值 + 噪声确定性生成，可被覆盖
## - pollution 污染度（0-100）：逐日衰减；MOD 可经 add_pollution 注入
## - occupant 建筑占用
##
## 地形演化（worldgen.terrain.rules 数据驱动）：
## - 每游戏日结算一次：湿度动态 → 污染衰减 → 转换规则累计（如 泥土+保水>90+湿度≥100 持续 6 月 → 沼泽）
## - 类型转换写回 TerrainWorld.paint（顶点色/行走速度/种植属性随之变化）并广播 terrain_type_changed
##
## 渲染：TerrainChunk 顶点色 = 地表类型配色 × 状态着色（湿度偏暗偏蓝、污染偏灰绿）
##
## 存储：
## - 属性按 32×32 分块惰性生成（与地形 Chunk 同尺寸），默认值由世界种子 + 地表类型 + 高度确定性生成
## - 修改值以稀疏覆盖表保存（get_save_snapshot / restore_from_snapshot，版本 2 兼容旧 0-1 湿度）
## - 建筑占用为稀疏字典；世界实体恢复时由 Main3D 重建，不写入存档

signal cell_attribute_changed(cell: Vector2i, field: String, value: float)

const CHUNK_SIZE: int = 32				## 每块 32×32 格
const CELL_SIZE: float = 1.0			## 一格 1m（与地形地块/建筑 size 对齐）

## 地表类型 → 基础肥力/湿度（索引与 TerrainWorld.PAINT_TYPES 对齐；湿度为 0-250 制的基准值）
const PAINT_FERTILITY: Array[float] = [88.0, 72.0, 30.0, 8.0, 84.0, 80.0]
const PAINT_MOISTURE: Array[float] = [55.0, 42.0, 22.0, 12.0, 85.0, 96.0]
## 地表类型 → 默认保水度（terrains JSON 未配置时的回退）
const PAINT_RETENTION: Array[float] = [65.0, 92.0, 25.0, 10.0, 98.0, 100.0]

## 演化规则 requires 字段 → (状态字段, 比较方向)
const REQUIRE_FIELDS: Dictionary = {
	"water_retention_min": ["ret", "min"],
	"water_retention_max": ["ret", "max"],
	"moisture_min": ["moist", "min"],
	"moisture_max": ["moist", "max"],
	"pollution_min": ["poll", "min"],
	"pollution_max": ["poll", "max"],
	"fertility_min": ["fert", "min"],
	"fertility_max": ["fert", "max"],
}

var _terrain: TerrainWorld = null
var _seed: int = 0
var cell_temperature = null		## 单元格温度系统引用（Main3D 注入，用于逐格温度查询）
var _fert_noise: FastNoiseLite = null
var _moist_noise: FastNoiseLite = null
var _time_system: TimeSystem = null

## 块缓存：Vector2i → { "fert", "moist", "poll" }（PackedFloat32Array）；retention 为派生值不落块缓存
var _chunks: Dictionary = {}
## 修改覆盖：Vector2i → { "fert"/"moist"/"ret"/"poll": float }（只存被显式设置过的字段）
var _overrides: Dictionary = {}
## 建筑占用：Vector2i → 建筑 id
var _occupancy: Dictionary = {}
## 地形转换进度：Vector2i → { transition_id: 累计天数 }
var _transition_days: Dictionary = {}


func setup(terrain: TerrainWorld, world_seed: int) -> void:
	_terrain = terrain
	_seed = world_seed
	_fert_noise = FastNoiseLite.new()
	_fert_noise.seed = world_seed + 101
	_fert_noise.frequency = 0.035
	_fert_noise.fractal_octaves = 3
	_moist_noise = FastNoiseLite.new()
	_moist_noise.seed = world_seed + 509
	_moist_noise.frequency = 0.03
	_moist_noise.fractal_octaves = 2


func _ready() -> void:
	_time_system = get_tree().get_first_node_in_group("time_system") as TimeSystem
	EventBus.subscribe("day_changed", _on_day_changed)		# EventBus 内部去重，重复 _ready 不会重复回调


func _exit_tree() -> void:
	EventBus.unsubscribe("day_changed", _on_day_changed)


# ============================================================
# 坐标换算
# ============================================================

func world_to_cell(pos: Vector3) -> Vector2i:
	return Vector2i(floori(pos.x / CELL_SIZE), floori(pos.z / CELL_SIZE))


func cell_to_world(cell: Vector2i) -> Vector3:
	## 格子中心（贴地高度）
	var x: float = (float(cell.x) + 0.5) * CELL_SIZE
	var z: float = (float(cell.y) + 0.5) * CELL_SIZE
	var y: float = _terrain.get_height(x, z) if _terrain != null else 0.0
	return Vector3(x, y, z)


func cell_center_2d(cell: Vector2i) -> Vector2:
	return Vector2((float(cell.x) + 0.5) * CELL_SIZE, (float(cell.y) + 0.5) * CELL_SIZE)


# ============================================================
# 属性读写（fertility/moisture/retention/pollution；值为 0-100 制，湿度 0-250）
# ============================================================

func get_fertility_cell(cell: Vector2i) -> float:
	return _read_field(cell, "fert")


func get_moisture_cell(cell: Vector2i) -> float:
	## 湿度：0~max（100 为饱和，更大为富余水量）
	return _read_field(cell, "moist")


func get_water_retention_cell(cell: Vector2i) -> float:
	## 保水度 0-100：显式覆盖优先；否则按当前地表类型的默认值 + 噪声（地形转换后自动跟随）
	var ov: Dictionary = _overrides.get(cell, {})
	if ov.has("ret"):
		return float(ov["ret"])
	var world := cell_center_2d(cell)
	var type_name: String = _terrain.get_paint_type_at(world.x, world.y) if _terrain != null else ""
	return clampf(_default_retention(world.x, world.y, type_name), 0.0, 100.0)


func get_pollution_cell(cell: Vector2i) -> float:
	## 污染度 0-100
	return _read_field(cell, "poll")


func get_fertility(wx: float, wz: float) -> float:
	return get_fertility_cell(world_to_cell(Vector3(wx, 0, wz)))


func get_moisture(wx: float, wz: float) -> float:
	return get_moisture_cell(world_to_cell(Vector3(wx, 0, wz)))


func peek_moisture_cell(cell: Vector2i) -> float:
	## 轻量读湿度（不强制构建整块 MapGrid 数组）：优先显式覆盖，否则按与 _generate_cell_values 相同公式即时计算
	var ov_v = _overrides.get(cell, null)
	if ov_v is Dictionary and (ov_v as Dictionary).has("moist"):
		return float((ov_v as Dictionary)["moist"])
	var world: Vector2 = cell_center_2d(cell)
	var paint_index: int = _terrain.get_paint_index_at(world.x, world.y) if _terrain != null else 0
	var safe_idx: int = clampi(paint_index, 0, PAINT_MOISTURE.size() - 1)
	var base_moist: float = PAINT_MOISTURE[safe_idx]
	var height: float = _terrain.get_height(world.x, world.y) if _terrain != null else 0.0
	var lowland: float = clampf(1.0 - (height - (TerrainWorld.SEA_LEVEL + 0.5)) / 10.0, 0.0, 1.0)
	var nm: float = _moist_noise.get_noise_2d(world.x, world.y) if _moist_noise != null else 0.0
	return clampf(base_moist + lowland * 42.0 + nm * 10.0, 0.0, _moisture_max())


func peek_moisture(wx: float, wz: float) -> float:
	return peek_moisture_cell(world_to_cell(Vector3(wx, 0, wz)))


func get_temperature_cell(cell: Vector2i) -> float:
	## 该格温度（°C）：由单元格温度系统按本地地形/湿度/水体计算；无系统时回退外部气温
	if cell_temperature != null:
		return float(cell_temperature.get_temperature_cell(cell))
	if _time_system != null:
		return _time_system.get_current_temperature()
	return 0.0


func get_temperature(wx: float, wz: float) -> float:
	return get_temperature_cell(world_to_cell(Vector3(wx, 0, wz)))


func get_temperature_at(wx: float, wz: float) -> float:
	return get_temperature(wx, wz)


func is_water_frozen(wx: float, wz: float) -> bool:
	if cell_temperature != null:
		return bool(cell_temperature.is_water_frozen_at(wx, wz))
	return false


func is_water_frozen_at(wx: float, wz: float) -> bool:
	return is_water_frozen(wx, wz)


func get_water_state_at(wx: float, wz: float) -> String:
	if cell_temperature != null:
		return str(cell_temperature.get_water_state_at(wx, wz))
	return "land"


func get_cell_info(wx: float, wz: float) -> Dictionary:
	## 单格完整信息（供 UI / 种植系统 / 温度查询）
	var cell: Vector2i = world_to_cell(Vector3(wx, 0, wz))
	var info: Dictionary = {
		"cell": cell,
		"terrain": _terrain.get_paint_type_at(wx, wz) if _terrain != null else "",
		"fertility": get_fertility_cell(cell),
		"moisture": get_moisture_cell(cell),
		"water_retention": get_water_retention_cell(cell),
		"pollution": get_pollution_cell(cell),
		"occupant": get_occupant(cell),
	}
	if cell_temperature != null:
		var ti: Dictionary = cell_temperature.get_cell_info(wx, wz)
		info["temperature"] = float(ti.get("temperature", 0.0))
		info["external_temperature"] = float(ti.get("external_temperature", 0.0))
		info["target_temperature"] = float(ti.get("target_temperature", 0.0))
		info["water_depth"] = float(ti.get("water_depth", 0.0))
		info["water_kind"] = str(ti.get("water_kind", "land"))
		info["frozen"] = bool(ti.get("frozen", false))
	else:
		info["temperature"] = _time_system.get_current_temperature() if _time_system != null else 0.0
		info["external_temperature"] = info["temperature"]
		info["water_depth"] = 0.0
		info["water_kind"] = "land"
		info["frozen"] = false
	return info


func set_fertility_cell(cell: Vector2i, value: float) -> void:
	_write_field(cell, "fert", value)


func set_moisture_cell(cell: Vector2i, value: float) -> void:
	_write_field(cell, "moist", value)


func set_water_retention_cell(cell: Vector2i, value: float) -> void:
	_write_field(cell, "ret", value)


func set_pollution_cell(cell: Vector2i, value: float) -> void:
	_write_field(cell, "poll", value)


## 污染源：读取实体数据通用字段 `pollution`（{radius, per_day}）——MOD 给任意
## 物件/建筑/植物数据加该字段即可成为污染源，无需专用代码（见 _collect_pollution_sources）


func set_fertility(wx: float, wz: float, value: float) -> void:
	set_fertility_cell(world_to_cell(Vector3(wx, 0, wz)), value)


func set_moisture(wx: float, wz: float, value: float) -> void:
	set_moisture_cell(world_to_cell(Vector3(wx, 0, wz)), value)


func _read_field(cell: Vector2i, field: String) -> float:
	if field == "ret":
		return get_water_retention_cell(cell)
	var chunk: Dictionary = _ensure_chunk(_chunk_coords(cell))
	return float((chunk[field] as PackedFloat32Array)[_local_index(cell)])


func _field_max(field: String) -> float:
	match field:
		"moist":
			return _moisture_max()
		"ret", "poll":
			return _pollution_max()
		_:
			return 100.0


func _moisture_max() -> float:
	return float(_terrain_rules().get("moisture", {}).get("max", 250.0))


func _pollution_max() -> float:
	return float(_terrain_rules().get("pollution", {}).get("max", 100.0))


func _terrain_rules() -> Dictionary:
	return _terrain.get_terrain_rules() if _terrain != null else {}


func _write_field(cell: Vector2i, field: String, value: float) -> void:
	# 值未变化时不写入、不发信号（每日结算遍历全格，避免无效信号与脏重建）
	if is_equal_approx(_read_field(cell, field), value):
		return
	var ov: Dictionary = _overrides.get(cell, {})
	if field == "ret":
		# 保水度不落块缓存（派生值）：显式写入即为覆盖
		ov["ret"] = clampf(value, 0.0, 100.0)
		_overrides[cell] = ov
		cell_attribute_changed.emit(cell, field, float(ov["ret"]))
		if _terrain != null:
			var center := cell_center_2d(cell)
			_terrain.mark_chunk_dirty_at(center.x, center.y)
		return
	var chunk: Dictionary = _ensure_chunk(_chunk_coords(cell))
	var arr: PackedFloat32Array = chunk[field]
	arr[_local_index(cell)] = value
	chunk[field] = arr
	ov[field] = value
	_overrides[cell] = ov
	cell_attribute_changed.emit(cell, field, value)
	if field == "moist" and cell_temperature != null:
		cell_temperature.refresh_cell_profile(cell)		# 湿度变化 → 更新该格热响应/蒸发降温配置（保留当前温度）
	# 状态影响渲染：标脏所在地形区块（顶点色重算）
	if _terrain != null:
		var center := cell_center_2d(cell)
		_terrain.mark_chunk_dirty_at(center.x, center.y)


# ============================================================
# 地形演化（worldgen.terrain.rules 数据驱动：湿度动态 / 污染衰减 / 类型转换）
# ============================================================

func _on_day_changed(data = null) -> void:
	tick_daily()


func tick_daily() -> void:
	## 每游戏日结算：湿度动态 → 污染衰减 → 转换规则累计与触发（仅已加载区块）
	## 批量直接读写每块数组（每块只回写一次），避免逐格 _read_field/_write_field 反复字典查询与数组拷贝
	if _terrain == null:
		return
	var rules := _terrain_rules()
	if rules.is_empty():
		return
	var moist_cfg: Dictionary = rules.get("moisture", {}) if rules.get("moisture", null) is Dictionary else {}
	var poll_cfg: Dictionary = rules.get("pollution", {}) if rules.get("pollution", null) is Dictionary else {}
	var weather: String = _time_system.get_weather_name().to_lower() if _time_system != null else "clear"
	var temperature: float = _time_system.get_current_temperature() if _time_system != null else 20.0
	var rain_gain: float = float(moist_cfg.get("rain_gain_per_day", 30.0))
	var snow_gain: float = float(moist_cfg.get("snow_gain_per_day", 6.0))
	var evap: float = float(moist_cfg.get("clear_evap_per_day", 6.0))
	if temperature > float(moist_cfg.get("hot_temperature_c", 28.0)):
		evap = float(moist_cfg.get("hot_evap_per_day", 12.0))
	var delta_moist: float = -evap
	if weather == "rain" or weather == "storm":
		delta_moist = rain_gain
	elif weather == "snow":
		delta_moist = snow_gain
	var near_target: float = float(moist_cfg.get("near_water_target", 130.0))
	var near_radius: int = int(moist_cfg.get("near_water_radius", 2))
	var moist_max: float = _moisture_max()
	var poll_decay: float = float(poll_cfg.get("decay_per_day", 0.5))
	# 无订阅者时跳过逐格信号发射（信号语义保持不变：有监听才收集）
	var listen_attr: bool = not cell_attribute_changed.get_connections().is_empty()
	var transitions_v = rules.get("transitions", [])
	var has_transitions: bool = transitions_v is Array and not (transitions_v as Array).is_empty()
	for chunk_coords_v in _terrain.get_loaded_chunk_coords():
		var coords: Vector2i = chunk_coords_v
		## 地形块坐标 ↔ 网格块坐标一致（均 32m 网格、同原点）
		var g_chunk: Dictionary = _ensure_chunk(coords)
		if g_chunk.is_empty():
			continue
		var moist_arr: PackedFloat32Array = (g_chunk["moist"] as PackedFloat32Array).duplicate()
		var poll_arr: PackedFloat32Array = (g_chunk["poll"] as PackedFloat32Array).duplicate()
		var base_x: int = coords.x * CHUNK_SIZE
		var base_z: int = coords.y * CHUNK_SIZE
		var moist_changed: PackedInt32Array = PackedInt32Array()
		var poll_changed: PackedInt32Array = PackedInt32Array()
		var chunk_changed: bool = false
		for lz in CHUNK_SIZE:
			var cell_z: int = base_z + lz
			var wz: float = float(cell_z) + 0.5
			for lx in CHUNK_SIZE:
				var idx: int = lz * CHUNK_SIZE + lx
				var cell: Vector2i = Vector2i(base_x + lx, cell_z)
				var wx: float = float(base_x + lx) + 0.5
				# ① 湿度动态：雨/雪增益，晴/热蒸发，临水补足
				var old_m: float = moist_arr[idx]
				var m: float = clampf(old_m + delta_moist, 0.0, moist_max)
				if m < near_target and _is_near_water(cell, Vector2(wx, wz), near_radius):
					m = near_target
				var m_changed: bool = not is_equal_approx(m, old_m)
				# ② 污染衰减
				var old_p: float = poll_arr[idx]
				var p: float = old_p
				var p_changed: bool = false
				if old_p > 0.0:
					p = maxf(0.0, old_p - poll_decay)
					p_changed = not is_equal_approx(p, old_p)
				if not m_changed and not p_changed:
					continue
				chunk_changed = true
				var ov_v = _overrides.get(cell, null)
				var ov: Dictionary = ov_v if ov_v is Dictionary else {}
				if m_changed:
					moist_arr[idx] = m
					if listen_attr:
						moist_changed.append(idx)
					ov["moist"] = m
				if p_changed:
					poll_arr[idx] = p
					if listen_attr:
						poll_changed.append(idx)
					ov["poll"] = p
				_overrides[cell] = ov
		g_chunk["moist"] = moist_arr
		g_chunk["poll"] = poll_arr
		if chunk_changed:
			_terrain.mark_chunk_dirty_at(float(base_x) + 0.5, float(base_z) + 0.5)
		if listen_attr:
			for idx_v in moist_changed:
				var li: int = int(idx_v)
				cell_attribute_changed.emit(
					Vector2i(base_x + li % CHUNK_SIZE, base_z + int(li / CHUNK_SIZE)), "moist", moist_arr[li])
			for idx_v in poll_changed:
				var li2: int = int(idx_v)
				cell_attribute_changed.emit(
					Vector2i(base_x + li2 % CHUNK_SIZE, base_z + int(li2 / CHUNK_SIZE)), "poll", poll_arr[li2])
		# ③ 转换规则（数组回写后再判定，条件读取到的是当日更新后的湿度/污染）
		if has_transitions:
			for lz in CHUNK_SIZE:
				var cell_z2: int = base_z + lz
				for lx in CHUNK_SIZE:
					var cell2: Vector2i = Vector2i(base_x + lx, cell_z2)
					_apply_transitions(cell2, cell_center_2d(cell2), rules)
	# 转换批量完成后统一重建受影响区块（避免逐格全量重建卡顿）
	_terrain.flush_paint_edits()
	# ④ 污染源（实体数据 pollution 字段，通用：物件/建筑/植物/放置物均可配置）
	_apply_pollution_sources(1.0)


func _collect_pollution_sources() -> Array:
	## 收集场景中带 `pollution` 字段的实体（物件/建筑/营火/放置物），返回 [{pos, radius, per_day}]
	var out: Array = []
	for group in ["world_props", "buildings3d", "placed_items3d"]:
		for node in get_tree().get_nodes_in_group(group):
			if not is_instance_valid(node):
				continue
			var data_v = node.get("object_data")
			if not (data_v is Dictionary):
				data_v = node.get("building_data")
			if not (data_v is Dictionary):
				data_v = node.get("item_data")
			if not (data_v is Dictionary):
				continue
			var poll_v = (data_v as Dictionary).get("pollution", null)
			if not (poll_v is Dictionary):
				continue
			var cfg: Dictionary = poll_v
			var radius: float = float(cfg.get("radius", 0.0))
			var per_day: float = float(cfg.get("per_day", 0.0))
			if radius <= 0.0 or per_day <= 0.0:
				continue
			out.append({"pos": (node as Node3D).global_position, "radius": radius, "per_day": per_day})
	return out


func _apply_pollution_sources(days: float) -> void:
	## 污染源结算：源实体半径内格子按 per_day×天数 累积（上限由 pollution.max 配置）
	var sources := _collect_pollution_sources()
	if sources.is_empty():
		return
	var poll_max: float = _pollution_max()
	for src_v in sources:
		var src: Dictionary = src_v
		var center_cell: Vector2i = world_to_cell(src["pos"])
		var radius_cells: int = int(ceilf(float(src["radius"])))
		for dz in range(-radius_cells, radius_cells + 1):
			for dx in range(-radius_cells, radius_cells + 1):
				var cell: Vector2i = center_cell + Vector2i(dx, dz)
				var world := cell_center_2d(cell)
				if _terrain != null and not _terrain.is_inside_bounds(world.x, world.y):
					continue
				var dist: float = Vector2(world.x - src["pos"].x, world.y - src["pos"].z).length()
				if dist > float(src["radius"]):
					continue
				var falloff: float = 1.0 - dist / maxf(float(src["radius"]), 0.1)
				var gain: float = float(src["per_day"]) * days * falloff
				_write_field(cell, "poll", clampf(_read_field(cell, "poll") + gain, 0.0, poll_max))


func _is_near_water(cell: Vector2i, world: Vector2, radius: int) -> bool:
	## 邻近水域判定：临海（高度接近海平面）或半径内地表类型为 water
	if _terrain == null:
		return false
	if _terrain.get_height(world.x, world.y) <= TerrainWorld.SEA_LEVEL + 0.5:
		return true
	# 当前地块类型表无 water 时直接结束（临海已由高度判定；跳过 paint 查询与 25 格邻域扫描）
	if not TerrainWorld.PAINT_TYPES.has("water"):
		return false
	if _terrain.get_paint_type_at(world.x, world.y) == "water":
		return true
	for dz in range(-radius, radius + 1):
		for dx in range(-radius, radius + 1):
			if dx == 0 and dz == 0:
				continue
			var px: float = world.x + float(dx)
			var pz: float = world.y + float(dz)
			if _terrain.get_paint_type_at(px, pz) == "water":
				return true
	return false


func _apply_transitions(cell: Vector2i, world: Vector2, rules: Dictionary) -> bool:
	## 通用转换规则：条件满足按天累计（sustain_months × days_per_month），中断清零，达成即转换
	var transitions = rules.get("transitions", [])
	if not (transitions is Array) or (transitions as Array).is_empty():
		return false
	var type_now: String = _terrain.get_paint_type_at(world.x, world.y)
	var progress: Dictionary = _transition_days.get(cell, {})
	var changed := false
	for rule_v in transitions:
		if not (rule_v is Dictionary):
			continue
		var rule: Dictionary = rule_v
		var tid := str(rule.get("id", ""))
		if tid.is_empty():
			continue
		var from_type := str(rule.get("from", "")).trim_prefix("terrain.")
		if type_now != from_type:
			progress.erase(tid)
			continue
		if _conditions_met(rule.get("requires", {}), cell):
			var days_per_month: float = float(rules.get("days_per_month", 30.0))
			var need := float(rule.get("sustain_months", 0.0)) * days_per_month
			var acc: float = float(progress.get(tid, 0.0)) + 1.0
			if acc >= need:
				var to_type := str(rule.get("to", "")).trim_prefix("terrain.")
				# 批量模式：写 paint + 挂起，由 tick_daily 末尾 flush_paint_edits 统一重建
				if type_now != to_type and _terrain.set_paint_at(world.x, world.y, to_type, false):
					progress.erase(tid)
					changed = true
				else:
					progress[tid] = acc
			else:
				progress[tid] = acc
		else:
			progress.erase(tid)
	if progress.is_empty():
		_transition_days.erase(cell)
	else:
		_transition_days[cell] = progress
	return changed


func _conditions_met(requires_v, cell: Vector2i) -> bool:
	## requires 通用字段比较（water_retention_min / moisture_max / pollution_min / fertility_* / terrain）
	if not (requires_v is Dictionary):
		return true
	var req: Dictionary = requires_v
	for key in req.keys():
		var val = req[key]
		if key == "terrain":
			var world := cell_center_2d(cell)
			if _terrain == null or _terrain.get_paint_type_at(world.x, world.y) != str(val).trim_prefix("terrain."):
				return false
			continue
		var spec = REQUIRE_FIELDS.get(key, null)
		if spec == null:
			continue
		var field: String = spec[0]
		var value: float = _read_field(cell, field)
		if spec[1] == "min" and value < float(val):
			return false
		if spec[1] == "max" and value > float(val):
			return false
	return true


func get_transition_progress(cell: Vector2i) -> Dictionary:
	## 转换进度（测试/UI 读取）：{ transition_id: 累计天数 }
	return _transition_days.get(cell, {}).duplicate()


func get_transition_days_total() -> int:
	return _transition_days.size()


# ============================================================
# 建筑占用
# ============================================================

func get_occupant(cell: Vector2i) -> String:
	return String(_occupancy.get(cell, ""))


func is_occupied(cell: Vector2i) -> bool:
	return _occupancy.has(cell)


func occupy_cells(cells: Array, building_id: String) -> void:
	for cell in cells:
		_occupancy[Vector2i(cell)] = building_id


func free_cells(cells: Array) -> void:
	for cell in cells:
		_occupancy.erase(Vector2i(cell))


func clear_occupancy() -> void:
	_occupancy.clear()


# ============================================================
# 网格线（批量建造）
# ============================================================

func line_cells(from_cell: Vector2i, to_cell: Vector2i, max_cells: int = 64) -> Array:
	## Bresenham 直线：返回 from→to 经过的所有格子（含两端，最多 max_cells 格）
	var cells: Array = []
	var x0: int = from_cell.x
	var z0: int = from_cell.y
	var x1: int = to_cell.x
	var z1: int = to_cell.y
	var dx: int = absi(x1 - x0)
	var dz: int = absi(z1 - z0)
	var sx: int = 1 if x0 < x1 else -1
	var sz: int = 1 if z0 < z1 else -1
	var err: int = dx - dz
	while true:
		cells.append(Vector2i(x0, z0))
		if cells.size() >= max_cells:
			break
		if x0 == x1 and z0 == z1:
			break
		var e2: int = err * 2
		if e2 > -dz:
			err -= dz
			x0 += sx
		if e2 < dx:
			err += dx
			z0 += sz
	return cells


# ============================================================
# 生成 / 持久化
# ============================================================

func get_chunk_cell_arrays(chunk_coords: Vector2i) -> Dictionary:
	## 供地形区块顶点着色直接读取湿度/污染数组（只生成一次该块）
	return _ensure_chunk(chunk_coords)


func _chunk_coords(cell: Vector2i) -> Vector2i:
	return Vector2i(int(floor(float(cell.x) / float(CHUNK_SIZE))), int(floor(float(cell.y) / float(CHUNK_SIZE))))


func _local_index(cell: Vector2i) -> int:
	var lx: int = posmod(cell.x, CHUNK_SIZE)
	var lz: int = posmod(cell.y, CHUNK_SIZE)
	return lz * CHUNK_SIZE + lx


func _ensure_chunk(chunk_coords: Vector2i) -> Dictionary:
	if _chunks.has(chunk_coords):
		return _chunks[chunk_coords]
	var fert: PackedFloat32Array = PackedFloat32Array()
	var moist: PackedFloat32Array = PackedFloat32Array()
	var poll: PackedFloat32Array = PackedFloat32Array()
	fert.resize(CHUNK_SIZE * CHUNK_SIZE)
	moist.resize(CHUNK_SIZE * CHUNK_SIZE)
	poll.resize(CHUNK_SIZE * CHUNK_SIZE)
	for lz in CHUNK_SIZE:
		for lx in CHUNK_SIZE:
			var cell: Vector2i = Vector2i(chunk_coords.x * CHUNK_SIZE + lx, chunk_coords.y * CHUNK_SIZE + lz)
			var idx: int = lz * CHUNK_SIZE + lx
			var world := cell_center_2d(cell)
			var base: Vector3 = _generate_cell_values(cell, world)
			fert[idx] = base.x
			moist[idx] = base.y
			poll[idx] = base.z
			# 覆盖值优先（跨会话保留的修改）
			if _overrides.has(cell):
				var ov: Dictionary = _overrides[cell]
				if ov.has("fert"):
					fert[idx] = float(ov["fert"])
				if ov.has("moist"):
					moist[idx] = float(ov["moist"])
				if ov.has("poll"):
					poll[idx] = float(ov["poll"])
	var chunk: Dictionary = {"fert": fert, "moist": moist, "poll": poll}
	_chunks[chunk_coords] = chunk
	return chunk


func _generate_cell_values(cell: Vector2i, world: Vector2) -> Vector3:
	## 确定性生成：地表类型给基础值，噪声给斑块差异，靠近海平面更湿润
	## （保水度为派生值：地形类型默认 + 噪声，见 get_water_retention_cell）
	var wx: float = world.x
	var wz: float = world.y
	var paint_index: int = _terrain.get_paint_index_at(wx, wz) if _terrain != null else 0
	var safe_idx: int = clampi(paint_index, 0, PAINT_FERTILITY.size() - 1)
	var base_fert: float = PAINT_FERTILITY[safe_idx]
	var base_moist: float = PAINT_MOISTURE[safe_idx]
	var height: float = _terrain.get_height(wx, wz) if _terrain != null else 0.0
	var lowland: float = clampf(1.0 - (height - (TerrainWorld.SEA_LEVEL + 0.5)) / 10.0, 0.0, 1.0)
	var nf: float = _fert_noise.get_noise_2d(wx, wz)			# -1..1
	var nm: float = _moist_noise.get_noise_2d(wx, wz)
	var fert: float = clampf(base_fert * 0.82 + 10.0 + nf * 12.0 + lowland * 5.0, 0.0, 100.0)
	var moist: float = clampf((base_moist + lowland * 42.0 + nm * 10.0) * 1.0, 0.0, _moisture_max())
	return Vector3(fert, moist, 0.0)


func _default_retention(wx: float, wz: float, type_name: String) -> float:
	## 保水度默认值：terrains JSON `water_retention`（MOD 可覆盖），缺失按地表类型回退
	if _terrain != null and DataRegistry.is_ready():
		var data: Dictionary = DataRegistry.get_terrain(type_name)
		if not data.is_empty() and data.has("water_retention"):
			return clampf(float(data["water_retention"]), 0.0, 100.0)
	var paint_index: int = _terrain.get_paint_index_at(wx, wz) if _terrain != null else 0
	return PAINT_RETENTION[clampi(paint_index, 0, PAINT_RETENTION.size() - 1)]


func get_save_snapshot() -> Dictionary:
	## 只保存被修改过的格子属性与转换进度（默认值由种子确定性重建）
	## v2：cells = [x, z, fert, moist, ret, poll]（-1 表示该字段未修改）；v1 的 0-1 湿度读档时自动换算
	var cells: Array = []
	for cell in _overrides.keys():
		var ov: Dictionary = _overrides[cell]
		cells.append([
			cell.x, cell.y,
			float(ov.get("fert", -1.0)), float(ov.get("moist", -1.0)),
			float(ov.get("ret", -1.0)), float(ov.get("poll", -1.0)),
		])
	var progress: Dictionary = {}
	for cell in _transition_days.keys():
		var dict_v = _transition_days[cell]
		if dict_v is Dictionary and not (dict_v as Dictionary).is_empty():
			progress["%d,%d" % [cell.x, cell.y]] = (dict_v as Dictionary).duplicate(true)
	return {"version": 2, "cells": cells, "transitions": progress}


func restore_from_snapshot(snapshot: Dictionary) -> void:
	## 恢复被修改过的格子属性；-1 表示该字段未修改；v1 快照（0-1 湿度）自动 ×100
	if not (snapshot is Dictionary):
		return
	var version := int(snapshot.get("version", 1))
	var cells: Array = snapshot.get("cells", [])
	for entry in cells:
		if not (entry is Array) or (entry as Array).size() < 4:
			continue
		var cell: Vector2i = Vector2i(int(entry[0]), int(entry[1]))
		var ov: Dictionary = _overrides.get(cell, {})
		var fert: float = float(entry[2])
		var moist: float = float(entry[3])
		if moist >= 0.0 and moist <= 1.0 and version < 2:
			moist *= 100.0		# v1 湿度为 0-1，换算到 0-250 制
		if fert >= 0.0:
			ov["fert"] = clampf(fert, 0.0, 100.0)
		if moist >= 0.0:
			ov["moist"] = clampf(moist, 0.0, _moisture_max())
		if (entry as Array).size() >= 5 and float(entry[4]) >= 0.0:
			ov["ret"] = clampf(float(entry[4]), 0.0, 100.0)
		if (entry as Array).size() >= 6 and float(entry[5]) >= 0.0:
			ov["poll"] = clampf(float(entry[5]), 0.0, 100.0)
		if not ov.is_empty():
			_overrides[cell] = ov
	# 转换进度恢复
	var progress: Dictionary = snapshot.get("transitions", {})
	if progress is Dictionary:
		for key in (progress as Dictionary).keys():
			var parts: PackedStringArray = String(key).split(",")
			if parts.size() != 2:
				continue
			var dict_v = (progress as Dictionary)[key]
			if dict_v is Dictionary:
				_transition_days[Vector2i(int(parts[0]), int(parts[1]))] = dict_v
	# 使已生成的块重新读取覆盖值
	for chunk_coords in _chunks.keys():
		var chunk: Dictionary = _chunks[chunk_coords]
		var fert_arr: PackedFloat32Array = chunk["fert"]
		var moist_arr: PackedFloat32Array = chunk["moist"]
		var poll_arr: PackedFloat32Array = chunk["poll"]
		for lz in CHUNK_SIZE:
			for lx in CHUNK_SIZE:
				var cell: Vector2i = Vector2i(chunk_coords.x * CHUNK_SIZE + lx, chunk_coords.y * CHUNK_SIZE + lz)
				if not _overrides.has(cell):
					continue
				var ov: Dictionary = _overrides[cell]
				var idx: int = lz * CHUNK_SIZE + lx
				if ov.has("fert"):
					fert_arr[idx] = float(ov["fert"])
				if ov.has("moist"):
					moist_arr[idx] = float(ov["moist"])
				if ov.has("poll"):
					poll_arr[idx] = float(ov["poll"])
		chunk["fert"] = fert_arr
		chunk["moist"] = moist_arr
		chunk["poll"] = poll_arr
