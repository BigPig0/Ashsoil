extends CharacterBody3D
class_name NPC3D
## 3D NPC/敌人基类（Phase 3，策划 §7.1 FSM + ⚡.6 Phase 3）
##
## 数据驱动：enemies 类别 JSON（hp/speed/damage/aggro_range/drops…），不写死数值
## FSM：IDLE → WANDER → CHASE → ATTACK → DEAD（受击强制进入 CHASE 锁定攻击者）
## 视觉：Low-Poly 占位身体（正式模型 Phase 3 后期由美术管线提供），头顶名字+血量 Label3D
## 战斗：近战接触攻击；伤害经 CombatSystem.deal_damage（entity_damaged MOD 钩子）

signal died(npc: NPC3D)

enum AIState { IDLE, WANDER, CHASE, ATTACK, FLEE, DEAD }

const GRAVITY: float = 20.0
const TURN_SPEED: float = 8.0
const ATTACK_RANGE: float = 1.6
const ATTACK_COOLDOWN: float = 1.4
const WANDER_RADIUS: float = 6.0
const DEAD_FADE_TIME: float = 1.5

var npc_id: String = ""
var npc_name: String = "未知生物"
var enemy_data: Dictionary = {}
var armor: float = 0.0
var max_hp: float = 50.0
var hp: float = 50.0
var move_speed: float = 1.5
var damage: float = 10.0
var aggro_range: float = 12.0

var state: AIState = AIState.IDLE
var player_ref: Player3D = null
var combat_system: CombatSystem = null		## 由 Main3D 注入（战斗走 entity_damaged MOD 钩子）
var _nav_agent: NavigationAgent3D = null

## 野生动物（P1 生存循环）：behavior = hostile / neutral / passive / skittish
var is_animal: bool = false
var behavior: String = "hostile"
var flee_range: float = 0.0
var flee_speed_mult: float = 1.3
var _provoked: bool = false				## 中立动物被攻击后进入反击
var _body_type: String = ""
var _body_color: Color = Color(0.42, 0.55, 0.33)
var _body_size: Array = [0.5, 0.5, 0.9]

var _wander_target: Vector3 = Vector3.ZERO
var _wander_timer: float = 0.0
var _attack_timer: float = 0.0
var _dead_timer: float = 0.0
var _flash_timer: float = 0.0
var _visual = null						## CharacterModel（敌人）或 AnimalModel（野生动物）
var _hp_label: Label3D = null
var _terrain_world: TerrainWorld = null

## 异能（abilities 数据驱动）
var _abilities: Array = []				## ability 数据字典列表
var _ability_timers: Dictionary = {}	## ability_id → 冷却剩余
var _ranged_ability: Dictionary = {}	## 有 projectile 的主动异能（远程型）
var _trigger_ability: Dictionary = {}	## trigger 异能（死亡爆炸等）
var _charge_ability: Dictionary = {}	## 冲刺异能
var _charge_timer: float = 0.0
var _is_charging: bool = false
var is_boss_unit: bool = false		## 首领（alpha/giant），追击带狂暴（zombie_rage：HP<50% 加速）


func setup(data: Dictionary, world: TerrainWorld, p_player: Player3D) -> void:
	## 从敌人数据 JSON 初始化（enemies 类别）
	_terrain_world = world
	player_ref = p_player
	enemy_data = data
	npc_id = str(data.get("id", ""))
	npc_name = str(data.get("name", "未知生物"))
	max_hp = float(data.get("hp", 50))
	hp = max_hp
	move_speed = float(data.get("speed", 1.5))
	damage = float(data.get("damage", 10))
	armor = float(data.get("armor", 0))
	aggro_range = float(data.get("aggro_range", 12))
	behavior = str(data.get("behavior", "hostile"))
	is_animal = bool(data.get("wild", false)) or behavior != "hostile"
	flee_range = float(data.get("flee_range", 0.0))
	flee_speed_mult = float(data.get("flee_speed_mult", 1.3))
	_body_type = str(data.get("body_type", "quadruped"))
	if data.get("body_color", null) is Array:
		var c: Array = data.get("body_color")
		if c.size() >= 3:
			_body_color = Color(float(c[0]), float(c[1]), float(c[2]))
	if data.get("body_size", null) is Array:
		_body_size = data.get("body_size")
	_load_abilities(data.get("abilities", []))


func use_navigation() -> void:
	## 绑定导航代理（Main3D 注入，NavMesh 可用时绕障）
	if _nav_agent == null:
		_nav_agent = NavigationAgent3D.new()
		_nav_agent.path_desired_distance = 0.6
		_nav_agent.target_desired_distance = 0.6
		_nav_agent.radius = 0.35
		add_child(_nav_agent)


func _nav_dir_to(target: Vector3) -> Vector3:
	var straight: Vector3 = target - global_position
	straight.y = 0.0
	if straight.length() < 0.01:
		return Vector3.ZERO
	if _nav_agent == null or not _nav_agent.is_target_reachable():
		return straight.normalized()
	_nav_agent.target_position = target
	if _nav_agent.is_navigation_finished():
		return straight.normalized()
	var next: Vector3 = _nav_agent.get_next_path_position()
	var d: Vector3 = next - global_position
	d.y = 0.0
	if d.length() < 0.1:
		return straight.normalized()
	return d.normalized()


func _load_abilities(ability_ids: Array) -> void:
	## abilities 数据驱动：喷射（projectile）/ 冲刺（charge 类 active）/ 死亡触发（trigger）
	for ability_id in ability_ids:
		var result = DataRegistry.get_data("abilities", str(ability_id))
		if not (result is Dictionary) or result.is_empty():
			continue
		var ability: Dictionary = result
		_abilities.append(ability)
		_ability_timers[str(ability.get("id", ""))] = 0.0
		match String(ability.get("type", "")):
			"active":
				if ability.has("projectile"):
					_ranged_ability = ability
				elif String(ability.get("animation", "")) == "charge":
					_charge_ability = ability
			"trigger":
				_trigger_ability = ability


func _ready() -> void:
	_build_collision()
	_build_visuals()
	add_to_group("npc3d")
	if is_animal:
		add_to_group("creature3d")
	# 敌人间互不碰撞（避免包围时拥堵），与玩家/地形正常碰撞
	collision_layer = 2
	collision_mask = 1


func _build_collision() -> void:
	var shape: CapsuleShape3D = CapsuleShape3D.new()
	shape.radius = 0.32
	shape.height = 1.7
	var col: CollisionShape3D = CollisionShape3D.new()
	col.shape = shape
	col.position = Vector3(0, 0.85, 0)
	add_child(col)


func _build_visuals() -> void:
	## 野生动物：四足/鸟类低模（AnimalModel，数据驱动体型与配色）
	if is_animal:
		var animal: AnimalModel = AnimalModel.new()
		animal.name = "AnimalModel"
		add_child(animal)
		animal.build(_body_type, _body_color, _body_size)
		_visual = animal
		_hp_label = Label3D.new()
		_hp_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		_hp_label.font_size = 18
		_hp_label.outline_size = 5
		_hp_label.position = Vector3(0, float(_body_size[1]) + 1.35, 0)
		_hp_label.no_depth_test = false
		add_child(_hp_label)
		_refresh_label()
		return
	## §2.19 V4.0：模块化 Low-Poly 模型（丧尸配色：绿灰皮肤 + 破烂衣裤），前伸双臂
	_visual = CharacterModel.new()
	_visual.name = "CharacterModel"
	add_child(_visual)
	_visual.set_arms_forward(true)
	# 首领体型（alpha/giant）：1.6× 放大
	if npc_id.contains("alpha") or npc_id.contains("giant"):
		_visual.scale = Vector3.ONE * 1.6
		is_boss_unit = true
	# 按 enemy id 派生配色差异（同种族不同个体可辨识）
	var tint: float = 0.85 + fmod(absf(float(npc_id.hash())) / 1000000.0, 0.3)
	_visual.set_appearance_all({
		"skin_color": Color(0.42 * tint, 0.55 * tint, 0.33 * tint),
		"upper_color": Color(0.28, 0.26, 0.24),
		"lower_color": Color(0.22, 0.2, 0.18),
		"shoe_color": Color(0.12, 0.1, 0.09),
		"hair_color": Color(0.1, 0.12, 0.08),
		"hairstyle": 1 if int(npc_id.hash()) % 3 != 0 else 0,
	})
	# 头顶名字 + 血量
	_hp_label = Label3D.new()
	_hp_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_hp_label.font_size = 22
	_hp_label.outline_size = 6
	_hp_label.position = Vector3(0, 2.35, 0)
	_hp_label.no_depth_test = false
	add_child(_hp_label)
	_refresh_label()


func _refresh_label() -> void:
	_hp_label.text = "%s %d/%d" % [npc_name, int(ceili(hp)), int(max_hp)]


func _physics_process(delta: float) -> void:
	if state == AIState.DEAD:
		_handle_death(delta)
		return
	if not is_on_floor():
		velocity.y -= GRAVITY * delta
	_run_fsm(delta)
	move_and_slide()
	_enforce_world_bounds()
	# 程序化动画（§2.19 V4.0）+ 异能冷却
	if _visual != null:
		_visual.animate(delta, Vector2(velocity.x, velocity.z).length(), _attack_timer > ATTACK_COOLDOWN - 0.35)
	for ability_id in _ability_timers.keys():
		_ability_timers[ability_id] = maxf(float(_ability_timers[ability_id]) - delta, 0.0)
	if _is_charging:
		_charge_timer -= delta
		if _charge_timer <= 0.0:
			_is_charging = false


func _enforce_world_bounds() -> void:
	## 世界边界：敌人不可走出创建世界范围；掉出虚空（界外无地形）直接回收
	if _terrain_world == null:
		return
	if _terrain_world.has_bounds():
		var clamped: Vector3 = _terrain_world.clamp_to_bounds(global_position, 1.0)
		if not is_equal_approx(clamped.x, global_position.x) or not is_equal_approx(clamped.z, global_position.z):
			global_position = clamped
			velocity.x = 0.0
			velocity.z = 0.0
	if global_position.y < -20.0:
		queue_free()


func _run_fsm(delta: float) -> void:
	var player_valid: bool = player_ref != null and is_instance_valid(player_ref) and player_ref.hp > 0.0
	var to_player: Vector3 = Vector3.ZERO
	var dist: float = INF
	if player_valid:
		to_player = player_ref.global_position - global_position
		to_player.y = 0.0
		dist = to_player.length()
	var flat: Vector2 = Vector2.ZERO
	match state:
		AIState.IDLE, AIState.WANDER:
			_wander_timer -= delta
			if _wander_timer <= 0.0:
				_wander_timer = randf_range(2.5, 5.5)
				var angle: float = randf() * TAU
				_wander_target = global_position + Vector3(cos(angle), 0, sin(angle)) * randf_range(2.0, WANDER_RADIUS)
				if _terrain_world != null:
					_wander_target = _terrain_world.clamp_to_bounds(_wander_target, 1.5)
				state = AIState.WANDER
			if state == AIState.WANDER:
				var to_w: Vector3 = _wander_target - global_position
				to_w.y = 0.0
				if to_w.length() < 0.4:
					state = AIState.IDLE
				else:
					flat = _steer_toward(to_w.normalized(), delta)
			# 发现玩家：敌对主动追击；中立被激怒后追击；被动/胆小逃跑
			if player_valid:
				if behavior == "hostile" and dist < aggro_range:
					state = AIState.CHASE
				elif behavior == "neutral" and _provoked and dist < aggro_range * 2.0:
					state = AIState.CHASE
				elif (behavior == "passive" or behavior == "skittish") and dist < flee_range:
					state = AIState.FLEE
		AIState.FLEE:
			if not player_valid:
				state = AIState.IDLE
			elif dist > flee_range * 2.2:
				if behavior == "skittish":
					# 鸟类受惊飞离世界（不掉落，避免刷羽毛）
					queue_free()
				else:
					state = AIState.IDLE
			else:
				flat = _steer_toward(-to_player / maxf(dist, 0.1), delta) * flee_speed_mult
		AIState.CHASE:
			if not player_valid:
				state = AIState.IDLE
			elif dist < ATTACK_RANGE:
				state = AIState.ATTACK
			elif dist > aggro_range * 1.8:
				_provoked = false
				state = AIState.IDLE
			else:
				# 远程型：保持中距离喷射（2~5.5m），过近则后撤
				if not _ranged_ability.is_empty():
					var spit_cooldown: float = float(_ranged_ability.get("cooldown", 3.0))
					var spit_id: String = str(_ranged_ability.get("id", ""))
					if dist <= 5.5 and float(_ability_timers.get(spit_id, 0.0)) <= 0.0:
						_ability_timers[spit_id] = spit_cooldown
						_fire_spit(to_player / maxf(dist, 0.1))
						flat = _steer_toward(-to_player / maxf(dist, 0.1), delta) * 0.6		# 边退边射
					elif dist < 2.0:
						flat = _steer_toward(-to_player / maxf(dist, 0.1), delta)
					else:
						flat = _steer_toward(_nav_dir_to(player_ref.global_position).limit_length(1.0), delta) * _rage_speed_mult()
					state = AIState.CHASE
				else:
					# 冲刺型：中距离触发冲锋
					if not _charge_ability.is_empty() and not _is_charging:
						var charge_id: String = str(_charge_ability.get("id", ""))
						if dist > 2.5 and dist < 7.0 and float(_ability_timers.get(charge_id, 0.0)) <= 0.0:
							_ability_timers[charge_id] = float(_charge_ability.get("cooldown", 5.0))
							_is_charging = true
							_charge_timer = 0.45
							EventBus.emit("npc_ability", {"npc": npc_id, "ability": charge_id})
					var speed_mult: float = 1.9 if _is_charging else 1.0
					flat = _steer_toward(_nav_dir_to(player_ref.global_position).limit_length(1.0), delta) * speed_mult * _rage_speed_mult()
		AIState.ATTACK:
			if not player_valid:
				state = AIState.IDLE
			else:
				# 面向玩家，脱战则追
				var target_yaw: float = atan2(-to_player.x, -to_player.z)
				rotation.y = lerp_angle(rotation.y, target_yaw, minf(TURN_SPEED * delta, 1.0))
				_attack_timer -= delta
				if dist > ATTACK_RANGE * 1.2:
					state = AIState.CHASE
				elif _attack_timer <= 0.0:
					_attack_timer = ATTACK_COOLDOWN
					if combat_system != null:
						combat_system.deal_damage(self, player_ref, int(damage))
					else:
						player_ref.take_damage(damage, self)
	velocity.x = flat.x
	velocity.z = flat.y


func _rage_speed_mult() -> float:
	## 狂暴（zombie_rage）：HP < 50% 时移速 ×1.5（alpha 首领）
	if not _abilities.is_empty():
		for ability in _abilities:
			if str(ability.get("id", "")) == "ability.zombie_rage" and hp < max_hp * 0.5:
				return 1.5
	return 1.0


func _steer_toward(dir: Vector3, delta: float) -> Vector2:
	## 平面移动 + 面向移动方向转身
	var target_yaw: float = atan2(-dir.x, -dir.z)
	rotation.y = lerp_angle(rotation.y, target_yaw, minf(TURN_SPEED * delta, 1.0))
	return Vector2(dir.x, dir.z) * move_speed


func _fire_spit(dir: Vector3) -> void:
	## 远程喷射（ability.projectile → projectiles 数据取速度；伤害走 deal_damage）
	var projectile_data: Dictionary = {}
	var proj_result = DataRegistry.get_data("projectiles", str(_ranged_ability.get("projectile", "")))
	if proj_result is Dictionary:
		projectile_data = proj_result
	var spit: Projectile3D = Projectile3D.new()
	spit.setup(
		self,
		player_ref,
		float(_ranged_ability.get("damage", 5)),
		float(projectile_data.get("speed", 12.0)),
		float(projectile_data.get("lifetime", 2.0)),
		Color(0.4, 0.75, 0.2)
	)
	# 出生位置必须在 add_child 之前设置——Projectile3D._ready 依据该位置计算瞄准方向
	spit.global_position = global_position + Vector3(0, 1.3, 0) + dir * 0.5
	get_parent().add_child(spit)
	spit.set_combat_system(combat_system)
	if _visual != null:
		_visual.play_attack()


func take_damage(amount: float, source: Node = null) -> void:
	if state == AIState.DEAD:
		return
	# 护甲减伤（§6.4：最终伤害 ≥1）
	var final_amount: float = maxf(1.0, amount - armor)
	hp = maxf(0.0, hp - final_amount)
	if _visual != null:
		_visual.play_flash()
	_refresh_label()
	# 受击反应：被动/胆小动物逃跑；中立/敌对反击
	if source is Player3D:
		player_ref = source
		if behavior == "passive" or behavior == "skittish":
			state = AIState.FLEE
		else:
			_provoked = true
			state = AIState.CHASE
	# 击退
	var dir: Vector3 = (global_position - source.global_position) if source != null and source is Node3D else Vector3.FORWARD
	dir.y = 0.0
	if dir.length() > 0.001:
		velocity += dir.normalized() * 3.5
	if hp <= 0.0:
		_die()


func _die() -> void:
	state = AIState.DEAD
	_dead_timer = DEAD_FADE_TIME
	died.emit(self)
	_drop_loot()
	# 死亡触发异能（explode_death / self_destruct）：范围伤害 + 爆炸闪光
	if not _trigger_ability.is_empty() and player_ref != null and is_instance_valid(player_ref):
		var aoe: float = float(_trigger_ability.get("aoe", 3.0))
		if global_position.distance_to(player_ref.global_position) <= aoe:
			if combat_system != null:
				combat_system.deal_damage(self, player_ref, int(_trigger_ability.get("damage", 20)), String(_trigger_ability.get("damage_type", "physical")))
			else:
				player_ref.take_damage(float(_trigger_ability.get("damage", 20)), self)
		var boom: MeshInstance3D = MeshInstance3D.new()
		var sphere: SphereMesh = SphereMesh.new()
		sphere.radius = aoe
		sphere.height = aoe * 2.0
		boom.mesh = sphere
		boom.position = Vector3(0, 0.8, 0)
		var boom_mat: StandardMaterial3D = StandardMaterial3D.new()
		boom_mat.albedo_color = Color(1.0, 0.45, 0.1, 0.55)
		boom_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		boom_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		boom.material_override = boom_mat
		add_child(boom)
	EventBus.emit("enemy_died", {"npc_id": npc_id, "npc_name": npc_name, "position": global_position})


func _drop_loot() -> void:
	## 死亡掉落：数据 drops 表 → 地面 ItemPickup（chance 判定，数量合并）
	var drops_v = enemy_data.get("drops", [])
	if not (drops_v is Array):
		return
	var parent_node: Node = get_parent()
	if parent_node == null:
		return
	for drop in (drops_v as Array):
		if not (drop is Dictionary):
			continue
		if randf() > float((drop as Dictionary).get("chance", 1.0)):
			continue
		var drop_id: String = str((drop as Dictionary).get("id", ""))
		if drop_id.is_empty():
			continue
		var item_v = DataRegistry.get_item(drop_id)
		if item_v == null:
			item_v = DataRegistry.get_data("tools", drop_id)
		if not (item_v is Dictionary):
			continue
		var item: Dictionary = (item_v as Dictionary).duplicate(true)
		item["quantity"] = int((drop as Dictionary).get("count", 1))
		var pickup: ItemPickup = ItemPickup.new()
		pickup.setup(item)
		parent_node.add_child(pickup)
		var offset: Vector3 = Vector3(randf_range(-1.0, 1.0), 0, randf_range(-1.0, 1.0))
		var ppos: Vector3 = global_position + offset
		if _terrain_world != null:
			ppos.y = _terrain_world.get_height(ppos.x, ppos.z) + 0.1
		pickup.global_position = ppos


func _handle_death(delta: float) -> void:
	## 死亡表现：倒地下沉 + 渐隐
	_dead_timer -= delta
	var t: float = clampf(_dead_timer / DEAD_FADE_TIME, 0.0, 1.0)
	if _visual != null:
		_visual.set_fade(t)
	if _hp_label != null:
		_hp_label.visible = false
	position.y -= delta * 0.4
	if _dead_timer <= 0.0:
		queue_free()


func is_dead() -> bool:
	return state == AIState.DEAD
