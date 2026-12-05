extends CharacterBody3D
class_name Player3D
## 第一人称/第三人称可切换玩家控制器（策划 §2.9.1 V4.0 键位 + ⚡.2/⚡.4）
##
## 移动：WASD 按视角方向平面移动 + 空格跳跃（≈1.25 m）+ 重力，在平滑地形上行走
## 视角：鼠标捕获模式，yaw 驱动身体 / pitch 驱动头部；V 键切换第一/第三人称（越肩）
## input_enabled=false 时（编辑模式）不处理鼠标视角，鼠标释放给 UI

const MOUSE_SENSITIVITY: float = 0.0025
const WALK_SPEED: float = 4.3
const GRAVITY: float = 20.0
const JUMP_VELOCITY: float = 7.0		# g=20 → 跳高 ≈1.22 m（策划 ⚡.4）

signal view_mode_changed(is_third_person: bool)

## 碰撞盒尺寸（策划 ⚡.4：0.6×1.8 m，眼高 1.62 m）
const BODY_HEIGHT: float = 1.8
const EYE_HEIGHT: float = 1.62

var is_third_person: bool = false
var input_enabled: bool = true

var _head: Node3D = null
var _camera: Camera3D = null
var _body_mesh: MeshInstance3D = null


func _ready() -> void:
	_build_collision()
	_build_head_and_camera()
	_build_body_mesh()
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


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


func _build_head_and_camera() -> void:
	_head = Node3D.new()
	_head.name = "Head"
	_head.position = Vector3(0, EYE_HEIGHT, 0)
	add_child(_head)
	_camera = Camera3D.new()
	_camera.name = "Camera"
	_camera.fov = 75.0
	_camera.near = 0.1
	_camera.current = true
	_head.add_child(_camera)
	_apply_camera_mode()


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
	_body_mesh.visible = is_third_person


func _apply_camera_mode() -> void:
	## 第一人称：相机在眼位、隐藏身体；第三人称：越肩偏移、显示身体
	if _camera == null:
		return
	if is_third_person:
		_camera.position = Vector3(0.45, 0.25, 3.2)
		if _body_mesh != null:
			_body_mesh.visible = true
	else:
		_camera.position = Vector3.ZERO
		if _body_mesh != null:
			_body_mesh.visible = false


func _process(_delta: float) -> void:
	## 自动重捕获：编辑模式下 input_enabled=false 不抢占；其余情况若捕获丢失（窗口聚焦时序等）立即恢复
	if input_enabled and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _unhandled_input(event: InputEvent) -> void:
	if not input_enabled:
		return
	## 鼠标视角（仅捕获模式）；V 切视角
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		rotate_y(-event.relative.x * MOUSE_SENSITIVITY)
		_head.rotate_x(-event.relative.y * MOUSE_SENSITIVITY)
		_head.rotation.x = clampf(_head.rotation.x, -1.55, 1.55)
	elif event.is_action_pressed("toggle_view"):
		is_third_person = not is_third_person
		_apply_camera_mode()
		view_mode_changed.emit(is_third_person)


func _physics_process(delta: float) -> void:
	if not is_on_floor():
		velocity.y -= GRAVITY * delta
	elif input_enabled and Input.is_action_just_pressed("jump"):
		velocity.y = JUMP_VELOCITY
	var input_dir: Vector2 = Vector2.ZERO
	if input_enabled:
		input_dir = Input.get_vector("move_left", "move_right", "move_up", "move_down")
	var direction: Vector3 = (transform.basis * Vector3(input_dir.x, 0, input_dir.y)).normalized()
	if direction != Vector3.ZERO:
		velocity.x = direction.x * WALK_SPEED
		velocity.z = direction.z * WALK_SPEED
	else:
		velocity.x = move_toward(velocity.x, 0, WALK_SPEED * delta * 10.0)
		velocity.z = move_toward(velocity.z, 0, WALK_SPEED * delta * 10.0)
	move_and_slide()
