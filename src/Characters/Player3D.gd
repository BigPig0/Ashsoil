extends CharacterBody3D
class_name Player3D
## 第三人称点击移动玩家控制器（策划 ⚡.2 / ⚡.4 / §2.9.1 V4.0 键位）
##
## 移动：鼠标点击地面 → move_to() 自动走向目标点（与原 2D 操作一致，非 WASD）
## 视角：方向键环绕旋转相机（左右 yaw / 上下 pitch）；鼠标不锁定，始终用于 UI 点击
## 视角切换：V 键仅切换相机位置（第三人称环绕 ↔ 第一人称眼位），操作方式不变
## 跳跃：空格（点击移动途中可跳）；角色面向移动方向平滑转身

const WALK_SPEED: float = 4.3
const GRAVITY: float = 20.0
const JUMP_VELOCITY: float = 7.0		# g=20 → 跳高 ≈1.22 m（策划 ⚡.4）
const ARRIVE_DISTANCE: float = 0.25		# 到达判定距离
const TURN_SPEED: float = 10.0			# 转身速度（rad/s，指数平滑）
const CAM_YAW_SPEED: float = 2.2		# 方向键 yaw 速度（rad/s）
const CAM_PITCH_SPEED: float = 1.6		# 方向键 pitch 速度（rad/s）
const CAM_DIST_THIRD: float = 5.5		# 第三人称相机距离
const CAM_PITCH_MIN: float = -0.9
const CAM_PITCH_MAX: float = 0.45
const BODY_HEIGHT: float = 1.8
const EYE_HEIGHT: float = 1.62

signal view_mode_changed(is_first_person: bool)
signal hp_changed(hp: float, max_hp: float)
signal died
signal inventory_changed

## 战斗（Phase 3）：点击敌人 → 走近自动近战攻击
const ATTACK_RANGE: float = 2.1
const ATTACK_COOLDOWN: float = 0.8
const FIST_DAMAGE: float = 5.0
const PLAYER_MAX_HP: float = 100.0

var is_first_person: bool = false
var input_enabled: bool = true
var hp: float = PLAYER_MAX_HP

var _cam_pivot: Node3D = null
var _camera: Camera3D = null
var _cam_yaw: float = 0.0
var _cam_pitch: float = 0.28			# 初始俯角（俯视角色）
var _move_target: Vector3 = Vector3.ZERO
var _has_move_target: bool = false
var _body_mesh: MeshInstance3D = null
var _attack_target: Node3D = null
var _attack_timer: float = 0.0
var _flash_timer: float = 0.0
var _body_material: StandardMaterial3D = null
var combat_system: CombatSystem = null		## 战斗系统（Main3D 注入，走 entity_damaged MOD 钩子）

## 导航（Phase 5 后期）：NavMesh 可用时绕障寻路，否则直线 + 地形滑行兜底
var _nav_agent: NavigationAgent3D = null

## 完整背包（Phase 5 后期：从 2D Character.gd 物品语义移植的纯数据层，100 格 + 快捷栏）
var inv: InventoryData = InventoryData.new()


func _ready() -> void:
	_build_collision()
	_build_camera_rig()
	_build_body_mesh()


func setup(_world: Node3D) -> void:
	pass	# 预留：地形世界绑定（出生点由 Main3D 直接摆放）


func _build_collision() -> void:
	var shape: CapsuleShape3D = CapsuleShape3D.new()
	shape.radius = 0.3
	shape.height = BODY_HEIGHT
	var col: CollisionShape3D = CollisionShape3D.new()
	col.shape = shape
	col.position = Vector3(0, BODY_HEIGHT * 0.5, 0)
	add_child(col)


func _build_camera_rig() -> void:
	## 相机枢轴 top_level：只跟随玩家位置，不继承角色转向——移动转身不影响视角（用户要求：视角仅方向键主动切换）
	_cam_pivot = Node3D.new()
	_cam_pivot.name = "CamPivot"
	_cam_pivot.position = Vector3(0, 1.5, 0)
	add_child(_cam_pivot)
	_cam_pivot.top_level = true
	_camera = Camera3D.new()
	_camera.name = "Camera"
	_camera.fov = 55.0
	_camera.near = 0.1
	_camera.current = true
	_cam_pivot.add_child(_camera)
	_apply_camera_mode()


func _update_camera_rig() -> void:
	## 每帧把枢轴贴到玩家头顶并应用方向键控制的 yaw/pitch（世界坐标系，独立于角色朝向）
	if _cam_pivot == null:
		return
	_cam_pivot.global_position = global_position + Vector3(0, 1.5, 0)
	_cam_pivot.rotation = Vector3(_cam_pitch, _cam_yaw, 0.0)


func get_camera() -> Camera3D:
	return _camera


func _build_body_mesh() -> void:
	## Low-Poly 占位身体：胶囊躯干 + 方形头部（正式模型由 §2.19 定制系统 Phase 3 提供）
	_body_mesh = MeshInstance3D.new()
	_body_mesh.name = "BodyPlaceholder"
	var body_inst: MeshInstance3D = MeshInstance3D.new()
	var body: CapsuleMesh = CapsuleMesh.new()
	body.radius = 0.3
	body.height = BODY_HEIGHT
	body_inst.mesh = body
	body_inst.position = Vector3(0, BODY_HEIGHT * 0.5, 0)
	var head_inst: MeshInstance3D = MeshInstance3D.new()
	var head_box: BoxMesh = BoxMesh.new()
	head_box.size = Vector3(0.5, 0.5, 0.5)
	head_inst.mesh = head_box
	head_inst.position = Vector3(0, BODY_HEIGHT + 0.25, 0)
	_body_material = StandardMaterial3D.new()
	_body_material.albedo_color = Color(0.55, 0.42, 0.32)
	_body_material.roughness = 1.0
	body_inst.material_override = _body_material
	head_inst.material_override = _body_material
	_body_mesh.add_child(body_inst)
	_body_mesh.add_child(head_inst)
	add_child(_body_mesh)
	_apply_camera_mode()


func _apply_camera_mode() -> void:
	## 第三人称：相机在枢轴后方 CAM_DIST_THIRD、显示身体；第一人称：相机移到眼位、隐藏身体
	if _camera == null:
		return
	if is_first_person:
		_camera.position = Vector3(0, EYE_HEIGHT - 1.5, 0.0)
		if _body_mesh != null:
			_body_mesh.visible = false
	else:
		_camera.position = Vector3(0, 0.6, CAM_DIST_THIRD)
		if _body_mesh != null:
			_body_mesh.visible = true


# ---------- 点击移动 ----------

func move_to(world_pos: Vector3) -> void:
	## 设置移动目标（鼠标点击地面驱动）；y 取地面查询由 Main3D 命中点提供
	_move_target = Vector3(world_pos.x, world_pos.y, world_pos.z)
	_has_move_target = true


func cancel_move() -> void:
	_has_move_target = false


func has_move_target() -> bool:
	return _has_move_target


func _unhandled_input(event: InputEvent) -> void:
	if not input_enabled:
		return
	## V 切换相机位置（第三人称 ↔ 第一人称，操作方式不变，策划 ⚡.2）
	if event.is_action_pressed("toggle_view"):
		is_first_person = not is_first_person
		_apply_camera_mode()
		view_mode_changed.emit(is_first_person)


func _process(delta: float) -> void:
	_update_camera_rig()
	## 方向键旋转相机（环绕角色，鼠标不锁定；移动/转身不影响视角）
	if not input_enabled:
		return
	var yaw_input: float = Input.get_action_strength("ui_right") - Input.get_action_strength("ui_left")
	var pitch_input: float = Input.get_action_strength("ui_up") - Input.get_action_strength("ui_down")
	_cam_yaw -= yaw_input * CAM_YAW_SPEED * delta
	_cam_pitch = clampf(_cam_pitch + pitch_input * CAM_PITCH_SPEED * delta, CAM_PITCH_MIN, CAM_PITCH_MAX)
	_update_camera_rig()


func _physics_process(delta: float) -> void:
	_update_camera_rig()
	if not is_on_floor():
		velocity.y -= GRAVITY * delta
	elif input_enabled and Input.is_action_just_pressed("jump"):
		velocity.y = JUMP_VELOCITY
	_handle_combat(delta)
	if not _handle_attack_move(delta):
		_handle_click_move(delta)
	move_and_slide()
	if _flash_timer > 0.0:
		_flash_timer = maxf(_flash_timer - delta, 0.0)
		_body_material.emission_enabled = _flash_timer > 0.0
		_body_material.emission = Color(0.7, 0.05, 0.05)


func take_damage(amount: float, source: Node = null) -> void:
	## 受击（CombatSystem.deal_damage → entity_damaged MOD 钩子后调用）
	hp = maxf(0.0, hp - amount)
	_flash_timer = 0.15
	hp_changed.emit(hp, PLAYER_MAX_HP)
	if hp <= 0.0:
		died.emit()


func revive_at(pos: Vector3) -> void:
	## 复活（Phase 3 简化版：回出生点满血；正式死亡机制 §2.12 于 Phase 4/5 接通）
	hp = PLAYER_MAX_HP
	global_position = pos
	velocity = Vector3.ZERO
	_attack_target = null
	cancel_move()
	hp_changed.emit(hp, PLAYER_MAX_HP)


func set_attack_target(target: Node3D) -> void:
	## 点击敌人/采集物：走向它并自动攻击（点击选中式交互，策划 ⚡.2）
	_attack_target = target
	_has_move_target = false


func _handle_combat(delta: float) -> void:
	# 攻击目标失效（死亡/被回收）则清除
	if _attack_target != null and not is_instance_valid(_attack_target):
		_attack_target = null
	elif _attack_target != null and _attack_target.has_method("is_dead") and _attack_target.is_dead():
		_attack_target = null


func _handle_attack_move(delta: float) -> bool:
	## 有攻击目标时：走近至攻击距离 → 定身自动攻击（面向目标）
	if _attack_target == null:
		return false
	if not input_enabled:
		return true
	var to_target: Vector3 = _attack_target.global_position - global_position
	to_target.y = 0.0
	var dist: float = to_target.length()
	if dist > ATTACK_RANGE:
		var dir: Vector3 = _nav_dir_to(_attack_target.global_position)
		velocity.x = dir.x * WALK_SPEED
		velocity.z = dir.z * WALK_SPEED
		rotation.y = lerp_angle(rotation.y, atan2(-dir.x, -dir.z), minf(TURN_SPEED * delta, 1.0))
	else:
		velocity.x = move_toward(velocity.x, 0, WALK_SPEED * delta * 10.0)
		velocity.z = move_toward(velocity.z, 0, WALK_SPEED * delta * 10.0)
		rotation.y = lerp_angle(rotation.y, atan2(-to_target.x, -to_target.z), minf(TURN_SPEED * delta, 1.0))
		_attack_timer -= delta
		if _attack_timer <= 0.0:
			_attack_timer = ATTACK_COOLDOWN
			if combat_system != null:
				combat_system.deal_damage(self, _attack_target, int(FIST_DAMAGE))
			else:
				_attack_target.take_damage(FIST_DAMAGE, self)
	return true


func get_combat_system() -> CombatSystem:
	return combat_system


func set_combat_system(system: CombatSystem) -> void:
	combat_system = system


# ---------- 背包（InventoryData 数据层 + 便捷接口） ----------

func add_item(item_id: String, count: int = 1) -> void:
	## 按 items 数据构建物品字典入包（堆叠语义在 InventoryData）
	var item = DataRegistry.get_item(item_id)
	if not (item is Dictionary):
		item = {}
	item = item.duplicate(true)
	if str(item.get("id", "")) != item_id:
		item["id"] = item_id
	if str(item.get("name", "")) == "":
		item["name"] = item_id
	inv.store_item(item, count)


func consume_item(item_id: String, count: int = 1) -> bool:
	return inv.consume_item(item_id, count)


func get_item_count(item_id: String) -> int:
	return inv.count_item(item_id)


func has_materials(costs: Array) -> bool:
	for cost in costs:
		if get_item_count(str(cost.get("id", ""))) < int(cost.get("count", 1)):
			return false
	return true


func consume_materials(costs: Array) -> bool:
	if not has_materials(costs):
		return false
	for cost in costs:
		consume_item(str(cost.get("id", "")), int(cost.get("count", 1)))
	return true


func get_hotbar_selected_item() -> Dictionary:
	## 当前快捷栏选中格物品（攻击/交互动作的物品来源，Phase 5 后期接工具/武器）
	if inv.hotbar_index < 0 or inv.hotbar_index >= inv.hotbar.size():
		return {}
	var slot = inv.hotbar[inv.hotbar_index]
	return slot if slot is Dictionary else {}


func use_navigation(region: NavigationRegion3D) -> void:
	## 绑定导航区域（Main3D 烘焙 NavMesh 后启用绕障）
	if _nav_agent == null:
		_nav_agent = NavigationAgent3D.new()
		_nav_agent.path_desired_distance = 0.6
		_nav_agent.target_desired_distance = 0.6
		_nav_agent.radius = 0.35
		add_child(_nav_agent)


func _nav_dir_to(target: Vector3) -> Vector3:
	## 朝 target 的移动方向：NavMesh 可用走路径，否则直线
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


func _handle_click_move(delta: float) -> void:
	## 朝目标点水平移动，接近后停下；面向移动方向平滑转身
	var flat_velocity: Vector2 = Vector2.ZERO
	if _has_move_target:
		var to_target: Vector3 = _move_target - global_position
		to_target.y = 0.0
		var dist: float = to_target.length()
		if dist <= ARRIVE_DISTANCE:
			_has_move_target = false
		else:
			var dir: Vector3 = _nav_dir_to(_move_target)
			flat_velocity = Vector2(dir.x, dir.z) * WALK_SPEED
			# 平滑转身面向移动方向
			var target_yaw: float = atan2(-dir.x, -dir.z)
			rotation.y = lerp_angle(rotation.y, target_yaw, minf(TURN_SPEED * delta, 1.0))
	velocity.x = flat_velocity.x
	velocity.z = flat_velocity.y
