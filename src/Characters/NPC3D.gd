extends CharacterBody3D
class_name NPC3D
## 3D NPC/敌人基类（Phase 3，策划 §7.1 FSM + ⚡.6 Phase 3）
##
## 数据驱动：enemies 类别 JSON（hp/speed/damage/aggro_range/drops…），不写死数值
## FSM：IDLE → WANDER → CHASE → ATTACK → DEAD（受击强制进入 CHASE 锁定攻击者）
## 视觉：Low-Poly 占位身体（正式模型 Phase 3 后期由美术管线提供），头顶名字+血量 Label3D
## 战斗：近战接触攻击；伤害经 CombatSystem.deal_damage（entity_damaged MOD 钩子）

signal died(npc: NPC3D)

enum AIState { IDLE, WANDER, CHASE, ATTACK, DEAD }

const GRAVITY: float = 20.0
const TURN_SPEED: float = 8.0
const ATTACK_RANGE: float = 1.6
const ATTACK_COOLDOWN: float = 1.4
const WANDER_RADIUS: float = 6.0
const DEAD_FADE_TIME: float = 1.5

var npc_id: String = ""
var npc_name: String = "未知生物"
var max_hp: float = 50.0
var hp: float = 50.0
var move_speed: float = 1.5
var damage: float = 10.0
var aggro_range: float = 12.0

var state: AIState = AIState.IDLE
var player_ref: Player3D = null
var combat_system: CombatSystem = null		## 由 Main3D 注入（战斗走 entity_damaged MOD 钩子）
var _nav_agent: NavigationAgent3D = null

var _wander_target: Vector3 = Vector3.ZERO
var _wander_timer: float = 0.0
var _attack_timer: float = 0.0
var _dead_timer: float = 0.0
var _flash_timer: float = 0.0
var _body_material: StandardMaterial3D = null
var _hp_label: Label3D = null
var _terrain_world: TerrainWorld = null


func setup(data: Dictionary, world: TerrainWorld, p_player: Player3D) -> void:
	## 从敌人数据 JSON 初始化（enemies 类别）
	_terrain_world = world
	player_ref = p_player
	npc_id = str(data.get("id", ""))
	npc_name = str(data.get("name", "未知生物"))
	max_hp = float(data.get("hp", 50))
	hp = max_hp
	move_speed = float(data.get("speed", 1.5))
	damage = float(data.get("damage", 10))
	aggro_range = float(data.get("aggro_range", 12))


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


func _ready() -> void:
	_build_collision()
	_build_visuals()
	add_to_group("npc3d")


func _build_collision() -> void:
	var shape: CapsuleShape3D = CapsuleShape3D.new()
	shape.radius = 0.32
	shape.height = 1.7
	var col: CollisionShape3D = CollisionShape3D.new()
	col.shape = shape
	col.position = Vector3(0, 0.85, 0)
	add_child(col)


func _build_visuals() -> void:
	## Low-Poly 占位：胶囊躯干 + 头部 + 双臂盒体，丧尸绿灰色调
	_body_material = StandardMaterial3D.new()
	_body_material.albedo_color = Color(0.35, 0.45, 0.28)
	_body_material.roughness = 1.0
	var torso: MeshInstance3D = MeshInstance3D.new()
	var capsule: CapsuleMesh = CapsuleMesh.new()
	capsule.radius = 0.32
	capsule.height = 1.5
	torso.mesh = capsule
	torso.position = Vector3(0, 0.95, 0)
	torso.material_override = _body_material
	add_child(torso)
	var head: MeshInstance3D = MeshInstance3D.new()
	var head_box: BoxMesh = BoxMesh.new()
	head_box.size = Vector3(0.42, 0.42, 0.42)
	head.mesh = head_box
	head.position = Vector3(0, 1.85, 0)
	head.material_override = _body_material
	add_child(head)
	for side in [-1.0, 1.0]:
		var arm: MeshInstance3D = MeshInstance3D.new()
		var arm_box: BoxMesh = BoxMesh.new()
		arm_box.size = Vector3(0.14, 0.7, 0.14)
		arm.mesh = arm_box
		arm.position = Vector3(0.42 * side, 1.25, 0.12)
		arm.rotation = Vector3(deg_to_rad(-75.0), 0, 0)		# 僵尸前伸双臂
		arm.material_override = _body_material
		add_child(arm)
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
	_flash_timer = maxf(_flash_timer - delta, 0.0)
	_body_material.emission_enabled = _flash_timer > 0.0
	_body_material.emission = Color(0.8, 0.1, 0.1)
	_run_fsm(delta)
	move_and_slide()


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
				state = AIState.WANDER
			if state == AIState.WANDER:
				var to_w: Vector3 = _wander_target - global_position
				to_w.y = 0.0
				if to_w.length() < 0.4:
					state = AIState.IDLE
				else:
					flat = _steer_toward(to_w.normalized(), delta)
			# 发现玩家 → 追击
			if player_valid and dist < aggro_range:
				state = AIState.CHASE
		AIState.CHASE:
			if not player_valid:
				state = AIState.IDLE
			elif dist < ATTACK_RANGE:
				state = AIState.ATTACK
			elif dist > aggro_range * 1.8:
				state = AIState.IDLE
			else:
				flat = _steer_toward(_nav_dir_to(player_ref.global_position).limit_length(1.0), delta)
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


func _steer_toward(dir: Vector3, delta: float) -> Vector2:
	## 平面移动 + 面向移动方向转身
	var target_yaw: float = atan2(-dir.x, -dir.z)
	rotation.y = lerp_angle(rotation.y, target_yaw, minf(TURN_SPEED * delta, 1.0))
	return Vector2(dir.x, dir.z) * move_speed


func take_damage(amount: float, source: Node = null) -> void:
	if state == AIState.DEAD:
		return
	hp = maxf(0.0, hp - amount)
	_flash_timer = 0.15
	_refresh_label()
	# 受击锁定攻击者（受击必反击，距离不再限制）
	if source is Player3D:
		player_ref = source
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
	EventBus.emit("enemy_died", {"npc_id": npc_id, "npc_name": npc_name, "position": global_position})


func _handle_death(delta: float) -> void:
	## 死亡表现：倒地下沉 + 渐隐
	_dead_timer -= delta
	var t: float = clampf(_dead_timer / DEAD_FADE_TIME, 0.0, 1.0)
	_body_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_body_material.albedo_color.a = t
	if _hp_label != null:
		_hp_label.visible = false
	position.y -= delta * 0.4
	if _dead_timer <= 0.0:
		queue_free()


func is_dead() -> bool:
	return state == AIState.DEAD
