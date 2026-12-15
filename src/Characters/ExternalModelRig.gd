extends Node3D
class_name ExternalModelRig
## 外部 GLB 单位模型的程序化动画壳（§2.19）
##
## 按节点名识别肢体枢轴并复用 CharacterModel / AnimalModel 的动画规则：
##   - 人形：arm_left / arm_right / leg_left / leg_right（绕 X 摆动，攻击挥右臂）
##   - 四足/蜘蛛：leg_0..leg_7（交替摆动）
##   - 鸟类/蝙蝠：wing_left / wing_right（绕 Z 扑动）
## 材质按实例复制，避免共享 GLB 材质导致所有单位同时闪红/渐隐。

var _model: Node3D = null
var _arm_right: Node3D = null
var _arm_left: Node3D = null
var _leg_left: Node3D = null
var _leg_right: Node3D = null
var _legs: Array[Node3D] = []
var _wings: Array[Node3D] = []
var _materials: Array[StandardMaterial3D] = []
var _anim_time: float = 0.0
var _attack_timer: float = 0.0
var _flash_timer: float = 0.0
var _arms_forward: bool = false
var _anim_player: AnimationPlayer = null
var _anim_names: Dictionary = {}
var _anim_current: String = ""
var _attack_pending: bool = false


func setup(model: Node3D) -> void:
	_model = model
	_model.name = "ModelRoot"
	add_child(_model)
	_arm_right = _find("arm_right")
	_arm_left = _find("arm_left")
	_leg_left = _find("leg_left")
	_leg_right = _find("leg_right")
	for i in 8:
		var leg: Node3D = _find("leg_%d" % i)
		if leg != null:
			_legs.append(leg)
	var wing_l: Node3D = _find("wing_left")
	var wing_r: Node3D = _find("wing_right")
	if wing_l != null:
		_wings.append(wing_l)
	if wing_r != null:
		_wings.append(wing_r)
	# 带骨骼动画的 GLB（idle/walk/attack）：走 AnimationPlayer，不再用节点枢轴
	_anim_player = _find_animation_player(_model)
	if _anim_player != null:
		for anim_name in _anim_player.get_animation_list():
			_anim_names[String(anim_name)] = true
	_collect_materials(_model)


func _find_animation_player(node: Node) -> AnimationPlayer:
	if node is AnimationPlayer:
		return node as AnimationPlayer
	for child in node.get_children():
		var found: AnimationPlayer = _find_animation_player(child)
		if found != null:
			return found
	return null


func _has_anim(anim_name: String) -> bool:
	return _anim_player != null and _anim_names.has(anim_name)


func _play_anim(anim_name: String, speed: float = 1.0, restart: bool = false) -> void:
	if not _has_anim(anim_name):
		return
	_anim_player.speed_scale = speed
	if _anim_current == anim_name and not restart:
		return
	_anim_current = anim_name
	_anim_player.play(anim_name, 0.15)


func _find(node_name: String) -> Node3D:
	if _model == null:
		return null
	return _model.find_child(node_name, true, false) as Node3D


func _collect_materials(node: Node) -> void:
	## 为每个 MeshInstance3D 复制材质，保证闪红/渐隐按实例独立
	if node is MeshInstance3D:
		var mi: MeshInstance3D = node
		if mi.mesh != null:
			for surface in mi.mesh.get_surface_count():
				var mat: Material = mi.get_active_material(surface)
				if mat is StandardMaterial3D:
					var dup: StandardMaterial3D = (mat as StandardMaterial3D).duplicate()
					mi.set_surface_override_material(surface, dup)
					_materials.append(dup)
	for child in node.get_children():
		_collect_materials(child)


func set_arms_forward(enabled: bool) -> void:
	_arms_forward = enabled


func animate(delta: float, moving_speed: float, attacking: bool = false) -> void:
	var speed_factor: float = clampf(moving_speed / 4.3, 0.0, 1.0)
	_anim_time += delta * clampf(moving_speed / 4.3, 0.0, 1.6)
	_attack_timer = maxf(_attack_timer - delta, 0.0)
	_flash_timer = maxf(_flash_timer - delta, 0.0)
	# 带骨骼动画的 GLB：attack / walk / idle 直接驱动 AnimationPlayer
	if _anim_player != null and not _anim_names.is_empty():
		if _attack_timer > 0.0:
			_play_anim("attack", 2.0, _attack_pending)
			_attack_pending = false
		elif speed_factor > 0.05 and _has_anim("walk"):
			_play_anim("walk", maxf(0.55, speed_factor * 1.5))
		elif _has_anim("idle"):
			_play_anim("idle", 1.0)
		_apply_flash()
		return
	var swing: float = sin(_anim_time * 6.0) * speed_factor * 0.6
	if _leg_left != null:
		_leg_left.rotation.x = swing
	if _leg_right != null:
		_leg_right.rotation.x = -swing
	var arm_swing: float = -swing * 0.7
	var attack_pose: float = 0.0
	if _attack_timer > 0.0:
		attack_pose = sin(_attack_timer / 0.35 * PI) * 1.4
	if _arms_forward:
		# 模型正面为 -Z，绕 X 正向旋转使手臂前伸
		if _arm_left != null:
			_arm_left.rotation.x = 1.2 + sin(_anim_time * 6.0) * 0.1
		if _arm_right != null:
			_arm_right.rotation.x = 1.2 + attack_pose
	else:
		if _arm_left != null:
			_arm_left.rotation.x = arm_swing + sin(_anim_time * 6.0) * 0.1
		if _arm_right != null:
			_arm_right.rotation.x = -arm_swing + attack_pose
	# 四足 / 蜘蛛
	for i in _legs.size():
		_legs[i].rotation.x = sin(_anim_time * 2.2 + i * PI) * 0.45 * speed_factor
	# 鸟类 / 蝙蝠翅膀
	for i in _wings.size():
		var side: float = -1.0 if i == 0 else 1.0
		_wings[i].rotation.z = sin(_anim_time * 2.5) * 0.5 * side
	# 无肢体的模型用整体轻微起伏表现移动
	if _arm_right == null and _legs.is_empty() and _wings.is_empty() and _model != null:
		_model.position.y = sin(_anim_time * 4.0) * 0.04 * speed_factor
		_model.rotation.z = sin(_anim_time * 2.0) * 0.02 * speed_factor
	_apply_flash()


func _apply_flash() -> void:
	var flashing: bool = _flash_timer > 0.0
	for mat in _materials:
		mat.emission_enabled = flashing
		if flashing:
			mat.emission = Color(0.75, 0.08, 0.08)


func play_attack() -> void:
	_attack_timer = 0.35
	_attack_pending = true


func play_flash() -> void:
	_flash_timer = 0.15


func set_fade(alpha: float) -> void:
	for mat in _materials:
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.albedo_color.a = clampf(alpha, 0.0, 1.0)
