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
const ARRIVE_DISTANCE: float = 0.25		# 攻击/采集接近判定距离
const TURN_SPEED: float = 10.0			# 转身速度（rad/s，指数平滑）
## 相机（策划 ⚡.2 V4.0：固定俯视 + 死区滚动 + 方向键微调 + Home 复位；数值可经调试面板调整并存入配置文件）
var cam_distance: float = 9.0				## 相机距离（m），调试面板可调
var cam_base_pitch: float = -0.7854			## 俯视基准角（rotation.x，-π/4 = 45° 俯视）
var cam_pitch_limit: float = 0.2618			## ↑↓ 微调限位（±15°）
const CAM_YAW_SPEED: float = 2.2			## 方向键 yaw 速度（rad/s）
const CAM_PITCH_SPEED: float = 1.2			## 方向键俯仰速度（rad/s）
const CAM_DEADZONE_TOP: float = 0.20		## 死区：屏幕上缘 20%（角色保持 20%~80% 高度带）
const CAM_DEADZONE_BOTTOM: float = 0.20	## 死区：屏幕下缘 20%
const CAM_DEADZONE_LEFT: float = 0.30	## 死区：屏幕左右各 30%
var _cam_yaw: float = 0.0
var _cam_pitch: float = -0.7854			# 初始为基准 45°（_ready 读配置后覆盖）
const BODY_HEIGHT: float = 1.8
const EYE_HEIGHT: float = 1.62

signal view_mode_changed(is_first_person: bool)
signal hp_changed(hp: float, max_hp: float)
signal died
signal inventory_changed

## 战斗（Phase 3）：点击敌人 → 走近自动近战攻击
const ATTACK_RANGE: float = 2.1
const ATTACK_COOLDOWN: float = 0.8
const FIST_DAMAGE: float = 5.0
const PLAYER_MAX_HP: float = 100.0

var is_first_person: bool = false
var input_enabled: bool = true
var creative_mode: bool = false		## 创造模式（§12.4）：无伤害 / 飞行 / 瞬移 / 无限资源
var hp: float = PLAYER_MAX_HP

var _cam_pivot: Node3D = null
var _camera: Camera3D = null
var _cam_anchor: Vector3 = Vector3.ZERO		## 相机死区锚点（地图滚动位置）
var _cam_anchor_ready: bool = false
var _move_target: Vector3 = Vector3.ZERO
var _has_move_target: bool = false
var _model: CharacterModel = null
var _held_right: Node3D = null		## 右手装备模型挂点
var _held_left: Node3D = null		## 左手装备模型挂点
var _held_right_id: String = ""
var _held_left_id: String = ""
var _attack_target: Node3D = null
var _attack_timer: float = 0.0
var _flash_timer: float = 0.0
var _body_material: StandardMaterial3D = null
var combat_system: CombatSystem = null		## 战斗系统（Main3D 注入，走 entity_damaged MOD 钩子）

## 导航（Phase 5 后期）：NavMesh 可用时绕障寻路，否则直线 + 地形滑行兜底
var _nav_agent: NavigationAgent3D = null
var terrain_ref: TerrainWorld = null
var environment_temperature: float = 20.0	## 环境温度（Main3D 每帧注入，§2.5 效果）
var _environment_cfg: Dictionary = {}		## 环境负面效果配置（worldgen.environment.default，懒加载缓存）
var weather_speed_mult: float = 1.0			## 天气移速倍率（Main3D 每帧注入，§2.4）
var weather_shake: float = 0.0				## 天气镜头震动强度（Main3D 每帧注入，§2.4）
var _shake_time: float = 0.0
var _impact_shake: float = 0.0				## 一次性冲击震动强度（Boss 阶段等，随时间衰减）
const IMPACT_SHAKE_DECAY: float = 1.8		## 冲击震动衰减速度（强度/秒）

## 钓鱼（内容体系 §4.3）：选中钓竿点击水面 → 等待咬钩 → 0.8s 窗口内点击起竿
const FISHING_IDLE: int = 0
const FISHING_WAIT: int = 1
const FISHING_HOOKED: int = 2
var _fishing_state: int = FISHING_IDLE
var _fishing_timer: float = 0.0
var _fishing_hook_window: float = 0.8
var _fishing_tool: Dictionary = {}

## 暖茶保暖增益（内容体系 §8.1：保温 5min，寒冷消耗 -50%）
var _warm_tea_timer: float = 0.0
var _warm_tea_duration: float = 0.0		## 本次暖茶总时长（HUD 图标进度展示用）
var _warm_tea_bonus: float = 0.0

## 完整背包（Phase 5 后期：从 2D Character.gd 物品语义移植的纯数据层，100 格 + 快捷栏）
var inv: InventoryData = InventoryData.new()

## 异能施法（Phase 5 后期迁移）：能量池 + 技能冷却 + 增益计时
var energy: float = 100.0
const ENERGY_MAX: float = 100.0
const ENERGY_REGEN: float = 6.0
## 套装效果（内容体系 §6.3：同一套装 4 件全部装备时激活被动，脱任一件即失效）
const SPRINT_DOUBLE_TAP_WINDOW: float = 0.35	## 双击方向判定窗口（秒）
const SPRINT_ACTIONS: Array = ["move_up", "move_down", "move_left", "move_right"]
var is_night: bool = false						## 夜晚标记（Main3D 每帧注入，深渊套装视界用）
var _active_set_buff: Dictionary = {}			## 当前激活的套装 buff 数据（buffs JSON）
var _debuffs: Dictionary = {}					## 当前负面状态 id → 实例（通用容器，供敌人/环境效果接入）
var _sprint_timer: float = 0.0					## 猎手疾跑剩余时间
var _sprint_cooldown: float = 0.0				## 猎手疾跑冷却
var _guard_timer: float = 0.0					## 铁壁：受击后减伤窗口
var _last_direction_taps: Dictionary = {}		## 方向键 → 上次按下时刻（双击检测）
var _set_vision_light: OmniLight3D = null		## 深渊视界微光

var _skill_cooldowns: Dictionary = {}		## skill_id → 剩余冷却
const SHIELD_DURATION: float = 8.0			## 异能护盾持续时间（秒）
const SPEED_BUFF_DURATION: float = 6.0		## 异能加速持续时间（秒）
var _shield_timer: float = 0.0
var _speed_buff_timer: float = 0.0

## 属性（§2.11 创建界面 B2 随机生成，V4.0 移植接入）
var attributes: Dictionary = {"strength": 10, "agility": 10, "speed": 10, "defense": 10, "intelligence": 10, "ability": 10, "charisma": 10, "luck": 10}

## 天赋（§2.18.12 被动天赋移植：attr_boosts/stat_bonus 加成）
var talents: Array = []
var max_hp: float = PLAYER_MAX_HP
var player_armor: float = 0.0

## 装备六槽（§2.19 移植：head/body_top/body_bottom/shoes/left_hand/right_hand → 物品字典）
var equipment: Dictionary = {}

## 状态条（§2.11 移植：饱食/饥渴/体力）
var hunger: float = 100.0
var thirst: float = 100.0
var stamina: float = 100.0

## 复活点（§2.12：复活点建筑可设置；默认出生点）
var respawn_point: Vector3 = Vector3.ZERO

signal equipment_changed
signal status_changed

signal talents_changed

signal notify_toast(text: String)
signal tool_broken(tool_name: String)

signal energy_changed(current: float, max_value: float)
signal hotbar_changed(slot: int)


func _ready() -> void:
	_build_collision()
	_build_camera_rig()
	_build_body_mesh()
	_build_set_vision_light()
	# 玩家与敌人（layer 2）碰撞，与地形（layer 1）碰撞
	collision_layer = 1
	collision_mask = 3


func setup(world: Node3D) -> void:
	## 绑定地形世界：作为区块流式加载的跟随目标（玩家走到哪，加载到哪）
	var terrain: TerrainWorld = world as TerrainWorld
	if terrain != null:
		terrain.set_follow_target(self)
	creative_mode = GameManager.is_creative()


func _build_collision() -> void:
	var shape: CapsuleShape3D = CapsuleShape3D.new()
	shape.radius = 0.3
	shape.height = BODY_HEIGHT
	var col: CollisionShape3D = CollisionShape3D.new()
	col.shape = shape
	col.position = Vector3(0, BODY_HEIGHT * 0.5, 0)
	add_child(col)


func _build_camera_rig() -> void:
	## 相机枢轴 top_level：挂死区锚点（地图滚动位置），视角仅由方向键主动改变（策划 ⚡.2）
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
	## 死区滚动：锚点默认不动；玩家在屏幕上越过死区边缘时锚点跟随；第一人称直接跟随
	## 先应用枢轴变换，保证死区换算使用本帧相机位置（避免重锚定帧用旧相机产生跳变）
	if _cam_pivot == null:
		return
	if not _cam_anchor_ready:
		_cam_anchor = global_position
		_cam_anchor_ready = true
	if is_first_person or _camera == null:
		_cam_anchor = global_position
	_cam_pivot.global_position = _cam_anchor + Vector3(0, 1.5, 0)
	_cam_pivot.rotation = Vector3(_cam_pitch, _cam_yaw, 0.0)
	if is_first_person or _camera == null:
		return
	_apply_camera_deadzone()
	_cam_pivot.global_position = _cam_anchor + Vector3(0, 1.5, 0)
	_cam_pivot.rotation = Vector3(_cam_pitch, _cam_yaw, 0.0)


func _apply_camera_deadzone() -> void:
	## 2D 式死区滚动（屏幕比例定义边界，透视正确）：
	## 用屏幕采样线与地面求交得到"内窗"世界边界——角色保持在屏幕高度 20%~80%、宽度 30%~70% 的带内
	## 越界量直接推锚点（一步收敛，无震荡）
	var ground_y: float = global_position.y
	var vp_size: Vector2 = get_viewport().get_visible_rect().size
	# 屏幕采样线 → 地面交点（水平线定前后界，垂直线定左右界）
	var far_hit: Vector3 = _ground_hit_at_screen(Vector2(vp_size.x * 0.5, vp_size.y * CAM_DEADZONE_TOP))
	var near_hit: Vector3 = _ground_hit_at_screen(Vector2(vp_size.x * 0.5, vp_size.y * (1.0 - CAM_DEADZONE_BOTTOM)))
	var left_hit: Vector3 = _ground_hit_at_screen(Vector2(vp_size.x * CAM_DEADZONE_LEFT, vp_size.y * 0.5))
	var right_hit: Vector3 = _ground_hit_at_screen(Vector2(vp_size.x * (1.0 - CAM_DEADZONE_LEFT), vp_size.y * 0.5))
	if far_hit == Vector3.INF or near_hit == Vector3.INF or left_hit == Vector3.INF or right_hit == Vector3.INF:
		return
	# 相机 yaw 决定前后/左右的世界轴投影（yaw 旋转下沿视线平面采样即得正确轴界）
	var forward: Vector3 = -_camera.global_transform.basis.z
	forward.y = 0.0
	forward = forward.normalized() if forward.length() > 0.01 else Vector3.BACK
	var right_axis: Vector3 = _camera.global_transform.basis.x
	right_axis.y = 0.0
	right_axis = right_axis.normalized() if right_axis.length() > 0.01 else Vector3.RIGHT
	# 前后界：沿 forward 投影
	var far_dist: float = (far_hit - global_position).dot(forward)
	var near_dist: float = (near_hit - global_position).dot(forward)
	var left_dist: float = (left_hit - global_position).dot(right_axis)
	var right_dist: float = (right_hit - global_position).dot(right_axis)
	# 玩家相对锚点在同一轴向的投影 → 越界量 → 锚点位移
	var player_offset: Vector3 = global_position - _cam_anchor
	var player_fwd: float = player_offset.dot(forward)
	var player_right: float = player_offset.dot(right_axis)
	var excess_fwd: float = player_fwd - clampf(player_fwd, minf(far_dist, near_dist), maxf(far_dist, near_dist))
	var excess_right: float = player_right - clampf(player_right, minf(left_dist, right_dist), maxf(left_dist, right_dist))
	if excess_fwd == 0.0 and excess_right == 0.0:
		return
	_cam_anchor += forward * excess_fwd + right_axis * excess_right


func _ground_hit_at_screen(screen_pos: Vector2) -> Vector3:
	## 屏幕点射线与玩家所在地面高度求交；失败返回 INF
	var ground_y: float = global_position.y
	var ray_origin: Vector3 = _camera.project_ray_origin(screen_pos)
	var ray_dir: Vector3 = _camera.project_ray_normal(screen_pos)
	if absf(ray_dir.y) < 0.05:
		return Vector3.INF
	var t: float = (ground_y - ray_origin.y) / ray_dir.y
	if t <= 0.0:
		return Vector3.INF
	return ray_origin + ray_dir * t


func reset_view() -> void:
	## Home 一键复位：yaw 归零、俯角回 45°（策划 ⚡.2）
	_cam_yaw = 0.0
	_cam_pitch = cam_base_pitch
	_update_camera_rig()


func get_camera() -> Camera3D:
	return _camera


func _build_body_mesh() -> void:
	## §2.19 V4.0：模块化 Low-Poly 角色模型（部件组合 + 染色，程序化动画）
	_model = CharacterModel.new()
	_model.name = "CharacterModel"
	add_child(_model)
	_apply_camera_mode()


func get_model() -> CharacterModel:
	return _model


func set_appearance(data: Dictionary) -> void:
	## 设置外观（§2.19 schema，创建界面/存档恢复调用）
	if _model != null:
		_model.set_appearance_all(data)


func get_appearance_snapshot() -> Dictionary:
	## 外观快照（存档）：颜色转数组，JSON 友好
	if _model == null:
		return {}
	return _model.get_appearance_snapshot()


func restore_appearance(data: Dictionary) -> void:
	if _model != null:
		_model.restore_appearance(data)


func import_2d_appearance(data: Dictionary) -> void:
	## 2D 格式外观导入（#RRGGBB 颜色字符串），创建界面/旧存档共用
	if _model != null:
		_model.import_2d_appearance(data)


func _apply_camera_mode() -> void:
	## 第三人称：相机在枢轴后方 CAM_DIST、显示身体；第一人称：相机移到眼位、隐藏身体
	if _camera == null:
		return
	if is_first_person:
		_camera.position = Vector3(0, EYE_HEIGHT - 1.5, 0.0)
		if _model != null:
			_model.visible = false
	else:
		_camera.position = Vector3(0, 0.6, cam_distance)
		if _model != null:
			_model.visible = true


# ---------- 套装效果（内容体系 §6.3） ----------

func _build_set_vision_light() -> void:
	## 深渊套装「深渊视界」：夜间在玩家身上挂一盏极弱紫光，仅扩展自身可见范围
	_set_vision_light = OmniLight3D.new()
	_set_vision_light.name = "SetVisionLight"
	_set_vision_light.position = Vector3(0, 1.5, 0)
	_set_vision_light.light_color = Color(0.62, 0.48, 0.95)
	_set_vision_light.light_energy = 0.35
	_set_vision_light.omni_range = 6.0
	_set_vision_light.shadow_enabled = false
	_set_vision_light.visible = false
	add_child(_set_vision_light)


func _refresh_armor_set() -> void:
	## 统计四部位 set_id：同一 set_id ≥4 件 → 激活对应 armor_set buff；脱任一件即失效
	var counts: Dictionary = {}
	for slot in ["head", "body_top", "body_bottom", "shoes"]:
		var item_v = equipment.get(slot, null)
		if item_v is Dictionary:
			var set_id: String = str((item_v as Dictionary).get("set_id", ""))
			if set_id != "":
				counts[set_id] = int(counts.get(set_id, 0)) + 1
	var next_buff: Dictionary = {}
	for set_id in counts.keys():
		if int(counts[set_id]) < 4:
			continue
		for buff in DataRegistry.get_all("buffs"):
			if not (buff is Dictionary):
				continue
			if str((buff as Dictionary).get("type", "")) == "armor_set" and str((buff as Dictionary).get("set_id", "")) == str(set_id):
				next_buff = (buff as Dictionary).duplicate(true)
				break
		if not next_buff.is_empty():
			break
	var changed: bool = str(next_buff.get("id", "")) != str(_active_set_buff.get("id", ""))
	_active_set_buff = next_buff
	if changed:
		# 套装切换/失效：立即清除旧套装的临时效果（疾跑/铁壁）
		_sprint_timer = 0.0
		_guard_timer = 0.0
		if _active_set_buff.is_empty():
			notify_toast.emit(I18nManager.t("game.set.expired"))
		else:
			notify_toast.emit(I18nManager.t("game.set.active", {
				"name": str(_active_set_buff.get("set_name", I18nManager.t("game.set.fallback"))),
				"desc": str(_active_set_buff.get("description", "")),
			}))
	_apply_set_buff_visuals()


func _apply_set_buff_visuals() -> void:
	if _set_vision_light == null:
		return
	## 夜视来源：深渊套装 + 夜视护目镜（可叠加；无套装时基础微光 4m）
	var acc_vision: float = get_accessory_bonus("night_vision")
	var set_vision: float = 0.0
	if has_armor_set_effect("night_vision"):
		set_vision = float(_active_set_buff.get("radius", 6.0))
	var total_range: float = 0.0
	if set_vision > 0.0:
		total_range = set_vision + acc_vision
	elif acc_vision > 0.0:
		total_range = 4.0 + acc_vision
	if total_range > 0.0:
		_set_vision_light.omni_range = total_range
		_set_vision_light.light_energy = float(_active_set_buff.get("energy", 0.35)) if set_vision > 0.0 else 0.22
	_set_vision_light.visible = total_range > 0.0 and is_night


func _update_armor_set_timers(delta: float) -> void:
	_sprint_timer = maxf(_sprint_timer - delta, 0.0)
	_sprint_cooldown = maxf(_sprint_cooldown - delta, 0.0)
	_guard_timer = maxf(_guard_timer - delta, 0.0)
	if not input_enabled or not has_armor_set_effect("sprint_boost"):
		return
	for action in SPRINT_ACTIONS:
		if Input.is_action_just_pressed(str(action)):
			var now: float = Time.get_ticks_msec() / 1000.0
			var last: float = float(_last_direction_taps.get(action, -100.0))
			if now - last <= SPRINT_DOUBLE_TAP_WINDOW and _sprint_cooldown <= 0.0:
				_activate_sprint_boost()
			_last_direction_taps[action] = now


func _activate_sprint_boost() -> void:
	## 皮甲套装：双击方向触发疾跑（持续时间/冷却/加成均来自 buffs JSON）
	_sprint_timer = float(_active_set_buff.get("duration", 2.0))
	_sprint_cooldown = float(_active_set_buff.get("cooldown", 5.0))
	notify_toast.emit(I18nManager.t("game.set.active_short", {"name": I18nManager.data_display_name(_active_set_buff, "game.set.sprint_fallback")}))


func has_armor_set_effect(effect_name: String) -> bool:
	return not _active_set_buff.is_empty() and str(_active_set_buff.get("effect", "")) == effect_name


func get_armor_set_buff() -> Dictionary:
	return _active_set_buff


func get_active_buffs() -> Array:
	## HUD Buff/Debuff 图标列表（策划 §8.1 左上）：汇总当前生效的增益
	## 返回 [{id, name, short, desc, remaining, duration, color}]；remaining/duration < 0 表示常驻
	var result: Array = []
	if not _active_set_buff.is_empty():
		var set_name: String = I18nManager.data_display_name(_active_set_buff, "game.set.fallback")
		result.append({
			"id": str(_active_set_buff.get("id", "buff.armor_set")),
			"name": set_name,
			"short": set_name.substr(0, 1),
			"desc": str(_active_set_buff.get("description", "")),
			"remaining": -1.0,
			"duration": -1.0,
			"color": Color.from_string(str(_active_set_buff.get("icon_color", "#c8a15a")), Color(0.78, 0.63, 0.35)),
		})
	if _warm_tea_timer > 0.0:
		result.append({
			"id": "buff.warm_tea",
			"name": I18nManager.t("game.buff.warm_tea.name"),
			"short": I18nManager.t("game.buff.warm_tea.short"),
			"desc": I18nManager.t("game.buff.warm_tea.desc", {"value": int(_warm_tea_bonus)}),
			"remaining": _warm_tea_timer,
			"duration": _warm_tea_duration,
			"color": Color(0.95, 0.62, 0.25),
		})
	if _sprint_timer > 0.0 and has_armor_set_effect("sprint_boost"):
		result.append({
			"id": "buff.sprint",
			"name": I18nManager.t("game.buff.sprint.name"),
			"short": I18nManager.t("game.buff.sprint.short"),
			"desc": I18nManager.t("game.buff.sprint.desc", {"value": int(roundf(float(_active_set_buff.get("move_bonus", 0.15)) * 100.0))}),
			"remaining": _sprint_timer,
			"duration": float(_active_set_buff.get("duration", 2.0)),
			"color": Color(0.55, 0.85, 0.35),
		})
	if _guard_timer > 0.0 and has_armor_set_effect("guard"):
		result.append({
			"id": "buff.guard",
			"name": I18nManager.t("game.buff.guard.name"),
			"short": I18nManager.t("game.buff.guard.short"),
			"desc": I18nManager.t("game.buff.guard.desc", {"value": int(roundf(float(_active_set_buff.get("damage_reduction", 0.2)) * 100.0))}),
			"remaining": _guard_timer,
			"duration": float(_active_set_buff.get("duration", 1.0)),
			"color": Color(0.75, 0.75, 0.80),
		})
	if _shield_timer > 0.0:
		result.append({
			"id": "buff.shield",
			"name": I18nManager.t("game.buff.shield.name"),
			"short": I18nManager.t("game.buff.shield.short"),
			"desc": I18nManager.t("game.buff.shield.desc"),
			"remaining": _shield_timer,
			"duration": SHIELD_DURATION,
			"color": Color(0.62, 0.52, 0.90),
		})
	if _speed_buff_timer > 0.0:
		result.append({
			"id": "buff.speed",
			"name": I18nManager.t("game.buff.speed.name"),
			"short": I18nManager.t("game.buff.speed.short"),
			"desc": I18nManager.t("game.buff.speed.desc"),
			"remaining": _speed_buff_timer,
			"duration": SPEED_BUFF_DURATION,
			"color": Color(0.40, 0.85, 0.90),
		})
	for key in _debuffs.keys():
		var inst: Dictionary = (_debuffs[key] as Dictionary).duplicate()
		inst["negative"] = true
		result.append(inst)
	return result


func apply_debuff(buff_id: String, duration: float = -1.0) -> bool:
	## 施加负面状态（通用容器）：数据来自 buffs JSON（type=negative），供敌人 buff_apply/环境效果接入
	## duration ≤ 0 时取数据 duration；不可叠加仅刷新时长，可叠加按 max_stacks 累层
	var data_v = DataRegistry.get_buff(buff_id)
	if not (data_v is Dictionary):
		return false
	var data: Dictionary = data_v
	var total: float = duration
	if total <= 0.0:
		total = float(data.get("duration", 5.0))
	total = maxf(total, 0.1)
	var stacks: int = 1
	var existing_v = _debuffs.get(buff_id, null)
	if existing_v is Dictionary and bool(data.get("stackable", false)):
		stacks = mini(int((existing_v as Dictionary).get("stacks", 1)) + 1, maxi(int(data.get("max_stacks", 1)), 1))
	var effects: Dictionary = {}
	if data.get("effects", null) is Dictionary:
		effects = (data.get("effects") as Dictionary).duplicate(true)
	var name_text: String = I18nManager.data_display_name(data, buff_id)
	var desc: String = I18nManager.data_text(data, "description")
	if desc == "":
		desc = _describe_debuff_effects(effects, float(data.get("tick_interval", 1.0)))
	_debuffs[buff_id] = {
		"id": buff_id,
		"name": name_text,
		"short": name_text.substr(0, 1),
		"desc": desc,
		"remaining": total,
		"duration": total,
		"color": Color.from_string(str(data.get("icon_color", "#d05a4a")), Color(0.82, 0.35, 0.30)),
		"negative": true,
		"stacks": stacks,
		"effects": effects,
		"tick_interval": float(data.get("tick_interval", 1.0)),
		"tick_timer": 0.0,
	}
	return true


func remove_debuff(buff_id: String) -> void:
	_debuffs.erase(buff_id)


func clear_debuffs() -> void:
	_debuffs.clear()


func has_debuff(buff_id: String) -> bool:
	return _debuffs.has(buff_id)


func _describe_debuff_effects(effects: Dictionary, tick: float) -> String:
	## 无 description 时按 effects 生成中文说明（buffs JSON 负向状态 schema）
	var parts: Array[String] = []
	var hp_regen: float = float(effects.get("hp_regen", 0.0))
	if not is_zero_approx(hp_regen):
		parts.append(I18nManager.t("game.buff.effect.hp_regen", {"seconds": "%.0f" % maxf(tick, 0.1), "hp": int(hp_regen)}))
	var speed_mod: float = float(effects.get("speed_mod", 0.0))
	if not is_zero_approx(speed_mod):
		parts.append(I18nManager.t("game.buff.effect.speed", {"value": int(roundf(speed_mod * 100.0))}))
	var damage_mod: float = float(effects.get("damage_mod", 0.0))
	if not is_zero_approx(damage_mod):
		parts.append(I18nManager.t("game.buff.effect.damage", {"value": int(roundf(damage_mod * 100.0))}))
	var defense_mod: float = float(effects.get("defense_mod", 0.0))
	if not is_zero_approx(defense_mod):
		parts.append(I18nManager.t("game.buff.effect.defense", {"value": int(roundf(defense_mod * 100.0))}))
	return I18nManager.t("game.list_separator").join(parts)


func _update_debuffs(delta: float) -> void:
	## 负面状态：计时递减 + 按 tick_interval 结算生命流失，到期移除
	if _debuffs.is_empty():
		return
	for buff_id in _debuffs.keys():
		var inst: Dictionary = _debuffs[buff_id]
		inst["remaining"] = float(inst.get("remaining", 0.0)) - delta
		if float(inst["remaining"]) <= 0.0:
			_debuffs.erase(buff_id)
			continue
		var tick: float = maxf(float(inst.get("tick_interval", 1.0)), 0.05)
		inst["tick_timer"] = float(inst.get("tick_timer", 0.0)) + delta
		while float(inst["tick_timer"]) >= tick:
			inst["tick_timer"] = float(inst["tick_timer"]) - tick
			_apply_debuff_tick(inst)


func _apply_debuff_tick(inst: Dictionary) -> void:
	## 负向状态结算：hp_regen<0 转为生命流失（不受护甲/护盾影响；创造模式免疫）
	if creative_mode or hp <= 0.0:
		return
	var effects_v = inst.get("effects", null)
	if not (effects_v is Dictionary):
		return
	var hp_regen: float = float((effects_v as Dictionary).get("hp_regen", 0.0))
	if hp_regen >= 0.0:
		return
	var loss: float = -hp_regen * maxi(int(inst.get("stacks", 1)), 1)
	hp = maxf(0.0, hp - loss)
	hp_changed.emit(hp, max_hp)
	if hp <= 0.0:
		died.emit()


func get_move_speed_multiplier() -> float:
	## 移动倍率：现有异能加速 ×1.5 + 皮甲套装疾跑 + 负面状态减速 + 配饰移速（迅捷之靴）+ 天气修正（§2.4）
	var multiplier: float = 1.5 if _speed_buff_timer > 0.0 else 1.0
	if _sprint_timer > 0.0:
		multiplier *= 1.0 + float(_active_set_buff.get("move_bonus", 0.15))
	var debuff_speed: float = 0.0
	for inst in _debuffs.values():
		var effects_v = (inst as Dictionary).get("effects", null)
		if effects_v is Dictionary:
			debuff_speed += float((effects_v as Dictionary).get("speed_mod", 0.0)) * maxi(int((inst as Dictionary).get("stacks", 1)), 1)
	multiplier *= clampf(1.0 + debuff_speed, 0.1, 3.0)
	return multiplier * (1.0 + get_accessory_bonus("move_speed")) * weather_speed_mult


func get_pickup_radius() -> float:
	## 拾取范围：基础 2m + 配饰「磁力手套」（内容体系 §7.3）
	return 2.0 + get_accessory_bonus("pickup_radius")


func get_attack_cooldown_multiplier() -> float:
	## 精金套装：采集/攻击冷却 -10%
	if has_armor_set_effect("cooldown_reduction"):
		return 1.0 - clampf(float(_active_set_buff.get("cooldown_reduction", 0.1)), 0.0, 0.9)
	return 1.0


func set_night(night: bool) -> void:
	## Main3D 注入昼夜状态（深渊视界仅夜间生效）
	if is_night == night:
		return
	is_night = night
	_apply_set_buff_visuals()


# ---------- 点击移动 ----------

func move_to(world_pos: Vector3) -> void:
	## 设置移动目标（鼠标点击地面驱动）；y 取地面查询由 Main3D 命中点提供
	if _fishing_state != FISHING_IDLE:
		_fishing_state = FISHING_IDLE
		notify_toast.emit(I18nManager.t("game.fishing.reel_move"))
	_move_target = Vector3(world_pos.x, world_pos.y, world_pos.z)
	_has_move_target = true


func cancel_move() -> void:
	_has_move_target = false


func teleport_to(world_pos: Vector3) -> void:
	## 创造模式瞬移（§12.4）：取消移动并贴地 0.2m
	if not creative_mode:
		return
	cancel_move()
	velocity = Vector3.ZERO
	global_position = Vector3(world_pos.x, world_pos.y + 0.2, world_pos.z)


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
	elif event.is_action_pressed("reset_view"):
		## Home 一键复位视角（策划 ⚡.2）
		reset_view()
	# 快捷栏选择（数字键 1~0，策划 §2.9.1）
	for n in 10:
		if event.is_action_pressed("hotbar_%d" % n):
			inv.hotbar_index = (n + 9) % 10
			hotbar_changed.emit(inv.hotbar_index)


func _process(delta: float) -> void:
	_update_camera_rig()
	_apply_weather_shake(delta)
	## 方向键旋转相机（环绕角色，鼠标不锁定；移动/转身不影响视角）
	if not input_enabled:
		return
	var yaw_input: float = Input.get_action_strength("ui_right") - Input.get_action_strength("ui_left")
	var pitch_input: float = Input.get_action_strength("ui_up") - Input.get_action_strength("ui_down")
	_cam_yaw -= yaw_input * CAM_YAW_SPEED * delta
	_cam_pitch = clampf(_cam_pitch + pitch_input * CAM_PITCH_SPEED * delta, cam_base_pitch - cam_pitch_limit, cam_base_pitch + cam_pitch_limit)
	_update_camera_rig()


func add_camera_shake(strength: float) -> void:
	## 一次性冲击震动（Boss 阶段切换等），与天气震动取最大值，随时间衰减
	_impact_shake = maxf(_impact_shake, strength)


func _apply_weather_shake(delta: float) -> void:
	## 镜头震动：暴风雨持续震动（§2.4.1）+ 一次性冲击震动；无障碍"屏幕震动"关闭时不动
	if _impact_shake > 0.0:
		_impact_shake = maxf(0.0, _impact_shake - IMPACT_SHAKE_DECAY * delta)
	if _camera == null:
		return
	if not AccessibilityManager.is_screenshake_enabled():
		_camera.h_offset = 0.0
		_camera.v_offset = 0.0
		return
	var strength: float = maxf(weather_shake, _impact_shake)
	if strength <= 0.0:
		_camera.h_offset = 0.0
		_camera.v_offset = 0.0
		return
	_shake_time += delta
	var amp: float = strength * 0.06
	_camera.h_offset = sin(_shake_time * 37.0) * amp
	_camera.v_offset = cos(_shake_time * 43.0) * amp


func _physics_process(delta: float) -> void:
	_update_camera_rig()
	if creative_mode:
		# 创造模式飞行：空格上升 / Shift 下降 / 松开悬停（§12.4）
		var fly_speed: float = 6.0
		if Input.is_key_pressed(KEY_SPACE):
			velocity.y = fly_speed
		elif Input.is_key_pressed(KEY_SHIFT):
			velocity.y = -fly_speed
		else:
			velocity.y = move_toward(velocity.y, 0.0, GRAVITY * delta)
	elif not is_on_floor():
		velocity.y -= GRAVITY * delta
	elif input_enabled and Input.is_action_just_pressed("jump") and can_jump():
		velocity.y = JUMP_VELOCITY
		_consume_stamina_jump()
	_handle_combat(delta)
	if not _handle_attack_move(delta):
		_handle_click_move(delta)
	move_and_slide()
	# 世界边界：角色不可走出创建世界时圈定的范围（防界外无地形坠入虚空）
	if terrain_ref != null and terrain_ref.has_bounds():
		var clamped: Vector3 = terrain_ref.clamp_to_bounds(global_position, 0.6)
		if not is_equal_approx(clamped.x, global_position.x) or not is_equal_approx(clamped.z, global_position.z):
			global_position = clamped
			velocity.x = 0.0
			velocity.z = 0.0
	# 虚空安全网：掉出世界（y<-30）回复活点（防加载间隙穿落）
	if global_position.y < -30.0:
		var safe: Vector3 = respawn_point if respawn_point != Vector3.ZERO else global_position
		global_position = Vector3(safe.x, terrain_ref.get_height(safe.x, safe.z) + 1.0 if terrain_ref != null else safe.y + 20.0, safe.z)
		velocity = Vector3.ZERO
	# 能量回复 + 冷却 + 增益计时 + 状态条 + 环境温度伤害
	energy = minf(ENERGY_MAX, energy + ENERGY_REGEN * delta)
	energy_changed.emit(energy, ENERGY_MAX)
	for skill_id in _skill_cooldowns.keys():
		_skill_cooldowns[skill_id] = maxf(float(_skill_cooldowns[skill_id]) - delta, 0.0)
	_shield_timer = maxf(_shield_timer - delta, 0.0)
	_speed_buff_timer = maxf(_speed_buff_timer - delta, 0.0)
	_update_armor_set_timers(delta)
	_update_debuffs(delta)
	_update_status(delta)
	_update_fishing(delta)
	_update_warmth_buff(delta)
	_apply_temperature_damage(delta)
	# 程序化动画（§2.19 V4.0）
	if _model != null:
		_model.animate(delta, Vector2(velocity.x, velocity.z).length(), _attack_timer > 0.25 and _attack_target != null)


func _apply_temperature_damage(delta: float) -> void:
	## 环境温度（§2.5 移植）：保暖值抵消寒冷（1 点 = 1°C）；阈值/掉血速率/负面状态读 worldgen.environment.default
	## 暖茶增益期间寒冷掉血减半（内容体系 §8.1）
	var cfg: Dictionary = _get_environment_cfg()
	var effective_temp: float = environment_temperature + get_warmth_bonus()
	var temp_mult: float = DifficultyManager.get_temperature_mult()
	var debuff_duration: float = float(cfg.get("debuff_duration", 5.0))
	if effective_temp < float(cfg.get("cold_threshold_c", 0.0)):
		var rate: float = float(cfg.get("cold_damage_per_sec", 0.6)) * temp_mult * (0.5 if _warm_tea_timer > 0.0 else 1.0)
		hp = maxf(1.0, hp - delta * rate)
		hp_changed.emit(hp, max_hp)
		_refresh_environment_debuff(str(cfg.get("cold_debuff", "")), debuff_duration)
	elif effective_temp > float(cfg.get("heat_threshold_c", 40.0)):
		var heat_rate: float = float(cfg.get("heat_damage_per_sec", 0.6)) * temp_mult
		hp = maxf(1.0, hp - delta * heat_rate)
		hp_changed.emit(hp, max_hp)
		_refresh_environment_debuff(str(cfg.get("heat_debuff", "")), debuff_duration)


func _get_environment_cfg() -> Dictionary:
	## 环境负面效果配置（数据驱动，MOD 可覆盖 worldgen.environment.default）；缺失时返回空字典走内置回退
	if not _environment_cfg.is_empty():
		return _environment_cfg
	var data_v = DataRegistry.get_data("worldgen", "worldgen.environment.default")
	if data_v is Dictionary and not (data_v as Dictionary).is_empty():
		_environment_cfg = data_v
	return _environment_cfg


func _refresh_environment_debuff(buff_id: String, duration: float) -> void:
	## 环境负面状态：暴露期间保持，离开环境后到时自然消失（剩余过半才刷新，避免每帧重建）
	if buff_id.is_empty():
		return
	if has_debuff(buff_id) and float((_debuffs[buff_id] as Dictionary).get("remaining", 0.0)) > duration * 0.5:
		return
	apply_debuff(buff_id, duration)


func take_damage(amount: float, source: Node = null) -> void:
	## 受击（CombatSystem.deal_damage → entity_damaged MOD 钩子后调用）；护盾减半 + 护甲减伤（≥1）
	## 内容体系 §6.1：受击随机防具部位耐久 -1，归零该件护甲失效（保留可修复）
	if creative_mode:
		return
	if _fishing_state != FISHING_IDLE:
		_fishing_state = FISHING_IDLE
		notify_toast.emit(I18nManager.t("game.fishing.hit_interrupt"))
	var final_amount: float = amount * (0.5 if _shield_timer > 0.0 else 1.0)
	# 铁甲套装「铁壁」：受击后 1s 内的下一次伤害 -20%（触发本次不享受，连续受击刷新窗口）
	if _guard_timer > 0.0 and has_armor_set_effect("guard"):
		final_amount *= 1.0 - clampf(float(_active_set_buff.get("damage_reduction", 0.2)), 0.0, 0.9)
	final_amount = maxf(1.0, final_amount - player_armor)
	hp = maxf(0.0, hp - final_amount)
	EventBus.emit("damage_number", {
		"amount": final_amount,
		"position": global_position + Vector3(0, 1.8, 0),
		"kind": "player",
		"from_player": false,
	})
	# 配饰「荆棘指环」：近战受击反弹伤害（按受击前原始伤害 × 反伤比例）
	var thorn_ratio: float = get_accessory_bonus("thorns")
	if thorn_ratio > 0.0 and source is NPC3D and is_instance_valid(source):
		(source as NPC3D).take_damage(amount * thorn_ratio, self)
	if amount > 0.0:
		_damage_armor_durability()
		if has_armor_set_effect("guard"):
			_guard_timer = float(_active_set_buff.get("duration", 1.0))
	if _model != null:
		_model.play_flash()
	hp_changed.emit(hp, max_hp)
	if hp <= 0.0:
		died.emit()


func revive_at(pos: Vector3) -> void:
	## 复活（Phase 3 简化版：回出生点满血；正式死亡机制 §2.12 于 Phase 4/5 接通）
	hp = max_hp
	global_position = pos
	velocity = Vector3.ZERO
	_attack_target = null
	clear_debuffs()
	cancel_move()
	hp_changed.emit(hp, max_hp)


func set_attack_target(target: Node3D) -> void:
	## 点击敌人/采集物：走向它并自动攻击（点击选中式交互，策划 ⚡.4）
	_attack_target = target
	_has_move_target = false


func clear_target() -> void:
	## 点空地：停止攻击/采集目标（WASD 接管移动）
	_attack_target = null
	_has_move_target = false


func _handle_combat(delta: float) -> void:
	# 攻击目标失效（死亡/被回收）则清除
	if _attack_target != null and not is_instance_valid(_attack_target):
		_attack_target = null
	elif _attack_target != null and _attack_target.has_method("is_dead") and _attack_target.is_dead():
		_attack_target = null


func _handle_attack_move(delta: float) -> bool:
	## 有攻击目标时：走近至攻击距离 → 定身自动攻击（面向目标）
	## 攻击上下文由快捷栏选中工具决定（V4.0 工具系统移植：attack_types/power/durability/弓箭）
	if _attack_target == null:
		return false
	if not input_enabled:
		return true
	var to_target: Vector3 = _attack_target.global_position - global_position
	to_target.y = 0.0
	var dist: float = to_target.length()
	if dist > ATTACK_RANGE:
		var dir: Vector3 = _nav_dir_to(_attack_target.global_position)
		velocity.x = dir.x * WALK_SPEED
		velocity.z = dir.z * WALK_SPEED
		rotation.y = lerp_angle(rotation.y, atan2(-dir.x, -dir.z), minf(TURN_SPEED * delta, 1.0))
	else:
		velocity.x = move_toward(velocity.x, 0, WALK_SPEED * delta * 10.0)
		velocity.z = move_toward(velocity.z, 0, WALK_SPEED * delta * 10.0)
		rotation.y = lerp_angle(rotation.y, atan2(-to_target.x, -to_target.z), minf(TURN_SPEED * delta, 1.0))
		_attack_timer -= delta
		if _attack_timer <= 0.0:
			var ctx: Dictionary = _attack_context(_attack_target)
			if not bool(ctx.get("ok", true)):
				notify_toast.emit(str(ctx.get("reason", "")))
				_attack_target = null
				return true
			_attack_timer = float(ctx.get("cooldown", ATTACK_COOLDOWN)) * get_attack_cooldown_multiplier()
			if _model != null:
				_model.play_attack()
			AudioManager.play_sfx("attack")
			if bool(ctx.get("ranged", false)):
				_fire_player_arrow(_attack_target, ctx)
			elif _attack_target is NPC3D:
				if combat_system != null:
					combat_system.deal_damage(self, _attack_target, int(ctx.get("damage", FIST_DAMAGE)))
				else:
					_attack_target.take_damage(ctx.get("damage", FIST_DAMAGE), self)
				# 配饰「力量护腕」：额外击退（基于 NPC 基础击退 3.5 × 加成）
				var kb_mult: float = get_accessory_bonus("knockback")
				if kb_mult > 0.0 and is_instance_valid(_attack_target):
					var push_dir: Vector3 = _attack_target.global_position - global_position
					push_dir.y = 0.0
					if push_dir.length() > 0.001:
						(_attack_target as NPC3D).velocity += push_dir.normalized() * 3.5 * kb_mult
			elif _attack_target is WorldProp:
				var err: String = (_attack_target as WorldProp).hit_by_tool(ctx.get("attack_types", []), ctx.get("damage", FIST_DAMAGE), self, int(ctx.get("tool_level", 0)))
				if err != "":
					notify_toast.emit(err)
					_attack_target = null
					return true
			elif _attack_target is BuildingProp:
				var err_b: String = (_attack_target as BuildingProp).hit_by_tool(ctx.get("attack_types", []), ctx.get("damage", FIST_DAMAGE), self)
				if err_b != "":
					notify_toast.emit(err_b)
					_attack_target = null
					return true
			elif _attack_target is CampfireProp:
				var err_c: String = (_attack_target as CampfireProp).hit_by_tool(ctx.get("attack_types", []), ctx.get("damage", FIST_DAMAGE), self)
				if err_c != "":
					notify_toast.emit(err_c)
					_attack_target = null
					return true
			_consume_durability()
	return true


func _attack_context(target: Node3D) -> Dictionary:
	## 攻击上下文：从选中工具取 attack_types 条目（V4.0 移植 §2.7 工具系统）
	var tool: Dictionary = get_selected_tool()
	if tool.is_empty():
		# 空手：可采草/灌木（harvest），无法砍树/挖矿/拆建筑
		if target is WorldProp:
			var can_harvest: bool = false
			for interaction in (target as WorldProp).object_data.get("interactions", []):
				if interaction is Dictionary and str((interaction as Dictionary).get("attack_type", "")) == "harvest":
					can_harvest = true
					break
			if not can_harvest:
				return {"ok": false, "reason": I18nManager.t("game.attack.no_tool"), "cooldown": ATTACK_COOLDOWN}
			return {"ok": true, "attack_types": [{"attack_type": "harvest"}], "damage": 2.0, "cooldown": ATTACK_COOLDOWN, "method": "melee"}
		if target is BuildingProp or target is CampfireProp:
			return {"ok": false, "reason": I18nManager.t("game.build.need_pickaxe"), "cooldown": ATTACK_COOLDOWN}
		return {"ok": true, "attack_types": [{"attack_type": "attack"}], "damage": FIST_DAMAGE, "cooldown": ATTACK_COOLDOWN, "method": "melee"}
	var entries: Array = tool.get("attack_types", [])
	# 目标是生物 → 用 attack 条目；目标是物件 → 物件侧按 attack_types 匹配（此处只取方法与冷却）
	var entry: Dictionary = {}
	for e in entries:
		if str((e as Dictionary).get("attack_type", "")) == "attack":
			entry = e
			break
	# 攻击方法：工具字段优先，其次取 attack 条目的 method（弓数据只写了条目 method=arrow）
	var method: String = str(tool.get("attack_method", entry.get("method", "melee")))
	var damage: float = float(entry.get("damage", tool.get("damage", 5)))
	var cooldown: float = float(entry.get("cooldown", 0.8))
	if cooldown <= 0.0:
		cooldown = maxf(1.0 / maxf(float(tool.get("attack_speed", 1.0)), 0.1), 0.2)
	if target is BuildingProp or target is CampfireProp:
		# 建筑拆除：仅镐类工具（mine 条目），远程武器不可拆
		if method == "arrow":
			return {"ok": false, "reason": I18nManager.t("game.build.ranged_no_demolish"), "cooldown": cooldown}
		var can_mine: bool = false
		for e in entries:
			if e is Dictionary and str((e as Dictionary).get("attack_type", "")) == "mine":
				can_mine = true
				break
		if not can_mine:
			return {"ok": false, "reason": I18nManager.t("game.build.need_pickaxe"), "cooldown": cooldown}
		return {"ok": true, "attack_types": entries, "damage": damage + get_accessory_bonus("mining_power"), "cooldown": cooldown, "method": method, "tool_level": int(tool.get("level", 0))}
	if target is WorldProp:
		# 远程武器不能采集物件（对齐 2D：采集需近战工具）
		if method == "arrow":
			return {"ok": false, "reason": I18nManager.t("game.attack.ranged_no_gather"), "cooldown": cooldown}
		return {"ok": true, "attack_types": entries, "damage": damage + get_accessory_bonus("mining_power"), "cooldown": cooldown, "method": method, "tool_level": int(tool.get("level", 0))}
	# 生物目标
	if method == "arrow":
		# 弓：消耗箭矢，远程弹射（鹰眼吊坠提升弓箭伤害）
		if get_item_count("item.arrow") < 1:
			return {"ok": false, "reason": I18nManager.t("game.attack.need_arrow"), "cooldown": cooldown}
		consume_item("item.arrow", 1)
		return {"ok": true, "ranged": true, "damage": damage * (1.0 + get_accessory_bonus("arrow_damage")), "cooldown": cooldown, "method": method, "tool": tool}
	return {"ok": true, "attack_types": entries, "damage": damage, "cooldown": cooldown, "method": method}


func _fire_player_arrow(target: Node3D, ctx: Dictionary) -> void:
	## 弓箭射击：projectiles 数据速度/时长（2D 450px/s → 3D ÷16）
	var tool: Dictionary = ctx.get("tool", {})
	var proj_data: Dictionary = {}
	var proj_result = DataRegistry.get_data("projectiles", str(tool.get("projectile", "")))
	if proj_result is Dictionary:
		proj_data = proj_result
	var arrow: Projectile3D = Projectile3D.new()
	arrow.setup(self, target, float(ctx.get("damage", 8)), float(proj_data.get("speed", 450)) / 16.0, float(proj_data.get("lifetime", 2.0)), Color(1.0, 0.8, 0.0))
	arrow.mesh_shape = "bolt"
	arrow.set_combat_system(combat_system)
	# 出生位置必须在 add_child 之前设置——Projectile3D._ready 依据该位置计算瞄准方向
	arrow.global_position = global_position + Vector3(0, 1.3, 0)
	get_parent().add_child(arrow)


# ---------- 钓鱼（内容体系 §4.3） ----------

func try_fishing_click(world_pos: Vector3) -> bool:
	## 左键点击水面：选中钓竿时接管点击（返回 true 表示已消费）
	## 状态机：IDLE→WAIT（甩竿）→HOOKED（咬钩 0.8s）→IDLE（成功/脱钩）
	var slot: Dictionary = get_hotbar_selected_item()
	var item_id: String = str(slot.get("id", ""))
	if not item_id.begins_with("tool."):
		return false
	var tool_v = DataRegistry.get_data("tools", item_id)
	if not (tool_v is Dictionary) or not (tool_v as Dictionary).has("fishing"):
		return false
	var fishing: Dictionary = (tool_v as Dictionary).get("fishing")
	# 等待/咬钩阶段的点击 = 收竿/起竿（不要求仍在水面）
	if _fishing_state == FISHING_WAIT:
		_fishing_state = FISHING_IDLE
		notify_toast.emit(I18nManager.t("game.fishing.reel"))
		return true
	if _fishing_state == FISHING_HOOKED:
		_catch_fish(fishing)
		return true
	if terrain_ref == null or terrain_ref.get_height(world_pos.x, world_pos.z) >= TerrainWorld.SEA_LEVEL - 0.1:
		return false	# 陆地：不消费点击，交给移动
	_fishing_tool = tool_v
	_fishing_state = FISHING_WAIT
	_fishing_timer = randf_range(float(fishing.get("bite_min", 8.0)), float(fishing.get("bite_max", 16.0)))
	_fishing_hook_window = float(fishing.get("hook_window", 0.8))
	notify_toast.emit(I18nManager.t("game.fishing.cast"))
	return true


func _update_fishing(delta: float) -> void:
	if _fishing_state == FISHING_WAIT:
		_fishing_timer -= delta
		if _fishing_timer <= 0.0:
			_fishing_state = FISHING_HOOKED
			_fishing_timer = _fishing_hook_window
			notify_toast.emit(I18nManager.t("game.fishing.hooked", {"seconds": "%.1f" % _fishing_hook_window}))
	elif _fishing_state == FISHING_HOOKED:
		_fishing_timer -= delta
		if _fishing_timer <= 0.0:
			_fishing_state = FISHING_IDLE
			notify_toast.emit(I18nManager.t("game.fishing.escaped"))


func _catch_fish(fishing: Dictionary) -> void:
	## 按 pool 权重抽鱼；成功扣 1 点钓竿耐久
	var pool: Array = fishing.get("pool", [])
	var total: float = 0.0
	for entry in pool:
		if entry is Dictionary:
			total += float((entry as Dictionary).get("weight", 1.0))
	var picked: String = ""
	var roll: float = randf() * total
	for entry in pool:
		if not (entry is Dictionary):
			continue
		roll -= float((entry as Dictionary).get("weight", 1.0))
		if roll <= 0.0:
			picked = str((entry as Dictionary).get("id", ""))
			break
	if picked.is_empty() and not pool.is_empty() and pool[0] is Dictionary:
		picked = str((pool[0] as Dictionary).get("id", ""))
	if not picked.is_empty():
		add_item(picked, 1)
		var item_v = DataRegistry.get_item(picked)
		var item_name: String = I18nManager.data_display_name(item_v, picked) if item_v is Dictionary else picked
		notify_toast.emit(I18nManager.t("game.fishing.caught", {"name": item_name}))
		_consume_durability()
	_fishing_state = FISHING_IDLE


func _update_warmth_buff(delta: float) -> void:
	## 暖茶保温倒计时
	if _warm_tea_timer <= 0.0:
		return
	_warm_tea_timer = maxf(0.0, _warm_tea_timer - delta)
	if _warm_tea_timer <= 0.0:
		_warm_tea_bonus = 0.0
		notify_toast.emit(I18nManager.t("game.buff.warm_tea_end"))


func _consume_durability() -> void:
	## 工具耐久（§6）：每次挥击 -1，归零损坏移除（耐久存于物品实例；右手装备优先）
	var source_slot: Dictionary = get_hotbar_selected_item()
	var hand: Dictionary = equipment.get("right_hand", {})
	var use_hand: bool = not hand.is_empty() and str(hand.get("id", "")) == str(get_selected_tool().get("id", ""))
	var slot: Dictionary = hand if use_hand else source_slot
	if slot.is_empty():
		return
	var item_id: String = str(slot.get("id", ""))
	if not item_id.begins_with("tool."):
		return
	var data_result = DataRegistry.get_data("tools", item_id)
	if not (data_result is Dictionary):
		return
	var tool_data: Dictionary = data_result
	if not tool_data.has("durability"):
		return
	if not slot.has("durability"):
		slot["durability"] = int(tool_data.get("durability", 100))
	slot["durability"] = int(slot["durability"]) - 1
	inventory_changed.emit()
	if int(slot["durability"]) <= 0:
		var tool_name: String = I18nManager.data_display_name(tool_data, item_id)
		if use_hand:
			equipment["right_hand"] = null
			equipment.erase("right_hand")
		else:
			inv.hotbar[inv.hotbar_index] = null
		_apply_equipment_visuals()
		inventory_changed.emit()
		tool_broken.emit(tool_name)


# ---------- 天赋与属性（§2.11 / §2.18.12 移植） ----------

func learn_talent(talent_data: Dictionary) -> bool:
	## 学习被动天赋：去重 → 记录 → 重算加成
	var talent_id: String = str(talent_data.get("id", ""))
	for t in talents:
		if str((t as Dictionary).get("id", "")) == talent_id:
			return false
	talents.append({"id": talent_id, "seed": int(talent_data.get("seed", 0))})
	_recalc_talent_bonus()
	talents_changed.emit()
	return true


func grant_starter_talents() -> void:
	## 开局随机授予天赋（§2.18.12：创建时随机生成；特殊事件获取留作 MOD 注入点）
	if not talents.is_empty():
		return
	var pool: Array = []
	for t in DataRegistry.get_all("talents"):
		if t is Dictionary and bool(t.get("starter_eligible", false)):
			pool.append(t)
	pool.shuffle()
	for i in mini(2, pool.size()):
		learn_talent(pool[i])
	talents_changed.emit()


func has_talent(talent_id: String) -> bool:
	for t in talents:
		if str((t as Dictionary).get("id", "")) == talent_id:
			return true
	return false


func get_talent_stat_bonus() -> Dictionary:
	## 已装备天赋提供的属性加成（移植 2D Character.get_talent_stat_bonus）：
	## attr_boost 原型按 attr_boosts 列表；旧版 stat_bonus 字段按 {属性ID: 值} 兼容
	var total: Dictionary = {"strength": 0, "agility": 0, "speed": 0, "max_health": 0, "armor": 0, "defense": 0, "intelligence": 0, "ability": 0, "charisma": 0, "luck": 0}
	for t in talents:
		var data_v = DataRegistry.get_talent(str((t as Dictionary).get("id", "")))
		if not (data_v is Dictionary):
			continue
		var data: Dictionary = data_v
		var origin: String = str(data.get("origin", ""))
		if origin == "attr_boost":
			for boost in data.get("attr_boosts", []):
				var attr: String = str((boost as Dictionary).get("attr", ""))
				if total.has(attr):
					total[attr] = int(total[attr]) + int((boost as Dictionary).get("value", 0))
		elif data.has("stat_bonus") and (data["stat_bonus"] is Dictionary):
			for attr in (data["stat_bonus"] as Dictionary).keys():
				if total.has(attr):
					total[attr] = int(total[attr]) + int((data["stat_bonus"] as Dictionary)[attr])
	return total


func _recalc_talent_bonus() -> void:
	## 重算天赋派生：生命上限（护甲由 _recalc_equipment 统一汇总，配饰生命也在此并入）
	_refresh_max_hp()


func get_display_attribute(attr: String) -> int:
	## 显示用属性值 = 基础 + 天赋加成
	var bonus: Dictionary = get_talent_stat_bonus()
	return int(attributes.get(attr, 10)) + int(bonus.get(attr, 0))


func get_save_snapshot() -> Dictionary:
	return inv.get_save_snapshot()


# ---------- 装备六槽（§2.19 移植） ----------

## 物品 type → 装备槽位映射（旧版 type 兼容）
const EQUIP_SLOT_MAP: Dictionary = {
	"helmet": "head", "equipment": "body_top", "chest": "body_top",
	"legs": "body_bottom", "pants": "body_bottom", "boots": "shoes", "shoes": "shoes",
	"sword": "right_hand", "axe": "right_hand", "pickaxe": "right_hand", "bow": "right_hand",
	"shield": "left_hand",
}

## 防具部位（items.armor_slot）→ 装备六槽映射（内容体系 §6.1：head/chest/legs/boots）
const ARMOR_SLOT_MAP: Dictionary = {
	"head": "head", "chest": "body_top", "legs": "body_bottom", "boots": "shoes",
}

## 配饰 5 栏（内容体系 §7.1：5 个通用配饰栏，任意配饰可放入；同名配饰只生效一次）
const ACCESSORY_SLOTS: Array = ["accessory_1", "accessory_2", "accessory_3", "accessory_4", "accessory_5"]

func _slot_for_item(item: Dictionary) -> String:
	var item_type: String = str(item.get("type", ""))
	# 配饰：放入第一个空配饰栏；5 栏全满时替换第 1 栏（旧配饰回背包）
	if item_type == "accessory":
		for slot in ACCESSORY_SLOTS:
			var current = equipment.get(slot, null)
			if not (current is Dictionary) or (current as Dictionary).is_empty():
				return str(slot)
		return str(ACCESSORY_SLOTS[0])
	# 新版防具：type=armor + armor_slot（旧版 helmet/equipment/legs/boots 也带 armor_slot）
	var armor_slot: String = str(item.get("armor_slot", ""))
	if item_type == "armor" or armor_slot != "":
		if ARMOR_SLOT_MAP.has(armor_slot):
			return str(ARMOR_SLOT_MAP[armor_slot])
		if item_type == "armor":
			return ""
	if EQUIP_SLOT_MAP.has(item_type):
		return str(EQUIP_SLOT_MAP[item_type])
	# 武器类目：category tool/weapon 且 id 前缀 tool. → 右手
	if str(item.get("id", "")).begins_with("tool."):
		return "right_hand"
	return ""


func equip_item(item: Dictionary) -> bool:
	## 装备：按 type/armor_slot 定槽，原装备回背包；武器装备后成为攻击上下文
	var slot: String = _slot_for_item(item)
	if slot == "":
		return false
	if not inv.consume_item(str(item.get("id", "")), 1):
		return false
	var equipped: Dictionary = item.duplicate(true)
	_init_item_durability(equipped)
	var previous: Dictionary = equipment.get(slot, {})
	equipment[slot] = equipped
	if not previous.is_empty():
		add_item(str(previous.get("id", "")), 1)
	_recalc_equipment()
	_apply_equipment_visuals()
	equipment_changed.emit()
	return true


func unequip_slot(slot: String) -> bool:
	var item: Dictionary = equipment.get(slot, {})
	if item.is_empty():
		return false
	# 卸下武器时先清攻击上下文引用
	inv.store_item(item, 1)
	equipment[slot] = null
	equipment.erase(slot)
	_recalc_equipment()
	_apply_equipment_visuals()
	equipment_changed.emit()
	return true


func _recalc_equipment() -> void:
	## 装备加成：护甲 = 天赋护甲 + 装备护甲累加（防具耐久归零时护甲失效，保留可修复）
	var bonus: Dictionary = get_talent_stat_bonus()
	var equip_armor: float = 0.0
	for slot in equipment.keys():
		var item: Dictionary = equipment[slot]
		if item.is_empty():
			continue
		if item.has("durability") and int(item.get("durability", 0)) <= 0:
			continue
		equip_armor += float(item.get("armor_value", item.get("armor", 0)))
	player_armor = float(int(bonus.get("armor", 0))) + equip_armor
	_refresh_armor_set()
	_refresh_max_hp()


func _refresh_max_hp() -> void:
	## 生命上限 = 基础 + 天赋 + 配饰（生命护符等），变化时同步当前 HP
	var old_max: float = max_hp
	max_hp = PLAYER_MAX_HP + float(int(get_talent_stat_bonus().get("max_health", 0))) + get_accessory_bonus("max_hp")
	if not is_equal_approx(max_hp, old_max):
		hp = clampf(hp, 0.0, max_hp)
		hp_changed.emit(hp, max_hp)


func get_accessory_bonus(key: String) -> float:
	## 配饰加成统一查询钩子（内容体系 §7.3）：5 栏同名配饰只计一次，MOD 新配饰走同一入口
	var total: float = 0.0
	var seen: Dictionary = {}
	for slot in ACCESSORY_SLOTS:
		var item_v = equipment.get(slot, null)
		if not (item_v is Dictionary):
			continue
		var item: Dictionary = item_v
		var item_id: String = str(item.get("id", ""))
		if item_id == "" or seen.has(item_id):
			continue
		seen[item_id] = true
		var effects = item.get("accessory_effects", null)
		if not (effects is Array):
			var data_v = DataRegistry.get_item(item_id)
			if data_v is Dictionary:
				effects = (data_v as Dictionary).get("accessory_effects", [])
		if effects is Array:
			for effect in effects:
				if effect is Dictionary and str((effect as Dictionary).get("key", "")) == key:
					total += float((effect as Dictionary).get("value", 0))
		else:
			var single = item.get("accessory_effect", {})
			if single is Dictionary and str((single as Dictionary).get("key", "")) == key:
				total += float((single as Dictionary).get("value", 0))
	return total


func _init_item_durability(item: Dictionary) -> void:
	## 装备/防具耐久初始化：旧存档或测试构造的最小字典 → 补全数据默认耐久
	if item.has("durability"):
		return
	var item_id: String = str(item.get("id", ""))
	var data_v = DataRegistry.get_item(item_id)
	if not (data_v is Dictionary) or (data_v as Dictionary).is_empty():
		data_v = DataRegistry.get_data("tools", item_id)
	if not (data_v is Dictionary):
		return
	var data: Dictionary = data_v
	if not data.has("durability") and not data.has("max_durability"):
		return
	item["durability"] = int(data.get("durability", data.get("max_durability", 100)))
	item["max_durability"] = int(data.get("max_durability", data.get("durability", 100)))
	if not item.has("armor_value") and not item.has("armor") and data.has("armor_value"):
		item["armor_value"] = int(data.get("armor_value", 0))


func _damage_armor_durability() -> void:
	## 受击：随机一件有效防具耐久 -1；归零该部位护甲失效（内容体系 §6.1）
	var candidates: Array = []
	for slot in ["head", "body_top", "body_bottom", "shoes"]:
		var item_v = equipment.get(slot, null)
		if item_v is Dictionary:
			var item: Dictionary = item_v
			if item.has("durability") and int(item.get("durability", 0)) > 0:
				candidates.append(slot)
	if candidates.is_empty():
		return
	var slot_pick: String = str(candidates[randi() % candidates.size()])
	var armor_item: Dictionary = equipment[slot_pick]
	armor_item["durability"] = maxi(0, int(armor_item["durability"]) - 1)
	if int(armor_item["durability"]) <= 0:
		notify_toast.emit(I18nManager.t("game.armor.broken", {"name": I18nManager.data_display_name(armor_item, "game.armor.fallback")}))
		_recalc_equipment()
	equipment_changed.emit()


func get_warmth_bonus() -> float:
	## 保暖值合计（内容体系 §6.2：防具 + 配饰暖玉佩；接入温度系统的查询接口）
	var total: float = 0.0
	for slot in ["head", "body_top", "body_bottom", "shoes"]:
		var item_v = equipment.get(slot, null)
		if not (item_v is Dictionary):
			continue
		var item: Dictionary = item_v
		if item.has("durability") and int(item.get("durability", 0)) <= 0:
			continue
		total += float(item.get("warmth", 0))
	if _warm_tea_timer > 0.0:
		total += _warm_tea_bonus
	return total + get_accessory_bonus("warmth")


func get_repair_options() -> Array:
	## 制作面板修复区：装备 + 快捷栏 + 背包中耐久未满的工具/防具（内容体系 §4.4）
	var options: Array = []
	for slot in ["head", "body_top", "body_bottom", "shoes", "left_hand", "right_hand"]:
		var item_v = equipment.get(slot, null)
		if item_v is Dictionary:
			var opt: Dictionary = _build_repair_option(item_v, "equipment", slot, -1)
			if not opt.is_empty():
				options.append(opt)
	for i in inv.hotbar.size():
		if inv.hotbar[i] is Dictionary:
			var opt: Dictionary = _build_repair_option(inv.hotbar[i], "hotbar", "", i)
			if not opt.is_empty():
				options.append(opt)
	for i in inv.inventory.size():
		if inv.inventory[i] is Dictionary:
			var opt: Dictionary = _build_repair_option(inv.inventory[i], "inventory", "", i)
			if not opt.is_empty():
				options.append(opt)
	return options


func _build_repair_option(item: Dictionary, location: String, equip_slot: String, index: int) -> Dictionary:
	var item_id: String = str(item.get("id", ""))
	var is_armor: bool = str(item.get("type", "")) == "armor" or str(item.get("armor_slot", "")) != ""
	if not item_id.begins_with("tool.") and not is_armor:
		return {}
	if not item.has("durability"):
		return {}
	var durability: int = int(item.get("durability", 0))
	var max_dur: int = int(item.get("max_durability", 0))
	if max_dur <= 0 or durability >= max_dur:
		return {}
	var material: String = _repair_material_of(item)
	if material == "":
		return {}
	return {
		"name": I18nManager.data_display_name(item, item_id),
		"item_id": item_id,
		"location": location,
		"equip_slot": equip_slot,
		"index": index,
		"durability": durability,
		"max_durability": max_dur,
		"repair_amount": int(ceili(float(max_dur) * 0.25)),
		"repair_material": material,
		"repair_material_count": 1,
	}


func _repair_material_of(item: Dictionary) -> String:
	## 修复材料：tools/items 数据的 repair_material 字段（同材质锭/纤维/木材）
	var item_id: String = str(item.get("id", ""))
	var data_v = DataRegistry.get_data("tools", item_id)
	if not (data_v is Dictionary) or (data_v as Dictionary).is_empty():
		data_v = DataRegistry.get_item(item_id)
	if data_v is Dictionary:
		return str((data_v as Dictionary).get("repair_material", ""))
	return ""


func repair_item(option: Dictionary) -> bool:
	## 修复：消耗 repair_material×1 → 恢复 25% 耐久（向上取整，上限最大耐久）
	var item: Dictionary = _item_by_repair_option(option)
	if item.is_empty():
		return false
	var max_dur: int = int(item.get("max_durability", 0))
	if max_dur <= 0 or int(item.get("durability", 0)) >= max_dur:
		return false
	var material: String = str(option.get("repair_material", ""))
	var material_count: int = int(option.get("repair_material_count", 1))
	if material == "" or material_count <= 0 or not consume_item(material, material_count):
		return false
	var repair_amount: int = maxi(1, int(option.get("repair_amount", int(ceili(float(max_dur) * 0.25)))))
	item["durability"] = mini(max_dur, int(item.get("durability", 0)) + repair_amount)
	notify_toast.emit(I18nManager.t("game.item.repaired", {
		"name": I18nManager.data_display_name(item, "?"), "current": int(item["durability"]), "max": max_dur,
	}))
	if str(option.get("location", "")) == "equipment":
		_recalc_equipment()
		equipment_changed.emit()
	inventory_changed.emit()
	return true


func _item_by_repair_option(option: Dictionary) -> Dictionary:
	var location: String = str(option.get("location", ""))
	var index: int = int(option.get("index", -1))
	if location == "equipment":
		var equip_v = equipment.get(str(option.get("equip_slot", "")), null)
		return equip_v if equip_v is Dictionary else {}
	if location == "hotbar":
		if index < 0 or index >= inv.hotbar.size():
			return {}
		var hotbar_v = inv.hotbar[index]
		return hotbar_v if hotbar_v is Dictionary else {}
	if location == "inventory":
		if index < 0 or index >= inv.inventory.size():
			return {}
		var inv_v = inv.inventory[index]
		return inv_v if inv_v is Dictionary else {}
	return {}


func _apply_equipment_visuals() -> void:
	## 装备外观：胸甲/腿甲/鞋/盔染色到模型对应部件（Low-Poly 染色方案）
	if _model == null:
		return
	var appearance_delta: Dictionary = {}
	var chest: Dictionary = equipment.get("body_top", {})
	if not chest.is_empty():
		var c: Array = chest.get("color", [])
		if c.size() == 3:
			appearance_delta["upper_color"] = Color(c[0], c[1], c[2])
	var legs: Dictionary = equipment.get("body_bottom", {})
	if not legs.is_empty():
		var c: Array = legs.get("color", [])
		if c.size() == 3:
			appearance_delta["lower_color"] = Color(c[0], c[1], c[2])
	var boots: Dictionary = equipment.get("shoes", {})
	if not boots.is_empty():
		var c: Array = boots.get("color", [])
		if c.size() == 3:
			appearance_delta["shoe_color"] = Color(c[0], c[1], c[2])
	if not appearance_delta.is_empty():
		_model.set_appearance_all(appearance_delta)
	_refresh_held_models()


func _refresh_held_models() -> void:
	## 手持装备模型：右手工具/武器、左手盾牌，挂在 CharacterModel 手部枢轴上
	_refresh_held_slot("right_hand", true)
	_refresh_held_slot("left_hand", false)


func _refresh_held_slot(slot: String, is_right: bool) -> void:
	if _model == null:
		return
	var item_v = equipment.get(slot, {})
	var item: Dictionary = item_v if item_v is Dictionary else {}
	var new_id: String = str(item.get("id", ""))
	var old_id: String = _held_right_id if is_right else _held_left_id
	var old_node: Node3D = _held_right if is_right else _held_left
	if new_id == old_id and (old_node == null or is_instance_valid(old_node)):
		return
	if old_node != null and is_instance_valid(old_node):
		old_node.queue_free()
	if is_right:
		_held_right = null
		_held_right_id = new_id
	else:
		_held_left = null
		_held_left_id = new_id
	if new_id.is_empty():
		return
	var anchor: Node3D = _model.hand_right if is_right else _model.hand_left
	if anchor == null:
		return
	var model: Node3D = PathResolver.load_model_for_data(item)
	if model == null:
		return
	var pivot: Node3D = Node3D.new()
	pivot.name = "HeldItem"
	pivot.rotation_degrees = _held_rotation_for(item, is_right)
	anchor.add_child(pivot)
	model.position = Vector3(0, -_held_grip_height(item), 0)
	pivot.add_child(model)
	if is_right:
		_held_right = pivot
	else:
		_held_left = pivot


func _held_rotation_for(item: Dictionary, is_right: bool) -> Vector3:
	## 持握朝向：工具沿手臂前伸；弓/盾保持竖直
	var item_type: String = str(item.get("type", ""))
	if not is_right:
		return Vector3(0, 0, 0)
	if item_type == "bow":
		return Vector3(0, 0, 0)
	if item_type == "fishing_rod" or item_type == "rod":
		return Vector3(-70, 0, 0)
	return Vector3(-90, 0, 0)


func _held_grip_height(item: Dictionary) -> float:
	## 模型原点在底部，握点高度按类型取近似值
	var item_type: String = str(item.get("type", ""))
	if item_type == "bow":
		return 0.35
	if item_type == "shield":
		return 0.22
	if item_type == "fishing_rod" or item_type == "rod":
		return 0.18
	return 0.22


func get_equipment_snapshot() -> Dictionary:
	var out: Dictionary = {}
	for slot in equipment.keys():
		out[slot] = equipment[slot]
	return out


func restore_equipment(data: Dictionary) -> void:
	equipment = data.duplicate(true)
	_recalc_equipment()
	_apply_equipment_visuals()
	equipment_changed.emit()


# ---------- 状态条（§2.11 移植：饱食/饥渴/体力） ----------

func _update_status(delta: float) -> void:
	## 状态衰减：饱食 -0.5/分 / 饥渴 -0.8/分（现实时间）；归零 → 缓慢掉血
	var before: Vector3 = Vector3(hunger, thirst, stamina)
	hunger = maxf(0.0, hunger - delta * (0.5 / 60.0) * DifficultyManager.get_hunger_drain_mult())
	thirst = maxf(0.0, thirst - delta * (0.8 / 60.0))
	stamina = minf(100.0, stamina + delta * 12.0)		# 体力快速回复
	if hunger <= 0.0 or thirst <= 0.0:
		hp = maxf(1.0, hp - delta * 0.8)		# 饿/渴不掉到死（保留 1 HP，死亡交由战斗）
		hp_changed.emit(hp, max_hp)
	if before != Vector3(hunger, thirst, stamina) or randf() < 0.01:
		status_changed.emit()


func consume_food(item: Dictionary) -> void:
	## 使用食物/消耗品：效果读 item.food（内容体系 §8.1），缺失时回退旧默认 +30/+15/+5
	var food_v = item.get("food", null)
	var food: Dictionary = food_v if food_v is Dictionary else {}
	var hunger_gain: float = float(food.get("hunger", 30.0))
	var thirst_gain: float = float(food.get("thirst", 15.0))
	var hp_gain: float = float(food.get("hp", 5.0))
	var warmth_gain: float = float(item.get("warmth_bonus", 0.0))
	if warmth_gain > 0.0:
		_warm_tea_bonus = warmth_gain
		_warm_tea_duration = float(item.get("warmth_duration", 300.0))
		_warm_tea_timer = _warm_tea_duration
	hunger = minf(100.0, hunger + hunger_gain)
	thirst = minf(100.0, thirst + thirst_gain)
	hp = minf(max_hp, hp + hp_gain)
	hp_changed.emit(hp, max_hp)
	status_changed.emit()
	var food_name: String = I18nManager.data_display_name(item, "game.food")
	var verb: String = I18nManager.t("game.food.use_verb") if str(item.get("type", "")) == "consumable" else I18nManager.t("game.food.eat_verb")
	var parts: Array[String] = []
	if not is_zero_approx(hunger_gain):
		parts.append(I18nManager.t("game.effect.hunger", {"value": int(hunger_gain)}))
	if not is_zero_approx(thirst_gain):
		parts.append(I18nManager.t("game.effect.thirst", {"value": int(thirst_gain)}))
	if not is_zero_approx(hp_gain):
		parts.append(I18nManager.t("game.effect.hp", {"value": int(hp_gain)}))
	notify_toast.emit(I18nManager.t("game.food.consumed", {
		"verb": verb, "name": food_name, "effects": " ".join(parts),
	}))


func can_jump() -> bool:
	return stamina >= 10.0


func _consume_stamina_jump() -> void:
	stamina = maxf(0.0, stamina - 10.0)
	status_changed.emit()


func get_combat_system() -> CombatSystem:
	return combat_system


func set_combat_system(system: CombatSystem) -> void:
	combat_system = system


# ---------- 背包（InventoryData 数据层 + 便捷接口） ----------

func add_item(item_id: String, count: int = 1) -> void:
	## 按 items/tools 数据构建物品字典入包（堆叠语义在 InventoryData）
	var item = DataRegistry.get_item(item_id)
	if not (item is Dictionary) or item.is_empty():
		var tool_result = DataRegistry.get_data("tools", item_id)
		item = tool_result if tool_result is Dictionary else {}
	if not (item is Dictionary) or item.is_empty():
		item = {}
	item = item.duplicate(true)
	if str(item.get("id", "")) != item_id:
		item["id"] = item_id
	if str(item.get("name", "")) == "":
		item["name"] = item_id
	inv.store_item(item, count)


func get_selected_tool() -> Dictionary:
	## 攻击上下文工具来源：右手装备武器优先，其次快捷栏选中工具（§2.19 六槽）
	var hand: Dictionary = equipment.get("right_hand", {})
	if not hand.is_empty():
		var hand_result = DataRegistry.get_data("tools", str(hand.get("id", "")))
		if hand_result is Dictionary and not (hand_result as Dictionary).is_empty():
			return hand_result
		return hand
	var slot: Dictionary = get_hotbar_selected_item()
	if slot.is_empty():
		return {}
	var item_id: String = str(slot.get("id", ""))
	if not item_id.begins_with("tool."):
		return {}
	var data_result = DataRegistry.get_data("tools", item_id)
	return data_result if data_result is Dictionary else {}


func get_selected_tool_slot() -> Dictionary:
	return get_hotbar_selected_item()


func consume_item(item_id: String, count: int = 1) -> bool:
	return inv.consume_item(item_id, count)


func get_item_count(item_id: String) -> int:
	return inv.count_item(item_id)


func has_materials(costs: Array) -> bool:
	for cost in costs:
		if get_item_count(str(cost.get("id", ""))) < int(cost.get("count", 1)):
			return false
	return true


func consume_materials(costs: Array) -> bool:
	if not has_materials(costs):
		return false
	for cost in costs:
		consume_item(str(cost.get("id", "")), int(cost.get("count", 1)))
	return true


func get_hotbar_selected_item() -> Dictionary:
	## 当前快捷栏选中格物品（攻击/交互动作的物品来源，Phase 5 后期接工具/武器）
	if inv.hotbar_index < 0 or inv.hotbar_index >= inv.hotbar.size():
		return {}
	var slot = inv.hotbar[inv.hotbar_index]
	return slot if slot is Dictionary else {}


func is_active_skill_item(item: Dictionary) -> bool:
	## 主动技能物品判定（对齐 2D 语义：category=skill 或 ability.* 前缀且 type=active）
	var category: String = str(item.get("category", ""))
	if category == "skill":
		return true
	return String(item.get("id", "")).begins_with("ability.") and String(item.get("type", "")) == "active"


# ---------- 异能施法（Phase 5 后期迁移，effects 数据驱动分发） ----------

func cast_skill_at(skill_item: Dictionary, target_pos: Vector3, target_node: Node3D = null) -> bool:
	## 施放选中异能：能量/冷却门禁 → 按 effects 分发 → 视觉反馈
	if not is_active_skill_item(skill_item):
		return false
	var skill_id: String = str(skill_item.get("id", ""))
	var cd: float = float(skill_item.get("base_cooldown", 3.0))
	var cost: float = float(skill_item.get("energy_cost", 0))
	if float(_skill_cooldowns.get(skill_id, 0.0)) > 0.0:
		return false
	if energy < cost:
		return false
	energy -= cost
	_skill_cooldowns[skill_id] = cd
	energy_changed.emit(energy, ENERGY_MAX)
	var damage: float = float(skill_item.get("base_damage", 0)) * (1.0 + randf_range(-0.15, 0.15))		# seed ±15%
	var effects: Array = skill_item.get("effects", [])
	if _model != null:
		_model.play_attack()
	var dispatched: bool = _dispatch_skill_effects(skill_item, effects, damage, target_pos, target_node)
	return dispatched


func _dispatch_skill_effects(skill_item: Dictionary, effects: Array, damage: float, target_pos: Vector3, target_node: Node3D) -> bool:
	## effects 原型分发：projectile（有 range 且 aoe≤2 → 弹射物）/ aoe 点爆 / heal / shield / speed / dash
	var base_range: float = float(skill_item.get("base_range", 0))
	var aoe: float = float(skill_item.get("aoe", 0))
	var dmg_type: String = str(skill_item.get("damage_type", "physical"))
	var skill_color: Color = _skill_color(dmg_type)
	var animation: String = str(skill_item.get("animation", ""))
	var dispatched: bool = false
	for effect in effects:
		match String(effect):
			"heal":
				hp = minf(max_hp, hp + max_hp * 0.3)
				hp_changed.emit(hp, max_hp)
				_spawn_skill_ring(global_position, 1.2, Color(0.3, 0.9, 0.4))
				dispatched = true
			"armor", "shield":
				_shield_timer = SHIELD_DURATION
				_spawn_skill_ring(global_position, 1.4, Color(0.7, 0.5, 0.9))
				dispatched = true
			"speed_boost", "haste", "swift":
				_speed_buff_timer = SPEED_BUFF_DURATION
				_spawn_skill_ring(global_position, 1.2, Color(0.4, 0.9, 0.9))
				dispatched = true
			"teleport":
				_teleport_to(target_pos)
				dispatched = true
			_:
				pass
	# 伤害型：专属视觉原型（雷击=落雷 / 地刺=尖刺）→ 通用弹射物 → 点爆
	if damage > 0.0:
		if animation == "lightning_strike":
			_instant_strike(target_pos, target_node, damage, skill_color, "bolt")
			dispatched = true
		elif animation == "earth_spike":
			_instant_strike(target_pos, target_node, damage, skill_color, "spike")
			dispatched = true
		elif base_range > 0.0:
			var proj: Projectile3D = Projectile3D.new()
			proj.point_mode = true
			proj.point_target = target_pos
			proj.aoe = aoe
			proj.mesh_shape = _projectile_shape(animation, dmg_type)
			proj.setup(self, null, damage, 14.0, maxf(base_range / 14.0 + 0.5, 1.0), skill_color)
			proj.set_combat_system(combat_system)
			get_parent().add_child(proj)
			var origin: Vector3 = global_position + Vector3(0, 1.3, 0)
			var aim: Vector3 = target_pos + Vector3(0, 0.6, 0) - origin
			proj.global_position = origin
			proj._direction = aim.normalized()
			dispatched = true
		elif aoe > 0.0:
			_instant_aoe(target_pos, aoe, damage, skill_color)
			dispatched = true
	return dispatched


func _projectile_shape(animation: String, damage_type: String) -> String:
	## 弹体形状原型：冰锥=锥体 / 雷矢=长条 / 其余=球体
	if animation == "ice_spike" or damage_type == "ice":
		return "cone"
	if animation == "lightning_bolt" or damage_type == "lightning":
		return "bolt"
	return "sphere"


func _instant_strike(target_pos: Vector3, target_node: Node3D, damage: float, skill_color: Color, style: String) -> void:
	## 落地打击原型：雷击（垂直光柱） / 地刺（尖刺群），单目标或小范围
	var radius: float = 1.5
	_spawn_skill_ring(target_pos, radius, skill_color)
	if style == "bolt":
		var beam: MeshInstance3D = MeshInstance3D.new()
		var box: BoxMesh = BoxMesh.new()
		box.size = Vector3(0.25, 6.0, 0.25)
		beam.mesh = box
		beam.position = Vector3(0, 3.0, 0)
		var mat: StandardMaterial3D = StandardMaterial3D.new()
		mat.albedo_color = Color(skill_color.r, skill_color.g, skill_color.b, 0.8)
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		beam.material_override = mat
		get_parent().add_child(beam)
		beam.global_position = Vector3(target_pos.x, target_pos.y, target_pos.z)
		var tween: Tween = create_tween()
		tween.tween_property(mat, "albedo_color:a", 0.0, 0.3)
		tween.tween_callback(beam.queue_free)
	else:
		for i in 5:
			var spike: MeshInstance3D = MeshInstance3D.new()
			var cone: CylinderMesh = CylinderMesh.new()
			cone.top_radius = 0.02
			cone.bottom_radius = 0.3
			cone.height = 1.2
			spike.mesh = cone
			var mat2: StandardMaterial3D = StandardMaterial3D.new()
			mat2.albedo_color = Color(skill_color.r, skill_color.g, skill_color.b)
			mat2.roughness = 1.0
			spike.material_override = mat2
			get_parent().add_child(spike)
			var off: Vector3 = Vector3(randf_range(-0.8, 0.8), 0, randf_range(-0.8, 0.8))
			var base_y: float = target_pos.y if terrain_ref == null else terrain_ref.get_height(target_pos.x + off.x, target_pos.z + off.z)
			spike.global_position = Vector3(target_pos.x + off.x, base_y + 0.6, target_pos.z + off.z)
			var tween2: Tween = create_tween()
			tween2.tween_property(spike, "scale", Vector3.ONE, 0.2).from(Vector3.ONE * 0.2)
			tween2.tween_interval(0.4)
			tween2.tween_callback(spike.queue_free)
	# 伤害：点中单体优先，否则小范围
	var cs: CombatSystem = combat_system
	if target_node != null and target_node.has_method("take_damage"):
		if cs != null:
			cs.deal_damage(self, target_node, int(damage))
		else:
			target_node.take_damage(damage, self)
		return
	for node in get_tree().get_nodes_in_group("npc3d"):
		if node is NPC3D and not (node as NPC3D).is_dead():
			if (node as NPC3D).global_position.distance_to(target_pos) <= radius:
				if cs != null:
					cs.deal_damage(self, node, int(damage))
				elif node.has_method("take_damage"):
					node.take_damage(damage, self)


func _instant_aoe(pos: Vector3, radius: float, damage: float, skill_color: Color) -> void:
	## 无弹道 AoE（如冰霜新星/地刺）：范围内全部敌人受击
	_spawn_skill_ring(pos, radius, skill_color)
	var cs: CombatSystem = combat_system
	for node in get_tree().get_nodes_in_group("npc3d"):
		if node is NPC3D and not (node as NPC3D).is_dead():
			if (node as NPC3D).global_position.distance_to(pos) <= radius:
				if cs != null:
					cs.deal_damage(self, node, int(damage))
				elif node.has_method("take_damage"):
					node.take_damage(damage, self)


func _teleport_to(target_pos: Vector3) -> void:
	## 瞬移（spatial 系）：限制 8m 内，落点贴地
	var offset: Vector3 = target_pos - global_position
	offset.y = 0.0
	if offset.length() > 8.0:
		offset = offset.normalized() * 8.0
	var dest: Vector3 = global_position + offset
	if terrain_ref != null:
		dest.y = terrain_ref.get_height(dest.x, dest.z) + 0.2
	_spawn_skill_ring(global_position, 1.0, Color(0.7, 0.4, 0.9))
	global_position = dest
	_spawn_skill_ring(global_position, 1.0, Color(0.7, 0.4, 0.9))


func _spawn_skill_ring(pos: Vector3, radius: float, skill_color: Color) -> void:
	var ring: MeshInstance3D = MeshInstance3D.new()
	var torus: TorusMesh = TorusMesh.new()
	torus.inner_radius = radius * 0.85
	torus.outer_radius = radius
	ring.mesh = torus
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_color = Color(skill_color.r, skill_color.g, skill_color.b, 0.7)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ring.material_override = mat
	get_parent().add_child(ring)
	ring.global_position = Vector3(pos.x, pos.y + 0.1, pos.z)
	var tween: Tween = create_tween()
	tween.tween_property(ring, "scale", Vector3.ONE * 1.7, 0.35)
	tween.parallel().tween_property(mat, "albedo_color:a", 0.0, 0.35)
	tween.tween_callback(ring.queue_free)


func _skill_color(damage_type: String) -> Color:
	match damage_type:
		"fire":
			return Color(1.0, 0.45, 0.1)
		"ice":
			return Color(0.4, 0.75, 1.0)
		"lightning":
			return Color(0.9, 0.85, 0.25)
		"poison":
			return Color(0.4, 0.8, 0.25)
		_:
			return Color(0.7, 0.7, 0.8)


func terrain_ref_world(world: TerrainWorld) -> void:
	terrain_ref = world


func use_navigation(region: NavigationRegion3D) -> void:
	## 绑定导航区域（Main3D 烘焙 NavMesh 后启用绕障）
	if _nav_agent == null:
		_nav_agent = NavigationAgent3D.new()
		_nav_agent.path_desired_distance = 0.6
		_nav_agent.target_desired_distance = 0.6
		_nav_agent.radius = 0.35
		add_child(_nav_agent)


func _nav_dir_to(target: Vector3) -> Vector3:
	## 朝 target 的移动方向：NavMesh 可用走路径，否则直线
	var straight: Vector3 = target - global_position
	straight.y = 0.0
	if straight.length() < 0.01:
		return Vector3.ZERO
	if _nav_agent == null or not _nav_agent.is_target_reachable():
		return straight.normalized()
	_nav_agent.target_position = target
	if _nav_agent.is_navigation_finished():
		return straight.normalized()
	var next: Vector3 = _nav_agent.get_next_path_position()
	var d: Vector3 = next - global_position
	d.y = 0.0
	if d.length() < 0.1:
		return straight.normalized()
	return d.normalized()


func _handle_click_move(delta: float) -> void:
	## WASD 平面移动（策划 ⚡.4：按屏幕方向，相机 yaw 基准）+ 跳跃；空输入减速停止
	var input_dir: Vector2 = Vector2.ZERO
	if input_enabled:
		input_dir = Input.get_vector("move_left", "move_right", "move_up", "move_down")
	var flat_velocity: Vector2 = Vector2.ZERO
	if input_dir != Vector2.ZERO:
		var speed: float = WALK_SPEED * get_move_speed_multiplier()
		var move_basis: Basis = Basis(Vector3.UP, _cam_yaw)
		var direction: Vector3 = (move_basis * Vector3(input_dir.x, 0, input_dir.y)).normalized()
		flat_velocity = Vector2(direction.x, direction.z) * speed
		# 面向移动方向平滑转身
		var target_yaw: float = atan2(-direction.x, -direction.z)
		rotation.y = lerp_angle(rotation.y, target_yaw, minf(TURN_SPEED * delta, 1.0))
	velocity.x = flat_velocity.x
	velocity.z = flat_velocity.y
