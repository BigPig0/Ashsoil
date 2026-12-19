extends Node
class_name SpawnSystem3D
## 3D 敌人生成系统（Phase 3，策划 §2.1.4 / ⚡.6 Phase 3）
##
## 数据驱动：enemies 类别（当前用 enemy.zombie.normal，其余丧尸待 abilities 迁移）
## 规则：玩家周围按上限维持敌人数；夜晚生成上限提升（黑暗环境生成率提升，策划 §2.1.4）
## 范围：出生距离 25~40 m，超出 90 m 回收（不清理玩家身边战斗）

const DEFAULT_SPAWN_INTERVAL: float = 3.0
const DEFAULT_DESPAWN_DIST: float = 90.0

var terrain_world: TerrainWorld = null
var player: Player3D = null
var time_system: TimeSystem = null
var combat_system: CombatSystem = null
var npc_root: Node3D = null
var nav_region: NavigationRegion3D = null

signal blood_moon_toast

var _timer: float = DEFAULT_SPAWN_INTERVAL
var _pop_cfg: Dictionary = {}		## 刷新参数（worldgen.population：间隔/回收距离/敌人池/距离环等）

func _blood_moon_notify() -> void:
	blood_moon_toast.emit()
var _enemy_pool: Array[Dictionary] = []
var _animal_pool: Array[Dictionary] = []
var _day_at_last_night: int = -1		## 血月提示：同一夜晚只公告一次
var _blood_moon_rolled_day: int = -1	## 血月判定缓存：避免每次生成 tick 重复随机
var _blood_moon_active_night: bool = false
var _event_pool: Array[Dictionary] = []	## 事件池（events 类别全量，本体 + MOD 按 namespace 合并，§12.2）
var _active_event: Dictionary = {}		## 当前激活事件数据
var _event_active: bool = false
var _event_wave: int = 0
var _event_wave_timer: float = 0.0
var _last_event_day: int = -99
var _fired_once_events: Dictionary = {}	## once 事件已触发记录（event_id → true）
var _elite_rule: Dictionary = {}		## 精英变体规则（creatures/elite_rule）
var _ecology_pool: Array[Dictionary] = []	## 生态分层生物（spawn_conditions.band 非空）
var _ecology_cfg: Dictionary = {}		## 地貌带阈值与配额（worldgen/ecology）
## 世界创建时整图地表单位初始化（worldgen.population.initial_surface）：逐帧铺开到整张地图
var _initial_cfg: Dictionary = {}
var _initial_surface_active: bool = false
var _initial_population_done: bool = true
var _initial_targets: Array[Dictionary] = []
var _initial_rng: RandomNumberGenerator = null
var _initial_rect: Rect2 = Rect2()
var _initial_cell_size: Vector2 = Vector2.ZERO
var _initial_positions: Array[Vector2] = []
var _initial_spawned: int = 0
var _initial_target_total: int = 0
var _initial_is_day: bool = true


func _is_blood_moon_night() -> bool:
	## 血月（§12.2）：按难度 blood_moon_freq 每晚判定一次（简单 0 / 普通 5% / 困难 10% / 噩梦 20%）
	if time_system == null or time_system.is_daytime():
		return false
	var day: int = time_system.get_day()
	if _blood_moon_rolled_day != day:
		_blood_moon_rolled_day = day
		_blood_moon_active_night = randf() < DifficultyManager.get_blood_moon_freq()
	return _blood_moon_active_night


func _ready() -> void:
	add_to_group("spawn_system")		## 供状态环境触发（血月之夜）与 ModAPI.spawn_enemy 发现
	EventBus.subscribe("request_enemy_spawn", _on_request_enemy_spawn)
	_refresh_population_cfg()
	_refresh_enemy_pool()
	_refresh_animal_pool()
	_refresh_event_data()
	_refresh_elite_rule()
	_refresh_ecology_pool()
	_refresh_ecology_cfg()


# ---------- 势力单位统计（按阵营统计存活 NPC3D，上限来自 factions.json unit_cap） ----------

func _refresh_population_cfg() -> void:
	if not _pop_cfg.is_empty():
		return
	var data = DataRegistry.get_data("worldgen", "worldgen.population")
	if data is Dictionary and not (data as Dictionary).is_empty():
		_pop_cfg = data


func _pop_float(key: String, fallback: float) -> float:
	_refresh_population_cfg()
	var v = _pop_cfg.get(key, null)
	return float(v) if (v is float or v is int) else fallback


func _spawn_interval() -> float:
	return maxf(_pop_float("spawn_interval", DEFAULT_SPAWN_INTERVAL), 0.1)


func _faction_of_data(data: Dictionary) -> String:
	var fid: String = str(data.get("faction", ""))
	if fid.is_empty():
		fid = FactionManager.get_faction_for_race(str(data.get("race", "")))
	return fid


func get_faction_unit_counts() -> Dictionary:
	## 势力单位统计：当前世界存活单位按阵营计数（返回 {faction_id: count}）
	var counts: Dictionary = {}
	for node in get_tree().get_nodes_in_group("npc3d"):
		if node is NPC3D and not (node as NPC3D).faction_id.is_empty():
			var fid: String = (node as NPC3D).faction_id
			counts[fid] = int(counts.get(fid, 0)) + 1
	return counts


func get_faction_unit_count(faction_id: String) -> int:
	return int(get_faction_unit_counts().get(faction_id, 0))


func get_faction_unit_cap(faction_id: String) -> int:
	## 阵营单位上限（factions.json unit_cap；<=0 = 无上限）
	var data: Dictionary = FactionManager.get_faction_data(faction_id)
	var v = data.get("unit_cap", 0)
	return int(v) if (v is int or v is float) else 0


func can_spawn_faction(faction_id: String) -> bool:
	## 刷新闸门：该阵营存活数未达上限才允许生成
	var cap: int = get_faction_unit_cap(faction_id)
	if cap <= 0:
		return true
	return get_faction_unit_count(faction_id) < cap


func _exit_tree() -> void:
	EventBus.unsubscribe("request_enemy_spawn", _on_request_enemy_spawn)


func is_blood_moon_night() -> bool:
	## 血月之夜判定（状态环境触发/事件系统共用）
	return _is_blood_moon_night()


func _pick_spawn_position_for(data: Dictionary, min_dist: float = -1.0, max_dist: float = -1.0) -> Vector3:
	## 按行动方式筛选的生成点：路行仅干燥陆地、水生需水域、飞行/两栖不限；失败返回 x>1e29 哨兵
	if min_dist < 0.0:
		min_dist = _pop_float("enemy_spawn_min", 25.0)
	if max_dist < 0.0:
		max_dist = _pop_float("enemy_spawn_max", 40.0)
	if player == null or terrain_world == null:
		return Vector3(1e30, 0.0, 0.0)
	for _attempt in 40:
		var angle: float = randf() * TAU
		var dist: float = randf_range(min_dist, max_dist)
		var candidate: Vector3 = player.global_position + Vector3(cos(angle) * dist, 0.0, sin(angle) * dist)
		if Locomotion.is_valid_spawn(terrain_world, data, candidate.x, candidate.z):
			return candidate
	return Vector3(1e30, 0.0, 0.0)


func _on_request_enemy_spawn(data = null) -> void:
	## 通用敌人生成请求（ModAPI.spawn_enemy / 感染尸变等）：data = {enemy_id, position}
	if not (data is Dictionary):
		return
	var enemy = DataRegistry.get_data("enemies", str(data.get("enemy_id", "")))
	if enemy == null or (enemy as Dictionary).is_empty():
		return
	var pos_v = data.get("position", null)
	if pos_v is Vector3 and (pos_v as Vector3) != Vector3.ZERO:
		_spawn_creature_at(enemy, pos_v)
	else:
		_spawn_creature(enemy, 4.0, 12.0)


func _refresh_ecology_pool() -> void:
	## 生态分层生物池：spawn_conditions.band 非空的 creatures（含事件专属，野生被动生物不参与）
	_ecology_pool.clear()
	for creature in DataRegistry.get_all("creatures"):
		if not (creature is Dictionary):
			continue
		var cond_v = (creature as Dictionary).get("spawn_conditions", {})
		if cond_v is Dictionary and not str((cond_v as Dictionary).get("band", "")).is_empty():
			_ecology_pool.append(creature)


func _refresh_ecology_cfg() -> void:
	if not _ecology_cfg.is_empty():
		return
	var data = DataRegistry.get_data("worldgen", "worldgen.ecology")
	if data is Dictionary:
		_ecology_cfg = data


func _refresh_elite_rule() -> void:
	if not _elite_rule.is_empty():
		return
	var data = DataRegistry.get_data("creatures", "creature_rule.elite")
	if data is Dictionary:
		_elite_rule = data


func _refresh_event_data() -> void:
	## 事件池：读全部 events 类别（MOD 事件随 namespace 合并进池）
	## enabled=false 的事件跳过（MOD 可通过覆盖 core 事件数据关闭；§12.2）
	if not _event_pool.is_empty():
		return
	for ev in DataRegistry.get_all("events"):
		if ev is Dictionary and not (ev as Dictionary).is_empty() and bool((ev as Dictionary).get("enabled", true)):
			_event_pool.append(ev)


func _refresh_animal_pool() -> void:
	## 野生动物池：creatures 数据中 wild=true 的条目（本体动物；农场家畜不参与野刷）
	_animal_pool.clear()
	for creature in DataRegistry.get_all("creatures"):
		if creature is Dictionary and bool((creature as Dictionary).get("wild", false)) \
				and not bool((creature as Dictionary).get("event_only", false)):
			_animal_pool.append(creature)


func _refresh_enemy_pool() -> void:
	## 敌人池：worldgen.population.enemy_pool 数据驱动（按 spawn.time 过滤昼夜在生成时判断）
	_enemy_pool.clear()
	_refresh_population_cfg()
	var ids_v = _pop_cfg.get("enemy_pool", null)
	for enemy_id in (ids_v as Array if ids_v is Array else []):
		var result = DataRegistry.get_data("enemies", str(enemy_id))
		if result is Dictionary and not (result as Dictionary).is_empty():
			_enemy_pool.append(result)
	if _enemy_pool.is_empty():
		# 配置缺失兜底：enemies 类别全部可刷条目
		for enemy in DataRegistry.get_all("enemies"):
			if enemy is Dictionary and not (enemy as Dictionary).is_empty():
				_enemy_pool.append(enemy)


func _pick_enemy_data() -> Dictionary:
	## 按 spawn.time 与当前昼夜过滤（any / night / day），随机取一种
	var is_day: bool = time_system == null or time_system.is_daytime()
	var pool: Array[Dictionary] = []
	for enemy in _enemy_pool:
		var spawn_time: String = str((enemy.get("spawn", {}) as Dictionary).get("time", "any"))
		if spawn_time == "any" or (spawn_time == "night" and not is_day) or (spawn_time == "day" and is_day):
			pool.append(enemy)
	if pool.is_empty():
		return {}
	return pool[randi() % pool.size()]


func _process(delta: float) -> void:
	if terrain_world == null or player == null:
		return
	_process_initial_surface()
	_update_event(delta)
	_timer -= delta
	if _timer > 0.0:
		return
	_timer = _spawn_interval()
	_despawn_far()
	if _enemy_pool.is_empty():
		_refresh_enemy_pool()
	if _animal_pool.is_empty():
		_refresh_animal_pool()
	if _ecology_pool.is_empty():
		_refresh_ecology_pool()
	if _ecology_cfg.is_empty():
		_refresh_ecology_cfg()
	_try_spawn()


func _try_spawn() -> void:
	## ① 生态分层生物（生成点高度 → 地貌带 → 时间过滤）；② 白天被动动物；③ 夜间敌人
	var is_day: bool = time_system == null or time_system.is_daytime()
	if not _ecology_pool.is_empty():
		var chance: float = float(_ecology_cfg.get("day_chance" if is_day else "night_chance", 0.35))
		if _count_ecology() < int(_ecology_cfg.get("ecology_cap", 6)) and randf() < chance:
			if _spawn_ecology(is_day):
				return
	if is_day and not _animal_pool.is_empty() and randf() < _pop_float("animal_day_chance", 0.75):
		_spawn_animal()
		return
	_try_spawn_enemy()


func _count_ecology() -> int:
	return get_tree().get_nodes_in_group("ecology3d").size()


func _band_at_height(h: float) -> String:
	## 地貌带判定（低地=洞穴带，中海拔=地表带，高地=深层带；阈值来自 worldgen/ecology）
	var bands_v = _ecology_cfg.get("bands", [])
	if bands_v is Array:
		for b in bands_v:
			if b is Dictionary and h <= float((b as Dictionary).get("max_height", 9999.0)):
				return str((b as Dictionary).get("id", "surface"))
	return "surface"


func _time_allows(cond: Dictionary, is_day: bool) -> bool:
	var t: String = str(cond.get("time", "any"))
	return t == "any" or (t == "night" and not is_day) or (t == "day" and is_day)


func _spawn_conditions_match(data: Dictionary, pos: Vector3, is_day: bool) -> bool:
	## 生成条件过滤（数据驱动 spawn_conditions）：
	## time / region（get_region_at）/ climate（沙漠等）/ island（群岛陆地）/ 海拔上下限
	var cond_v = data.get("spawn_conditions", {})
	if not (cond_v is Dictionary):
		return true
	var cond: Dictionary = cond_v
	if not _time_allows(cond, is_day):
		return false
	if cond.has("region") and terrain_world.get_region_at(pos.x, pos.z) != str(cond["region"]):
		return false
	if cond.has("climate") and terrain_world.get_climate_at(pos.x, pos.z) != str(cond["climate"]):
		return false
	if cond.has("island") and terrain_world.is_island_land(pos.x, pos.z) != bool(cond["island"]):
		return false
	var h: float = terrain_world.get_height(pos.x, pos.z)
	if cond.has("min_height_above_sea") and h < TerrainWorld.SEA_LEVEL + float(cond["min_height_above_sea"]):
		return false
	if cond.has("max_height_above_sea") and h > TerrainWorld.SEA_LEVEL + float(cond["max_height_above_sea"]):
		return false
	return true


func _ecology_candidates(band: String, is_day: bool, pos: Variant = null) -> Array[Dictionary]:
	## 某地貌带 + 当前时间可生成的生态生物（测试可直接调用）；传入 pos 时额外按地域/气候/群岛/海拔过滤
	var out: Array[Dictionary] = []
	var day: int = time_system.get_day() if time_system != null else 1
	for data in _ecology_pool:
		var cond_v = data.get("spawn_conditions", {})
		var cond: Dictionary = cond_v if cond_v is Dictionary else {}
		if str(cond.get("band", "")) != band:
			continue
		if day < int(cond.get("min_day", 0)):
			continue
		if not _time_allows(cond, is_day):
			continue
		if pos is Vector3 and not _spawn_conditions_match(data, pos as Vector3, is_day):
			continue
		out.append(data)
	return out


func _spawn_ecology(is_day: bool) -> bool:
	## 先生成点、再定带、再抽生物；筛选行动方式可达的候选；无可用则重试点或返回 false
	for _attempt in 12:
		var pos: Vector3 = _pick_spawn_position(_pop_float("ecology_spawn_min", 20.0), _pop_float("ecology_spawn_max", 40.0))
		var band: String = _band_at_height(terrain_world.get_height(pos.x, pos.z))
		var candidates: Array[Dictionary] = _ecology_candidates(band, is_day, pos)
		var valid: Array[Dictionary] = []
		for cand in candidates:
			if Locomotion.is_valid_spawn(terrain_world, cand, pos.x, pos.z):
				valid.append(cand)
		if valid.is_empty():
			continue
		var data: Dictionary = valid[randi() % valid.size()]
		if _spawn_creature_at(data, pos) != null:
			return true
	return false


func _spawn_animal() -> void:
	## 野生动物：按 spawn_conditions（距离区间 + time/region/climate/island/海拔 + 行动方式水域/陆地）在玩家周围生成
	if _animal_pool.is_empty():
		return
	var is_day: bool = time_system == null or time_system.is_daytime()
	for _attempt in 16:
		var data: Dictionary = _animal_pool[randi() % _animal_pool.size()]
		var cond_v = data.get("spawn_conditions", {})
		var cond: Dictionary = cond_v if cond_v is Dictionary else {}
		var pos: Vector3 = _pick_spawn_position_for(data, float(cond.get("min_dist", 12.0)), float(cond.get("max_dist", 30.0)))
		if pos.x > 1e29:
			continue
		if not _spawn_conditions_match(data, pos, is_day):
			continue
		var npc: NPC3D = _spawn_creature_at(data, pos)
		if npc != null:
			EventBus.emit("animal_spawned", {"npc_id": npc.npc_id, "position": npc.global_position})
			return


func _spawn_creature(data: Dictionary, min_dist: float, max_dist: float, loot_mult: float = 1.0) -> NPC3D:
	## 通用生物生成（野生动物 / 事件敌人）：优先按行动方式选可达生成点
	var pos: Vector3 = _pick_spawn_position_for(data, min_dist, max_dist)
	if pos.x > 1e29:
		pos = _pick_spawn_position(min_dist, max_dist)
	return _spawn_creature_at(data, pos, loot_mult)


func _spawn_creature_at(data: Dictionary, pos: Vector3, loot_mult: float = 1.0) -> NPC3D:
	## 在指定地表位置生成生物（生态分层先生成点再定带）；受阵营单位上限约束（达上限返回 null）
	if not can_spawn_faction(_faction_of_data(data)):
		return null
	pos = Locomotion.spawn_position(terrain_world, data, pos)
	var npc: NPC3D = NPC3D.new()
	npc.name = "Animal" if bool(data.get("wild", false)) else "EventEnemy"
	npc.setup(data, terrain_world, player)
	npc.time_system = time_system
	# DDA 动态难度（§12.3）：连续死亡/未死亡微调敌人强度（野生动物与 Boss 不受影响）
	if not bool(data.get("wild", false)) and not bool(data.get("is_boss", false)):
		var dda_strength: float = DifficultyManager.get_dda_strength_mult()
		if not is_equal_approx(dda_strength, 1.0):
			npc.max_hp = maxf(1.0, npc.max_hp * dda_strength)
			npc.hp = npc.max_hp
			npc.damage *= dda_strength
	npc.combat_system = combat_system
	npc.loot_mult = loot_mult
	npc.use_navigation()
	npc_root.add_child(npc)
	npc.global_position = pos
	# 精英变体：所有敌对生物（Boss 除外）按规则概率强化（§12.1）
	if String(data.get("behavior", "hostile")) == "hostile" and not bool(data.get("is_boss", false)) \
			and not _elite_rule.is_empty() and randf() < float(_elite_rule.get("chance", 0.05)):
		npc.make_elite(_elite_rule)
	return npc


func _update_event(delta: float) -> void:
	## 事件调度（内容体系 §12.2）：按 trigger.time 区分白天/夜晚事件；夜晚事件黎明结束，白天事件入夜结束
	if _event_pool.is_empty():
		_refresh_event_data()
	if _event_pool.is_empty():
		return
	var is_day: bool = time_system == null or time_system.is_daytime()
	if _event_active:
		var duration: String = str(_active_event.get("duration", "night"))
		var should_end: bool = (duration == "day" and not is_day) \
			or (duration != "day" and is_day)
		if should_end:
			_end_event()
			return
		if int(_active_event.get("waves", 3)) <= 0:
			return
		_event_wave_timer -= delta
		if _event_wave < int(_active_event.get("waves", 3)) and _event_wave_timer <= 0.0:
			_spawn_event_wave()
			_event_wave += 1
			_event_wave_timer = float(_active_event.get("wave_interval", 20.0))
		return
	if time_system == null:
		return
	var candidate: Dictionary = _pick_event(true, is_day)
	if candidate.is_empty():
		return
	if randf() < float(_chance_per_second(candidate)) * delta:
		_start_event(candidate)


func _chance_per_second(ev: Dictionary) -> float:
	## 触发概率：trigger.chance_per_second（无则取 trigger 内嵌套默认 0.003）
	var trigger_v = ev.get("trigger", {})
	var trigger: Dictionary = trigger_v if trigger_v is Dictionary else {}
	return float(trigger.get("chance_per_second", 0.003))


func _pick_event(filter_time: bool = false, is_day: bool = false) -> Dictionary:
	## 按触发条件筛选可触发事件（day_min / day_max / interval_min / once / time），weight 加权随机选一
	var day: int = time_system.get_day() if time_system != null else 0
	var candidates: Array[Dictionary] = []
	for ev in _event_pool:
		if not bool(ev.get("enabled", true)):
			continue
		var trigger_v = ev.get("trigger", {})
		var trigger: Dictionary = trigger_v if trigger_v is Dictionary else {}
		if day < int(trigger.get("day_min", 0)):
			continue
		var day_max: int = int(trigger.get("day_max", -1))
		if day_max >= 0 and day > day_max:
			continue
		if day - _last_event_day < int(trigger.get("interval_min", 4)):
			continue
		if bool(trigger.get("once", false)) \
				and _fired_once_events.has(str(ev.get("id", ""))):
			continue
		if filter_time and not _event_time_allows(trigger, is_day):
			continue
		candidates.append(ev)
	if candidates.is_empty():
		return {}
	var total: float = 0.0
	for ev in candidates:
		total += float(ev.get("weight", 1.0))
	var roll: float = randf() * total
	for ev in candidates:
		roll -= float(ev.get("weight", 1.0))
		if roll <= 0.0:
			return ev
	return candidates[0]


func _event_time_allows(trigger: Dictionary, is_day: bool) -> bool:
	## 事件时段过滤：time = day/night/any（缺省 night，兼容旧 night_only）
	if bool(trigger.get("night_only", false)) and is_day:
		return false
	var t: String = str(trigger.get("time", "night"))
	if t == "day":
		return is_day
	if t == "night":
		return not is_day
	return true


func _start_event(data: Dictionary = {}) -> void:
	## 启动事件（§12.2）：发 event_started（announce + buff 载荷）；空参时按触发条件自选
	if data.is_empty():
		data = _pick_event(true, time_system != null and time_system.is_daytime())
	if data.is_empty():
		return
	_active_event = data
	_event_active = true
	_event_wave = 0
	_event_wave_timer = 1.0
	_last_event_day = time_system.get_day() if time_system != null else 0
	var trigger_v = data.get("trigger", {})
	var trigger: Dictionary = trigger_v if trigger_v is Dictionary else {}
	if bool(trigger.get("once", false)):
		_fired_once_events[str(data.get("id", ""))] = true
	EventBus.emit("event_started", {
		"event_id": str(data.get("id", "event.unknown")),
		"name": I18nManager.data_display_name(data, "game.event.name"),
		"announce": str(data.get("announce", "")),
		"buff": data.get("buff", {}),
		"waves": int(data.get("waves", 1)),
	})


func _spawn_event_wave() -> void:
	## 波次：spawn_table 权重抽敌人（loot_mult 倍率 + buff 强化）；发 event_wave（含波次序号/总数）
	var table_v = _active_event.get("spawn_table", [])
	var table: Array = table_v if table_v is Array else []
	if table.is_empty():
		return
	var buff_v = _active_event.get("buff", {})
	var buff: Dictionary = buff_v if buff_v is Dictionary else {}
	var total: float = 0.0
	for entry in table:
		if entry is Dictionary:
			total += float((entry as Dictionary).get("weight", 1.0))
	for _i in int(_active_event.get("wave_size", 3)):
		var roll: float = randf() * total
		var picked_id: String = ""
		for entry in table:
			if not (entry is Dictionary):
				continue
			roll -= float((entry as Dictionary).get("weight", 1.0))
			if roll <= 0.0:
				picked_id = str((entry as Dictionary).get("id", ""))
				break
		if picked_id.is_empty():
			continue
		var data = DataRegistry.get_data("creatures", picked_id)
		if not (data is Dictionary):
			continue
		var npc: NPC3D = _spawn_creature(data, 18.0, 30.0, float(_active_event.get("loot_mult", 1.0)))
		if npc != null and not buff.is_empty():
			# §12.2 buff（全局环境效果）：伤害/移速倍率数据驱动
			npc.damage *= float(buff.get("damage_mult", 1.0))
			npc.move_speed *= float(buff.get("speed_mult", 1.0))
	EventBus.emit("event_wave", {
		"event_id": str(_active_event.get("id", "")),
		"wave": _event_wave + 1,
		"waves": int(_active_event.get("waves", 3)),
	})


func _end_event() -> void:
	## 结束事件：发 event_ended；发 rewards 掉落（§12.2 rewards 数据驱动）
	var rewards_v = _active_event.get("rewards", [])
	var rewards: Array = rewards_v if rewards_v is Array else []
	for reward in rewards:
		if not (reward is Dictionary):
			continue
		if randf() > float((reward as Dictionary).get("chance", 1.0)):
			continue
		var item_id: String = str((reward as Dictionary).get("id", ""))
		if item_id.is_empty():
			continue
		var item_v = DataRegistry.get_item(item_id)
		if not (item_v is Dictionary):
			continue
		var item: Dictionary = (item_v as Dictionary).duplicate(true)
		item["quantity"] = maxi(1, int((reward as Dictionary).get("count", 1)))
		var pickup: ItemPickup = ItemPickup.new()
		pickup.setup(item)
		if npc_root != null:
			npc_root.add_child(pickup)
			if player != null:
				pickup.global_position = player.global_position + Vector3(randf_range(-2.0, 2.0), 0, randf_range(-2.0, 2.0))
	_event_active = false
	_event_wave = 0
	EventBus.emit("event_ended", {
		"event_id": str(_active_event.get("id", "")),
		"name": I18nManager.data_display_name(_active_event, "game.event.name"),
	})
	_active_event = {}


func _try_spawn_enemy() -> void:
	## 敌对怪物刷新：只补足未达阵营上限的缺口（factions.json unit_cap），不做按天固定刷
	if _is_blood_moon_night():
		if time_system != null and time_system.get_game_hour() > 19.0 and time_system.get_day() != _day_at_last_night:
			_day_at_last_night = time_system.get_day()
			EventBus.emit("blood_moon_started", {"day": time_system.get_day()})
			_blood_moon_notify()
	var enemy_data: Dictionary = _pick_enemy_data()
	# 夜晚小概率首领（alpha）夜袭
	if not enemy_data.is_empty() and (time_system == null or not time_system.is_daytime()) \
			and randf() < _pop_float("night_alpha_chance", 0.12):
		var alpha_id: String = str(_pop_cfg.get("alpha_enemy_id", "enemy.zombie.alpha"))
		var alpha_result = DataRegistry.get_data("enemies", alpha_id)
		if alpha_result is Dictionary and not (alpha_result as Dictionary).is_empty():
			enemy_data = alpha_result
	if enemy_data.is_empty():
		return
	if not can_spawn_faction(_faction_of_data(enemy_data)):
		return
	# 玩家周围随机方向生成于地表（按行动方式选干燥陆地/水域；严格限制在创建世界边界内）
	var pos: Vector3 = _pick_spawn_position_for(enemy_data)
	if pos.x > 1e29:
		return
	pos = Locomotion.spawn_position(terrain_world, enemy_data, pos)
	var npc: NPC3D = NPC3D.new()
	npc.name = "NPC3D"
	npc.setup(enemy_data, terrain_world, player)
	npc.time_system = time_system
	npc.combat_system = combat_system
	npc.use_navigation()
	npc_root.add_child(npc)
	npc.global_position = pos
	EventBus.emit("enemy_spawned", {"npc_id": npc.npc_id, "position": pos})


func begin_initial_surface_population() -> void:
	## 世界创建时初始化整张地图的地表单位（不局限于出生点一小块）：
	## 按阵营上限比例（fill_ratio，留运行期补刷余量）在各区域分层网格取点，条件过滤后用世界种子确定性 RNG；
	## 实际节点实例化在后续帧按 spawn_per_frame 逐帧铺开，避免阻塞进入地图。
	_refresh_population_cfg()
	var cfg_v = _pop_cfg.get("initial_surface", {})
	if not (cfg_v is Dictionary) or not bool((cfg_v as Dictionary).get("enabled", false)):
		_initial_population_done = true
		_initial_surface_active = false
		return
	if terrain_world == null or player == null:
		_initial_population_done = true
		_initial_surface_active = false
		return
	_initial_cfg = cfg_v
	_initial_is_day = time_system == null or time_system.is_daytime()
	_initial_rng = RandomNumberGenerator.new()
	_initial_rng.seed = int(terrain_world.world_seed) + int(_initial_cfg.get("seed_offset", 7919))
	if _animal_pool.is_empty():
		_refresh_animal_pool()
	if _enemy_pool.is_empty():
		_refresh_enemy_pool()
	if _ecology_pool.is_empty():
		_refresh_ecology_pool()
	var excluded_v = _initial_cfg.get("excluded_factions", [])
	var excluded: Array = excluded_v if excluded_v is Array else []
	var allowed_v = _initial_cfg.get("allowed_bands", ["", "surface"])
	var allowed_bands: Array = allowed_v if allowed_v is Array else ["", "surface"]
	var candidates: Array = []
	candidates.append_array(_animal_pool)
	candidates.append_array(_enemy_pool)
	candidates.append_array(_ecology_pool)
	var seen: Dictionary = {}
	var groups: Dictionary = {}
	for data_v in candidates:
		if not (data_v is Dictionary):
			continue
		var data: Dictionary = data_v
		var id: String = str(data.get("id", ""))
		if id.is_empty() or seen.has(id):
			continue
		seen[id] = true
		if bool(data.get("is_boss", false)):
			continue
		if bool(data.get("event_only", false)) and Locomotion.mode_of(data) == Locomotion.WALKING:
			continue
		var cond_v = data.get("spawn_conditions", {})
		var cond: Dictionary = cond_v if cond_v is Dictionary else {}
		if not allowed_bands.has(str(cond.get("band", ""))):
			continue
		if not _time_allows(cond, _initial_is_day):
			continue
		var spawn_v = data.get("spawn", {})
		if spawn_v is Dictionary:
			var st: String = str((spawn_v as Dictionary).get("time", "any"))
			if (st == "night" and _initial_is_day) or (st == "day" and not _initial_is_day):
				continue
		var faction: String = _faction_of_data(data)
		if faction.is_empty() or excluded.has(faction):
			continue
		if not groups.has(faction):
			groups[faction] = []
		(groups[faction] as Array).append(data)
	var fill_ratio: float = clampf(float(_initial_cfg.get("fill_ratio", 0.7)), 0.0, 1.0)
	var targets: Array[Dictionary] = []
	for faction_v in groups.keys():
		var faction: String = str(faction_v)
		var pool: Array = (groups[faction_v] as Array).duplicate()
		for i in range(pool.size() - 1, 0, -1):
			var j: int = _initial_rng.randi_range(0, i)
			var tmp = pool[i]
			pool[i] = pool[j]
			pool[j] = tmp
		var cap: int = get_faction_unit_cap(faction)
		if cap <= 0:
			continue
		var target_count: int = int(floor(float(cap) * fill_ratio))
		target_count = mini(target_count, maxi(0, cap - 1))		# 至少留 1 个运行期刷新名额
		target_count = maxi(0, target_count - get_faction_unit_count(faction))
		for i in target_count:
			targets.append({"data": pool[i % pool.size()]})
	if targets.is_empty():
		_initial_targets.clear()
		_initial_population_done = true
		_initial_surface_active = false
		return
	for i in range(targets.size() - 1, 0, -1):
		var j2: int = _initial_rng.randi_range(0, i)
		var tmp2: Dictionary = targets[i]
		targets[i] = targets[j2]
		targets[j2] = tmp2
	_initial_rect = terrain_world.get_world_rect()
	var cols: int = maxi(1, int(ceil(sqrt(float(targets.size()) * _initial_rect.size.x / maxf(_initial_rect.size.y, 1.0)))))
	var rows: int = maxi(1, int(ceil(float(targets.size()) / float(cols))))
	_initial_cell_size = Vector2(_initial_rect.size.x / float(cols), _initial_rect.size.y / float(rows))
	var cells: Array[Vector2] = []
	for r in rows:
		for c in cols:
			cells.append(Vector2(
				_initial_rect.position.x + (float(c) + 0.5) * _initial_cell_size.x,
				_initial_rect.position.y + (float(r) + 0.5) * _initial_cell_size.y))
	for i in range(cells.size() - 1, 0, -1):
		var j3: int = _initial_rng.randi_range(0, i)
		var tmp3: Vector2 = cells[i]
		cells[i] = cells[j3]
		cells[j3] = tmp3
	for i in targets.size():
		targets[i]["cell"] = cells[i % cells.size()]
	_initial_targets = targets
	_initial_target_total = targets.size()
	_initial_spawned = 0
	_initial_positions.clear()
	_initial_surface_active = true
	_initial_population_done = false


func is_initial_surface_done() -> bool:
	return _initial_population_done


func _process_initial_surface() -> void:
	if not _initial_surface_active:
		return
	var budget: int = maxi(1, int(_initial_cfg.get("spawn_per_frame", 2)))
	var processed: int = 0
	while processed < budget and not _initial_targets.is_empty():
		processed += 1
		var tgt: Dictionary = _initial_targets.pop_front()
		var data_v = tgt.get("data", null)
		if not (data_v is Dictionary):
			continue
		var data: Dictionary = data_v
		var cell: Vector2 = tgt.get("cell", _initial_rect.get_center())
		var pos: Vector3 = _pick_initial_surface_position(data, cell)
		if pos.x > 1e29:
			continue
		var npc: NPC3D = _spawn_creature_at(data, pos)
		if npc != null:
			npc.persistent_map_unit = true
			npc.name = "MapUnit"
			_initial_positions.append(Vector2(pos.x, pos.z))
			_initial_spawned += 1
	if _initial_targets.is_empty():
		_initial_surface_active = false
		_initial_population_done = true


func _pick_initial_surface_position(data: Dictionary, cell_center: Vector2) -> Vector3:
	var max_attempts: int = maxi(1, int(_initial_cfg.get("max_attempts_per_unit", 48)))
	var min_spacing: float = float(_initial_cfg.get("min_spacing", 10.0))
	var half: Vector2 = _initial_cell_size * 0.48
	for attempt in max_attempts:
		var px: float
		var pz: float
		if attempt * 3 < max_attempts * 2:
			px = _initial_rng.randf_range(cell_center.x - half.x, cell_center.x + half.x)
			pz = _initial_rng.randf_range(cell_center.y - half.y, cell_center.y + half.y)
		else:
			px = _initial_rng.randf_range(_initial_rect.position.x, _initial_rect.position.x + _initial_rect.size.x)
			pz = _initial_rng.randf_range(_initial_rect.position.y, _initial_rect.position.y + _initial_rect.size.y)
		if not terrain_world.is_inside_bounds(px, pz):
			continue
		if not _initial_rect.has_point(Vector2(px, pz)):
			continue
		var h: float = terrain_world.get_height(px, pz)
		var mode: String = Locomotion.mode_of(data)
		if mode == Locomotion.WALKING:
			if h < TerrainWorld.SEA_LEVEL + 0.4:
				continue
		elif mode == Locomotion.AQUATIC:
			if maxf(TerrainWorld.SEA_LEVEL - h, 0.0) < Locomotion.param(mode, "min_water_depth", 0.8):
				continue
		var pos: Vector3 = Vector3(px, h, pz)
		if not _spawn_conditions_match(data, pos, _initial_is_day):
			continue
		var p2: Vector2 = Vector2(px, pz)
		var too_close: bool = false
		for q in _initial_positions:
			if q.distance_to(p2) < min_spacing:
				too_close = true
				break
		if too_close:
			continue
		return pos
	return Vector3(1e30, 0.0, 0.0)


func _pick_spawn_position(min_dist: float = -1.0, max_dist: float = -1.0) -> Vector3:
	## 生成点：玩家周围 [min_dist, max_dist] 环带；有世界边界时只接受界内点，全部失败则钳制到界内
	if min_dist < 0.0:
		min_dist = _pop_float("enemy_spawn_min", 25.0)
	if max_dist < 0.0:
		max_dist = _pop_float("enemy_spawn_max", 40.0)
	var fallback: Vector3 = player.global_position
	for _attempt in 12:
		var angle: float = randf() * TAU
		var dist: float = randf_range(min_dist, max_dist)
		var candidate: Vector3 = player.global_position + Vector3(cos(angle) * dist, 0, sin(angle) * dist)
		fallback = candidate
		if not terrain_world.has_bounds() or terrain_world.is_inside_bounds(candidate.x, candidate.z):
			return candidate
	return terrain_world.clamp_to_bounds(fallback, 3.0)


func _despawn_far() -> void:
	## 超出回收距离 / 走出世界边界 / 坠入虚空的敌人直接释放；世界创建时的整图地表单位不因远离玩家回收
	for npc in get_tree().get_nodes_in_group("npc3d"):
		if not (npc is NPC3D):
			continue
		var npc3d: NPC3D = npc
		if npc3d.persistent_map_unit:
			if npc3d.global_position.y < -40.0 and terrain_world != null:
				npc3d.global_position.y = terrain_world.get_height(npc3d.global_position.x, npc3d.global_position.z) + 0.3
				npc3d.velocity = Vector3.ZERO
			continue
		if npc3d.global_position.y < -20.0:
			npc3d.queue_free()
			continue
		if terrain_world.has_bounds() and not terrain_world.is_inside_bounds(npc3d.global_position.x, npc3d.global_position.z):
			npc3d.queue_free()
			continue
		if npc3d.global_position.distance_to(player.global_position) > _pop_float("despawn_distance", DEFAULT_DESPAWN_DIST):
			npc3d.queue_free()
