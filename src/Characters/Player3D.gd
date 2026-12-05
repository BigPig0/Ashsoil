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

var is_first_person: bool = false
var input_enabled: bool = true

var _cam_pivot: Node3D = null
var _camera: Camera3D = null
var _cam_yaw: float = 0.0
var _cam_pitch: float = 0.28			# 初始俯角（俯视角色）
var _move_target: Vector3 = Vector3.ZERO
var _has_move_target: bool = false
var _body_mesh: MeshInstance3D = null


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
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_color = Color(0.55, 0.42, 0.32)
	mat.roughness = 1.0
	body_inst.material_override = mat
	head_inst.material_override = mat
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
	_handle_click_move(delta)
	move_and_slide()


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
			var dir: Vector3 = to_target / dist
			flat_velocity = Vector2(dir.x, dir.z) * WALK_SPEED
			# 平滑转身面向移动方向
			var target_yaw: float = atan2(-dir.x, -dir.z)
			rotation.y = lerp_angle(rotation.y, target_yaw, minf(TURN_SPEED * delta, 1.0))
	velocity.x = flat_velocity.x
	velocity.z = flat_velocity.y
