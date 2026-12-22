extends Node3D
class_name CharacterModel
## 玩家 / NPC 角色外观模型（V4.0 Blender 分件 GLB，§2.19）
##
## 结构：
##   core/assets/models/units/player.glb 提供平滑低模分件（连续躯干 + 雕刻头 + 两段手臂 + 腿/手/脚）
##   关节节点 ArmL/ArmR → ElbowL/R → HandL/R、LegL/R 供 PlayerActionRig 二骨 IK 驱动
##   变体网格命名 `<组>_<样式>_<部件>`（Face/Hair/Eyes/Brows/Nose/Mouth/Top/Bottom/Shoes/Helm）
##   外观颜色由材质名（m_skin / m_hair / m_upper ...）在 Godot 端覆盖，GLB 只存白模
##
## 规则：
##   - 身高只改腿长与纵向位置；体型只缩放躯干/头/四肢 x/z；肩→肘 0.26m、肘→手 0.24m 恒定
##   - appearance 是创建基线；set_equipment_visuals 为独立覆盖层，清空即恢复创建默认
##   - customization_enabled=false（NPC）只显示发型与基础身体，隐藏五官/服装/头盔

const BASE_LEG_LEN: float = 0.92
const UPPER_ARM_LEN: float = 0.26
const FORE_ARM_LEN: float = 0.24
const BASE_SHOULDER_Y: float = 1.40
const BASE_HEAD_Y: float = 1.66
const MODEL_RELATIVE_PATH: String = "models/units/player.glb"

const VARIANT_GROUPS: Array = [
	"Torso", "Face", "Hair", "Eyes", "Brows", "Nose", "Mouth",
	"Top", "Bottom", "Shoes", "Helm",
]

## 外观（默认值对齐 2D 版 + V4.0 捏脸/服装新增键）
var appearance: Dictionary = {
	"hairstyle": 1, "head": 0,
	"face_style": 0, "eye_style": 0, "brow_style": 0, "nose_style": 0, "mouth_style": 0,
	"outfit_top": 0, "outfit_bottom": 0, "outfit_shoes": 0, "outfit_head": -1,
	"height": 1.0, "weight": 1.0,
	"torso_style": 0,
	"hair_color": Color(0.15, 0.1, 0.05),
	"skin_color": Color(0.95, 0.75, 0.65),
	"eye_color": Color(0.55, 0.68, 0.85),
	"mouth_color": Color(0.62, 0.30, 0.28),
	"upper_color": Color(0.3, 0.4, 0.6),
	"lower_color": Color(0.2, 0.2, 0.3),
	"shoe_color": Color(0.1, 0.1, 0.1),
}

## 细节定制开关：玩家/创建预览开启；NPC 默认关闭（只保留发型与基础身体）
var customization_enabled: bool = false

var head_node: Node3D = null		## 头部容器（承载五官/发型/头盔，随身高/体重缩放）
var arm_right: Node3D = null		## 右肩枢轴
var arm_left: Node3D = null			## 左肩枢轴
var elbow_right: Node3D = null		## 右肘枢轴（PlayerActionRig 二骨 IK 驱动）
var elbow_left: Node3D = null		## 左肘枢轴
var leg_left: Node3D = null
var leg_right: Node3D = null
var hair_node: Node3D = null		## 发型部件容器（head_node 子节点，随头部缩放/隐藏）
var hand_right: Node3D = null		## 右手持物挂点（装备模型接入）
var hand_left: Node3D = null		## 左手持物挂点（盾牌等）

var _mats: Dictionary = {}			## 材质名（skin/hair/...）→ StandardMaterial3D
var _skin_mat: StandardMaterial3D = null
var _upper_mat: StandardMaterial3D = null
var _lower_mat: StandardMaterial3D = null
var _shoe_mat: StandardMaterial3D = null
var _hair_mat: StandardMaterial3D = null
var _eye_mat: StandardMaterial3D = null
var _mouth_mat: StandardMaterial3D = null
var _torso_mat: StandardMaterial3D = null
var _legs_mat: StandardMaterial3D = null
var _arm_mat: StandardMaterial3D = null
var _foot_mat: StandardMaterial3D = null
var _trim_mat: StandardMaterial3D = null
var _metal_mat: StandardMaterial3D = null
var _sclera_mat: StandardMaterial3D = null
var _pupil_mat: StandardMaterial3D = null

var _model_root: Node3D = null
var _torso_mesh: MeshInstance3D = null
var _torso_root: Node3D = null		## 兼容旧字段（当前无独立挂点）
var _pelvis_mesh: MeshInstance3D = null
var _neck_mesh: MeshInstance3D = null
var _leg_meshes: Array[MeshInstance3D] = []
var _upper_arm_meshes: Array[MeshInstance3D] = []
var _fore_arm_meshes: Array[MeshInstance3D] = []
var _hand_meshes: Array[MeshInstance3D] = []
var _default_shoes: Array[MeshInstance3D] = []
var _body_meshes: Array[MeshInstance3D] = []	## 直接随身高/体重变换的躯干与上衣
var _arm_meshes: Array[MeshInstance3D] = []		## 随体重缩放 x/z 的手臂/袖子
var _leg_scales: Array[Node3D] = []				## LegScale 节点（身高拉伸腿/鞋/裤）
var _hip_root: Node3D = null					## 髋部容器（裙装/腰带）
var _base_positions: Dictionary = {}			## 节点 → 初始局部位置（身高偏移基准）

var _custom_parts: Array[Node3D] = []			## 所有变体网格（测试/调试用）
var _part_materials: Array[StandardMaterial3D] = []
var _variant_meshes: Dictionary = {}			## 组名 → { 样式 int → Array[MeshInstance3D] }
var _torso_feet: Dictionary = {}				## 躯干样式 → 默认脚网格（NPC/无鞋回退用）
var _catalog: Dictionary = {}					## kind → [entry...]（按 style 升序）
var _catalog_loaded: bool = false
var _equipment_visuals: Dictionary = {}			## 装备覆盖层（颜色 + outfit 样式），不写入 appearance
var _using_glb: bool = false
var _leg_len: float = BASE_LEG_LEN
var _body_shift: float = 0.0

var _anim_time: float = 0.0
var _swim_time: float = 0.0
var _swim_blend: float = 0.0
var _climb_time: float = 0.0
var _climb_blend: float = 0.0
var _crouch_blend: float = 0.0
var _attack_timer: float = 0.0
var _attack_duration: float = 0.42
var _flash_timer: float = 0.0
var _move_blend: float = 0.0						## 移动动画混合权重（静止↔行走/奔跑平滑）
var _stride_phase: float = 0.0						## 步态相位（双步周期）
var _idle_time: float = 0.0							## 待机呼吸计时
var _hair_sway_x: float = 0.0						## 发束次级摆动（阻尼）
var _hair_sway_z: float = 0.0
var _arms_forward: bool = false						## 丧尸前伸双臂姿态


func _ready() -> void:
	_build_materials()
	if not _load_model():
		_build_fallback_model()
	_setup_hair_group()
	_ensure_catalog()
	apply_appearance()
	EventBus.subscribe("mods_loaded", _on_mods_loaded)


func _exit_tree() -> void:
	EventBus.unsubscribe("mods_loaded", _on_mods_loaded)


func _on_mods_loaded(_data: Variant = null) -> void:
	## MOD 数据（含 customization）加载完成后刷新样式目录与颜色
	_catalog_loaded = false
	_ensure_catalog()
	apply_appearance()


# ---------------------------------------------------------------- 材质

func _build_materials() -> void:
	_skin_mat = _make_material("skin")
	_upper_mat = _make_material("cloth")
	_lower_mat = _make_material("cloth")
	_shoe_mat = _make_material("leather")
	_hair_mat = _make_material("hair")
	_eye_mat = _make_material("eye")
	_mouth_mat = _make_material("organic")
	_torso_mat = _make_material("skin")
	_legs_mat = _make_material("skin")
	_arm_mat = _make_material("skin")
	_foot_mat = _make_material("leather")
	_trim_mat = _make_material("leather")
	_metal_mat = _make_material("metal")
	_sclera_mat = _make_material("eye")
	_pupil_mat = _make_material("eye")
	_mats = {
		"skin": _skin_mat, "hair": _hair_mat, "eye": _eye_mat, "mouth": _mouth_mat,
		"upper": _upper_mat, "lower": _lower_mat, "shoe": _shoe_mat,
		"torso": _torso_mat, "legs": _legs_mat, "arm": _arm_mat, "foot": _foot_mat,
		"trim": _trim_mat, "metal": _metal_mat, "sclera": _sclera_mat, "pupil": _pupil_mat,
	}


func _make_material(key: String = "cloth") -> StandardMaterial3D:
	var m: StandardMaterial3D = StandardMaterial3D.new()
	SmartMaterial.apply_to(m, key)
	return m


func _base_materials() -> Array[StandardMaterial3D]:
	var mats: Array[StandardMaterial3D] = [
		_skin_mat, _upper_mat, _lower_mat, _shoe_mat, _hair_mat, _eye_mat, _mouth_mat,
		_torso_mat, _legs_mat, _arm_mat, _foot_mat, _trim_mat, _metal_mat, _sclera_mat, _pupil_mat,
	]
	return mats


func _mat_for_key(key: String) -> StandardMaterial3D:
	var mat: Variant = _mats.get(key, null)
	if mat is StandardMaterial3D:
		return mat as StandardMaterial3D
	return _skin_mat


# ---------------------------------------------------------------- 模型加载

func _load_model() -> bool:
	var path: String = PathResolver.resolve_asset("core", MODEL_RELATIVE_PATH)
	var scene: Node3D = PathResolver.load_asset_scene(path)
	if scene == null:
		return false
	scene.name = "PlayerModel"
	add_child(scene)
	_model_root = scene
	head_node = _find("Head")
	arm_right = _find("ArmR")
	arm_left = _find("ArmL")
	elbow_right = _find("ElbowR")
	elbow_left = _find("ElbowL")
	hand_right = _find("HandR")
	hand_left = _find("HandL")
	leg_left = _find("LegL")
	leg_right = _find("LegR")
	_hip_root = _find("HipRoot")
	var ls_l: Node3D = _find("LegScaleL")
	var ls_r: Node3D = _find("LegScaleR")
	_leg_scales.clear()
	if ls_l != null:
		_leg_scales.append(ls_l)
	if ls_r != null:
		_leg_scales.append(ls_r)
	if head_node == null or arm_right == null or elbow_right == null \
			or hand_right == null or leg_left == null or leg_right == null:
		push_warning("[CharacterModel] 玩家 GLB 关节缺失，回退程序化模型")
		scene.queue_free()
		_model_root = null
		head_node = null
		arm_right = null
		arm_left = null
		elbow_right = null
		elbow_left = null
		hand_right = null
		hand_left = null
		leg_left = null
		leg_right = null
		_hip_root = null
		_leg_scales.clear()
		return false
	_using_glb = true
	_collect_meshes(scene)
	return true


func _find(node_name: String) -> Node3D:
	if _model_root == null:
		return null
	return _model_root.find_child(node_name, true, false) as Node3D


func _collect_meshes(node: Node) -> void:
	if node is MeshInstance3D:
		_register_mesh(node as MeshInstance3D)
	for child in node.get_children():
		_collect_meshes(child)


func _register_mesh(mi: MeshInstance3D) -> void:
	var parsed: Array = _parse_variant(mi.name)
	var group: String = str(parsed[0]) if parsed.size() > 0 else ""
	var style: int = int(parsed[1]) if parsed.size() > 1 else -1
	var key: String = _material_key(mi, group)
	_apply_material(mi, key)

	if group != "":
		if not _variant_meshes.has(group):
			_variant_meshes[group] = {}
		var by_style: Dictionary = _variant_meshes[group]
		if not by_style.has(style):
			by_style[style] = []
		(by_style[style] as Array).append(mi)
		_custom_parts.append(mi)
		if group == "Torso":
			_register_torso_mesh(mi, style)
		elif group == "Top":
			# 上衣衣身随身高/体重，袖子（含前臂袖）随手臂
			if _is_arm_chain(mi):
				_arm_meshes.append(mi)
			else:
				_body_meshes.append(mi)
			_base_positions[mi] = mi.position
		return

	# 基础身体网格分类
	var n: String = mi.name
	if n.begins_with("BodyTorso"):
		_torso_mesh = mi
		_body_meshes.append(mi)
	elif n.begins_with("BodyNeck"):
		_neck_mesh = mi
		_body_meshes.append(mi)
	elif n.begins_with("Foot"):
		_default_shoes.append(mi)
	elif n.begins_with("LegMesh") or n.begins_with("Knee"):
		_leg_meshes.append(mi)
	elif n.begins_with("ArmUpper"):
		_upper_arm_meshes.append(mi)
	elif n.begins_with("ArmFore"):
		_fore_arm_meshes.append(mi)
	elif n.begins_with("HandMesh") or n.begins_with("Thumb"):
		_hand_meshes.append(mi)
	if _is_arm_chain(mi):
		_arm_meshes.append(mi)
	elif not (_is_under(mi, "LegScaleL") or _is_under(mi, "LegScaleR")
			or _is_under(mi, "Head") or _is_under(mi, "HipRoot")):
		_body_meshes.append(mi)
	if not _base_positions.has(mi):
		_base_positions[mi] = mi.position


func _register_torso_mesh(mi: MeshInstance3D, style: int) -> void:
	## 躯干变体 = 除头外整套身体（颈/躯干/四肢/手脚/髋部装备），按关节链归入对应变换层
	var n: String = mi.name
	if n.contains("BodyTorso"):
		_torso_mesh = mi
		_body_meshes.append(mi)
		_base_positions[mi] = mi.position
	elif n.contains("Foot"):
		if not _torso_feet.has(style):
			_torso_feet[style] = []
		(_torso_feet[style] as Array).append(mi)
	elif _is_arm_chain(mi):
		_arm_meshes.append(mi)
		if n.contains("ArmUpper") or n.contains("ArmDeltoid"):
			_upper_arm_meshes.append(mi)
		elif n.contains("ArmFore") or n.contains("ElbowBall"):
			_fore_arm_meshes.append(mi)
		elif n.contains("HandMesh") or n.contains("GloveFinger") or n.contains("GloveThumb"):
			_hand_meshes.append(mi)
	elif _is_under(mi, "LegScaleL") or _is_under(mi, "LegScaleR"):
		if n.contains("LegMesh") or n.contains("Knee"):
			_leg_meshes.append(mi)
	elif _is_under(mi, "HipRoot"):
		pass	## 随 HipRoot 缩放/位移
	else:
		_body_meshes.append(mi)
		_base_positions[mi] = mi.position


func _is_under(node: Node, ancestor_name: String) -> bool:
	var cur: Node = node.get_parent()
	while cur != null:
		if cur.name == ancestor_name:
			return true
		cur = cur.get_parent()
	return false


func _is_arm_chain(node: Node) -> bool:
	## 手臂链（肩/肘/手）：袖子、护腕、手套均随手臂体重缩放，不参与身高位移
	var cur: Node = node.get_parent()
	while cur != null:
		var n: String = cur.name
		if n == "ArmL" or n == "ArmR" or n == "ElbowL" or n == "ElbowR" \
				or n == "HandL" or n == "HandR":
			return true
		cur = cur.get_parent()
	return false


func _parse_variant(node_name: String) -> Array:
	var first: int = node_name.find("_")
	if first <= 0:
		return []
	var group: String = node_name.substr(0, first)
	if not VARIANT_GROUPS.has(group):
		return []
	var rest: String = node_name.substr(first + 1)
	var second: int = rest.find("_")
	var style_text: String = rest if second < 0 else rest.substr(0, second)
	if not style_text.is_valid_int():
		return []
	return [group, int(style_text)]


func _material_key(mi: MeshInstance3D, group: String) -> String:
	# 眼睑/睫毛弧（lash）用肤色，避免深色弧线让双眼下垂呈“囧”字
	if group == "Eyes" and mi.name.contains("lash"):
		return "skin"
	var mat: Material = mi.get_active_material(0)
	var mat_name: String = ""
	if mat != null:
		mat_name = mat.resource_name
	if mat_name.begins_with("m_"):
		return mat_name.substr(2)
	if group != "":
		match group:
			"Hair", "Brows":
				return "hair"
			"Eyes":
				return "sclera" if mi.name.contains("white") else "eye"
			"Mouth":
				return "mouth"
			"Top":
				return "upper"
			"Bottom":
				return "lower"
			"Shoes":
				return "shoe"
			"Helm":
				return "trim"
			"Face":
				return "skin"
	var n: String = mi.name
	if n.begins_with("BodyTorso"):
		return "torso"
	if n.begins_with("BodyNeck") or n.begins_with("Face_") or n.begins_with("Ear") \
			or n.begins_with("ArmFore") or n.begins_with("ElbowBall") \
			or n.begins_with("HandMesh") or n.begins_with("Thumb") or n.begins_with("Nose"):
		return "skin"
	if n.begins_with("ArmUpper") or n.begins_with("Shoulder") or n.begins_with("ArmDeltoid"):
		return "arm"
	if n.begins_with("GloveFinger") or n.begins_with("GloveThumb"):
		return "trim"
	if n.begins_with("LegMesh") or n.begins_with("Knee") or n.begins_with("Hip"):
		return "legs"
	if n.begins_with("Foot"):
		return "foot"
	return "skin"


func _apply_material(mi: MeshInstance3D, key: String) -> void:
	if mi.mesh == null:
		return
	var mat: StandardMaterial3D = _mat_for_key(key)
	for surface in mi.mesh.get_surface_count():
		mi.set_surface_override_material(surface, mat)


func _setup_hair_group() -> void:
	if head_node == null:
		return
	hair_node = Node3D.new()
	hair_node.name = "HairGroup"
	head_node.add_child(hair_node)
	var by_style: Dictionary = _variant_meshes.get("Hair", {})
	for style_key in by_style.keys():
		for mesh_v in by_style[style_key]:
			var mi: MeshInstance3D = mesh_v
			mi.reparent(hair_node)
	for node in [head_node, arm_left, arm_right, _hip_root, leg_left, leg_right]:
		if node is Node3D:
			_base_positions[node] = (node as Node3D).position


# ---------------------------------------------------------------- 程序化回退（GLB 缺失时）

func _build_fallback_model() -> void:
	var root: Node3D = Node3D.new()
	root.name = "FallbackModel"
	add_child(root)
	_model_root = root
	var skin: StandardMaterial3D = _skin_mat
	var upper: StandardMaterial3D = _upper_mat
	var lower: StandardMaterial3D = _lower_mat

	var torso: MeshInstance3D = _fallback_mesh(root, "BodyTorso", _capsule(0.17, 0.62), Vector3(0, 1.17, 0), upper)
	_torso_mesh = torso
	_body_meshes.append(torso)
	head_node = Node3D.new()
	head_node.name = "Head"
	head_node.position = Vector3(0, BASE_HEAD_Y, 0)
	root.add_child(head_node)
	_fallback_mesh(head_node, "Face_0", _sphere(0.155), Vector3(0, 0, 0), skin)

	arm_right = _fallback_arm(root, "ArmR", 0.25)
	arm_left = _fallback_arm(root, "ArmL", -0.25)
	leg_left = _fallback_leg(root, "LegL", 0.11, lower)
	leg_right = _fallback_leg(root, "LegR", -0.11, lower)
	_using_glb = false


func _fallback_arm(root: Node3D, arm_name: String, x: float) -> Node3D:
	var arm: Node3D = Node3D.new()
	arm.name = arm_name
	arm.position = Vector3(x, BASE_SHOULDER_Y, 0)
	root.add_child(arm)
	_fallback_mesh(arm, "ArmUpper" + arm_name, _capsule(0.065, UPPER_ARM_LEN), Vector3(0, -UPPER_ARM_LEN * 0.5, 0), _skin_mat)
	var elbow: Node3D = Node3D.new()
	elbow.name = "Elbow" + arm_name.substr(-1)
	elbow.position = Vector3(0, -UPPER_ARM_LEN, 0)
	arm.add_child(elbow)
	_fallback_mesh(elbow, "ArmFore" + arm_name, _capsule(0.052, FORE_ARM_LEN), Vector3(0, -FORE_ARM_LEN * 0.5, 0), _skin_mat)
	var hand: Node3D = Node3D.new()
	hand.name = "Hand" + arm_name.substr(-1)
	hand.position = Vector3(0, -FORE_ARM_LEN, 0)
	elbow.add_child(hand)
	_fallback_mesh(hand, "HandMesh" + arm_name, _sphere(0.055), Vector3(0, -0.03, 0), _skin_mat)
	if arm_name.ends_with("R"):
		arm_right = arm
		elbow_right = elbow
		hand_right = hand
	else:
		arm_left = arm
		elbow_left = elbow
		hand_left = hand
	_base_positions[arm] = arm.position
	return arm


func _fallback_leg(root: Node3D, leg_name: String, x: float, mat: StandardMaterial3D) -> Node3D:
	var leg: Node3D = Node3D.new()
	leg.name = leg_name
	leg.position = Vector3(x, BASE_LEG_LEN, 0)
	root.add_child(leg)
	_fallback_mesh(leg, "LegMesh" + leg_name, _capsule(0.075, 0.84), Vector3(0, -0.42, 0), mat)
	_base_positions[leg] = leg.position
	return leg


func _fallback_mesh(parent: Node3D, node_name: String, mesh: Mesh, pos: Vector3, mat: StandardMaterial3D) -> MeshInstance3D:
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = mesh
	mi.position = pos
	mi.set_surface_override_material(0, mat)
	parent.add_child(mi)
	_base_positions[mi] = pos
	return mi


func _capsule(radius: float, height: float) -> CapsuleMesh:
	var mesh: CapsuleMesh = CapsuleMesh.new()
	mesh.radius = radius
	mesh.height = maxf(height, radius * 2.0)
	mesh.radial_segments = 16
	mesh.rings = 8
	return mesh


func _sphere(radius: float) -> SphereMesh:
	var mesh: SphereMesh = SphereMesh.new()
	mesh.radius = radius
	mesh.height = radius * 2.0
	mesh.radial_segments = 20
	mesh.rings = 12
	return mesh


# ---------------------------------------------------------------- 样式目录

func _ensure_catalog() -> void:
	if _catalog_loaded:
		return
	var all: Array = DataRegistry.get_all("customization")
	if all.is_empty():
		return
	_catalog.clear()
	for entry_v in all:
		if not (entry_v is Dictionary):
			continue
		var entry: Dictionary = entry_v
		var kind: String = str(entry.get("kind", ""))
		if kind.is_empty():
			continue
		if not _catalog.has(kind):
			_catalog[kind] = []
		(_catalog[kind] as Array).append(entry)
	for kind in _catalog.keys():
		(_catalog[kind] as Array).sort_custom(func(a, b) -> bool:
			return int(a.get("style", 0)) < int(b.get("style", 0)))
	_catalog_loaded = true


func _catalog_entry(kind: String, style: int) -> Dictionary:
	var arr_v: Variant = _catalog.get(kind, [])
	if not (arr_v is Array):
		return {}
	for entry_v in arr_v:
		if entry_v is Dictionary and int((entry_v as Dictionary).get("style", -1)) == style:
			return entry_v
	return {}


func _effective(key: String) -> Variant:
	if _equipment_visuals.has(key):
		return _equipment_visuals[key]
	return appearance.get(key, null)


func _effective_int(key: String, fallback: int) -> int:
	var value: Variant = _effective(key)
	return fallback if value == null else int(value)


func _effective_float(key: String, fallback: float) -> float:
	var value: Variant = _effective(key)
	return fallback if value == null else float(value)


func _to_color(value: Variant, fallback: Color) -> Color:
	if value is Color:
		return value
	if value is String and not (value as String).is_empty():
		var text: String = value
		return Color.html(text) if text.begins_with("#") else Color.from_string(text, fallback)
	if value is Array and (value as Array).size() >= 3:
		var arr: Array = value
		var alpha: float = float(arr[3]) if arr.size() >= 4 else 1.0
		return Color(float(arr[0]), float(arr[1]), float(arr[2]), alpha)
	return fallback


func _color_value(key: String, fallback: Color) -> Color:
	return _to_color(_effective(key), fallback)


# ---------------------------------------------------------------- 外观应用

func set_arms_forward(enabled: bool) -> void:
	_arms_forward = enabled


func set_customization_enabled(enabled: bool) -> void:
	customization_enabled = enabled
	apply_appearance()


func set_appearance_all(data: Dictionary) -> void:
	for key in data.keys():
		if appearance.has(key):
			appearance[key] = data[key]
	apply_appearance()


func set_equipment_visuals(overrides: Dictionary) -> void:
	## 装备覆盖层：只影响显示，不写入 appearance；传空字典即恢复创建默认外观
	_equipment_visuals = overrides.duplicate(true)
	apply_appearance()


func apply_appearance() -> void:
	_ensure_catalog()
	_apply_colors()
	_apply_body_metrics()
	_refresh_variants()


func _apply_colors() -> void:
	var skin: Color = _color_value("skin_color", Color(0.95, 0.75, 0.65))
	var hair: Color = _color_value("hair_color", Color(0.15, 0.1, 0.05))
	var eye: Color = _color_value("eye_color", Color(0.55, 0.68, 0.85))
	var mouth: Color = _color_value("mouth_color", Color(0.62, 0.30, 0.28))
	var upper: Color = _color_value("upper_color", Color(0.3, 0.4, 0.6))
	var lower: Color = _color_value("lower_color", Color(0.2, 0.2, 0.3))
	var shoe: Color = _color_value("shoe_color", Color(0.1, 0.1, 0.1))
	_skin_mat.albedo_color = skin
	_hair_mat.albedo_color = hair
	_eye_mat.albedo_color = eye
	_mouth_mat.albedo_color = mouth
	_sclera_mat.albedo_color = Color(0.95, 0.95, 0.93)
	_pupil_mat.albedo_color = Color(0.05, 0.045, 0.045)
	_upper_mat.albedo_color = upper
	_lower_mat.albedo_color = lower
	_shoe_mat.albedo_color = shoe
	_trim_mat.albedo_color = Color(0.30, 0.24, 0.16)
	_metal_mat.albedo_color = Color(0.58, 0.60, 0.64)
	# 基础身体：玩家裸露皮肤（由服装覆盖），NPC 直接当衣服染色
	_torso_mat.albedo_color = skin if customization_enabled else upper
	_legs_mat.albedo_color = skin if customization_enabled else lower
	_foot_mat.albedo_color = skin if customization_enabled else shoe
	_arm_mat.albedo_color = skin if (customization_enabled and not _top_has_sleeves()) else upper


func _top_has_sleeves() -> bool:
	if not _catalog_loaded:
		return true
	var entry: Dictionary = _catalog_entry("outfit_top", _effective_int("outfit_top", 0))
	if entry.is_empty():
		return true
	return bool(entry.get("sleeves", true))


func _apply_body_metrics() -> void:
	var height: float = clampf(_effective_float("height", 1.0), 0.94, 1.06)
	var weight: float = clampf(_effective_float("weight", 1.0), 0.85, 1.15)
	var torso: Vector2 = _torso_body_scale()
	var shoulder_dx: float = _torso_shoulder_offset()
	_leg_len = BASE_LEG_LEN * height
	_body_shift = _leg_len - BASE_LEG_LEN
	var hip_scale: float = _torso_hip_x_scale()
	var shoulder_scale: float = _torso_shoulder_scale()
	if leg_left != null:
		var base_leg_l: Vector3 = _base_positions.get(leg_left, leg_left.position)
		leg_left.position = Vector3(base_leg_l.x * weight * hip_scale, _leg_len, base_leg_l.z)
	if leg_right != null:
		var base_leg_r: Vector3 = _base_positions.get(leg_right, leg_right.position)
		leg_right.position = Vector3(base_leg_r.x * weight * hip_scale, _leg_len, base_leg_r.z)
	for scale_node in _leg_scales:
		scale_node.scale = Vector3(weight, height, weight)
	if head_node != null:
		var base: Vector3 = _base_positions.get(head_node, Vector3(0, BASE_HEAD_Y, 0))
		var fs: Vector3 = _face_head_scale()
		head_node.position = Vector3(base.x, base.y + _body_shift, base.z)
		head_node.scale = Vector3(fs.x * weight, fs.y, fs.z * weight)
	for arm in [arm_left, arm_right]:
		if arm == null:
			continue
		var base_arm: Vector3 = _base_positions.get(arm, arm.position)
		# 躯干加宽时肩枢轴同步外移（手臂/袖子/持握随肩移动）
		arm.position = Vector3(base_arm.x * weight * shoulder_scale + signf(base_arm.x) * shoulder_dx,
							   base_arm.y + _body_shift, base_arm.z)
	for mi in _body_meshes:
		if mi == null:
			continue
		var base_mi: Vector3 = _base_positions.get(mi, mi.position)
		mi.position = Vector3(base_mi.x, base_mi.y + _body_shift, base_mi.z)
		# 躯干形状与体重共同缩放躯干/上衣（同一缩放层 → 同款衣服适配不同体型）
		mi.scale = Vector3(weight * torso.x, 1.0, weight * torso.y)
	for mi in _arm_meshes:
		if mi != null:
			mi.scale = Vector3(weight, 1.0, weight)
	if _hip_root != null:
		var base_hip: Vector3 = _base_positions.get(_hip_root, _hip_root.position)
		_hip_root.position = Vector3(base_hip.x, base_hip.y + _body_shift, base_hip.z)
		_hip_root.scale = Vector3(weight * torso.x, 1.0, weight * torso.y)


func _torso_body_scale() -> Vector2:
	## 躯干形状：x 横向 / z 前后厚度倍率（与体重相乘，衣服随同一层缩放自然适配）
	var entry: Dictionary = _catalog_entry("torso", _effective_int("torso_style", 0))
	var value: Variant = entry.get("body_scale", null)
	if value is Array and (value as Array).size() >= 2:
		var arr: Array = value
		return Vector2(clampf(float(arr[0]), 0.85, 1.15), clampf(float(arr[1]), 0.85, 1.15))
	return Vector2.ONE


func _torso_shoulder_offset() -> float:
	## 躯干形状附加的肩宽偏移（米，左右对称，正值更宽）
	var entry: Dictionary = _catalog_entry("torso", _effective_int("torso_style", 0))
	return clampf(float(entry.get("shoulder_dx", 0.0)), -0.03, 0.03)


func _torso_shoulder_scale() -> float:
	## 肩关节横向倍率（4 体型在 Blender 中烘焙，肩枢轴随模型肩宽对齐）
	var entry: Dictionary = _catalog_entry("torso", _effective_int("torso_style", 0))
	var value: Variant = entry.get("shoulder_scale", null)
	return clampf(float(value), 0.7, 1.3) if value != null else 1.0


func _torso_hip_x_scale() -> float:
	## 髋关节横向倍率（腿部枢轴随体型髋宽对齐）
	var entry: Dictionary = _catalog_entry("torso", _effective_int("torso_style", 0))
	var value: Variant = entry.get("hip_x_scale", null)
	return clampf(float(value), 0.7, 1.3) if value != null else 1.0


func _face_head_scale() -> Vector3:
	var entry: Dictionary = _catalog_entry("face", _effective_int("face_style", 0))
	var value: Variant = entry.get("head_scale", null)
	if value is Array and (value as Array).size() >= 3:
		var arr: Array = value
		return Vector3(float(arr[0]), float(arr[1]), float(arr[2]))
	return Vector3.ONE


func _refresh_variants() -> void:
	var torso_style: int = _effective_int("torso_style", 0)
	_show_group("Torso", torso_style, true)
	if _torso_feet.has(torso_style):
		_default_shoes.clear()
		for foot_v in _torso_feet[torso_style]:
			_default_shoes.append(foot_v as MeshInstance3D)
	var face_style: int = _effective_int("face_style", 0)
	_show_group("Face", face_style, true)
	var head_gear: int = _effective_int("outfit_head", -1)
	_show_group("Hair", _effective_int("hairstyle", 1), head_gear < 0)
	if hair_node != null:
		hair_node.visible = head_gear < 0
	var details: bool = customization_enabled
	_show_group("Eyes", _effective_int("eye_style", 0), details)
	_show_group("Brows", _effective_int("brow_style", 0), details)
	_show_group("Nose", _effective_int("nose_style", 0), details)
	_show_group("Mouth", _effective_int("mouth_style", 0), details)
	# 服装变体键 = 体型*4 + 款式（每套体型独立裁剪，避免穿模）
	var outfit_base: int = torso_style * 4
	_show_group("Top", outfit_base + _effective_int("outfit_top", 0), details)
	_show_group("Bottom", outfit_base + _effective_int("outfit_bottom", 0), details)
	_show_group("Shoes", outfit_base + _effective_int("outfit_shoes", 0), details)
	_show_group("Helm", head_gear, details and head_gear >= 0)
	for foot in _default_shoes:
		foot.visible = not details


func _show_group(group: String, style: int, enabled: bool) -> void:
	var by_style_v: Variant = _variant_meshes.get(group, null)
	if not (by_style_v is Dictionary):
		return
	var by_style: Dictionary = by_style_v
	var face_style: int = _effective_int("face_style", 0)
	var facial_group: bool = group in ["Eyes", "Brows", "Nose", "Mouth"]
	for style_key in by_style.keys():
		var on: bool = enabled and int(style_key) == style
		for mesh_v in by_style[style_key]:
			var mi: MeshInstance3D = mesh_v
			var vis: bool = on
			if vis and facial_group:
				vis = _face_style_compatible(mi.name, face_style)
			elif vis and group == "Torso" and customization_enabled:
				vis = not _is_covered_torso_part(mi.name)
			mi.visible = vis


func _face_style_compatible(node_name: String, face_style: int) -> bool:
	## 五官对象按脸型后缀 `_f1.._f3` 区分贴合版本（脸型 0 无后缀）
	for i in [1, 2, 3]:
		if node_name.ends_with("_f%d" % i):
			return face_style == i
	return face_style == 0


func _is_covered_torso_part(node_name: String) -> bool:
	## 玩家着衣模式下隐藏被服装/下装皮肤件接替的基础身体部位，杜绝皮肤从衣服下露出
	return node_name.contains("BodyTorso") or node_name.contains("LegMesh") \
		or node_name.contains("Knee") or node_name.contains("Foot") \
		or node_name.contains("ArmDeltoid")


# ---------------------------------------------------------------- 存档往返

func get_appearance_snapshot() -> Dictionary:
	var out: Dictionary = {}
	for key in appearance.keys():
		var value: Variant = appearance[key]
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
		var value: Variant = data[key]
		if appearance[key] is Color and value is Array and (value as Array).size() == 3:
			value = Color(float(value[0]), float(value[1]), float(value[2]))
		appearance[key] = value
	apply_appearance()


func import_2d_appearance(data: Dictionary) -> void:
	## 兼容 2D 导出格式（颜色为 #RRGGBB 字符串，样式为 int）——创建界面/旧存档共用
	for key in data.keys():
		if not appearance.has(key):
			continue
		var value: Variant = data[key]
		if appearance[key] is Color and value is String:
			value = Color.html(value)
			value.a = 1.0
		appearance[key] = value
	apply_appearance()


# ---------------------------------------------------------------- 程序化动画

func _arm_idle_spread() -> float:
	## 待机手臂外张角（弧度）：随体型肩宽/髋宽略增，避免手臂贴住或插入躯干
	var s: float = _torso_shoulder_scale()
	return clampf(0.335 + (1.0 - s) * 0.20, 0.30, 0.40)


func get_hand_clearance_x() -> float:
	## 待机手部最小外张 X（模型局部坐标）：由肩枢轴/体型推出，IK 用
	var arm_x: float = absf(arm_right.position.x) if arm_right != null else 0.178
	return maxf(0.33, arm_x + 0.155)


func animate(delta: float, moving_speed: float, attacking: bool = false,
		swimming: bool = false, crouching: bool = false, climbing: bool = false) -> void:
	## 由宿主每帧调用：moving_speed 为当前水平速度模长
	## swimming：游泳姿态（身体前倾/划水/打水/浮动）；crouching：下蹲（整体压低）；climbing：攀爬姿态（交替抓握/蹬踏）
	## Stylized Realism 动作：呼吸/重心双峰起伏/躯干反向扭转/预备-发力-收势/发束次级滞后
	_attack_timer = maxf(_attack_timer - delta, 0.0)
	_flash_timer = maxf(_flash_timer - delta, 0.0)
	var blend_fast: float = clampf(delta * 12.0, 0.0, 1.0)
	var blend_slow: float = clampf(delta * 7.0, 0.0, 1.0)
	_crouch_blend = move_toward(_crouch_blend, 1.0 if (crouching and not swimming) else 0.0,
		clampf(delta * 7.0, 0.0, 1.0))
	var speed_ratio: float = clampf(moving_speed / 5.0, 0.0, 1.45)
	var moving_w: float = clampf(speed_ratio, 0.0, 1.0)
	if attacking:
		_move_blend = lerpf(_move_blend, moving_w, blend_slow)
	_swim_blend = move_toward(_swim_blend, 1.0 if swimming else 0.0, clampf(delta * 6.0, 0.0, 1.0))
	if swimming:
		_swim_time += delta
		_idle_time += delta
		var phase: float = _swim_time * 5.4
		var kick: float = sin(phase)
		var glide: float = sin(phase * 0.5)
		# 全身前倾俯卧 + 抬头 + 双臂前划/双腿打水（覆盖持握 IK 残留姿态）
		if _model_root != null:
			_model_root.rotation.x = lerp_angle(_model_root.rotation.x, -1.02 * _swim_blend, blend_slow)
		if _torso_mesh != null:
			_torso_mesh.rotation.x = lerp_angle(_torso_mesh.rotation.x, -0.42 + glide * 0.04, blend_slow)
			_torso_mesh.rotation.y = lerpf(_torso_mesh.rotation.y, 0.0, blend_slow)
			_torso_mesh.rotation.z = lerpf(_torso_mesh.rotation.z, kick * 0.03, blend_fast)
		if head_node != null:
			head_node.rotation.x = lerp_angle(head_node.rotation.x, 0.92 + glide * 0.04, blend_slow)
			head_node.rotation.y = lerpf(head_node.rotation.y, 0.0, blend_slow)
		if leg_left != null:
			leg_left.rotation.x = lerpf(leg_left.rotation.x, kick * 0.68 - 0.08, blend_slow)
			leg_left.rotation.z = lerpf(leg_left.rotation.z, 0.0, blend_fast)
		if leg_right != null:
			leg_right.rotation.x = lerpf(leg_right.rotation.x, -kick * 0.68 - 0.08, blend_slow)
			leg_right.rotation.z = lerpf(leg_right.rotation.z, 0.0, blend_fast)
		for joint in [elbow_left, elbow_right, hand_left, hand_right]:
			if joint != null and (joint as Node3D).quaternion != Quaternion.IDENTITY:
				(joint as Node3D).quaternion = (joint as Node3D).quaternion.slerp(Quaternion.IDENTITY, blend_fast)
		var swim_spread: float = _arm_idle_spread() * 0.72 + kick * 0.10
		if arm_left != null:
			arm_left.rotation.x = lerpf(arm_left.rotation.x, 1.55 + kick * 0.55, blend_slow)
			arm_left.rotation.y = lerpf(arm_left.rotation.y, 0.0, blend_slow)
			arm_left.rotation.z = lerpf(arm_left.rotation.z, -swim_spread, blend_slow)
		if arm_right != null:
			arm_right.rotation.x = lerpf(arm_right.rotation.x, 1.55 - kick * 0.55, blend_slow)
			arm_right.rotation.y = lerpf(arm_right.rotation.y, 0.0, blend_slow)
			arm_right.rotation.z = lerpf(arm_right.rotation.z, swim_spread, blend_slow)
		position.y = lerpf(position.y, 0.22 + sin(_swim_time * 2.2) * 0.055, blend_slow)
		scale.y = lerpf(scale.y, 1.0, blend_fast)
		_move_blend = lerpf(_move_blend, 0.0, blend_slow)
		_apply_flash()
		return
	_climb_blend = move_toward(_climb_blend, 1.0 if climbing else 0.0, clampf(delta * 7.0, 0.0, 1.0))
	if climbing:
		## 攀爬：面向墙面竖直贴附，手脚左右交替上攀；抬头看上方，身体微贴墙起伏
		_climb_time += delta
		_idle_time += delta
		var climb_b: float = _climb_blend
		var cphase: float = _climb_time * 4.2
		var cstep: float = sin(cphase)
		var cpull: float = cos(cphase)
		var climb_spread: float = _arm_idle_spread() * 0.35
		if _model_root != null:
			_model_root.rotation.x = lerp_angle(_model_root.rotation.x, -0.16 * climb_b, blend_slow)
		position.y = lerpf(position.y, 0.02 + absf(cstep) * 0.025 * climb_b, blend_slow)
		scale.y = lerpf(scale.y, 1.0, blend_fast)
		_move_blend = lerpf(_move_blend, 0.0, blend_slow)
		if _torso_mesh != null:
			_torso_mesh.rotation.x = lerp_angle(_torso_mesh.rotation.x, -0.22 * climb_b + cpull * 0.025 * climb_b, blend_slow)
			_torso_mesh.rotation.y = lerpf(_torso_mesh.rotation.y, cstep * 0.12 * climb_b, blend_slow)
			_torso_mesh.rotation.z = lerpf(_torso_mesh.rotation.z, -cpull * 0.06 * climb_b, blend_slow)
		if _hip_root != null:
			_hip_root.rotation.y = lerpf(_hip_root.rotation.y, -cstep * 0.08 * climb_b, blend_slow)
			_hip_root.rotation.z = lerpf(_hip_root.rotation.z, cpull * 0.04 * climb_b, blend_slow)
		if head_node != null:
			head_node.rotation.x = lerp_angle(head_node.rotation.x, 0.24 * climb_b, blend_slow)
			head_node.rotation.y = lerpf(head_node.rotation.y, -cstep * 0.08 * climb_b, blend_slow)
			head_node.rotation.z = lerpf(head_node.rotation.z, 0.0, blend_slow)
		if leg_left != null:
			leg_left.rotation.x = lerpf(leg_left.rotation.x, (0.42 * cstep - 0.28) * climb_b, blend_slow)
			leg_left.rotation.z = lerpf(leg_left.rotation.z, 0.08 * climb_b, blend_slow)
		if leg_right != null:
			leg_right.rotation.x = lerpf(leg_right.rotation.x, (-0.42 * cstep - 0.28) * climb_b, blend_slow)
			leg_right.rotation.z = lerpf(leg_right.rotation.z, -0.08 * climb_b, blend_slow)
		for joint in [elbow_left, elbow_right, hand_left, hand_right]:
			if joint != null and (joint as Node3D).quaternion != Quaternion.IDENTITY:
				(joint as Node3D).quaternion = (joint as Node3D).quaternion.slerp(Quaternion.IDENTITY, blend_fast)
		if arm_left != null:
			arm_left.rotation.x = lerpf(arm_left.rotation.x, (2.25 - 0.38 * cstep) * climb_b, blend_slow)
			arm_left.rotation.y = lerpf(arm_left.rotation.y, 0.0, blend_slow)
			arm_left.rotation.z = lerpf(arm_left.rotation.z, -(climb_spread + 0.06 * cstep * climb_b), blend_slow)
		if arm_right != null:
			arm_right.rotation.x = lerpf(arm_right.rotation.x, (2.25 + 0.38 * cstep) * climb_b, blend_slow)
			arm_right.rotation.y = lerpf(arm_right.rotation.y, 0.0, blend_slow)
			arm_right.rotation.z = lerpf(arm_right.rotation.z, climb_spread + 0.06 * cstep * climb_b, blend_slow)
		_apply_flash()
		return

	# ---------- 陆地：待机呼吸 + 行走/奔跑步态 + 下蹲 + 攻击 ----------
	_idle_time += delta
	if _model_root != null and not is_zero_approx(_model_root.rotation.x):
		_model_root.rotation.x = lerp_angle(_model_root.rotation.x, 0.0, blend_slow)
	_move_blend = lerpf(_move_blend, moving_w, blend_slow)
	var move_b: float = _move_blend
	var crouch: float = _crouch_blend
	var stride_speed: float = 4.6 + 5.8 * clampf(speed_ratio, 0.0, 1.2)
	_stride_phase += delta * stride_speed * (0.55 + 0.45 * move_b)
	var stride: float = _stride_phase
	var sin_st: float = sin(stride)
	var cos_st: float = cos(stride)
	var breath: float = sin(_idle_time * 1.65) * (1.0 - move_b * 0.55)
	# 双峰重心起伏（每一步落地轻微下沉）：|sin| 周期 0.5
	var bounce: float = (absf(sin_st) - 0.5) * 0.055 * move_b
	var bob_y: float = bounce + breath * 0.006 - crouch * 0.015
	position.y = lerpf(position.y, bob_y, blend_fast)
	scale.y = lerpf(scale.y, 1.0 - 0.18 * crouch, blend_fast)

	# 躯干：前倾随移速/下蹲，左右抗衡摆 + 反向扭转，呼吸微抬
	var lean: float = -0.10 * move_b - 0.14 * crouch + breath * 0.012
	if _torso_mesh != null:
		_torso_mesh.rotation.x = lerp_angle(_torso_mesh.rotation.x, lean, blend_slow)
		_torso_mesh.rotation.y = lerpf(_torso_mesh.rotation.y, -sin_st * 0.10 * move_b, blend_slow)
		_torso_mesh.rotation.z = lerpf(_torso_mesh.rotation.z, cos_st * 0.045 * move_b, blend_slow)
	if _hip_root != null:
		_hip_root.rotation.y = lerpf(_hip_root.rotation.y, sin_st * 0.06 * move_b, blend_slow)
		_hip_root.rotation.z = lerpf(_hip_root.rotation.z, -cos_st * 0.025 * move_b, blend_slow)

	# 头部稳定：抵消躯干前倾与扭转，待机时轻微环顾
	if head_node != null:
		head_node.rotation.x = lerp_angle(head_node.rotation.x, -lean * 0.65 + breath * 0.015, blend_slow)
		head_node.rotation.y = lerpf(head_node.rotation.y, sin_st * 0.045 * move_b + sin(_idle_time * 0.45) * 0.035 * (1.0 - move_b), blend_slow)
		head_node.rotation.z = lerpf(head_node.rotation.z, -cos_st * 0.02 * move_b, blend_slow)

	# 下肢步态：摆幅随速度增大，下蹲时屈膝收幅
	var leg_amp: float = lerpf(0.30, 0.82, clampf((speed_ratio - 0.15) / 1.05, 0.0, 1.0)) * move_b
	leg_amp *= lerpf(1.0, 0.62, crouch)
	var leg_bias: float = -0.05 * move_b - 0.16 * crouch
	if leg_left != null:
		leg_left.rotation.x = lerpf(leg_left.rotation.x, sin_st * leg_amp + leg_bias, blend_slow)
		leg_left.rotation.z = lerpf(leg_left.rotation.z, 0.015 * move_b, blend_slow)
	if leg_right != null:
		leg_right.rotation.x = lerpf(leg_right.rotation.x, -sin_st * leg_amp + leg_bias, blend_slow)
		leg_right.rotation.z = lerpf(leg_right.rotation.z, -0.015 * move_b, blend_slow)

	# 攻击曲线：预备后拉(0~0.22) → 快速挥出(0.22~0.62) → 收势回弹(0.62~1)
	var attack_pose: float = 0.0
	var attack_twist: float = 0.0
	if _attack_timer > 0.0 and _attack_duration > 0.001:
		var t: float = clampf(1.0 - _attack_timer / _attack_duration, 0.0, 1.0)
		if t < 0.22:
			var u: float = t / 0.22
			attack_pose = -0.55 * (u * u)
			attack_twist = -0.20 * (u * u)
		elif t < 0.62:
			var u2: float = (t - 0.22) / 0.40
			var ease_out: float = 1.0 - (1.0 - u2) * (1.0 - u2)
			attack_pose = lerpf(-0.55, 1.55, ease_out)
			attack_twist = lerpf(-0.20, 0.32, ease_out)
		else:
			var u3: float = (t - 0.62) / 0.38
			var settle: float = u3 * u3 * (3.0 - 2.0 * u3)
			attack_pose = lerpf(1.55, 0.0, settle)
			attack_twist = lerpf(0.32, 0.0, settle)
	if _torso_mesh != null and _attack_timer > 0.0:
		_torso_mesh.rotation.y += attack_twist
		_torso_mesh.rotation.x += attack_pose * 0.10

	# 手臂：NPC/预览（无 IK）走反相摆臂 + 呼吸；前伸型（丧尸）保持前举攻击
	# 注意：Godot 中左臂外张 = rotation.z 负、右臂外张 = rotation.z 正（与 Blender A-pose 对应）
	var arm_amp: float = lerpf(0.20, 0.62, clampf(speed_ratio, 0.0, 1.0)) * move_b
	var arm_bias: float = 0.05 * breath
	var spread: float = _arm_idle_spread()
	if _arms_forward:
		if arm_left != null:
			arm_left.rotation.x = lerpf(arm_left.rotation.x, 1.22 + sin(_idle_time * 2.1) * 0.08 + move_b * 0.06, blend_slow)
			arm_left.rotation.z = lerpf(arm_left.rotation.z, -spread * 0.86, blend_slow)
		if arm_right != null:
			arm_right.rotation.x = lerpf(arm_right.rotation.x, 1.22 + sin(_idle_time * 2.1 + 0.6) * 0.08 + attack_pose, blend_slow)
			arm_right.rotation.z = lerpf(arm_right.rotation.z, spread * 0.86, blend_slow)
	else:
		if arm_left != null:
			arm_left.rotation.x = lerpf(arm_left.rotation.x, -sin_st * arm_amp + arm_bias, blend_slow)
			arm_left.rotation.z = lerpf(arm_left.rotation.z, -(spread + breath * 0.018 + sin_st * 0.025 * move_b), blend_slow)
		if arm_right != null:
			arm_right.rotation.x = lerpf(arm_right.rotation.x, sin_st * arm_amp + arm_bias + attack_pose, blend_slow)
			arm_right.rotation.z = lerpf(arm_right.rotation.z, spread + breath * 0.018 - sin_st * 0.025 * move_b, blend_slow)

	# 发束次级运动：阻尼跟随躯干俯仰与左右摆（滞后 1~2 帧）+ 待机微风
	if hair_node != null:
		var target_x: float = lean * 0.72 - bounce * 2.8 + sin(_idle_time * 1.35) * 0.014
		var target_z: float = -cos_st * 0.095 * move_b + sin(_idle_time * 0.95 + 0.6) * 0.012
		_hair_sway_x = lerpf(_hair_sway_x, target_x, clampf(delta * 5.0, 0.0, 1.0))
		_hair_sway_z = lerpf(_hair_sway_z, target_z, clampf(delta * 5.0, 0.0, 1.0))
		hair_node.rotation.x = lerp_angle(hair_node.rotation.x, _hair_sway_x, blend_slow)
		hair_node.rotation.z = lerpf(hair_node.rotation.z, _hair_sway_z, blend_slow)

	_apply_flash()


func _apply_flash() -> void:
	if _flash_timer > 0.0:
		for m in _base_materials():
			m.emission_enabled = true
			m.emission = Color(0.7, 0.08, 0.08)
	else:
		for m in _base_materials():
			m.emission_enabled = false


func play_attack() -> void:
	_attack_timer = 0.42
	_attack_duration = 0.42


func play_flash() -> void:
	_flash_timer = 0.15


func set_fade(alpha: float) -> void:
	## 死亡渐隐：全部材质透明化
	for m in _base_materials():
		if m == null:
			continue
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.albedo_color.a = alpha


func get_height_factor() -> float:
	return _leg_len / BASE_LEG_LEN
