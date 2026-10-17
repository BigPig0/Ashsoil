extends Character
class_name NPC
## NPC 基类
## AI 行为（FSM + BT 混合架构）、巡逻、交互
##
## §7 AI 行为设计：
##   - §7.1 FSM 6 状态：IDLE / PATROL / CHASE / ATTACK / FLEE / DEAD
##   - §7.2 行为树（可选，Boss 用）：在 FSM 的 ATTACK 状态内 tick BT 决定具体行动
##   - §7.3 仇恨机制：AggroList 维护距离/伤害/治疗权重，5 秒未见移除
##   - §7.4 阵营矩阵：FactionManager 查询 5 阵营关系（NEUTRAL/FLEE/ATTACK/HOSTILE）

# ============================================================
# AI State（§7.1）
# ============================================================
enum AIState { IDLE, PATROL, CHASE, ATTACK, FLEE, DEAD }

var ai_state: int = AIState.IDLE
var patrol_points: Array[Vector2] = []
var patrol_index: int = 0
var detect_range: float = 200.0
var attack_range: float = 50.0
var target: Node = null  # 缓存 aggro_list.get_current_target()，兼容旧代码

# 攻击冷却
var _attack_timer: float = 0.0
var _attack_cooldown: float = 1.0

# §7.5 AI tick 降频计数器（中距离单位每 3 帧 tick 一次）
var _ai_tick_counter: int = 0

# ============================================================
# NPC Data
# ============================================================
var npc_data: Dictionary = {}
var faction: String = "wildlife"            # 兼容字段：旧代码使用
var is_hostile: bool = false                # 数据覆盖：数据明确指定时强制敌对
var self_faction_id: String = "faction.wildlife"  # §7.4 自身阵营 ID（用于查询关系矩阵）

# ============================================================
# §7.3 仇恨机制
# ============================================================
var aggro_list: AggroList = AggroList.new()

# ============================================================
# §7.2 行为树（可选，Boss 用）
# ============================================================
var bt_tree: BTNode.BehaviorTree = null
var _is_boss: bool = false

# §12.5 Boss 阶段切换
#   stage=0 → 阶段 1（HP>50%）：纯近战
#   stage=1 → 阶段 2（HP≤50%）：召唤援军 + 攻速 ×1.5
# 阶段切换仅触发一次（_boss_stage2_triggered=true 后不再触发）
var boss_stage: int = 0
var _boss_stage2_triggered: bool = false

# Boss 召唤配置（从 npc_data 读取）
#   summon_minion_id: 召唤的 minion enemy_id（如 "enemy.zombie.normal"）
#   summon_count: 单次召唤数量（默认 3）
#   summon_cooldown: 召唤冷却秒数（默认 15s）
#   summon_minion_cap: 场上 minion 上限（默认 6，超出不再召唤）
var _boss_summon_minion_id: String = ""
var _boss_summon_count: int = 3
var _boss_summon_cooldown: float = 15.0
var _boss_summon_cap: int = 6
var _boss_summon_timer: float = 0.0  # 召唤冷却计时

# ============================================================
# Lifecycle
# ============================================================
func _ready() -> void:
	super._ready()
	_apply_npc_data()
	_create_sprite()
	add_to_group("enemies")
	z_index = 0  # 2.5D Y-sort：与物件/玩家统一深度排序

func _create_sprite() -> void:
	## 创建 NPC 视觉表示（红色方块）
	var rect: ColorRect = ColorRect.new()
	rect.name = "Sprite"
	rect.size = Vector2(24, 24)
	rect.position = Vector2(-12, -12)
	# 根据敌人类型设置颜色
	var hp: int = npc_data.get("hp", 50)
	if hp > 100:
		rect.color = Color(0.5, 0.1, 0.1, 1)  # 大型敌人深红
	else:
		rect.color = Color(0.8, 0.2, 0.2, 1)  # 普通敌人红色
	add_child(rect)

func _apply_npc_data() -> void:
	if npc_data.is_empty():
		return
	character_name = npc_data.get("name", "NPC")
	# 生命值：优先 hp，其次 base_health
	# 倍率叠加顺序：DifficultyManager（§12.2 难度）→ ProgressionManager（§5.2 进度曲线）→ 疲劳期降强度
	var base_hp: int = int(npc_data.get("hp", npc_data.get("base_health", 50)))
	var difficulty_hp: int = DifficultyManager.scale_enemy_hp(base_hp)
	var progression_hp: int = int(round(float(difficulty_hp) * ProgressionManager.get_zombie_hp_mult() * ProgressionManager.get_fatigue_debuff_mult()))
	max_health = maxi(1, progression_hp)
	current_health = max_health
	strength = int(npc_data.get("base_strength", 3))
	agility = int(npc_data.get("base_agility", 3))
	speed = int(npc_data.get("base_speed", npc_data.get("speed", 3)))

	# §7.4 阵营推断：从 race 通过 FactionManager 查询阵营矩阵
	# race → faction 映射由 FactionManager._RACE_FACTION_MAP 处理（支持 race.zombie_* / race.demon_* 等前缀）
	var race: String = npc_data.get("race", "")
	self_faction_id = FactionManager.get_faction_for_race(race)
	# 兼容旧 faction 字段（旧代码用 "zombie"/"wildlife" 短名）
	faction = self_faction_id.get_slice(".", 1) if self_faction_id.find(".") >= 0 else self_faction_id
	# 数据覆盖：npc_data.is_hostile=true 时强制 is_hostile=true
	# 否则基于阵营矩阵判断对玩家阵营是否敌对
	if npc_data.has("is_hostile") and bool(npc_data.get("is_hostile")):
		is_hostile = true
	else:
		is_hostile = FactionManager.is_hostile(self_faction_id, "faction.player")

	# Boss 标识：race.begins_with("race.boss") 或 npc_data.is_boss=true
	_is_boss = race.begins_with("race.boss") or bool(npc_data.get("is_boss", false))
	if _is_boss:
		# 加载 Boss 召唤配置（数据驱动，可在 enemy 数据中指定）
		_boss_summon_minion_id = String(npc_data.get("summon_minion_id", ""))
		_boss_summon_count = int(npc_data.get("summon_count", 3))
		_boss_summon_cooldown = float(npc_data.get("summon_cooldown", 15.0))
		_boss_summon_cap = int(npc_data.get("summon_minion_cap", 6))
		_build_default_boss_bt(0)

	# 加载种族数据，填充 walkable_terrains 和触碰体积（数据驱动）
	if not race.is_empty():
		var race_data = DataRegistry.get_data("races", race)
		if race_data is Dictionary and not race_data.is_empty():
			var wt = race_data.get("walkable_terrains", [])
			if wt is Array:
				walkable_terrains = wt
			# 加载 collision_size 并重建碰撞体
			apply_race_collision(race_data)
	armor = int(npc_data.get("armor", 0))
	knockback_resist = float(npc_data.get("knockback_resist", 0.0))
	# aggro_range（瓦片）→ detect_range（像素）
	var aggro: int = int(npc_data.get("aggro_range", 10))
	detect_range = float(aggro) * 32.0
	attack_range = 40.0  # 近战攻击范围（像素）
	# 攻击间隔由 attack_speed 决定
	var atk_speed: float = float(npc_data.get("attack_speed", 1.0))
	_attack_cooldown = 1.5 / atk_speed if atk_speed > 0.0 else 1.5

func _process(delta: float) -> void:
	if current_health <= 0:
		return

	# 攻击冷却递减（始终执行，不受距离影响）
	if _attack_timer > 0.0:
		_attack_timer -= delta

	# §12.5 Boss 召唤冷却递减（始终执行，不受 AI 降频影响）
	if _is_boss and _boss_summon_timer > 0.0:
		_boss_summon_timer -= delta
		if _boss_summon_timer < 0.0:
			_boss_summon_timer = 0.0

	# §6.4.3 击退硬直：硬直期间无法做出任何 AI 行动（保持原地）
	if stagger_timer > 0.0:
		stagger_timer = maxf(stagger_timer - delta, 0.0)
		return

	# §7.5 AI tick 降频：根据距离玩家降低 tick 频率
	# 近距 <800px → 30Hz（每帧）；中距 800~1500px → 10Hz（每 3 帧）；远距 >1500px → 2Hz（每 15 帧）
	# 远距单位保留在场景中但 AI 降频，仅在 SpawnSystem 触发上限溢出时 queue_free
	var should_tick_ai: bool = true
	var player: Player = get_tree().get_first_node_in_group("player") as Player
	if is_instance_valid(player):
		var dist: float = position.distance_to(player.position)
		var tick_period: int = 1  # 近距每帧
		if dist > 1500.0:
			tick_period = 15  # 远距 2Hz（每 15 帧 tick 一次）
		elif dist > 800.0:
			tick_period = 3   # 中距 10Hz（每 3 帧 tick 一次）
		if tick_period > 1:
			_ai_tick_counter += 1
			if _ai_tick_counter < tick_period:
				should_tick_ai = false
			else:
				_ai_tick_counter = 0

	if not should_tick_ai:
		return

	# §7.3 仇恨列表维护：每帧清理过期仇恨（5 秒未见移除）
	aggro_list.update(delta, position, detect_range)
	# 缓存当前仇恨目标到 target 字段（兼容旧代码所有 target 引用）
	target = aggro_list.get_current_target()

	match ai_state:
		AIState.IDLE: _process_idle(delta)
		AIState.PATROL: _process_patrol(delta)
		AIState.CHASE: _process_chase(delta)
		AIState.ATTACK: _process_attack(delta)
		AIState.FLEE: _process_flee(delta)

# ============================================================
# AI Behaviors
# ============================================================
func _process_idle(delta: float) -> void:
	# §7.3/§7.4 检测附近敌对阵营实体
	_detect_enemies()
	if patrol_points.size() > 0:
		ai_state = AIState.PATROL

func _process_patrol(delta: float) -> void:
	_detect_enemies()
	if patrol_points.is_empty():
		ai_state = AIState.IDLE
		return

	var target_pos := patrol_points[patrol_index]
	var dist := position.distance_to(target_pos)
	if dist < 10:
		patrol_index = (patrol_index + 1) % patrol_points.size()
	else:
		_move_toward(target_pos, delta)

func _process_chase(delta: float) -> void:
	if not is_instance_valid(target):
		ai_state = AIState.IDLE
		return

	var dist := position.distance_to(target.position)
	if dist <= attack_range:
		ai_state = AIState.ATTACK
	elif dist > detect_range * 2:
		# §7.3 目标超出视野 2 倍距离，从仇恨列表移除
		aggro_list.remove(target)
		target = null
		ai_state = AIState.IDLE
	else:
		_move_toward(target.position, delta)

func _process_attack(delta: float) -> void:
	if not is_instance_valid(target):
		ai_state = AIState.IDLE
		return

	var dist: float = position.distance_to(target.position)
	if dist > attack_range:
		ai_state = AIState.CHASE
		return

	# §7.2 Boss 行为树：在 ATTACK 状态内 tick BT 决定具体行动顺序
	if bt_tree != null:
		var _bt_status: int = bt_tree.tick(self, delta)
		# BT 内部已处理攻击逻辑（通过 bt_attack 方法）
		return

	# 普通敌人：直接攻击
	# 攻击冷却未到，等待
	if _attack_timer > 0.0:
		return

	_perform_melee_attack(target)

func _perform_melee_attack(target_node: Node) -> void:
	## 执行近战攻击（NPC 直接调 target.take_damage，无 MeleeHitbox）
	_attack_timer = _attack_cooldown
	var damage: int = _get_npc_melee_damage()
	if target_node.has_method("take_damage"):
		var dealt: int = target_node.take_damage(damage, self)
		EventBus.emit("npc_attack", {"npc": self, "target": target_node, "damage": dealt})
		# 击退效果
		_apply_knockback(target_node)

func _get_npc_melee_damage() -> int:
	## 获取 NPC 近战伤害：优先 attack_types.melee.power，回退到 legacy damage 字段
	## 应用难度倍率（§12.2）
	var base_damage: int = 5
	var attack_types_raw = npc_data.get("attack_types", null)
	if attack_types_raw is Array:
		for atk in attack_types_raw:
			if atk is Dictionary:
				base_damage = int(atk.get("power", 0))
				break
	else:
		# 回退：legacy damage 字段（默认 5）
		base_damage = int(npc_data.get("damage", 5))
	# §5.2 倍率叠加：难度 → 进度曲线 → 疲劳期降强度
	var difficulty_dmg: int = DifficultyManager.scale_enemy_damage(base_damage)
	var progression_dmg: int = int(round(float(difficulty_dmg) * ProgressionManager.get_zombie_damage_mult() * ProgressionManager.get_fatigue_debuff_mult()))
	return maxi(1, progression_dmg)

## NPC 移速：基类 get_move_speed() × 难度倍率（§12.2）
func get_move_speed() -> float:
	return super.get_move_speed() * DifficultyManager.get_enemy_speed_mult()

func _process_flee(delta: float) -> void:
	if not is_instance_valid(target):
		ai_state = AIState.IDLE
		return

	var flee_dir: Vector2 = (position - target.position).normalized()
	position += flee_dir * get_move_speed() * delta

func _detect_enemies() -> void:
	## §7.3/§7.4 视线触发仇恨：扫描周围敌对阵营实体
	## - 中立（NEUTRAL）：跳过
	## - 逃避（FLEE）：发现威胁立即进入 FLEE 状态
	## - 攻击/敌对（ATTACK/HOSTILE）：累积距离仇恨，仇恨最高者自动成为 target
	# 优化：先看玩家（最常见情况），再扫 enemies 组
	var candidates: Array = []
	var player_node = get_tree().get_first_node_in_group("player")
	if is_instance_valid(player_node) and not (player_node is Player and player_node.is_dead):
		candidates.append(player_node)
	for n in get_tree().get_nodes_in_group("enemies"):
		if n == self or not is_instance_valid(n):
			continue
		candidates.append(n)

	for entity in candidates:
		var entity_faction: String = _get_entity_faction(entity)
		var relation: int = FactionManager.get_relation(self_faction_id, entity_faction)
		if relation == FactionManager.Relation.NEUTRAL:
			continue
		var entity_pos: Vector2 = entity.position
		var dist: float = position.distance_to(entity_pos)
		if dist > detect_range:
			continue
		if relation == FactionManager.Relation.FLEE:
			# §7.4 逃避：发现威胁立即 FLEE（如 wildlife 见到 zombie）
			aggro_list.set_temporal_target(entity)
			ai_state = AIState.FLEE
			return
		# ATTACK 或 HOSTILE：累积距离仇恨（HOSTILE 自动 ×1.5 由 FactionManager.get_threat_mult 提供）
		# add_distance_threat 内部已使用基础值 100，不叠加 threat_mult
		# 此处对 HOSTILE 单独追加一次仇恨以体现敌对关系
		aggro_list.add_distance_threat(entity, dist, detect_range)
		if relation == FactionManager.Relation.HOSTILE:
			# §7.3 敌对阵营额外仇恨 ×1.5（与 take_damage 的伤害权重独立）
			aggro_list.add(entity, 20.0, FactionManager.HOSTILE_THREAT_MULT)
		# 若有仇恨目标，进入 CHASE
		var top: Node = aggro_list.get_top()
		if top != null and ai_state == AIState.IDLE:
			ai_state = AIState.CHASE

func _get_entity_faction(entity: Node) -> String:
	## 获取实体的阵营 ID（优先 self_faction_id，回退 race）
	# NPC 实例：直接读 self_faction_id
	if entity is NPC:
		return String(entity.get("self_faction_id"))
	# Player：默认 faction.player
	if entity.is_in_group("player"):
		return "faction.player"
	# 其他实体：尝试读 faction 字段
	var f = entity.get("self_faction_id")
	if f != null and String(f) != "":
		return String(f)
	f = entity.get("faction")
	if f != null and String(f) != "":
		var fstr: String = String(f)
		# 兼容短名："zombie" → "faction.zombie"
		if not fstr.begins_with("faction."):
			return "faction." + fstr
		return fstr
	return "faction.wildlife"

func _move_toward(target_pos: Vector2, delta: float) -> void:
	var dir: Vector2 = (target_pos - position).normalized()
	var new_pos: Vector2 = position + dir * get_move_speed() * delta
	# 地形通行检查（数据驱动，读 walkable_terrains）
	var world: World = get_node_or_null("/root/Main/World") as World
	if world:
		var tile_pos: Vector2 = (new_pos / 32.0).floor()
		var tile: Dictionary = world.get_tile(tile_pos)
		var ttype: String = String(tile.get("type", ""))
		if not is_terrain_walkable(ttype):
			return  # 目标地形不可通行，停止移动
	position = new_pos
	position_changed.emit(position)

func _apply_knockback(victim: Node) -> void:
	## 对目标施加击退
	if not is_instance_valid(victim):
		return
	var knockback_force: float = npc_data.get("knockback", 5.0)
	var resist: float = 0.0
	var victim_resist = victim.get("knockback_resist")
	if victim_resist != null:
		resist = float(victim_resist)
	var effective: float = knockback_force * (1.0 - resist)
	if effective > 0.1:
		var dir: Vector2 = (victim.position - position).normalized()
		victim.position += dir * effective * 10.0

# ============================================================
# §7.2 行为树接口（供 BT 节点调用）
# ============================================================

## BT MoveTo：朝仇恨目标移动
func bt_move_to(target_pos: Vector2, delta: float) -> void:
	_move_toward(target_pos, delta)

## BT Attack：执行攻击，返回 BTNode.Status
func bt_attack() -> int:
	if not is_instance_valid(target):
		return BTNode.Status.FAILURE
	var dist: float = position.distance_to(target.position)
	if dist > attack_range:
		return BTNode.Status.FAILURE
	if _attack_timer > 0.0:
		return BTNode.Status.RUNNING
	_perform_melee_attack(target)
	return BTNode.Status.SUCCESS

## BT Summon：召唤援军（Boss 用，§12.5 阶段 2 触发）
## 调用 SpawnSystem.spawn_npc_at 在 Boss 周围生成 minion
## 受 _boss_summon_timer 冷却和 _boss_summon_cap 上限约束
## minion 数据由 npc_data.summon_minion_id 指定
func bt_summon(count: int) -> int:
	if not _is_boss:
		return BTNode.Status.FAILURE
	# 未配置召唤 minion ID：返回 FAILURE（让 BT 走下一条分支）
	if _boss_summon_minion_id.is_empty():
		return BTNode.Status.FAILURE
	# 冷却未到：返回 RUNNING（等待冷却）
	if _boss_summon_timer > 0.0:
		return BTNode.Status.RUNNING
	# 场上 minion 数量已达上限：返回 RUNNING 等待
	var alive_minions: int = _count_alive_minions()
	if alive_minions >= _boss_summon_cap:
		return BTNode.Status.RUNNING
	# SpawnSystem 接入
	var spawn_sys: SpawnSystem = get_node_or_null("/root/Main/SpawnSystem") as SpawnSystem
	if spawn_sys == null:
		return BTNode.Status.FAILURE
	# 全局生成上限保护（避免 Boss 召唤突破 DifficultyManager.max_enemies）
	if spawn_sys.is_at_spawn_cap():
		return BTNode.Status.RUNNING
	var to_spawn: int = mini(count, _boss_summon_cap - alive_minions)
	var spawned: int = 0
	for i in range(to_spawn):
		var offset: Vector2 = Vector2(randf_range(-1.0, 1.0), randf_range(-1.0, 1.0)).normalized() * 60.0
		var pos: Vector2 = position + offset
		var minion: NPC = spawn_sys.spawn_npc_at(_boss_summon_minion_id, pos, {
			"skip_terrain_check": true,  # Boss 召唤允许任意地形
			"owner": self
		})
		if minion != null:
			spawned += 1
	if spawned > 0:
		_boss_summon_timer = _boss_summon_cooldown
		EventBus.emit("boss_summon", {
			"boss": self,
			"count": spawned,
			"minion_id": _boss_summon_minion_id
		})
		return BTNode.Status.SUCCESS
	return BTNode.Status.FAILURE

## 统计当前 Boss 召唤且仍存活的小弟数量
func _count_alive_minions() -> int:
	var enemies: Array = get_tree().get_nodes_in_group("enemies")
	var count: int = 0
	for e in enemies:
		if not is_instance_valid(e):
			continue
		if e == self:
			continue
		var summoner = e.get_meta("summoner", null)
		if summoner == self:
			count += 1
	return count

## BT CastAbility：释放异能（新人类 NPC 用，预留接口）
## 当前异能系统未实现，返回 FAILURE
func bt_cast_ability(_ability_id: String) -> int:
	return BTNode.Status.FAILURE

## 构建默认 Boss 行为树（§7.2 + §12.5 阶段切换）
## stage=0（阶段 1，HP>50%）：纯近战
##   Selector:
##     - Sequence: [HasTarget, Attack]
##     - Sequence: [HasTarget, MoveTo]
## stage=1（阶段 2，HP≤50%）：召唤援军（带冷却）+ 攻击 + 追击
##   Selector:
##     - Cooldown(15s): Sequence [HasTarget, Summon(3)]   # 召唤援军（带冷却）
##     - Sequence: [HasTarget, Attack]
##     - Sequence: [HasTarget, MoveTo]
func _build_default_boss_bt(stage: int = 0) -> void:
	boss_stage = stage
	var root: BTNode
	if stage == 0:
		# 阶段 1：纯近战攻击
		root = BTNode.Selector.new([
			BTNode.Sequence.new([
				BTNode.HasTarget.new(),
				BTNode.Attack.new()
			]),
			BTNode.Sequence.new([
				BTNode.HasTarget.new(),
				BTNode.MoveTo.new()
			])
		])
	else:
		# 阶段 2：召唤援军（带冷却）+ 攻击
		root = BTNode.Selector.new([
			BTNode.Cooldown.new(
				BTNode.Sequence.new([
					BTNode.HasTarget.new(),
					BTNode.Summon.new(_boss_summon_count)
				]),
				_boss_summon_cooldown
			),
			BTNode.Sequence.new([
				BTNode.HasTarget.new(),
				BTNode.Attack.new()
			]),
			BTNode.Sequence.new([
				BTNode.HasTarget.new(),
				BTNode.MoveTo.new()
			])
		])
	bt_tree = BTNode.BehaviorTree.new(root)
	print("[NPC] Boss 行为树已挂载 (stage=%d): %s" % [stage, character_name])

## §12.5 Boss 阶段切换：HP ≤ 50% 时切换到阶段 2
## 切换时：
##   - 重建 BT（增加 Summon 节点）
##   - 攻击间隔 ×0.6（攻速 +66%）
##   - 发射 boss_stage_changed 事件（供 Main 监听做屏幕震动/BGM 切换）
func _check_boss_stage_transition() -> void:
	if not _is_boss:
		return
	if _boss_stage2_triggered:
		return
	if max_health <= 0:
		return
	var hp_ratio: float = float(current_health) / float(max_health)
	if hp_ratio <= 0.5:
		_boss_stage2_triggered = true
		# 攻击间隔缩短（攻速 +66%）
		_attack_cooldown = maxf(0.3, _attack_cooldown * 0.6)
		# 重建 BT 为阶段 2
		_build_default_boss_bt(1)
		# 发射阶段切换事件（§12.5 视觉/音频提示由 Main 监听处理）
		EventBus.emit("boss_stage_changed", {
			"boss": self,
			"new_stage": 1,
			"hp_ratio": hp_ratio
		})
		print("[NPC] Boss 进入阶段 2: %s (HP=%.0f%%)" % [character_name, hp_ratio * 100.0])

# ============================================================
# Damage
# ============================================================
func take_damage(amount: int, source: Node = null) -> int:
	var dmg: int = super.take_damage(amount, source)
	if current_health > 0:
		# §7.3 伤害触发：被攻击立即累积仇恨（基础值=伤害量 × 1.5）
		# 敌对阵营额外 ×1.5（HOSTILE 关系）
		if source != null:
			var source_faction: String = _get_entity_faction(source)
			var threat_mult: float = FactionManager.get_threat_mult(self_faction_id, source_faction)
			# 伤害权重 1.5（DAMAGE_THREAT_MULT）× 阵营敌对权重（HOSTILE 时 1.5）
			aggro_list.add(source, float(amount) * AggroList.DAMAGE_THREAT_MULT, threat_mult)
			# 临时锁定攻击者（覆盖距离优先）
			aggro_list.set_temporal_target(source)
		# 状态切换
		if current_health < max_health * 0.3:
			ai_state = AIState.FLEE
		elif source != null:
			ai_state = AIState.CHASE
		# §12.5 Boss 阶段切换检查（HP ≤ 50% 时触发一次）
		_check_boss_stage_transition()
	return dmg

func die(killer: Node = null) -> void:
	## NPC 死亡：掉落物品并移除
	if is_dead:
		return
	ai_state = AIState.DEAD
	# §7.3 死亡时清空仇恨列表
	aggro_list.clear()
	_drop_loot(killer)
	# 延迟移除节点
	call_deferred("queue_free")

func _drop_loot(killer: Node) -> void:
	## 根据敌人数据掉落物品
	var drops: Array = npc_data.get("drops", [])
	if drops.is_empty():
		return
	var drop_pos: Vector2 = (position / 32.0).floor()
	var drop_items: Array = []
	for drop in drops:
		var chance: float = float(drop.get("chance", 1.0))
		var item_id: String = drop.get("id", "")
		# §6 保底：稀有掉落 N 次内必出
		if not DropLuck.roll(item_id, chance):
			continue
		# 应用难度资源产出倍率（§12.2）：简单 1.3×，噩梦 0.8×
		var count: int = DifficultyManager.scale_resource_drop(int(drop.get("count", 1)))
		var item_data = DataRegistry.get_item(item_id)
		if item_data != null and item_data is Dictionary:
			var item: Dictionary = item_data.duplicate(true)
			item["quantity"] = count
			drop_items.append(item)
	if not drop_items.is_empty():
		EventBus.emit("drop_bag_created", {
			"position": drop_pos,
			"items": drop_items
		})
