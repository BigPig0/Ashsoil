extends Node3D
class_name FirstPersonViewModel
## 第一人称视角模型（FPS Viewmodel）：复用玩家 GLB 的「手臂 + 服装袖子 + 手套」作为视角内手臂
##
## 与角色本体模型分离的原因：第一人称相机位于角色眼位，直接显示完整本体会看到头部/躯干内部。
## 本方案不用简化圆柱，而是实例化一个 CharacterModel，套用玩家的 appearance 与装备覆盖层，
## 只保留 ArmL/R → ElbowL/R → HandL/R 子树（含袖套/护腕/手套），摆成 FPS 前伸姿态；
## 手臂网格与角色自定义外貌完全一致，武器仍挂到真实手部挂点，沿用握持档案旋转。

const VIEW_LAYER: int = 1 << 6		## 专用渲染层（镜头补光只照这一层，夜晚也能看见）
const REST_ARM_R: Vector3 = Vector3(88.0, 0.0, 16.0)	## 右臂前伸基准角（度，略向外侧展开）
const REST_ARM_L: Vector3 = Vector3(88.0, 0.0, -16.0)	## 左臂前伸基准角（度）
const REST_ELBOW: Vector3 = Vector3(8.0, 0.0, 0.0)	## 肘部微弯
const REST_HAND_R: Vector3 = Vector3(0.0, -25.0, 0.0)	## 右手腕偏转（让武器斜向入画，避免正对镜头只看截面）
const REST_HAND_L: Vector3 = Vector3(0.0, 25.0, 0.0)	## 左手腕偏转（弓面朝向镜头）

var _body: CharacterModel = null	## 复用玩家外观的视角模型（仅手臂可见）
var _appearance: Dictionary = {}
var _equip_visuals: Dictionary = {}
var _weapon_pivot: Node3D = null
var _weapon_id: String = ""
var _weapon_hand: String = "right"
var _two_handed: bool = false	## 双手动作/持弓时两条手臂都显示
var _hand_rot_r: Vector3 = REST_HAND_R	## 当前右手腕基准（随握持档案 idle_rrot）
var _hand_rot_l: Vector3 = REST_HAND_L	## 当前左手腕基准（随握持档案 idle_lrot）
var _rest_arm_r: Vector3 = REST_ARM_R	## 当前右臂基准（持弓时抬高）
var _rest_arm_l: Vector3 = REST_ARM_L	## 当前左臂基准（持弓时抬高）
var _rest_elbow_r: Vector3 = REST_ELBOW
var _rest_elbow_l: Vector3 = REST_ELBOW
var _orb: Node3D = null
var _anim_tween: Tween = null
var _climbing: bool = false
var _climb_time: float = 0.0


func _ready() -> void:
	_build_fill_light()
	_build_body()
	# 外观数据可能晚于视角模型加载（MOD 延迟加载）：重放完外观后再次隐藏非手臂部件
	EventBus.subscribe("mods_loaded", _on_mods_loaded_refresh)


func _exit_tree() -> void:
	EventBus.unsubscribe("mods_loaded", _on_mods_loaded_refresh)


func _on_mods_loaded_refresh(_data = null) -> void:
	call_deferred("_refresh_after_appearance")


func _refresh_after_appearance() -> void:
	if _body == null:
		return
	_apply_fp_pose()
	_hide_non_arm_meshes()
	_apply_arm_visibility()


func _build_fill_light() -> void:
	## 相机补光：只照 VIEW_LAYER（手臂/武器），夜晚也能看清，不影响世界光照
	var light: OmniLight3D = OmniLight3D.new()
	light.name = "ViewFill"
	light.position = Vector3(0.1, 0.1, 0.15)
	light.light_color = Color(1.0, 0.94, 0.85)
	light.light_energy = 0.9
	light.omni_range = 2.2
	light.shadow_enabled = false
	light.light_cull_mask = VIEW_LAYER
	add_child(light)


func _build_body() -> void:
	## 复用玩家模型：开启细节定制 → 只显示手臂链（含该服装的袖子/手套）
	_body = CharacterModel.new()
	_body.name = "FpBody"
	add_child(_body)
	_body.set_customization_enabled(true)
	_apply_fp_pose()
	_hide_non_arm_meshes()
	_apply_arm_visibility()


func set_appearance(appearance_data: Dictionary, equipment_visuals: Dictionary) -> void:
	## 同步角色自定义外观与装备覆盖层（颜色 / 服装款式），再重摆姿态并隐藏非手臂部件
	_appearance = appearance_data.duplicate(true)
	_equip_visuals = equipment_visuals.duplicate(true)
	if _body == null:
		return
	_body.set_appearance_all(_appearance)
	_body.set_equipment_visuals(_equip_visuals)
	_apply_fp_pose()
	_hide_non_arm_meshes()
	_apply_arm_visibility()


func _apply_fp_pose() -> void:
	## 把模型整体下移，使肩膀低于相机；手臂前伸到视野下方中心，形成 FPS 视角姿势
	if _body == null or _body.arm_right == null:
		return
	var shoulder_y: float = _body.arm_right.position.y
	# 视角模型按 0.6 缩小并前移：肩膀落在画面下缘之外，只露出前臂/手/武器
	_body.scale = Vector3.ONE * 0.6
	_body.position = Vector3(0.0, -shoulder_y * 0.6 - 0.16, -0.28)
	_body.arm_right.rotation_degrees = _rest_arm_r
	_body.arm_left.rotation_degrees = _rest_arm_l
	_body.elbow_right.rotation_degrees = _rest_elbow_r
	_body.elbow_left.rotation_degrees = _rest_elbow_l
	_body.hand_right.rotation_degrees = _hand_rot_r
	_body.hand_left.rotation_degrees = _hand_rot_l


func _hide_non_arm_meshes() -> void:
	## 只保留两条手臂子树（上臂/前臂/手 + 袖子/护腕/手套）；其余（头/躯干/腿）隐藏
	if _body == null or _body.arm_right == null:
		return
	for node in _body.find_children("*", "MeshInstance3D", true, false):
		var mesh: MeshInstance3D = node as MeshInstance3D
		var in_arm: bool = _body.arm_right.is_ancestor_of(mesh) or _body.arm_left.is_ancestor_of(mesh)
		if in_arm:
			mesh.layers = VIEW_LAYER
			mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		else:
			mesh.visible = false


func show_item(data: Dictionary, grip: Dictionary) -> void:
	## 手持物品：挂到真实手部挂点（沿用握持档案旋转与抓握高度）
	_clear_weapon()
	_set_orb_visible(false)
	_weapon_hand = str(grip.get("hand", "right"))
	_two_handed = _weapon_hand == "left"		## 持弓（左手）时双手入画
	# 持弓时抬高双臂，让弓身完整入画；其余物品沿用低位前伸姿态
	if _weapon_hand == "left":
		_rest_arm_r = Vector3(108.0, 4.0, 6.0)
		_rest_arm_l = Vector3(112.0, -14.0, -8.0)
		_rest_elbow_r = REST_ELBOW
		_rest_elbow_l = Vector3(18.0, 0.0, 0.0)
	else:
		_rest_arm_r = REST_ARM_R
		_rest_arm_l = REST_ARM_L
		_rest_elbow_r = REST_ELBOW
		_rest_elbow_l = REST_ELBOW
	_apply_fp_pose()
	_apply_arm_visibility()
	var item_id: String = str(data.get("id", ""))
	if item_id.is_empty() or str(data.get("model", "")).is_empty() or _body == null:
		return
	var model: Node3D = PathResolver.load_model_for_data(data)
	if model == null:
		return
	var held_scale: float = float(data.get("held_scale", 1.0))
	if held_scale > 0.0:
		model.scale *= held_scale
	var hand: String = str(grip.get("hand", "right"))
	# 手腕基准沿用握持档案（idle_rrot/idle_lrot），使武器朝向与第三人称一致
	_hand_rot_r = _vec_degrees(grip.get("idle_rrot", REST_HAND_R), REST_HAND_R)
	_hand_rot_l = _vec_degrees(grip.get("idle_lrot", REST_HAND_L), REST_HAND_L)
	_body.hand_right.rotation_degrees = _hand_rot_r
	_body.hand_left.rotation_degrees = _hand_rot_l
	var anchor: Node3D = _body.hand_left if hand == "left" else _body.hand_right
	if anchor == null:
		return
	_weapon_pivot = Node3D.new()
	_weapon_pivot.name = "FpWeapon"
	var pivot_rot: Vector3 = _vec_degrees(grip.get("rotation", [-90.0, 0.0, 0.0]), Vector3(-90, 0, 0))
	var item_id_early: String = str(data.get("id", ""))
	# 弓模型沿前臂方向建模：视角内额外立起 90°，否则只看得到一条细线
	if str(data.get("type", "")) == "bow" and not item_id_early.begins_with("tool.gun."):
		pivot_rot.x += 90.0
	_weapon_pivot.rotation_degrees = pivot_rot
	anchor.add_child(_weapon_pivot)
	model.position = Vector3(0, -float(grip.get("grip_height", 0.22)), 0)
	_weapon_pivot.add_child(model)
	_apply_view_layer(model)
	_weapon_id = item_id
	_weapon_hand = hand


func show_orb(color: Color) -> void:
	## 主动技能：右手常驻元素球（对应第三人称手心血球），挂在真实手部随手臂动作
	_clear_weapon()
	if _orb == null:
		_build_orb()
	_orb.visible = true
	_weapon_hand = "right"
	_two_handed = false
	_apply_arm_visibility()
	for child in _orb.get_children():
		if child is MeshInstance3D and (child as MeshInstance3D).material_override is StandardMaterial3D:
			var mat: StandardMaterial3D = (child as MeshInstance3D).material_override
			mat.albedo_color = Color(color.r, color.g, color.b, mat.albedo_color.a)
			mat.emission = color


func _build_orb() -> void:
	_orb = Node3D.new()
	_orb.name = "FpOrb"
	var anchor: Node3D = _body.hand_right if _body != null else null
	if anchor != null:
		anchor.add_child(_orb)
		_orb.position = Vector3(0.0, 0.02, -0.12)
	else:
		add_child(_orb)
		_orb.position = Vector3(0.18, -0.20, -0.45)
	var glow_mat: StandardMaterial3D = StandardMaterial3D.new()
	glow_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	glow_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glow_mat.albedo_color = Color(1.0, 0.5, 0.1, 0.55)
	glow_mat.emission_enabled = true
	glow_mat.emission = Color(1.0, 0.5, 0.1)
	glow_mat.emission_energy_multiplier = 2.4
	var glow: MeshInstance3D = MeshInstance3D.new()
	var glow_mesh: SphereMesh = SphereMesh.new()
	glow_mesh.radius = 0.055
	glow_mesh.height = 0.11
	glow.mesh = glow_mesh
	glow.material_override = glow_mat
	glow.layers = VIEW_LAYER
	_orb.add_child(glow)
	var core_mat: StandardMaterial3D = StandardMaterial3D.new()
	core_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	core_mat.albedo_color = Color(1.0, 0.95, 0.78, 1.0)
	core_mat.emission_enabled = true
	core_mat.emission = Color(1.0, 0.85, 0.45)
	core_mat.emission_energy_multiplier = 3.0
	var core: MeshInstance3D = MeshInstance3D.new()
	var core_mesh: SphereMesh = SphereMesh.new()
	core_mesh.radius = 0.028
	core_mesh.height = 0.056
	core.mesh = core_mesh
	core.material_override = core_mat
	core.layers = VIEW_LAYER
	_orb.add_child(core)


func play_action(action_id: String) -> void:
	## 第一人称动作：沿用第三人称同一 action_id，映射为视角模型专属手势（与第三人称关键帧区分）
	if _body == null or _body.arm_right == null:
		return
	_reset_pose()
	_two_handed = action_id == "action.slash_2h" or _weapon_hand == "left"
	_apply_arm_visibility()
	var arm: Node3D = _body.arm_left if _weapon_hand == "left" else _body.arm_right
	var elbow: Node3D = _body.elbow_left if _weapon_hand == "left" else _body.elbow_right
	var bx: float = arm.rotation_degrees.x
	var ex: float = elbow.rotation_degrees.x
	match action_id:
		"action.punch":
			# 短促直拳：肘伸直 + 小幅前推
			var tp: Tween = _begin_tween()
			tp.tween_property(arm, "rotation_degrees:x", bx + 6.0, 0.06).set_trans(Tween.TRANS_QUAD)
			tp.parallel().tween_property(elbow, "rotation_degrees:x", ex - 8.0, 0.06)
			tp.tween_property(arm, "rotation_degrees:x", bx, 0.12).set_trans(Tween.TRANS_SINE)
			tp.parallel().tween_property(elbow, "rotation_degrees:x", ex, 0.12).set_trans(Tween.TRANS_SINE)
		"action.slash_1h":
			# 单手斜挥：抬起 → 劈下 → 回位
			var t1: Tween = _begin_tween()
			t1.tween_property(arm, "rotation_degrees:x", bx + 35.0, 0.09).set_trans(Tween.TRANS_QUAD)
			t1.tween_property(arm, "rotation_degrees:x", bx - 18.0, 0.07).set_trans(Tween.TRANS_QUAD)
			t1.parallel().tween_property(elbow, "rotation_degrees:x", ex + 18.0, 0.07)
			t1.tween_property(arm, "rotation_degrees:x", bx, 0.16).set_trans(Tween.TRANS_SINE)
			t1.parallel().tween_property(elbow, "rotation_degrees:x", ex, 0.16)
		"action.slash_2h":
			# 双手重挥：双臂同步大幅劈砍
			var t2: Tween = _begin_tween()
			t2.tween_property(_body.arm_right, "rotation_degrees:x", _rest_arm_r.x + 40.0, 0.11).set_trans(Tween.TRANS_QUAD)
			t2.parallel().tween_property(_body.arm_left, "rotation_degrees:x", _rest_arm_l.x + 35.0, 0.11)
			t2.tween_property(_body.arm_right, "rotation_degrees:x", _rest_arm_r.x - 18.0, 0.07).set_trans(Tween.TRANS_QUAD)
			t2.parallel().tween_property(_body.arm_left, "rotation_degrees:x", _rest_arm_l.x - 18.0, 0.07)
			t2.tween_property(_body.arm_right, "rotation_degrees:x", _rest_arm_r.x, 0.18).set_trans(Tween.TRANS_SINE)
			t2.parallel().tween_property(_body.arm_left, "rotation_degrees:x", _rest_arm_l.x, 0.18)
		"action.chop":
			# 镐/锄/镰/斧：高举过顶再下劈
			var tc: Tween = _begin_tween()
			tc.tween_property(arm, "rotation_degrees:x", bx + 60.0, 0.12).set_trans(Tween.TRANS_QUAD)
			tc.tween_property(arm, "rotation_degrees:x", bx - 22.0, 0.07).set_trans(Tween.TRANS_QUAD)
			tc.parallel().tween_property(elbow, "rotation_degrees:x", ex + 25.0, 0.07)
			tc.tween_property(arm, "rotation_degrees:x", bx, 0.18).set_trans(Tween.TRANS_SINE)
			tc.parallel().tween_property(elbow, "rotation_degrees:x", ex, 0.18)
		"action.spear_thrust":
			# 长枪突刺：后撤蓄力 → 直刺 → 回位
			var tsp: Tween = _begin_tween()
			tsp.tween_property(arm, "rotation_degrees:x", bx + 14.0, 0.10).set_trans(Tween.TRANS_QUAD)
			tsp.parallel().tween_property(elbow, "rotation_degrees:x", ex + 18.0, 0.10)
			tsp.tween_property(arm, "rotation_degrees:x", bx - 26.0, 0.08).set_trans(Tween.TRANS_QUAD)
			tsp.parallel().tween_property(elbow, "rotation_degrees:x", ex - 20.0, 0.08)
			tsp.tween_property(arm, "rotation_degrees:x", bx, 0.22).set_trans(Tween.TRANS_SINE)
			tsp.parallel().tween_property(elbow, "rotation_degrees:x", ex, 0.22)
		"action.bow_draw":
			# 左手持弓保持前伸，右手拉弦后释放回弹
			var tb: Tween = _begin_tween()
			tb.tween_property(_body.elbow_right, "rotation_degrees:x", 100.0, 0.30).set_trans(Tween.TRANS_SINE)
			tb.tween_property(_body.elbow_right, "rotation_degrees:x", _rest_elbow_r.x, 0.06).set_trans(Tween.TRANS_QUAD)
		"action.gun_fire":
			# 枪械后坐：枪口上跳 + 肘部回弹
			var tg: Tween = _begin_tween()
			tg.tween_property(arm, "rotation_degrees:x", bx + 10.0, 0.04).set_trans(Tween.TRANS_QUAD)
			tg.parallel().tween_property(elbow, "rotation_degrees:x", ex + 8.0, 0.04)
			tg.tween_property(arm, "rotation_degrees:x", bx, 0.20).set_trans(Tween.TRANS_SINE)
			tg.parallel().tween_property(elbow, "rotation_degrees:x", ex, 0.20)
		"action.cast_charge":
			# 蓄力：施法手抬到胸前，元素球脉冲
			_pulse_orb()
			var t3: Tween = _begin_tween()
			t3.tween_property(_body.arm_right, "rotation_degrees:x", REST_ARM_R.x + 32.0, 0.16).set_trans(Tween.TRANS_QUAD)
			t3.tween_property(_body.arm_right, "rotation_degrees:x", REST_ARM_R.x, 0.28).set_trans(Tween.TRANS_SINE)
		"action.cast_raise":
			# 上举施法：手抬向画面上方
			_pulse_orb()
			var t4: Tween = _begin_tween()
			t4.tween_property(_body.arm_right, "rotation_degrees:x", REST_ARM_R.x + 75.0, 0.18).set_trans(Tween.TRANS_QUAD)
			t4.tween_property(_body.arm_right, "rotation_degrees:x", REST_ARM_R.x, 0.30).set_trans(Tween.TRANS_SINE)
		"action.cast_ground":
			# 地面施法：手压向画面下方
			_pulse_orb()
			var t5: Tween = _begin_tween()
			t5.tween_property(_body.arm_right, "rotation_degrees:x", REST_ARM_R.x - 55.0, 0.16).set_trans(Tween.TRANS_QUAD)
			t5.tween_property(_body.arm_right, "rotation_degrees:x", REST_ARM_R.x, 0.30).set_trans(Tween.TRANS_SINE)
		"action.eat", "action.drink":
			# 进食/饮用：持物手抬向面部（画面下方中央），稍作停留后放下
			var te: Tween = _begin_tween()
			te.tween_property(arm, "rotation_degrees:x", bx + 42.0, 0.22).set_trans(Tween.TRANS_SINE)
			te.parallel().tween_property(elbow, "rotation_degrees:x", ex + 50.0, 0.22)
			te.tween_interval(0.15)
			te.tween_property(arm, "rotation_degrees:x", bx, 0.20).set_trans(Tween.TRANS_SINE)
			te.parallel().tween_property(elbow, "rotation_degrees:x", ex, 0.20)
		"action.plant":
			# 种植：手向地面下探
			var t6: Tween = _begin_tween()
			t6.tween_property(arm, "rotation_degrees:x", bx - 45.0, 0.20).set_trans(Tween.TRANS_SINE)
			t6.parallel().tween_property(elbow, "rotation_degrees:x", ex + 12.0, 0.20)
			t6.tween_property(arm, "rotation_degrees:x", bx, 0.20).set_trans(Tween.TRANS_SINE)
			t6.parallel().tween_property(elbow, "rotation_degrees:x", ex, 0.20)
		"action.place", "action.use":
			# 放置/通用使用：手向前推出
			var t7: Tween = _begin_tween()
			t7.tween_property(arm, "rotation_degrees:x", bx - 18.0, 0.14).set_trans(Tween.TRANS_QUAD)
			t7.parallel().tween_property(elbow, "rotation_degrees:x", ex - 8.0, 0.14)
			t7.tween_property(arm, "rotation_degrees:x", bx, 0.16).set_trans(Tween.TRANS_SINE)
			t7.parallel().tween_property(elbow, "rotation_degrees:x", ex, 0.16)
		"action.fish_cast":
			# 甩竿：手臂后拉蓄力 → 向前甩出 → 收回持竿
			var tf: Tween = _begin_tween()
			tf.tween_property(arm, "rotation_degrees:x", bx + 26.0, 0.16).set_trans(Tween.TRANS_QUAD)
			tf.parallel().tween_property(elbow, "rotation_degrees:x", ex + 20.0, 0.16)
			tf.tween_property(arm, "rotation_degrees:x", bx - 42.0, 0.12).set_trans(Tween.TRANS_QUAD)
			tf.parallel().tween_property(elbow, "rotation_degrees:x", ex - 12.0, 0.12)
			tf.tween_property(arm, "rotation_degrees:x", bx - 12.0, 0.20).set_trans(Tween.TRANS_SINE)
			tf.parallel().tween_property(elbow, "rotation_degrees:x", ex + 4.0, 0.20)
			tf.tween_property(arm, "rotation_degrees:x", bx, 0.20).set_trans(Tween.TRANS_SINE)
			tf.parallel().tween_property(elbow, "rotation_degrees:x", ex, 0.20)
		"action.fish_reel":
			# 收线：手臂抬起回收 + 轻微抖动
			var tr: Tween = _begin_tween()
			tr.tween_property(arm, "rotation_degrees:x", bx + 18.0, 0.14).set_trans(Tween.TRANS_SINE)
			tr.parallel().tween_property(elbow, "rotation_degrees:x", ex + 30.0, 0.14)
			tr.tween_property(arm, "rotation_degrees:x", bx + 8.0, 0.12).set_trans(Tween.TRANS_QUAD)
			tr.tween_property(arm, "rotation_degrees:x", bx, 0.22).set_trans(Tween.TRANS_SINE)
			tr.parallel().tween_property(elbow, "rotation_degrees:x", ex, 0.22)
		_:
			# 未知动作：轻微前推反馈
			var td: Tween = _begin_tween()
			td.tween_property(arm, "rotation_degrees:x", bx - 10.0, 0.10).set_trans(Tween.TRANS_QUAD)
			td.tween_property(arm, "rotation_degrees:x", bx, 0.14).set_trans(Tween.TRANS_SINE)


func _begin_tween() -> Tween:
	if _anim_tween != null and _anim_tween.is_valid():
		_anim_tween.kill()
	_anim_tween = create_tween()
	return _anim_tween


func _reset_pose() -> void:
	## 每次动作前先把双臂/双肘复位，避免上一次动画被中断后残留姿势
	if _body == null:
		return
	_body.arm_right.rotation_degrees = _rest_arm_r
	_body.arm_left.rotation_degrees = _rest_arm_l
	_body.elbow_right.rotation_degrees = _rest_elbow_r
	_body.elbow_left.rotation_degrees = _rest_elbow_l
	_body.hand_right.rotation_degrees = _hand_rot_r
	_body.hand_left.rotation_degrees = _hand_rot_l


func update_climbing(delta: float, active: bool) -> void:
	## 第一人称攀爬姿态：隐藏手中物，双臂交替向上抓握拉动
	if _body == null:
		return
	if not active:
		if _climbing:
			_climbing = false
			_climb_time = 0.0
			_reset_pose()
			_apply_arm_visibility()
			if _weapon_pivot != null and is_instance_valid(_weapon_pivot):
				_weapon_pivot.visible = true
		return
	_climbing = true
	_climb_time += delta
	if _anim_tween != null and _anim_tween.is_valid():
		_anim_tween.kill()
	_body.arm_right.visible = true
	_body.arm_left.visible = true
	if _weapon_pivot != null and is_instance_valid(_weapon_pivot):
		_weapon_pivot.visible = false
	var step: float = sin(_climb_time * 4.2)
	_body.arm_right.rotation_degrees = Vector3(115.0 + step * 22.0, 0.0, 10.0)
	_body.arm_left.rotation_degrees = Vector3(115.0 - step * 22.0, 0.0, -10.0)
	_body.elbow_right.rotation_degrees = Vector3(25.0 + step * 12.0, 0.0, 0.0)
	_body.elbow_left.rotation_degrees = Vector3(25.0 - step * 12.0, 0.0, 0.0)


func _apply_arm_visibility() -> void:
	## 单手持物只显示持物手（另一条手臂藏起来，避免两只拳头同时挡在画面中央）；双手/持弓时全显示
	if _body == null:
		return
	if _climbing:
		_body.arm_right.visible = true
		_body.arm_left.visible = true
		return
	_body.arm_right.visible = true
	_body.arm_left.visible = _two_handed or _weapon_hand == "left"


func _pulse_orb() -> void:
	if _orb == null:
		return
	var t: Tween = create_tween()
	t.tween_property(_orb, "scale", Vector3.ONE * 1.5, 0.08)
	t.tween_property(_orb, "scale", Vector3.ONE, 0.2).set_trans(Tween.TRANS_SINE)


func _clear_weapon() -> void:
	if _weapon_pivot != null and is_instance_valid(_weapon_pivot):
		_weapon_pivot.queue_free()
	_weapon_pivot = null
	_weapon_id = ""


func _set_orb_visible(shown: bool) -> void:
	if _orb != null:
		_orb.visible = shown


func _apply_view_layer(root: Node3D) -> void:
	for node in root.find_children("*", "MeshInstance3D", true, false):
		var mesh: MeshInstance3D = node as MeshInstance3D
		mesh.layers = VIEW_LAYER
		mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _vec_degrees(value: Variant, fallback: Vector3) -> Vector3:
	if value is Array and (value as Array).size() >= 3:
		var arr: Array = value
		return Vector3(float(arr[0]), float(arr[1]), float(arr[2]))
	return fallback
