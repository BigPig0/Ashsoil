extends Node3D
class_name FishingVisual
## 钓鱼表现：水面鱼漂（周期浮动 + 偶尔抽动）+ 从鱼竿前端到鱼漂的鱼线
## 由 Player3D 在甩竿时 begin(目标点)，收竿/中断时 stop()。

var player: Player3D = null
var _bobber: Node3D = null
var _line: MeshInstance3D = null
var _target: Vector3 = Vector3.ZERO
var _active: bool = false
var _time: float = 0.0


func setup(p_player: Player3D) -> void:
	player = p_player
	_build_bobber()
	_build_line()
	visible = false


func begin(target: Vector3) -> void:
	_target = target
	_time = 0.0
	_active = true
	visible = true


func stop() -> void:
	_active = false
	visible = false


func _build_bobber() -> void:
	_bobber = Node3D.new()
	_bobber.name = "Bobber"
	add_child(_bobber)
	var lower: MeshInstance3D = MeshInstance3D.new()
	var lower_mesh: SphereMesh = SphereMesh.new()
	lower_mesh.radius = 0.055
	lower_mesh.height = 0.11
	lower.mesh = lower_mesh
	lower.position = Vector3(0, -0.02, 0)
	var lower_mat: StandardMaterial3D = StandardMaterial3D.new()
	lower_mat.albedo_color = Color(0.92, 0.92, 0.88)
	lower_mat.roughness = 0.6
	lower.material_override = lower_mat
	lower.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_bobber.add_child(lower)
	var upper: MeshInstance3D = MeshInstance3D.new()
	var upper_mesh: SphereMesh = SphereMesh.new()
	upper_mesh.radius = 0.05
	upper_mesh.height = 0.10
	upper.mesh = upper_mesh
	upper.position = Vector3(0, 0.05, 0)
	var upper_mat: StandardMaterial3D = StandardMaterial3D.new()
	upper_mat.albedo_color = Color(0.85, 0.18, 0.14)
	upper_mat.roughness = 0.6
	upper.material_override = upper_mat
	upper.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_bobber.add_child(upper)
	var antenna: MeshInstance3D = MeshInstance3D.new()
	var antenna_mesh: CylinderMesh = CylinderMesh.new()
	antenna_mesh.top_radius = 0.006
	antenna_mesh.bottom_radius = 0.006
	antenna_mesh.height = 0.12
	antenna.mesh = antenna_mesh
	antenna.position = Vector3(0, 0.15, 0)
	antenna.material_override = lower_mat
	antenna.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_bobber.add_child(antenna)


func _build_line() -> void:
	_line = MeshInstance3D.new()
	_line.name = "FishingLine"
	var mesh: CylinderMesh = CylinderMesh.new()
	mesh.top_radius = 0.004
	mesh.bottom_radius = 0.004
	mesh.height = 1.0
	mesh.radial_segments = 4
	mesh.rings = 1
	_line.mesh = mesh
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(0.90, 0.90, 0.88, 0.85)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_line.material_override = mat
	_line.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_line)


func _process(delta: float) -> void:
	if not _active or player == null:
		return
	_time += delta
	# 鱼漂浮动 + 每 ~2.8 秒一次短促抽动（“鱼在试探”的小跳动）
	var bob: float = sin(_time * 2.4) * 0.018
	var cycle: float = fmod(_time, 2.8)
	var twitch: float = 0.0
	if cycle < 0.16:
		twitch = -0.075 * sin(cycle / 0.16 * PI)
	elif cycle > 2.30 and cycle < 2.46:
		twitch = -0.045 * sin((cycle - 2.30) / 0.16 * PI)
	var bobber_pos: Vector3 = _target + Vector3(0, 0.03 + bob + twitch, 0)
	if _bobber != null:
		_bobber.global_position = bobber_pos
	if _line == null:
		return
	var tip: Vector3 = player.get_fishing_rod_tip()
	var dir: Vector3 = bobber_pos - tip
	var length: float = dir.length()
	if length < 0.02:
		_line.visible = false
		return
	_line.visible = true
	var up_axis: Vector3 = dir / length
	var ref: Vector3 = Vector3.UP if absf(up_axis.dot(Vector3.UP)) < 0.98 else Vector3.RIGHT
	var right_axis: Vector3 = up_axis.cross(ref).normalized()
	var fwd_axis: Vector3 = right_axis.cross(up_axis)
	_line.global_transform = Transform3D(Basis(right_axis, up_axis, fwd_axis), tip + dir * 0.5)
	_line.scale = Vector3(1.0, length, 1.0)
