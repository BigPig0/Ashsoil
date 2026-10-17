extends Node
class_name SpawnSystem
## 敌人生成系统
## 在夜晚根据敌人数据动态生成 NPC
##
## 公开接口：
##   - spawn_npc_at(enemy_id, position, opts) — 在指定位置生成 NPC（Boss 召唤援军用）
##   - get_enemy_data(enemy_id) — 获取敌人数据
##   - is_at_spawn_cap() — 是否达到生成上限

# ============================================================
# Config
# ============================================================
const SPAWN_INTERVAL: float = 3.0        # 每3秒检查一次生成
const SPAWN_DISTANCE_MIN: float = 480.0  # 15 tiles
const SPAWN_DISTANCE_MAX: float = 800.0  # 25 tiles
const DESPAWN_DISTANCE: float = 1500.0   # 47 tiles - 超出此距离的敌人被清除
# MAX_ENEMIES 和 NIGHT_SPAWN_MULTIPLIER 改为从 DifficultyManager 读取（数据驱动）

# ============================================================
# State
# ============================================================
var _spawn_timer: float = 0.0
var _enemy_data_cache: Array = []
var _enemy_data_by_id: Dictionary = {}  # { enemy_id: Dictionary } 便于 Boss 召唤按 ID 查询
var _cache_built: bool = false

# ============================================================
# Lifecycle
# ============================================================
func _ready() -> void:
	EventBus.subscribe("world_created", _on_world_created)

func _on_world_created(_data) -> void:
	_build_enemy_cache()

func _build_enemy_cache() -> void:
	## 缓存所有敌人数据
	_enemy_data_cache = DataRegistry.get_all("enemies")
	_enemy_data_by_id.clear()
	for e in _enemy_data_cache:
		if e is Dictionary:
			var eid: String = String(e.get("id", ""))
			if eid != "":
				_enemy_data_by_id[eid] = e
	_cache_built = true


# ============================================================
# Public API（供 Boss 召唤等外部调用）
# ============================================================

## 在指定位置生成一个 NPC
## enemy_id 必须存在于 DataRegistry.enemies；spawn_terrains 校验可选
## opts 可选字段：
##   - "skip_terrain_check": bool — 跳过地形检查（Boss 召唤允许任意地形）
##   - "minion_faction": String — 覆盖 minion 阵营（默认继承 enemy_data.race 推断）
##   - "owner": Node — 标记归属（Boss），存到 npc.summoner 字段
## 返回生成的 NPC 实例，失败返回 null
func spawn_npc_at(enemy_id: String, pos: Vector2, opts: Dictionary = {}) -> NPC:
	if not _cache_built:
		_build_enemy_cache()
	var enemy_data: Dictionary = _enemy_data_by_id.get(enemy_id, {})
	if enemy_data.is_empty():
		push_warning("[SpawnSystem] 未找到敌人数据: %s" % enemy_id)
		return null
	var world: World = get_node_or_null("/root/Main/World") as World
	if not world:
		return null
	# 地形检查（默认开启，Boss 召唤时可关闭）
	var skip_terrain: bool = bool(opts.get("skip_terrain_check", false))
	if not skip_terrain:
		var tile_pos: Vector2 = (pos / 32.0).floor()
		var tile: Dictionary = world.get_tile(tile_pos)
		var ttype: String = String(tile.get("type", ""))
		var spawn_terrains: Array = []
		var st_val = enemy_data.get("spawn_terrains", null)
		if st_val is Array:
			spawn_terrains = st_val
		if not _is_terrain_allowed(ttype, spawn_terrains):
			return null
	# 创建 NPC 实例
	var npc_script: Script = preload("res://Characters/NPC.gd")
	var npc: NPC = npc_script.new()
	npc.position = pos
	npc.npc_data = enemy_data.duplicate(true)
	npc.name = "Minion_%d_%d" % [Time.get_ticks_msec(), randi() % 1000]
	# 标记召唤者（用于归属追踪，minion 死亡不影响召唤者）
	var owner_node = opts.get("owner", null)
	if owner_node != null:
		npc.set_meta("summoner", owner_node)
	# 加入 object_layer（YSort 容器）
	if world.object_layer:
		world.object_layer.add_child(npc)
	else:
		world.add_child(npc)
	EventBus.emit("enemy_spawned", {
		"enemy": npc,
		"position": pos,
		"type": enemy_id
	})
	return npc


## 获取敌人数据
func get_enemy_data(enemy_id: String) -> Dictionary:
	if not _cache_built:
		_build_enemy_cache()
	return _enemy_data_by_id.get(enemy_id, {})


## 是否达到生成上限（供 Boss 召唤前判断）
func is_at_spawn_cap() -> bool:
	return _get_alive_enemy_count() >= DifficultyManager.get_max_enemies()

func _process(delta: float) -> void:
	if GameManager.current_state != GameManager.GameState.PLAYING:
		return
	if not _cache_built:
		_build_enemy_cache()
		return

	_spawn_timer += delta
	if _spawn_timer < SPAWN_INTERVAL:
		return
	_spawn_timer = 0.0

	_cleanup_far_enemies()
	_try_spawn()

# ============================================================
# Spawn Logic
# ============================================================
func _try_spawn() -> void:
	## 尝试生成敌人
	var time_sys: TimeSystem = get_node_or_null("/root/Main/TimeSystem") as TimeSystem
	if not time_sys:
		return

	var period: String = time_sys.get_time_period()
	# 只在傍晚和夜晚生成
	if period != "night" and period != "evening":
		return

	# 检查生成上限（数据驱动：随难度变化）
	var max_enemies: int = DifficultyManager.get_max_enemies()
	var current_count: int = _get_alive_enemy_count()
	if current_count >= max_enemies:
		return

	# 获取玩家（通过 group 查找，避免 reparent 后路径失效）
	var player: Player = get_tree().get_first_node_in_group("player") as Player
	if not is_instance_valid(player):
		return
	if player.is_dead:
		return

	# 获取世界
	var world: World = get_node_or_null("/root/Main/World") as World
	if not world:
		return

	if _enemy_data_cache.is_empty():
		return

	# 生成数量：夜晚倍率 × 难度倍率
	var night_mult: float = DifficultyManager.get_night_spawn_mult()
	var to_spawn: int = int(1 + (night_mult - 1.0) * randf())
	to_spawn = min(to_spawn, max_enemies - current_count)

	for i in range(to_spawn):
		_spawn_single_enemy(player, world)

func _spawn_single_enemy(player: Player, world: World) -> void:
	## 生成单个敌人
	## 生成位置按 enemy_data.spawn_terrains 字段过滤（数据驱动）
	## spawn_terrains 未指定时，默认不允许在水上生成（向后兼容）
	# 随机选择敌人类型
	var enemy_data: Dictionary = _enemy_data_cache[randi() % _enemy_data_cache.size()]

	# 读取该 enemy 允许生成的地形列表（数据驱动）
	# spawn_terrains 字段为字符串数组（如 ["grass", "dirt"]），为空表示用默认规则
	var spawn_terrains: Array = []
	var st_val = enemy_data.get("spawn_terrains", null)
	if st_val is Array:
		spawn_terrains = st_val

	# 查找有效生成位置
	var spawn_pos: Vector2 = _find_spawn_position(player, world, spawn_terrains)
	if spawn_pos == Vector2.ZERO:
		return  # 找不到有效位置

	# 创建 NPC 实例
	var npc_script: Script = preload("res://Characters/NPC.gd")
	var npc: NPC = npc_script.new()
	npc.position = spawn_pos
	npc.npc_data = enemy_data.duplicate(true)
	npc.name = "Enemy_%d" % Time.get_ticks_msec()
	# 加到 object_layer（YSort 容器），与物件/玩家统一深度排序
	if world.object_layer:
		world.object_layer.add_child(npc)
	else:
		world.add_child(npc)

	EventBus.emit("enemy_spawned", {
		"enemy": npc,
		"position": spawn_pos,
		"type": enemy_data.get("id", "")
	})

func _find_spawn_position(player: Player, world: World, allowed_terrains: Array) -> Vector2:
	## 在玩家周围寻找有效生成位置
	## 地形过滤规则（数据驱动）：
	##   - allowed_terrains 非空：tile 类型必须在列表中
	##   - allowed_terrains 为空：默认排除 water（向后兼容）
	## 其他条件：不在对象上、在世界边界内
	for _attempt in range(10):
		var angle: float = randf() * TAU
		var dist: float = SPAWN_DISTANCE_MIN + randf() * (SPAWN_DISTANCE_MAX - SPAWN_DISTANCE_MIN)
		var pos: Vector2 = player.position + Vector2(cos(angle), sin(angle)) * dist

		# 检查世界边界
		var world_size: Vector2 = world.world_data.get("size", Vector2(200, 200))
		var max_px: float = world_size.x * 32.0
		var max_py: float = world_size.y * 32.0
		if pos.x < 32.0 or pos.x > max_px - 32.0:
			continue
		if pos.y < 32.0 or pos.y > max_py - 32.0:
			continue

		# 检查瓦片类型是否符合 enemy 的 spawn_terrains 规则
		var tile_pos: Vector2 = (pos / 32.0).floor()
		var tile: Dictionary = world.get_tile(tile_pos)
		var ttype: String = String(tile.get("type", ""))
		if not _is_terrain_allowed(ttype, allowed_terrains):
			continue

		# 检查是否有对象
		var objects: Dictionary = world.world_data.get("objects", {})
		if objects.has(tile_pos):
			continue

		return pos

	return Vector2.ZERO  # 找不到有效位置

func _is_terrain_allowed(ttype: String, allowed_terrains: Array) -> bool:
	## 判断 tile 类型是否允许生成敌人
	## - allowed_terrains 非空：必须在列表中（数据驱动）
	## - allowed_terrains 为空：默认排除 water（向后兼容，未配置 spawn_terrains 的 enemy 不在水中生成）
	if not allowed_terrains.is_empty():
		return allowed_terrains.has(ttype)
	# 默认规则：不在水中生成
	return ttype != "water"

# ============================================================
# Cleanup
# ============================================================
func _get_alive_enemy_count() -> int:
	## 获取当前存活的敌人数量
	var enemies: Array = get_tree().get_nodes_in_group("enemies")
	var count: int = 0
	for enemy in enemies:
		if is_instance_valid(enemy) and not enemy.is_dead:
			count += 1
	return count

func _cleanup_far_enemies() -> void:
	## §7.5 性能预算：清理远距敌人
	## - 仅当活跃敌人总数达到上限（DifficultyManager.get_max_enemies()）时才触发清理
	## - 优先 queue_free 距离玩家 >DESPAWN_DISTANCE 的低级丧尸
	## - Boss / 精英 / 玩家召唤的 minion 不会被清理（保留在场景中，AI 由 NPC._process 远距 2Hz 降频）
	var current_count: int = _get_alive_enemy_count()
	var max_enemies: int = DifficultyManager.get_max_enemies()
	if current_count < max_enemies:
		return  # 未达上限，远距单位保留（AI 降频处理）
	# 已达上限：扫描远距低级敌人
	var player: Player = get_tree().get_first_node_in_group("player") as Player
	if not is_instance_valid(player):
		return
	var enemies: Array = get_tree().get_nodes_in_group("enemies")
	var to_free: Array = []
	for enemy in enemies:
		if not is_instance_valid(enemy):
			continue
		if enemy.is_dead:
			continue
		# Boss 永不清理（按策划案保留）
		if enemy.get("_is_boss") == true:
			continue
		# 玩家召唤的 minion（如玩家技能召唤的）保留
		if enemy.has_meta("player_summon"):
			continue
		# 距离判定
		if player.position.distance_to(enemy.position) > DESPAWN_DISTANCE:
			to_free.append(enemy)
	# 清理（仅清理到 max_enemies 为止，保留较近的敌人）
	var need_free: int = current_count - max_enemies
	need_free = mini(need_free, to_free.size())
	for i in range(need_free):
		to_free[i].queue_free()
