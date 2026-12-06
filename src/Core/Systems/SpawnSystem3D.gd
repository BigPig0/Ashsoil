extends Node
class_name SpawnSystem3D
## 3D 敌人生成系统（Phase 3，策划 §2.1.4 / ⚡.6 Phase 3）
##
## 数据驱动：enemies 类别（当前用 enemy.zombie.normal，其余丧尸待 abilities 迁移）
## 规则：玩家周围按上限维持敌人数；夜晚生成上限提升（黑暗环境生成率提升，策划 §2.1.4）
## 范围：出生距离 25~40 m，超出 90 m 回收（不清理玩家身边战斗）

const SPAWN_INTERVAL: float = 3.0
const DAY_CAP: int = 4
const NIGHT_CAP: int = 10
const DAY_ANIMAL_CAP: int = 10
const SPAWN_MIN_DIST: float = 25.0
const SPAWN_MAX_DIST: float = 40.0
const DESPAWN_DIST: float = 90.0

const ENEMY_POOL_IDS: Array[String] = [
	"enemy.zombie.normal", "enemy.zombie.runner", "enemy.zombie.spitter",
	"enemy.zombie.burster", "enemy.zombie.giant",
]

var terrain_world: TerrainWorld = null
var player: Player3D = null
var time_system: TimeSystem = null
var combat_system: CombatSystem = null
var npc_root: Node3D = null
var nav_region: NavigationRegion3D = null

signal blood_moon_toast

var _timer: float = SPAWN_INTERVAL

func _blood_moon_notify() -> void:
	blood_moon_toast.emit()
var _enemy_pool: Array[Dictionary] = []
var _animal_pool: Array[Dictionary] = []
var _day_at_last_night: int = -1		## 血月判定：每第 3 天的夜晚触发


func _is_blood_moon_night() -> bool:
	## 血月（§事件框架简化）：每第 3 天的夜晚，丧尸上限 ×2
	if time_system == null or time_system.is_daytime():
		return false
	var day: int = time_system.get_day()
	return day % 3 == 0


func _ready() -> void:
	_refresh_enemy_pool()
	_refresh_animal_pool()


func _refresh_animal_pool() -> void:
	## 野生动物池：creatures 数据中 wild=true 的条目（本体动物；农场家畜不参与野刷）
	_animal_pool.clear()
	for creature in DataRegistry.get_all("creatures"):
		if creature is Dictionary and bool((creature as Dictionary).get("wild", false)):
			_animal_pool.append(creature)


func _refresh_enemy_pool() -> void:
	## 敌人池：enemies 数据驱动（按 spawn.time 过滤昼夜在生成时判断）
	_enemy_pool.clear()
	for enemy_id in ENEMY_POOL_IDS:
		var result = DataRegistry.get_data("enemies", enemy_id)
		if result is Dictionary and not result.is_empty():
			_enemy_pool.append(result)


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
	_timer -= delta
	if _timer > 0.0:
		return
	_timer = SPAWN_INTERVAL
	_despawn_far()
	if _enemy_pool.is_empty():
		_refresh_enemy_pool()
	if _animal_pool.is_empty():
		_refresh_animal_pool()
	_try_spawn()


func _try_spawn() -> void:
	## 白天以野生动物为主（75% 概率优先，最多 DAY_ANIMAL_CAP 只）；夜晚只生成敌人
	var is_day: bool = time_system == null or time_system.is_daytime()
	if is_day and not _animal_pool.is_empty():
		var animal_count: int = get_tree().get_nodes_in_group("creature3d").size()
		if animal_count < DAY_ANIMAL_CAP and randf() < 0.75:
			_spawn_animal()
			return
	_try_spawn_enemy()


func _count_enemies() -> int:
	var count: int = 0
	for npc in get_tree().get_nodes_in_group("npc3d"):
		if npc is NPC3D and not (npc as NPC3D).is_animal:
			count += 1
	return count


func _spawn_animal() -> void:
	## 野生动物：按 spawn_conditions 的距离区间在玩家周围生成
	var data: Dictionary = _animal_pool[randi() % _animal_pool.size()]
	var cond_v = data.get("spawn_conditions", {})
	var cond: Dictionary = cond_v if cond_v is Dictionary else {}
	var min_dist: float = float(cond.get("min_dist", 12.0))
	var max_dist: float = float(cond.get("max_dist", 30.0))
	var pos: Vector3 = _pick_spawn_position(min_dist, max_dist)
	pos.y = terrain_world.get_height(pos.x, pos.z) + 0.2
	var npc: NPC3D = NPC3D.new()
	npc.name = "Animal"
	npc.setup(data, terrain_world, player)
	npc.combat_system = combat_system
	npc.use_navigation()
	npc_root.add_child(npc)
	npc.global_position = pos
	EventBus.emit("animal_spawned", {"npc_id": npc.npc_id, "position": pos})


func _try_spawn_enemy() -> void:
	var cap: int = DAY_CAP if time_system == null or time_system.is_daytime() else NIGHT_CAP
	if _is_blood_moon_night():
		cap *= 2
		if time_system != null and time_system.get_game_hour() > 19.0 and time_system.get_day() != _day_at_last_night:
			_day_at_last_night = time_system.get_day()
			EventBus.emit("blood_moon_started", {"day": time_system.get_day()})
			_blood_moon_notify()
	var count: int = _count_enemies()
	if count >= cap:
		return
	var enemy_data: Dictionary = _pick_enemy_data()
	# 夜晚小概率首领（alpha）夜袭
	if not time_system.is_daytime() and randf() < 0.12:
		var alpha_result = DataRegistry.get_data("enemies", "enemy.zombie.alpha")
		if alpha_result is Dictionary and not alpha_result.is_empty():
			enemy_data = alpha_result
	if enemy_data.is_empty():
		return
	# 玩家周围随机方向生成于地表（严格限制在创建世界边界内；边界附近向内侧重试）
	var pos: Vector3 = _pick_spawn_position()
	pos.y = terrain_world.get_height(pos.x, pos.z) + 0.2
	var npc: NPC3D = NPC3D.new()
	npc.name = "NPC3D"
	npc.setup(enemy_data, terrain_world, player)
	npc.combat_system = combat_system
	npc.use_navigation()
	npc_root.add_child(npc)
	npc.global_position = pos
	EventBus.emit("enemy_spawned", {"npc_id": npc.npc_id, "position": pos})


func _pick_spawn_position(min_dist: float = SPAWN_MIN_DIST, max_dist: float = SPAWN_MAX_DIST) -> Vector3:
	## 生成点：玩家周围 [min_dist, max_dist] 环带；有世界边界时只接受界内点，全部失败则钳制到界内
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
	## 超出回收距离 / 走出世界边界 / 坠入虚空的敌人直接释放
	for npc in get_tree().get_nodes_in_group("npc3d"):
		if not (npc is NPC3D):
			continue
		var npc3d: NPC3D = npc
		if npc3d.global_position.y < -20.0:
			npc3d.queue_free()
			continue
		if terrain_world.has_bounds() and not terrain_world.is_inside_bounds(npc3d.global_position.x, npc3d.global_position.z):
			npc3d.queue_free()
			continue
		if npc3d.global_position.distance_to(player.global_position) > DESPAWN_DIST:
			npc3d.queue_free()
