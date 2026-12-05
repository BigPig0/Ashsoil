extends Node2D
class_name SkeletonCharacter
## 骨骼动画角色可视化节点（路线B：Skeleton2D + AnimationTree）
##
## 官方正式角色渲染节点（策划案 §2.19 / §8.6.3）。
## 对标《鬼谷八荒》角色实现：
##   1. 骨骼层级：Skeleton2D + Bone2D 树（骨盆→脊椎→头骨；肩→上臂→前臂→手；髋→大腿→小腿→脚）
##   2. 部件挂载：character_parts 图集部件（头/上身/下身/发型/五官）作为骨骼子节点挂载，随骨移动
##   3. 动画：腿部下身走 AnimationTree 状态机（idle/walk 交叉淡化）；
##      手臂由代码 Procedural 驱动（指向鼠标 / 攻击动作 swing·thrust·none），与腿部解耦
##   4. 四方向：down/up/right 用 front/back/side 图集，left 通过 scale.x=-1 翻转
##      动画每方向 3 套（front/side/back），left 复用 side 并翻转；方向切换时同步切换动画片段
##
## 说明：身体（皮肤）手臂/腿/手由程序用色块默认绘制；衣服（上身/裤）为图集贴图覆盖其上，
## 覆盖不到的身体部位露出皮肤。

## 基准坐标系：锚点底部中心 (0,0)，y 向上为负

# ============================================================
# Signals
# ============================================================
signal appearance_changed
signal equipment_changed(slot: String)

# ============================================================
# Constants - 骨骼布局与部件渲染
# ============================================================
## 外观键 → 图集配置 id（收敛到 CharacterParts，此处为渲染顺序与挂载默认值）

## 部件渲染顺序与挂载默认值（JSON 声明 mount 元数据时覆盖同名字段）：
## mount_bone: 骨骼名或 "feet"（双脚）；anchor: bottom/top；
## appearance_key/tint: 样式与配色来源；equip_slot: 被哪个装备槽替换；
## hidden_by_equip: 该槽装备时隐藏（发型 vs 头盔）；hide_on_back: 背面不渲染
const PART_MOUNT_ORDER: Array[String] = [
	"upper_body", "lower_body", "shoes", "head", "hair",
	"eyebrows", "eyes", "nose", "mouth"
]
const PART_MOUNT_DEFAULTS: Dictionary = {
	"head": {"mount_bone": "head", "anchor": "bottom", "appearance_key": "head",
		"tint": {"mode": "appearance", "key": "skin_color"}},
	"hair": {"mount_bone": "head", "anchor": "bottom", "appearance_key": "hairstyle",
		"tint": {"mode": "appearance", "key": "hair_color"}, "hidden_by_equip": "head"},
	"eyebrows": {"mount_bone": "head", "anchor": "bottom", "appearance_key": "eyebrows",
		"tint": {"mode": "fixed", "color": [0.2, 0.15, 0.1]}, "hide_on_back": true},
	"eyes": {"mount_bone": "head", "anchor": "bottom", "appearance_key": "eyes",
		"tint": {"mode": "appearance", "key": "eye_color"}, "hide_on_back": true},
	"nose": {"mount_bone": "head", "anchor": "bottom", "appearance_key": "nose",
		"tint": {"mode": "skin_darkened", "amount": 0.1}, "hide_on_back": true},
	"mouth": {"mount_bone": "head", "anchor": "bottom", "appearance_key": "mouth",
		"tint": {"mode": "fixed", "color": [0.5, 0.2, 0.2]}, "hide_on_back": true},
	"upper_body": {"mount_bone": "spine", "anchor": "bottom", "appearance_key": "upper_body",
		"tint": {"mode": "appearance", "key": "upper_color"}, "equip_slot": "body_top"},
	"lower_body": {"mount_bone": "spine", "anchor": "top", "appearance_key": "lower_body",
		"tint": {"mode": "appearance", "key": "lower_color"}, "equip_slot": "body_bottom"},
	"shoes": {"mount_bone": "feet", "anchor": "top", "appearance_key": "shoes",
		"tint": {"mode": "appearance", "key": "shoe_color"}, "equip_slot": "shoes"},
}

## 部件调色板染色 shader：图集灰度化 × tint（见 part_tint.gdshader）
## UI 缩略图（CharacterCreationUI）与角色渲染共用，保证所见即所得
const PART_TINT_SHADER: Shader = preload("res://Characters/part_tint.gdshader")

const ARM_SEGMENT: float = 16.0   # 上臂/前臂段长
const LEG_SEGMENT: float = 18.0   # 大腿/小腿段长（髋-46 → 踝-10，与美术贴图级联对齐）

# ============================================================
# State - Appearance
# ============================================================
var appearance: Dictionary = {
	"hairstyle": 0, "head": 0, "eyebrows": 0, "eyes": 0, "nose": 0, "mouth": 0,
	"upper_body": 0, "lower_body": 0, "shoes": 0,
	"hair_color": Color(0.15, 0.1, 0.05),
	"skin_color": Color(0.95, 0.75, 0.65),
	"eye_color": Color(0.55, 0.68, 0.85),
	"upper_color": Color(0.3, 0.4, 0.6),
	"lower_color": Color(0.2, 0.2, 0.3),
	"shoe_color": Color(0.1, 0.1, 0.1),
}

# ============================================================
# State - Equipment
# ============================================================
var equipment_slots: Dictionary = {
	"head": null, "body_top": null, "body_bottom": null, "shoes": null,
	"left_hand": null, "right_hand": null
}

# ============================================================
# State - Animation
# ============================================================
var current_direction: String = "down"
var is_moving: bool = false
var walk_phase: float = 0.0

# 攻击挥砍时长（swing 逻辑时长；手臂挥砍弧线由代码驱动，时长与此一致）
const ATTACK_DURATION: float = 0.3

var _swing_active: bool = false
var _swing_timer: float = 0.0
var _swing_duration: float = ATTACK_DURATION

# 手臂指向目标（世界坐标）；Vector2(INF, INF) 表示未设置，手臂回退到面向方向前伸
var _aim_target: Vector2 = Vector2(INF, INF)

# 当前攻击动作（attack_methods.motion 解析结果，含 type/arm_arc/elbow_arc/duration，off_hand 预留）
var _motion: Dictionary = {}

var _skeleton: Skeleton2D
var _bones: Dictionary = {}   # 骨骼名 → Bone2D
var _atlas_cache: Dictionary = {}

var _anim_player: AnimationPlayer
var _anim_tree: AnimationTree
var _playback: AnimationNodeStateMachinePlayback
var _current_state: String = ""

# 状态机里 idle/walk 节点引用（方向切换时更新其 animation 指向不同方向的动画片段）
var _idle_anim_node: AnimationNodeAnimation
var _walk_anim_node: AnimationNodeAnimation

# 左右手武器容器（_build_limbs 创建，_apply_weapon 按装备类型程序化构建形状）
var _weapon_L: Node2D
var _weapon_R: Node2D

# 肢体皮肤多边形引用（肤色变化时刷新顶点色）：手臂/腿/手为皮肤色，脚为鞋色
# （limbs.json 美术件可用时为空，多边形仅作回退）
var _skin_polys: Array = []
var _shoe_polys: Array = []

# 美术肢体段共享材质（段名 → ShaderMaterial，左右共用）、逐 sprite 追踪与鞋子挂载追踪
var _limb_mats: Dictionary = {}
var _limb_sprites: Dictionary = {}
var _shoe_sprites: Array = []

# ============================================================
# Lifecycle
# ============================================================
func _ready() -> void:
	_build_skeleton()
	_build_limbs()
	_mount_parts()
	_setup_animation_tree()
	_update_equipment_visuals()
	_reset_state_machine()

func _process(delta: float) -> void:
	# 挥动计时（逻辑，挥砍弧线由 _update_arms 每帧驱动）
	if _swing_active:
		_swing_timer += delta
		if _swing_timer >= _swing_duration:
			_swing_active = false
			_swing_timer = 0.0
	# 步态相位累计：步行时按步频前进（驱动手臂摆动），待机时缓慢漂移（呼吸微动）
	walk_phase = fmod(walk_phase + delta * (WALK_CYCLE_RATE if is_moving else 0.2), 1.0)
	# 每帧驱动腿部状态机（idle↔walk）
	_update_state_machine()
	# 每帧驱动手臂（指向鼠标 / 挥砍）
	_update_arms()

# ============================================================
# Public API（供上层/测试使用）
# ============================================================
func set_direction(direction: Vector2) -> void:
	var abs_x := absf(direction.x)
	var abs_y := absf(direction.y)
	var new_dir := current_direction
	if abs_x > abs_y + 0.1:
		new_dir = "right" if direction.x > 0 else "left"
	elif abs_y > abs_x + 0.1:
		new_dir = "down" if direction.y > 0 else "up"
	if new_dir != current_direction:
		current_direction = new_dir
		_mount_parts()
		_apply_flip()
		_apply_direction_animations()

func set_moving(moving: bool) -> void:
	is_moving = moving

func set_aim_target(world_pos: Vector2) -> void:
	## 设置手臂指向目标（世界坐标），由上层每帧传入鼠标位置。
	## 未设置时（初始 INF）手臂回退到面向方向自然前伸。
	_aim_target = world_pos

func start_attack(method: String = "") -> void:
	## 按攻击方式启动手臂动作（数据驱动）：查询 attack_methods.<method>.motion。
	## motion.type 决定动作：swing 挥砍 / thrust 直刺 / none 远程无近战动作；
	## arm_arc/elbow_arc/duration 控制幅度与时长。off_hand 预留给未来双持/剑盾。
	_begin_motion(_resolve_motion(method))

func start_swing(duration: float = ATTACK_DURATION) -> void:
	## 兼容入口：无 method 语义时按默认挥砍（swing）启动（采集等旧路径）。
	var motion := _default_motion()
	motion["duration"] = duration
	_begin_motion(motion)

func _begin_motion(motion: Dictionary) -> void:
	_motion = motion
	if String(motion.get("type", MOTION_SWING)) == MOTION_NONE:
		# 远程等无近战动作：不启动挥动计时，手臂仅保持指向
		_swing_active = false
		_swing_timer = 0.0
		return
	_swing_active = true
	_swing_timer = 0.0
	_swing_duration = float(motion.get("duration", ATTACK_DURATION))

# ---- Appearance API ----
func set_appearance(key: String, value: Variant) -> void:
	appearance[key] = value
	_mount_parts()
	appearance_changed.emit()

func get_appearance(key: String) -> Variant:
	return appearance.get(key)

func set_appearance_all(data: Dictionary) -> void:
	for key in data:
		if appearance.has(key):
			appearance[key] = data[key]
	_mount_parts()
	appearance_changed.emit()

func randomize_appearance() -> void:
	appearance.hairstyle = randi() % get_part_count("hairstyle")
	appearance.head = randi() % get_part_count("head")
	appearance.eyebrows = randi() % get_part_count("eyebrows")
	appearance.eyes = randi() % get_part_count("eyes")
	appearance.nose = randi() % get_part_count("nose")
	appearance.mouth = randi() % get_part_count("mouth")
	appearance.upper_body = randi() % get_part_count("upper_body")
	appearance.lower_body = randi() % get_part_count("lower_body")
	appearance.shoes = randi() % get_part_count("shoes")
	appearance.hair_color = Color.from_hsv(randf(), 0.3 + randf() * 0.3, 0.1 + randf() * 0.2)
	appearance.skin_color = Color.from_hsv(0.08, 0.2 + randf() * 0.2, 0.7 + randf() * 0.2)
	# 眼白为高灰阶 × eye_color，低明度会糊成黑点；随机保持高明度低饱和
	appearance.eye_color = Color.from_hsv(randf(), 0.25, 0.7 + randf() * 0.25)
	_mount_parts()
	appearance_changed.emit()

func export_appearance() -> Dictionary:
	var data: Dictionary = {}
	for key in appearance:
		var value: Variant = appearance[key]
		data[key] = value.to_html() if value is Color else value
	return data

func import_appearance(data: Dictionary) -> void:
	## 从存档导入外观；兼容旧存档 face → head 迁移
	if data.has("face") and not data.has("head"):
		data["head"] = data["face"]
	for key in data:
		if not appearance.has(key):
			continue
		var value: Variant = data[key]
		if key.ends_with("_color") and value is String:
			appearance[key] = Color(value)
		else:
			appearance[key] = value
	_mount_parts()
	appearance_changed.emit()

func get_part_count(layer_name: String) -> int:
	## 以 character_parts 配置为准返回样式数（带方向配置按基础名去重）
	var config_id: String = CharacterParts.PART_CONFIG_ID.get(layer_name, layer_name)
	var config = DataRegistry.get_data("character_parts", config_id)
	if config != null and not config.is_empty():
		var n := CharacterParts.style_count_for_styles(config.get("styles", []))
		if n > 0:
			return n
	return 1

# ---- Equipment API ----
func equip_item(slot: String, item: Dictionary) -> void:
	if not equipment_slots.has(slot):
		push_warning("SkeletonCharacter: 未知装备槽 %s" % slot)
		return
	equipment_slots[slot] = item.duplicate(true)
	_update_equipment_visuals()
	equipment_changed.emit(slot)

func unequip_slot(slot: String) -> Dictionary:
	if not equipment_slots.has(slot) or equipment_slots[slot] == null:
		return {}
	var item: Dictionary = equipment_slots[slot]
	equipment_slots[slot] = null
	_update_equipment_visuals()
	equipment_changed.emit(slot)
	return item

func get_equipped(slot: String) -> Dictionary:
	if not equipment_slots.has(slot) or equipment_slots[slot] == null:
		return {}
	return equipment_slots[slot]

func get_equipment_snapshot() -> Dictionary:
	## 导出全部装备槽供存档（物品数据为纯 JSON 类型，可直接序列化）
	var snap: Dictionary = {}
	for slot in equipment_slots:
		var item: Variant = equipment_slots[slot]
		if item is Dictionary and not (item as Dictionary).is_empty():
			snap[slot] = (item as Dictionary).duplicate(true)
		else:
			snap[slot] = null
	return snap

func has_item_in_hand(item_id: String) -> bool:
	return get_equipped("left_hand").get("id") == item_id \
		or get_equipped("right_hand").get("id") == item_id

func get_weapon_tip_position(hand: String = "right") -> Vector2:
	var weapon: Dictionary = get_equipped(hand + "_hand")
	var len: float = float(weapon.get("weapon_length", 0.0))
	var bone: Bone2D = _bones["hand_R" if hand == "right" else "hand_L"]
	return bone.global_position + Vector2(len, 0)

# ============================================================
# 部件配置查询（静态工具收敛到 CharacterParts）
# ============================================================
func _orient_for_direction(dir: String) -> String:
	match dir:
		"up": return "back"
		"left", "right": return "side"
		_: return "front"

func _apply_direction_animations() -> void:
	## 方向变化时，把 idle/walk 动画节点切换到当前方向的动画片段（front/side/back 共 3 套）。
	if _idle_anim_node == null or _walk_anim_node == null:
		return
	var orient := _orient_for_direction(current_direction)
	_idle_anim_node.animation = "idle_" + orient
	_walk_anim_node.animation = "walk_" + orient

# ============================================================
# Skeleton Build
# ============================================================
func _part_entry(config_id: String, style_index: int) -> Dictionary:
	var config = DataRegistry.get_data("character_parts", config_id)
	if config == null or config.is_empty():
		return {}
	var styles: Array = config.get("styles", [])
	if style_index < 0 or style_index >= styles.size():
		return {}
	var style: Dictionary = styles[style_index]
	var orients: Dictionary = style.get("orientations", {})
	if orients.is_empty():
		return style
	return orients.get(_orient_for_direction(current_direction), orients.get("front", {}))

func _add_bone(parent: Node, name: String, local_pos: Vector2) -> Bone2D:
	## 创建骨骼：position 决定骨骼在层级中的当前 pose（子节点/部件按此变换），
	## set_rest 固化静止姿态（rest），避免 Skeleton2D 因无 rest 而 det==0
	var b := Bone2D.new()
	b.name = name
	b.position = local_pos
	b.set_rest(Transform2D(0, local_pos))
	parent.add_child(b)
	_bones[name] = b
	return b

func _vec2_from_array(v: Variant) -> Vector2:
	if v is Vector2:
		return v
	if v is Array and (v as Array).size() >= 2:
		return Vector2(float((v as Array)[0]), float((v as Array)[1]))
	return Vector2.ZERO

func _build_skeleton() -> void:
	## 从骨骼配置（skeleton/humanoid）读取【固定】骨骼位置构建层级。
	## 部件不再影响骨骼位置，仅作为贴图挂载到骨骼上。
	## 先构建完所有骨骼子层级、再让 Skeleton2D 一次性入树：避免逐骨入树时引擎
	## （calculate_length_and_rotation）因「此时无 Bone2D 子骨」而对中间骨骼狂发告警；
	## 入树时所有中间骨已有子骨，仅末端叶骨（手/脚）仍会走引擎回退（正常）。
	_skeleton = Skeleton2D.new()
	_skeleton.name = "Skeleton"

	for bdef: Dictionary in _load_skeleton_def().get("bones", []):
		var bname: String = String(bdef.get("name", ""))
		if bname.is_empty():
			continue
		var parent_name: String = String(bdef.get("parent", ""))
		var parent_node: Node = _skeleton
		if not parent_name.is_empty() and _bones.has(parent_name):
			parent_node = _bones[parent_name]
		_add_bone(parent_node, bname, _vec2_from_array(bdef.get("position", Vector2.ZERO)))
	add_child(_skeleton)

func _load_skeleton_def() -> Dictionary:
	## 读取固定骨骼配置；缺失时回退到内置定义（与 humanoid.json 一致）
	var def: Variant = DataRegistry.get_data("skeleton", "humanoid")
	if def is Dictionary and not (def as Dictionary).is_empty():
		return def as Dictionary
	push_warning("SkeletonCharacter: 未找到骨骼配置 skeleton/humanoid，使用内置回退")
	return _fallback_skeleton_def()

func _fallback_skeleton_def() -> Dictionary:
	return {
		"bones": [
			{"name": "root", "parent": "", "position": Vector2(0, 0)},
			{"name": "pelvis", "parent": "root", "position": Vector2(0, -46)},
			{"name": "spine", "parent": "pelvis", "position": Vector2(0, -6)},
			{"name": "head", "parent": "spine", "position": Vector2(0, -38)},
			{"name": "shoulder_L", "parent": "spine", "position": Vector2(-13, -33)},
			{"name": "upper_arm_L", "parent": "shoulder_L", "position": Vector2(0, 0)},
			{"name": "forearm_L", "parent": "upper_arm_L", "position": Vector2(ARM_SEGMENT, 0)},
			{"name": "hand_L", "parent": "forearm_L", "position": Vector2(ARM_SEGMENT, 0)},
			{"name": "shoulder_R", "parent": "spine", "position": Vector2(13, -33)},
			{"name": "upper_arm_R", "parent": "shoulder_R", "position": Vector2(0, 0)},
			{"name": "forearm_R", "parent": "upper_arm_R", "position": Vector2(ARM_SEGMENT, 0)},
			{"name": "hand_R", "parent": "forearm_R", "position": Vector2(ARM_SEGMENT, 0)},
			{"name": "hip_L", "parent": "pelvis", "position": Vector2(-4, 0)},
			{"name": "thigh_L", "parent": "hip_L", "position": Vector2(0, 0)},
			{"name": "shin_L", "parent": "thigh_L", "position": Vector2(LEG_SEGMENT, 0)},
			{"name": "foot_L", "parent": "shin_L", "position": Vector2(LEG_SEGMENT, 0)},
			{"name": "hip_R", "parent": "pelvis", "position": Vector2(4, 0)},
			{"name": "thigh_R", "parent": "hip_R", "position": Vector2(0, 0)},
			{"name": "shin_R", "parent": "thigh_R", "position": Vector2(LEG_SEGMENT, 0)},
			{"name": "foot_R", "parent": "shin_R", "position": Vector2(LEG_SEGMENT, 0)},
		]
	}

# ============================================================
# Limbs（骨骼限制色块肢体：手臂/腿）
# ============================================================
func _make_limb(bone: Bone2D, len: float, w_near: float, w_far: float, color: Color, z: int) -> Polygon2D:
	## 程序生成有形体感的皮肤肢体：梯形多边形沿骨骼 +x 延伸，
	## 近心端（骨骼原点侧）略粗、远心端略细；顶点颜色做近亮远暗渐变模拟体积感。
	var poly := Polygon2D.new()
	poly.polygon = PackedVector2Array([
		Vector2(0, -w_near * 0.5),
		Vector2(len, -w_far * 0.5),
		Vector2(len, w_far * 0.5),
		Vector2(0, w_near * 0.5),
	])
	var dark := color.darkened(0.10)
	poly.vertex_colors = PackedColorArray([color, dark, dark, color])
	poly.antialiased = true
	poly.z_index = z
	bone.add_child(poly)
	return poly

func _make_hand(bone: Bone2D, radius: float, color: Color, z: int) -> Polygon2D:
	## 手部用近似圆形多边形，配合肤色呈现圆润手掌。
	var poly := Polygon2D.new()
	var pts := PackedVector2Array()
	var cols := PackedColorArray()
	var segs := 8
	for i in range(segs):
		var ang := TAU * float(i) / float(segs)
		pts.append(Vector2(cos(ang) * radius, sin(ang) * radius))
		cols.append(color)
	poly.polygon = pts
	poly.vertex_colors = cols
	poly.antialiased = true
	poly.z_index = z
	bone.add_child(poly)
	return poly

func _build_limbs() -> void:
	## 四肢优先用 limbs.json 美术件（灰阶段图 + 调色板染色）：
	##   upper_arm=上臂（肤）、sleeve=袖套叠加（tint 跟随上衣服色/装备色，sleeve_len 裁剪）、
	##   forearm+hand=皮肤、thigh+shin=裤腿（tint 跟随下衣服色/装备色或样式字段）、foot=脚背（被鞋覆盖）。
	##   段贴图挂骨骼随走/挥动画摆动——袖口裤腿跟随肢体，不再是静止贴图下露裸肢。
	## 配置缺失时回退旧程序化多边形色块。
	_skin_polys.clear()
	_shoe_polys.clear()
	_limb_mats.clear()
	_limb_sprites.clear()
	var cfg_v: Variant = DataRegistry.get_data("character_parts", "limbs")
	var limbs_cfg: Dictionary = (cfg_v as Dictionary) if cfg_v is Dictionary else {}
	var segs: Dictionary = limbs_cfg.get("segments", {}) if not limbs_cfg.is_empty() else {}
	var use_art: bool = not (segs as Dictionary).is_empty()
	var atlas_tex: Texture2D = null
	if use_art:
		var atlas_path: String = String(limbs_cfg.get("atlas_path", ""))
		atlas_tex = _load_atlas(PathResolver.resolve_core(atlas_path)) if not atlas_path.is_empty() else null
		use_art = atlas_tex != null
	for side in ["L", "R"]:
		var upper: Bone2D = _bones["upper_arm_" + side]
		var forearm: Bone2D = _bones["forearm_" + side]
		var hand: Bone2D = _bones["hand_" + side]
		var z_arm := -1 if side == "L" else 1
		if use_art:
			_add_limb_sprite(upper, "upper_arm", segs, atlas_tex, z_arm)
			_add_limb_sprite(upper, "sleeve", segs, atlas_tex, z_arm)
			_add_limb_sprite(forearm, "forearm", segs, atlas_tex, z_arm)
			_add_limb_sprite(hand, "hand", segs, atlas_tex, z_arm)
		else:
			_skin_polys.append(_make_limb(upper, ARM_SEGMENT, 6.5, 5.0, appearance.skin_color, z_arm))
			_skin_polys.append(_make_limb(forearm, ARM_SEGMENT, 5.0, 4.0, appearance.skin_color, z_arm))
			_skin_polys.append(_make_hand(hand, 3.0, appearance.skin_color, z_arm))
	for side in ["L", "R"]:
		var thigh: Bone2D = _bones["thigh_" + side]
		var shin: Bone2D = _bones["shin_" + side]
		var foot: Bone2D = _bones["foot_" + side]
		# 腿部 z_index = 0：地面(WorldRenderer)为 -1，若低于 -1 会被地形遮挡导致看不见腿/脚
		if use_art:
			_add_limb_sprite(thigh, "thigh", segs, atlas_tex, 0)
			_add_limb_sprite(shin, "shin", segs, atlas_tex, 0)
			_add_limb_sprite(foot, "foot", segs, atlas_tex, 0)
		else:
			_skin_polys.append(_make_limb(thigh, LEG_SEGMENT, 9.5, 6.5, appearance.skin_color, 0))
			_skin_polys.append(_make_limb(shin, LEG_SEGMENT, 7.0, 4.5, appearance.skin_color, 0))
			_shoe_polys.append(_make_limb(foot, 10.0, 4.5, 3.5, appearance.shoe_color, 0))
	# 左右手武器（持握装备显示）
	_weapon_L = _make_weapon_ref(_bones["hand_L"], -1)
	_weapon_R = _make_weapon_ref(_bones["hand_R"], 1)

func _add_limb_sprite(bone: Bone2D, seg: String, segs: Dictionary, atlas_tex: Texture2D, z: int) -> void:
	## 挂单段肢体贴图：左中锚点在骨骼原点、沿 +x 延伸；同段左右共享一份 ShaderMaterial。
	## sleeve 为 upper_arm 的叠加袖套（共用 region，独立材质染色）
	var seg_id: String = "upper_arm" if seg == "sleeve" else seg
	var entry_v: Variant = segs.get(seg_id, null)
	if not (entry_v is Dictionary):
		return
	var entry: Dictionary = entry_v
	var region_arr: Array = entry.get("region", [])
	if region_arr.size() < 4:
		return
	var s := Sprite2D.new()
	s.texture = atlas_tex
	s.region_enabled = true
	s.region_rect = Rect2(region_arr[0], region_arr[1], region_arr[2], region_arr[3])
	s.centered = false
	s.position = Vector2(0, -s.region_rect.size.y * 0.5)
	s.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	s.z_index = z
	if not _limb_mats.has(seg):
		var mat := ShaderMaterial.new()
		mat.shader = PART_TINT_SHADER
		mat.set_shader_parameter("tint", _limb_tint_for(seg))
		_limb_mats[seg] = mat
	s.material = _limb_mats[seg]
	bone.add_child(s)
	if not _limb_sprites.has(seg):
		_limb_sprites[seg] = []
	_limb_sprites[seg].append(s)

func _limb_tint_for(seg: String) -> Color:
	## 段贴图染色来源：sleeve=袖套（跟随上衣服色/装备色）、forearm/hand/upper_arm=皮肤；
	## 裤腿按 lower_body 样式字段配色（短裤露小腿、短裙露腿 → skin）
	match seg:
		"sleeve":
			var top: Dictionary = get_equipped("body_top")
			return _equipment_color(top, appearance.upper_color) if not top.is_empty() else appearance.upper_color
		"thigh", "shin":
			var bottom: Dictionary = get_equipped("body_bottom")
			if not bottom.is_empty():
				return _equipment_color(bottom, appearance.lower_color)
			var field: String = "thigh_tint" if seg == "thigh" else "shin_tint"
			var mode: String = String(_part_entry("lower_body", int(appearance.lower_body)).get(field, "lower"))
			return appearance.skin_color if mode == "skin" else appearance.lower_color
		_:
			return appearance.skin_color

func _refresh_limb_colors() -> void:
	## 肤色/衣色/装备变化时刷新肢体染色：美术件刷 ShaderMaterial tint，回退多边形刷顶点色
	for seg in _limb_mats:
		_limb_mats[seg].set_shader_parameter("tint", _limb_tint_for(seg))
	var skin: Color = appearance.skin_color
	var skin_dark := skin.darkened(0.10)
	for poly: Polygon2D in _skin_polys:
		if poly.polygon.size() > 4:
			_apply_flat_vertex_colors(poly, skin)
		else:
			poly.vertex_colors = PackedColorArray([skin, skin_dark, skin_dark, skin])
	var shoe: Color = appearance.shoe_color
	var shoe_dark := shoe.darkened(0.10)
	for poly: Polygon2D in _shoe_polys:
		poly.vertex_colors = PackedColorArray([shoe, shoe_dark, shoe_dark, shoe])

func _apply_flat_vertex_colors(poly: Polygon2D, color: Color) -> void:
	var cols := PackedColorArray()
	for _i in range(poly.polygon.size()):
		cols.append(color)
	poly.vertex_colors = cols

func _make_weapon_ref(hand: Bone2D, z: int) -> Node2D:
	## 武器容器挂在 hand 骨骼上（沿 +x 前伸），具体形状由 _apply_weapon 按装备类型构建
	var holder := Node2D.new()
	holder.z_index = z
	hand.add_child(holder)
	return holder

# ============================================================
# Part Mounting（把 character_parts 图集部件挂载到对应骨骼）
# ============================================================
func _load_atlas(abs_path: String) -> Texture2D:
	if _atlas_cache.has(abs_path):
		return _atlas_cache[abs_path]
	var tex: Texture2D = AssetsPaths.load_texture(abs_path)
	_atlas_cache[abs_path] = tex
	return tex

func _apply_part_tint(sprite: Sprite2D, tint: Color) -> void:
	## 部件染色：调色板 shader（灰度化 × tint）替代 modulate 乘法混色。
	## 图集自带底色不再参与混色，appearance 中的颜色即最终显示颜色。
	var mat := ShaderMaterial.new()
	mat.shader = PART_TINT_SHADER
	mat.set_shader_parameter("tint", tint)
	sprite.material = mat
	sprite.modulate = Color.WHITE

func _make_part_sprite(config_id: String, style_index: int, tint: Color) -> Sprite2D:
	var config = DataRegistry.get_data("character_parts", config_id)
	if config == null or config.is_empty():
		push_warning("SkeletonCharacter: 部件配置缺失 %s" % config_id)
		return null
	var styles: Array = config.get("styles", [])
	if style_index < 0 or style_index >= styles.size():
		push_warning("SkeletonCharacter: 部件 %s 样式越界 idx=%d (共 %d)" % [config_id, style_index, styles.size()])
		return null
	var style: Dictionary = styles[style_index]
	var orient := _orient_for_direction(current_direction)
	var orients: Dictionary = style.get("orientations", {})
	var entry: Dictionary = orients.get(orient, orients.get("front", {}))
	if entry.is_empty():
		push_warning("SkeletonCharacter: 部件 %s 方向 %s 条目为空" % [config_id, orient])
		return null
	var region_arr: Array = entry.get("region", [])
	if region_arr.size() < 4:
		push_warning("SkeletonCharacter: 部件 %s region 缺失" % config_id)
		return null
	var atlas_path: String = String(config.get("atlas_path", ""))
	if atlas_path.is_empty():
		push_warning("SkeletonCharacter: 部件 %s atlas_path 缺失" % config_id)
		return null
	var full_path: String = PathResolver.resolve_core(atlas_path)
	var tex := _load_atlas(full_path)
	if tex == null:
		push_warning("SkeletonCharacter: 部件贴图加载失败 %s" % full_path)
		return null
	var s := Sprite2D.new()
	s.texture = tex
	s.region_enabled = true
	s.region_rect = Rect2(region_arr[0], region_arr[1], region_arr[2], region_arr[3])
	s.centered = false
	_apply_part_tint(s, tint)
	s.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	return s

func _mount_part_to_bone(bone: Bone2D, config_id: String, style_index: int, tint: Color, anchor: String = "bottom") -> void:
	## 把图集部件作为贴图挂到骨骼局部坐标系：骨骼位置固定。
	## anchor="bottom"：底部中心 + offset 相对骨骼原点（向上延伸，用于头/发/上身衣服）；
	## anchor="top"：顶部中心 + offset 相对骨骼原点（向下延伸，用于下身裤子）。
	var s := _make_part_sprite(config_id, style_index, tint)
	if s == null:
		return
	var entry := _part_entry(config_id, style_index)
	var offset: Array = entry.get("offset", [0, 0])
	var ox := float(offset[0]) if offset.size() >= 1 else 0.0
	var oy := float(offset[1]) if offset.size() >= 2 else 0.0
	var size: Vector2 = s.region_rect.size
	if anchor == "top":
		s.position = Vector2(ox - size.x * 0.5, oy)
	else:
		s.position = Vector2(ox - size.x * 0.5, oy - size.y)
	bone.add_child(s)

func _mount_equipment_visual(bone: Bone2D, item: Dictionary, slot: String, anchor: String = "bottom") -> Node2D:
	## 把装备（头盔/护甲等）作为身体覆盖挂到对应骨骼（数据驱动，与武器 in_hand 同模式）：
	## item.equip_visual 配置图集，支持三方向（orientations.front/side/back，各含 region/offset）；
	## 未配置或贴图加载失败时回退程序化形状。返回挂载的节点（供鞋类装备追踪清理），无则 null。
	var ev: Variant = item.get("equip_visual", null)
	if ev is Dictionary:
		var spr: Node2D = _mount_equipment_sprite(bone, ev, anchor, _orient_for_direction(current_direction))
		if spr != null:
			return spr
	_mount_procedural_equipment(bone, item, slot)
	return null

func _mount_equipment_sprite(bone: Bone2D, ev: Dictionary, anchor: String = "bottom", orient: String = "front") -> Node2D:
	## 按 equip_visual 配置裁剪图集贴图挂到骨骼局部坐标（底部/顶部中心 + offset，语义同部件挂载）：
	## - 有三方向配置（ev.orientations）时按当前朝向选对应 region/offset；
	## - 否则用顶层 region/offset（单方向兼容）。
	## 成功返回挂载的 Sprite2D；无图集/加载失败返回 null（由调用方回退程序化形状）。
	var atlas_rel: String = String(ev.get("atlas", ""))
	if atlas_rel.is_empty():
		return null
	var abs_path: String = PathResolver.resolve_core(atlas_rel)
	var tex := _load_atlas(abs_path)
	if tex == null:
		push_warning("SkeletonCharacter: 装备贴图加载失败 %s，回退程序化形状" % abs_path)
		return null
	var region_v: Variant = ev.get("region", null)
	var offset_v: Variant = ev.get("offset", null)
	var orients: Variant = ev.get("orientations", null)
	if orients is Dictionary and not (orients as Dictionary).is_empty():
		var o: Variant = (orients as Dictionary).get(orient, null)
		if not (o is Dictionary):
			o = (orients as Dictionary).get("front", {})
		if o is Dictionary:
			var od: Dictionary = o
			if od.get("region", null) is Array:
				region_v = od.get("region", null)
			if od.get("offset", null) is Array:
				offset_v = od.get("offset", null)
	var s := Sprite2D.new()
	s.texture = tex
	s.centered = false
	s.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	if region_v is Array and (region_v as Array).size() == 4:
		var r: Array = region_v
		s.region_enabled = true
		s.region_rect = Rect2(float(r[0]), float(r[1]), float(r[2]), float(r[3]))
	var offset: Array = offset_v if offset_v is Array else [0, 0]
	var ox := float(offset[0]) if offset.size() >= 1 else 0.0
	var oy := float(offset[1]) if offset.size() >= 2 else 0.0
	# offset 若未配，回退到调用方给出的默认 anchor 语义
	var eff_anchor: String = String(ev.get("anchor", anchor))
	var size: Vector2 = s.region_rect.size if s.region_enabled else s.texture.get_size()
	if eff_anchor == "top":
		s.position = Vector2(ox - size.x * 0.5, oy)
	else:
		s.position = Vector2(ox - size.x * 0.5, oy - size.y)
	bone.add_child(s)
	return s

func _equipment_color(item: Dictionary, default: Color) -> Color:
	## 解析装备 color 字段：支持 [r,g,b] / [r,g,b,a]（0..1）、"#rrggbb" 十六进制串、Color 对象
	var color_v: Variant = item.get("color", null)
	if color_v is Color:
		return color_v
	if color_v is Array and (color_v as Array).size() >= 3:
		var c: Array = color_v
		var a: float = float(c[3]) if c.size() >= 4 else 1.0
		return Color(float(c[0]), float(c[1]), float(c[2]), a)
	if color_v is String and (color_v as String).begins_with("#"):
		var parsed: Color = Color(color_v)
		if parsed.a > 0.0:
			return parsed
	return default

func _mount_procedural_equipment(bone: Bone2D, item: Dictionary, slot: String) -> void:
	## 程序化兜底：按装备槽绘制头盔/护甲/护腿/鞋色块（颜色取 item.color 或默认材质色）。
	var color: Color = _equipment_color(item, Color(0.40, 0.44, 0.52))
	match slot:
		"head":
			# 头盔：罩住头顶的弧形护罩 + 前额护板
			_wpoly(bone, PackedVector2Array([
				Vector2(-16, 0), Vector2(-16, -10), Vector2(-9, -19),
				Vector2(9, -19), Vector2(16, -10), Vector2(16, 0),
				Vector2(9, 2), Vector2(-9, 2),
			]), color)
		"body_top":
			# 胸甲：覆盖躯干上部的护板
			_wpoly(bone, PackedVector2Array([
				Vector2(-18, 0), Vector2(-18, -22), Vector2(-9, -29),
				Vector2(9, -29), Vector2(18, -22), Vector2(18, 0),
			]), color)
		"body_bottom":
			# 护腿：覆盖臀部到大腿的甲裙
			_wpoly(bone, PackedVector2Array([
				Vector2(-15, 26), Vector2(-15, 10), Vector2(-7, 2),
				Vector2(7, 2), Vector2(15, 10), Vector2(15, 26),
			]), color)
		"shoes":
			# 战靴：覆盖脚部
			_wpoly(bone, PackedVector2Array([
				Vector2(-10, 46), Vector2(-8, 38), Vector2(8, 38),
				Vector2(10, 46),
			]), color)

func _clear_bone_children(b: Bone2D) -> void:
	## 只清空非骨骼、非肢体色块、非武器子节点（保留骨架与肢体/武器）
	for child in b.get_children():
		if child is Bone2D:
			continue
		child.queue_free()

func _mount_parts() -> void:
	## 重建挂载到骨骼上的图集部件（方向/外观/装备变化时调用）。
	## 数据驱动：按 PART_MOUNT_ORDER 遍历部件，挂载目标/锚点/配色/覆盖规则
	## 读部件 JSON 的 mount 元数据（mount_bone/anchor/appearance_key/tint/equip_slot/
	## hidden_by_equip/hide_on_back），未声明的字段回退 PART_MOUNT_DEFAULTS——
	## 新增外观部件（饰品/披风等）只需数据文件声明这些字段，无需改渲染代码。
	if _skeleton == null or _bones.is_empty():
		return  # 骨骼尚未构建（节点尚未 _ready），跳过；_ready 后会按当前外观重建
	_apply_orientation_offsets()
	# 清空上次挂载（head/spine 上的部件 sprite + 追踪的鞋子）
	_clear_bone_children(_bones["head"])
	_clear_bone_children(_bones["spine"])
	for spr in _shoe_sprites:
		if is_instance_valid(spr):
			spr.queue_free()
	_shoe_sprites.clear()
	var orient := _orient_for_direction(current_direction)
	for part_id in PART_MOUNT_ORDER:
		var meta: Dictionary = _part_mount_meta(part_id)
		# 遮挡规则：head 槽有装备时隐藏发型（头盔替代）
		var hidden_by := String(meta.get("hidden_by_equip", ""))
		if not hidden_by.is_empty() and not get_equipped(hidden_by).is_empty():
			continue
		# 背面不渲染（五官）
		if meta.get("hide_on_back", false) and orient == "back":
			continue
		var equip_slot := String(meta.get("equip_slot", ""))
		var equip: Dictionary = get_equipped(equip_slot) if not equip_slot.is_empty() else {}
		var style_index := int(appearance.get(String(meta.get("appearance_key", part_id)), 0))
		var tint := _part_tint_from_meta(meta)
		var anchor := String(meta.get("anchor", "bottom"))
		match String(meta.get("mount_bone", "spine")):
			"feet":
				_mount_on_feet(part_id, style_index, tint, anchor, equip)
			_:
				var bone: Bone2D = _bones.get(String(meta.get("mount_bone", "spine")))
				if bone == null:
					continue
				if not equip.is_empty():
					_mount_equipment_visual(bone, equip, equip_slot, anchor)
				else:
					_mount_part_to_bone(bone, part_id, style_index, tint, anchor)
	# head 槽装备（头盔）：覆盖 head+hair 之上
	var head_equip: Dictionary = get_equipped("head")
	if not head_equip.is_empty():
		_mount_equipment_visual(_bones["head"], head_equip, "head")
	_update_limb_regions()
	_refresh_limb_colors()
	_apply_flip()

func _part_mount_meta(part_id: String) -> Dictionary:
	## 部件挂载元数据：JSON 声明优先，回退 PART_MOUNT_DEFAULTS（深拷贝防只读常量被写）
	var fallback: Variant = PART_MOUNT_DEFAULTS.get(part_id, {})
	var meta: Dictionary = (fallback as Dictionary).duplicate(true) if fallback is Dictionary else {}
	var cfg_v: Variant = DataRegistry.get_data("character_parts", part_id)
	if cfg_v is Dictionary:
		for key in (cfg_v as Dictionary):
			if key in ["mount_bone", "anchor", "appearance_key", "tint",
					"equip_slot", "hidden_by_equip", "hide_on_back"]:
				meta[key] = (cfg_v as Dictionary)[key]
	return meta

func _part_tint_from_meta(meta: Dictionary) -> Color:
	## 按部件元数据解析染色：fixed 固定色 / skin_darkened 肤色加深 / appearance 外观配色键
	var t_v: Variant = meta.get("tint", {})
	var t: Dictionary = (t_v as Dictionary) if t_v is Dictionary else {}
	match String(t.get("mode", "appearance")):
		"fixed":
			var col: Array = t.get("color", [1.0, 1.0, 1.0])
			var a: float = float(col[3]) if col.size() > 3 else 1.0
			return Color(float(col[0]), float(col[1]), float(col[2]), a)
		"skin_darkened":
			return appearance.skin_color.darkened(float(t.get("amount", 0.1)))
		_:
			var key := String(t.get("key", ""))
			var v: Variant = appearance.get(key, Color.WHITE)
			return v if v is Color else Color.WHITE

func _mount_on_feet(part_id: String, style_index: int, tint: Color, anchor: String, equip: Dictionary) -> void:
	## 双脚部件（shoes）：挂 foot_L/foot_R 骨随步态摆动（修复旧版挂 spine 悬在臀部）。
	## 装备鞋走 equip_visual 三方向贴图，同样挂双脚；tracked 由 _shoe_sprites 清理。
	for side in ["L", "R"]:
		var bone: Bone2D = _bones.get("foot_" + side)
		if bone == null:
			continue
		if not equip.is_empty():
			var equip_spr: Node2D = _mount_equipment_visual(bone, equip, "shoes", anchor)
			if equip_spr != null:
				_shoe_sprites.append(equip_spr)
			continue
		var s := _make_part_sprite(part_id, style_index, tint)
		if s == null:
			continue
		var offset: Array = _part_entry(part_id, style_index).get("offset", [0, 0])
		var ox := float(offset[0]) if offset.size() >= 1 else 0.0
		var oy := float(offset[1]) if offset.size() >= 2 else 0.0
		s.position = Vector2(ox - s.region_rect.size.x * 0.5, oy)
		bone.add_child(s)
		_shoe_sprites.append(s)

func _apply_flip() -> void:
	if _skeleton == null:
		return
	var flip: bool = (current_direction == "left")
	_skeleton.scale.x = -1.0 if flip else 1.0

func _apply_orientation_offsets() -> void:
	## 按朝向调整肩/髋横向间距（骨骼位置数据在 humanoid.json，此处覆盖横向分量）：
	## 正/背视双肩 ±13 双髋 ±4；侧视肢体收拢（肩 ±3.5 髋 ±2），
	## 配合左右 z 差（臂 -1/+1）形成前后遮挡，消除侧视"双臂分居"的竹节感
	var front: bool = _orient_for_direction(current_direction) != "side"
	var sx: float = 13.0 if front else 3.5
	var hx: float = 4.0 if front else 2.0
	if _bones.has("shoulder_L") and _bones.has("shoulder_R"):
		_bones["shoulder_L"].position = Vector2(-sx, -33)
		_bones["shoulder_R"].position = Vector2(sx, -33)
	if _bones.has("hip_L") and _bones.has("hip_R"):
		_bones["hip_L"].position = Vector2(-hx, 0)
		_bones["hip_R"].position = Vector2(hx, 0)

func _update_limb_regions() -> void:
	## 衣物样式驱动肢体贴图区域：袖套按 sleeve_len 裁剪（T恤短袖、背心无袖）；
	## 裤腿配色（长裤/短裤/短裙）由 _limb_tint_for 按 lower_body 的 thigh_tint/shin_tint 处理
	var top_equip: Dictionary = get_equipped("body_top")
	var sleeve: float = 1.0
	if top_equip.is_empty():
		sleeve = clampf(float(_part_entry("upper_body", int(appearance.upper_body)).get("sleeve_len", 1.0)), 0.0, 1.0)
	for spr: Sprite2D in _limb_sprites.get("sleeve", []):
		spr.visible = sleeve > 0.05
		if not spr.visible or not spr.region_enabled:
			continue
		if not spr.has_meta("full_w"):
			spr.set_meta("full_w", spr.region_rect.size.x)
		var full_w: float = float(spr.get_meta("full_w"))
		spr.region_rect = Rect2(spr.region_rect.position, Vector2(maxf(full_w * sleeve, 5.0), spr.region_rect.size.y))

# ============================================================
# Animation State Machine（AnimationTree + AnimationNodeStateMachine）
# ============================================================
func _setup_animation_tree() -> void:
	_anim_player = AnimationPlayer.new()
	_anim_player.name = "AnimPlayer"
	add_child(_anim_player)
	# Godot 4：动画注册到默认 AnimationLibrary（""），不再用 add_animation
	# 每方向 3 套 idle/walk（front/side/back）；left 复用 side，配合 _apply_flip 镜像
	var lib := AnimationLibrary.new()
	for orient in ["front", "side", "back"]:
		lib.add_animation("idle_" + orient, _build_idle_anim(orient))
		lib.add_animation("walk_" + orient, _build_walk_anim(orient))
	_anim_player.add_animation_library("", lib)

	_anim_tree = AnimationTree.new()
	_anim_tree.name = "AnimTree"
	add_child(_anim_tree)
	_anim_tree.anim_player = _anim_player.get_path()

	var sm := AnimationNodeStateMachine.new()
	_idle_anim_node = _anim_node("idle_front")
	_walk_anim_node = _anim_node("walk_front")
	sm.add_node("idle", _idle_anim_node, Vector2(0, 0))
	sm.add_node("walk", _walk_anim_node, Vector2(1, 0))
	# idle ↔ walk 无缝交叉淡入淡出（SYNC 保持相位连续）
	sm.add_transition("idle", "walk", _make_transition(AnimationNodeStateMachineTransition.SWITCH_MODE_SYNC, 0.15))
	sm.add_transition("walk", "idle", _make_transition(AnimationNodeStateMachineTransition.SWITCH_MODE_SYNC, 0.15))

	_anim_tree.tree_root = sm
	_anim_tree.active = true

func _anim_node(anim_name: String) -> AnimationNodeAnimation:
	var node := AnimationNodeAnimation.new()
	node.animation = anim_name
	return node

func _make_transition(mode: AnimationNodeStateMachineTransition.SwitchMode, xfade: float) -> AnimationNodeStateMachineTransition:
	var tr := AnimationNodeStateMachineTransition.new()
	tr.switch_mode = mode
	tr.xfade_time = xfade
	return tr

func _reset_state_machine() -> void:
	_playback = _anim_tree.get("parameters/playback")
	if _playback == null:
		push_warning("SkeletonCharacter: 无法获取 AnimationTree playback")
		return
	_current_state = "idle"
	_playback.start("idle")

func _base_stationary_state() -> String:
	return "walk" if is_moving else "idle"

func _update_state_machine() -> void:
	## 仅驱动腿部状态机（idle↔walk）；手臂由 _update_arms 独立驱动。
	if _playback == null:
		return
	var target: String = _base_stationary_state()
	if target != _current_state:
		_current_state = target
		_playback.travel(target)

# ============================================================
# Animation Clip Builders（程序化生成骨骼旋转关键帧）
# ============================================================
func _bone_path(bone_name: String) -> String:
	## 返回骨骼从 AnimationPlayer.root（本节点）解析的完整层级轨道路径，
	## 如 "Skeleton/root/pelvis/hip_L/thigh_L"（bone 是深层嵌套，不能直接 "Skeleton:bone"）
	var b: Bone2D = _bones.get(bone_name)
	if b == null or _skeleton == null:
		return "Skeleton/" + bone_name
	var parts: Array = []
	var cur: Node = b
	while cur != null and cur != _skeleton:
		parts.push_front(cur.name)
		cur = cur.get_parent()
	parts.push_front(_skeleton.name)
	var path: String = ""
	for p in parts:
		path = p if path.is_empty() else path + "/" + p
	return path

func _curve_track(anim: Animation, bone: String, prop: String, curve: Callable,
		samples: int = 24, dur: float = 1.0) -> void:
	var idx := anim.add_track(Animation.TYPE_VALUE)
	anim.track_set_path(idx, "%s:%s" % [_bone_path(bone), prop])
	anim.track_set_interpolation_type(idx, Animation.INTERPOLATION_LINEAR)
	anim.value_track_set_update_mode(idx, Animation.UPDATE_CONTINUOUS)
	for i in samples:
		var p := float(i) / float(samples)
		anim.track_insert_key(idx, p * dur, curve.call(p))

func _build_idle_anim(_orient: String) -> Animation:
	var a := Animation.new()
	a.length = 1.6
	a.loop_mode = Animation.LOOP_LINEAR
	var f_thigh := func(_p: float) -> float: return PI / 2
	var f_zero := func(_p: float) -> float: return 0.0
	for side in ["L", "R"]:
		_curve_track(a, "thigh_" + side, "rotation", f_thigh, 8, 1.6)
		_curve_track(a, "shin_" + side, "rotation", f_zero, 8, 1.6)
		_curve_track(a, "foot_" + side, "rotation", f_zero, 8, 1.6)
	# 待机呼吸：身体轻微上下浮动，躯干随之轻微俯仰
	var f_breath := func(p: float) -> Vector2: return Vector2(0, -sin(p * TAU) * 0.8)
	var f_spine := func(p: float) -> float: return sin(p * TAU) * 0.02
	_curve_track(a, "root", "position", f_breath, 24, 1.6)
	_curve_track(a, "spine", "rotation", f_spine, 24, 1.6)
	return a

func _build_walk_anim(orient: String) -> Animation:
	## 不同方向（front/side/back）使用【不同】的走路循环（§8.6.3 walk）：
	## side 侧视 → 腿前后大幅交替迈步（最典型的走路剪影）；
	## front/back 正视/背视 → 腿基本朝下，走路表现为交替抬膝 + 髋部小幅左右摆 + 身体上下颠簸。
	var a := Animation.new()
	a.length = 1.0
	a.loop_mode = Animation.LOOP_LINEAR
	if orient == "side":
		_build_walk_side(a)
	else:
		_build_walk_front_back(a)
	return a

func _build_walk_side(a: Animation) -> void:
	## 侧面：大腿前后交替摆动，摆动腿膝盖屈曲、脚踝随动；
	## 躯干随迈步轻微俯仰、髋部反向微摆（counter-rotation），身体每步上下起伏。
	_curve_track(a, "thigh_L", "rotation", func(p): return PI / 2 + sin(p * TAU) * 0.55)
	_curve_track(a, "shin_L", "rotation", func(p): return maxf(0.0, sin(p * TAU)) * 0.5)
	_curve_track(a, "foot_L", "rotation", func(p): return -maxf(0.0, sin(p * TAU)) * 0.25)
	_curve_track(a, "thigh_R", "rotation", func(p): return PI / 2 + sin(p * TAU + PI) * 0.55)
	_curve_track(a, "shin_R", "rotation", func(p): return maxf(0.0, sin(p * TAU + PI)) * 0.5)
	_curve_track(a, "foot_R", "rotation", func(p): return -maxf(0.0, sin(p * TAU + PI)) * 0.25)
	_curve_track(a, "spine", "rotation", func(p): return sin(p * TAU) * 0.05)
	_curve_track(a, "pelvis", "rotation", func(p): return sin(p * TAU + PI) * 0.035)
	# 身体每步上下起伏（两倍频：单支撑最高、双支撑最低）
	_curve_track(a, "root", "position", func(p): return Vector2(0, -sin(p * TAU) * sin(p * TAU) * 2.5))

func _build_walk_front_back(a: Animation) -> void:
	## 正面/背面：大腿基本保持朝下（仅微小左右摆），主要表现交替抬膝（膝盖弯曲）、
	## 脚踝随动、身体上下颠簸；躯干/髋部随步伐轻微摆动。
	_curve_track(a, "thigh_L", "rotation", func(p): return PI / 2 + sin(p * TAU) * 0.10)
	_curve_track(a, "shin_L", "rotation", func(p): return maxf(0.0, sin(p * TAU)) * 0.6)
	_curve_track(a, "foot_L", "rotation", func(p): return -maxf(0.0, sin(p * TAU)) * 0.12)
	_curve_track(a, "thigh_R", "rotation", func(p): return PI / 2 + sin(p * TAU + PI) * 0.10)
	_curve_track(a, "shin_R", "rotation", func(p): return maxf(0.0, sin(p * TAU + PI)) * 0.6)
	_curve_track(a, "foot_R", "rotation", func(p): return -maxf(0.0, sin(p * TAU + PI)) * 0.12)
	_curve_track(a, "spine", "rotation", func(p): return sin(p * TAU) * 0.03)
	_curve_track(a, "pelvis", "rotation", func(p): return sin(p * TAU + PI) * 0.03)
	_curve_track(a, "root", "position", func(p): return Vector2(0, -sin(p * TAU) * sin(p * TAU) * 3.0))

# ============================================================
# Arms（手臂 Procedural 驱动：指向鼠标 / 攻击动作 swing·thrust·none）
# ============================================================
const MOTION_SWING := "swing"    # 挥砍（上臂抬起 + 前臂弯折弧线）
const MOTION_THRUST := "thrust"  # 直刺（上臂小幅前送 + 前臂伸直）
const MOTION_NONE := "none"      # 无近战动作（远程拉弓/举枪，仅保持指向）

# 默认挥砍参数（attack_methods.motion 未配置时回退）
const SWING_ARM_ARC: float = PI * 0.5     # 默认挥砍上臂抬起幅度
const SWING_ELBOW_ARC: float = PI * 0.45  # 默认挥砍前臂弯折幅度

# 攻击动作三段节奏（时间占比）：起手蓄力 → 挥击 → 收势
const MOTION_WINDUP_END: float = 0.30   # 起手段结束（相位）
const MOTION_STRIKE_END: float = 0.55   # 挥击段结束（相位）
const WALK_ARM_SWING: float = 0.12      # 步行时双臂随步伐摆动幅度（弧度）
const IDLE_ARM_SWAY: float = 0.03       # 待机呼吸时手臂微动幅度（弧度）
const WALK_CYCLE_RATE: float = 1.6      # 手臂摆动步频（与 walk 动画步循环同步的近似值）

func _update_arms() -> void:
	## 每帧驱动双臂：
	## - 常态指向 _aim_target（约束在角色面向侧约 ±90°，避免手臂转到背后）
	## - 步行时双臂随步伐小幅摆动、待机时随呼吸微动
	## - 攻击动作只作用于主手(R)三段姿态（起手→挥击→收势），副手(L)保持指向
	if _bones.is_empty():
		return
	var aim_world: Vector2 = _resolve_aim_world()
	var facing: float = _facing_world_angle()
	# 常态随动偏移：步行摆动（左右反相）或待机呼吸微动
	var sway: float = 0.0
	if _swing_active:
		sway = 0.0
	elif is_moving:
		sway = sin(walk_phase * TAU) * WALK_ARM_SWING
	else:
		sway = sin(walk_phase * TAU) * IDLE_ARM_SWAY
	for side in ["L", "R"]:
		var shoulder: Bone2D = _bones["shoulder_" + side]
		var to_target: Vector2 = aim_world - shoulder.global_position
		# 目标方向约束到面向侧半平面（约 180°）
		var world_angle: float = to_target.angle()
		var diff: float = wrapf(world_angle - facing, -PI, PI)
		diff = clampf(diff, -PI * 0.5, PI * 0.5)
		var arm_angle: float = facing + diff
		var elbow_angle: float = 0.0
		if not _swing_active:
			# 左右臂反相摆动（右臂+sway，左臂-sway）；待机微动同相亦可，统一反相无碍
			arm_angle += (sway if side == "R" else -sway)
		elif side == "R":
			var pose: Dictionary = _motion_pose(_motion)
			arm_angle += float(pose["upper"])
			elbow_angle = float(pose["elbow"])
		# 世界角度 → 骨骼局部角度（含 _skeleton.scale.x 镜像）
		var local_dir: Vector2 = shoulder.global_transform.basis_xform_inv(Vector2.from_angle(arm_angle))
		_bones["upper_arm_" + side].rotation = local_dir.angle()
		_bones["forearm_" + side].rotation = elbow_angle

func _motion_pose(motion: Dictionary) -> Dictionary:
	## 计算主手在攻击中的三段姿态偏移（相对指向角）：
	## swing → 起手举臂蓄力、挥击下劈越过指向线、收势回位；
	## thrust → 起手后拉蓄力、挥击前送越过指向线、收势回位；
	## none → 无偏移（远程保持指向）
	var mtype: String = String(motion.get("type", MOTION_SWING))
	var phase: float = clampf(_swing_timer / maxf(_swing_duration, 0.001), 0.0, 1.0)
	var arm_arc: float = float(motion.get("arm_arc", SWING_ARM_ARC))
	match mtype:
		MOTION_THRUST:
			return _thrust_pose(phase, arm_arc)
		MOTION_NONE:
			return {"upper": 0.0, "elbow": 0.0}
		_:
			var elbow_arc: float = float(motion.get("elbow_arc", SWING_ELBOW_ARC))
			return _swing_pose(phase, arm_arc, elbow_arc)

func _swing_pose(phase: float, arm_arc: float, elbow_arc: float) -> Dictionary:
	## 挥砍三段：上臂举到 -arm_arc（上方蓄力）→ 快速劈到 +0.35*arm_arc（越过指向线）
	## → 缓收回位；前臂蓄力时弯折 -elbow_arc，挥击时伸直，收势回位。
	var upper: float
	var elbow: float
	if phase < MOTION_WINDUP_END:
		var t: float = phase / MOTION_WINDUP_END
		upper = lerpf(0.0, -arm_arc, ease_out_cubic(t))
		elbow = lerpf(0.0, -elbow_arc, ease_out_cubic(t))
	elif phase < MOTION_STRIKE_END:
		var t: float = (phase - MOTION_WINDUP_END) / (MOTION_STRIKE_END - MOTION_WINDUP_END)
		upper = lerpf(-arm_arc, 0.35 * arm_arc, ease_in_out_cubic(t))
		elbow = lerpf(-elbow_arc, -0.1 * elbow_arc, ease_out_cubic(t))
	else:
		var t: float = (phase - MOTION_STRIKE_END) / (1.0 - MOTION_STRIKE_END)
		upper = lerpf(0.35 * arm_arc, 0.0, ease_out_cubic(t))
		elbow = lerpf(-0.1 * elbow_arc, 0.0, ease_out_cubic(t))
	return {"upper": upper, "elbow": elbow}

func _thrust_pose(phase: float, arm_arc: float) -> Dictionary:
	## 直刺三段：上臂后拉 -0.2*arm_arc 蓄力（前臂微弯）→ 前送 +0.2*arm_arc 越过指向线
	## （前臂伸直）→ 收势回位。
	var upper: float
	var elbow: float
	if phase < MOTION_WINDUP_END:
		var t: float = phase / MOTION_WINDUP_END
		upper = lerpf(0.0, -0.2 * arm_arc, ease_out_cubic(t))
		elbow = lerpf(0.0, -0.25, ease_out_cubic(t))
	elif phase < MOTION_STRIKE_END:
		var t: float = (phase - MOTION_WINDUP_END) / (MOTION_STRIKE_END - MOTION_WINDUP_END)
		upper = lerpf(-0.2 * arm_arc, 0.2 * arm_arc, ease_in_out_cubic(t))
		elbow = lerpf(-0.25, 0.0, ease_out_cubic(t))
	else:
		var t: float = (phase - MOTION_STRIKE_END) / (1.0 - MOTION_STRIKE_END)
		upper = lerpf(0.2 * arm_arc, 0.0, ease_out_cubic(t))
		elbow = lerpf(0.0, 0.0, t)
	return {"upper": upper, "elbow": elbow}

func ease_out_cubic(t: float) -> float:
	return 1.0 - pow(1.0 - t, 3.0)

func ease_in_out_cubic(t: float) -> float:
	return 4.0 * t * t * t if t < 0.5 else 1.0 - pow(-2.0 * t + 2.0, 3.0) / 2.0

func _resolve_motion(method: String) -> Dictionary:
	## 查询 attack_methods.<method>.motion（数据驱动）；缺失时回退默认挥砍
	if not method.is_empty():
		var m: Dictionary = DataRegistry.get_data("attack_methods", "attack_method." + method)
		if not m.is_empty() and m.get("motion", null) is Dictionary:
			return m["motion"]
	return _default_motion()

func _default_motion() -> Dictionary:
	return {
		"type": MOTION_SWING,
		"arm_arc": SWING_ARM_ARC,
		"elbow_arc": SWING_ELBOW_ARC,
		"duration": ATTACK_DURATION,
	}

func _resolve_aim_world() -> Vector2:
	## 返回手臂指向的世界坐标；未设置（INF）时回退到面向方向正前方一段距离
	if _aim_target.x != INF and _aim_target.y != INF:
		return _aim_target
	var spine: Bone2D = _bones["spine"]
	return spine.global_position + _facing_dir() * 40.0

func _facing_dir() -> Vector2:
	match current_direction:
		"up": return Vector2(0, -1)
		"left": return Vector2(-1, 0)
		"right": return Vector2(1, 0)
		_: return Vector2(0, 1)

func _facing_world_angle() -> float:
	return _facing_dir().angle()

# ============================================================
# Equipment Visuals
# ============================================================
func _update_equipment_visuals() -> void:
	## 统一刷新装备视觉：武器（左右手）+ 身体覆盖（头/护甲，经 _mount_parts）。
	## 骨骼尚未构建时跳过，_ready 后会按当前装备重建。
	if _skeleton == null or _bones.is_empty():
		return
	_update_weapon_visuals()
	_mount_parts()

func _update_weapon_visuals() -> void:
	if _weapon_L == null or _weapon_R == null:
		return  # 骨骼尚未构建（节点未 _ready），_ready 后会按当前装备重建
	_apply_weapon(_weapon_L, get_equipped("left_hand"), "left")
	_apply_weapon(_weapon_R, get_equipped("right_hand"), "right")

func _apply_weapon(holder: Node2D, item: Dictionary, _hand: String) -> void:
	## 按装备构建武器视觉（挂 hand 骨骼局部，随手臂旋转）。
	## 优先走贴图模式：item 配置了 "in_hand"（图集路径+region+grip）时用图集贴图渲染，
	## grip（图内像素点）对齐 hand 骨骼原点；未配置或贴图加载失败时回退程序化形状。
	for c in holder.get_children():
		c.queue_free()
	if item.is_empty():
		holder.visible = false
		return
	holder.visible = true
	if _build_weapon_sprite(holder, item):
		return
	# ---- 程序化形状回退（美术图集未覆盖的类型/材质） ----
	var wtype: String = String(item.get("type", ""))
	var length: float = float(item.get("weapon_length", _weapon_default_length(wtype)))
	var material := _weapon_material_color(item)
	var handle := Color(0.42, 0.28, 0.15)
	match wtype:
		"sword", "weapon":
			_build_sword(holder, length, material, handle)
		"axe":
			_build_axe(holder, length, material, handle)
		"pickaxe":
			_build_pickaxe(holder, length, material, handle)
		"bow":
			_build_bow(holder, maxf(length, 18.0), material, handle)
		"shield":
			_build_shield(holder, material, handle)
		_:
			_build_rod(holder, length, material, handle)

func _build_weapon_sprite(holder: Node2D, item: Dictionary) -> bool:
	## 贴图武器：从 item.in_hand 配置裁剪图集区域，grip 对齐 hand 骨骼原点。
	## 成功返回 true；无配置/加载失败返回 false（由调用方回退程序化形状）。
	var in_hand_v: Variant = item.get("in_hand", null)
	if in_hand_v is not Dictionary:
		return false
	var in_hand: Dictionary = in_hand_v
	var atlas_rel: String = String(in_hand.get("atlas", ""))
	var region_v: Variant = in_hand.get("region", null)
	if atlas_rel.is_empty() or region_v is not Array or (region_v as Array).size() != 4:
		return false
	var abs_path: String = PathResolver.resolve_core(atlas_rel)
	var tex: Texture2D = _load_atlas(abs_path)
	if tex == null:
		push_warning("SkeletonCharacter: 武器贴图加载失败 %s，回退程序化形状" % abs_path)
		return false
	var r: Array = region_v
	var region := Rect2(float(r[0]), float(r[1]), float(r[2]), float(r[3]))
	var atlas_tex := AtlasTexture.new()
	atlas_tex.atlas = tex
	atlas_tex.region = region
	var sprite := Sprite2D.new()
	sprite.name = "WeaponSprite"
	sprite.texture = atlas_tex
	sprite.centered = false
	# grip（图内像素点）对齐骨骼原点：贴图左上角位于 -grip
	var g: Array = in_hand.get("grip", [0, 0])
	var grip := Vector2(0, 0)
	if g is Array and (g as Array).size() >= 2:
		grip = Vector2(float(g[0]), float(g[1]))
	sprite.position = -grip
	holder.add_child(sprite)
	return true

# ---- 武器形状构建（均为 hand 骨骼局部坐标，+x 为前伸方向） ----

func _weapon_default_length(wtype: String) -> float:
	match wtype:
		"sword", "weapon": return 26.0
		"axe": return 22.0
		"pickaxe": return 24.0
		"bow": return 20.0
		_: return 16.0

func _weapon_material_color(item: Dictionary) -> Color:
	## 从物品 id 尾段推导材质色：tool.sword.iron → iron
	var parts: PackedStringArray = String(item.get("id", "")).split(".")
	var mat: String = parts[parts.size() - 1] if parts.size() > 0 else ""
	match mat:
		"stone": return Color(0.55, 0.55, 0.55)
		"iron": return Color(0.78, 0.80, 0.85)
		"adamantite", "adamantine": return Color(0.31, 0.82, 0.77)
		"wood": return Color(0.55, 0.38, 0.20)
		"gold": return Color(0.90, 0.75, 0.25)
		_: return Color(0.80, 0.80, 0.85)

func _wpoly(parent: Node2D, pts: PackedVector2Array, color: Color) -> void:
	var poly := Polygon2D.new()
	poly.polygon = pts
	poly.color = color
	poly.antialiased = true
	parent.add_child(poly)

func _wquad(parent: Node2D, x: float, y: float, w: float, h: float, color: Color) -> void:
	_wpoly(parent, PackedVector2Array([
		Vector2(x, y), Vector2(x + w, y), Vector2(x + w, y + h), Vector2(x, y + h),
	]), color)

func _build_sword(holder: Node2D, len: float, material: Color, handle: Color) -> void:
	## 剑：握柄(0..5) + 护手(5..7) + 渐收剑身(7..len) + 剑尖
	_wquad(holder, 0.0, -1.5, 5.0, 3.0, handle)
	_wquad(holder, 5.0, -4.0, 2.0, 8.0, Color(0.35, 0.25, 0.12))
	var blade_w := 3.0
	_wpoly(holder, PackedVector2Array([
		Vector2(7.0, -blade_w * 0.5),
		Vector2(len - 3.0, -blade_w * 0.5),
		Vector2(len, 0.0),
		Vector2(len - 3.0, blade_w * 0.5),
		Vector2(7.0, blade_w * 0.5),
	]), material)

func _build_axe(holder: Node2D, len: float, material: Color, handle: Color) -> void:
	## 斧：长柄 + 前端单侧斧刃
	_wquad(holder, 0.0, -1.5, len - 4.0, 3.0, handle)
	var head_x := len - 8.0
	_wpoly(holder, PackedVector2Array([
		Vector2(head_x, -1.0),
		Vector2(len, -7.0),
		Vector2(len, 5.0),
		Vector2(head_x, 3.0),
	]), material)

func _build_pickaxe(holder: Node2D, len: float, material: Color, handle: Color) -> void:
	## 镐：长柄 + 前端双向尖镐头
	_wquad(holder, 0.0, -1.5, len - 6.0, 3.0, handle)
	var head_x := len - 6.0
	_wpoly(holder, PackedVector2Array([
		Vector2(head_x - 4.0, -5.0),
		Vector2(head_x + 4.0, -1.0),
		Vector2(head_x + 4.0, 1.0),
		Vector2(head_x - 4.0, 5.0),
		Vector2(head_x - 1.0, 0.0),
	]), material)

func _build_bow(holder: Node2D, len: float, material: Color, _handle: Color) -> void:
	## 弓：前凸弧形弓身 + 弦（Line2D 细线）
	var arc := Line2D.new()
	var pts := PackedVector2Array()
	var half := len * 0.5
	var bulge := len * 0.35
	for i in range(9):
		var t := float(i) / 8.0
		var y: float = lerpf(-half, half, t)
		pts.append(Vector2(bulge * (1.0 - pow(t * 2.0 - 1.0, 2)), y))
	arc.points = pts
	arc.width = 2.5
	arc.default_color = material
	arc.antialiased = true
	holder.add_child(arc)
	var string := Line2D.new()
	string.points = PackedVector2Array([Vector2(0, -half), Vector2(0, half)])
	string.width = 1.0
	string.default_color = Color(0.92, 0.90, 0.85)
	holder.add_child(string)

func _build_shield(holder: Node2D, material: Color, _handle: Color) -> void:
	## 盾：以手部为中心的圆角盾面（长轴顺前臂方向），中心凸台朝前外侧(+x)。
	## 覆盖式绘制：无论手臂指向如何（含 front/back 视角手臂垂直时），盾面都围绕手部可见，
	## 避免"前伸式"盾在手臂垂直时侧棱朝镜头的问题。
	var w := 16.0   # 长轴（顺前臂方向）
	var h := 10.0   # 短轴
	_wpoly(holder, PackedVector2Array([
		Vector2(-w * 0.5, -h * 0.3), Vector2(-w * 0.2, -h * 0.5), Vector2(w * 0.5, -h * 0.5),
		Vector2(w * 0.5, h * 0.5), Vector2(-w * 0.2, h * 0.5), Vector2(-w * 0.5, h * 0.3),
	]), material)
	_wpoly(holder, PackedVector2Array([
		Vector2(w * 0.15, -2.5), Vector2(w * 0.45, -2.5),
		Vector2(w * 0.45, 2.5), Vector2(w * 0.15, 2.5),
	]), material.lightened(0.2))

func _build_rod(holder: Node2D, len: float, material: Color, handle: Color) -> void:
	## 兜底：简单棒状（锄/锤/铲等未专绘类型）
	_wquad(holder, 0.0, -1.5, len, 3.0, handle)
	_wquad(holder, len - 5.0, -3.0, 5.0, 6.0, material)