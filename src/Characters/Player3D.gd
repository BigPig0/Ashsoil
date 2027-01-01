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
const FP_PITCH_LIMIT: float = 1.45			## 第一人称俯仰限位（约 ±83°）
const FP_MOUSE_SENSITIVITY: float = 0.0026	## 第一人称鼠标视角灵敏度（rad/px）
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
signal fishing_state_changed(state: int)
signal fishing_progress_changed(progress: float)

## 战斗（Phase 3）：点击敌人 → 走近自动近战攻击
const ATTACK_RANGE: float = 2.1
const ATTACK_COOLDOWN: float = 0.8
const FIST_DAMAGE: float = 5.0
const PLAYER_MAX_HP: float = 100.0

var is_first_person: bool = false
var input_enabled: bool = true:
	set(value):
		input_enabled = value
		# UI/暂停打开时即使节点停止 process 也要立即释放鼠标（第一人称捕获中）
		_sync_mouse_mode()
var mouse_facing_enabled: bool = true	## 角色是否始终面朝鼠标（自动化测试可关闭）
var creative_mode: bool = false		## 创造模式（§12.4）：无伤害 / 飞行 / 瞬移 / 无限资源
var hp: float = PLAYER_MAX_HP

var _cam_pivot: Node3D = null
var _camera: Camera3D = null
var _cam_anchor: Vector3 = Vector3.ZERO		## 相机死区锚点（地图滚动位置）
var _cam_anchor_ready: bool = false
var _move_target: Vector3 = Vector3.ZERO
var _has_move_target: bool = false
var _model: CharacterModel = null
var _fp_view: FirstPersonViewModel = null	## 第一人称视角模型（相机下的手臂 + 武器，仅第一人称可见）
var _equip_visual_overrides: Dictionary = {}	## 装备外观覆盖层（同步给第一人称视角模型）
var _held_right: Node3D = null		## 右手装备模型挂点
var _held_left: Node3D = null		## 左手装备模型挂点
var _held_right_id: String = ""
var _held_left_id: String = ""
var _held_right_hand: String = "right"	## 右手槽实际渲染手（弓渲染在左手）
var _held_temp: Node3D = null		## 快捷栏临时手持（食物/种子）
var _held_temp_id: String = ""
var _temp_item_data: Dictionary = {}	## 临时手持物品数据（供动作层待机握姿）
var _action_rig: PlayerActionRig = null	## 玩家动作层（握持 + IK + 动作事件）
var _pending_attack: Dictionary = {}	## 动作事件结算：近战/远程攻击上下文
var _pending_attack_target: Node3D = null
var _pending_attack_ranged: bool = false
var _pending_attack_forward: bool = false	## 朝面前挥击/发射（不再依赖点击目标）
var _pending_cast: Dictionary = {}		## 动作事件结算：异能
var _pending_cast_pos: Vector3 = Vector3.ZERO
var _pending_cast_target: Node3D = null
var _pending_food: Dictionary = {}		## 动作事件结算：进食
var _pending_callback: Callable = Callable()
var _hand_fire: Node3D = null			## 施法手心特效
var _hand_fire_light: OmniLight3D = null
var _hand_fire_time: float = 0.0
var _cast_origin: Vector3 = Vector3.INF	## 施法弹体出手位置（手心）
var _temp_hidden: Array = []			## 临时手持时被隐藏的装备模型
var _attack_target: Node3D = null
var _attack_timer: float = 0.0
var _flash_timer: float = 0.0
var _body_material: StandardMaterial3D = null
var combat_system: CombatSystem = null		## 战斗系统（Main3D 注入，走 entity_damaged MOD 钩子）

## 导航（Phase 5 后期）：NavMesh 可用时绕障寻路，否则直线 + 地形滑行兜底
var _nav_agent: NavigationAgent3D = null
var terrain_ref: TerrainWorld = null
var environment_temperature: float = 20.0	## 环境温度（Main3D 每帧注入，§2.5 效果）
var body_temperature: float = 37.0			## 体温（§2.5 体温模型：由体感温度驱动，中暑/失温按体温判定）
var fire_warmth: float = 0.0				## 附近火源辐射热（Main3D 每 0.5s 注入，°C）
var shelter_ratio: float = 0.0				## 遮蔽（室内）比例 0~1（Main3D 每 0.5s 注入，向舒适温度靠拢）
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
var _fishing_wait_total: float = 0.0		## 本次甩竿总等待时间（进度条分母）
var _fishing_progress: float = 0.0			## 钓鱼进度 0~1（HUD 进度条）
var _fishing_tool: Dictionary = {}
var _fishing_visual: FishingVisual = null	## 鱼漂 + 鱼线表现

## 暖茶保暖增益（内容体系 §8.1：保温 5min，寒冷消耗 -50%）
var _warm_tea_timer: float = 0.0
var _warm_tea_duration: float = 0.0		## 本次暖茶总时长（HUD 图标进度展示用）
var _warm_tea_bonus: float = 0.0

## 食物体温调节临时增益（辣椒升温 / 冰块降温，§2.5 体温模型）
var _body_temp_buff_offset: float = 0.0
var _body_temp_buff_timer: float = 0.0
var _body_temp_buff_duration: float = 0.0

## 完整背包（Phase 5 后期：从 2D Character.gd 物品语义移植的纯数据层，100 格 + 快捷栏）
var inv: InventoryData = InventoryData.new()

## 异能施法（Phase 5 后期迁移）：能量池 + 技能冷却 + 增益计时
var energy: float = 100.0
const ENERGY_MAX: float = 100.0
const ENERGY_REGEN: float = 6.0
## 套装效果（内容体系 §6.3：同一套装 4 件全部装备时激活被动，脱任一件即失效）
const SPRINT_DOUBLE_TAP_WINDOW: float = 0.35	## 双击方向判定窗口（秒）
const SPRINT_ACTIONS: Array = ["move_up", "move_down", "move_left", "move_right"]
var is_swimming: bool = false					## 游泳状态（脚下水深 ≥ swim_depth_m）
var is_on_ice: bool = false						## 站在结冰水面（冰面高度 = 海平面，可行走/跳跃）
var is_crouching: bool = false					## 下蹲状态（Alt 在地面按住）
var _water_depth: float = 0.0					## 脚下水深（海平面 - 地表高度）
var _crouch_blend: float = 0.0					## 下蹲过渡（0 站立 → 1 全蹲）
var _fall_peak_speed: float = 0.0				## 本次滞空的最大下落速度（落地结算摔落伤害 damage_type.falling）
var _was_on_floor: bool = false					## 上一帧是否在地面（落地沿判定）
var _radiation_resist_value: float = 0.0		## 消耗品获得的辐射抗性（0~1，抗辐射药/辐射花茶）
var _radiation_resist_timer: float = 0.0		## 辐射抗性剩余时间（秒）
var _radiation_accum: float = 0.0				## 辐射伤害累计（满 1 点结算一次）
## 通用状态系统（status_attrs 数据驱动：bind 桥接内置字段 / 其余进通用容器；stages 阶段效果）
var _status_cfgs: Dictionary = {}				## status id → 配置（status_attrs 条目，attr.* 除外）
var _generic_statuses: Dictionary = {}			## 无 bind 状态: id → {value, max}
var _status_bind: Dictionary = {}				## status id → 内置字段名（hunger/thirst/…）
var _status_stage_effects: Dictionary = {}		## status id → 当前阶段/常驻/归零 effects 合并
var _status_effect_acc: Dictionary = {}			## status id → {hp_regen/hp_drain/apply_buff 累计器}
var _status_speed_mult: float = 1.0				## 状态效果移动倍率（实时）
var _status_damage_mult: float = 1.0			## 状态效果输出伤害倍率
var _status_cooldown_mult: float = 1.0			## 状态/buff 攻击间隔倍率
var _status_vision_mult: float = 1.0			## 状态/buff 视野倍率
var _status_death_fired: Dictionary = {}		## 已触发满值死亡的 status id（防重复）
var _ambient_scan_timer: float = 0.0			## 环境触发扫描节流（0.5s）
var _ambient_scan_cache: Dictionary = {}		## 环境触发条件缓存（键=trigger 字典 → bool）
var is_night: bool = false						## 夜晚标记（Main3D 每帧注入，深渊套装视界用）
var _active_set_buff: Dictionary = {}			## 当前激活的套装 buff 数据（buffs JSON）
var _debuffs: Dictionary = {}					## 当前负面状态 id → 实例（通用容器，供敌人/环境效果接入）
var _sprint_timer: float = 0.0					## 猎手疾跑剩余时间
var _sprint_cooldown: float = 0.0				## 猎手疾跑冷却
var _guard_timer: float = 0.0					## 铁壁：受击后减伤窗口
var _last_direction_taps: Dictionary = {}		## 方向键 → 上次按下时刻（双击检测）
var _set_vision_light: OmniLight3D = null		## 深渊视界微光

var _skill_cooldowns: Dictionary = {}		## skill_id → 剩余冷却
var _skill_cooldown_totals: Dictionary = {}	## skill_id → 本次冷却总时长（HUD 扇形用）
var _item_cooldowns: Dictionary = {}		## item_id → {"remaining": float, "total": float}（工具/武器 HUD 扇形）
const SHIELD_DURATION: float = 8.0			## 异能护盾持续时间（秒）
const SPEED_BUFF_DURATION: float = 6.0		## 异能加速持续时间（秒）
var _shield_timer: float = 0.0
var _speed_buff_timer: float = 0.0
## 异能技能扩展状态（2027-01-01）：通用增益/被动缓存/持续区域
var _skill_buffs: Dictionary = {}		## 唯一键 → {remaining, duration, params, display_name, color, skill_id}
var _passive_stats: Dictionary = {}		## 已掌握被动技能汇总加成（refresh_skill_passives）

## 异能觉醒与升级状态（AbilitySystem 驱动；随人物存档持久化）
var ability_awakened: bool = false			## 是否已觉醒（成功后终身只能觉醒一次）
var ability_affinity: String = ""			## 已觉醒系别
var ability_level: int = 0					## 异能等级（觉醒后从 1 开始）
var ability_exp: float = 0.0				## 当前等级异能经验
var ability_exp_required: float = 0.0		## 升级所需经验（UI/提示用）
var ability_max_level: int = 0				## 异能等级上限（配置同步）
var ability_skills: Array = []				## 已掌握异能 id 列表
var ability_skill_rolls: Dictionary = {}		## 技能 id → 当前等级随机属性乘数 {damage/range/aoe/cooldown/heal/shield/level}

## 基础天赋（奔跑/游泳/攀爬，创建时随机拥有 + 随机速度/体力消耗倍率）
var basic_talents: Dictionary = {}
var is_running: bool = false					## 奔跑状态（双击 WASD 触发，站立 0.5s 结束）
var is_climbing: bool = false					## 攀爬状态
var _run_idle_timer: float = 0.0
var _run_clock: float = 0.0
var _run_direction_taps: Dictionary = {}
var _climb_collider: Node3D = null
var _climb_surface_normal: Vector3 = Vector3.ZERO
var _climb_top_y: float = 0.0
var _climb_push_timer: float = 0.0
var _climb_jump_lock_timer: float = 0.0	## 蹬墙跳后短暂保留离墙水平冲量（不被移动输入立即覆盖）
var _climb_candidate: Node3D = null
var _climb_candidate_normal: Vector3 = Vector3.ZERO
var _want_move_dir: Vector3 = Vector3.ZERO

## 属性（§2.11 创建界面 B2 随机生成，V4.0 移植接入）
var attributes: Dictionary = {"strength": 10, "agility": 10, "speed": 10, "defense": 10, "intelligence": 10, "ability": 10, "charisma": 10, "luck": 10, "backpack": 60}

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
	_update_fp_view()
	_build_set_vision_light()
	add_to_group("player")		# 供辐射暴露（WorldProp）等环境系统发现玩家
	_init_status_system()		# 通用状态/属性表（status_attrs 数据驱动）
	refresh_inventory_capacity()
	hotbar_changed.connect(_on_hotbar_changed)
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
	# 第一人称视角模型：挂在相机下的独立手臂/武器（不显示角色本体，避免相机穿模）
	_fp_view = FirstPersonViewModel.new()
	_fp_view.name = "FirstPersonView"
	_fp_view.visible = false
	_camera.add_child(_fp_view)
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
		# 第一人称平滑跟随：消除 60Hz 物理步进与地形贴合的微抖动（第三人称由死区滚动吸收）
		var dt: float = clampf(get_process_delta_time(), 0.0, 0.1)
		_cam_anchor = _cam_anchor.lerp(global_position, clampf(45.0 * dt, 0.0, 1.0))
	_cam_pivot.global_position = _cam_anchor + Vector3(0, 1.5 - 0.35 * _crouch_blend, 0)
	_cam_pivot.rotation = Vector3(_cam_pitch, _cam_yaw, 0.0)
	if is_first_person or _camera == null:
		return
	_apply_camera_deadzone()
	_cam_pivot.global_position = _cam_anchor + Vector3(0, 1.5 - 0.35 * _crouch_blend, 0)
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
	## Home 一键复位：第三人称回 45° 俯角；第一人称回正前方（策划 ⚡.2）
	_cam_yaw = 0.0
	_cam_pitch = 0.0 if is_first_person else cam_base_pitch
	_update_camera_rig()


func get_camera() -> Camera3D:
	return _camera


func _build_body_mesh() -> void:
	## §2.19 V4.0：模块化 Low-Poly 角色模型（部件组合 + 染色，程序化动画）
	_model = CharacterModel.new()
	_model.name = "CharacterModel"
	add_child(_model)
	_model.set_customization_enabled(true)
	_action_rig = PlayerActionRig.new()
	_action_rig.name = "PlayerActionRig"
	add_child(_action_rig)
	_action_rig.setup(_model)
	_action_rig.action_event.connect(_on_action_event)
	_action_rig.action_finished.connect(_on_action_finished)
	_apply_camera_mode()


func get_model() -> CharacterModel:
	return _model


func get_equipment_visual_overrides() -> Dictionary:
	## 装备外观覆盖层（供 UI 头像等外部预览复制，不直接改玩家模型）
	return _equip_visual_overrides.duplicate(true)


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
		_cam_pitch = 0.0
		_cam_anchor = global_position
		_cam_anchor_ready = true
		_camera.position = Vector3(0, EYE_HEIGHT - 1.5 - 0.35 * _crouch_blend, 0.0)
		if _model != null:
			_model.visible = false
	else:
		_cam_pitch = cam_base_pitch
		_camera.position = Vector3(0, 0.6, cam_distance)
		if _model != null:
			_model.visible = true
	if _fp_view != null:
		_fp_view.visible = is_first_person
	_sync_mouse_mode()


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
		_set_vision_light.omni_range = total_range * _status_vision_mult
		_set_vision_light.light_energy = float(_active_set_buff.get("energy", 0.35)) if set_vision > 0.0 else 0.22
	_set_vision_light.visible = (total_range > 0.0 or _status_vision_mult < 1.0) and is_night
	if _status_vision_mult < 1.0 and total_range <= 0.0:
		# 视野缩减（感染等 stages.vision_mult）：无夜视光源时也给一圈衰减微光
		_set_vision_light.omni_range = 4.0 * _status_vision_mult
		_set_vision_light.light_energy = 0.18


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
	for key_v in _skill_buffs.keys():
		if str(key_v) in ["armor", "shield_meta"]:
			continue		# 护盾/护甲已有 buff.shield 图标，避免重复
		var b: Dictionary = _skill_buffs[key_v]
		var b_name: String = str(b.get("display_name", key_v))
		result.append({
			"id": "skill." + str(key_v),
			"name": b_name,
			"short": b_name.substr(0, 1),
			"desc": str(b.get("desc", "")),
			"remaining": float(b.get("remaining", 0.0)),
			"duration": float(b.get("duration", 0.0)),
			"color": b.get("color", Color(0.75, 0.65, 0.95)),
		})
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
	if _body_temp_buff_timer > 0.0:
		var heating: bool = _body_temp_buff_offset > 0.0
		result.append({
			"id": "buff.body_temp_food",
			"name": I18nManager.t("game.buff.body_temp.name"),
			"short": I18nManager.t("game.buff.body_temp.short"),
			"desc": I18nManager.t("game.buff.body_temp.desc", {"value": "%+.1f" % _body_temp_buff_offset}),
			"remaining": _body_temp_buff_timer,
			"duration": _body_temp_buff_duration,
			"color": Color(0.92, 0.42, 0.3) if heating else Color(0.4, 0.72, 0.95),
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
	if is_running and has_basic_talent("run"):
		result.append({
			"id": "buff.run",
			"name": I18nManager.t("game.buff.run.name"),
			"short": I18nManager.t("game.buff.run.short"),
			"desc": I18nManager.t("game.buff.run.desc", {"value": "%.2f" % get_basic_talent_speed_mult("run")}),
			"remaining": -1.0,
			"duration": -1.0,
			"color": Color(0.45, 0.92, 0.45),
		})
	for key in _debuffs.keys():
		var inst: Dictionary = (_debuffs[key] as Dictionary).duplicate()
		inst["negative"] = true
		result.append(inst)
	return result


func apply_debuff(buff_id: String, duration: float = -1.0) -> bool:
	## 施加负面状态（通用容器）：数据来自 buffs JSON（type=negative），供敌人 buff_apply/环境效果接入
	## duration ≤ 0 时取数据 duration；不可叠加仅刷新时长，可叠加按 max_stacks 累层
	if has_skill_buff("immune_control"):
		return false
	var data_v = DataRegistry.get_buff(buff_id)
	# get_data 查无返回空 Dictionary：视为未知 buff 拒绝施加
	if not (data_v is Dictionary) or (data_v as Dictionary).is_empty():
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
	var energy_regen: float = float(effects.get("energy_regen", 0.0))
	if not is_zero_approx(energy_regen):
		parts.append(I18nManager.t("game.buff.effect.energy_regen", {"value": int(roundf(energy_regen))}))
	var cooldown_mod: float = float(effects.get("cooldown_mod", 0.0))
	if not is_zero_approx(cooldown_mod):
		parts.append(I18nManager.t("game.buff.effect.cooldown", {"value": int(roundf(cooldown_mod * 100.0))}))
	if bool(effects.get("stealth", false)) or (effects.get("flags", null) is Array and "stealth" in effects["flags"]):
		parts.append(I18nManager.t("game.buff.effect.stealth"))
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
	## 负向状态结算（效果词表：hp_regen 正=回复/负=流失、energy_regen；不受护甲/护盾影响；创造模式免疫）
	if creative_mode:
		return
	var effects_v = inst.get("effects", null)
	if not (effects_v is Dictionary):
		return
	var effects: Dictionary = effects_v
	var stacks := maxi(int(inst.get("stacks", 1)), 1)
	var hp_regen: float = float(effects.get("hp_regen", 0.0))
	if not is_zero_approx(hp_regen):
		var healed: float = hp_regen * stacks
		if healed > 0.0:
			healed *= get_regen_mult()		# 正向回复受状态 regen_mult 影响（如感染 -30%）
		hp = clampf(hp + healed, 0.0, max_hp)
		hp_changed.emit(hp, max_hp)
		if hp <= 0.0:
			died.emit()
	var energy_regen: float = float(effects.get("energy_regen", 0.0))
	if not is_zero_approx(energy_regen):
		energy = clampf(energy + energy_regen * stacks, 0.0, get_max_energy())
		energy_changed.emit(energy, get_max_energy())


# ---------- 基础天赋 / 体力（2026-12-21） ----------

func set_basic_talents(data: Dictionary) -> void:
	## 应用基础天赋（run/swim/climb → {speed_mult, stamina_mult}）；缺失天赋清除对应状态
	basic_talents = data.duplicate(true)
	if not has_basic_talent("run"):
		is_running = false
		_run_idle_timer = 0.0
	if not has_basic_talent("swim"):
		is_swimming = false
	if not has_basic_talent("climb"):
		_stop_climbing()


func has_basic_talent(kind: String) -> bool:
	return BasicTalents.has_talent(basic_talents, kind)


func get_basic_talent_speed_mult(kind: String) -> float:
	return BasicTalents.speed_mult(basic_talents, kind, 1.0)


func get_basic_talent_stamina_mult(kind: String) -> float:
	return BasicTalents.stamina_mult(basic_talents, kind, 1.0)


func _stamina_cfg() -> Dictionary:
	var v = DataRegistry.get_data("worldgen", "worldgen.stamina")
	return v if v is Dictionary else {}


func get_walk_stamina_per_sec() -> float:
	return maxf(float(_stamina_cfg().get("walk_per_sec", 0.5)), 0.0)


func get_stamina_action_cost(key: String, count: int = 1) -> float:
	return maxf(float(_stamina_cfg().get(key, 0.0)) * float(count), 0.0)


func can_afford_stamina(amount: float) -> bool:
	return creative_mode or stamina + 0.0001 >= amount


func can_afford_stamina_action(key: String, count: int = 1) -> bool:
	return can_afford_stamina(get_stamina_action_cost(key, count))


func spend_stamina(amount: float, notify_if_short: bool = true) -> bool:
	if creative_mode or amount <= 0.0:
		return true
	if stamina + 0.0001 < amount:
		if notify_if_short:
			notify_toast.emit(I18nManager.t("game.stamina.insufficient"))
		return false
	stamina = maxf(0.0, stamina - amount)
	status_changed.emit()
	return true


func try_spend_stamina_action(key: String, count: int = 1, notify_if_short: bool = true) -> bool:
	return spend_stamina(get_stamina_action_cost(key, count), notify_if_short)


func get_move_speed_multiplier() -> float:
	## 移动倍率：异能加速 ×1.5 + 技能增益/被动 + 皮甲套装疾跑 + 负面状态 + 属性/状态 + 配饰 + 天气 + 基础天赋模式倍率
	var multiplier: float = 1.5 if _speed_buff_timer > 0.0 else 1.0
	multiplier *= get_skill_buff_product("speed_mult", 1.0)
	multiplier *= 1.0 + float(_passive_stats.get("move_speed_bonus", 0.0))
	if is_night:
		multiplier *= 1.0 + float(_passive_stats.get("night_attr_bonus", 0.0))
	if _sprint_timer > 0.0:
		multiplier *= 1.0 + float(_active_set_buff.get("move_bonus", 0.15))
	var debuff_speed: float = 0.0
	for inst in _debuffs.values():
		var effects_v = (inst as Dictionary).get("effects", null)
		if effects_v is Dictionary:
			debuff_speed += float((effects_v as Dictionary).get("speed_mod", 0.0)) * maxi(int((inst as Dictionary).get("stacks", 1)), 1)
	multiplier *= clampf(1.0 + debuff_speed, 0.1, 3.0)
	# 状态阶段效果（饥饿/口渴/感染等 stages.speed_mult）+ attr 配置的每点移速加成
	multiplier *= _status_speed_mult * _attribute_effect_mult("move_speed_mod")
	var move_cfg: Dictionary = _get_environment_cfg()
	if is_crouching:
		multiplier *= float(move_cfg.get("crouch_speed_mult", 0.5))
	# 基础天赋速度倍率以原始行走为基准：攀爬/游泳/奔跑
	if is_climbing:
		multiplier *= get_basic_talent_speed_mult("climb")
	elif is_swimming:
		multiplier *= get_basic_talent_speed_mult("swim")
	elif is_running and has_basic_talent("run"):
		multiplier *= get_basic_talent_speed_mult("run")
	return multiplier * (1.0 + get_accessory_bonus("move_speed")) * weather_speed_mult


func _read_move_input_world() -> Vector3:
	if not input_enabled:
		return Vector3.ZERO
	var input_dir: Vector2 = Input.get_vector("move_left", "move_right", "move_up", "move_down")
	if input_dir == Vector2.ZERO:
		return Vector3.ZERO
	var move_basis: Basis = Basis(Vector3.UP, _cam_yaw)
	return (move_basis * Vector3(input_dir.x, 0, input_dir.y)).normalized()


func _update_basic_talent_states(delta: float) -> void:
	## 奔跑：双击任意 WASD 进入；之后任意方向移动均为奔跑；站立 0.5s 结束；同时捕获当前输入世界方向
	_run_clock += delta
	_want_move_dir = _read_move_input_world()
	if is_running and (not has_basic_talent("run") or is_swimming or is_climbing or is_crouching):
		is_running = false
		_run_idle_timer = 0.0
	if input_enabled and has_basic_talent("run") and not is_swimming and not is_climbing and not is_crouching:
		var window: float = BasicTalents.get_double_tap_window()
		for action in SPRINT_ACTIONS:
			if Input.is_action_just_pressed(str(action)):
				var last: float = float(_run_direction_taps.get(action, -100.0))
				if _run_clock - last <= window and (creative_mode or stamina > 0.0):
					is_running = true
					_run_idle_timer = 0.0
				_run_direction_taps[action] = _run_clock
	if is_running:
		if _want_move_dir.length_squared() < 0.0001:
			_run_idle_timer += delta
			if _run_idle_timer >= BasicTalents.get_stand_stop_delay():
				is_running = false
				_run_idle_timer = 0.0
		else:
			_run_idle_timer = 0.0
			if not creative_mode and stamina <= 0.0:
				is_running = false


func _swim_depth_m() -> float:
	return maxf(float(_get_environment_cfg().get("swim_depth_m", 0.9)), 0.05)


func _climb_entry() -> Dictionary:
	return BasicTalents.get_entry("climb")


func _climb_trigger_delay() -> float:
	return maxf(float(_climb_entry().get("trigger_delay_sec", 0.2)), 0.0)


func _climb_min_height() -> float:
	return maxf(float(_climb_entry().get("min_height_m", 1.2)), 0.5)


func _is_climbable(node: Node3D) -> bool:
	if node is WorldProp:
		var wp: WorldProp = node as WorldProp
		return wp.kind == WorldProp.Kind.TREE and bool(wp.object_data.get("climbable", false))
	if node is BuildingProp:
		var bp: BuildingProp = node as BuildingProp
		if bp.is_enterable() and bp.is_player_inside_interior():
			return false		# 室内墙不可翻顶逃出（屋顶碰撞封闭）
		return bool(bp.building_data.get("climbable", false)) or bp.is_enterable()
	return false


func _climb_top_y_of(node: Node3D) -> float:
	if node is BuildingProp and (node as BuildingProp).is_enterable():
		return (node as BuildingProp).get_climb_top_y()
	var top: float = node.global_position.y + 0.5
	for child in node.get_children():
		if not (child is CollisionShape3D):
			continue
		var cs: CollisionShape3D = child as CollisionShape3D
		if cs.disabled or cs.shape == null:
			continue
		var half: float = 0.0
		if cs.shape is BoxShape3D:
			half = (cs.shape as BoxShape3D).size.y * 0.5
		elif cs.shape is CylinderShape3D:
			half = (cs.shape as CylinderShape3D).height * 0.5
		elif cs.shape is CapsuleShape3D:
			half = (cs.shape as CapsuleShape3D).height * 0.5
		elif cs.shape is SphereShape3D:
			half = (cs.shape as SphereShape3D).radius
		if half > 0.0:
			top = maxf(top, cs.global_position.y + half)
	return top


func _update_climb_trigger(delta: float) -> void:
	## 攀爬触发：靠近高大树干/墙壁/围栏并持续朝其按方向键行走达到延迟（需攀爬天赋）
	if creative_mode or not has_basic_talent("climb") or is_swimming or is_climbing:
		_climb_push_timer = 0.0
		_climb_candidate = null
		return
	if _want_move_dir.length_squared() < 0.01:
		_climb_push_timer = 0.0
		_climb_candidate = null
		return
	var found: Node3D = null
	var found_normal: Vector3 = Vector3.ZERO
	for i in get_slide_collision_count():
		var col: KinematicCollision3D = get_slide_collision(i)
		var collider = col.get_collider()
		if not (collider is Node3D):
			continue
		var node: Node3D = collider as Node3D
		if not _is_climbable(node):
			continue
		var n: Vector3 = col.get_normal()
		n.y = 0.0
		if n.length_squared() < 0.01:
			continue
		n = n.normalized()
		if _want_move_dir.dot(n) > -0.35:
			continue
		if _climb_top_y_of(node) - global_position.y < _climb_min_height():
			continue
		found = node
		found_normal = n
		break
	if found == null:
		_climb_push_timer = maxf(0.0, _climb_push_timer - delta * 2.0)
		if _climb_push_timer <= 0.0:
			_climb_candidate = null
		return
	if found != _climb_candidate:
		_climb_candidate = found
		_climb_push_timer = 0.0
	_climb_candidate_normal = found_normal
	_climb_push_timer += delta
	if _climb_push_timer >= _climb_trigger_delay():
		_start_climbing(found, found_normal)


func _start_climbing(collider: Node3D, surface_normal: Vector3) -> void:
	if creative_mode or not has_basic_talent("climb") or collider == null or not is_instance_valid(collider):
		return
	is_climbing = true
	is_running = false
	_run_idle_timer = 0.0
	_climb_collider = collider
	_climb_surface_normal = surface_normal.normalized()
	_climb_top_y = _climb_top_y_of(collider)
	_attack_target = null
	cancel_fishing("game.fishing.cancel_move")
	rotation.y = atan2(_climb_surface_normal.x, _climb_surface_normal.z)
	velocity = Vector3.ZERO
	_climb_push_timer = 0.0
	_climb_candidate = null


func _stop_climbing() -> void:
	is_climbing = false
	_climb_collider = null
	_climb_surface_normal = Vector3.ZERO
	_climb_top_y = 0.0
	_climb_push_timer = 0.0
	_climb_candidate = null


func _update_climb_velocity() -> void:
	## 攀爬移动：W/S（move_up/move_down）向上/向下；Alt=松开往下掉；空格=蹬墙远跳（W 斜上跳/S 斜下跳）
	if not is_climbing:
		return
	if not has_basic_talent("climb") or _climb_collider == null or not is_instance_valid(_climb_collider):
		_stop_climbing()
		return
	var entry: Dictionary = _climb_entry()
	if input_enabled and Input.is_action_just_pressed("jump"):
		var axis: float = Input.get_action_strength("move_up") - Input.get_action_strength("move_down")
		var up_speed: float = float(entry.get("jump_up_speed", JUMP_VELOCITY * 0.8))
		if axis > 0.1:
			up_speed = float(entry.get("jump_up_diag_speed", JUMP_VELOCITY * 0.95))
		elif axis < -0.1:
			up_speed = float(entry.get("jump_down_diag_speed", -GRAVITY * 0.15))
		var away_dir: Vector3 = Vector3(_climb_surface_normal.x, 0.0, _climb_surface_normal.z)
		if away_dir.length_squared() > 0.0001:
			away_dir = away_dir.normalized()
		var away_speed: float = float(entry.get("jump_away_speed", 5.2))
		_climb_jump_lock_timer = float(entry.get("jump_lock_sec", 0.28))
		_stop_climbing()
		velocity = away_dir * away_speed + Vector3.UP * up_speed
		return
	var release_held: bool = Input.is_action_pressed("descend") or Input.is_key_pressed(KEY_ALT)
	if input_enabled and release_held:
		var push_dir: Vector3 = Vector3(_climb_surface_normal.x, 0.0, _climb_surface_normal.z)
		_stop_climbing()
		velocity = push_dir * float(entry.get("release_push", 0.5)) + Vector3(0.0, -0.2, 0.0)
		return
	var climb_axis: float = 0.0
	if input_enabled:
		climb_axis = Input.get_action_strength("move_up") - Input.get_action_strength("move_down")
	var climb_speed: float = WALK_SPEED * get_move_speed_multiplier()
	velocity = Vector3(-_climb_surface_normal.x, 0.0, -_climb_surface_normal.z) * 0.15
	if climb_axis > 0.1:
		velocity.y = climb_speed
		if _climb_top_y > 0.0 and global_position.y >= _climb_top_y - 0.25:
			_climb_exit_to_top()
			return
	elif climb_axis < -0.1:
		velocity.y = -climb_speed
	else:
		velocity.y = 0.0


func _climb_exit_to_top() -> void:
	## 到达墙顶：可进入建筑翻上屋顶斜面；普通墙体/树干仍落到顶部
	var collider: Node3D = _climb_collider
	var normal: Vector3 = _climb_surface_normal
	var top_y: float = _climb_top_y
	var toward: Vector3 = Vector3(-normal.x, 0.0, -normal.z)
	if toward.length_squared() > 0.0001:
		toward = toward.normalized()
	var on_roof: bool = collider != null and collider is BuildingProp and (collider as BuildingProp).is_enterable() and collider.has_method("get_roof_surface_y_at")
	var step: float = 0.65 if on_roof else 0.55
	_stop_climbing()
	var next_pos: Vector3 = global_position + toward * step
	if on_roof:
		next_pos.y = float(collider.call("get_roof_surface_y_at", next_pos)) + 0.04
	else:
		next_pos.y = top_y + 0.05
	global_position = next_pos
	velocity = Vector3.ZERO
	_fall_peak_speed = 0.0


func get_pickup_radius() -> float:
	## 拾取范围：基础 2m + 配饰「磁力手套」（内容体系 §7.3）
	return 2.0 + get_accessory_bonus("pickup_radius")


func get_attack_cooldown_multiplier() -> float:
	## 精金套装：采集/攻击冷却 -10%；技能攻速增益（急速）叠加
	var mult: float = 1.0
	if has_armor_set_effect("cooldown_reduction"):
		mult *= 1.0 - clampf(float(_active_set_buff.get("cooldown_reduction", 0.1)), 0.0, 0.9)
	mult /= maxf(get_skill_buff_product("attack_speed_mult", 1.0), 0.1)
	return mult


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
		cancel_fishing("game.fishing.reel_move")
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
	elif is_first_person and event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		## 第一人称：鼠标移动直接旋转视角（射击游戏手感），靶心固定在屏幕中心
		var motion: InputEventMouseMotion = event
		_cam_yaw -= motion.relative.x * FP_MOUSE_SENSITIVITY
		_cam_pitch = clampf(_cam_pitch - motion.relative.y * FP_MOUSE_SENSITIVITY, -FP_PITCH_LIMIT, FP_PITCH_LIMIT)
		_update_camera_rig()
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
	_sync_mouse_mode()
	_apply_weather_shake(delta)
	## 方向键旋转相机（第三人称环绕 / 第一人称同向微调）；第一人称俯仰限位放大到 ±83°
	if not input_enabled:
		return
	var yaw_input: float = Input.get_action_strength("ui_right") - Input.get_action_strength("ui_left")
	var pitch_input: float = Input.get_action_strength("ui_up") - Input.get_action_strength("ui_down")
	_cam_yaw -= yaw_input * CAM_YAW_SPEED * delta
	var pitch_base: float = 0.0 if is_first_person else cam_base_pitch
	var pitch_limit: float = FP_PITCH_LIMIT if is_first_person else cam_pitch_limit
	_cam_pitch = clampf(_cam_pitch + pitch_input * CAM_PITCH_SPEED * delta, pitch_base - pitch_limit, pitch_base + pitch_limit)
	_update_camera_rig()


func _sync_mouse_mode() -> void:
	## 第一人称捕获鼠标（鼠标移动=视角）；切回第三人称/打开 UI 时释放
	var want_capture: bool = is_first_person and input_enabled
	if want_capture:
		if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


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
	# 攻击冷却统一每帧递减（朝前攻击没有 _attack_target，不能只在追击分支里扣）
	_attack_timer = maxf(0.0, _attack_timer - delta)
	_climb_jump_lock_timer = maxf(0.0, _climb_jump_lock_timer - delta)
	if is_first_person:
		rotation.y = _cam_yaw
	elif input_enabled and _attack_target == null and mouse_facing_enabled \
			and _fishing_state == FISHING_IDLE:
		_face_mouse()
	_update_water_and_crouch(delta)
	_update_basic_talent_states(delta)
	if _fishing_state != FISHING_IDLE and input_enabled:
		# 钓鱼中任何移动/跳跃输入都视为中断（甩竿动作锁定期间也要检测）
		if Input.get_vector("move_left", "move_right", "move_up", "move_down") != Vector2.ZERO \
				or Input.is_action_just_pressed("jump"):
			cancel_fishing("game.fishing.cancel_move")
	var ascend_held: bool = Input.is_action_pressed("jump") or Input.is_key_pressed(KEY_SPACE)
	var descend_held: bool = Input.is_action_pressed("descend") or Input.is_key_pressed(KEY_ALT)
	if has_skill_buff("flight"):
		# 飞天：悬停/空格上升/Alt 下降，不受重力，可越过水面与障碍
		_fall_peak_speed = 0.0
		if ascend_held:
			velocity.y = 4.5
		elif descend_held:
			velocity.y = -4.5
		else:
			velocity.y = move_toward(velocity.y, 0.0, GRAVITY * delta)
		if terrain_ref != null:
			var floor_y: float = terrain_ref.get_height(global_position.x, global_position.z) + 0.2
			if global_position.y <= floor_y and velocity.y < 0.0:
				velocity.y = 0.0
				global_position.y = floor_y
	elif is_climbing:
		_update_climb_velocity()
	elif is_swimming:
		_handle_swim_vertical(delta, ascend_held, descend_held)
	elif creative_mode:
		# 创造模式飞行：空格上升 / Alt 下降 / 地面按 Alt 下蹲 / 松开悬停（§12.4）
		_fall_peak_speed = 0.0
		var fly_speed: float = 6.0
		if is_crouching:
			velocity.y = 0.0
		elif ascend_held:
			velocity.y = fly_speed
		elif descend_held:
			velocity.y = -fly_speed
		else:
			velocity.y = move_toward(velocity.y, 0.0, GRAVITY * delta)
	elif is_on_ice:
		# 冰面支撑：等同地面（可起跳），离开冰面下落由下方冰面夹取落地
		velocity.y = 0.0
		if input_enabled and Input.is_action_just_pressed("jump") and can_jump() and not is_crouching:
			velocity.y = JUMP_VELOCITY
			_consume_stamina_jump()
	elif not is_on_floor():
		velocity.y -= GRAVITY * delta
		if velocity.y < 0.0:
			_fall_peak_speed = maxf(_fall_peak_speed, -velocity.y)
	elif input_enabled and Input.is_action_just_pressed("jump") and can_jump() and not is_crouching:
		velocity.y = JUMP_VELOCITY
		_consume_stamina_jump()
	_handle_combat(delta)
	if _action_rig != null and _action_rig.locks_movement():
		_has_move_target = false
		velocity.x = 0.0
		velocity.z = 0.0
	if is_climbing:
		pass
	elif not _handle_attack_move(delta):
		_handle_click_move(delta)
	var pre_move_x: float = global_position.x
	var pre_move_z: float = global_position.z
	move_and_slide()
	# 无游泳天赋：不可进入深水区（超过 swim_depth_m 的水深），撤销本帧水平位移；飞天可越过
	if not creative_mode and not has_skill_buff("flight") and not has_basic_talent("swim") and terrain_ref != null:
		if terrain_ref.get_walk_water_depth(global_position.x, global_position.z) >= _swim_depth_m():
			global_position.x = pre_move_x
			global_position.z = pre_move_z
			velocity.x = 0.0
			velocity.z = 0.0
	# 攀爬触发：贴住可攀爬碰撞体并持续朝其行走
	if not is_climbing and not is_swimming:
		_update_climb_trigger(delta)
	# 结冰水面可行走：冰面高度 = SEA_LEVEL；站立/落地夹取到冰面，不穿入水下
	if not creative_mode and terrain_ref != null and terrain_ref.is_water_frozen_at(global_position.x, global_position.z):
		if global_position.y < TerrainWorld.SEA_LEVEL:
			global_position.y = TerrainWorld.SEA_LEVEL
			if velocity.y < 0.0:
				velocity.y = 0.0
		elif global_position.y <= TerrainWorld.SEA_LEVEL + 0.35 and velocity.y <= 0.0:
			global_position.y = TerrainWorld.SEA_LEVEL
			velocity.y = 0.0
		is_on_ice = global_position.y <= TerrainWorld.SEA_LEVEL + 0.05 and velocity.y <= 0.05
	else:
		is_on_ice = false
	# 摔落伤害（damage_type.falling，damage_types 配置 armor_scale=0 → 护甲无效）：落入深水免伤
	var grounded: bool = is_on_floor() or is_on_ice
	if grounded:
		if not _was_on_floor and _fall_peak_speed > 0.0 and not is_swimming and _water_depth < 0.3:
			_apply_fall_damage(_fall_peak_speed)
		_fall_peak_speed = 0.0
	elif is_swimming:
		_fall_peak_speed = 0.0
	_was_on_floor = grounded
	# 体力实时消耗：攀爬/游泳/奔跑按天赋体力倍率 × 原始行走每秒消耗；普通行走按基准；朝向恢复见 _update_statuses
	if not creative_mode:
		var horizontal_speed: float = Vector2(velocity.x, velocity.z).length()
		var base_walk_cost: float = get_walk_stamina_per_sec()
		var stamina_before: float = stamina
		if is_climbing:
			stamina = maxf(0.0, stamina - base_walk_cost * get_basic_talent_stamina_mult("climb") * delta)
		elif is_swimming:
			stamina = maxf(0.0, stamina - base_walk_cost * get_basic_talent_stamina_mult("swim") * delta)
		elif is_running and horizontal_speed > 0.3:
			stamina = maxf(0.0, stamina - base_walk_cost * get_basic_talent_stamina_mult("run") * delta)
		elif grounded and horizontal_speed > 0.3:
			stamina = maxf(0.0, stamina - base_walk_cost * delta)
		if not is_equal_approx(stamina, stamina_before):
			status_changed.emit()
		if is_running and stamina <= 0.0:
			is_running = false
			_run_idle_timer = 0.0
		if is_climbing and stamina <= 0.0:
			_stop_climbing()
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
	# 冷却 + 增益计时 + 状态条 + 环境温度伤害（能量回复由 status_attrs 配置驱动，见 _update_statuses）
	for skill_id in _skill_cooldowns.keys():
		_skill_cooldowns[skill_id] = maxf(float(_skill_cooldowns[skill_id]) - delta, 0.0)
	for item_id in _item_cooldowns.keys():
		var cd_info: Dictionary = _item_cooldowns[item_id]
		cd_info["remaining"] = maxf(float(cd_info.get("remaining", 0.0)) - delta, 0.0)
		if float(cd_info["remaining"]) <= 0.0:
			_item_cooldowns.erase(item_id)
	_shield_timer = maxf(_shield_timer - delta, 0.0)
	_speed_buff_timer = maxf(_speed_buff_timer - delta, 0.0)
	_update_skill_state(delta)
	_update_armor_set_timers(delta)
	_update_debuffs(delta)
	_update_status(delta)
	_update_fishing(delta)
	_update_warmth_buff(delta)
	_update_body_temp_buff(delta)
	_update_body_temperature(delta)
	_apply_temperature_damage(delta)
	# 程序化动画（§2.19 V4.0）：腿部走路 / 游泳 / 攀爬 + 动作层 IK（握持/挥砍/射击/施法/进食）
	if _model != null:
		_model.animate(delta, Vector2(velocity.x, velocity.z).length(), false, is_swimming, is_crouching, is_climbing)
		# 游泳/攀爬姿态由 CharacterModel 驱动，跳过持握 IK 避免双臂被拉回陆地待机位覆盖
		if _action_rig != null and not is_swimming and not is_climbing:
			_action_rig.update(delta, Vector2(velocity.x, velocity.z).length())
	if _fp_view != null:
		_fp_view.update_climbing(delta, is_climbing)
	_update_hand_fire(delta)


# ---------- 游泳 / 下蹲（2026-12-13） ----------

func _update_water_and_crouch(delta: float) -> void:
	## 水深达到配置阈值（默认 0.9m ≈ 半人高）进入游泳；结冰水面视为可行走冰面（不游泳）；Alt 在冰面/地面按下 = 下蹲
	var cfg: Dictionary = _get_environment_cfg()
	var frozen_water: bool = terrain_ref != null and terrain_ref.is_water_frozen_at(global_position.x, global_position.z)
	if frozen_water and not creative_mode:
		_water_depth = 0.0
		is_swimming = false
	else:
		if terrain_ref != null:
			_water_depth = maxf(TerrainWorld.SEA_LEVEL - terrain_ref.get_height(global_position.x, global_position.z), 0.0)
		else:
			_water_depth = 0.0
		var swim_depth: float = float(cfg.get("swim_depth_m", 0.9))
		var near_surface: bool = global_position.y <= TerrainWorld.SEA_LEVEL + 0.25
		is_swimming = (not creative_mode) and not has_skill_buff("flight") and has_basic_talent("swim") and _water_depth >= swim_depth \
			and near_surface and not is_climbing
	is_on_ice = (not creative_mode) and frozen_water \
		and global_position.y <= TerrainWorld.SEA_LEVEL + 0.05 and velocity.y <= 0.05
	var descend_held: bool = Input.is_action_pressed("descend") or Input.is_key_pressed(KEY_ALT)
	is_crouching = descend_held and (is_on_floor() or is_on_ice) and not is_swimming and not is_climbing
	_crouch_blend = move_toward(_crouch_blend, 1.0 if is_crouching else 0.0, delta * 6.0)


func _handle_swim_vertical(delta: float, ascend: bool, descend: bool) -> void:
	## 游泳：空格上浮 / Alt 下沉 / 松开缓慢浮向水面；不穿地、不飞出水面过高
	var cfg: Dictionary = _get_environment_cfg()
	var vertical_speed: float = float(cfg.get("swim_vertical_speed", 3.0))
	var body_offset: float = float(cfg.get("swim_body_offset_m", 0.75))
	var target_y: float = TerrainWorld.SEA_LEVEL - body_offset
	if ascend:
		velocity.y = vertical_speed
	elif descend:
		velocity.y = -vertical_speed
	else:
		velocity.y = clampf((target_y - global_position.y) * 2.0, -vertical_speed, vertical_speed)
	if global_position.y >= TerrainWorld.SEA_LEVEL + 0.05 and velocity.y > 0.0:
		velocity.y = 0.0
	if terrain_ref != null:
		var floor_y: float = terrain_ref.get_height(global_position.x, global_position.z) + 0.1
		if global_position.y <= floor_y and velocity.y < 0.0:
			velocity.y = 0.0


func _apply_temperature_damage(delta: float) -> void:
	## §2.5 体温模型：中暑/失温按【体温】判定（体感温度只驱动体温，不直接扣血）
	## 阈值/掉血速率/负面状态读 worldgen.environment.default；暖茶增益期间寒冷掉血减半
	if creative_mode:
		return
	var cfg: Dictionary = _get_environment_cfg()
	var heat_threshold: float = float(cfg.get("body_temp_heat_threshold_c", 38.5))
	var cold_threshold: float = float(cfg.get("body_temp_cold_threshold_c", 35.0))
	var temp_mult: float = DifficultyManager.get_temperature_mult()
	var debuff_duration: float = float(cfg.get("debuff_duration", 5.0))
	if body_temperature < cold_threshold:
		var rate: float = float(cfg.get("cold_damage_per_sec", 0.6)) * temp_mult * (0.5 if _warm_tea_timer > 0.0 else 1.0)
		hp = maxf(1.0, hp - delta * rate)
		hp_changed.emit(hp, max_hp)
		_refresh_environment_debuff(str(cfg.get("cold_debuff", "")), debuff_duration)
	elif body_temperature > heat_threshold:
		var heat_rate: float = float(cfg.get("heat_damage_per_sec", 0.6)) * temp_mult
		hp = maxf(1.0, hp - delta * heat_rate)
		hp_changed.emit(hp, max_hp)
		_refresh_environment_debuff(str(cfg.get("heat_debuff", "")), debuff_duration)


func get_felt_temperature() -> float:
	## 体感温度（°C）：环境 + 服装/配饰温度修正（正=保暖 / 负=降温）+ 火源辐射 + 食物调节
	## 遮蔽（室内）按比例向舒适温度靠拢；火源只在偏冷时供暖，且最多补到舒适温度
	var cfg: Dictionary = _get_environment_cfg()
	var comfort: float = float(cfg.get("body_temp_comfort_c", 22.0))
	var ambient: float = environment_temperature + get_temperature_mod()
	ambient = lerpf(ambient, comfort, clampf(shelter_ratio, 0.0, 1.0))
	var fire: float = 0.0
	if fire_warmth > 0.0 and ambient < comfort:
		fire = minf(fire_warmth, comfort - ambient)
	return ambient + fire + _body_temp_buff_offset


func _update_body_temperature(delta: float) -> void:
	## 体温向“体感温度决定的平衡值”缓慢靠拢（装备/火源/食物/遮蔽均通过体感温度生效）
	if creative_mode:
		body_temperature = 37.0
		return
	var cfg: Dictionary = _get_environment_cfg()
	var normal: float = float(cfg.get("body_temp_normal_c", 37.0))
	var comfort: float = float(cfg.get("body_temp_comfort_c", 22.0))
	var sensitivity: float = float(cfg.get("body_temp_sensitivity", 0.1))
	var max_dev: float = float(cfg.get("body_temp_max_deviation", 4.0))
	var target: float = normal + clampf((get_felt_temperature() - comfort) * sensitivity, -max_dev, max_dev)
	var response: float = clampf(float(cfg.get("body_temp_response_per_sec", 0.05)) * delta, 0.0, 1.0)
	body_temperature = lerpf(body_temperature, target, response)
	body_temperature = clampf(body_temperature,
		float(cfg.get("body_temp_min_c", 30.0)), float(cfg.get("body_temp_max_c", 42.0)))


func _update_body_temp_buff(delta: float) -> void:
	## 食物体温调节倒计时（辣椒升温 / 冰块降温）；同时倒计时辐射抗性（抗辐射药）
	if _radiation_resist_timer > 0.0:
		_radiation_resist_timer = maxf(0.0, _radiation_resist_timer - delta)
	if _body_temp_buff_timer <= 0.0:
		return
	_body_temp_buff_timer = maxf(0.0, _body_temp_buff_timer - delta)
	if _body_temp_buff_timer <= 0.0:
		_body_temp_buff_offset = 0.0


func _get_environment_cfg() -> Dictionary:
	## 环境负面效果配置（数据驱动，MOD 可覆盖 worldgen.environment.default）；缺失时返回空字典走内置回退
	if not _environment_cfg.is_empty():
		return _environment_cfg
	var data_v = DataRegistry.get_data("worldgen", "worldgen.environment.default")
	if data_v is Dictionary and not (data_v as Dictionary).is_empty():
		_environment_cfg = data_v
	return _environment_cfg


func get_environment_cfg() -> Dictionary:
	## 公开只读入口（HUD 色调阈值与体温判定同源，避免两处硬编码）
	return _get_environment_cfg()


func _refresh_environment_debuff(buff_id: String, duration: float) -> void:
	## 环境负面状态：暴露期间保持，离开环境后到时自然消失（剩余过半才刷新，避免每帧重建）
	if buff_id.is_empty():
		return
	if has_debuff(buff_id) and float((_debuffs[buff_id] as Dictionary).get("remaining", 0.0)) > duration * 0.5:
		return
	apply_debuff(buff_id, duration)


func take_damage(amount: float, source: Node = null, damage_type: String = "physical") -> void:
	## 受击（CombatSystem.deal_damage → entity_damaged MOD 钩子后调用）；护盾减半 + 护甲减伤（≥1）
	## damage_types 配置的 armor_scale 决定护甲对该类型伤害的减免系数（falling/true=0 → 护甲无效）
	## 内容体系 §6.1：受击随机防具部位耐久 -1，归零该件护甲失效（保留可修复）
	if creative_mode:
		return
	if has_skill_buff("invincible"):
		return
	if _fishing_state != FISHING_IDLE:
		cancel_fishing("game.fishing.hit_interrupt")
	var final_amount: float = amount * (0.5 if _shield_timer > 0.0 else 1.0)
	final_amount *= get_skill_buff_product("damage_taken_mult", 1.0)
	# 冰晶镜：反弹部分伤害给攻击者；冰霜护甲：近战攻击者减速
	if source is NPC3D and is_instance_valid(source):
		var atk_npc: NPC3D = source as NPC3D
		if has_skill_buff("reflect"):
			var refl_ratio: float = float(get_skill_buff_params("reflect").get("ratio", 0.3))
			if refl_ratio > 0.0:
				atk_npc.take_damage(amount * refl_ratio, self)
		if has_skill_buff("slow_attackers"):
			var slow_r: float = float(get_skill_buff_params("slow_attackers").get("ratio", 0.5))
			atk_npc.apply_skill_status("slow", 2.5, slow_r, self, {})
	# 铁甲套装「铁壁」：受击后 1s 内的下一次伤害 -20%（触发本次不享受，连续受击刷新窗口）
	if _guard_timer > 0.0 and has_armor_set_effect("guard"):
		final_amount *= 1.0 - clampf(float(_active_set_buff.get("damage_reduction", 0.2)), 0.0, 0.9)
	final_amount = maxf(1.0, final_amount - player_armor * DataRegistry.get_damage_type_armor_scale(damage_type))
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
	## 复活：回出生点满血 + 重置会衰减的状态为默认值（防饿死/渴死复活即再死的死亡循环）
	hp = max_hp
	global_position = pos
	velocity = Vector3.ZERO
	_attack_target = null
	is_running = false
	_run_idle_timer = 0.0
	_stop_climbing()
	clear_debuffs()
	for key_v in _skill_buffs.keys().duplicate():
		_remove_skill_buff(str(key_v))
	cancel_move()
	for sid_v in _status_cfgs.keys():
		var cfg: Dictionary = _status_cfgs[sid_v]
		var bind: String = str(cfg.get("bind", ""))
		if bind == "hp" or bind == "body_temperature":
			continue		# HP 本函数已满血；体温由环境系统重新收敛
		_set_status_value(String(sid_v), float(cfg.get("default_value", _status_max(String(sid_v)))))
	status_changed.emit()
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
	if is_swimming or is_climbing:
		_attack_target = null
		return false
	if _action_rig != null and _action_rig.locks_movement():
		velocity.x = 0.0
		velocity.z = 0.0
		return true
	var to_target: Vector3 = _attack_target.global_position - global_position
	to_target.y = 0.0
	var dist: float = to_target.length()
	var chase_speed: float = WALK_SPEED * get_move_speed_multiplier()
	if dist > ATTACK_RANGE:
		var dir: Vector3 = _nav_dir_to(_attack_target.global_position)
		velocity.x = dir.x * chase_speed
		velocity.z = dir.z * chase_speed
		rotation.y = lerp_angle(rotation.y, atan2(-dir.x, -dir.z), minf(TURN_SPEED * delta, 1.0))
	else:
		velocity.x = move_toward(velocity.x, 0, chase_speed * delta * 10.0)
		velocity.z = move_toward(velocity.z, 0, chase_speed * delta * 10.0)
		rotation.y = lerp_angle(rotation.y, atan2(-to_target.x, -to_target.z), minf(TURN_SPEED * delta, 1.0))
		if _attack_timer <= 0.0:
			if _action_rig != null and _action_rig.is_busy():
				return true
			if not can_afford_stamina_action("swing_cost"):
				notify_toast.emit(I18nManager.t("game.stamina.insufficient"))
				_attack_target = null
				return true
			var ctx: Dictionary = _attack_context(_attack_target)
			if not bool(ctx.get("ok", true)):
				notify_toast.emit(str(ctx.get("reason", "")))
				_attack_target = null
				return true
			spend_stamina(get_stamina_action_cost("swing_cost"), false)
			_attack_timer = float(ctx.get("cooldown", ATTACK_COOLDOWN)) * get_attack_cooldown_multiplier()
			var atk_tool_id: String = str(get_selected_tool().get("id", ""))
			if not atk_tool_id.is_empty():
				_item_cooldowns[atk_tool_id] = {"remaining": _attack_timer, "total": _attack_timer}
			var tool: Dictionary = get_selected_tool()
			var action_id: String = _attack_action_id(tool, ctx)
			var duration: float = 0.0
			if _action_rig != null:
				duration = _action_rig.play(action_id, {"kind": "attack"})
			if is_first_person and _fp_view != null:
				_fp_view.play_action(action_id)
			if duration > 0.0:
				_pending_attack = ctx
				_pending_attack_target = _attack_target
				_pending_attack_ranged = bool(ctx.get("ranged", false)) or str(tool.get("id", "")).begins_with("tool.gun.")
				AudioManager.play_sfx("attack")
			else:
				# 动作数据缺失：退回即时结算 + 旧挥臂
				if _model != null:
					_model.play_attack()
				AudioManager.play_sfx("attack")
				_resolve_attack_now(ctx, _attack_target, bool(ctx.get("ranged", false)))
	return true


func _attack_action_id(tool: Dictionary, ctx: Dictionary) -> String:
	## 攻击动作映射：枪/弓/镐锄镰/双手重武器/单手武器/空手
	var tool_id: String = str(tool.get("id", ""))
	if tool_id.begins_with("tool.gun."):
		return "action.gun_fire"
	if bool(ctx.get("ranged", false)) or tool_id.begins_with("tool.bow."):
		return "action.bow_draw"
	if tool_id.begins_with("tool.pickaxe.") or tool_id.begins_with("tool.hoe.") \
			or tool_id.begins_with("tool.sickle."):
		return "action.chop"
	if tool_id.begins_with("tool.spear.") or str(tool.get("type", "")) == "spear":
		return "action.spear_thrust"
	if tool_id.begins_with("tool.axe.") or str(tool.get("type", "")) == "axe":
		return "action.chop"
	if tool_id.begins_with("tool.warhammer.") or tool_id.begins_with("tool.battleaxe."):
		return "action.slash_2h"
	if tool.is_empty():
		return "action.punch"
	return "action.slash_1h"


func _resolve_attack_now(ctx: Dictionary, target: Node3D, release_as_ranged: bool) -> void:
	## 动作事件帧结算：命中/开火/释放时调用（替代点击瞬间结算）
	if bool(ctx.get("ranged", false)) and release_as_ranged:
		if is_instance_valid(target):
			_fire_player_arrow(target, ctx)
		_consume_durability()
		return
	if target == null or not is_instance_valid(target):
		_consume_durability()
		return
	if target is NPC3D:
		var atk_damage: float = float(ctx.get("damage", FIST_DAMAGE)) * consume_stealth_multiplier(target)
		if combat_system != null:
			combat_system.deal_damage(self, target, int(atk_damage), str(ctx.get("damage_type", "physical")))
		else:
			target.take_damage(atk_damage, self)
		# 配饰「力量护腕」：额外击退（基于 NPC 基础击退 3.5 × 加成）
		var kb_mult: float = get_accessory_bonus("knockback")
		if kb_mult > 0.0 and is_instance_valid(target):
			var push_dir: Vector3 = target.global_position - global_position
			push_dir.y = 0.0
			if push_dir.length() > 0.001:
				(target as NPC3D).velocity += push_dir.normalized() * 3.5 * kb_mult
	elif target is WorldProp:
		var err: String = (target as WorldProp).hit_by_tool(ctx.get("attack_types", []), ctx.get("damage", FIST_DAMAGE), self, int(ctx.get("tool_level", 0)))
		if err != "":
			notify_toast.emit(err)
			_attack_target = null
	elif target is BuildingProp:
		var err_b: String = (target as BuildingProp).hit_by_tool(ctx.get("attack_types", []), ctx.get("damage", FIST_DAMAGE), self)
		if err_b != "":
			notify_toast.emit(err_b)
			_attack_target = null
	elif target is CampfireProp:
		var err_c: String = (target as CampfireProp).hit_by_tool(ctx.get("attack_types", []), ctx.get("damage", FIST_DAMAGE), self)
		if err_c != "":
			notify_toast.emit(err_c)
			_attack_target = null
	elif target is PlacedItemProp:
		var err_p: String = (target as PlacedItemProp).hit_by_tool(ctx.get("attack_types", []), ctx.get("damage", FIST_DAMAGE), self)
		if err_p != "":
			notify_toast.emit(err_p)
			_attack_target = null
	_consume_durability()


# ---------- 朝面前攻击（V4.0 鼠标朝向 + 左键固定朝前） ----------

func attack_forward() -> bool:
	## 左键攻击：不理会点击位置，按当前朝向挥击/射击（碰撞由武器属性决定）
	if not input_enabled:
		return false
	if is_swimming or is_climbing:
		notify_toast.emit(I18nManager.t("game.attack.blocked_talent_state"))
		return false
	if _action_rig != null and _action_rig.is_busy():
		return false
	if _attack_timer > 0.0:
		return false
	if not can_afford_stamina_action("swing_cost"):
		notify_toast.emit(I18nManager.t("game.stamina.insufficient"))
		return false
	var ctx: Dictionary = _attack_context_forward()
	if not bool(ctx.get("ok", true)):
		notify_toast.emit(str(ctx.get("reason", "")))
		return false
	spend_stamina(get_stamina_action_cost("swing_cost"), false)
	_attack_timer = float(ctx.get("cooldown", ATTACK_COOLDOWN)) * get_attack_cooldown_multiplier()
	var cd_tool_id: String = str(get_selected_tool().get("id", ""))
	if not cd_tool_id.is_empty():
		_item_cooldowns[cd_tool_id] = {"remaining": _attack_timer, "total": _attack_timer}
	var tool: Dictionary = get_selected_tool()
	var action_id: String = _attack_action_id(tool, ctx)
	var duration: float = 0.0
	if _action_rig != null:
		duration = _action_rig.play(action_id, {"kind": "attack"})
	if is_first_person and _fp_view != null:
		_fp_view.play_action(action_id)
	AudioManager.play_sfx("attack")
	_pending_attack_forward = true
	if duration > 0.0:
		_pending_attack = ctx
		_pending_attack_target = null
		_pending_attack_ranged = bool(ctx.get("ranged", false))
	else:
		_pending_attack_forward = false
		if _model != null:
			_model.play_attack()
		_resolve_attack_forward(ctx)
	return true


func _attack_context_forward() -> Dictionary:
	## 无目标攻击上下文：从选中工具读取 攻击频率/距离/宽度/远程参数
	if _fishing_state != FISHING_IDLE:
		cancel_fishing("game.fishing.cancel_move")
	var tool: Dictionary = get_selected_tool()
	if tool.is_empty():
		# 空手：数据来自 tool.hand（items 类别，mod 可覆盖/扩展），缺失回退内置常量
		var fist_cfg_v = DataRegistry.get_item("tool.hand")
		var fist_cfg: Dictionary = fist_cfg_v if fist_cfg_v is Dictionary else {}
		var fist_entries: Array = fist_cfg.get("attack_types", [])
		if fist_entries.is_empty():
			fist_entries = [{"attack_type": "attack"}, {"attack_type": "harvest"}]
		var fist_dmg: float = float(fist_cfg.get("damage", FIST_DAMAGE))
		var fist_cd: float = float(fist_cfg.get("cooldown", ATTACK_COOLDOWN))
		var fist_range: float = float(fist_cfg.get("attack_range", 1.2))
		var fist_width: float = float(fist_cfg.get("attack_width", 0.9))
		var ctx: Dictionary = {"ok": true, "attack_types": fist_entries,
			"damage": fist_dmg, "cooldown": fist_cd, "method": "melee",
			"damage_type": str(fist_cfg.get("damage_type", "physical")),
			"attack_range": fist_range, "attack_width": fist_width}
		var strength_total0: int = int(attributes.get("strength", 0)) + int(get_talent_stat_bonus().get("strength", 0))
		if combat_system != null:
			ctx["damage"] = combat_system.apply_strength_formula(fist_dmg, strength_total0, "hand") \
				* _status_damage_mult * _attribute_effect_mult("damage_mod")
		ctx["cooldown"] = fist_cd * _status_cooldown_mult / maxf(_attribute_effect_mult("attack_speed_mod"), 0.05)
		return ctx
	var tool_id: String = str(tool.get("id", ""))
	var entries: Array = tool.get("attack_types", [])
	var entry: Dictionary = {}
	for e in entries:
		if e is Dictionary and (str((e as Dictionary).get("attack_type", "")) == "attack" \
				or DataRegistry.attack_type_matches(str((e as Dictionary).get("attack_type", "")), "attack")):
			entry = e
			break
	var method: String = str(tool.get("attack_method", entry.get("method", "melee")))
	if tool_id.begins_with("tool.gun."):
		method = "gun"		# 枪械走 attack_method.gun 配置（linear_bonus 力量公式 + is_ranged）
	var damage: float = float(entry.get("damage", tool.get("damage", 5)))
	var cooldown: float = float(entry.get("cooldown", 0.0))
	if cooldown <= 0.0:
		# 无条目冷却时（枪械）：attack_speed 语义为两次攻击间隔（秒）
		cooldown = clampf(float(tool.get("attack_speed", 0.8)), 0.05, 30.0)
	var atk_range: float = float(tool.get("attack_range", 0.0))
	if atk_range <= 0.0:
		atk_range = float(tool.get("reach_max", 1.5))
	var atk_width: float = float(tool.get("attack_width", 0.9))
	var ctx: Dictionary = {
		"ok": true, "attack_types": entries, "damage": damage, "cooldown": cooldown,
		"method": method, "attack_range": atk_range, "attack_width": atk_width,
		"damage_type": str(entry.get("damage_type", tool.get("damage_type", "physical"))),
		"tool": tool, "tool_level": int(tool.get("level", 0)),
	}
	# §2.11.2 力量公式接回实战路径（attack_methods 配置按攻击方式决定公式）
	var strength_total: int = int(attributes.get("strength", 0)) + int(get_talent_stat_bonus().get("strength", 0))
	var am_cfg = DataRegistry.get_data("attack_methods", "attack_method." + method)
	if combat_system != null:
		ctx["damage"] = combat_system.apply_strength_formula(damage, strength_total, method, am_cfg) \
			* _status_damage_mult * _attribute_effect_mult("damage_mod")
	ctx["cooldown"] = cooldown * _status_cooldown_mult / maxf(_attribute_effect_mult("attack_speed_mod"), 0.05)
	# is_ranged 由 attack_methods 配置驱动（缺失时回退 id 前缀判断）
	var is_ranged: bool = false
	if am_cfg is Dictionary and not (am_cfg as Dictionary).is_empty():
		is_ranged = bool((am_cfg as Dictionary).get("is_ranged", false))
	else:
		is_ranged = method == "arrow" \
			or tool_id.begins_with("tool.bow.") or tool_id.begins_with("tool.gun.")
	if is_ranged:
		# 弓箭/枪械从装备槽消耗弹药：弓用箭筒里的箭、枪用弹夹里的通用子弹
		# 枪决定威力/射程/弹道/冷却，子弹只提供附加伤害与附加效果（同类子弹任意枪通用）
		var ammo_kind: String = get_weapon_ammo_kind(tool)
		var pellets: int = maxi(int(tool.get("pellets", 1)), 1)
		if ammo_kind != "":
			var ammo: Dictionary = get_equipped_ammo(ammo_kind)
			if not consume_ammo(ammo_kind, pellets):
				return {"ok": false, "reason": I18nManager.t(
					"game.attack.need_arrow" if ammo_kind == "arrow" else "game.attack.need_bullet"),
					"cooldown": cooldown}
			var ammo_bonus: float = float(ammo.get("damage_bonus", 0.0))
			if ammo_kind == "arrow":
				ctx["damage"] = (damage + ammo_bonus) * (1.0 + get_accessory_bonus("arrow_damage"))
			else:
				ctx["damage"] = damage + ammo_bonus
			ctx["ammo"] = ammo.duplicate(true)
			ctx["ammo_kind"] = ammo_kind
		ctx["pellets"] = pellets
		ctx["ranged"] = true
	return ctx


func _resolve_attack_forward(ctx: Dictionary) -> void:
	if bool(ctx.get("ranged", false)):
		_fire_forward_projectile(ctx)
		_consume_durability()
		return
	_resolve_melee_forward(ctx)
	_consume_durability()


func _resolve_melee_forward(ctx: Dictionary) -> void:
	## 第三人称：水平矩形带（忽略高度，2D 手感）；第一人称：沿准心的 3D 射线体积（考虑高度）
	var attack_range: float = maxf(float(ctx.get("attack_range", 1.2)), 0.6)
	var half_width: float = maxf(float(ctx.get("attack_width", 0.9)) * 0.5, 0.25)
	var aim: Vector3 = get_aim_direction()
	var first_person: bool = is_first_person
	var origin: Vector3 = global_position
	if first_person:
		origin = _camera.global_position if _camera != null else global_position + Vector3(0, EYE_HEIGHT, 0)
	var right: Vector3 = global_transform.basis.x
	right.y = 0.0
	right = right.normalized()
	var first_err: String = ""
	var hit_count: int = 0
	# 生物
	for node in get_tree().get_nodes_in_group("npc3d"):
		if not (node is NPC3D):
			continue
		var npc: NPC3D = node as NPC3D
		if npc.is_dead():
			continue
		var center: Vector3 = npc.global_position + Vector3(0, 0.9, 0)
		if first_person:
			var rel3: Vector3 = center - origin
			var depth3: float = rel3.dot(aim)
			if depth3 < 0.0 or depth3 > attack_range + 0.5:
				continue
			if center.distance_to(origin + aim * depth3) > half_width + 0.45:
				continue
		else:
			var rel: Vector3 = npc.global_position - origin
			rel.y = 0.0
			var depth: float = rel.dot(aim)
			if depth < -0.3 or depth > attack_range + 0.5:
				continue
			if absf(rel.dot(right)) > half_width + 0.45:
				continue
		var sweep_damage: float = float(ctx.get("damage", FIST_DAMAGE)) * consume_stealth_multiplier(npc)
		if combat_system != null:
			combat_system.deal_damage(self, npc, int(sweep_damage), str(ctx.get("damage_type", "physical")))
		else:
			npc.take_damage(sweep_damage, self)
		var kb_mult: float = get_accessory_bonus("knockback")
		if kb_mult > 0.0:
			var push_dir: Vector3 = npc.global_position - global_position
			push_dir.y = 0.0
			if push_dir.length() > 0.001:
				npc.velocity += push_dir.normalized() * 3.5 * kb_mult
		hit_count += 1
	# 物件/建筑/可放置物品（同一挥击可命中范围内多个）
	for group in ["world_props", "buildings3d", "placed_items3d"]:
		for node in get_tree().get_nodes_in_group(str(group)):
			if not (node is Node3D):
				continue
			var n3: Node3D = node as Node3D
			var radius: float = 0.45
			if node is BuildingProp:
				radius = 0.9
			elif node is CampfireProp:
				radius = 0.5
			elif node is PlacedItemProp:
				radius = 0.35
			if first_person:
				var c3: Vector3 = n3.global_position + Vector3(0, 0.5, 0)
				var r3: Vector3 = c3 - origin
				var d3: float = r3.dot(aim)
				if d3 < 0.0 or d3 > attack_range + 0.8:
					continue
				if c3.distance_to(origin + aim * d3) > half_width + radius:
					continue
			else:
				var rel2: Vector3 = n3.global_position - origin
				rel2.y = 0.0
				var depth2: float = rel2.dot(aim)
				if depth2 < -0.3 or depth2 > attack_range + 0.8:
					continue
				if absf(rel2.dot(right)) > half_width + radius:
					continue
			var err: String = ""
			if node is WorldProp:
				err = (node as WorldProp).hit_by_tool(ctx.get("attack_types", []), ctx.get("damage", FIST_DAMAGE), self, int(ctx.get("tool_level", 0)))
			elif node is CampfireProp:
				err = (node as CampfireProp).hit_by_tool(ctx.get("attack_types", []), ctx.get("damage", FIST_DAMAGE), self)
			elif node is BuildingProp:
				err = (node as BuildingProp).hit_by_tool(ctx.get("attack_types", []), ctx.get("damage", FIST_DAMAGE), self)
			elif node is PlacedItemProp:
				err = (node as PlacedItemProp).hit_by_tool(ctx.get("attack_types", []), ctx.get("damage", FIST_DAMAGE), self)
			if err != "":
				if first_err.is_empty():
					first_err = err
			else:
				hit_count += 1
	if not first_err.is_empty():
		notify_toast.emit(first_err)


func _weapon_projectile_config(tool: Dictionary, ctx: Dictionary) -> Dictionary:
	var tool_id: String = str(tool.get("id", ""))
	var ammo_kind: String = get_weapon_ammo_kind(tool)
	var is_gun: bool = tool_id.begins_with("tool.gun.") or ammo_kind == "bullet"
	var is_arrow_weapon: bool = (not is_gun) and (ammo_kind == "arrow" or tool_id.begins_with("tool.bow.") or tool_id.contains("bow"))
	var speed: float = 28.0
	var lifetime: float = 2.0
	var radius: float = 0.3
	var gravity: float = 0.0
	var color: Color = Color(1.0, 0.8, 0.0)
	var proj_cfg = tool.get("projectile", null)
	var proj_data: Dictionary = {}
	if proj_cfg is String and not str(proj_cfg).is_empty():
		var dv = DataRegistry.get_data("projectiles", str(proj_cfg))
		if dv is Dictionary:
			proj_data = dv
	elif proj_cfg is Dictionary:
		proj_data = proj_cfg
	if not proj_data.is_empty():
		var raw_speed: float = float(proj_data.get("speed", 450.0))
		# 枪械 projectile.speed 已是 3D m/s；箭矢仍按 2D 像素速度 ÷16 换算
		speed = raw_speed if is_gun else raw_speed / 16.0
		lifetime = float(proj_data.get("lifetime", 2.0))
		radius = float(proj_data.get("radius", 0.3))
		var size_val = proj_data.get("size", null)
		if size_val is Array and (size_val as Array).size() >= 1:
			radius = maxf(float((size_val as Array)[0]) * 0.06, 0.2)
		var col = proj_data.get("color", null)
		if col is Array and (col as Array).size() >= 3:
			color = Color(float(col[0]), float(col[1]), float(col[2]), 1.0)
		if is_arrow_weapon and proj_data.has("gravity"):
			gravity = maxf(float(proj_data.get("gravity", 0.0)), 0.0) / 16.0
	if is_gun and proj_data.is_empty():
		speed = 45.0
		lifetime = 0.9
		radius = 0.22
		color = Color(1.0, 0.85, 0.4)
	var ammo_v = ctx.get("ammo", null)
	var ammo: Dictionary = ammo_v if ammo_v is Dictionary else {}
	var aoe_from_ammo: float = float(ammo.get("aoe", 0.0))
	var blast_from_gun: float = float(tool.get("blast_radius", 0.0))
	var pellets: int = maxi(int(ctx.get("pellets", tool.get("pellets", 1))), 1)
	return {
		"is_gun": is_gun, "is_arrow": is_arrow_weapon, "speed": speed, "lifetime": lifetime,
		"radius": radius, "gravity": gravity, "color": color,
		"mesh_shape": "bullet" if is_gun else ("arrow" if is_arrow_weapon else "bolt"),
		"pellets": pellets, "fan_deg": float(tool.get("fan_deg", 0.0)),
		"spread_deg": float(tool.get("spread_deg", 0.0)),
		"aoe": maxf(aoe_from_ammo, blast_from_gun),
		"armor_pen": clampf(float(ammo.get("armor_pen", 0.0)), 0.0, 1.0),
		"ammo": ammo.duplicate(true),
	}


func _pellet_directions(forward: Vector3, pellets: int, fan_deg: float, spread_deg: float) -> Array[Vector3]:
	## 多弹丸扇形/随机散布：枪械数据决定 pellets/fan_deg/spread_deg，返回每颗弹丸的发射方向
	var out: Array[Vector3] = []
	var fwd: Vector3 = forward.normalized() if forward.length_squared() > 0.0001 else Vector3.FORWARD
	var count: int = maxi(pellets, 1)
	var up_ref: Vector3 = Vector3.UP
	if absf(fwd.dot(up_ref)) > 0.98:
		up_ref = Vector3.BACK
	var right_ref: Vector3 = fwd.cross(up_ref).normalized()
	var up_axis: Vector3 = right_ref.cross(fwd).normalized()
	for i in count:
		var yaw: float = 0.0
		if count > 1 and fan_deg > 0.0:
			yaw = deg_to_rad(-fan_deg * 0.5 + fan_deg * float(i) / float(count - 1))
		elif count == 1 and fan_deg > 0.0:
			yaw = deg_to_rad(randf_range(-fan_deg * 0.5, fan_deg * 0.5))
		var pitch: float = 0.0
		if spread_deg > 0.0:
			yaw += deg_to_rad(randf_range(-spread_deg, spread_deg))
			pitch = deg_to_rad(randf_range(-spread_deg, spread_deg))
		var d: Vector3 = fwd
		if not is_zero_approx(yaw):
			d = d.rotated(up_axis, yaw)
		if not is_zero_approx(pitch):
			d = d.rotated(right_ref, pitch)
		out.append(d.normalized())
	return out


func _spawn_player_projectile(cfg: Dictionary, origin: Vector3, direction: Vector3, target_node: Node3D, ctx: Dictionary, max_dist: float) -> void:
	var proj: Projectile3D = Projectile3D.new()
	proj.mesh_shape = str(cfg.get("mesh_shape", "bolt"))
	proj.gravity = float(cfg.get("gravity", 0.0))
	proj.aoe = float(cfg.get("aoe", 0.0))
	proj.armor_pen = float(cfg.get("armor_pen", 0.0))
	var ammo_v = cfg.get("ammo", null)
	proj.ammo_effects = (ammo_v as Dictionary).duplicate(true) if ammo_v is Dictionary else {}
	proj.damage_type = str(ctx.get("damage_type", "physical"))
	proj.ignore_height = not is_first_person
	var damage: float = float(ctx.get("damage", 8))
	var speed: float = float(cfg.get("speed", 28.0))
	if target_node != null and not bool(cfg.get("is_gun", false)):
		proj.setup(self, target_node, damage, speed, float(cfg.get("lifetime", 2.0)), cfg.get("color", Color(1, 0.8, 0)))
	else:
		proj.setup_forward(self, damage, speed, maxf(max_dist, 1.0), float(cfg.get("radius", 0.3)), cfg.get("color", Color(1, 0.8, 0)), direction)
	proj.set_combat_system(combat_system)
	var parent_node: Node = get_parent()
	if parent_node is Node3D:
		proj.position = (parent_node as Node3D).to_local(origin)
	else:
		proj.position = origin
	parent_node.add_child(proj)


func _fire_forward_projectile(ctx: Dictionary) -> void:
	## 远程：从手部朝当前朝向发射；枪决定威力/射程/弹道/冷却，子弹提供附加伤害与效果
	var tool: Dictionary = ctx.get("tool", {})
	var cfg: Dictionary = _weapon_projectile_config(tool, ctx)
	var is_arrow_weapon: bool = bool(cfg.get("is_arrow", false))
	var max_dist: float = float(ctx.get("attack_range", 0.0))
	if max_dist <= 0.0:
		max_dist = float(cfg.get("speed", 28.0)) * float(cfg.get("lifetime", 2.0))
	var forward: Vector3 = get_aim_direction()
	var origin: Vector3 = global_position + Vector3(0, 1.35, 0)
	if is_first_person and _camera != null:
		# 第一人称：从准心/眼睛发射，弹道含俯仰角，命中判定考虑高度；带轻微瞄准辅助
		origin = _camera.global_position
		forward = _assist_forward_aim(origin + forward * 0.35, forward, max_dist)
		origin += forward * 0.35
	elif _model != null:
		var hand: Node3D = _model.hand_left if is_arrow_weapon else _model.hand_right
		if hand != null:
			origin = hand.global_position + forward * 0.3
	var dirs: Array[Vector3] = _pellet_directions(forward, int(cfg.get("pellets", 1)), float(cfg.get("fan_deg", 0.0)), float(cfg.get("spread_deg", 0.0)))
	for d in dirs:
		_spawn_player_projectile(cfg, origin, d, null, ctx, max_dist)


# ---------- 动作事件（动作层 → 玩法结算） ----------

func _on_action_event(event_name: String, _info: Dictionary) -> void:
	match event_name:
		"hit":
			_resolve_pending_attack(false)
		"release":
			if not _pending_cast.is_empty():
				_execute_pending_cast()
			else:
				_resolve_pending_attack(_pending_attack_ranged)
		"consume":
			_resolve_pending_food()
		"plant", "place", "use":
			_run_pending_callback()


func _resolve_pending_attack(release_as_ranged: bool) -> void:
	if _pending_attack.is_empty():
		return
	var ctx: Dictionary = _pending_attack
	var target: Node3D = _pending_attack_target
	var is_forward: bool = _pending_attack_forward
	_pending_attack = {}
	_pending_attack_target = null
	_pending_attack_ranged = false
	_pending_attack_forward = false
	if is_forward:
		_resolve_attack_forward(ctx)
	else:
		_resolve_attack_now(ctx, target, release_as_ranged)


func _on_action_finished(_action_id: String) -> void:
	## 动作被打断/结束时清理未触发的事件上下文，避免下一次动作误用旧数据
	_pending_attack = {}
	_pending_attack_target = null
	_pending_attack_ranged = false
	_pending_attack_forward = false
	_pending_callback = Callable()
	# 施法/进食结束后恢复快捷栏常驻手持（火球术元素球等）
	_refresh_temp_held()


func play_item_action(action_id: String, callback: Callable = Callable()) -> bool:
	## 交互动作（种植/放置/使用）：返回 false 时调用方应立即结算
	if _action_rig == null or _action_rig.is_busy():
		return false
	if _action_rig.play(action_id) <= 0.0:
		return false
	if is_first_person and _fp_view != null:
		_fp_view.play_action(action_id)
	_pending_callback = callback
	return true


func is_action_busy() -> bool:
	return _action_rig != null and _action_rig.is_busy()


func consume_food_with_action(item: Dictionary) -> bool:
	## 进食/饮用动作：效果在 consume 事件帧结算
	if item.is_empty() or _action_rig == null or _action_rig.is_busy():
		return false
	var action_id: String = "action.drink" if str(item.get("type", "")) == "consumable" else "action.eat"
	if _action_rig.play(action_id) <= 0.0:
		return false
	if is_first_person and _fp_view != null:
		_fp_view.play_action(action_id)
	_pending_food = item.duplicate(true)
	return true


func _resolve_pending_food() -> void:
	var item: Dictionary = _pending_food
	_pending_food = {}
	if item.is_empty():
		return
	consume_food(item)
	consume_item(str(item.get("id", "")), 1)
	AudioManager.play_sfx("eat")
	_refresh_temp_held()


func _run_pending_callback() -> void:
	var callback: Callable = _pending_callback
	_pending_callback = Callable()
	if callback.is_valid():
		callback.call()


# ---------- 异能施法动作 + 手心特效 ----------

func cast_skill_with_action(skill_item: Dictionary, target_pos: Vector3, target_node: Node3D = null) -> bool:
	## 施法动作入口：门禁提前校验，效果在动作 release 帧由 cast_skill_at 结算
	if not is_active_skill_item(skill_item):
		return false
	if is_swimming or is_climbing:
		notify_toast.emit(I18nManager.t("game.attack.blocked_talent_state"))
		return false
	if _action_rig == null or _action_rig.is_busy():
		return false
	var skill_id: String = str(skill_item.get("id", ""))
	if float(_skill_cooldowns.get(skill_id, 0.0)) > 0.0:
		return false
	if not creative_mode and energy < float(skill_item.get("energy_cost", 0)):
		return false
	var animation: String = str(skill_item.get("animation", ""))
	var action_id: String = "action.cast_ground"
	if animation == "fireball" or animation == "fire_spear":
		action_id = "action.cast_charge"
	elif animation == "lightning_strike" or animation == "earth_spike":
		action_id = "action.cast_raise"
	if _action_rig.play(action_id) <= 0.0:
		return cast_skill_at(skill_item, target_pos, target_node)
	_pending_cast = skill_item.duplicate(true)
	_pending_cast_pos = target_pos
	_pending_cast_target = target_node
	_spawn_hand_fire(SkillResolver.color_for(skill_item))
	if is_first_person and _fp_view != null:
		_fp_view.play_action(action_id)
	return true


func _execute_pending_cast() -> void:
	var item: Dictionary = _pending_cast
	var pos: Vector3 = _pending_cast_pos
	var target: Node3D = _pending_cast_target
	_pending_cast = {}
	_pending_cast_target = null
	if item.is_empty():
		return
	if _hand_fire != null:
		_cast_origin = _hand_fire.global_position
	var ok: bool = cast_skill_at(item, pos, target)
	_cast_origin = Vector3.INF
	_clear_hand_fire()
	_refresh_temp_held()
	if not ok:
		notify_toast.emit(I18nManager.t("game.skill.energy_or_cooldown"))


func _spawn_hand_fire(color: Color) -> void:
	_clear_hand_fire()
	if _model == null or _model.hand_right == null:
		return
	var root: Node3D = Node3D.new()
	root.name = "HandFire"
	root.position = Vector3(0, -0.06, -0.03)
	_model.hand_right.add_child(root)
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(color.r, color.g, color.b, 0.55)
	mat.emission_enabled = true
	mat.emission = color
	mat.emission_energy_multiplier = 2.4
	var glow: MeshInstance3D = MeshInstance3D.new()
	var glow_mesh: SphereMesh = SphereMesh.new()
	glow_mesh.radius = 0.11
	glow_mesh.height = 0.22
	glow.mesh = glow_mesh
	glow.material_override = mat
	root.add_child(glow)
	var core_mat: StandardMaterial3D = StandardMaterial3D.new()
	core_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	core_mat.albedo_color = Color(1.0, 0.95, 0.78, 1.0)
	core_mat.emission_enabled = true
	core_mat.emission = Color(1.0, 0.85, 0.45)
	core_mat.emission_energy_multiplier = 3.0
	var core: MeshInstance3D = MeshInstance3D.new()
	var core_mesh: SphereMesh = SphereMesh.new()
	core_mesh.radius = 0.055
	core_mesh.height = 0.11
	core.mesh = core_mesh
	core.material_override = core_mat
	root.add_child(core)
	_hand_fire_light = OmniLight3D.new()
	_hand_fire_light.light_color = color
	_hand_fire_light.light_energy = 1.6
	_hand_fire_light.omni_range = 4.0
	_hand_fire_light.shadow_enabled = false
	root.add_child(_hand_fire_light)
	_hand_fire = root
	_hand_fire_time = 0.0


func _update_hand_fire(delta: float) -> void:
	if _hand_fire == null or not is_instance_valid(_hand_fire):
		return
	_hand_fire_time += delta
	var pulse: float = 1.0 + 0.16 * sin(_hand_fire_time * 24.0)
	_hand_fire.scale = Vector3(pulse, pulse, pulse)
	if _hand_fire_light != null:
		_hand_fire_light.light_energy = 1.5 + 0.45 * sin(_hand_fire_time * 31.0)


func _clear_hand_fire() -> void:
	if _hand_fire != null and is_instance_valid(_hand_fire):
		_hand_fire.queue_free()
	_hand_fire = null
	_hand_fire_light = null


func _on_hotbar_changed(_index: int) -> void:
	_refresh_held_models()
	_update_fp_view()


func _attack_context(target: Node3D) -> Dictionary:
	## 攻击上下文：从选中工具取 attack_types 条目（V4.0 移植 §2.7 工具系统）
	if _fishing_state != FISHING_IDLE:
		cancel_fishing("game.fishing.cancel_move")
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
		if str(tool.get("id", "")).begins_with("tool.gun."):
			cooldown = clampf(float(tool.get("attack_speed", 0.8)), 0.05, 30.0)
		else:
			cooldown = maxf(1.0 / maxf(float(tool.get("attack_speed", 1.0)), 0.1), 0.2)
	if target is BuildingProp or target is CampfireProp:
		# 建筑拆除：仅镐类工具（mine 条目），远程武器不可拆
		if get_weapon_ammo_kind(tool) != "":
			return {"ok": false, "reason": I18nManager.t("game.build.ranged_no_demolish"), "cooldown": cooldown}
		var can_mine: bool = false
		for e in entries:
			if e is Dictionary and str((e as Dictionary).get("attack_type", "")) == "mine":
				can_mine = true
				break
		if not can_mine:
			return {"ok": false, "reason": I18nManager.t("game.build.need_pickaxe"), "cooldown": cooldown}
		return {"ok": true, "attack_types": entries, "damage": damage + get_accessory_bonus("mining_power") \
		+ float(_passive_stats.get("mining_power", 0.0)) + _attribute_effect_mining_bonus(), "cooldown": cooldown, "method": method, "tool_level": int(tool.get("level", 0))}
	if target is WorldProp:
		# 远程武器不能采集物件（对齐 2D：采集需近战工具）
		if get_weapon_ammo_kind(tool) != "":
			return {"ok": false, "reason": I18nManager.t("game.attack.ranged_no_gather"), "cooldown": cooldown}
		return {"ok": true, "attack_types": entries, "damage": damage + get_accessory_bonus("mining_power") \
		+ float(_passive_stats.get("mining_power", 0.0)) + _attribute_effect_mining_bonus(), "cooldown": cooldown, "method": method, "tool_level": int(tool.get("level", 0))}
	# 生物目标
	var ammo_kind: String = get_weapon_ammo_kind(tool)
	if ammo_kind != "":
		# 弓箭/枪械：从箭筒/弹夹消耗弹药（霰弹多弹丸按 pellets 消耗通用子弹）
		var pellet_count: int = maxi(int(tool.get("pellets", 1)), 1)
		var ammo: Dictionary = get_equipped_ammo(ammo_kind)
		if not consume_ammo(ammo_kind, pellet_count):
			return {"ok": false, "reason": I18nManager.t(
				"game.attack.need_arrow" if ammo_kind == "arrow" else "game.attack.need_bullet"),
				"cooldown": cooldown}
		var ranged_damage: float = damage + float(ammo.get("damage_bonus", 0.0))
		if ammo_kind == "arrow":
			ranged_damage *= 1.0 + get_accessory_bonus("arrow_damage")
		return {"ok": true, "ranged": true, "damage": ranged_damage, "cooldown": cooldown, "method": method,
			"damage_type": str(tool.get("damage_type", "physical")), "tool": tool,
			"pellets": pellet_count, "ammo": ammo.duplicate(true), "ammo_kind": ammo_kind}
	return {"ok": true, "attack_types": entries,
		"damage": (damage + float(_passive_stats.get("melee_damage", 0.0))) * get_global_damage_multiplier(),
		"cooldown": cooldown, "method": method}


func _fire_player_arrow(target: Node3D, ctx: Dictionary) -> void:
	## 远程点目标射击：弓用追踪箭矢（带重力），枪械用枪械弹道（多弹丸/散布）
	var tool: Dictionary = ctx.get("tool", {})
	var cfg: Dictionary = _weapon_projectile_config(tool, ctx)
	var origin: Vector3 = global_position + Vector3(0, 1.3, 0)
	var forward: Vector3 = get_aim_direction()
	var max_dist: float = float(ctx.get("attack_range", 0.0))
	if max_dist <= 0.0:
		max_dist = float(cfg.get("speed", 28.0)) * float(cfg.get("lifetime", 2.0))
	if bool(cfg.get("is_gun", false)):
		if target != null and is_instance_valid(target):
			var aim_to: Vector3 = (target.global_position + Vector3(0, 0.9, 0)) - origin
			if aim_to.length() > 0.01:
				forward = aim_to.normalized()
		var dirs: Array[Vector3] = _pellet_directions(forward, int(cfg.get("pellets", 1)), float(cfg.get("fan_deg", 0.0)), float(cfg.get("spread_deg", 0.0)))
		for d in dirs:
			_spawn_player_projectile(cfg, origin, d, null, ctx, max_dist)
		return
	var target_node: Node3D = target if target != null and is_instance_valid(target) else null
	var dirs2: Array[Vector3] = _pellet_directions(forward, int(cfg.get("pellets", 1)), float(cfg.get("fan_deg", 0.0)), float(cfg.get("spread_deg", 0.0)))
	for d in dirs2:
		_spawn_player_projectile(cfg, origin, d, target_node, ctx, max_dist)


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
		cancel_fishing("game.fishing.reel")
		return true
	if _fishing_state == FISHING_HOOKED:
		_catch_fish(fishing)
		return true
	if terrain_ref == null or terrain_ref.get_height(world_pos.x, world_pos.z) >= TerrainWorld.SEA_LEVEL - 0.1:
		return false	# 陆地：不消费点击，交给移动
	_fishing_tool = tool_v
	_fishing_state = FISHING_WAIT
	_fishing_wait_total = get_fishing_wait_time(fishing)
	_fishing_timer = _fishing_wait_total
	_fishing_hook_window = float(fishing.get("hook_window", 0.8))
	_fishing_progress = 0.0
	# 甩竿后角色定住（移动/跳跃/攻击会中断并判失败）
	velocity.x = 0.0
	velocity.z = 0.0
	_has_move_target = false
	_ensure_fishing_visual()
	if _fishing_visual != null:
		_fishing_visual.begin(Vector3(world_pos.x, TerrainWorld.SEA_LEVEL - 0.05, world_pos.z))
	_play_fishing_action("action.fish_cast")
	fishing_state_changed.emit(_fishing_state)
	fishing_progress_changed.emit(0.0)
	notify_toast.emit(I18nManager.t("game.fishing.cast"))
	return true


func _play_fishing_action(action_id: String) -> void:
	if _action_rig != null:
		_action_rig.play(action_id)
	if is_first_person and _fp_view != null:
		_fp_view.play_action(action_id)


func cancel_fishing(reason_key: String = "game.fishing.cancel_move") -> void:
	## 中断钓鱼（移动/跳跃/攻击/手动收竿）：判定本次失败并隐藏进度条
	if _fishing_state == FISHING_IDLE:
		return
	_fishing_state = FISHING_IDLE
	_fishing_timer = 0.0
	_fishing_progress = 0.0
	_stop_fishing_visual()
	fishing_state_changed.emit(_fishing_state)
	fishing_progress_changed.emit(0.0)
	notify_toast.emit(I18nManager.t(reason_key))


func _ensure_fishing_visual() -> void:
	if _fishing_visual != null and is_instance_valid(_fishing_visual):
		return
	_fishing_visual = FishingVisual.new()
	_fishing_visual.name = "FishingVisual"
	add_child(_fishing_visual)
	_fishing_visual.setup(self)


func _stop_fishing_visual() -> void:
	if _fishing_visual != null and is_instance_valid(_fishing_visual):
		_fishing_visual.stop()


func get_fishing_rod_tip() -> Vector3:
	## 鱼竿前端世界坐标：优先手持临时模型（快捷栏选中），其次右手装备模型
	var pivot: Node3D = null
	if _held_temp != null and is_instance_valid(_held_temp):
		pivot = _held_temp
	elif _held_right != null and is_instance_valid(_held_right):
		pivot = _held_right
	if pivot != null:
		for child in pivot.get_children():
			if child is Node3D:
				return (child as Node3D).to_global(Vector3(0, 1.05, 0))
	if _model != null and _model.hand_right != null:
		return _model.hand_right.global_position + get_aim_direction() * 0.5
	return global_position + Vector3(0, 1.4, 0)


func _update_fishing(delta: float) -> void:
	if _fishing_state == FISHING_WAIT:
		_fishing_timer -= delta
		_fishing_progress = clampf(1.0 - _fishing_timer / maxf(_fishing_wait_total, 0.001), 0.0, 1.0)
		fishing_progress_changed.emit(_fishing_progress)
		if _fishing_timer <= 0.0:
			_fishing_state = FISHING_HOOKED
			_fishing_timer = _fishing_hook_window
			_fishing_progress = 1.0
			fishing_state_changed.emit(_fishing_state)
			fishing_progress_changed.emit(1.0)
			_play_fishing_action("action.fish_reel")
			notify_toast.emit(I18nManager.t("game.fishing.hooked", {"seconds": "%.1f" % _fishing_hook_window}))
	elif _fishing_state == FISHING_HOOKED:
		_fishing_timer -= delta
		fishing_progress_changed.emit(clampf(_fishing_timer / maxf(_fishing_hook_window, 0.001), 0.0, 1.0))
		if _fishing_timer <= 0.0:
			cancel_fishing("game.fishing.escaped")


func _catch_fish(fishing: Dictionary) -> void:
	## 起竿结算：成功率 → 鱼/宝箱池按权重抽取；成功扣 1 耐久（失败也磨损 1 点）
	var result: Dictionary = roll_fishing_result(fishing)
	if not bool(result.get("success", false)):
		notify_toast.emit(I18nManager.t("game.fishing.failed"))
		_consume_durability()
		_fishing_state = FISHING_IDLE
		_fishing_progress = 0.0
		_stop_fishing_visual()
		fishing_state_changed.emit(_fishing_state)
		fishing_progress_changed.emit(0.0)
		return
	var picked: String = str(result.get("id", ""))
	if picked.is_empty():
		_fishing_state = FISHING_IDLE
		_fishing_progress = 0.0
		_stop_fishing_visual()
		fishing_state_changed.emit(_fishing_state)
		fishing_progress_changed.emit(0.0)
		return
	add_item(picked, 1)
	var item_v = DataRegistry.get_item(picked)
	var item_name: String = I18nManager.data_display_name(item_v, picked) if item_v is Dictionary else picked
	if str(result.get("kind", "fish")) == "treasure":
		notify_toast.emit(I18nManager.t("game.fishing.treasure", {"name": item_name}))
	else:
		notify_toast.emit(I18nManager.t("game.fishing.caught", {"name": item_name}))
	_consume_durability()
	_fishing_state = FISHING_IDLE
	_fishing_progress = 0.0
	_stop_fishing_visual()
	fishing_state_changed.emit(_fishing_state)
	fishing_progress_changed.emit(0.0)


func roll_fishing_result(fishing: Dictionary) -> Dictionary:
	## 钓鱼结算（无副作用，便于测试）：
	## success_chance 决定起竿是否成功；treasure_chance 决定走宝箱池还是鱼池；
	## fish_pool / treasure_pool 每项 weight 为占比（视觉上“每种鱼/物品的比例”）
	if randf() > clampf(float(fishing.get("success_chance", 1.0)), 0.0, 1.0):
		return {"success": false, "kind": "", "id": ""}
	var is_treasure: bool = randf() < clampf(float(fishing.get("treasure_chance", 0.0)), 0.0, 1.0)
	var pool: Array = []
	if is_treasure:
		var pool_v = fishing.get("treasure_pool", [])
		pool = pool_v if pool_v is Array else []
	if pool.is_empty():
		is_treasure = false
		var fish_v = fishing.get("fish_pool", fishing.get("pool", []))
		pool = fish_v if fish_v is Array else []
	var picked: String = _roll_fishing_pool(pool)
	return {"success": true, "kind": "treasure" if is_treasure else "fish", "id": picked}


func _roll_fishing_pool(pool: Array) -> String:
	## 按 weight 权重抽 1 项；空池/全 0 返回空串
	var total: float = 0.0
	for entry in pool:
		if entry is Dictionary:
			total += maxf(float((entry as Dictionary).get("weight", 1.0)), 0.0)
	if total <= 0.0:
		return ""
	var roll: float = randf() * total
	for entry in pool:
		if not (entry is Dictionary):
			continue
		roll -= maxf(float((entry as Dictionary).get("weight", 1.0)), 0.0)
		if roll <= 0.0:
			return str((entry as Dictionary).get("id", ""))
	return ""


func get_fishing_wait_time(fishing: Dictionary) -> float:
	## 单次甩竿等待时间（秒）：bite_min~bite_max 随机
	var t_min: float = float(fishing.get("bite_min", 8.0))
	var t_max: float = float(fishing.get("bite_max", t_min))
	return randf_range(minf(t_min, t_max), maxf(t_min, t_max))


func _update_warmth_buff(delta: float) -> void:
	## 暖茶保温倒计时
	if _warm_tea_timer <= 0.0:
		return
	_warm_tea_timer = maxf(0.0, _warm_tea_timer - delta)
	if _warm_tea_timer <= 0.0:
		_warm_tea_bonus = 0.0
		notify_toast.emit(I18nManager.t("game.buff.warm_tea_end"))


func _consume_durability() -> void:
	## 工具耐久（§6）：每次挥击 -1，归零后保留物品并标记损坏（不消失、不可再修理）
	if creative_mode:
		return		# 创意模式：工具不掉耐久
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
	if int(tool_data.get("durability", 100)) < 0:
		return		# 无限耐久工具（枪械等）：不初始化/不扣耐久
	if not slot.has("durability"):
		slot["durability"] = int(tool_data.get("durability", 100))
	if not slot.has("max_durability"):
		slot["max_durability"] = int(tool_data.get("max_durability", tool_data.get("durability", 100)))
	var cur: int = int(slot["durability"])
	if cur <= 0:
		return		# 已损坏：保留在格内，不再继续扣耐久
	cur -= 1
	slot["durability"] = cur
	inventory_changed.emit()
	if use_hand:
		equipment_changed.emit()
	if cur <= 0:
		var tool_name: String = I18nManager.data_display_name(tool_data, item_id)
		notify_toast.emit(I18nManager.t("game.tool.broken_kept", {"name": tool_name}))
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
	var total: Dictionary = {"strength": 0, "agility": 0, "speed": 0, "backpack": 0, "max_health": 0, "armor": 0, "defense": 0, "intelligence": 0, "ability": 0, "charisma": 0, "luck": 0}
	for t in talents:
		var data_v = DataRegistry.get_talent(str((t as Dictionary).get("id", "")))
		if not (data_v is Dictionary) or (data_v as Dictionary).is_empty():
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
	## 重算天赋派生：生命上限、背包格子数（护甲由 _recalc_equipment 统一汇总，配饰生命也在此并入）
	_refresh_max_hp()
	refresh_inventory_capacity()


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
## 弹药槽（2026-12-13）：箭筒只放箭、弹夹只放子弹；弓/枪从对应槽位消耗
const AMMO_SLOT_ARROW: String = "quiver"
const AMMO_SLOT_BULLET: String = "magazine"


func ammo_kind_of(item: Dictionary) -> String:
	## 弹药类别：优先数据 ammo_kind，其次按 ID 推断（箭矢 / 子弹）
	var declared: String = str(item.get("ammo_kind", ""))
	if declared != "":
		return declared
	if str(item.get("type", "")) != "ammo":
		return ""
	var item_id: String = str(item.get("id", ""))
	if item_id.find("arrow") >= 0:
		return "arrow"
	if item_id.find("bullet") >= 0 or item_id.find("ammo") >= 0 or item_id.find("shell") >= 0:
		return "bullet"
	return ""


func get_weapon_ammo_kind(tool: Dictionary) -> String:
	## 武器需要的弹药类别：数据 ammo_kind 优先；否则 tool.gun.* → bullet、tool.bow.* → arrow
	var declared: String = str(tool.get("ammo_kind", ""))
	if declared != "":
		return declared
	var tool_id: String = str(tool.get("id", ""))
	if tool_id.begins_with("tool.gun."):
		return "bullet"
	if tool_id.begins_with("tool.bow."):
		return "arrow"
	return ""


func get_equipped_ammo(kind: String) -> Dictionary:
	## 对应弹药槽中的弹药（数量 >0 才算可用）
	var slot: String = AMMO_SLOT_ARROW if kind == "arrow" else AMMO_SLOT_BULLET
	var item_v = equipment.get(slot, null)
	if not (item_v is Dictionary):
		return {}
	var item: Dictionary = item_v
	if item.is_empty() or ammo_kind_of(item) != kind:
		return {}
	if int(item.get("quantity", 1)) <= 0:
		return {}
	return item


func has_ammo(kind: String) -> bool:
	return not get_equipped_ammo(kind).is_empty()


func consume_ammo(kind: String, count: int = 1) -> bool:
	## 从箭筒/弹夹消耗弹药（创意模式不消耗）；打空后清空槽位
	if creative_mode:
		return true
	var item: Dictionary = get_equipped_ammo(kind)
	if item.is_empty() or int(item.get("quantity", 1)) < count:
		return false
	var slot: String = AMMO_SLOT_ARROW if kind == "arrow" else AMMO_SLOT_BULLET
	var left: int = int(item.get("quantity", 1)) - count
	if left > 0:
		item["quantity"] = left
	else:
		equipment.erase(slot)
	inventory_changed.emit()
	equipment_changed.emit()
	return true

func _slot_for_item(item: Dictionary) -> String:
	var item_type: String = str(item.get("type", ""))
	# 弹药：箭 → 箭筒；子弹 → 弹夹（两类槽位互不通用）
	if item_type == "ammo":
		match ammo_kind_of(item):
			"arrow":
				return AMMO_SLOT_ARROW
			"bullet":
				return AMMO_SLOT_BULLET
		return ""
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
	if item_type == "backpack" or str(item.get("category", "")) == "backpack":
		return "backpack"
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
	return _equip_into_slot(item, slot)


func equip_item_direct(item: Dictionary) -> bool:
	## 直接装备一个已从背包取出的物品（UI 拖拽入装备槽）：不消耗背包，原装备回背包
	var slot: String = _slot_for_item(item)
	if slot == "":
		return false
	return _equip_into_slot(item, slot)


func _equip_into_slot(item: Dictionary, slot: String) -> bool:
	var is_ammo: bool = str(item.get("type", "")) == "ammo"
	var equipped: Dictionary = item.duplicate(true)
	# 弹药槽保留整叠数量（箭筒/弹夹）；其它装备只装 1 件
	equipped["quantity"] = maxi(int(item.get("quantity", 1)), 1) if is_ammo else 1
	_init_item_durability(equipped)
	var previous: Dictionary = equipment.get(slot, {})
	equipment[slot] = equipped
	if previous is Dictionary and not (previous as Dictionary).is_empty():
		add_item(str((previous as Dictionary).get("id", "")), int((previous as Dictionary).get("quantity", 1)))
	_recalc_equipment()
	_apply_equipment_visuals()
	equipment_changed.emit()
	return true


func unequip_slot(slot: String) -> bool:
	var item: Dictionary = equipment.get(slot, {})
	if item.is_empty():
		return false
	# 卸下武器时先清攻击上下文引用；弹药整叠返还
	inv.store_item(item, maxi(int(item.get("quantity", 1)), 1))
	equipment[slot] = null
	equipment.erase(slot)
	_recalc_equipment()
	_apply_equipment_visuals()
	equipment_changed.emit()
	return true


func take_equipment_item(slot: String) -> Dictionary:
	## 从装备槽取下物品（不放入背包，供 UI 拖拽到背包/其它槽位）
	var item_v = equipment.get(slot, null)
	if not (item_v is Dictionary) or (item_v as Dictionary).is_empty():
		return {}
	var item: Dictionary = item_v
	equipment[slot] = null
	equipment.erase(slot)
	_recalc_equipment()
	_apply_equipment_visuals()
	equipment_changed.emit()
	return item


func merge_into_equipment(slot: String, item: Dictionary) -> int:
	## 把手上的同 ID 可堆叠物品并入装备槽（如箭矢/子弹），返回实际并入数量
	var existing_v = equipment.get(slot, null)
	if not (existing_v is Dictionary) or (existing_v as Dictionary).is_empty():
		return 0
	var existing: Dictionary = existing_v
	if str(existing.get("id", "")) != str(item.get("id", "")):
		return 0
	var max_stack: int = inv.get_max_stack(item)
	var current: int = int(existing.get("quantity", 1))
	var move: int = mini(max_stack - current, int(item.get("quantity", 1)))
	if move <= 0:
		return 0
	existing["quantity"] = current + move
	inventory_changed.emit()
	equipment_changed.emit()
	return move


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
	player_armor = float(int(bonus.get("armor", 0))) + equip_armor + get_skill_armor_bonus()
	_refresh_armor_set()
	_refresh_max_hp()
	refresh_inventory_capacity()


func _refresh_max_hp() -> void:
	## 生命上限 = status_attrs 配置（status.hp）+ 天赋 + 配饰（生命护符等），变化时同步当前 HP
	var old_max: float = max_hp
	var base_hp: float = PLAYER_MAX_HP
	var hp_cfg = DataRegistry.get_data("status_attrs", "status.hp")
	if hp_cfg is Dictionary and not (hp_cfg as Dictionary).is_empty():
		base_hp = float((hp_cfg as Dictionary).get("max_value", PLAYER_MAX_HP))
	max_hp = base_hp + float(int(get_talent_stat_bonus().get("max_health", 0))) + get_accessory_bonus("max_hp") \
		+ float(_passive_stats.get("max_hp", 0.0)) + get_skill_buff_sum("max_hp_bonus")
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
	if creative_mode:
		return		# 创意模式：防具不掉耐久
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


func get_temperature_mod() -> float:
	## 体感温度修正：单字段 `temperature_mod`（正=保暖 / 负=降温），装备 + 配饰
	## 负值装备只在高温时生效（active_above_c，缺省 cooling_active_above_c），避免冬天越穿越冷
	var cfg: Dictionary = _get_environment_cfg()
	var cooling_gate: float = float(cfg.get("cooling_active_above_c", 26.0))
	var total: float = 0.0
	for slot in ["head", "body_top", "body_bottom", "shoes"]:
		var item_v = equipment.get(slot, null)
		if not (item_v is Dictionary):
			continue
		var item: Dictionary = item_v
		if item.has("durability") and int(item.get("durability", 0)) <= 0:
			continue
		var mod: float = _item_temperature_mod(item)
		if mod < 0.0 and environment_temperature <= float(item.get("active_above_c", cooling_gate)):
			mod = 0.0
		total += mod
	var acc: float = get_accessory_bonus("temperature_mod") \
		+ get_accessory_bonus("warmth") - get_accessory_bonus("cooling")
	if acc < 0.0 and environment_temperature <= cooling_gate:
		acc = 0.0
	return total + acc


func _item_temperature_mod(item: Dictionary) -> float:
	## 单字段读取 + 旧存档/旧 MOD 兼容（warmth 正 / cooling 负）
	if item.has("temperature_mod"):
		return float(item.get("temperature_mod", 0.0))
	return float(item.get("warmth", 0.0)) - float(item.get("cooling", 0.0))


func get_warmth_bonus() -> float:
	## 兼容查询：保暖部分（正温度修正）
	return maxf(0.0, get_temperature_mod())


func get_cooling_bonus() -> float:
	## 兼容查询：降温部分（负温度修正的绝对值，已受高温门槛约束）
	return maxf(0.0, -get_temperature_mod())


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
	if durability <= 0:
		return {}		# 损坏（耐久为 0）不再可修理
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
	if max_dur <= 0 or int(item.get("durability", 0)) <= 0 or int(item.get("durability", 0)) >= max_dur:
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
	## 装备外观：颜色 + outfit_style 写入 CharacterModel 覆盖层；空装备即恢复创建时默认款
	if _model == null:
		return
	var overrides: Dictionary = {}
	_merge_armor_override(overrides, "body_top", "upper_color", "outfit_top")
	_merge_armor_override(overrides, "body_bottom", "lower_color", "outfit_bottom")
	_merge_armor_override(overrides, "shoes", "shoe_color", "outfit_shoes")
	_merge_armor_override(overrides, "head", "", "outfit_head")
	_equip_visual_overrides = overrides
	_model.set_equipment_visuals(overrides)
	_refresh_held_models()


func _merge_armor_override(target: Dictionary, slot: String, color_key: String, style_key: String) -> void:
	## 装备条目可能只存 id：先补全数据再取 color / outfit_style
	var item_v = equipment.get(slot, null)
	if not (item_v is Dictionary):
		return
	var item: Dictionary = item_v
	if item.is_empty():
		return
	var data: Dictionary = _resolved_item_data(item)
	if color_key != "":
		var color_v: Variant = data.get("color", null)
		if color_v is Array and (color_v as Array).size() >= 3:
			var arr: Array = color_v
			target[color_key] = Color(float(arr[0]), float(arr[1]), float(arr[2]))
	if data.has("outfit_style"):
		target[style_key] = int(data.get("outfit_style", 0))


func _refresh_held_models() -> void:
	## 手持模型：按握持档案决定渲染手（弓→左手、枪→右手双手），并刷新快捷栏临时手持
	if _model == null:
		return
	_refresh_held_slot("right_hand", true)
	_refresh_held_slot("left_hand", false)
	_refresh_temp_held()
	if _action_rig != null:
		var right_item: Dictionary = {}
		var left_item: Dictionary = {}
		var rv = equipment.get("right_hand", null)
		if rv is Dictionary:
			right_item = rv
		var lv = equipment.get("left_hand", null)
		if lv is Dictionary:
			left_item = lv
		if not _temp_item_data.is_empty():
			var temp_grip: Dictionary = _grip_for(_temp_item_data)
			if str(temp_grip.get("hand", "right")) == "right":
				right_item = _temp_item_data
			else:
				left_item = _temp_item_data
		_action_rig.set_held_items(right_item, left_item)
	_update_fp_view()


func _update_fp_view() -> void:
	## 第一人称视角模型刷新：与角色外观/装备覆盖层、快捷栏选中物品保持同步
	if _fp_view == null:
		return
	if _model != null:
		_fp_view.set_appearance(_model.appearance, _equip_visual_overrides)
	var item: Dictionary = get_hotbar_selected_item()
	if item.is_empty():
		var equipped = equipment.get("right_hand", {})
		if equipped is Dictionary:
			item = equipped
	if is_active_skill_item(item):
		_fp_view.show_orb(_skill_color(str(item.get("damage_type", "physical"))))
		return
	var data: Dictionary = _resolved_item_data(item)
	_fp_view.show_item(data, _grip_for(data))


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
		_held_right_id = ""
	else:
		_held_left = null
		_held_left_id = ""
	if new_id.is_empty():
		return
	var grip: Dictionary = _grip_for(item)
	var hand: String = str(grip.get("hand", "right" if is_right else "left"))
	# 左手被右手槽的弓占用时，盾牌暂不显示（弓卸下后自动恢复）
	if not is_right and hand == "left" and _held_right != null and _held_right_hand == "left":
		return
	var anchor: Node3D = _model.hand_left if hand == "left" else _model.hand_right
	if anchor == null:
		return
	var model: Node3D = PathResolver.load_model_for_data(_resolved_item_data(item))
	if model == null:
		return
	var pivot: Node3D = Node3D.new()
	pivot.name = "HeldItem"
	pivot.rotation_degrees = _profile_vec(grip.get("rotation", [-90.0, 0.0, 0.0]), Vector3(-90, 0, 0))
	anchor.add_child(pivot)
	model.position = Vector3(0, -float(grip.get("grip_height", 0.22)), 0)
	pivot.add_child(model)
	if is_right:
		_held_right = pivot
		_held_right_id = new_id
		_held_right_hand = hand
	else:
		_held_left = pivot
		_held_left_id = new_id


func _grip_for(item: Dictionary) -> Dictionary:
	var data: Dictionary = _resolved_item_data(item)
	if _action_rig != null:
		return _action_rig.get_grip(data)
	return {"hand": "right", "rotation": [-90.0, 0.0, 0.0], "grip_height": 0.22}


func _resolved_item_data(item: Dictionary) -> Dictionary:
	## 装备/快捷栏条目通常只存 id：补全 tools/items 数据以取得 model 字段
	if str(item.get("model", "")) != "":
		return item
	var item_id: String = str(item.get("id", ""))
	if item_id.is_empty():
		return item
	var data_v = DataRegistry.get_data("tools", item_id)
	if not (data_v is Dictionary) or (data_v as Dictionary).is_empty():
		data_v = DataRegistry.get_item(item_id)
	if not (data_v is Dictionary) or (data_v as Dictionary).is_empty():
		data_v = DataRegistry.get_data("buildings", item_id)
	if not (data_v is Dictionary) or (data_v as Dictionary).is_empty():
		return item
	var merged: Dictionary = (data_v as Dictionary).duplicate(true)
	for key in item.keys():
		merged[key] = item[key]
	return merged


func _profile_vec(value: Variant, fallback: Vector3) -> Vector3:
	if value is Array and (value as Array).size() >= 3:
		var arr: Array = value
		return Vector3(float(arr[0]), float(arr[1]), float(arr[2]))
	return fallback


func _refresh_temp_held() -> void:
	## 快捷栏选中物品手持：工具/武器/火把/食物/种子都显示；主动技能显示手心元素球
	for node in _temp_hidden:
		if node is Node3D and is_instance_valid(node):
			(node as Node3D).visible = true
	_temp_hidden.clear()
	if _held_temp != null and is_instance_valid(_held_temp):
		_held_temp.queue_free()
	_held_temp = null
	_held_temp_id = ""
	_temp_item_data = {}
	var item: Dictionary = get_hotbar_selected_item()
	# 切离主动技能时清除手心元素球
	if not is_active_skill_item(item):
		_clear_hand_fire()
	if _model == null:
		return
	if item.is_empty():
		return
	# 主动技能：手心血球常驻（与施法时同一特效，切换快捷栏即消失）
	if is_active_skill_item(item):
		if _held_right != null and _held_right_hand == "right":
			_held_right.visible = false
			_temp_hidden.append(_held_right)
		_spawn_hand_fire(_skill_color(str(item.get("damage_type", "physical"))))
		return
	# 其余物品：只要数据带 model 就手持（工具/武器/食物/种子/火把）
	var data: Dictionary = _resolved_item_data(item)
	if str(data.get("model", "")).is_empty():
		return
	var grip: Dictionary = _grip_for(data)
	var hand: String = str(grip.get("hand", "right"))
	# 同一物品已装备在该手 → 不重复显示
	var equipped_id: String = _held_right_id if hand == "right" else _held_left_id
	if equipped_id == str(item.get("id", "")):
		return
	# 隐藏该手原有装备，避免与快捷栏手持重叠
	if hand == "right":
		if _held_right != null:
			_held_right.visible = false
			_temp_hidden.append(_held_right)
	else:
		if _held_right != null and _held_right_hand == "left":
			_held_right.visible = false
			_temp_hidden.append(_held_right)
		if _held_left != null:
			_held_left.visible = false
			_temp_hidden.append(_held_left)
	var anchor: Node3D = _model.hand_left if hand == "left" else _model.hand_right
	if anchor == null:
		return
	var model: Node3D = PathResolver.load_model_for_data(data)
	if model == null:
		return
	var held_scale: float = float(data.get("held_scale", 1.0))
	if held_scale > 0.0:
		model.scale *= held_scale
	var pivot: Node3D = Node3D.new()
	pivot.name = "HeldTemp"
	pivot.rotation_degrees = _profile_vec(grip.get("rotation", [0.0, 0.0, 0.0]), Vector3.ZERO)
	anchor.add_child(pivot)
	model.position = Vector3(0, -float(grip.get("grip_height", 0.05)), 0)
	pivot.add_child(model)
	_held_temp = pivot
	_held_temp_id = str(item.get("id", ""))
	_temp_item_data = data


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


# ---------- 通用状态系统（§2.11 数据驱动：status_attrs 配置衰减/阶段效果/回复） ----------

func _init_status_system() -> void:
	## 从 status_attrs 配置初始化：bind 桥接内置字段，其余进通用容器；attr.* 走属性表
	_status_cfgs.clear()
	_generic_statuses.clear()
	_status_bind.clear()
	for cfg_v in DataRegistry.get_all("status_attrs"):
		if not (cfg_v is Dictionary):
			continue
		var cfg: Dictionary = cfg_v
		var sid: String = str(cfg.get("id", ""))
		if sid.is_empty():
			continue
		if sid.begins_with("attr."):
			# 属性表：从 attr.* 配置种子（数值型 default_value）；非数值属性（如系别字符串）不进属性表
			var dv = cfg.get("default_value", null)
			if dv is int or dv is float:
				attributes[sid.trim_prefix("attr.")] = int(dv)
			continue
		if not attributes.has("backpack"):
			attributes["backpack"] = 60
		_status_cfgs[sid] = cfg
		var bind: String = str(cfg.get("bind", ""))
		if bind != "":
			_status_bind[sid] = bind
		else:
			var max_v: float = float(cfg.get("max_value", 100.0))
			var min_v: float = float(cfg.get("min_value", 0.0))
			_generic_statuses[sid] = {
				"value": clampf(float(cfg.get("default_value", max_v)), min_v, max_v),
				"max": max_v,
			}


func _status_max(id: String) -> float:
	if id == "status.energy":
		return get_max_energy()
	if _status_cfgs.has(id):
		return float((_status_cfgs[id] as Dictionary).get("max_value", 100.0))
	return 100.0


func get_max_energy() -> float:
	## 异能能量上限：基础 100 + 被动「能量主宰」等加成
	return ENERGY_MAX + float(_passive_stats.get("max_energy", 0.0))


func get_status_max(id: String) -> float:
	return _status_max(id)


func get_status_value(id: String) -> float:
	## 状态当前值（bind 桥接内置字段，其余读通用容器）
	if _generic_statuses.has(id):
		return float((_generic_statuses[id] as Dictionary).get("value", 0.0))
	match str(_status_bind.get(id, "")):
		"hp":
			return hp
		"hunger":
			return hunger
		"thirst":
			return thirst
		"stamina":
			return stamina
		"energy":
			return energy
		"body_temperature":
			return body_temperature
	return 0.0


func _set_status_value(id: String, value: float) -> void:
	var max_v := _status_max(id)
	var min_v := 0.0
	if _status_cfgs.has(id):
		min_v = float((_status_cfgs[id] as Dictionary).get("min_value", 0.0))
	if _generic_statuses.has(id):
		(_generic_statuses[id] as Dictionary)["value"] = clampf(value, min_v, max_v)
		return
	match str(_status_bind.get(id, "")):
		"hp":
			hp = clampf(value, min_v, max_v)
		"hunger":
			hunger = clampf(value, min_v, max_v)
		"thirst":
			thirst = clampf(value, min_v, max_v)
		"stamina":
			stamina = clampf(value, min_v, max_v)
		"energy":
			energy = clampf(value, min_v, max_v)
		"body_temperature":
			body_temperature = clampf(value, min_v, max_v)


func add_status_value(id: String, delta_value: float) -> void:
	## 通用状态增减（消耗品/环境效果/MOD 接入点）
	_set_status_value(id, get_status_value(id) + delta_value)


func get_statuses_snapshot() -> Dictionary:
	## 存档快照：全部已配置状态当前值
	var out: Dictionary = {}
	for sid in _status_cfgs.keys():
		out[String(sid)] = get_status_value(String(sid))
	return out


func apply_statuses_snapshot(data: Dictionary) -> void:
	## 读档恢复：键为 status id 或 bind 名（旧存档 hunger/thirst 兼容）
	for sid in data.keys():
		var key := String(sid)
		if _status_cfgs.has(key):
			_set_status_value(key, float(data[sid]))
			continue
		for cfg_id in _status_bind.keys():
			if str(_status_bind[cfg_id]) == key:
				_set_status_value(String(cfg_id), float(data[sid]))
				break


func _attribute_effect_mult(effect_key: String) -> float:
	## attr.effects 通用属性加成：Σ (属性值 - 默认值) × 每点倍率（如 move_speed_mod 每点+2%）
	var mult: float = 1.0
	for cfg_v in DataRegistry.get_all("status_attrs"):
		if not (cfg_v is Dictionary):
			continue
		var cfg: Dictionary = cfg_v
		var aid: String = str(cfg.get("id", ""))
		if not aid.begins_with("attr."):
			continue
		var fx_v = cfg.get("effects", null)
		if not (fx_v is Dictionary):
			continue
		var mod: float = float((fx_v as Dictionary).get(effect_key, 0.0))
		if is_zero_approx(mod):
			continue
		var short: String = aid.trim_prefix("attr.")
		var default_v: float = float(cfg.get("default_value", 10.0))
		var attr_val_v = attributes.get(short, default_v)
		if not (attr_val_v is int or attr_val_v is float):
			continue
		mult += (float(attr_val_v) - default_v) * mod
	return maxf(mult, 0.05)


func _active_stage_effects(cfg: Dictionary) -> Dictionary:
	## 当前生效效果：stages 区间优先 → zero_effects（值≤0）→ root effects 常驻
	var value := get_status_value(str(cfg.get("id", "")))
	var stages_v = cfg.get("stages", null)
	if stages_v is Dictionary:
		for stage_name in (stages_v as Dictionary).keys():
			var stage_v = (stages_v as Dictionary)[stage_name]
			if not (stage_v is Dictionary):
				continue
			var stage: Dictionary = stage_v
			var rng_v = stage.get("range", null)
			if rng_v is Array and (rng_v as Array).size() == 2:
				if value >= float(rng_v[0]) and value <= float(rng_v[1]):
					var fx = stage.get("effects", {})
					return fx if fx is Dictionary else {}
	if value <= 0.0 and cfg.get("zero_effects", null) is Array:
		var out: Dictionary = {}
		for ze in cfg["zero_effects"]:
			if ze is Dictionary:
				out[str((ze as Dictionary).get("type", ""))] = (ze as Dictionary).get("value", 0.0)
		return out
	var root_v = cfg.get("effects", null)
	return root_v if root_v is Dictionary else {}


func _update_statuses(delta: float) -> void:
	## 衰减（decay_per=minute/second，按 疾跑/战斗/采集/普通 取倍率）+ 回复 + 阶段效果
	## （事件驱动：状态值有变化才广播 status_changed）
	var before: Dictionary = {}
	for sid_v in _status_cfgs.keys():
		before[String(sid_v)] = get_status_value(String(sid_v))
	_ambient_scan_timer -= delta
	if _ambient_scan_timer <= 0.0:
		_ambient_scan_timer = 0.5
		_ambient_scan_cache.clear()
	var moving: bool = Vector2(velocity.x, velocity.z).length() > 0.3
	var sprinting: bool = is_running or _sprint_timer > 0.0
	var combatting: bool = _attack_timer > 0.0 or is_action_busy()
	var time_scale: float = GameManager.game_time_scale
	for sid_v in _status_cfgs.keys():
		var sid: String = String(sid_v)
		var cfg: Dictionary = _status_cfgs[sid]
		# ① 衰减
		var rate := float(cfg.get("decay_rate", 0.0))
		if not is_zero_approx(rate):
			if sprinting and cfg.has("decay_rate_sprint"):
				rate = float(cfg["decay_rate_sprint"])
			elif combatting and cfg.has("decay_rate_combat"):
				rate = float(cfg["decay_rate_combat"])
			elif is_action_busy() and cfg.has("decay_rate_dig"):
				rate = float(cfg["decay_rate_dig"])
			var per: String = str(cfg.get("decay_per", "minute"))
			var per_second: float = rate / 60.0 if per == "minute" else rate
			if str(cfg.get("difficulty_key", "")) == "hunger_drain":
				per_second *= DifficultyManager.get_hunger_drain_mult()
			_set_status_value(sid, get_status_value(sid) - per_second * delta * time_scale)
		# ② 回复（regen_condition: always / idle）
		var regen := float(cfg.get("regen_rate", 0.0))
		if regen > 0.0:
			var cond: String = str(cfg.get("regen_condition", "always"))
			var can_regen: bool = cond == "always" or (cond == "idle" and not moving and not is_swimming and not is_climbing and not is_running)
			if can_regen:
				var rper: String = str(cfg.get("regen_per", "second"))
				var rps: float = regen if rper == "second" else regen / 60.0
				_set_status_value(sid, get_status_value(sid) + rps * delta * time_scale)
		# ③ 阶段/常驻/归零效果
		_update_status_effects(sid, cfg, delta)
		# ④ 环境触发（status.ambient：邻近敌人计数 / 血月之夜等条件 → 每秒增减）
		for trig_v in cfg.get("ambient", []):
			if trig_v is Dictionary and _ambient_trigger_met(trig_v):
				_set_status_value(sid, get_status_value(sid) + float(trig_v.get("per_second", 0.0)) * delta)
	_recompute_status_mults()
	# 兜底：没有任何配置绑定能量时（如异能 MOD 未启用），保留引擎默认回复
	if not _status_bind.values().has("energy") and not _status_cfgs.has("status.energy"):
		energy = minf(get_max_energy(), energy + ENERGY_REGEN * delta)
		energy_changed.emit(energy, get_max_energy())
	# 事件驱动：任一状态值变化才广播（HUD/面板按需刷新）
	for sid_v in _status_cfgs.keys():
		if not is_equal_approx(float(before[String(sid_v)]), get_status_value(String(sid_v))):
			status_changed.emit()
			return


func _ambient_trigger_met(trig: Dictionary) -> bool:
	## 环境触发条件（status.ambient 配置）：nearby_enemies（范围内匹配前缀敌人数）/ blood_moon
	var tkey: String = str(trig)
	if _ambient_scan_cache.has(tkey):
		return bool(_ambient_scan_cache[tkey])
	var result: bool = _ambient_trigger_met_eval(trig)
	_ambient_scan_cache[tkey] = result
	return result


func _ambient_trigger_met_eval(trig: Dictionary) -> bool:
	var t := str(trig.get("type", ""))
	if t == "nearby_enemies":
		var prefix := str(trig.get("enemy_prefix", ""))
		var radius := float(trig.get("radius", 15.0))
		var count_min := int(trig.get("count_min", 5))
		var count := 0
		for node in get_tree().get_nodes_in_group("npc3d"):
			if node is NPC3D and not (node as NPC3D).is_dead() \
					and str((node as NPC3D).npc_id).begins_with(prefix) \
					and (node as Node3D).global_position.distance_to(global_position) <= radius:
				count += 1
		return count >= count_min
	if t == "blood_moon":
		var sp: Node = get_tree().get_first_node_in_group("spawn_system")
		return sp != null and sp.has_method("is_blood_moon_night") and sp.is_blood_moon_night()
	return false


func get_regen_mult() -> float:
	## 生命回复速度倍率（status/buff 效果 regen_mult 乘积，如感染阶段 -10%/-30%）
	var mult := 1.0
	for eff_v in _status_stage_effects.values():
		if eff_v is Dictionary:
			mult *= clampf(float((eff_v as Dictionary).get("regen_mult", 1.0)), 0.0, 3.0)
	return mult


func get_screen_tint() -> Color:
	## 状态阶段屏幕着色（感染泛绿/泛红/变暗等 screen_tint 效果；阶段中取 alpha 最大者）
	var c := Color(0, 0, 0, 0)
	for eff_v in _status_stage_effects.values():
		if not (eff_v is Dictionary):
			continue
		var arr = (eff_v as Dictionary).get("screen_tint", null)
		if arr is Array and (arr as Array).size() >= 4:
			var sc := Color(float(arr[0]), float(arr[1]), float(arr[2]), float(arr[3]))
			if sc.a > c.a:
				c = sc
	return c


func _update_status_effects(sid: String, cfg: Dictionary, delta: float) -> void:
	## 单状态效果结算：hp_regen/hp_drain（interval 累计）、apply_buff、energy_regen、vision_mult、
	## regen_mult（回复衰减）、screen_tint（屏幕着色）、death/spawn_enemy（满值死亡与尸变）
	var eff: Dictionary = _active_stage_effects(cfg)
	_status_stage_effects[sid] = eff
	if eff.is_empty():
		_status_effect_acc.erase(sid)
		return
	var acc: Dictionary = _status_effect_acc.get(sid, {"hp_regen": 0.0, "hp_drain": 0.0, "apply_buff": 0.0})
	for key in ["hp_regen", "hp_drain"]:
		var rate := float(eff.get(key, 0.0))
		if is_zero_approx(rate) or creative_mode:
			continue
		var interval := maxf(float(eff.get(key + "_interval", eff.get("interval", 1.0))), 0.1)
		acc[key] = float(acc.get(key, 0.0)) + delta
		while float(acc[key]) >= interval:
			acc[key] = float(acc[key]) - interval
			if key == "hp_regen" and rate > 0.0:
				hp = clampf(hp + rate * get_regen_mult(), 0.0, max_hp)
				hp_changed.emit(hp, max_hp)
			elif key == "hp_drain" and rate > 0.0:
				hp = maxf(0.0, hp - rate)
				hp_changed.emit(hp, max_hp)
				if hp <= 0.0:
					died.emit()
	var buff_id := str(eff.get("apply_buff", ""))
	if buff_id != "" and not creative_mode:
		acc["apply_buff"] = float(acc.get("apply_buff", 0.0)) + delta
		var buff_interval := maxf(float(eff.get("apply_buff_interval", 1.0)), 0.5)
		while float(acc["apply_buff"]) >= buff_interval:
			acc["apply_buff"] = float(acc["apply_buff"]) - buff_interval
			apply_debuff(buff_id)
	var energy_regen := float(eff.get("energy_regen", 0.0))
	if not is_zero_approx(energy_regen) and not creative_mode:
		energy_regen *= (1.0 + float(_passive_stats.get("energy_regen_bonus", 0.0))) * get_skill_buff_product("energy_regen_mult", 1.0)
		energy = clampf(energy + energy_regen * delta, 0.0, get_max_energy())
		energy_changed.emit(energy, get_max_energy())
	if bool(eff.get("death", false)) and not creative_mode:
		# 满值死亡（如感染度 100 尸变）：死亡一次（+可选原地生成敌人），状态归零防重复
		if not _status_death_fired.has(sid):
			_status_death_fired[sid] = true
			hp = 0.0
			hp_changed.emit(hp, max_hp)
			died.emit()
			_set_status_value(sid, float(cfg.get("min_value", 0.0)))
			var spawn_id := str(eff.get("spawn_enemy", ""))
			if spawn_id != "":
				EventBus.emit("request_enemy_spawn", {"enemy_id": spawn_id, "position": global_position})
	elif _status_death_fired.has(sid):
		_status_death_fired.erase(sid)
	_status_effect_acc[sid] = acc


func _recompute_status_mults() -> void:
	## 状态阶段效果 + buff 效果聚合为实时倍率（速度/伤害/攻击间隔/视野）
	var spd := 1.0
	var dmg := 1.0
	var cd := 1.0
	var vis := 1.0
	for eff_v in _status_stage_effects.values():
		if not (eff_v is Dictionary):
			continue
		var eff: Dictionary = eff_v
		spd *= float(eff.get("speed_mult", 1.0))
		dmg *= float(eff.get("damage_mult", 1.0))
		cd *= float(eff.get("cooldown_mult", 1.0))
		vis *= float(eff.get("vision_mult", 1.0))
	for inst_v in _debuffs.values():
		if not (inst_v is Dictionary):
			continue
		var inst: Dictionary = inst_v
		var fx_v = inst.get("effects", null)
		if not (fx_v is Dictionary):
			continue
		var fx: Dictionary = fx_v
		var stacks := maxi(int(inst.get("stacks", 1)), 1)
		# speed_mod/damage_mod 已由 debuff 原有通道处理，这里只接新增词表
		cd *= clampf(1.0 + float(fx.get("cooldown_mod", 0.0)) * stacks, 0.2, 3.0)
		vis *= clampf(1.0 + float(fx.get("vision_mod", 0.0)) * stacks, 0.2, 3.0)
	_status_speed_mult = clampf(spd, 0.05, 3.0)
	_status_damage_mult = clampf(dmg, 0.05, 3.0)
	_status_cooldown_mult = clampf(cd, 0.2, 3.0)
	_status_vision_mult = clampf(vis, 0.2, 3.0)


func has_debuff_flag(flag: String) -> bool:
	## buff 效果标志查询（如 stealth=true / flags:["stealth"]，供 AI/玩法通用判断）
	if flag == "stealth" and has_skill_buff("stealth"):
		return true
	if flag == "invincible" and has_skill_buff("invincible"):
		return true
	for inst_v in _debuffs.values():
		if not (inst_v is Dictionary):
			continue
		var fx_v = (inst_v as Dictionary).get("effects", null)
		if not (fx_v is Dictionary):
			continue
		var fx: Dictionary = fx_v
		if bool(fx.get(flag, false)):
			return true
		var flags_v = fx.get("flags", null)
		if flags_v is Array and flag in (flags_v as Array):
			return true
	return false


func _attribute_effect_mining_bonus() -> float:
	## 采集/挖掘力属性加成：Σ (属性值-默认) × mining_power_mod（每点）
	var bonus: float = 0.0
	for cfg_v in DataRegistry.get_all("status_attrs"):
		if not (cfg_v is Dictionary):
			continue
		var cfg: Dictionary = cfg_v
		var aid: String = str(cfg.get("id", ""))
		if not aid.begins_with("attr."):
			continue
		var fx_v = cfg.get("effects", null)
		if not (fx_v is Dictionary):
			continue
		var mod: float = float((fx_v as Dictionary).get("mining_power_mod", 0.0))
		if is_zero_approx(mod):
			continue
		var default_v: float = float(cfg.get("default_value", 10.0))
		var attr_val_v = attributes.get(aid.trim_prefix("attr."), default_v)
		if not (attr_val_v is int or attr_val_v is float):
			continue
		bonus += (float(attr_val_v) - default_v) * mod
	return bonus


func _update_status(delta: float) -> void:
	## 状态引擎入口：创意模式恢复基准值；普通模式衰减/回复/阶段效果全由 status_attrs 配置驱动
	if creative_mode:
		for sid_v in _status_cfgs.keys():
			var cfg: Dictionary = _status_cfgs[sid_v]
			var bind: String = str(cfg.get("bind", ""))
			if bind == "hp" or bind == "body_temperature":
				continue
			_set_status_value(String(sid_v), float(cfg.get("default_value", _status_max(String(sid_v)))))
		status_changed.emit()
		return
	_update_statuses(delta)


func set_creative_mode(enabled: bool) -> void:
	## 调试面板创意模式开关（§12.4）：无限资源 / 无伤害 / 飞行；关闭恢复常规消耗
	creative_mode = enabled
	if enabled:
		energy = ENERGY_MAX
		hunger = 100.0
		thirst = 100.0
		stamina = 100.0
	hp = maxf(hp, 1.0)
	energy_changed.emit(energy, ENERGY_MAX)
	status_changed.emit()


func consume_food(item: Dictionary) -> void:
	## 使用食物/消耗品：效果读 item.food（内容体系 §8.1），缺失时回退旧默认 +30/+15/+5
	var food_v = item.get("food", null)
	var food: Dictionary = food_v if food_v is Dictionary else {}
	var hunger_gain: float = float(food.get("hunger", 30.0))
	var thirst_gain: float = float(food.get("thirst", 15.0))
	var hp_gain: float = float(food.get("hp", 5.0))
	var temp_mod: float = 0.0
	var radiation_note: String = ""
	if item.has("temperature_mod"):
		temp_mod = float(item.get("temperature_mod", 0.0))
	elif item.has("body_temp_bonus"):
		temp_mod = float(item.get("body_temp_bonus", 0.0))
	elif item.has("warmth_bonus"):
		temp_mod = float(item.get("warmth_bonus", 0.0))
	if not is_zero_approx(temp_mod):
		_body_temp_buff_offset = temp_mod
		_body_temp_buff_duration = float(item.get("temperature_duration",
			item.get("body_temp_duration", item.get("warmth_duration", 90.0))))
		_body_temp_buff_timer = _body_temp_buff_duration
		# 暖茶等保温饮品：额外获得“寒冷掉血减半”（旧字段 warmth_bonus 自动兼容）
		if bool(item.get("cold_damage_halved", false)) or item.has("warmth_bonus"):
			_warm_tea_bonus = temp_mod
			_warm_tea_duration = _body_temp_buff_duration
			_warm_tea_timer = _body_temp_buff_duration
	# 辐射抗性消耗品（抗辐射药/辐射花茶）：radiation_resist + radiation_resist_duration
	if item.has("radiation_resist"):
		_radiation_resist_value = clampf(float(item.get("radiation_resist", 0.0)), 0.0, 1.0)
		_radiation_resist_timer = float(item.get("radiation_resist_duration", 60.0))
		radiation_note = I18nManager.t("game.effect.radiation_resist", {"value": int(round(_radiation_resist_value * 100.0))})
	# 通用状态恢复映射：status.restore = { 食物字段: 倍率 }（如心情 mood，MOD 可扩展）
	for sid_v in _status_cfgs.keys():
		var s_cfg: Dictionary = _status_cfgs[sid_v]
		var restore_v = s_cfg.get("restore", null)
		if not (restore_v is Dictionary):
			continue
		var restore: Dictionary = restore_v
		var total_gain: float = 0.0
		for food_field in restore.keys():
			total_gain += float(food.get(String(food_field), 0.0)) * float(restore[food_field])
		if not is_zero_approx(total_gain):
			add_status_value(String(sid_v), total_gain)
	# 通用状态增减：item.status_delta = {status_id: ±数值}（腐肉感染+15、抗感染药-30、血清-60 等）
	var delta_v = item.get("status_delta", null)
	if delta_v is Dictionary:
		for sid2 in delta_v.keys():
			add_status_value(String(sid2), float(delta_v[sid2]))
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
	if not is_zero_approx(temp_mod):
		parts.append(I18nManager.t("game.effect.body_temp", {"value": "%+.1f" % temp_mod}))
	if not radiation_note.is_empty():
		parts.append(radiation_note)
	notify_toast.emit(I18nManager.t("game.food.consumed", {
		"verb": verb, "name": food_name, "effects": " ".join(parts),
	}))


func can_jump() -> bool:
	return creative_mode or can_afford_stamina(get_stamina_action_cost("jump_cost"))


func _consume_stamina_jump() -> void:
	if creative_mode:
		return		# 创意模式：跳跃不耗体力
	spend_stamina(get_stamina_action_cost("jump_cost"), false)


func _apply_fall_damage(fall_speed: float) -> void:
	## 摔落伤害（damage_type.falling，damage_types 配置 armor_scale=0）：阈值/系数在 worldgen.rules
	if creative_mode:
		return
	var rules_v = DataRegistry.get_data("worldgen", "worldgen.rules.default")
	var min_speed: float = 8.0
	var per_speed: float = 6.0
	if rules_v is Dictionary:
		min_speed = float((rules_v as Dictionary).get("fall_damage_min_speed", 8.0))
		per_speed = float((rules_v as Dictionary).get("fall_damage_per_speed", 6.0))
	if fall_speed <= min_speed:
		return
	var dmg: float = (fall_speed - min_speed) * per_speed
	if combat_system != null:
		combat_system.deal_damage(self, self, int(dmg), "falling")
	else:
		take_damage(dmg, self, "falling")


# ---------- 辐射（damage_type.radiation / buff.radiation_sick，apocalypse MOD） ----------

func apply_radiation_tick(raw_dps: float, delta: float, buff_id: String = "", buff_chance_per_sec: float = 0.0) -> void:
	## 辐射环境暴露（辐射花等）：按抗性折减后累计结算伤害；概率附加辐射病
	if creative_mode or raw_dps <= 0.0:
		return
	var dmg: float = raw_dps * delta * (1.0 - get_radiation_resist())
	_radiation_accum += dmg
	if _radiation_accum >= 1.0:
		var whole: int = int(_radiation_accum)
		_radiation_accum -= float(whole)
		if combat_system != null:
			combat_system.deal_damage(self, self, whole, "radiation")
		else:
			take_damage(float(whole), self, "radiation")
	if not buff_id.is_empty() and buff_chance_per_sec > 0.0 and randf() < buff_chance_per_sec * delta:
		apply_debuff(buff_id)


func get_radiation_resist() -> float:
	## 辐射抗性（0~0.9）：消耗品临时（radiation_resist 字段）+ 装备常驻（chitin_armor 等）
	var total: float = _radiation_resist_value if _radiation_resist_timer > 0.0 else 0.0
	for slot in equipment.keys():
		var item_v = equipment.get(slot, null)
		if not (item_v is Dictionary):
			continue
		var item: Dictionary = item_v
		var value: float = float(item.get("radiation_resist", 0.0))
		if is_zero_approx(value):
			var data_v = DataRegistry.get_item(str(item.get("id", "")))
			if data_v is Dictionary:
				value = float((data_v as Dictionary).get("radiation_resist", 0.0))
		total += value
	return clampf(total, 0.0, 0.9)


func get_combat_system() -> CombatSystem:
	return combat_system


func set_combat_system(system: CombatSystem) -> void:
	combat_system = system


# ---------- 背包（InventoryData 数据层 + 便捷接口） ----------

func add_item(item_id: String, count: int = 1) -> bool:
	## 按 items/tools/buildings 数据构建物品字典入包（堆叠语义在 InventoryData）；返回是否成功放入
	var item = DataRegistry.get_item(item_id)
	if not (item is Dictionary) or (item as Dictionary).is_empty():
		var tool_result = DataRegistry.get_data("tools", item_id)
		item = tool_result if tool_result is Dictionary else {}
	if not (item is Dictionary) or (item as Dictionary).is_empty():
		var building_result = DataRegistry.get_data("buildings", item_id)
		item = building_result if building_result is Dictionary else {}
	if not (item is Dictionary):
		item = {}
	item = item.duplicate(true)
	if str(item.get("id", "")) != item_id:
		item["id"] = item_id
	if str(item.get("name", "")) == "":
		item["name"] = item_id
	return inv.store_item(item, count) >= 0


func get_selected_tool() -> Dictionary:
	## 攻击上下文工具来源：快捷栏选中工具优先（选中即手持），未选中工具时用右手装备
	var slot: Dictionary = get_hotbar_selected_item()
	if not slot.is_empty():
		var item_id: String = str(slot.get("id", ""))
		if item_id.begins_with("tool."):
			var slot_data = DataRegistry.get_data("tools", item_id)
			return slot_data if slot_data is Dictionary else {}
	var hand: Dictionary = equipment.get("right_hand", {})
	if not hand.is_empty():
		var hand_result = DataRegistry.get_data("tools", str(hand.get("id", "")))
		if hand_result is Dictionary and not (hand_result as Dictionary).is_empty():
			return hand_result
		return hand
	return {}


func get_selected_cursor_kind() -> String:
	## 鼠标图标类型：手/斧/镐/鱼钩/剑/准星（数据可用 cursor_icon 覆盖）
	var item: Dictionary = get_hotbar_selected_item()
	if item.is_empty():
		return "hand"
	var declared: String = str(item.get("cursor_icon", ""))
	if declared != "":
		return declared
	var item_id: String = str(item.get("id", ""))
	var item_type: String = str(item.get("type", ""))
	var tool: Dictionary = get_selected_tool()
	if item_id.begins_with("tool.fishing_rod.") or item_id.begins_with("tool.rod.") \
			or item_type == "fishing_rod" or item_type == "rod":
		return "hook"
	if item_id.begins_with("tool.pickaxe.") or item_type == "pickaxe":
		return "pickaxe"
	if item_id.begins_with("tool.axe.") or item_id.begins_with("tool.battleaxe.") \
			or item_type == "axe" or item_type == "battleaxe":
		return "axe"
	if item_id.begins_with("tool.bow.") or item_id.begins_with("tool.gun.") \
			or item_type == "bow" or item_type == "gun" or str(tool.get("ammo_kind", "")) != "":
		return "crosshair"
	if not tool.is_empty() or item_type in ["sword", "spear", "warhammer", "tool", "weapon"]:
		return "sword"
	return "hand"


func get_selected_attack_range() -> float:
	## 鼠标图标可达半径：cursor_range > 武器 attack_range / reach_max；空手用近战距离
	var item: Dictionary = get_hotbar_selected_item()
	if item.is_empty():
		return ATTACK_RANGE
	if item.has("cursor_range"):
		return maxf(float(item.get("cursor_range", ATTACK_RANGE)), 0.5)
	var tool: Dictionary = get_selected_tool()
	if not tool.is_empty():
		if tool.has("cursor_range"):
			return maxf(float(tool.get("cursor_range", ATTACK_RANGE)), 0.5)
		var atk: float = float(tool.get("attack_range", 0.0))
		if atk <= 0.0:
			atk = float(tool.get("reach_max", 0.0))
		if atk > 0.0:
			return maxf(atk, 0.5)
	if bool(item.get("placeable", false)):
		return 4.0
	return ATTACK_RANGE


func get_selected_tool_slot() -> Dictionary:
	return get_hotbar_selected_item()


func consume_item(item_id: String, count: int = 1) -> bool:
	if creative_mode:
		return true		# 创意模式：物品不消耗
	return inv.consume_item(item_id, count)


func drop_hotbar_selected() -> Dictionary:
	## Q 丢弃当前快捷栏选中物品；技能物品受保护不可丢弃
	if inv.hotbar_index < 0 or inv.hotbar_index >= inv.hotbar.size():
		return {}
	var slot = inv.hotbar[inv.hotbar_index]
	if slot is Dictionary and InventoryData.is_protected_item(slot):
		notify_toast.emit(I18nManager.t("game.inventory.skill_protected"))
		return {}
	return inv.discard_slot(inv.hotbar_index, true)


func get_item_count(item_id: String) -> int:
	return inv.count_item(item_id)


func has_materials(costs: Array) -> bool:
	if creative_mode:
		return true		# 创意模式：制作/建造不校验材料
	for cost in costs:
		if get_item_count(str(cost.get("id", ""))) < int(cost.get("count", 1)):
			return false
	return true


func consume_materials(costs: Array) -> bool:
	if creative_mode:
		return true		# 创意模式：不扣材料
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


func get_hotbar_cooldown(index: int) -> Dictionary:
	## HUD 冷却扇形：返回 {remaining, total}；无冷却返回空字典
	if index < 0 or index >= inv.hotbar.size():
		return {}
	var slot = inv.hotbar[index]
	if not (slot is Dictionary) or (slot as Dictionary).is_empty():
		return {}
	var item: Dictionary = slot
	var item_id: String = str(item.get("id", ""))
	if item_id.is_empty():
		return {}
	if is_active_skill_item(item):
		var remaining: float = float(_skill_cooldowns.get(item_id, 0.0))
		if remaining <= 0.0:
			return {}
		var total: float = float(_skill_cooldown_totals.get(item_id, item.get("base_cooldown", remaining)))
		return {"remaining": remaining, "total": maxf(total, remaining)}
	if _item_cooldowns.has(item_id):
		var info: Dictionary = _item_cooldowns[item_id]
		if float(info.get("remaining", 0.0)) > 0.0:
			return info
	return {}


func is_active_skill_item(item: Dictionary) -> bool:
	## 主动技能物品判定（被动技能自动生效，不作为主动施放物品）
	if SkillResolver.is_passive(item):
		return false
	var category: String = str(item.get("category", ""))
	if category == "skill":
		return true
	return String(item.get("id", "")).begins_with("ability.") and String(item.get("type", "")) == "active"


# ---------- 异能施法（Phase 5 后期迁移，effects 数据驱动分发） ----------

func get_ability_snapshot() -> Dictionary:
	return {
		"awakened": ability_awakened,
		"affinity": ability_affinity,
		"level": ability_level,
		"exp": ability_exp,
		"skills": ability_skills.duplicate(),
		"rolls": ability_skill_rolls.duplicate(true),
	}


func apply_ability_snapshot(data: Dictionary) -> void:
	ability_awakened = bool(data.get("awakened", false))
	ability_affinity = str(data.get("affinity", ""))
	ability_level = maxi(0, int(data.get("level", 0)))
	ability_exp = maxf(0.0, float(data.get("exp", 0.0)))
	ability_skills.clear()
	var skills_v = data.get("skills", [])
	if skills_v is Array:
		for s in skills_v:
			ability_skills.append(str(s))
	ability_skill_rolls.clear()
	var rolls_v = data.get("rolls", {})
	if rolls_v is Dictionary:
		for sid in (rolls_v as Dictionary).keys():
			var r = (rolls_v as Dictionary)[sid]
			if r is Dictionary:
				ability_skill_rolls[str(sid)] = (r as Dictionary).duplicate(true)


func get_effective_skill_data(skill_item: Dictionary) -> Dictionary:
	## 异能实际生效数据：已觉醒且已记录该技能当前等级随机属性时，直接套用该随机属性值
	var eff: Dictionary = skill_item.duplicate(true)
	if not ability_awakened:
		return eff
	var sid: String = str(eff.get("id", ""))
	if sid == "" or not ability_skill_rolls.has(sid):
		return eff
	var roll_v = ability_skill_rolls[sid]
	if not (roll_v is Dictionary):
		return eff
	var roll: Dictionary = roll_v
	var dmg_mult: float = float(roll.get("damage", 1.0))
	var rng_mult: float = float(roll.get("range", 1.0))
	var aoe_mult: float = float(roll.get("aoe", 1.0))
	var cd_mult: float = float(roll.get("cooldown", 1.0))
	var heal_mult: float = float(roll.get("heal", 1.0))
	var shield_mult: float = float(roll.get("shield", 1.0))
	eff["base_damage"] = float(eff.get("base_damage", 0.0)) * dmg_mult
	eff["base_range"] = float(eff.get("base_range", 0.0)) * rng_mult
	eff["aoe"] = float(eff.get("aoe", 0.0)) * aoe_mult
	var base_cd: float = float(eff.get("base_cooldown", 3.0))
	eff["base_cooldown"] = maxf(0.01, base_cd * cd_mult)
	eff["heal_mult"] = heal_mult
	eff["shield_mult"] = shield_mult
	eff["ability_roll_applied"] = true
	return eff


# ---------- 异能技能效果引擎（数据驱动：worldgen.ability_skill_effects） ----------

func refresh_skill_passives() -> void:
	## 汇总已掌握被动技能加成（数据来自 worldgen.ability_skill_effects.passives）
	var stats: Dictionary = {
		"max_hp": 0.0, "armor": 0.0, "melee_damage": 0.0, "mining_power": 0.0,
		"hp_regen_pct": 0.0, "infection_resist": 0.0, "infection_decay_per_sec": 0.0,
		"heal_bonus": 0.0, "burn_duration_bonus": 0.0, "max_energy": 0.0,
		"energy_regen_bonus": 0.0, "move_speed_bonus": 0.0, "night_attr_bonus": 0.0,
		"inventory_slots": 0.0, "cooldown_armor": 0.0,
		"affinity_damage": {}, "affinity_range": {}, "affinity_cooldown": {},
		"affinity_crit": {}, "affinity_crit_damage": {}, "affinity_slow": {},
		"affinity_freeze": {}, "low_hp_thresholds": [],
	}
	var passives_cfg: Dictionary = SkillResolver.passives()
	for sid_v in ability_skills:
		var sid: String = str(sid_v)
		var pv = passives_cfg.get(sid, null)
		if not (pv is Dictionary):
			continue
		var p: Dictionary = pv
		var aff: String = str(p.get("affinity", ""))
		if aff != "":
			for map_key in ["crit_bonus", "crit_damage_bonus", "slow_bonus", "freeze_duration_bonus", "range_bonus"]:
				if p.has(map_key):
					var stat_name: String = {
						"crit_bonus": "affinity_crit", "crit_damage_bonus": "affinity_crit_damage",
						"slow_bonus": "affinity_slow", "freeze_duration_bonus": "affinity_freeze",
						"range_bonus": "affinity_range",
					}[map_key]
					var m: Dictionary = stats[stat_name]
					m[aff] = float(m.get(aff, 0.0)) + float(p[map_key])
		if p.has("affinity_bonus_affinity"):
			var aff_b: String = str(p.get("affinity_bonus_affinity", ""))
			if aff_b != "":
				var dm: Dictionary = stats["affinity_damage"]
				dm[aff_b] = float(dm.get(aff_b, 0.0)) + float(p.get("affinity_bonus_ratio", 0.0))
		if p.has("affinity_cooldown_affinity"):
			var aff_c: String = str(p.get("affinity_cooldown_affinity", ""))
			if aff_c != "":
				var cm: Dictionary = stats["affinity_cooldown"]
				cm[aff_c] = float(cm.get(aff_c, 0.0)) + float(p.get("affinity_cooldown_ratio", 0.0))
		if p.has("low_hp_thresholds") and p["low_hp_thresholds"] is Array:
			for row in (p["low_hp_thresholds"] as Array):
				(stats["low_hp_thresholds"] as Array).append(row)
		for k in p.keys():
			var key: String = str(k)
			if key in ["affinity", "affinity_bonus_affinity", "affinity_bonus_ratio", "affinity_cooldown_affinity",
					"affinity_cooldown_ratio", "low_hp_thresholds", "range_bonus",
					"crit_bonus", "crit_damage_bonus", "slow_bonus", "freeze_duration_bonus"]:
				continue
			if stats.has(key) and (p[k] is int or p[k] is float):
				stats[key] = float(stats[key]) + float(p[k])
	_passive_stats = stats
	_refresh_max_hp()
	_recalc_equipment()
	refresh_inventory_capacity()
	status_changed.emit()


func get_inventory_capacity() -> int:
	## 背包可用格子 = 属性「背包」(创建随机 30~60 + 天赋) + 背包装备栏物品 + 被动技能（次元口袋）
	var cap: int = int(attributes.get("backpack", 60)) + int(get_talent_stat_bonus().get("backpack", 0))
	var bp_v = equipment.get("backpack", null)
	if bp_v is Dictionary and not (bp_v as Dictionary).is_empty():
		cap += _item_inventory_slots(bp_v as Dictionary)
	cap += int(_passive_stats.get("inventory_slots", 0.0))
	return maxi(cap, 1)


func _item_inventory_slots(item: Dictionary) -> int:
	if item.has("inventory_slots"):
		return maxi(int(item.get("inventory_slots", 0)), 0)
	var data_v = DataRegistry.get_item(str(item.get("id", "")))
	if data_v is Dictionary:
		return maxi(int((data_v as Dictionary).get("inventory_slots", 0)), 0)
	return 0


func refresh_inventory_capacity() -> void:
	if inv == null:
		return
	inv.set_capacity(get_inventory_capacity())


func get_inventory_slots_bonus() -> int:
	## 装备/天赋/被动提供的额外背包格子（不含基础属性）
	return maxi(get_inventory_capacity() - int(attributes.get("backpack", 60)), 0)


func get_skill_armor_bonus() -> float:
	var total: float = float(_passive_stats.get("armor", 0.0))
	for b_v in _skill_buffs.values():
		var params_v = (b_v as Dictionary).get("params", {})
		if params_v is Dictionary:
			total += float((params_v as Dictionary).get("armor", 0.0))
	# 金刚不坏：冷却中护甲 +10
	if ability_skills.has("ability.body.diamond_body") \
			and float(_skill_cooldowns.get("ability.body.diamond_body", 0.0)) > 0.0:
		var body_params: Dictionary = SkillResolver.skill_params({"id": "ability.body.diamond_body"})
		total += float(body_params.get("cooldown_armor", 10.0))
	return total


func has_skill_buff(key: String) -> bool:
	return _skill_buffs.has(key) and float((_skill_buffs[key] as Dictionary).get("remaining", 0.0)) > 0.0


func get_skill_buff_params(key: String) -> Dictionary:
	if not _skill_buffs.has(key):
		return {}
	var pv = (_skill_buffs[key] as Dictionary).get("params", {})
	return pv if pv is Dictionary else {}


func get_skill_buff_sum(field: String) -> float:
	var total: float = 0.0
	for b_v in _skill_buffs.values():
		var params_v = (b_v as Dictionary).get("params", {})
		if params_v is Dictionary:
			total += float((params_v as Dictionary).get(field, 0.0))
	return total


func get_skill_buff_product(field: String, fallback: float = 1.0) -> float:
	var total: float = 1.0
	var found: bool = false
	for b_v in _skill_buffs.values():
		var params_v = (b_v as Dictionary).get("params", {})
		if params_v is Dictionary and (params_v as Dictionary).has(field):
			total *= float((params_v as Dictionary)[field])
			found = true
	return total if found else fallback


func _add_skill_buff(key: String, duration: float, params: Dictionary, skill: Dictionary, color: Color, desc: String = "") -> void:
	var dur: float = maxf(duration, 0.1)
	var display_name: String = I18nManager.data_display_name(skill, key)
	_skill_buffs[key] = {
		"remaining": dur, "duration": dur, "params": params, "display_name": display_name,
		"desc": desc, "color": color, "skill_id": str(skill.get("id", "")),
	}
	if key == "stealth":
		if _model != null and _model.has_method("set_fade"):
			_model.call("set_fade", 0.45)
	elif key == "max_hp_bonus":
		_refresh_max_hp()
	elif key == "armor":
		_recalc_equipment()
	status_changed.emit()


func _remove_skill_buff(key: String) -> void:
	if not _skill_buffs.has(key):
		return
	_skill_buffs.erase(key)
	if key == "stealth":
		if _model != null and _model.has_method("set_fade"):
			_model.call("set_fade", 1.0)
	elif key == "max_hp_bonus":
		_refresh_max_hp()
	elif key == "armor":
		_recalc_equipment()
	status_changed.emit()


func _update_skill_state(delta: float) -> void:
	## 技能增益计时、被动回血/感染衰减
	if not _skill_buffs.is_empty():
		for key_v in _skill_buffs.keys().duplicate():
			var key: String = str(key_v)
			if not _skill_buffs.has(key):
				continue
			var b: Dictionary = _skill_buffs[key]
			b["remaining"] = float(b.get("remaining", 0.0)) - delta
			if float(b["remaining"]) <= 0.0:
				_remove_skill_buff(key)
	# 被动回血（再生）
	var regen_pct: float = float(_passive_stats.get("hp_regen_pct", 0.0))
	if regen_pct > 0.0 and not creative_mode and hp > 0.0 and hp < max_hp:
		hp = minf(max_hp, hp + max_hp * regen_pct * delta)
		hp_changed.emit(hp, max_hp)
	# 被动抗感染：额外自然衰减
	var resist: float = float(_passive_stats.get("infection_resist", 0.0))
	var decay_rate: float = float(_passive_stats.get("infection_decay_per_sec", 0.0))
	if resist > 0.0 and decay_rate > 0.0 and get_status_value("status.infection") > 0.0:
		add_status_value("status.infection", -decay_rate * resist * delta)


func get_affinity_passive(affinity: String, stat_name: String, fallback: float = 0.0) -> float:
	var m_v = _passive_stats.get(stat_name, {})
	if m_v is Dictionary:
		return float((m_v as Dictionary).get(affinity, fallback))
	return fallback


func get_global_damage_multiplier() -> float:
	## 通用伤害倍率：狂化等增益 + 血怒低血被动 + 夜间属性被动
	var mult: float = get_skill_buff_product("damage_mult", 1.0)
	var hp_ratio: float = hp / maxf(max_hp, 0.001)
	var best_bonus: float = 0.0
	var thresholds_v = _passive_stats.get("low_hp_thresholds", [])
	if thresholds_v is Array:
		for row_v in (thresholds_v as Array):
			if row_v is Dictionary and hp_ratio <= float((row_v as Dictionary).get("hp_pct", 0.0)):
				best_bonus = maxf(best_bonus, float((row_v as Dictionary).get("damage_bonus", 0.0)))
	mult *= 1.0 + best_bonus
	if is_night:
		mult *= 1.0 + float(_passive_stats.get("night_attr_bonus", 0.0))
	return mult


func get_skill_damage_multiplier(skill: Dictionary, _target = null) -> float:
	var aff: String = SkillResolver.affinity(skill)
	var mult: float = get_global_damage_multiplier()
	mult *= 1.0 + get_affinity_passive(aff, "affinity_damage", 0.0)
	var ab_params: Dictionary = get_skill_buff_params("ability_boost")
	if not ab_params.is_empty() and str(ab_params.get("affinity", "")) == aff:
		mult *= 1.0 + float(ab_params.get("ratio", 0.0))
	return mult


func consume_stealth_multiplier(target = null) -> float:
	## 暗影潜行：攻击/技能命中时伤害倍率并在出手后解除
	if not has_skill_buff("stealth"):
		return 1.0
	var mult: float = float(get_skill_buff_params("stealth").get("stealth_mult", 2.0))
	_remove_skill_buff("stealth")
	SkillVfx.spawn_particles(get_parent(), global_position + Vector3(0, 1.0, 0), Color(0.4, 0.2, 0.6), 12, 3.0, 0.45)
	if target is Node3D:
		SkillVfx.spawn_ring(get_parent(), (target as Node3D).global_position, 1.2, Color(0.45, 0.2, 0.7), 0.35)
	return mult


func _roll_skill_crit(skill: Dictionary, params: Dictionary) -> float:
	var aff: String = SkillResolver.affinity(skill)
	var chance: float = float(params.get("crit_bonus", 0.0))
	var crit_bonus_skill: float = float(SkillResolver.param(skill, "crit_bonus", 0.0))
	chance = maxf(chance, crit_bonus_skill)
	chance += get_affinity_passive(aff, "affinity_crit", 0.0)
	if chance <= 0.0:
		return 1.0
	if randf() < clampf(chance, 0.0, 1.0):
		return 1.5 + get_affinity_passive(aff, "affinity_crit_damage", 0.0)
	return 1.0


func get_skill_cooldown_multiplier(skill: Dictionary) -> float:
	var aff: String = SkillResolver.affinity(skill)
	return clampf(1.0 - get_affinity_passive(aff, "affinity_cooldown", 0.0), 0.1, 1.0)


func _skill_effective_range(skill: Dictionary) -> float:
	var aff: String = SkillResolver.affinity(skill)
	return float(skill.get("base_range", 0.0)) * (1.0 + get_affinity_passive(aff, "affinity_range", 0.0))


func _skill_effective_aoe(skill: Dictionary) -> float:
	var aff: String = SkillResolver.affinity(skill)
	return float(skill.get("aoe", 0.0)) * (1.0 + get_affinity_passive(aff, "affinity_range", 0.0))


func _is_zombie_npc(npc: NPC3D) -> bool:
	if npc == null:
		return false
	var race: String = str(npc.enemy_data.get("race", "")).to_lower()
	var nid: String = str(npc.npc_id).to_lower()
	var nname: String = str(npc.npc_name)
	return race.contains("zombie") or nid.begins_with("enemy.zombie") or nname.contains("僵尸") or nname.contains("丧尸") or nname.contains("Zombie")


func _is_mechanical_npc(npc: NPC3D) -> bool:
	if npc == null:
		return false
	var race: String = str(npc.enemy_data.get("race", "")).to_lower()
	var nid: String = str(npc.npc_id).to_lower()
	var nname: String = str(npc.npc_name).to_lower()
	for kw in ["mech", "golem", "robot", "automaton", "overseer", "机械", "魔像", "傀儡"]:
		if race.contains(kw) or nid.contains(kw) or nname.contains(kw):
			return true
	return false


func on_skill_lifesteal(amount: float) -> void:
	if amount <= 0.0 or creative_mode or hp <= 0.0:
		return
	hp = minf(max_hp, hp + amount)
	hp_changed.emit(hp, max_hp)
	SkillVfx.spawn_particles(get_parent(), global_position + Vector3(0, 1.0, 0), Color(0.4, 0.9, 0.45), 8, 1.8, 0.4, 1.0)


func deal_skill_effect_damage(target, amount: float, damage_type: String, params: Dictionary) -> float:
	## 技能伤害统一出口：克制倍率/斩杀/穿甲/吸血 + CombatSystem 钩子；返回实际造成伤害
	if target == null or not is_instance_valid(target):
		return 0.0
	var amt: float = amount
	if target is NPC3D:
		var npc: NPC3D = target as NPC3D
		if npc.is_dead():
			return 0.0
		if params.has("anti_zombie_mult") and _is_zombie_npc(npc):
			amt *= float(params["anti_zombie_mult"])
		if params.has("anti_mechanical_mult") and _is_mechanical_npc(npc):
			amt *= float(params["anti_mechanical_mult"])
		var execute_pct: float = float(params.get("execute_threshold", 0.0))
		if execute_pct > 0.0 and npc.hp / maxf(npc.max_hp, 0.001) <= execute_pct:
			amt = maxf(amt, npc.hp + 1.0)
	var before: float = target.hp if target is NPC3D else 0.0
	var pen: float = clampf(float(params.get("armor_pen", 0.0)), 0.0, 1.0)
	if combat_system != null:
		combat_system.deal_damage(self, target, int(maxf(amt, 1.0)), damage_type, pen)
	elif target.has_method("take_damage"):
		target.take_damage(amt, self, damage_type, pen)
	var dealt: float = maxf(before - float(target.hp), 0.0) if target is NPC3D else amt
	var steal: float = float(params.get("lifesteal_ratio", 0.0))
	if steal > 0.0 and dealt > 0.0:
		on_skill_lifesteal(dealt * steal)
	return dealt


func _skill_hit_npc(skill: Dictionary, npc: NPC3D, effects: Array, base_power: float, params: Dictionary, dir: Vector3, color: Color) -> void:
	if npc == null or not is_instance_valid(npc) or npc.is_dead():
		return
	var dtype: String = str(skill.get("damage_type", "physical"))
	if dtype == "":
		dtype = "physical"
	var dir_flat: Vector3 = dir
	dir_flat.y = 0.0
	if dir_flat.length_squared() < 0.0001:
		dir_flat = npc.global_position - global_position
		dir_flat.y = 0.0
	dir_flat = dir_flat.normalized() if dir_flat.length_squared() > 0.0001 else Vector3.FORWARD
	if base_power > 0.0:
		var amount: float = base_power * get_skill_damage_multiplier(skill, npc) * _roll_skill_crit(skill, params)
		amount *= consume_stealth_multiplier(npc)
		if bool(params.get("double_vs_frozen", false)) and npc.has_skill_status("frozen"):
			amount *= 2.0
		deal_skill_effect_damage(npc, amount, dtype, params)
	# 状态/控制/击退等效果（伤害后结算，便于斩杀/易伤顺序一致）
	for eff_v in effects:
		apply_skill_effect_to_npc(npc, skill, str(eff_v), dir_flat, false)
	SkillVfx.spawn_sphere_burst(get_parent(), npc.global_position + Vector3(0, 1.0, 0), 0.55, color, 0.28)


func apply_skill_effect_to_npc(npc: NPC3D, skill: Dictionary, effect: String, dir: Vector3, is_tick: bool = false) -> void:
	if npc == null or not is_instance_valid(npc) or npc.is_dead():
		return
	var ep: Dictionary = SkillResolver.effect_params(effect, skill)
	var skill_params: Dictionary = SkillResolver.skill_params(skill)
	var flat_dir: Vector3 = dir
	flat_dir.y = 0.0
	if flat_dir.length_squared() > 0.0001:
		flat_dir = flat_dir.normalized()
	match effect:
		"frozen":
			var dur: float = float(ep.get("duration", 3.0)) + get_affinity_passive("ice", "affinity_freeze", 0.0)
			npc.apply_skill_status("frozen", dur, 0.0, self, {})
		"root":
			npc.apply_skill_status("root", float(ep.get("duration", 3.0)), 0.0, self, {})
		"stun":
			npc.apply_skill_status("stun", float(ep.get("duration", 1.5)), 0.0, self, {})
		"slow":
			var ratio: float = float(ep.get("ratio", 0.5))
			ratio = clampf(ratio * (1.0 + get_affinity_passive("ice", "affinity_slow", 0.0)), 0.0, 0.95)
			npc.apply_skill_status("slow", float(ep.get("duration", 5.0)), ratio, self, {})
		"petrified":
			npc.apply_skill_status("petrified", float(ep.get("duration", 5.0)), float(ep.get("amplify", 0.5)), self, {})
		"vulnerable":
			npc.apply_skill_status("vulnerable", float(ep.get("duration", 5.0)), float(ep.get("amplify", 0.5)), self, {})
		"curse":
			npc.apply_skill_status("curse", float(ep.get("duration", 5.0)), float(ep.get("damage_mult", 0.85)), self, {})
		"banish":
			npc.apply_skill_status("banish", float(ep.get("duration", 5.0)), 0.0, self, {"stun": float(ep.get("stun", 2.0))})
		"vision_reduce":
			npc.apply_skill_status("vision_reduce", float(ep.get("duration", 6.0)), float(ep.get("ratio", 0.5)), self, {})
		"silence":
			npc.apply_skill_status("silence", float(ep.get("duration", 5.0)), 0.0, self, {})
		"control":
			npc.apply_skill_status("control", float(ep.get("duration", 5.0)), 0.0, self, {})
		"burning", "poison", "dot":
			var dot_dur: float = float(ep.get("duration", 5.0))
			if effect == "burning":
				dot_dur += float(_passive_stats.get("burn_duration_bonus", 0.0))
			var dtype: String = str(ep.get("damage_type", "magic"))
			if skill_params.has("dot_damage_type"):
				dtype = str(skill_params["dot_damage_type"])
			npc.apply_skill_status(effect, dot_dur, 0.0, self, {
				"dps": float(ep.get("dps", 5.0)) * get_skill_damage_multiplier(skill, null),
				"damage_type": dtype,
				"lifesteal": float(skill_params.get("lifesteal_ratio", 0.0)) if effect == "dot" else 0.0,
			})
		"knockback":
			if not is_tick:
				npc.apply_skill_knockback(flat_dir, float(ep.get("force", 8.0)), false)
		"knockup":
			if not is_tick:
				npc.apply_skill_status("stun", float(ep.get("stun", 0.8)), 0.0, self, {})
				npc.apply_skill_knockback(flat_dir, float(ep.get("force", 8.0)), true)
		"interrupt":
			if npc.has_method("_clear_pending_skill"):
				npc.call("_clear_pending_skill")
			var stun_d: float = float(SkillResolver.param(skill, "stun_duration", 1.0))
			if stun_d > 0.0 and not is_tick:
				npc.apply_skill_status("stun", stun_d, 0.0, self, {})
		"throw":
			if not is_tick:
				npc.apply_skill_status("stun", float(SkillResolver.effect_params("stun", skill).get("duration", 1.0)), 0.0, self, {})
				npc.apply_skill_knockback(flat_dir, float(skill_params.get("knockback_force", 6.0)), true)
		_:
			pass


func _skill_has_hostile_effect(effects: Array) -> bool:
	for eff_v in effects:
		if str(eff_v) in ["root", "frozen", "stun", "slow", "petrified", "vulnerable", "curse", "banish",
				"vision_reduce", "silence", "control", "burning", "poison", "dot", "knockback", "knockup",
				"interrupt", "execute", "double_damage", "anti_zombie", "anti_mechanical", "armor_penetration",
				"crit_boost", "lifesteal", "piercing", "chain", "reveal_info", "throw", "infection"]:
			return true
	return false


func _apply_skill_self_effects(skill: Dictionary, effects: Array, _params: Dictionary) -> void:
	var color: Color = SkillResolver.color_for(skill)
	var heal_mult: float = float(skill.get("heal_mult", 1.0))
	var shield_mult: float = float(skill.get("shield_mult", 1.0))
	var heal_bonus: float = 1.0 + float(_passive_stats.get("heal_bonus", 0.0))
	for eff_v in effects:
		var effect: String = str(eff_v)
		var ep: Dictionary = SkillResolver.effect_params(effect, skill)
		match effect:
			"heal", "heal_aoe":
				var ratio: float = float(ep.get("ratio", 0.3)) * heal_mult * heal_bonus
				var heal_amt: float = max_hp * ratio
				hp = minf(max_hp, hp + heal_amt)
				hp_changed.emit(hp, max_hp)
				SkillVfx.spawn_ring(get_parent(), global_position, float(skill.get("aoe", 0.0)) if effect == "heal_aoe" and float(skill.get("aoe", 0.0)) > 0.0 else 1.2, Color(0.45, 0.95, 0.55), 0.55)
				SkillVfx.spawn_particles(get_parent(), global_position + Vector3(0, 0.6, 0), Color(0.5, 1.0, 0.6), 18, 2.4, 0.8, 1.5)
			"cleanse":
				clear_debuffs()
				SkillVfx.spawn_ring(get_parent(), global_position, 1.6, Color(0.85, 1.0, 0.75), 0.5)
			"infection_down":
				add_status_value("status.infection", -float(SkillResolver.param(skill, "infection_down", 15.0)))
			"armor":
				var armor_val: float = float(ep.get("armor", 40.0))
				var dur_a: float = float(ep.get("duration", 8.0)) * shield_mult
				_add_skill_buff("armor", dur_a, {"armor": armor_val}, skill, color, I18nManager.t("ui.tooltip.armor", {"value": int(armor_val)}))
				_shield_timer = maxf(_shield_timer, dur_a)
				SkillVfx.spawn_bubble_on(self, color, dur_a, 0.9)
			"shield":
				var dur_s: float = float(ep.get("duration", 8.0)) * shield_mult
				_shield_timer = maxf(_shield_timer, dur_s)
				_add_skill_buff("shield_meta", dur_s, {"shield": 1.0}, skill, color)
				SkillVfx.spawn_bubble_on(self, color, dur_s, 0.9)
			"speed_boost", "haste", "swift":
				var dur_sp: float = float(ep.get("duration", 6.0)) * shield_mult
				_add_skill_buff("speed_boost", dur_sp, {"speed_mult": float(ep.get("speed_mult", 1.5))}, skill, color)
				if SkillResolver.skill_params(skill).has("attack_speed_mult"):
					_add_skill_buff("attack_speed", dur_sp, {"attack_speed_mult": float(SkillResolver.param(skill, "attack_speed_mult", 1.5))}, skill, color)
				SkillVfx.spawn_ring(get_parent(), global_position, 1.2, color, 0.4)
				SkillVfx.spawn_particles(get_parent(), global_position + Vector3(0, 0.5, 0), color, 10, 2.2, 0.5, 1.0)
			"attack_speed_boost":
				var dur_as: float = float(ep.get("duration", 4.0)) * shield_mult
				_add_skill_buff("attack_speed", dur_as, {"attack_speed_mult": float(ep.get("attack_speed_mult", 1.5))}, skill, color)
			"damage_boost":
				var dur_d: float = float(ep.get("duration", 8.0)) * shield_mult
				_add_skill_buff("damage_boost", dur_d, {"damage_mult": 1.0 + float(ep.get("ratio", 0.5))}, skill, color)
				SkillVfx.spawn_bubble_on(self, color, 0.6, 0.95)
			"damage_taken_up":
				var dur_dt: float = float(ep.get("duration", 8.0)) * shield_mult
				_add_skill_buff("damage_taken_up", dur_dt, {"damage_taken_mult": 1.0 + float(ep.get("ratio", 0.3))}, skill, color)
			"invincible":
				var dur_i: float = float(ep.get("duration", 3.0)) * shield_mult
				_add_skill_buff("invincible", dur_i, {}, skill, color)
				SkillVfx.spawn_bubble_on(self, Color(1.0, 0.9, 0.5), dur_i, 0.95)
			"invisible":
				var dur_inv: float = float(ep.get("duration", 5.0)) * shield_mult
				_add_skill_buff("stealth", dur_inv, {"stealth_mult": float(SkillResolver.param(skill, "stealth_damage_mult", 2.0))}, skill, color)
				SkillVfx.spawn_sphere_burst(get_parent(), global_position + Vector3(0, 0.9, 0), 1.0, color, 0.4)
			"reflect":
				var dur_r: float = float(ep.get("duration", 6.0)) * shield_mult
				_add_skill_buff("reflect", dur_r, {"ratio": float(ep.get("ratio", 0.3))}, skill, color)
				SkillVfx.spawn_bubble_on(self, Color(0.65, 0.9, 1.0), dur_r, 0.9)
			"slow_attacker":
				var dur_sa: float = float(ep.get("duration", 8.0)) * shield_mult
				_add_skill_buff("slow_attackers", dur_sa, {"ratio": float(ep.get("ratio", 0.5))}, skill, color)
			"immune_control":
				var dur_ic: float = float(ep.get("duration", 6.0)) * shield_mult
				_add_skill_buff("immune_control", dur_ic, {}, skill, color)
				SkillVfx.spawn_bubble_on(self, Color(0.8, 0.55, 1.0), dur_ic, 0.9)
			"flight":
				var dur_fl: float = float(ep.get("duration", 5.0)) * shield_mult
				_add_skill_buff("flight", dur_fl, {}, skill, color)
				SkillVfx.spawn_ring(get_parent(), global_position, 1.6, Color(0.75, 1.0, 0.85), 0.5)
			"hp_boost":
				var dur_hb: float = float(ep.get("duration", 30.0)) * shield_mult
				_add_skill_buff("max_hp_bonus", dur_hb, {"max_hp_bonus": float(ep.get("max_hp", 30.0))}, skill, color)
				SkillVfx.spawn_particles(get_parent(), global_position + Vector3(0, 0.8, 0), Color(0.55, 1.0, 0.6), 14, 2.2, 0.8, 1.2)
			"energy_regen_boost":
				var dur_er: float = float(SkillResolver.param(skill, "energy_duration", 8.0)) * shield_mult
				_add_skill_buff("energy_regen", dur_er, {"energy_regen_mult": float(SkillResolver.param(skill, "energy_regen_mult", 3.0))}, skill, color)
			_:
				pass


func _skill_dir_to(target_pos: Vector3) -> Vector3:
	var d: Vector3 = target_pos - global_position
	d.y = 0.0
	if d.length_squared() < 0.0001:
		return get_aim_direction()
	return d.normalized()


func _npcs_in_radius(center: Vector3, radius: float, exclude: Array = []) -> Array:
	var out: Array = []
	if get_tree() == null:
		return out
	for node in get_tree().get_nodes_in_group("npc3d"):
		if not (node is NPC3D) or exclude.has(node):
			continue
		var npc: NPC3D = node as NPC3D
		if npc.is_dead():
			continue
		var d: Vector3 = npc.global_position - center
		if Vector2(d.x, d.z).length() <= radius:
			out.append(npc)
	return out


func _nearest_npc_to(pos: Vector3, radius: float, exclude: Array = []) -> NPC3D:
	var best: NPC3D = null
	var best_dist: float = radius
	if get_tree() == null:
		return null
	for node in get_tree().get_nodes_in_group("npc3d"):
		if not (node is NPC3D) or exclude.has(node):
			continue
		var npc: NPC3D = node as NPC3D
		if npc.is_dead():
			continue
		var d: Vector3 = npc.global_position - pos
		var flat: float = Vector2(d.x, d.z).length()
		if flat <= best_dist:
			best_dist = flat
			best = npc
	return best


func _spawn_skill_zone(skill: Dictionary, zone_cfg: Dictionary, color: Color, dir: Vector3, target_pos: Vector3) -> void:
	var params: Dictionary = SkillResolver.skill_params(skill)
	var follow: bool = bool(zone_cfg.get("follow_caster", false))
	var range_v: float = _skill_effective_range(skill)
	var center: Vector3 = target_pos
	if follow or (range_v <= 0.0 and not bool(params.get("aoe_at_target", false))):
		center = global_position
	var parent: Node = get_parent()
	if parent == null:
		return
	var zone: SkillZone3D = SkillZone3D.new()
	parent.add_child(zone)
	zone.setup(self, skill, zone_cfg, color, dir, center)


func _spawn_aoe_visual(skill: Dictionary, center: Vector3, radius: float, color: Color) -> void:
	var anim: String = str(skill.get("animation", ""))
	SkillVfx.spawn_ring(get_parent(), center, maxf(radius, 1.2), color, 0.5)
	SkillVfx.spawn_explosion(get_parent(), center, maxf(radius * 0.65, 1.0), color)
	if anim == "meteor":
		SkillVfx.spawn_meteor(get_parent(), center, radius, color)
	elif anim == "rockfall":
		SkillVfx.spawn_rocks(get_parent(), center, radius, color)
	elif anim == "earth_spike" or anim == "earthquake" or anim == "earth_fury" or anim == "rock_armor":
		SkillVfx.spawn_vines(get_parent(), center, radius * 0.75, Color(0.75, 0.58, 0.35), 0.6)
	elif anim == "forest_fury" or anim == "tree_realm" or anim == "thorn_wall" or anim == "rapid_growth" or anim == "life_bloom":
		SkillVfx.spawn_vines(get_parent(), center, radius * 0.75, Color(0.35, 0.85, 0.35), 0.7)
	elif anim == "absolute_zero" or anim == "frozen_domain" or anim == "blizzard":
		SkillVfx.spawn_vines(get_parent(), center, radius * 0.6, Color(0.65, 0.9, 1.0), 0.6)
	elif anim == "lightning_strike" or anim == "divine_punishment" or anim == "thunder_fury" or anim == "storm_field" or anim == "emp":
		for i in 3:
			var off: Vector3 = Vector3(randf_range(-radius, radius), 0, randf_range(-radius, radius)) * 0.6
			SkillVfx.spawn_lightning_arc(get_parent(), center + off + Vector3(0, 5.0, 0), center + off + Vector3(0, 0.3, 0), color, 0.32)
	else:
		SkillVfx.spawn_pillar(get_parent(), center, radius * 0.35, 2.6, color, 0.5)
		SkillVfx.spawn_particles(get_parent(), center + Vector3(0, 0.6, 0), color, 18, 4.5, 0.6)


func _skill_cast_aoe(skill: Dictionary, effects: Array, damage: float, center: Vector3, target_node: Node3D, params: Dictionary) -> void:
	var color: Color = SkillResolver.color_for(skill)
	var radius: float = _skill_effective_aoe(skill)
	_spawn_aoe_visual(skill, center, radius, color)
	var targets: Array = _npcs_in_radius(center, radius)
	if target_node is NPC3D and not (target_node as NPC3D).is_dead() and not targets.has(target_node):
		var td: Vector3 = (target_node as Node3D).global_position - center
		if Vector2(td.x, td.z).length() <= radius + 0.8:
			targets.append(target_node)
	for node_v in targets:
		var npc: NPC3D = node_v as NPC3D
		_skill_hit_npc(skill, npc, effects, damage, params, npc.global_position - global_position, color)


func _skill_cast_strike(skill: Dictionary, effects: Array, damage: float, target_pos: Vector3, target_node: Node3D, params: Dictionary) -> void:
	var color: Color = SkillResolver.color_for(skill)
	var anim: String = str(skill.get("animation", ""))
	var radius: float = _skill_effective_aoe(skill)
	if radius <= 0.0:
		radius = 1.5
	var targets: Array = []
	if target_node is NPC3D and not (target_node as NPC3D).is_dead():
		targets.append(target_node)
	else:
		targets = _npcs_in_radius(target_pos, radius)
	SkillVfx.spawn_ring(get_parent(), target_pos, radius, color, 0.45)
	if anim == "earth_spike":
		SkillVfx.spawn_vines(get_parent(), target_pos, radius * 0.8, color, 0.6)
	else:
		SkillVfx.spawn_pillar(get_parent(), target_pos, 0.55, 5.5, color, 0.45)
		SkillVfx.spawn_lightning_arc(get_parent(), target_pos + Vector3(randf_range(-0.8, 0.8), 6.0, randf_range(-0.8, 0.8)), target_pos + Vector3(0, 0.3, 0), color, 0.3)
		SkillVfx.spawn_explosion(get_parent(), target_pos, radius * 0.65, color)
	for node_v in targets:
		var npc: NPC3D = node_v as NPC3D
		_skill_hit_npc(skill, npc, effects, damage, params, npc.global_position - global_position, color)


func _skill_cast_chain(skill: Dictionary, effects: Array, damage: float, target_pos: Vector3, target_node: Node3D, params: Dictionary) -> void:
	var color: Color = SkillResolver.color_for(skill)
	var count: int = int(SkillResolver.param(skill, "chain_count", 3))
	var decay: float = float(SkillResolver.param(skill, "chain_decay", 0.1))
	var range_v: float = _skill_effective_range(skill)
	var aoe: float = _skill_effective_aoe(skill)
	var first: NPC3D = null
	if target_node is NPC3D and not (target_node as NPC3D).is_dead():
		first = target_node as NPC3D
	if first == null:
		var search_r: float = maxf(range_v, aoe)
		if search_r <= 0.0:
			search_r = 6.0
		first = _nearest_npc_to(target_pos, search_r)
		if first == null:
			first = _nearest_npc_to(global_position, maxf(search_r, 8.0))
	if first == null:
		SkillVfx.spawn_explosion(get_parent(), target_pos, 2.0, color)
		return
	var hit_list: Array = []
	var cur: NPC3D = first
	var prev_pos: Vector3 = global_position + Vector3(0, 1.4, 0)
	var power: float = damage
	for i in count:
		if cur == null or cur.is_dead():
			break
		hit_list.append(cur)
		var aim_pos: Vector3 = cur.global_position + Vector3(0, 1.0, 0)
		SkillVfx.spawn_lightning_arc(get_parent(), prev_pos, aim_pos, color, 0.3)
		prev_pos = aim_pos
		_skill_hit_npc(skill, cur, effects, power, params, cur.global_position - global_position, color)
		power *= maxf(1.0 - decay, 0.1)
		cur = _nearest_npc_to(aim_pos, 6.0, hit_list)
	SkillVfx.spawn_explosion(get_parent(), prev_pos, 1.0, color)


func _projectile_fx_style(skill: Dictionary, _params: Dictionary) -> String:
	var anim: String = str(skill.get("animation", ""))
	var dtype: String = str(skill.get("damage_type", ""))
	if anim == "fireball" or anim == "meteor":
		return "fireball"
	if dtype == "ice" or anim == "ice_spike":
		return "ice"
	if dtype == "shadow" or anim == "shadow_bolt":
		return "shadow"
	if anim == "soul_blast":
		return "soul"
	if dtype == "element" or anim == "wind_blade" or anim == "vacuum_slash" or anim == "spatial_slash":
		return "wind"
	return ""


func _skill_fire_projectile(skill: Dictionary, effects: Array, damage: float, target_pos: Vector3, params: Dictionary) -> void:
	var color: Color = SkillResolver.color_for(skill)
	var dtype: String = str(skill.get("damage_type", ""))
	if dtype == "":
		dtype = "physical"
	var range_v: float = _skill_effective_range(skill)
	var aoe_v: float = _skill_effective_aoe(skill)
	var anim: String = str(skill.get("animation", ""))
	var forward: Vector3 = get_aim_direction()
	var origin: Vector3 = global_position + Vector3(0, 1.3, 0)
	if is_first_person and _camera != null:
		origin = _camera.global_position
		forward = _assist_forward_aim(origin + forward * 0.35, forward, maxf(range_v, 2.0))
		origin += forward * 0.35
	elif _cast_origin != Vector3.INF:
		origin = _cast_origin
	elif _model != null and _model.hand_right != null:
		origin = _model.hand_right.global_position + forward * 0.25
	var proj: Projectile3D = Projectile3D.new()
	proj.aoe = aoe_v
	proj.mesh_shape = _projectile_shape(anim, dtype)
	proj.fx_style = _projectile_fx_style(skill, params)
	proj.skill_mode = true
	proj.piercing = bool(params.get("pierce", false))
	proj.max_hits = 5
	proj.damage_type = dtype
	proj.ignore_height = not is_first_person
	proj.skill_effects = effects
	proj.setup_forward(self, 0.0, 14.0, maxf(range_v, 2.0), 0.35, color, forward)
	proj.set_meta("skill_payload", {
		"skill": skill, "effects": effects, "damage": damage, "params": params, "color": color, "dtype": dtype,
	})
	proj.set_combat_system(combat_system)
	get_parent().add_child(proj)
	proj.global_position = origin


func on_skill_projectile_hit(target, projectile) -> void:
	if not is_instance_valid(projectile):
		return
	var payload_v = projectile.get_meta("skill_payload", null)
	if not (payload_v is Dictionary):
		return
	var payload: Dictionary = payload_v
	if not (target is NPC3D):
		return
	_skill_hit_npc(payload["skill"], target as NPC3D, payload["effects"], float(payload["damage"]),
		payload["params"], (target as Node3D).global_position - global_position, payload["color"])


func on_skill_projectile_explode(center: Vector3, projectile) -> void:
	if not is_instance_valid(projectile):
		return
	var payload_v = projectile.get_meta("skill_payload", null)
	if not (payload_v is Dictionary):
		return
	var payload: Dictionary = payload_v
	var radius: float = maxf(projectile.aoe, 1.0)
	SkillVfx.spawn_explosion(get_parent(), center, radius * 0.75, payload["color"])
	for node_v in _npcs_in_radius(center, radius):
		var npc: NPC3D = node_v as NPC3D
		_skill_hit_npc(payload["skill"], npc, payload["effects"], float(payload["damage"]),
			payload["params"], npc.global_position - global_position, payload["color"])


func on_skill_projectile_expire(projectile) -> void:
	if is_instance_valid(projectile):
		SkillVfx.spawn_sphere_burst(get_parent(), projectile.global_position, 0.5, projectile.color, 0.25)


func _skill_cast_targeted(skill: Dictionary, effects: Array, damage: float, target_pos: Vector3, target_node: Node3D, params: Dictionary) -> void:
	var color: Color = SkillResolver.color_for(skill)
	if not _skill_has_hostile_effect(effects) and damage <= 0.0 and not bool(params.get("reveal", false)):
		SkillVfx.spawn_ring(get_parent(), global_position, 1.3, color, 0.5)
		return
	var range_v: float = _skill_effective_range(skill)
	var npc: NPC3D = null
	if target_node is NPC3D and not (target_node as NPC3D).is_dead():
		npc = target_node as NPC3D
	if npc == null:
		npc = _nearest_npc_to(target_pos, 2.5)
	if npc == null:
		npc = _nearest_npc_to(global_position, maxf(range_v, 4.0))
	if npc == null:
		SkillVfx.spawn_sphere_burst(get_parent(), target_pos, 0.8, color, 0.35)
		return
	var pos: Vector3 = npc.global_position
	SkillVfx.spawn_ring(get_parent(), pos, 1.3, color, 0.45)
	SkillVfx.spawn_beam(get_parent(), global_position + Vector3(0, 1.2, 0), pos + Vector3(0, 1.0, 0), color, 0.14, 0.3)
	_skill_hit_npc(skill, npc, effects, damage, params, pos - global_position, color)
	if bool(params.get("reveal", false)):
		_spawn_reveal_label(npc, params)


func _spawn_reveal_label(npc: NPC3D, params: Dictionary) -> void:
	var label: Label3D = Label3D.new()
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.font_size = 20
	label.outline_size = 5
	label.text = I18nManager.t("game.skill.reveal_info", {
		"name": npc.npc_name, "hp": int(npc.hp), "max_hp": int(npc.max_hp),
		"damage": int(npc.damage), "armor": int(npc.armor),
	})
	label.position = Vector3(0, 2.2, 0)
	npc.add_child(label)
	var dur: float = float(params.get("reveal_duration", 6.0))
	var tw: Tween = label.create_tween()
	tw.tween_interval(dur)
	tw.tween_callback(label.queue_free)


func _skill_cast_teleport(skill: Dictionary, target_pos: Vector3, max_range: float, effects: Array, damage: float, params: Dictionary) -> void:
	var color: Color = SkillResolver.color_for(skill)
	var old_pos: Vector3 = global_position
	SkillVfx.spawn_ring(get_parent(), old_pos, 1.1, color, 0.4)
	_teleport_to(target_pos, max_range)
	SkillVfx.spawn_ring(get_parent(), global_position, 1.1, color, 0.45)
	SkillVfx.spawn_particles(get_parent(), global_position + Vector3(0, 0.8, 0), color, 14, 3.0, 0.45)
	if bool(params.get("path_damage", false)) and damage > 0.0:
		# 电光一闪：对瞬移路径附近的敌人造成伤害并留下闪电轨迹
		var seg: Vector3 = global_position - old_pos
		var seg_flat: Vector3 = Vector3(seg.x, 0, seg.z)
		var seg_len: float = seg_flat.length()
		var dir_path: Vector3 = seg_flat / seg_len if seg_len > 0.001 else Vector3.FORWARD
		SkillVfx.spawn_lightning_arc(get_parent(), old_pos + Vector3(0, 1.0, 0), global_position + Vector3(0, 1.0, 0), color, 0.3)
		for node_v in _npcs_in_radius(global_position, 10.0):
			var npc: NPC3D = node_v as NPC3D
			var rel: Vector3 = npc.global_position - old_pos
			rel.y = 0.0
			var proj_t: float = clampf(rel.dot(dir_path), 0.0, seg_len)
			var closest: Vector3 = old_pos + dir_path * proj_t
			if Vector2(npc.global_position.x - closest.x, npc.global_position.z - closest.z).length() <= 1.4:
				_skill_hit_npc(skill, npc, effects, damage, params, dir_path, color)


func _skill_detect(skill: Dictionary, params: Dictionary, _target_pos: Vector3) -> void:
	var radius: float = float(params.get("detect_radius", _skill_effective_range(skill)))
	if radius <= 0.0:
		radius = 10.0
	var kind: String = str(params.get("detect_kind", "enemies"))
	var color: Color = SkillResolver.color_for(skill)
	var count: int = 0
	var positions: Array = []
	if kind == "enemies":
		for node_v in _npcs_in_radius(global_position, radius):
			var npc: NPC3D = node_v as NPC3D
			count += 1
			positions.append(npc.global_position)
			SkillVfx.spawn_marker(get_parent(), npc.global_position, Color(1.0, 0.45, 0.35), 5.0, 4.0)
	else:
		if get_tree() != null:
			for node in get_tree().get_nodes_in_group("item_pickups"):
				if not (node is Node3D):
					continue
				var n3: Node3D = node as Node3D
				if n3.global_position.distance_to(global_position) > radius:
					continue
				var data: Dictionary = {}
				if node is ItemPickup:
					data = (node as ItemPickup).item_data
				if data.has("core_energy") or str(data.get("id", "")).contains(".core.") or str(data.get("id", "")).contains("core"):
					count += 1
					positions.append(n3.global_position)
					SkillVfx.spawn_marker(get_parent(), n3.global_position, Color(0.75, 0.55, 1.0), 5.0, 3.0)
	SkillVfx.spawn_ring(get_parent(), global_position, radius * 0.35, color, 0.6)
	SkillVfx.spawn_ring(get_parent(), global_position, radius, color, 0.9)
	EventBus.emit("skill_detect", {"kind": kind, "positions": positions, "radius": radius})
	var key: String = "game.skill.detect_enemies" if kind == "enemies" else "game.skill.detect_cores"
	notify_toast.emit(I18nManager.t(key, {"count": count}))


func _skill_absorb_energy(skill: Dictionary, params: Dictionary) -> void:
	var radius: float = float(params.get("detect_radius", _skill_effective_range(skill)))
	if radius <= 0.0:
		radius = 4.0
	var gain_each: float = float(params.get("energy_gain", 10.0))
	var color: Color = SkillResolver.color_for(skill)
	var taken: int = 0
	if get_tree() != null:
		for node in get_tree().get_nodes_in_group("item_pickups"):
			if not (node is Node3D) or taken >= 3:
				continue
			var n3: Node3D = node as Node3D
			if n3.global_position.distance_to(global_position) > radius:
				continue
			var data: Dictionary = (node as ItemPickup).item_data if node is ItemPickup else {}
			if not (data.has("core_energy") or str(data.get("id", "")).contains(".core.")):
				continue
			SkillVfx.spawn_beam(get_parent(), n3.global_position + Vector3(0, 0.3, 0), global_position + Vector3(0, 1.2, 0), color, 0.14, 0.35)
			taken += 1
			if node is Node:
				node.queue_free()
	var gained: float = gain_each * float(taken) if taken > 0 else gain_each * 0.5
	energy = minf(get_max_energy(), energy + gained)
	energy_changed.emit(energy, get_max_energy())
	SkillVfx.spawn_ring(get_parent(), global_position, 2.0, color, 0.5)
	SkillVfx.spawn_particles(get_parent(), global_position + Vector3(0, 1.0, 0), color, 12, 2.0, 0.6, 1.0)


func _skill_convert_hp_to_energy(params: Dictionary) -> void:
	var max_hp_convert: float = float(params.get("max_convert_hp", 30.0))
	var per_hp: float = float(params.get("energy_per_hp", 2.0))
	var convert_hp: float = clampf(minf(max_hp_convert, hp - 1.0), 0.0, maxf(hp - 1.0, 0.0))
	if convert_hp <= 0.0:
		return
	hp -= convert_hp
	energy = minf(get_max_energy(), energy + convert_hp * per_hp)
	hp_changed.emit(hp, max_hp)
	energy_changed.emit(energy, get_max_energy())
	var color: Color = Color(0.75, 0.55, 1.0)
	SkillVfx.spawn_ring(get_parent(), global_position, 1.4, color, 0.45)
	SkillVfx.spawn_beam(get_parent(), global_position + Vector3(0, 0.6, 0), global_position + Vector3(0, 1.6, 0), color, 0.16, 0.35)


func _skill_grow_crops(skill: Dictionary, params: Dictionary) -> void:
	var radius: float = float(params.get("crop_radius", _skill_effective_range(skill)))
	if radius <= 0.0:
		radius = 5.0
	var mature: bool = bool(params.get("mature_crops", false))
	var boost: float = float(params.get("crop_boost", 0.0))
	var green: Color = Color(0.4, 0.95, 0.45)
	if get_tree() != null:
		for node in get_tree().get_nodes_in_group("world_props"):
			if not (node is WorldProp):
				continue
			var prop: WorldProp = node as WorldProp
			if prop.kind != WorldProp.Kind.CROP:
				continue
			if prop.global_position.distance_to(global_position) > radius:
				continue
			var gt: float = float(prop.growth_time)
			var gp: float = float(prop.growth_progress)
			if mature:
				prop.set("growth_progress", gt)
			elif boost > 0.0:
				prop.set("growth_progress", minf(gt, gp + gt * boost))
	SkillVfx.spawn_ring(get_parent(), global_position, radius, green, 0.6)
	SkillVfx.spawn_particles(get_parent(), global_position + Vector3(0, 0.5, 0), green, 20, 3.0, 0.8, 1.5)


func _skill_resurrect(skill: Dictionary, params: Dictionary, target_pos: Vector3) -> void:
	var radius: float = float(params.get("revive_radius", _skill_effective_range(skill)))
	if radius <= 0.0:
		radius = 3.0
	var color: Color = SkillResolver.color_for(skill)
	var revived: NPC3D = null
	if get_tree() != null:
		for node in get_tree().get_nodes_in_group("npc3d"):
			if not (node is NPC3D):
				continue
			var npc: NPC3D = node as NPC3D
			if npc.state != NPC3D.AIState.DEAD:
				continue
			if npc.global_position.distance_to(global_position) > radius and npc.global_position.distance_to(target_pos) > radius:
				continue
			if npc.has_method("revive_by_skill"):
				npc.call("revive_by_skill")
				revived = npc
				break
	if revived != null:
		SkillVfx.spawn_pillar(get_parent(), revived.global_position, 0.7, 4.0, Color(1.0, 0.95, 0.55), 0.8)
		SkillVfx.spawn_particles(get_parent(), revived.global_position + Vector3(0, 0.6, 0), Color(1.0, 0.95, 0.55), 20, 3.0, 0.9, 1.5)
	else:
		var ratio: float = float(params.get("fallback_heal", 0.3))
		hp = minf(max_hp, hp + max_hp * ratio)
		hp_changed.emit(hp, max_hp)
		SkillVfx.spawn_pillar(get_parent(), global_position, 0.7, 4.0, color, 0.8)
		SkillVfx.spawn_particles(get_parent(), global_position + Vector3(0, 0.6, 0), color, 16, 2.5, 0.8, 1.5)


func cast_skill_at(skill_item: Dictionary, target_pos: Vector3, target_node: Node3D = null) -> bool:
	## 施放选中异能：能量/冷却门禁 → 通用效果引擎分发 → 职业系视觉
	if not is_active_skill_item(skill_item):
		return false
	if is_swimming or is_climbing:
		notify_toast.emit(I18nManager.t("game.attack.blocked_talent_state"))
		return false
	var eff: Dictionary = get_effective_skill_data(skill_item)
	var skill_id: String = str(eff.get("id", ""))
	var cd: float = maxf(0.05, float(eff.get("base_cooldown", 3.0)) * get_skill_cooldown_multiplier(eff))
	var cost: float = float(eff.get("energy_cost", 0))
	var effects_v = eff.get("effects", [])
	if float(_skill_cooldowns.get(skill_id, 0.0)) > 0.0:
		return false
	if not creative_mode:
		if energy < cost:
			return false
		energy -= cost
		energy_changed.emit(energy, get_max_energy())
	_skill_cooldowns[skill_id] = cd
	_skill_cooldown_totals[skill_id] = cd
	var damage: float = float(eff.get("base_damage", 0))
	if not bool(eff.get("ability_roll_applied", false)):
		damage *= 1.0 + randf_range(-0.15, 0.15)		# 未觉醒/旧技能：每次施放 ±15% 随机波动
	# stat_scaling 通用属性缩放：{属性短名: 每点加成}，按 (基础+天赋) 属性值折算
	var scaling_v = eff.get("stat_scaling", null)
	if scaling_v is Dictionary:
		var bonus_stats: Dictionary = get_talent_stat_bonus()
		for attr_key in (scaling_v as Dictionary).keys():
			var attr_val: float = float(attributes.get(String(attr_key), 0)) + float(bonus_stats.get(String(attr_key), 0))
			damage *= 1.0 + float((scaling_v as Dictionary)[attr_key]) * attr_val * 0.01
	# 技能音效（数据 sound 字段；资产缺失时静默跳过）
	var sound_path := str(eff.get("sound", ""))
	if not sound_path.is_empty():
		AudioManager.play_audio_asset(sound_path)
	var effects: Array = effects_v if effects_v is Array else []
	if _model != null:
		_model.play_attack()
	var dispatched: bool = _dispatch_skill_effects(eff, effects, damage, target_pos, target_node)
	if dispatched:
		EventBus.emit("ability_skill_used", {"skill_id": skill_id, "skill": skill_item})
	return dispatched


func _dispatch_skill_effects(skill: Dictionary, effects: Array, damage: float, target_pos: Vector3, target_node: Node3D) -> bool:
	## 通用分发：自身增益 → 特殊技能（位移/探测/转化/生长/复活）→ 区域/连锁/打击/弹射/AoE/指向
	var params: Dictionary = SkillResolver.skill_params(skill)
	var color: Color = SkillResolver.color_for(skill)
	var anim: String = str(skill.get("animation", ""))
	var range_v: float = _skill_effective_range(skill)
	var aoe: float = _skill_effective_aoe(skill)
	var dir: Vector3 = _skill_dir_to(target_pos)
	SkillVfx.spawn_cast_flash(get_parent(), global_position, skill, "")
	# 1. 自身增益/治疗/护盾/净化等
	_apply_skill_self_effects(skill, effects, params)
	# 2. 特殊功能技能
	if bool(params.get("teleport", false)) or anim == "teleport" or anim == "flash_step":
		var tr: float = float(params.get("teleport_range", range_v if range_v > 0.0 else 8.0))
		_skill_cast_teleport(skill, target_pos, tr, effects, damage, params)
		return true
	if params.has("detect_kind"):
		_skill_detect(skill, params, target_pos)
		return true
	if bool(params.get("hp_to_energy", false)):
		_skill_convert_hp_to_energy(params)
		return true
	if bool(params.get("energy_from_cores", false)):
		_skill_absorb_energy(skill, params)
		return true
	if bool(params.get("mature_crops", false)) or params.has("crop_boost") or effects.has("crop_boost"):
		_skill_grow_crops(skill, params)
		if bool(params.get("mature_crops", false)):
			if params.has("ability_boost"):
				_add_skill_buff("ability_boost", float(params.get("ability_boost_duration", 10.0)), {
					"affinity": str(params.get("ability_boost_affinity", "plant")),
					"ratio": float(params.get("ability_boost", 0.5)),
				}, skill, color)
			return true
		if damage <= 0.0 and not params.has("zone"):
			return true
	if effects.has("resurrect") or bool(params.get("revive", false)):
		_skill_resurrect(skill, params, target_pos)
		return true
	# 3. 持续区域
	if params.has("zone") and params["zone"] is Dictionary:
		_spawn_skill_zone(skill, params["zone"], color, dir, target_pos)
		return true
	# 4. 连锁闪电
	if effects.has("chain") or anim == "chain_lightning":
		_skill_cast_chain(skill, effects, damage, target_pos, target_node, params)
		return true
	# 5. 落雷/地刺/天罚等瞬时打击
	if anim in ["lightning_strike", "divine_punishment", "earth_spike"]:
		_skill_cast_strike(skill, effects, damage, target_pos, target_node, params)
		return true
	# 6. 远程弹射（穿透/爆炸/状态由 Projectile3D 回调 Player3D 结算）
	if range_v > 0.0 and damage > 0.0:
		_skill_fire_projectile(skill, effects, damage, target_pos, params)
		return true
	# 7. 范围爆发
	if aoe > 0.0 and damage > 0.0:
		var center: Vector3 = target_pos if bool(params.get("aoe_at_target", false)) else global_position
		_skill_cast_aoe(skill, effects, damage, center, target_node, params)
		return true
	# 8. 指向技能（控制/放逐/读心等）
	if range_v > 0.0 and (damage > 0.0 or _skill_has_hostile_effect(effects) or bool(params.get("reveal", false))):
		_skill_cast_targeted(skill, effects, damage, target_pos, target_node, params)
		return true
	# 9. 纯范围增益/治疗/自身技能：补一个范围视觉
	if aoe > 0.0:
		_spawn_aoe_visual(skill, global_position, aoe, color)
	return true


func _projectile_shape(animation: String, damage_type: String) -> String:
	## 弹体形状原型：冰锥=锥体 / 雷矢=长条 / 其余=球体
	if animation == "ice_spike" or damage_type == "ice":
		return "cone"
	if animation == "lightning_bolt" or damage_type == "lightning":
		return "bolt"
	return "sphere"


func _teleport_to(target_pos: Vector3, max_range: float = 8.0) -> void:
	## 瞬移（空间/雷电系）：限制 max_range 内，落点贴地
	var offset: Vector3 = target_pos - global_position
	offset.y = 0.0
	if offset.length() > max_range:
		offset = offset.normalized() * max_range
	var dest: Vector3 = global_position + offset
	if terrain_ref != null:
		dest.y = terrain_ref.get_walk_surface_height(dest.x, dest.z) + 0.2
	global_position = dest


func _spawn_skill_ring(pos: Vector3, radius: float, skill_color: Color) -> void:
	SkillVfx.spawn_ring(get_parent(), pos, radius, skill_color, 0.4)


func _skill_color(damage_type: String) -> Color:
	return SkillResolver.color_for({"damage_type": damage_type})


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


func _handle_click_move(_delta: float) -> void:
	## WASD 平面移动（策划 ⚡.4：按屏幕方向，相机 yaw 基准）+ 跳跃；空输入减速停止
	if _climb_jump_lock_timer > 0.0:
		return
	var input_dir: Vector2 = Vector2.ZERO
	if input_enabled:
		input_dir = Input.get_vector("move_left", "move_right", "move_up", "move_down")
	# 钓鱼中移动 = 中断本次钓鱼（判定失败）
	if input_dir != Vector2.ZERO and _fishing_state != FISHING_IDLE:
		cancel_fishing("game.fishing.cancel_move")
	var flat_velocity: Vector2 = Vector2.ZERO
	if input_dir != Vector2.ZERO:
		var speed: float = WALK_SPEED * get_move_speed_multiplier()
		var move_basis: Basis = Basis(Vector3.UP, _cam_yaw)
		var direction: Vector3 = (move_basis * Vector3(input_dir.x, 0, input_dir.y)).normalized()
		flat_velocity = Vector2(direction.x, direction.z) * speed
	velocity.x = flat_velocity.x
	velocity.z = flat_velocity.y


func _face_mouse() -> void:
	## 第三人称：角色永远面朝鼠标（相机射线与角色脚底水平面求交）
	if _camera == null:
		return
	var viewport: Viewport = get_viewport()
	if viewport == null:
		return
	var mouse_pos: Vector2 = viewport.get_mouse_position()
	var from: Vector3 = _camera.project_ray_origin(mouse_pos)
	var dir: Vector3 = _camera.project_ray_normal(mouse_pos)
	var plane: Plane = Plane(Vector3.UP, global_position.y + 0.9)
	var hit: Variant = plane.intersects_ray(from, dir)
	if hit == null:
		return
	var to: Vector3 = (hit as Vector3) - global_position
	to.y = 0.0
	if to.length_squared() < 0.04:
		return
	rotation.y = atan2(-to.x, -to.z)


func get_aim_direction() -> Vector3:
	## 攻击方向：第一人称沿相机准心（含俯仰），第三人称沿角色水平面朝方向
	if is_first_person and _camera != null:
		var cam_forward: Vector3 = -_camera.global_transform.basis.z
		return cam_forward.normalized()
	var forward: Vector3 = -global_transform.basis.z
	forward.y = 0.0
	return forward.normalized() if forward.length_squared() > 0.001 else Vector3.FORWARD


func _assist_forward_aim(origin: Vector3, forward: Vector3, max_dist: float) -> Vector3:
	## 第一人称轻微瞄准辅助：准心附近（约 8°）的敌人自动收束弹道到其胸口，减少火球贴边擦过
	if not is_first_person:
		return forward
	var best_dir: Vector3 = forward
	var best_dot: float = 0.99
	for node in get_tree().get_nodes_in_group("npc3d"):
		if not (node is NPC3D):
			continue
		var npc: NPC3D = node as NPC3D
		if npc.is_dead():
			continue
		var to: Vector3 = (npc.global_position + Vector3(0, 1.0, 0)) - origin
		var dist: float = to.length()
		if dist < 0.6 or dist > max_dist + 2.0:
			continue
		var dir: Vector3 = to / dist
		var d: float = forward.dot(dir)
		if d > best_dot:
			best_dot = d
			best_dir = dir
	return best_dir
