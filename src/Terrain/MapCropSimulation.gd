extends Node
class_name MapCropSimulation
## 全图作物分块数据模拟（worldgen.map_simulation 数据驱动）
##
## 职责：
## ① 按 32m 区块确定性生成整张地图的乡村/野外作物数据（非节点），进入世界后按帧预算补齐；
## ② 每个模拟 tick 把非空区块交给 WorkerThreadPool 多线程并发更新（发芽/生长/温度与干旱应激/自然死亡/埋种）；
## ③ 玩家周围区块由 Main3D 区域内容生成时认领（claim_chunk_for_render）并实例化为 WorldProp 节点渲染与交互，
##    其余区块仅保存数据、不渲染节点，确保数据全图实时计算而渲染只在角色周围；
## ④ 自然死亡通知主线程统一广播 EventBus crop_temp_death，死亡后成熟作物自动埋种等待发芽条件。

var terrain_world: TerrainWorld = null
var map_grid: MapGrid = null
var player: Node3D = null
var time_system: TimeSystem = null
var cell_temperature: CellTemperatureSystem = null	## 单元格温度系统（后台记录按各格热配置与外部气温演化）

var _cfg: Dictionary = {}
var _enabled: bool = false
var _tick_seconds: float = 0.2
var _gen_budget_usec: int = 3500
var _tasks_per_group: int = 0
var _region_cfg: Dictionary = {}
var _plant_params: Dictionary = {}
var _plant_env: Dictionary = {}

var _chunks: Dictionary = {}			## Vector2i → { "records": Array, "deaths": Array }
var _claimed: Dictionary = {}			## Vector2i → true（已由 Main3D 区域内容认领生成节点）
var _gen_queue: Array[Vector2i] = []
var _gen_cursor: int = 0
var _sim_accum: float = 0.0
var _sim_in_flight: bool = false
var _sim_group_id: int = -1
var _task_chunks: Array = []
var _task_indices: Array = []
var _task_dt: float = 0.0
var _task_env: Dictionary = {}


func _ready() -> void:
	add_to_group("map_crop_simulation")
	_load_config()
	_build_plant_params()
	_build_gen_queue()


func _exit_tree() -> void:
	_wait_sim_if_needed()


func _load_config() -> void:
	var cfg_v = DataRegistry.get_data("worldgen", "worldgen.map_simulation")
	_cfg = cfg_v if cfg_v is Dictionary else {}
	_enabled = bool(_cfg.get("enabled", true))
	_tick_seconds = maxf(float(_cfg.get("tick_seconds", 0.2)), 0.02)
	_gen_budget_usec = maxi(int(_cfg.get("generation_budget_usec", 3500)), 500)
	_tasks_per_group = int(_cfg.get("tasks_per_group", 0))
	var rc_v = DataRegistry.get_data("worldgen", "worldgen.region_content")
	_region_cfg = rc_v if rc_v is Dictionary else {}
	var env_v = DataRegistry.get_data("worldgen", "worldgen.environment.default")
	_plant_env = env_v if env_v is Dictionary else {}


func _temp_bounds(plant: Dictionary) -> Dictionary:
	var t_v = plant.get("temperature", {})
	var t: Dictionary = t_v if t_v is Dictionary else {}
	var tmin: float = float(t.get("min", -10.0))
	var tmax: float = float(t.get("max", 45.0))
	if tmax <= tmin:
		tmax = tmin + 1.0
	var span: float = tmax - tmin
	var gmin: float = float(t.get("growth_min", tmin + span * 0.25))
	var gmax: float = float(t.get("growth_max", tmax - span * 0.25))
	gmin = clampf(gmin, tmin, tmax)
	gmax = clampf(gmax, tmin, tmax)
	if gmax <= gmin:
		gmin = tmin
		gmax = tmax
	return {"min": tmin, "max": tmax, "growth_min": gmin, "growth_max": gmax}


func _build_plant_params() -> void:
	_plant_params.clear()
	var env: Dictionary = _plant_env
	for plant_v in DataRegistry.get_all("plants"):
		if not (plant_v is Dictionary):
			continue
		var plant: Dictionary = plant_v
		var pid: String = str(plant.get("id", ""))
		if pid.is_empty():
			continue
		var tb: Dictionary = _temp_bounds(plant)
		var g_v = plant.get("germination", {})
		var g: Dictionary = g_v if g_v is Dictionary else {}
		_plant_params[pid] = {
			"name": I18nManager.data_display_name(plant, "game.crop"),
			"growth_time": maxf(float(plant.get("growth_time", 60.0)), 0.01),
			"hp": maxf(float(plant.get("hp", 10.0)), 0.01),
			"needs_water": bool(plant.get("needs_water", false)),
			"t_min": float(tb["min"]),
			"t_max": float(tb["max"]),
			"g_min": float(tb["growth_min"]),
			"g_max": float(tb["growth_max"]),
			"germ_t_min": float(g.get("temp_min", tb["min"])),
			"germ_t_max": float(g.get("temp_max", tb["max"])),
			"germ_moist_min": float(g.get("moisture_min", env.get("plant_germination_moisture_min", 15.0))),
			"germ_time": maxf(float(g.get("time", env.get("plant_germination_time_seconds", 8.0))), 0.01),
			"edge_mult": float(env.get("plant_growth_edge_mult", 0.2)),
			"cold_dmg": float(env.get("plant_cold_damage_per_sec", 1.2)),
			"heat_dmg": float(env.get("plant_heat_damage_per_sec", 1.2)),
			"full_delta": maxf(float(env.get("plant_temp_full_damage_delta_c", 8.0)), 0.1),
			"regen": float(env.get("plant_temp_regen_per_sec", 0.4)),
			"drought_th": float(env.get("plant_drought_moisture_threshold", 5.0)),
			"drought_dmg": float(env.get("plant_drought_damage_per_sec", 0.8)),
		}


# ---------- 确定性乡村作物数据生成（与 Main3D 区域内容同格点公式） ----------

func _region_hash01(gx: int, gz: int, salt: int) -> float:
	var seed_value: int = terrain_world.world_seed if terrain_world != null else 0
	var h: int = (gx * 73856093) ^ (gz * 19349663) ^ ((seed_value + salt) * 83492791)
	h = h & 0x7FFFFFFF
	h = ((h ^ (h >> 13)) * 1274126177) & 0x7FFFFFFF
	h = h ^ (h >> 16)
	return float(h & 0xFFFFFF) / 16777216.0


func _region_cell_pos(gx: int, gz: int, cell: float, salt: int, jitter_ratio: float) -> Vector2:
	var cx: float = (float(gx) + 0.5) * cell
	var cz: float = (float(gz) + 0.5) * cell
	var jx: float = (_region_hash01(gx, gz, salt + 1) - 0.5) * 2.0 * jitter_ratio * cell
	var jz: float = (_region_hash01(gx, gz, salt + 2) - 0.5) * 2.0 * jitter_ratio * cell
	return Vector2(cx + jx, cz + jz)


func _region_pick_weighted_id(entries: Array, roll: float) -> String:
	var total: float = 0.0
	for entry in entries:
		if entry is Dictionary:
			total += maxf(float((entry as Dictionary).get("weight", 1.0)), 0.0)
	if total <= 0.0:
		return ""
	var r: float = clampf(roll, 0.0, 0.999999) * total
	var acc: float = 0.0
	for entry in entries:
		if not (entry is Dictionary):
			continue
		var w: float = maxf(float((entry as Dictionary).get("weight", 1.0)), 0.0)
		acc += w
		if r < acc:
			return str((entry as Dictionary).get("id", ""))
	return ""


func _build_gen_queue() -> void:
	_gen_queue.clear()
	_gen_cursor = 0
	if terrain_world == null:
		return
	var x0: int = 0
	var x1: int = -1
	var z0: int = 0
	var z1: int = -1
	if terrain_world.has_bounds():
		var max_c: Vector2i = terrain_world.get_max_chunk_coords()
		x0 = 0
		x1 = max_c.x
		z0 = 0
		z1 = max_c.y
	else:
		var rect: Rect2 = terrain_world.get_world_rect()
		x0 = int(floor(rect.position.x / float(TerrainWorld.CHUNK_SIZE)))
		z0 = int(floor(rect.position.y / float(TerrainWorld.CHUNK_SIZE)))
		x1 = int(floor((rect.position.x + rect.size.x) / float(TerrainWorld.CHUNK_SIZE)))
		z1 = int(floor((rect.position.y + rect.size.y) / float(TerrainWorld.CHUNK_SIZE)))
	var center: Vector2i = Vector2i.ZERO
	if player != null and is_instance_valid(player):
		center = Vector2i(
			int(floor(player.global_position.x / float(TerrainWorld.CHUNK_SIZE))),
			int(floor(player.global_position.z / float(TerrainWorld.CHUNK_SIZE))))
	var coords_list: Array[Vector2i] = []
	for cz in range(z0, z1 + 1):
		for cx in range(x0, x1 + 1):
			var coords: Vector2i = Vector2i(cx, cz)
			if _chunks.has(coords) or _claimed.has(coords):
				continue
			coords_list.append(coords)
	# 优先生成玩家附近区块（全图状态仍会随后补齐）
	coords_list.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return (a - center).length_squared() < (b - center).length_squared())
	_gen_queue = coords_list


func _generate_chunk_records(coords: Vector2i) -> void:
	if terrain_world == null or _claimed.has(coords) or _chunks.has(coords):
		return
	var records: Array = []
	var village_v = _region_cfg.get("village", {})
	if village_v is Dictionary and bool((village_v as Dictionary).get("enabled", true)):
		var village: Dictionary = village_v
		var crop_ids_v = village.get("crop_ids", [])
		var crop_ids: Array = crop_ids_v if crop_ids_v is Array else []
		var fdensity: float = clampf(float(village.get("field_density", 0.42)), 0.0, 1.0)
		if fdensity > 0.0 and not crop_ids.is_empty():
			var cs: int = TerrainWorld.CHUNK_SIZE
			var base_x: int = coords.x * cs
			var base_z: int = coords.y * cs
			var min_x: float = float(base_x)
			var min_z: float = float(base_z)
			var max_x: float = float(base_x + cs)
			var max_z: float = float(base_z + cs)
			var base_off: int = int(_region_cfg.get("seed_offset", 3301))
			var fcell: float = maxf(float(village.get("field_cell_size", 13.0)), 4.0)
			var patch_n: int = clampi(int(village.get("patch_size", 3)), 1, 8)
			var crop_spacing: float = maxf(float(village.get("crop_spacing", 1.8)), 0.8)
			var half: float = float(patch_n - 1) * crop_spacing * 0.5
			var fsalt: int = base_off + 301
			var gx0: int = int(floor(min_x / fcell)) - 1
			var gx1: int = int(floor((max_x - 0.001) / fcell)) + 1
			var gz0: int = int(floor(min_z / fcell)) - 1
			var gz1: int = int(floor((max_z - 0.001) / fcell)) + 1
			for gz in range(gz0, gz1 + 1):
				for gx in range(gx0, gx1 + 1):
					var p: Vector2 = _region_cell_pos(gx, gz, fcell, fsalt, 0.28)
					if p.x - half < min_x or p.x + half >= max_x or p.y - half < min_z or p.y + half >= max_z:
						continue
					if not terrain_world.is_inside_bounds(p.x - half, p.y - half) or not terrain_world.is_inside_bounds(p.x + half, p.y + half):
						continue
					if _region_hash01(gx, gz, fsalt + 3) > fdensity:
						continue
					if terrain_world.get_region_at(p.x, p.y) != "village":
						continue
					var hcenter: float = terrain_world.get_height(p.x, p.y)
					if hcenter < TerrainWorld.SEA_LEVEL + 0.55:
						continue
					var cid: String = _region_pick_weighted_id(crop_ids, _region_hash01(gx, gz, fsalt + 4))
					if cid.is_empty() or not _plant_params.has(cid):
						continue
					var pcfg: Dictionary = _plant_params[cid]
					for iz in patch_n:
						for ix in patch_n:
							var cx: float = p.x + (float(ix) - float(patch_n - 1) * 0.5) * crop_spacing
							var cz: float = p.y + (float(iz) - float(patch_n - 1) * 0.5) * crop_spacing
							if not terrain_world.is_inside_bounds(cx, cz):
								continue
							if terrain_world.get_region_at(cx, cz) != "village":
								continue
							var hc: float = terrain_world.get_height(cx, cz)
							if hc < TerrainWorld.SEA_LEVEL + 0.45:
								continue
							# 后台数据不强制构建整张 MapGrid 区块（避免全图惰性网格造成启动/帧预算卡顿）；默认湿润基线，
							# 玩家附近区块认领实例化后节点改走真实 MapGrid 土壤湿度；本地温度按该格热配置随外部气温演化
							var moist: float = 50.0
							var profile: Array = []
							var cell_temp_now: float = time_system.get_current_temperature() if time_system != null else 20.0
							if cell_temperature != null:
								profile = cell_temperature.get_profile_at_world(cx, cz, moist)
								cell_temp_now = CellTemperatureSystem.target_temperature_static(
									cell_temperature.get_external_temperature(), profile, cell_temperature.get_worker_model_params())
							records.append({
								"pid": cid,
								"x": cx,
								"z": cz,
								"hp": float(pcfg.get("hp", 10.0)),
								"growth": float(pcfg.get("growth_time", 60.0)),
								"mature": true,
								"germinated": true,
								"germ_timer": 0.0,
								"buried": false,
								"ts": "",
								"moist": moist,
								"cell_temp": cell_temp_now,
								"profile": profile,
							})
	if not records.is_empty():
		_chunks[coords] = {"records": records, "deaths": []}


func _process_gen() -> void:
	if _gen_cursor >= _gen_queue.size():
		return
	var start_us: int = Time.get_ticks_usec()
	while _gen_cursor < _gen_queue.size():
		var coords: Vector2i = _gen_queue[_gen_cursor]
		_gen_cursor += 1
		if _claimed.has(coords) or _chunks.has(coords):
			continue
		_generate_chunk_records(coords)
		if Time.get_ticks_usec() - start_us >= _gen_budget_usec:
			break


# ---------- 分块多线程模拟 ----------

func _process(delta: float) -> void:
	if not _enabled or terrain_world == null:
		return
	if _sim_in_flight:
		_poll_sim_tick()
		_sim_accum = minf(_sim_accum + delta, _tick_seconds * 4.0)
		return
	_process_gen()
	_sim_accum += delta
	if _sim_accum >= _tick_seconds:
		_submit_sim_tick(_sim_accum)
		_sim_accum = 0.0


func _submit_sim_tick(dt: float) -> void:
	_task_chunks.clear()
	_task_indices.clear()
	for coords_v in _chunks.keys():
		var coords: Vector2i = coords_v
		var cd_v = _chunks[coords]
		if not (cd_v is Dictionary):
			continue
		var recs_v = (cd_v as Dictionary).get("records", [])
		if not (recs_v is Array) or (recs_v as Array).is_empty():
			continue
		_task_chunks.append(cd_v)
		_task_indices.append(coords)
	if _task_chunks.is_empty():
		return
	_task_dt = dt
	var air_temp: float = time_system.get_current_temperature() if time_system != null else 20.0
	var cell_model: Dictionary = {}
	if cell_temperature != null:
		air_temp = cell_temperature.get_external_temperature()
		cell_model = cell_temperature.get_worker_model_params()
	_task_env = {
		"air_temperature": air_temp,
		"cell_model": cell_model,
		"scale": GameManager.game_time_scale,
		"weather_growth": time_system.get_weather_plant_growth_mult() if time_system != null else 1.0,
	}
	var tasks: int = _tasks_per_group if _tasks_per_group > 0 else -1
	_sim_group_id = WorkerThreadPool.add_group_task(Callable(self, "_worker_update_chunk"), _task_chunks.size(), tasks, false, "map_crop_sim")
	_sim_in_flight = true


func _worker_update_chunk(index: int) -> void:
	if index < 0 or index >= _task_chunks.size():
		return
	var cd_v = _task_chunks[index]
	if not (cd_v is Dictionary):
		return
	var chunk: Dictionary = cd_v
	var recs_v = chunk.get("records", [])
	var recs: Array = recs_v if recs_v is Array else []
	var out: Array = []
	var deaths: Array = []
	var dt: float = _task_dt
	var env: Dictionary = _task_env
	for rec_v in recs:
		if not (rec_v is Dictionary):
			continue
		if _simulate_record(rec_v as Dictionary, dt, env, deaths):
			out.append(rec_v)
	chunk["records"] = out
	chunk["deaths"] = deaths


func _sim_temp_growth_mult(p: Dictionary, temp: float) -> float:
	var tmin: float = float(p.get("t_min", -10.0))
	var tmax: float = float(p.get("t_max", 45.0))
	if temp < tmin or temp > tmax:
		return 0.0
	var edge: float = float(p.get("edge_mult", 0.2))
	var gmin: float = float(p.get("g_min", tmin))
	var gmax: float = float(p.get("g_max", tmax))
	if temp < gmin:
		return lerpf(edge, 1.0, inverse_lerp(tmin, gmin, temp))
	if temp > gmax:
		return lerpf(1.0, edge, inverse_lerp(gmax, tmax, temp))
	return 1.0


func _simulate_record(rec: Dictionary, dt: float, env: Dictionary, deaths: Array) -> bool:
	## 纯数据更新（Worker 线程安全：不访问场景树/节点/信号，只改本记录并向本块 deaths 追加事件）
	var pid: String = str(rec.get("pid", ""))
	var p_v = _plant_params.get(pid, null)
	if not (p_v is Dictionary):
		return false
	var p: Dictionary = p_v
	var temp: float = float(env.get("air_temperature", 20.0))
	var profile_v = rec.get("profile", null)
	if profile_v is Array and (profile_v as Array).size() >= 5:
		var cell_model_v = env.get("cell_model", null)
		var cell_model: Dictionary = cell_model_v if cell_model_v is Dictionary else {}
		var ct: float = CellTemperatureSystem.step_temperature_static(
			float(rec.get("cell_temp", temp)), profile_v as Array, temp, dt, cell_model)
		rec["cell_temp"] = ct
		temp = ct
	var scale: float = float(env.get("scale", 1.0))
	var weather: float = float(env.get("weather_growth", 1.0))
	var max_hp: float = float(p.get("hp", 10.0))
	if not bool(rec.get("germinated", false)):
		# 未发芽/埋种：温度与土壤湿度都满足才累计发芽计时
		var moist0: float = float(rec.get("moist", 50.0))
		if temp >= float(p.get("germ_t_min", 0.0)) and temp <= float(p.get("germ_t_max", 40.0)) \
				and moist0 >= float(p.get("germ_moist_min", 15.0)):
			var gt: float = float(rec.get("germ_timer", 0.0)) + dt * scale
			if gt >= float(p.get("germ_time", 8.0)):
				rec["germinated"] = true
				rec["buried"] = false
				rec["germ_timer"] = 0.0
				rec["growth"] = 0.0
				rec["mature"] = false
				rec["hp"] = max_hp
				rec["ts"] = ""
			else:
				rec["germ_timer"] = gt
		return true
	var hp: float = float(rec.get("hp", max_hp))
	var tmin: float = float(p.get("t_min", -10.0))
	var tmax: float = float(p.get("t_max", 45.0))
	var status: String = ""
	var rate: float = 0.0
	if temp < tmin:
		rate = float(p.get("cold_dmg", 1.2)) * (1.0 + clampf((tmin - temp) / float(p.get("full_delta", 8.0)), 0.0, 1.0))
		status = "cold"
	elif temp > tmax:
		rate = float(p.get("heat_dmg", 1.2)) * (1.0 + clampf((temp - tmax) / float(p.get("full_delta", 8.0)), 0.0, 1.0))
		status = "heat"
	elif bool(p.get("needs_water", false)):
		var dry: float = float(p.get("drought_th", 5.0))
		var moist: float = float(rec.get("moist", 50.0))
		if moist < dry:
			rate = float(p.get("drought_dmg", 0.8)) * (1.0 + clampf((dry - moist) / maxf(dry, 0.1), 0.0, 1.0))
			status = "drought"
	if not status.is_empty():
		rec["ts"] = status
		hp -= rate * dt
		if hp <= 0.0:
			var was_mature: bool = bool(rec.get("mature", false))
			deaths.append({
				"name": str(p.get("name", pid)),
				"cause": status,
				"position": Vector3(float(rec.get("x", 0.0)), 0.0, float(rec.get("z", 0.0))),
				"mature": was_mature,
				"buried_seed": was_mature,
				"plant_id": pid,
			})
			if was_mature:
				# 成熟自然死亡：不掉落物品，自动埋一颗种子等待发芽条件
				rec["buried"] = true
				rec["germinated"] = false
				rec["germ_timer"] = 0.0
				rec["growth"] = 0.0
				rec["mature"] = false
				rec["hp"] = max_hp
				rec["ts"] = ""
				return true
			return false
		rec["hp"] = hp
		return true
	if str(rec.get("ts", "")) != "":
		rec["ts"] = ""
	if hp < max_hp:
		hp = minf(max_hp, hp + float(p.get("regen", 0.4)) * dt)
		rec["hp"] = hp
	if not bool(rec.get("mature", false)):
		var tmult: float = _sim_temp_growth_mult(p, temp)
		var health_factor: float = 0.5 + 0.5 * clampf(hp / maxf(max_hp, 0.001), 0.0, 1.0)
		var gp: float = float(rec.get("growth", 0.0)) + dt * scale * weather * tmult * health_factor
		rec["growth"] = gp
		if gp >= float(p.get("growth_time", 60.0)):
			rec["mature"] = true
	return true


func _poll_sim_tick() -> void:
	if not _sim_in_flight:
		return
	var total: int = _task_chunks.size()
	if total > 0 and WorkerThreadPool.get_group_processed_element_count(_sim_group_id) < total:
		return
	WorkerThreadPool.wait_for_group_task_completion(_sim_group_id)
	_sim_in_flight = false
	_apply_sim_results()
	_sim_group_id = -1


func _apply_sim_results() -> void:
	for i in _task_chunks.size():
		var cd_v = _task_chunks[i]
		if not (cd_v is Dictionary):
			continue
		var chunk: Dictionary = cd_v
		var deaths_v = chunk.get("deaths", [])
		chunk["deaths"] = []
		if not (deaths_v is Array):
			continue
		for d_v in (deaths_v as Array):
			if d_v is Dictionary:
				EventBus.emit("crop_temp_death", d_v)
	_task_chunks.clear()
	_task_indices.clear()


func _wait_sim_if_needed() -> void:
	if not _sim_in_flight:
		return
	WorkerThreadPool.wait_for_group_task_completion(_sim_group_id)
	_sim_in_flight = false
	_apply_sim_results()
	_sim_group_id = -1


func force_simulate_now(dt: float) -> void:
	## 测试/调试：同步推进一次全图分块模拟（等待线程完成后处理死亡事件）
	_wait_sim_if_needed()
	_submit_sim_tick(maxf(dt, 0.001))
	_wait_sim_if_needed()


# ---------- 渲染区块认领 / 存档 ----------

func claim_chunk_for_render(coords: Vector2i) -> Dictionary:
	## 玩家附近区块进入区域内容生成：移出后台模拟并把当前数据记录交给 Main3D 实例化为可见节点
	var res: Dictionary = {"claimed": false, "records": []}
	if not _enabled or terrain_world == null:
		return res
	if _claimed.has(coords):
		return res
	_wait_sim_if_needed()
	res["claimed"] = true
	if not _chunks.has(coords):
		_generate_chunk_records(coords)
	if _chunks.has(coords):
		var cd_v = _chunks[coords]
		if cd_v is Dictionary:
			var recs_v = (cd_v as Dictionary).get("records", [])
			if recs_v is Array:
				res["records"] = recs_v
		_chunks.erase(coords)
	_claimed[coords] = true
	return res


func mark_claimed(coords: Vector2i) -> void:
	## 已由存档实体恢复/区域内容生成的区块不再后台生成数据
	_claimed[coords] = true
	_chunks.erase(coords)


func mark_claimed_from_flags(flags: Dictionary) -> void:
	for key_v in flags.keys():
		var key: String = str(key_v)
		if not key.begins_with("region_done:"):
			continue
		var parts: PackedStringArray = key.substr("region_done:".length()).split(",")
		if parts.size() == 2:
			_claimed[Vector2i(int(parts[0]), int(parts[1]))] = true
			_chunks.erase(Vector2i(int(parts[0]), int(parts[1])))


func get_save_snapshot() -> Dictionary:
	_wait_sim_if_needed()
	var claimed_out: Array = []
	for coords_v in _claimed.keys():
		var coords: Vector2i = coords_v
		claimed_out.append([coords.x, coords.y])
	var chunks_out: Array = []
	for coords_v in _chunks.keys():
		var coords2: Vector2i = coords_v
		var cd_v = _chunks[coords2]
		if not (cd_v is Dictionary):
			continue
		var recs_v = (cd_v as Dictionary).get("records", [])
		if not (recs_v is Array) or (recs_v as Array).is_empty():
			continue
		var compact: Array = []
		for rec_v in (recs_v as Array):
			if not (rec_v is Dictionary):
				continue
			var rec: Dictionary = rec_v
			var prof_v = rec.get("profile", [])
			compact.append([
				str(rec.get("pid", "")), float(rec.get("x", 0.0)), float(rec.get("z", 0.0)),
				float(rec.get("hp", 0.0)), float(rec.get("growth", 0.0)),
				bool(rec.get("mature", false)), bool(rec.get("germinated", false)),
				float(rec.get("germ_timer", 0.0)), bool(rec.get("buried", false)),
				str(rec.get("ts", "")), float(rec.get("moist", 50.0)),
				float(rec.get("cell_temp", 50.0)),
				(prof_v as Array).duplicate() if prof_v is Array else [],
			])
		chunks_out.append([coords2.x, coords2.y, compact])
	return {"claimed": claimed_out, "chunks": chunks_out}


func restore_from_snapshot(snapshot: Dictionary) -> void:
	_wait_sim_if_needed()
	_chunks.clear()
	_claimed.clear()
	if snapshot is Dictionary:
		var claimed_v = (snapshot as Dictionary).get("claimed", [])
		if claimed_v is Array:
			for pair_v in (claimed_v as Array):
				if pair_v is Array and (pair_v as Array).size() >= 2:
					_claimed[Vector2i(int((pair_v as Array)[0]), int((pair_v as Array)[1]))] = true
		var chunks_v = (snapshot as Dictionary).get("chunks", [])
		if chunks_v is Array:
			for entry_v in (chunks_v as Array):
				if not (entry_v is Array) or (entry_v as Array).size() < 3:
					continue
				var entry: Array = entry_v
				var coords: Vector2i = Vector2i(int(entry[0]), int(entry[1]))
				var rec_list_v = entry[2]
				var recs: Array = []
				if rec_list_v is Array:
					for rv in (rec_list_v as Array):
						if not (rv is Array) or (rv as Array).size() < 10:
							continue
						var r: Array = rv
						var rx: float = float(r[1])
						var rz: float = float(r[2])
						var rmoist: float = float(r[10]) if r.size() > 10 else 50.0
						var rtemp: float = float(r[11]) if r.size() > 11 else 50.0
						var rprofile: Array = []
						if r.size() > 12 and r[12] is Array:
							rprofile = (r[12] as Array).duplicate()
						if rprofile.size() < 5 and cell_temperature != null:
							rprofile = cell_temperature.get_profile_at_world(rx, rz, rmoist)
						if r.size() <= 11 and cell_temperature != null and rprofile.size() >= 5:
							rtemp = CellTemperatureSystem.target_temperature_static(
								cell_temperature.get_external_temperature(), rprofile, cell_temperature.get_worker_model_params())
						recs.append({
							"pid": str(r[0]), "x": rx, "z": rz,
							"hp": float(r[3]), "growth": float(r[4]),
							"mature": bool(r[5]), "germinated": bool(r[6]),
							"germ_timer": float(r[7]), "buried": bool(r[8]),
							"ts": str(r[9]),
							"moist": rmoist,
							"cell_temp": rtemp,
							"profile": rprofile,
						})
				_chunks[coords] = {"records": recs, "deaths": []}
	_build_gen_queue()


# ---------- 测试/调试查询 ----------

func is_enabled() -> bool:
	return _enabled


func get_pending_gen_count() -> int:
	return maxi(0, _gen_queue.size() - _gen_cursor)


func get_sim_chunk_count() -> int:
	return _chunks.size()


func get_claimed_chunk_count() -> int:
	return _claimed.size()


func get_total_record_count() -> int:
	_wait_sim_if_needed()
	var total: int = 0
	for cd_v in _chunks.values():
		if cd_v is Dictionary:
			var recs_v = (cd_v as Dictionary).get("records", [])
			if recs_v is Array:
				total += (recs_v as Array).size()
	return total


func get_buried_count() -> int:
	_wait_sim_if_needed()
	var total: int = 0
	for cd_v in _chunks.values():
		if cd_v is Dictionary:
			var recs_v = (cd_v as Dictionary).get("records", [])
			if recs_v is Array:
				for rec_v in (recs_v as Array):
					if rec_v is Dictionary and bool((rec_v as Dictionary).get("buried", false)):
						total += 1
	return total


func get_chunk_records_debug(coords: Vector2i) -> Array:
	_wait_sim_if_needed()
	var cd_v = _chunks.get(coords, null)
	if cd_v is Dictionary:
		var recs_v = (cd_v as Dictionary).get("records", [])
		return recs_v if recs_v is Array else []
	return []
