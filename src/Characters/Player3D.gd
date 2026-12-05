extends CharacterBody3D
class_name Player3D
## 第一人称/第三人称可切换玩家控制器（策划 §2.9.1 V4.0 键位 + V4.0 变更总纲 ⚡.2/⚡.4）
##
## 移动：WASD 按视角方向平面移动 + 空格跳跃（≈1.25 voxel）+ 重力
## 视角：鼠标捕获模式，yaw 驱动身体 / pitch 驱动头部；V 键切换第一/第三人称（越肩）
## 交互：左键挖掘（准星 DDA 射线，可按住连续挖）、右键放置当前选中方块
## 数据：选中方块槽位来自 VoxelWorld 可放置方块列表（数据驱动，不硬编码）

const MOUSE_SENSITIVITY: float = 0.0025
const WALK_SPEED: float = 4.3
const GRAVITY: float = 20.0
const JUMP_VELOCITY: float = 7.0		# g=20 → 跳高 ≈1.22 voxel
const MINE_INTERVAL: float = 0.25		# 按住连续挖掘间隔
const REACH_DISTANCE: float = 6.0		# 交互距离（voxel）

signal selected_block_changed(block_id: int, block_name: String)
signal block_broken_by_player(world_pos: Vector3i, block_name: String)
signal block_placed_by_player(world_pos: Vector3i, block_name: String)

var voxel_world: VoxelWorld = null
var is_third_person: bool = false

var _head: Node3D = null
var _camera: Camera3D = null
var _body_mesh: MeshInstance3D = null
var _mine_timer: float = 0.0
var _selected_slot: int = 0

## 碰撞盒尺寸（策划 ⚡.4：0.6×1.8×0.6，眼高 1.62）
const BODY_HEIGHT: float = 1.8
const EYE_HEIGHT: float = 1.62


func _ready() -> void:
	_build_collision()
	_build_head_and_camera()
	_build_body_mesh()
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func setup(world: VoxelWorld) -> void:
	voxel_world = world
	voxel_world.set_follow_target(self)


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


func _build_body_mesh() -> void:
	## Low-Poly 占位身体：胶囊躯干 + 方形头部（正式模型由 §2.19 定制系统 Phase 3 提供）
	_body_mesh = MeshInstance3D.new()
	_body_mesh.name = "BodyPlaceholder"
	var body: CapsuleMesh = CapsuleMesh.new()
	body.radius = 0.3
	body.height = BODY_HEIGHT
	var body_inst: MeshInstance3D = MeshInstance3D.new()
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
		_camera.near = 0.1
		if _body_mesh != null:
			_body_mesh.visible = true
	else:
		_camera.position = Vector3.ZERO
		if _body_mesh != null:
			_body_mesh.visible = false


func _unhandled_input(event: InputEvent) -> void:
	## 鼠标视角（仅捕获模式）；V 切视角；Esc 暂时释放鼠标（Phase 5 接暂停菜单）
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		rotate_y(-event.relative.x * MOUSE_SENSITIVITY)
		_head.rotate_x(-event.relative.y * MOUSE_SENSITIVITY)
		_head.rotation.x = clampf(_head.rotation.x, -1.55, 1.55)
	elif event.is_action_pressed("toggle_view"):
		is_third_person = not is_third_person
		_apply_camera_mode()
	elif event.is_action_pressed("pause") and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif event.is_action_pressed("hotbar_next"):
		_cycle_selected_slot(1)
	elif event.is_action_pressed("hotbar_prev"):
		_cycle_selected_slot(-1)
	elif event.is_action_pressed("attack"):
		_try_mine()
		_mine_timer = MINE_INTERVAL
	elif event.is_action_pressed("interact"):
		_try_place()
	for i in 10:
		if event.is_action_pressed("hotbar_%d" % i):
			# 键位 1~9,0 → 槽位 0~9（0 键即 hotbar_0 为第 10 格）
			_set_selected_slot((i + 9) % 10)


func _physics_process(delta: float) -> void:
	_handle_movement(delta)
	_handle_hold_mining(delta)


func _handle_movement(delta: float) -> void:
	if not is_on_floor():
		velocity.y -= GRAVITY * delta
	elif Input.is_action_just_pressed("jump"):
		velocity.y = JUMP_VELOCITY
	var input_dir: Vector2 = Input.get_vector("move_left", "move_right", "move_up", "move_down")
	var direction: Vector3 = (transform.basis * Vector3(input_dir.x, 0, input_dir.y)).normalized()
	if direction != Vector3.ZERO:
		velocity.x = direction.x * WALK_SPEED
		velocity.z = direction.z * WALK_SPEED
	else:
		velocity.x = move_toward(velocity.x, 0, WALK_SPEED * delta * 10.0)
		velocity.z = move_toward(velocity.z, 0, WALK_SPEED * delta * 10.0)
	move_and_slide()


func _handle_hold_mining(delta: float) -> void:
	if Input.is_action_pressed("attack") and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		_mine_timer -= delta
		if _mine_timer <= 0.0:
			_try_mine()
			_mine_timer = MINE_INTERVAL


func _get_aim_raycast() -> Dictionary:
	## 准星射线：相机中心沿视线方向（策划 ⚡.4）
	if voxel_world == null or _camera == null:
		return {}
	var origin: Vector3 = _camera.global_position
	var dir: Vector3 = -_camera.global_transform.basis.z
	return voxel_world.raycast(origin, dir, REACH_DISTANCE)


func _try_mine() -> void:
	if voxel_world == null:
		return
	var hit: Dictionary = _get_aim_raycast()
	if hit.is_empty():
		return
	var world_pos: Vector3i = hit["voxel"]
	var block_id: int = voxel_world.get_voxel(world_pos)
	var block_name: String = voxel_world.get_block_name(block_id)
	if voxel_world.break_voxel(world_pos):
		block_broken_by_player.emit(world_pos, block_name)


func _try_place() -> void:
	if voxel_world == null:
		return
	var hit: Dictionary = _get_aim_raycast()
	if hit.is_empty():
		return
	var placeable: Array[int] = voxel_world.get_placeable_block_ids()
	if placeable.is_empty():
		return
	var block_id: int = placeable[_selected_slot % placeable.size()]
	var target: Vector3i = hit["voxel"] + hit["normal"]
	# 防止把方块放进玩家自己的碰撞盒
	if _intersects_player(target):
		return
	if voxel_world.place_voxel(target, block_id):
		block_placed_by_player.emit(target, voxel_world.get_block_name(block_id))


func _intersects_player(voxel_pos: Vector3i) -> bool:
	## 目标 voxel 的 AABB 与玩家碰撞盒相交则禁止放置
	var min_v: Vector3 = Vector3(voxel_pos)
	var max_v: Vector3 = Vector3(voxel_pos) + Vector3.ONE
	var p_min: Vector3 = global_position
	var p_max: Vector3 = global_position + Vector3(0.6, BODY_HEIGHT, 0.6)
	return min_v.x < p_max.x and max_v.x > p_min.x \
		and min_v.y < p_max.y and max_v.y > p_min.y \
		and min_v.z < p_max.z and max_v.z > p_min.z


func _set_selected_slot(slot: int) -> void:
	_selected_slot = clampi(slot, 0, 9)
	_emit_selected_block()


func _cycle_selected_slot(delta_slot: int) -> void:
	_selected_slot = wrapi(_selected_slot + delta_slot, 0, 10)
	_emit_selected_block()


func _emit_selected_block() -> void:
	if voxel_world == null:
		return
	var placeable: Array[int] = voxel_world.get_placeable_block_ids()
	if placeable.is_empty():
		return
	var block_id: int = placeable[_selected_slot % placeable.size()]
	selected_block_changed.emit(block_id, voxel_world.get_block_name(block_id))
