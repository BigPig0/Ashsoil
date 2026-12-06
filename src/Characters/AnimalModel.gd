extends Node3D
class_name AnimalModel
## 低模动物模型（P1 生存循环·野生动物，2026-12-06）
## 与 CharacterModel 对齐的调用接口：animate / play_flash / play_attack / set_fade
## 支持四足（兔/鹿/野猪）与鸟类（鸟/蝙蝠）两种体型，颜色与尺寸由 creatures 数据驱动

var _body_mat: StandardMaterial3D = null
var _accent_mat: StandardMaterial3D = null
var _base_color: Color = Color(0.6, 0.5, 0.4)
var _legs: Array[Node3D] = []
var _wings: Array[Node3D] = []
var _anim_time: float = 0.0
var _flash_timer: float = 0.0


func build(body_type: String, body_color: Color, body_size: Array) -> void:
	_base_color = body_color
	_body_mat = StandardMaterial3D.new()
	_body_mat.albedo_color = body_color
	_body_mat.roughness = 0.9
	_accent_mat = StandardMaterial3D.new()
	_accent_mat.albedo_color = body_color.darkened(0.18)
	_accent_mat.roughness = 0.9
	var w: float = float(body_size[0]) if body_size.size() > 0 else 0.5
	var h: float = float(body_size[1]) if body_size.size() > 1 else 0.5
	var l: float = float(body_size[2]) if body_size.size() > 2 else 0.9
	if body_type == "bird" or body_type == "bat":
		_build_bird(w, h, l, body_type)
	else:
		_build_quadruped(w, h, l, body_type)
	# 头顶名字/血量标签位置由 NPC3D 负责，这里只提供模型


func _add_box(size: Vector3, pos: Vector3, mat: StandardMaterial3D, parent: Node3D = null) -> MeshInstance3D:
	var mi: MeshInstance3D = MeshInstance3D.new()
	var box: BoxMesh = BoxMesh.new()
	box.size = size
	mi.mesh = box
	mi.position = pos
	mi.material_override = mat
	(parent if parent != null else self).add_child(mi)
	return mi


func _build_quadruped(w: float, h: float, l: float, body_type: String) -> void:
	var leg_h: float = h * 0.5
	# 躯干
	_add_box(Vector3(w, h, l), Vector3(0, leg_h + h * 0.5, 0), _body_mat)
	# 头（前向 -Z）
	_add_box(Vector3(w * 0.8, h * 0.75, l * 0.45), Vector3(0, leg_h + h * 0.85, -l * 0.55), _accent_mat)
	# 耳朵（兔/鹿特征）
	if body_type == "rabbit" or body_type == "deer":
		var ear_h: float = h * (0.8 if body_type == "rabbit" else 0.45)
		for side in [-1.0, 1.0]:
			_add_box(Vector3(w * 0.12, ear_h, w * 0.12),
				Vector3(side * w * 0.25, leg_h + h * 1.25 + ear_h * 0.3, -l * 0.55), _accent_mat)
	# 尾巴
	_add_box(Vector3(w * 0.16, w * 0.16, l * 0.28), Vector3(0, leg_h + h * 0.7, l * 0.55), _accent_mat)
	# 四条腿（animate 中摆动）
	for i in 4:
		var sx: float = -1.0 if i % 2 == 0 else 1.0
		var sz: float = -1.0 if i < 2 else 1.0
		var leg: MeshInstance3D = _add_box(Vector3(w * 0.18, leg_h, w * 0.18),
			Vector3(sx * w * 0.32, leg_h * 0.5, sz * l * 0.32), _accent_mat)
		_legs.append(leg)
	# 野猪獠牙
	if body_type == "boar":
		for side in [-1.0, 1.0]:
			_add_box(Vector3(w * 0.08, h * 0.25, w * 0.08),
				Vector3(side * w * 0.22, leg_h + h * 0.6, -l * 0.75), _accent_mat)


func _build_bird(w: float, h: float, l: float, body_type: String) -> void:
	# 躯干（鸟身较小，离地）
	_add_box(Vector3(w, h, l), Vector3(0, h, 0), _body_mat)
	# 头
	_add_box(Vector3(w * 0.55, h * 0.55, l * 0.4), Vector3(0, h * 1.45, -l * 0.45), _accent_mat)
	# 喙
	_add_box(Vector3(w * 0.14, h * 0.12, l * 0.2), Vector3(0, h * 1.4, -l * 0.68), _accent_mat)
	# 两条细腿
	for side in [-1.0, 1.0]:
		_add_box(Vector3(w * 0.08, h * 0.7, w * 0.08), Vector3(side * w * 0.2, h * 0.35, 0), _accent_mat)
	# 翅膀（可扑动）
	var wing_span: float = w * (2.2 if body_type == "bird" else 2.8)
	for side in [-1.0, 1.0]:
		var wing: MeshInstance3D = _add_box(Vector3(wing_span, h * 0.08, l * 0.75),
			Vector3(side * (w * 0.5 + wing_span * 0.5), h * 1.1, 0), _accent_mat)
		wing.set_meta("side", side)
		_wings.append(wing)


func animate(delta: float, speed: float, _attacking: bool = false) -> void:
	_anim_time += delta * (3.0 + speed)
	for i in _legs.size():
		(_legs[i] as Node3D).rotation.x = sin(_anim_time * 2.2 + i * PI) * 0.45 * clampf(speed / 3.0, 0.0, 1.0)
	for wing in _wings:
		var side: float = float((wing as Node3D).get_meta("side", 1.0))
		(wing as Node3D).rotation.z = sin(_anim_time * 2.5) * 0.5 * side
	if _flash_timer > 0.0:
		_flash_timer -= delta
		if _flash_timer <= 0.0 and _body_mat != null:
			_body_mat.albedo_color = _base_color


func play_flash() -> void:
	_flash_timer = 0.12
	if _body_mat != null:
		_body_mat.albedo_color = Color(1, 1, 1)


func play_attack() -> void:
	# 动物无挥击动画；受击/扑咬由位移表现
	pass


func set_fade(t: float) -> void:
	for mat in [_body_mat, _accent_mat]:
		if mat == null:
			continue
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.albedo_color.a = clampf(t, 0.0, 1.0)
