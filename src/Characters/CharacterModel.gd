extends Node3D
class_name CharacterModel
## 模块化 Low-Poly 角色模型（§2.19 V4.0 迁移：部件组合 + 材质染色，不写死整体模型）
##
## 外观 schema 与 2D SkeletonCharacter 对齐（hairstyle/head/… 样式索引 + 五色染色）
## 动画：程序化行走（四肢摆动，速度联动）+ 攻击挥臂 + 受击闪红——由宿主每帧调用 animate()
## 部件节点暴露：head_node（第一人称隐藏头部）/ arm_right（攻击挥手）

const BODY_HEIGHT: float = 1.8

## 外观（默认值对齐 2D 版）
var appearance: Dictionary = {
	"hairstyle": 1, "head": 0,
	"hair_color": Color(0.15, 0.1, 0.05),
	"skin_color": Color(0.95, 0.75, 0.65),
	"eye_color": Color(0.55, 0.68, 0.85),
	"upper_color": Color(0.3, 0.4, 0.6),
	"lower_color": Color(0.2, 0.2, 0.3),
	"shoe_color": Color(0.1, 0.1, 0.1),
}

var head_node: MeshInstance3D = null
var arm_right: Node3D = null
var arm_left: Node3D = null
var leg_left: Node3D = null
var leg_right: Node3D = null
var hair_node: MeshInstance3D = null
var hand_right: Node3D = null	## 右手持物挂点（装备模型接入）
var hand_left: Node3D = null	## 左手持物挂点（盾牌等）

var _skin_mat: StandardMaterial3D = null
var _upper_mat: StandardMaterial3D = null
var _lower_mat: StandardMaterial3D = null
var _shoe_mat: StandardMaterial3D = null
var _hair_mat: StandardMaterial3D = null

var _anim_time: float = 0.0
var _attack_timer: float = 0.0
var _flash_timer: float = 0.0
var _arms_forward: bool = false		## 丧尸前伸双臂姿态


func _ready() -> void:
	_build_materials()
	_build_body()
	apply_appearance()


func _build_materials() -> void:
	_skin_mat = StandardMaterial3D.new()
	_upper_mat = StandardMaterial3D.new()
	_lower_mat = StandardMaterial3D.new()
	_shoe_mat = StandardMaterial3D.new()
	_hair_mat = StandardMaterial3D.new()
	for m in [_skin_mat, _upper_mat, _lower_mat, _shoe_mat, _hair_mat]:
		m.roughness = 1.0


func _build_body() -> void:
	## 部件组合：躯干/头/手臂/腿/脚——各部件独立 Node，支持程序化动画
	var torso: MeshInstance3D = MeshInstance3D.new()
	var torso_box: BoxMesh = BoxMesh.new()
	torso_box.size = Vector3(0.42, 0.55, 0.24)
	torso.mesh = torso_box
	torso.position = Vector3(0, 1.18, 0)
	torso.material_override = _upper_mat
	add_child(torso)

	head_node = MeshInstance3D.new()
	var head_box: BoxMesh = BoxMesh.new()
	head_box.size = Vector3(0.32, 0.32, 0.3)
	head_node.mesh = head_box
	head_node.position = Vector3(0, 1.62, 0)
	head_node.material_override = _skin_mat
	add_child(head_node)

	hair_node = MeshInstance3D.new()
	var hair_box: BoxMesh = BoxMesh.new()
	hair_box.size = Vector3(0.36, 0.1, 0.34)
	hair_node.mesh = hair_box
	hair_node.position = Vector3(0, 1.78, -0.02)
	hair_node.material_override = _hair_mat
	add_child(hair_node)

	arm_right = _build_limb(Vector3(0.3, 1.32, 0), Vector3(0.13, 0.5, 0.13))
	arm_left = _build_limb(Vector3(-0.3, 1.32, 0), Vector3(0.13, 0.5, 0.13))
	# 手持物挂点：位于手臂末端，随手臂摆动/攻击
	hand_right = Node3D.new()
	hand_right.name = "HandRight"
	hand_right.position = Vector3(0, -0.5, 0)
	arm_right.add_child(hand_right)
	hand_left = Node3D.new()
	hand_left.name = "HandLeft"
	hand_left.position = Vector3(0, -0.5, 0)
	arm_left.add_child(hand_left)
	leg_left = _build_limb(Vector3(0.12, 0.6, 0), Vector3(0.15, 0.62, 0.16), _lower_mat)
	leg_right = _build_limb(Vector3(-0.12, 0.6, 0), Vector3(0.15, 0.62, 0.16), _lower_mat)

	# 鞋
	for side in [1.0, -1.0]:
		var shoe: MeshInstance3D = MeshInstance3D.new()
		var shoe_box: BoxMesh = BoxMesh.new()
		shoe_box.size = Vector3(0.16, 0.12, 0.28)
		shoe.mesh = shoe_box
		shoe.position = Vector3(0.12 * side, 0.06, 0.03)
		shoe.material_override = _shoe_mat
		add_child(shoe)


func _build_limb(pos: Vector3, size: Vector3, mat: StandardMaterial3D = null) -> Node3D:
	## 肢体：以肩/髋为枢轴的容器（旋转即摆动），几何体下移半长
	var pivot: Node3D = Node3D.new()
	pivot.position = pos
	add_child(pivot)
	var limb: MeshInstance3D = MeshInstance3D.new()
	var box: BoxMesh = BoxMesh.new()
	box.size = size
	limb.mesh = box
	limb.position = Vector3(0, -size.y * 0.5, 0)
	limb.material_override = mat if mat != null else _skin_mat
	pivot.add_child(limb)
	return pivot


func set_arms_forward(enabled: bool) -> void:
	## 丧尸姿态：双臂前伸
	_arms_forward = enabled


# ---------- 外观（§2.19 schema） ----------

func set_appearance_all(data: Dictionary) -> void:
	for key in data.keys():
		if appearance.has(key):
			appearance[key] = data[key]
	apply_appearance()


func apply_appearance() -> void:
	_skin_mat.albedo_color = appearance.get("skin_color", Color(0.95, 0.75, 0.65))
	_upper_mat.albedo_color = appearance.get("upper_color", Color(0.3, 0.4, 0.6))
	_lower_mat.albedo_color = appearance.get("lower_color", Color(0.2, 0.2, 0.3))
	_shoe_mat.albedo_color = appearance.get("shoe_color", Color(0.1, 0.1, 0.1))
	_hair_mat.albedo_color = appearance.get("hair_color", Color(0.15, 0.1, 0.05))
	var hairstyle: int = int(appearance.get("hairstyle", 1))
	# 发型样式：0 光头 / 1 短发 / 2 中发 / 3 长发（后垂）/ 4 高帽卷
	if hair_node != null:
		hair_node.visible = hairstyle != 0
		var hsize: Vector3 = Vector3(0.36, 0.1, 0.34)
		match hairstyle:
			2:
				hsize = Vector3(0.38, 0.16, 0.36)
			3:
				hsize = Vector3(0.38, 0.1, 0.36)
			4:
				hsize = Vector3(0.4, 0.2, 0.38)
		(hair_node.mesh as BoxMesh).size = hsize
		hair_node.position = Vector3(0, 1.78, 0.0 if hairstyle != 3 else -0.08)


func get_appearance_snapshot() -> Dictionary:
	var out: Dictionary = {}
	for key in appearance.keys():
		var value = appearance[key]
		if value is Color:
			var c: Color = value
			out[key] = [c.r, c.g, c.b]
		else:
			out[key] = value
	return out


func restore_appearance(data: Dictionary) -> void:
	for key in data.keys():
		if not appearance.has(key):
			continue
		var value = data[key]
		if appearance[key] is Color and value is Array and value.size() == 3:
			value = Color(float(value[0]), float(value[1]), float(value[2]))
		appearance[key] = value
	apply_appearance()


func import_2d_appearance(data: Dictionary) -> void:
	## 兼容 2D 导出格式（颜色为 #RRGGBB 字符串，样式为 int）——创建界面/旧存档共用
	for key in data.keys():
		if not appearance.has(key):
			continue
		var value = data[key]
		if appearance[key] is Color and value is String:
			value = Color.html(value)
			value.a = 1.0
		appearance[key] = value
	apply_appearance()


# ---------- 程序化动画 ----------

func animate(delta: float, moving_speed: float, attacking: bool) -> void:
	## 由宿主每帧调用：moving_speed 为当前水平速度模长
	_anim_time += delta * clampf(moving_speed / 4.3, 0.0, 1.6)
	_attack_timer = maxf(_attack_timer - delta, 0.0)
	_flash_timer = maxf(_flash_timer - delta, 0.0)
	var swing: float = sin(_anim_time * 6.0) * clampf(moving_speed / 4.3, 0.0, 1.0) * 0.6
	if leg_left != null:
		leg_left.rotation.x = swing
	if leg_right != null:
		leg_right.rotation.x = -swing
	var arm_swing: float = -swing * 0.7
	var attack_pose: float = 0.0
	if _attack_timer > 0.0:
		attack_pose = sin(_attack_timer / 0.35 * PI) * 1.4		# 挥臂前劈
	if _arms_forward:
		# 模型正面为 -Z，绕 X 正向旋转使手臂前伸
		if arm_left != null:
			arm_left.rotation.x = 1.2 + sin(_anim_time * 6.0) * 0.1
		if arm_right != null:
			arm_right.rotation.x = 1.2 + attack_pose
	else:
		if arm_left != null:
			arm_left.rotation.x = arm_swing + (sin(_anim_time * 6.0) * 0.1)
		if arm_right != null:
			arm_right.rotation.x = -arm_swing + attack_pose
	if _flash_timer > 0.0:
		for m in [_skin_mat, _upper_mat, _lower_mat]:
			m.emission_enabled = true
			m.emission = Color(0.7, 0.08, 0.08)
	else:
		for m in [_skin_mat, _upper_mat, _lower_mat]:
			m.emission_enabled = false


func play_attack() -> void:
	_attack_timer = 0.35


func play_flash() -> void:
	_flash_timer = 0.15


func set_fade(alpha: float) -> void:
	## 死亡渐隐：全部部件材质透明化
	for m in [_skin_mat, _upper_mat, _lower_mat, _shoe_mat, _hair_mat]:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.albedo_color.a = alpha
