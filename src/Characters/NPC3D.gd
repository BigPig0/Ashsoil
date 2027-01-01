extends CharacterBody3D
class_name NPC3D
## 3D NPC/敌人基类（Phase 3，策划 §7.1 FSM + ⚡.6 Phase 3）
##
## 数据驱动：enemies 类别 JSON（hp/speed/damage/aggro_range/drops…），不写死数值
## FSM：IDLE → WANDER → CHASE → ATTACK → DEAD（受击强制进入 CHASE 锁定攻击者）
## 视觉：Low-Poly 占位身体（正式模型 Phase 3 后期由美术管线提供），头顶名字+血量 Label3D
## 战斗：近战接触攻击；伤害经 CombatSystem.deal_damage（entity_damaged MOD 钩子）

signal died(npc: NPC3D)

enum AIState { IDLE, WANDER, CHASE, ATTACK, FLEE, DEAD }

const GRAVITY: float = 20.0
const TURN_SPEED: float = 8.0
const ATTACK_RANGE: float = 1.6
const ATTACK_COOLDOWN: float = 1.4
const WANDER_RADIUS: float = 6.0
const DEAD_FADE_TIME: float = 1.5

var npc_id: String = ""
var npc_name: String = I18nManager.t("game.npc.unknown")
var enemy_data: Dictionary = {}
var armor: float = 0.0
var max_hp: float = 50.0
var hp: float = 50.0
var move_speed: float = 1.5
var damage: float = 10.0
var damage_type: String = "physical"	## 近战攻击伤害类型（creature 数据 damage_type 字段，如辐射/毒）
var status_damage: Dictionary = {}		## 命中附带状态增减（creature 数据 status_damage：{status_id: 数值}）
var aggro_range: float = 12.0
## 昼夜与仇恨（V4.0 首日生存）：SpawnSystem3D 注入 time_system；白天主动攻击距离缩短，
## 受击拉仇恨后恢复完整追击距离；sunlight_damage > 0 的丧尸白天暴露在天空下持续掉血
var time_system: TimeSystem = null
var day_aggro_range: float = -1.0		## 白天主动攻击距离（<0 = 沿用 aggro_range，数据字段 day_aggro_range）
var hate_duration: float = 15.0			## 受击仇恨持续时间（秒，数据字段 hate_duration）
var _hate_timer: float = 0.0
var _sunlight_damage: float = 0.0		## 日照伤害/秒（数据字段 sunlight_damage；0 = 不惧阳光）
var _sun_tick: float = 0.0
var persistent_map_unit: bool = false			## 世界创建时生成的整图地表单位（不因远离玩家被回收）
var movement_mode: String = "walking"			## 行动方式：walking 路行 / flying 飞行 / aquatic 水生 / amphibious 两栖
var _move_cfg: Dictionary = {}					## 行动方式参数缓存（worldgen.locomotion.modes[mode]）
var _move_param_cache: Dictionary = {}

var state: AIState = AIState.IDLE
var player_ref: Player3D = null
var combat_system: CombatSystem = null		## 由 Main3D 注入（战斗走 entity_damaged MOD 钩子）
var _nav_agent: NavigationAgent3D = null

## 野生动物（P1 生存循环）：behavior = hostile / neutral / passive / skittish
var is_animal: bool = false
var behavior: String = "hostile"
var faction_id: String = ""		## 所属阵营（setup 从数据 faction/race 解析；势力单位统计按此分组）
var flee_range: float = 0.0
var flee_speed_mult: float = 1.3
var _provoked: bool = false				## 中立动物被攻击后进入反击
var _body_type: String = ""
var _body_color: Color = Color(0.42, 0.55, 0.33)
var _body_size: Array = [0.5, 0.5, 0.9]
var loot_mult: float = 1.0				## 掉落倍率（兽潮事件期间加倍）
var is_elite: bool = false				## 精英变体（内容体系 §12.1）
var ecology_band: String = ""			## 生态分层带（cave/surface/deep，来自 spawn_conditions.band）
var _elite_guaranteed_drop: Dictionary = {}	## 精英必掉条目（§12.1 必掉 1 配饰制作材料）
## Boss（内容体系 §13）：竞技场锁场 + HP 阈值阶段强化
var is_boss: bool = false
var is_first_kill: bool = true			## Boss 首杀（决定首杀保底掉落表）
var arena_radius: float = 0.0
var _boss_arena_center: Vector3 = Vector3.ZERO
var _arena_initialized: bool = false
var _boss_phase: int = 1
var _boss_phase2_hp: float = 0.5
var _boss_phase3_hp: float = 0.0
## Boss 专属技能（内容体系 §13.2/13.3）：summon / aoe / beam，数据驱动 + 阶段门槛
var _boss_skills: Array = []
var _boss_skill_cd: Dictionary = {}		## 技能索引 → 剩余冷却
var _pending_skill: Dictionary = {}		## 前摇中的技能（telegraph 结束后结算）
var _pending_timer: float = 0.0
var _telegraph_node: MeshInstance3D = null	## 预警范围可视化

var _wander_target: Vector3 = Vector3.ZERO
var _wander_timer: float = 0.0
var _attack_timer: float = 0.0
var _dead_timer: float = 0.0
var _flash_timer: float = 0.0
var _visual = null						## CharacterModel（敌人）或 AnimalModel（野生动物）
var _hp_label: Label3D = null
var _hp_bar_root: Node3D = null
var _hp_bar_fill: MeshInstance3D = null
var _hp_bar_fill_mat: StandardMaterial3D = null
var _hp_value_label: Label3D = null
var _overhead_height: float = 2.35
var _overhead_tick: float = 0.0
var _combat_indicator_timer: float = 0.0
var _name_visible_range: float = 12.0
var _health_visible_range: float = 18.0
var _combat_hold_seconds: float = 5.0
var _name_shaded: bool = true
var _bar_width: float = 1.0
var _bar_height: float = 0.12
var _bar_y_offset: float = 0.30
var _value_y_offset: float = 0.52
var _terrain_world: TerrainWorld = null
var cell_temperature: CellTemperatureSystem = null	## 单元格温度系统（按所在格结算环境温度与极端温度伤害）
var environment_temperature: float = 20.0			## 单位所在单元格温度（°C）
var is_on_ice: bool = false						## 站在结冰水面（路行/两栖单位可行走冰面）
var temperature_stress: String = ""					## "" / heat / cold
var _temperature_tick: float = 0.0
var _cell_temp_resolved: bool = false

## 异能（abilities 数据驱动）
var _abilities: Array = []				## ability 数据字典列表
var _ability_timers: Dictionary = {}	## ability_id → 冷却剩余
var _ranged_ability: Dictionary = {}	## 有 projectile 的主动异能（远程型）
var _melee_ability: Dictionary = {}		## 带 buff_apply 的主动近战（如丧尸撕咬附加流血）
var _trigger_ability: Dictionary = {}	## trigger 异能（死亡爆炸等）
var _charge_ability: Dictionary = {}	## 冲刺异能
var _charge_timer: float = 0.0
var _is_charging: bool = false
var is_boss_unit: bool = false		## 首领（alpha/giant），追击带狂暴（zombie_rage：HP<50% 加速）
## 异能技能控制/持续伤害状态（kind → {timer, duration, value, source, meta}）
var _skill_control: Dictionary = {}
var _skill_dots: Array = []
var _knock_vel: Vector3 = Vector3.ZERO
var _frozen_visual: MeshInstance3D = null
var _skill_hidden: bool = false
var _charm_timer: float = 0.0
var _charm_tick: float = 0.0


func setup(data: Dictionary, world: TerrainWorld, p_player: Player3D) -> void:
	## 从敌人数据 JSON 初始化（enemies 类别）
	_terrain_world = world
	player_ref = p_player
	enemy_data = data
	npc_id = str(data.get("id", ""))
	npc_name = I18nManager.data_display_name(data, "game.npc.unknown")
	max_hp = float(data.get("hp", 50))
	hp = max_hp
	move_speed = float(data.get("speed", 1.5))
	movement_mode = Locomotion.mode_of(data)
	_move_cfg = Locomotion.mode_cfg(movement_mode)
	_move_param_cache.clear()
	damage = float(data.get("damage", 10))
	armor = float(data.get("armor", 0))
	damage_type = str(data.get("damage_type", "physical"))	## 攻击伤害类型（damage_types 配置 armor_scale 参与玩家减伤）
	var sdm_v = data.get("status_damage", null)
	if sdm_v is Dictionary:
		for k in (sdm_v as Dictionary).keys():
			status_damage[String(k)] = float((sdm_v as Dictionary)[k])	## 命中附带状态增减（如感染度）
	aggro_range = float(data.get("aggro_range", 12))
	day_aggro_range = float(data.get("day_aggro_range", -1.0))
	hate_duration = maxf(0.0, float(data.get("hate_duration", 15.0)))
	_sunlight_damage = maxf(0.0, float(data.get("sunlight_damage", 0.0)))
	behavior = str(data.get("behavior", "hostile"))
	is_animal = bool(data.get("wild", false)) or behavior != "hostile"
	faction_id = str(data.get("faction", ""))
	if faction_id.is_empty():
		faction_id = FactionManager.get_faction_for_race(str(data.get("race", "")))
	flee_range = float(data.get("flee_range", 0.0))
	flee_speed_mult = float(data.get("flee_speed_mult", 1.3))
	var cond_v = data.get("spawn_conditions", {})
	if cond_v is Dictionary:
		ecology_band = str((cond_v as Dictionary).get("band", ""))
	_body_type = str(data.get("body_type", "quadruped"))
	is_boss = bool(data.get("is_boss", false))
	arena_radius = float(data.get("arena_radius", 15.0)) if is_boss else 0.0
	_boss_phase2_hp = float(data.get("phase2_hp", 0.5))
	_boss_phase3_hp = float(data.get("phase3_hp", 0.0))
	_load_boss_skills(data.get("boss_skills", []))
	if data.get("body_color", null) is Array:
		var c: Array = data.get("body_color")
		if c.size() >= 3:
			_body_color = Color(float(c[0]), float(c[1]), float(c[2]))
	if data.get("body_size", null) is Array:
		_body_size = data.get("body_size")
	_load_abilities(data.get("abilities", []))


func use_navigation() -> void:
	## 绑定导航代理（Main3D 注入，NavMesh 可用时绕障）；飞行/水生不走陆地 NavMesh
	if movement_mode == Locomotion.FLYING or movement_mode == Locomotion.AQUATIC:
		return
	if _nav_agent == null:
		_nav_agent = NavigationAgent3D.new()
		_nav_agent.path_desired_distance = 0.6
		_nav_agent.target_desired_distance = 0.6
		_nav_agent.radius = 0.35
		add_child(_nav_agent)


func _nav_dir_to(target: Vector3) -> Vector3:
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


func _load_abilities(ability_ids: Array) -> void:
	## abilities 数据驱动：喷射（projectile）/ 冲刺（charge 类 active）/ 死亡触发（trigger）
	for ability_id in ability_ids:
		var result = DataRegistry.get_data("abilities", str(ability_id))
		if not (result is Dictionary) or result.is_empty():
			continue
		var ability: Dictionary = result
		_abilities.append(ability)
		_ability_timers[str(ability.get("id", ""))] = 0.0
		match String(ability.get("type", "")):
			"active":
				if ability.has("projectile"):
					_ranged_ability = ability
				elif String(ability.get("animation", "")) == "charge":
					_charge_ability = ability
				elif ability.has("buff_apply"):
					_melee_ability = ability
			"trigger":
				_trigger_ability = ability


func _ready() -> void:
	_load_overhead_cfg()
	_resolve_cell_temperature()
	_build_collision()
	_build_visuals()
	add_to_group("npc3d")
	if is_animal:
		add_to_group("creature3d")
	if not ecology_band.is_empty():
		add_to_group("ecology3d")
	# 敌人间互不碰撞（避免包围时拥堵），与玩家/地形正常碰撞
	collision_layer = 2
	collision_mask = 1
	_update_overhead_ui()


func _build_collision() -> void:
	var shape: CapsuleShape3D = CapsuleShape3D.new()
	shape.radius = 0.32
	shape.height = 1.7
	var col: CollisionShape3D = CollisionShape3D.new()
	col.shape = shape
	col.position = Vector3(0, 0.85, 0)
	add_child(col)


func _build_visuals() -> void:
	# 优先加载数据指定的 3D 模型（本体内置或 MOD 资产）；缺失回退程序化 Low-Poly
	var model: Node3D = PathResolver.load_model_for_data(enemy_data)
	if model != null:
		# 外部模型包一层动画壳，按命名枢轴复用行走/攻击/闪红/渐隐
		var rig: ExternalModelRig = ExternalModelRig.new()
		rig.name = "ModelRig"
		rig.setup(model)
		_visual = rig
		add_child(rig)
		if not is_animal:
			rig.set_arms_forward(true)
		if npc_id.contains("alpha") or npc_id.contains("giant"):
			rig.scale = Vector3.ONE * 1.6
			is_boss_unit = true
		_setup_overhead_ui((float(_body_size[1]) + 1.35) if is_animal else 2.35, 18 if is_animal else 22, 5)
		return
	## 野生动物：四足/鸟类低模（AnimalModel，数据驱动体型与配色）
	if is_animal:
		var animal: AnimalModel = AnimalModel.new()
		animal.name = "AnimalModel"
		add_child(animal)
		animal.build(_body_type, _body_color, _body_size)
		_visual = animal
		_setup_overhead_ui(float(_body_size[1]) + 1.35, 18, 5)
		return
	## §2.19 V4.0：模块化 Low-Poly 模型（丧尸配色：绿灰皮肤 + 破烂衣裤），前伸双臂
	_visual = CharacterModel.new()
	_visual.name = "CharacterModel"
	add_child(_visual)
	_visual.set_arms_forward(true)
	# 首领体型（alpha/giant）：1.6× 放大
	if npc_id.contains("alpha") or npc_id.contains("giant"):
		_visual.scale = Vector3.ONE * 1.6
		is_boss_unit = true
	# 按 enemy id 派生配色差异（同种族不同个体可辨识）
	var tint: float = 0.85 + fmod(absf(float(npc_id.hash())) / 1000000.0, 0.3)
	_visual.set_appearance_all({
		"skin_color": Color(0.42 * tint, 0.55 * tint, 0.33 * tint),
		"upper_color": Color(0.28, 0.26, 0.24),
		"lower_color": Color(0.22, 0.2, 0.18),
		"shoe_color": Color(0.12, 0.1, 0.09),
		"hair_color": Color(0.1, 0.12, 0.08),
		"hairstyle": 1 if int(npc_id.hash()) % 3 != 0 else 0,
	})
	# 头顶名字 + 战斗血条
	_setup_overhead_ui(2.35, 22, 6)


func _load_overhead_cfg() -> void:
	var v = DataRegistry.get_data("worldgen", "worldgen.unit_labels")
	if not (v is Dictionary) or (v as Dictionary).is_empty():
		return
	var cfg: Dictionary = v
	_name_visible_range = maxf(float(cfg.get("name_visible_range", _name_visible_range)), 0.5)
	_health_visible_range = maxf(float(cfg.get("health_visible_range", _health_visible_range)), 0.5)
	_combat_hold_seconds = maxf(float(cfg.get("combat_hold_seconds", _combat_hold_seconds)), 0.0)
	_bar_width = maxf(float(cfg.get("bar_width", _bar_width)), 0.2)
	_bar_height = maxf(float(cfg.get("bar_height", _bar_height)), 0.03)
	_bar_y_offset = maxf(float(cfg.get("bar_y_offset", _bar_y_offset)), 0.05)
	_value_y_offset = maxf(float(cfg.get("value_y_offset", _value_y_offset)), 0.05)
	_name_shaded = bool(cfg.get("name_shaded", _name_shaded))


func _setup_overhead_ui(label_y: float, font_size: int, outline_size: int) -> void:
	## 头顶信息：名字（仅靠近显示；随场景光照明暗）+ 战斗状态血条与数字（互相独立）
	_overhead_height = label_y
	_hp_label = Label3D.new()
	_hp_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_hp_label.font_size = font_size
	_hp_label.outline_size = outline_size
	_hp_label.shaded = _name_shaded
	_hp_label.position = Vector3(0, label_y, 0)
	_hp_label.no_depth_test = false
	_hp_label.visible = false
	add_child(_hp_label)
	# 血条根（面向相机）：背景 + 填充
	_hp_bar_root = Node3D.new()
	_hp_bar_root.name = "HealthBar"
	_hp_bar_root.position = Vector3(0, label_y - _bar_y_offset, 0)
	_hp_bar_root.visible = false
	add_child(_hp_bar_root)
	var bg: MeshInstance3D = MeshInstance3D.new()
	var bg_mesh: BoxMesh = BoxMesh.new()
	bg_mesh.size = Vector3(_bar_width + 0.04, _bar_height + 0.04, 0.012)
	bg.mesh = bg_mesh
	var bg_mat: StandardMaterial3D = StandardMaterial3D.new()
	bg_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	bg_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	bg_mat.albedo_color = Color(0.03, 0.03, 0.03, 0.88)
	bg_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	bg.material_override = bg_mat
	bg.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_hp_bar_root.add_child(bg)
	_hp_bar_fill = MeshInstance3D.new()
	var fill_mesh: BoxMesh = BoxMesh.new()
	fill_mesh.size = Vector3(1.0, _bar_height, 0.018)
	_hp_bar_fill.mesh = fill_mesh
	_hp_bar_fill_mat = StandardMaterial3D.new()
	_hp_bar_fill_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_hp_bar_fill_mat.albedo_color = Color(0.35, 0.85, 0.35, 1.0)
	_hp_bar_fill_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_hp_bar_fill.material_override = _hp_bar_fill_mat
	_hp_bar_fill.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_hp_bar_root.add_child(_hp_bar_fill)
	# 战斗血量数字（与名字分离，战斗时与血条一起显示）
	_hp_value_label = Label3D.new()
	_hp_value_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_hp_value_label.font_size = 16
	_hp_value_label.outline_size = 4
	_hp_value_label.shaded = _name_shaded
	_hp_value_label.position = Vector3(0, label_y - _value_y_offset, 0)
	_hp_value_label.no_depth_test = false
	_hp_value_label.visible = false
	add_child(_hp_value_label)
	_refresh_label()


func _update_health_bar_visual() -> void:
	if _hp_bar_fill == null or not is_instance_valid(_hp_bar_fill):
		return
	var ratio: float = clampf(hp / maxf(max_hp, 0.001), 0.0, 1.0)
	var w: float = maxf(_bar_width * ratio, 0.001)
	_hp_bar_fill.scale = Vector3(w, 1.0, 1.0)
	_hp_bar_fill.position = Vector3(-_bar_width * 0.5 + w * 0.5, 0.0, 0.0)
	if _hp_bar_fill_mat != null:
		if ratio > 0.5:
			_hp_bar_fill_mat.albedo_color = Color(0.35, 0.85, 0.35, 1.0)
		elif ratio > 0.25:
			_hp_bar_fill_mat.albedo_color = Color(0.96, 0.80, 0.25, 1.0)
		else:
			_hp_bar_fill_mat.albedo_color = Color(0.92, 0.26, 0.20, 1.0)


func is_in_combat() -> bool:
	## 战斗状态：追击/攻击中，或刚受击/拉仇恨
	return state == AIState.CHASE or state == AIState.ATTACK \
		or _combat_indicator_timer > 0.0 or _provoked or _hate_timer > 0.0


func _hide_overhead_ui() -> void:
	if _hp_label != null:
		_hp_label.visible = false
	if _hp_bar_root != null:
		_hp_bar_root.visible = false
	if _hp_value_label != null:
		_hp_value_label.visible = false


func _update_overhead_ui() -> void:
	if _hp_label == null:
		return
	if state == AIState.DEAD:
		_hide_overhead_ui()
		return
	var viewer: Node3D = null
	if player_ref != null and is_instance_valid(player_ref):
		viewer = player_ref
	elif is_inside_tree():
		viewer = get_tree().get_first_node_in_group("player") as Node3D
	var dist: float = INF
	if viewer != null and is_instance_valid(viewer):
		dist = viewer.global_position.distance_to(global_position)
	_hp_label.visible = dist <= _name_visible_range
	var show_hp: bool = is_in_combat() and dist <= _health_visible_range
	if _hp_bar_root != null:
		_hp_bar_root.visible = show_hp
	if _hp_value_label != null:
		_hp_value_label.visible = show_hp
	if show_hp:
		_update_health_bar_visual()
		if _hp_bar_root != null and is_inside_tree():
			_hp_bar_root.global_position = global_position + Vector3(0.0, _overhead_height - _bar_y_offset, 0.0)
			var cam: Camera3D = get_viewport().get_camera_3d()
			if cam != null and cam.global_position.distance_squared_to(_hp_bar_root.global_position) > 0.0001:
				_hp_bar_root.look_at(cam.global_position, Vector3.UP)


func make_elite(rule: Dictionary) -> void:
	## 精英变体（内容体系 §12.1）：数值倍率 + 体型放大 + 掉落翻倍 + 名字前缀
	if is_elite:
		return
	is_elite = true
	max_hp *= float(rule.get("hp_mult", 2.5))
	hp = max_hp
	damage *= float(rule.get("damage_mult", 1.5))
	move_speed *= float(rule.get("speed_mult", 1.1))
	loot_mult *= float(rule.get("loot_mult", 2.0))
	npc_name = str(rule.get("name_prefix", I18nManager.t("game.npc.elite_prefix"))) + " " + npc_name
	var gd_v = rule.get("guaranteed_drop", {})
	if gd_v is Dictionary:
		_elite_guaranteed_drop = gd_v
	if _visual != null:
		_visual.scale *= float(rule.get("scale", 1.15))
	_refresh_label()


func _refresh_label() -> void:
	if _hp_label != null:
		_hp_label.text = npc_name
	if _hp_value_label != null:
		_hp_value_label.text = "%d/%d" % [int(ceili(maxf(hp, 0.0))), int(ceili(maxf(max_hp, 0.0)))]
	_update_health_bar_visual()


func _physics_process(delta: float) -> void:
	if state == AIState.DEAD:
		_handle_death(delta)
		return
	_update_skill_statuses(delta)
	if state == AIState.DEAD:
		return
	_combat_indicator_timer = maxf(_combat_indicator_timer - delta, 0.0)
	_overhead_tick -= delta
	if _overhead_tick <= 0.0:
		_overhead_tick = 0.15
		if _skill_hidden:
			_hide_overhead_ui()
		else:
			_update_overhead_ui()
	# 全图单位实时计算状态：无论距离角色多远均执行完整 AI/日照/环境结算（渲染由引擎按相机可见性剔除）
	if is_boss and not _arena_initialized:
		_boss_arena_center = global_position
		_arena_initialized = true
	# 垂直运动：飞行/水生/两栖游泳不受重力（改由 _apply_locomotion 控高）；路行为标准重力；结冰水面提供可行走支撑
	var on_ice_cell: bool = _is_walkable_ice_cell(global_position.x, global_position.z)
	if movement_mode != Locomotion.FLYING and not _is_in_water_swim():
		if on_ice_cell and global_position.y <= TerrainWorld.SEA_LEVEL + 0.35 and velocity.y <= 0.05:
			velocity.y = 0.0
		elif not is_on_floor():
			velocity.y -= GRAVITY * delta
	_update_hate(delta)
	_update_sunlight(delta)
	if state == AIState.DEAD:
		return
	_update_environment_temperature(delta)
	if state == AIState.DEAD:
		return
	_run_fsm(delta)
	if is_boss:
		_update_boss_skills(delta)
	# 技能击退/牵引速度叠加（不受 FSM 速度覆盖影响，逐帧衰减）
	velocity.x += _knock_vel.x
	velocity.z += _knock_vel.z
	_knock_vel = _knock_vel.move_toward(Vector3.ZERO, 22.0 * delta)
	_apply_locomotion(delta)
	move_and_slide()
	if movement_mode != Locomotion.FLYING and movement_mode != Locomotion.AQUATIC:
		# 冰面行走：落地/站立夹取到海平面冰面高度，不坠入冰下
		if _terrain_world != null and _terrain_world.is_water_frozen_at(global_position.x, global_position.z):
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
	else:
		is_on_ice = false
	_enforce_world_bounds()
	# 程序化动画（§2.19 V4.0）+ 异能冷却
	if _visual != null and _visual.has_method("animate"):
		_visual.animate(delta, Vector2(velocity.x, velocity.z).length(), _attack_timer > ATTACK_COOLDOWN - 0.35)
	for ability_id in _ability_timers.keys():
		_ability_timers[ability_id] = maxf(float(_ability_timers[ability_id]) - delta, 0.0)
	if _is_charging:
		_charge_timer -= delta
		if _charge_timer <= 0.0:
			_is_charging = false


func _resolve_cell_temperature() -> CellTemperatureSystem:
	if _cell_temp_resolved:
		return cell_temperature
	_cell_temp_resolved = true
	if cell_temperature != null and is_instance_valid(cell_temperature):
		return cell_temperature
	var n: Node = get_parent()
	while n != null:
		var v = n.get("cell_temperature")
		if v is CellTemperatureSystem:
			cell_temperature = v as CellTemperatureSystem
			return cell_temperature
		n = n.get_parent()
	if is_inside_tree():
		var g = get_tree().get_first_node_in_group("cell_temperature")
		if g is CellTemperatureSystem:
			cell_temperature = g as CellTemperatureSystem
	return cell_temperature


func _update_environment_temperature(delta: float) -> void:
	## 全图单位按所在格温度结算：读取本地格温，超过热/冷阈值时持续受损（worldgen.cell_temperature.unit_effects）
	_temperature_tick -= delta
	if _temperature_tick > 0.0:
		return
	var ct: CellTemperatureSystem = _resolve_cell_temperature()
	var cfg: Dictionary = ct.get_unit_effects_cfg() if ct != null else {}
	var interval: float = maxf(float(cfg.get("check_interval_seconds", 0.5)), 0.05)
	_temperature_tick = interval
	if ct != null:
		environment_temperature = ct.get_temperature_at_world(global_position)
	elif time_system != null:
		environment_temperature = time_system.get_current_temperature()
	if not bool(cfg.get("enabled", true)):
		temperature_stress = ""
		return
	var dmg: float = 0.0
	var stress: String = ""
	if environment_temperature > float(cfg.get("heat_threshold_c", 55.0)):
		stress = "heat"
		dmg = float(cfg.get("heat_damage_per_sec", 0.6)) * interval
	elif environment_temperature < float(cfg.get("cold_threshold_c", -25.0)):
		stress = "cold"
		dmg = float(cfg.get("cold_damage_per_sec", 0.6)) * interval
	temperature_stress = stress
	if dmg > 0.0 and hp > 0.0:
		hp = maxf(0.0, hp - dmg)
		if _visual != null and _visual.has_method("play_flash"):
			_visual.play_flash()
		_refresh_label()
		if hp <= 0.0:
			_die()


func _move_float(key: String, fallback: float) -> float:
	if _move_param_cache.has(key):
		return float(_move_param_cache[key])
	var v: float = Locomotion.param(movement_mode, key, fallback)
	_move_param_cache[key] = v
	return v


func _is_walkable_ice_cell(wx: float, wz: float) -> bool:
	## 路行/两栖单位可在结冰水面上行走；飞行与水生不走冰面
	if _terrain_world == null or movement_mode == Locomotion.FLYING or movement_mode == Locomotion.AQUATIC:
		return false
	if _terrain_world.has_bounds() and not _terrain_world.is_inside_bounds(wx, wz):
		return false
	return _terrain_world.is_water_frozen_at(wx, wz)


func _is_in_water_swim() -> bool:
	## 当前是否处于水域游泳态（水生恒真；两栖水深达 swim_depth 且未结冰；飞行/路行否）
	if _terrain_world == null:
		return false
	if movement_mode == Locomotion.AQUATIC:
		return true
	if movement_mode == Locomotion.FLYING:
		return false
	if _is_walkable_ice_cell(global_position.x, global_position.z):
		return false
	if movement_mode == Locomotion.AMPHIBIOUS:
		var depth: float = Locomotion.water_depth_at(_terrain_world, global_position.x, global_position.z)
		return depth >= _move_float("swim_depth", 0.9)
	return false


func can_occupy_position(wx: float, wz: float) -> bool:
	## 行动方式可达性：路行不下水（仅极浅涉水）、水生需足够水深、飞行/两栖不限
	if _terrain_world == null:
		return true
	return Locomotion.can_occupy(_terrain_world, movement_mode, wx, wz, _move_cfg)


func _restrict_horizontal(delta: float) -> void:
	## 预测下一步落点；不可达时沿可通行轴滑行，否则停下（并让游荡重新选点）
	if is_zero_approx(velocity.x) and is_zero_approx(velocity.z):
		return
	var nx: float = global_position.x + velocity.x * delta
	var nz: float = global_position.z + velocity.z * delta
	if can_occupy_position(nx, nz):
		return
	if can_occupy_position(nx, global_position.z):
		velocity.z = 0.0
	elif can_occupy_position(global_position.x, nz):
		velocity.x = 0.0
	else:
		velocity.x = 0.0
		velocity.z = 0.0
		if state == AIState.WANDER:
			_wander_timer = 0.0


func _apply_locomotion(delta: float) -> void:
	match movement_mode:
		Locomotion.FLYING:
			var ty_f: float = Locomotion.target_y(_terrain_world, movement_mode, global_position.x, global_position.z, _move_cfg)
			var vs_f: float = _move_float("vertical_speed", 3.5)
			velocity.y = clampf((ty_f - global_position.y) * 3.0, -vs_f, vs_f)
		Locomotion.AQUATIC:
			_restrict_horizontal(delta)
			var ty_a: float = Locomotion.target_y(_terrain_world, movement_mode, global_position.x, global_position.z, _move_cfg)
			var vs_a: float = _move_float("vertical_speed", 2.8)
			velocity.y = clampf((ty_a - global_position.y) * 3.0, -vs_a, vs_a)
		Locomotion.AMPHIBIOUS:
			if _is_in_water_swim():
				var ty_p: float = Locomotion.target_y(_terrain_world, movement_mode, global_position.x, global_position.z, _move_cfg)
				var vs_p: float = _move_float("vertical_speed", 2.8)
				velocity.y = clampf((ty_p - global_position.y) * 3.0, -vs_p, vs_p)
		_:
			_restrict_horizontal(delta)


func _enforce_world_bounds() -> void:
	## 世界边界：敌人不可走出创建世界范围；掉出虚空（界外无地形）直接回收
	if _terrain_world == null:
		return
	if _terrain_world.has_bounds():
		var clamped: Vector3 = _terrain_world.clamp_to_bounds(global_position, 1.0)
		if not is_equal_approx(clamped.x, global_position.x) or not is_equal_approx(clamped.z, global_position.z):
			global_position = clamped
			velocity.x = 0.0
			velocity.z = 0.0
	if global_position.y < -20.0:
		queue_free()


func _is_daytime() -> bool:
	## 昼夜判定：仅由 SpawnSystem3D 注入 time_system 后生效（独立测试的 NPC 不受影响）
	return time_system != null and time_system.is_daytime()


func _update_hate(delta: float) -> void:
	## 仇恨计时：受击后 hate_duration 秒内保持追击；到期清除激怒状态
	if _hate_timer <= 0.0:
		return
	_hate_timer = maxf(_hate_timer - delta, 0.0)
	if _hate_timer <= 0.0:
		_provoked = false


func _effective_aggro_range() -> float:
	## 主动警戒距离：白天未拉仇恨时使用 day_aggro_range（数据驱动）；仇恨/夜晚用完整 aggro_range
	var base: float = aggro_range
	if _is_daytime() and day_aggro_range >= 0.0 and _hate_timer <= 0.0:
		base = day_aggro_range
	if _skill_control.has("vision_reduce"):
		base *= clampf(1.0 - float((_skill_control["vision_reduce"] as Dictionary).get("value", 0.5)), 0.1, 1.0)
	return base


func _chase_break_range() -> float:
	## 脱战距离：白天被激怒后仍按完整 aggro_range 计算，避免刚打一下就脱战
	return maxf(aggro_range, _effective_aggro_range()) * 1.8


func _update_sunlight(delta: float) -> void:
	## 白天日照伤害：sunlight_damage > 0 的敌人（丧尸）暴露在天空下持续掉血直至死亡
	if state == AIState.DEAD or _sunlight_damage <= 0.0 or not _is_daytime():
		_sun_tick = 0.0
		return
	_sun_tick -= delta
	if _sun_tick > 0.0:
		return
	_sun_tick = 0.5
	if not _is_exposed_to_sky():
		return
	hp = maxf(0.0, hp - _sunlight_damage * 0.5)
	if _visual != null and _visual.has_method("play_flash"):
		_visual.play_flash()
	_refresh_label()
	if hp <= 0.0:
		_die()


func _is_exposed_to_sky() -> bool:
	## 头顶射线遮挡检测：命中建筑/树木等实体视为阴影，不结算阳光伤害
	if get_world_3d() == null:
		return true
	var from: Vector3 = global_position + Vector3(0, 1.5, 0)
	var exclude: Array[RID] = [get_rid()]
	var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(
		from, from + Vector3(0, 12.0, 0), 1, exclude)
	return get_world_3d().direct_space_state.intersect_ray(query).is_empty()


func _run_fsm(delta: float) -> void:
	# 技能控制：冰冻/石化/眩晕/放逐/精神控制期间停止行动与攻击
	if is_skill_incapacitated() or _skill_hidden:
		velocity.x = 0.0
		velocity.z = 0.0
		return
	if has_skill_status("root") or has_skill_status("silence"):
		# 禁锢：不能移动（仍可原地近战）
		velocity.x = 0.0
		velocity.z = 0.0
		if has_skill_status("root"):
			return
	var player_valid: bool = player_ref != null and is_instance_valid(player_ref) \
			and player_ref.hp > 0.0 \
			and not (player_ref.has_method("has_debuff_flag") and player_ref.has_debuff_flag("stealth"))
	var to_player: Vector3 = Vector3.ZERO
	var dist: float = INF
	if player_valid:
		to_player = player_ref.global_position - global_position
		to_player.y = 0.0
		dist = to_player.length()
	var flat: Vector2 = Vector2.ZERO
	match state:
		AIState.IDLE, AIState.WANDER:
			_wander_timer -= delta
			if _wander_timer <= 0.0:
				_wander_timer = randf_range(2.5, 5.5)
				var angle: float = randf() * TAU
				_wander_target = global_position + Vector3(cos(angle), 0, sin(angle)) * randf_range(2.0, WANDER_RADIUS)
				if _terrain_world != null:
					_wander_target = _terrain_world.clamp_to_bounds(_wander_target, 1.5)
				state = AIState.WANDER
			if state == AIState.WANDER:
				var to_w: Vector3 = _wander_target - global_position
				to_w.y = 0.0
				if to_w.length() < 0.4:
					state = AIState.IDLE
				else:
					flat = _steer_toward(to_w.normalized(), delta)
			# 发现玩家：敌对主动追击；中立被激怒后追击；被动/胆小逃跑
			if player_valid:
				if behavior == "hostile" and dist < _effective_aggro_range():
					state = AIState.CHASE
				elif behavior == "neutral" and _provoked and dist < aggro_range * 2.0:
					state = AIState.CHASE
				elif (behavior == "passive" or behavior == "skittish") and dist < flee_range:
					state = AIState.FLEE
		AIState.FLEE:
			if not player_valid:
				state = AIState.IDLE
			elif dist > flee_range * 2.2:
				if behavior == "skittish":
					# 鸟类受惊飞离世界（不掉落，避免刷羽毛）
					queue_free()
				else:
					state = AIState.IDLE
			else:
				flat = _steer_toward(-to_player / maxf(dist, 0.1), delta) * flee_speed_mult
		AIState.CHASE:
			if not player_valid:
				state = AIState.IDLE
			elif is_boss and arena_radius > 0.0 \
					and player_ref.global_position.distance_to(_boss_arena_center) > arena_radius:
				# Boss 锁场：玩家跑出竞技场 → Boss 停止追击并快速回血（无法靠跑出脱战）
				hp = minf(max_hp, hp + max_hp * 0.02 * delta)
				_refresh_label()
				flat = Vector2.ZERO
			elif dist < ATTACK_RANGE:
				state = AIState.ATTACK
			elif dist > _chase_break_range():
				_provoked = false
				_hate_timer = 0.0
				state = AIState.IDLE
			else:
				# 远程型：保持中距离喷射（2~5.5m），过近则后撤
				if not _ranged_ability.is_empty():
					var spit_cooldown: float = float(_ranged_ability.get("cooldown", 3.0))
					var spit_id: String = str(_ranged_ability.get("id", ""))
					if dist <= 5.5 and float(_ability_timers.get(spit_id, 0.0)) <= 0.0:
						_ability_timers[spit_id] = spit_cooldown
						_fire_spit(to_player / maxf(dist, 0.1))
						flat = _steer_toward(-to_player / maxf(dist, 0.1), delta) * 0.6		# 边退边射
					elif dist < 2.0:
						flat = _steer_toward(-to_player / maxf(dist, 0.1), delta)
					else:
						flat = _steer_toward(_nav_dir_to(player_ref.global_position).limit_length(1.0), delta) * _rage_speed_mult()
					state = AIState.CHASE
				else:
					# 冲刺型：中距离触发冲锋
					if not _charge_ability.is_empty() and not _is_charging and not has_skill_status("silence"):
						var charge_id: String = str(_charge_ability.get("id", ""))
						if dist > 2.5 and dist < 7.0 and float(_ability_timers.get(charge_id, 0.0)) <= 0.0:
							_ability_timers[charge_id] = float(_charge_ability.get("cooldown", 5.0))
							_is_charging = true
							_charge_timer = 0.45
							EventBus.emit("npc_ability", {"npc": npc_id, "ability": charge_id})
					var speed_mult: float = 1.9 if _is_charging else 1.0
					flat = _steer_toward(_nav_dir_to(player_ref.global_position).limit_length(1.0), delta) * speed_mult * _rage_speed_mult()
		AIState.ATTACK:
			if not player_valid:
				state = AIState.IDLE
			else:
				# 面向玩家，脱战则追
				var target_yaw: float = atan2(-to_player.x, -to_player.z)
				rotation.y = lerp_angle(rotation.y, target_yaw, minf(TURN_SPEED * delta, 1.0))
				_attack_timer -= delta
				if dist > ATTACK_RANGE * 1.2:
					state = AIState.CHASE
				elif _attack_timer <= 0.0:
					_attack_timer = ATTACK_COOLDOWN
					if combat_system != null:
						combat_system.deal_damage(self, player_ref, int(damage * get_skill_damage_out_mult()), damage_type)
					else:
						player_ref.take_damage(damage * get_skill_damage_out_mult(), self, damage_type)
					# 状态伤害（creature 数据 status_damage，如感染度）：命中即按通用状态增减
					for sid_v in status_damage.keys():
						if player_ref.has_method("add_status_value"):
							player_ref.add_status_value(String(sid_v), float(status_damage[sid_v]))
					_apply_melee_buff(player_ref)
	velocity.x = flat.x
	velocity.z = flat.y


func _rage_speed_mult() -> float:
	## 狂暴（zombie_rage）：HP < 50% 时移速 ×1.5（alpha 首领）
	if not _abilities.is_empty():
		for ability in _abilities:
			if str(ability.get("id", "")) == "ability.zombie_rage" and hp < max_hp * 0.5:
				return 1.5
	return 1.0


func _steer_toward(dir: Vector3, delta: float) -> Vector2:
	## 平面移动 + 面向移动方向转身；DDA 低血量辅助时玩家附近敌人减速（§12.3）
	var target_yaw: float = atan2(-dir.x, -dir.z)
	rotation.y = lerp_angle(rotation.y, target_yaw, minf(TURN_SPEED * delta, 1.0))
	var speed: float = move_speed * get_skill_speed_mult()
	if not is_animal and player_ref != null and is_instance_valid(player_ref):
		var slow: float = DifficultyManager.get_dda_slow_mult()
		if slow < 1.0 and global_position.distance_to(player_ref.global_position) <= DifficultyManager.get_dda_slow_radius():
			speed *= slow
	return Vector2(dir.x, dir.z) * speed


func _fire_spit(dir: Vector3) -> void:
	## 远程喷射（ability.projectile → projectiles 数据取速度；伤害走 deal_damage；命中可附加 buff）
	var projectile_data: Dictionary = {}
	var proj_result = DataRegistry.get_data("projectiles", str(_ranged_ability.get("projectile", "")))
	if proj_result is Dictionary:
		projectile_data = proj_result
	var spit: Projectile3D = Projectile3D.new()
	spit.setup(
		self,
		player_ref,
		float(_ranged_ability.get("damage", 5)) * get_skill_damage_out_mult(),
		float(projectile_data.get("speed", 12.0)),
		float(projectile_data.get("lifetime", 2.0)),
		Color(0.4, 0.75, 0.2)
	)
	# buff_apply/buff_chance（策划 §2.18.7）：命中后由弹射物施加负面状态
	spit.buff_apply = str(_ranged_ability.get("buff_apply", ""))
	spit.buff_chance = float(_ranged_ability.get("buff_chance", 1.0))
	spit.damage_type = str(_ranged_ability.get("damage_type", "physical"))
	# 出生位置必须在 add_child 之前设置——Projectile3D._ready 依据该位置计算瞄准方向
	spit.global_position = global_position + Vector3(0, 1.3, 0) + dir * 0.5
	get_parent().add_child(spit)
	spit.set_combat_system(combat_system)
	if _visual != null and _visual.has_method("play_attack"):
		_visual.play_attack()


func _apply_melee_buff(target: Node3D) -> void:
	## 近战命中附加负面状态（ability.buff_apply/buff_chance）；目标需实现 apply_debuff
	if _melee_ability.is_empty() or target == null or not is_instance_valid(target):
		return
	var buff_id: String = str(_melee_ability.get("buff_apply", ""))
	if buff_id.is_empty() or randf() > clampf(float(_melee_ability.get("buff_chance", 1.0)), 0.0, 1.0):
		return
	if target.has_method("apply_debuff"):
		target.call("apply_debuff", buff_id)


func apply_skill_status(kind: String, duration: float, value: float = 0.0, source: Node = null, meta: Dictionary = {}) -> void:
	## 异能技能控制/持续状态（数据由 Player3D 从 ability_skill_effects 解析后传入）
	var dur: float = maxf(duration, 0.05)
	if state == AIState.DEAD:
		return
	if kind == "banish":
		_skill_control[kind] = {"timer": dur, "duration": dur, "value": value, "source": source, "meta": meta.duplicate(true)}
		_set_skill_hidden(true)
		# 放逐结束时按 meta.stun 追加眩晕
		return
	if kind == "dot" or kind == "burning" or kind == "poison":
		var dtype: String = str(meta.get("damage_type", "physical"))
		if kind == "burning":
			dtype = str(meta.get("damage_type", "fire"))
		elif kind == "poison":
			dtype = str(meta.get("damage_type", "poison"))
		_skill_dots.append({
			"timer": dur, "duration": dur, "dps": maxf(float(meta.get("dps", value)), 0.0),
			"tick": 0.0, "damage_type": dtype, "source": source,
			"lifesteal": float(meta.get("lifesteal", 0.0)),
		})
		return
	if kind == "control":
		_skill_control[kind] = {"timer": dur, "duration": dur, "value": value, "source": source, "meta": meta.duplicate(true)}
		_charm_timer = dur
		_charm_tick = 0.0
		return
	var existing_v = _skill_control.get(kind, null)
	if existing_v is Dictionary:
		var existing: Dictionary = existing_v
		existing["timer"] = maxf(float(existing.get("timer", 0.0)), dur)
		existing["duration"] = maxf(float(existing.get("duration", 0.0)), dur)
		existing["value"] = value
		existing["source"] = source
		existing["meta"] = meta.duplicate(true)
	else:
		_skill_control[kind] = {"timer": dur, "duration": dur, "value": value, "source": source, "meta": meta.duplicate(true)}
	if kind == "frozen" or kind == "petrified":
		_ensure_frozen_visual(kind == "petrified")


func apply_skill_knockback(dir: Vector3, force: float, launch: bool = false) -> void:
	## 技能击退/击飞（force 为水平冲量速度，launch=true 追加竖直速度）
	if state == AIState.DEAD:
		return
	var flat: Vector3 = Vector3(dir.x, 0.0, dir.z)
	if flat.length_squared() > 0.0001:
		flat = flat.normalized()
	_knock_vel += flat * maxf(force, 0.0)
	if launch:
		velocity.y = maxf(velocity.y, 4.6)


func has_skill_status(kind: String) -> bool:
	if _skill_control.has(kind):
		return float((_skill_control[kind] as Dictionary).get("timer", 0.0)) > 0.0
	return false


func is_skill_incapacitated() -> bool:
	return has_skill_status("frozen") or has_skill_status("petrified") or has_skill_status("stun") \
		or has_skill_status("banish") or has_skill_status("control")


func is_skill_rooted() -> bool:
	return is_skill_incapacitated() or has_skill_status("root")


func get_skill_speed_mult() -> float:
	if is_skill_rooted():
		return 0.0
	var mult: float = 1.0
	if has_skill_status("slow"):
		var ratio: float = clampf(float((_skill_control["slow"] as Dictionary).get("value", 0.5)), 0.0, 0.95)
		mult *= 1.0 - ratio
	return mult


func get_skill_damage_taken_mult() -> float:
	var mult: float = 1.0
	if has_skill_status("vulnerable"):
		mult *= 1.0 + float((_skill_control["vulnerable"] as Dictionary).get("value", 0.5))
	if has_skill_status("petrified"):
		mult *= 1.0 + float((_skill_control["petrified"] as Dictionary).get("value", 0.5))
	return mult


func get_skill_damage_out_mult() -> float:
	if has_skill_status("curse"):
		return clampf(float((_skill_control["curse"] as Dictionary).get("value", 0.85)), 0.05, 1.0)
	return 1.0


func _update_skill_statuses(delta: float) -> void:
	if not _skill_control.is_empty():
		for kind_v in _skill_control.keys():
			var kind: String = str(kind_v)
			var st: Dictionary = _skill_control[kind]
			st["timer"] = maxf(float(st.get("timer", 0.0)) - delta, 0.0)
			if float(st["timer"]) > 0.0:
				continue
			_skill_control.erase(kind)
			if kind == "banish":
				_set_skill_hidden(false)
				var stun_dur: float = float((st.get("meta", {}) as Dictionary).get("stun", 0.0))
				if stun_dur > 0.0 and state != AIState.DEAD:
					apply_skill_status("stun", stun_dur, 0.0, st.get("source", null), {})
			elif kind == "frozen" or kind == "petrified":
				if not has_skill_status("frozen") and not has_skill_status("petrified"):
					_clear_frozen_visual()
	# 控制状态（mind_control）：被控制单位周期性攻击最近的其他敌人
	if has_skill_status("control"):
		_charm_tick -= delta
		if _charm_tick <= 0.0:
			_charm_tick = 1.0
			_charm_attack_nearest()
	# 持续伤害（燃烧/中毒/流血等）
	for i in range(_skill_dots.size() - 1, -1, -1):
		var dot: Dictionary = _skill_dots[i]
		dot["timer"] = float(dot.get("timer", 0.0)) - delta
		dot["tick"] = float(dot.get("tick", 0.0)) - delta
		if float(dot["tick"]) <= 0.0 and state != AIState.DEAD:
			dot["tick"] = 1.0
			var dmg: float = float(dot.get("dps", 0.0))
			var src = dot.get("source", null)
			if dmg > 0.0:
				var before: float = hp
				take_damage(dmg, src, str(dot.get("damage_type", "physical")), 0.0, false)
				var dealt: float = maxf(before - hp, 0.0)
				var steal: float = float(dot.get("lifesteal", 0.0))
				if steal > 0.0 and dealt > 0.0 and src != null and is_instance_valid(src) and src.has_method("on_skill_lifesteal"):
					src.call("on_skill_lifesteal", dealt * steal)
		if float(dot["timer"]) <= 0.0:
			_skill_dots.remove_at(i)


func _charm_attack_nearest() -> void:
	## 精神控制：对最近的其他敌人造成一次攻击
	var target: NPC3D = null
	var best: float = 8.0
	for node in get_tree().get_nodes_in_group("npc3d"):
		if not (node is NPC3D) or node == self or (node as NPC3D).is_dead():
			continue
		var d: float = (node as Node3D).global_position.distance_to(global_position)
		if d < best:
			best = d
			target = node as NPC3D
	if target == null:
		return
	if combat_system != null:
		combat_system.deal_damage(self, target, int(damage * 0.6 * get_skill_damage_out_mult()), damage_type)
	else:
		target.take_damage(damage * 0.6, self, damage_type, 0.0, true)


func _ensure_frozen_visual(petrified: bool = false) -> void:
	if _frozen_visual != null and is_instance_valid(_frozen_visual):
		return
	_frozen_visual = MeshInstance3D.new()
	var box: BoxMesh = BoxMesh.new()
	box.size = Vector3(0.85, 1.75, 0.85)
	_frozen_visual.mesh = box
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	var col: Color = Color(0.62, 0.55, 0.45) if petrified else Color(0.55, 0.85, 1.0)
	mat.albedo_color = Color(col.r, col.g, col.b, 0.55)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.emission_enabled = true
	mat.emission = col
	mat.emission_energy_multiplier = 0.5
	_frozen_visual.material_override = mat
	_frozen_visual.position = Vector3(0, 0.9, 0)
	add_child(_frozen_visual)


func _clear_frozen_visual() -> void:
	if _frozen_visual != null and is_instance_valid(_frozen_visual):
		_frozen_visual.queue_free()
	_frozen_visual = null


func _set_skill_hidden(hidden: bool) -> void:
	_skill_hidden = hidden
	if _visual != null and _visual is Node3D:
		(_visual as Node3D).visible = not hidden
	if hidden:
		_hide_overhead_ui()
	if _frozen_visual != null and is_instance_valid(_frozen_visual):
		_frozen_visual.visible = not hidden


func take_damage(amount: float, source: Node = null, damage_type: String = "physical", armor_pen: float = 0.0, knockback: bool = true) -> void:
	if state == AIState.DEAD:
		return
	if has_skill_status("banish"):
		return
	# 技能易伤/石化增伤
	amount = amount * get_skill_damage_taken_mult()
	# 护甲减伤（§6.4）：护甲值 × damage_types 配置的 armor_scale；armor_pen 为无视护甲比例 0~1
	var armor_scale: float = DataRegistry.get_damage_type_armor_scale(damage_type)
	var eff_armor: float = armor * armor_scale * (1.0 - clampf(armor_pen, 0.0, 1.0))
	var final_amount: float = maxf(1.0, amount - eff_armor)
	hp = maxf(0.0, hp - final_amount)
	if final_amount > 0.0:
		EventBus.emit("damage_number", {
			"amount": final_amount,
			"position": global_position + Vector3(0, 1.4, 0),
			"kind": "flesh",
			"from_player": source is Player3D,
		})
	if source != null and final_amount > 0.0:
		_combat_indicator_timer = _combat_hold_seconds
	if _visual != null and _visual.has_method("play_flash"):
		_visual.play_flash()
	_refresh_label()
	# 受击反应：被动/胆小动物逃跑；中立/敌对反击（受击即拉仇恨，白天也会持续追击）
	if source is Player3D:
		player_ref = source
		_hate_timer = hate_duration
		if behavior == "passive" or behavior == "skittish":
			state = AIState.FLEE
		else:
			_provoked = true
			state = AIState.CHASE
		EventBus.emit("npc_aggro", {
			"npc_id": npc_id,
			"position": global_position,
			"reason": "damaged",
		})
	# 击退
	if knockback:
		var dir: Vector3 = (global_position - source.global_position) if source != null and source is Node3D else Vector3.FORWARD
		dir.y = 0.0
		if dir.length() > 0.001:
			velocity += dir.normalized() * 3.5
	if hp <= 0.0:
		_die()
	else:
		_update_boss_phase()


func _update_boss_phase() -> void:
	## Boss 阶段（内容体系 §13）：HP 低于阈值时伤害/移速逐阶段强化，并发事件
	if not is_boss:
		return
	var ratio: float = hp / maxf(max_hp, 1.0)
	var target: int = 1
	if _boss_phase3_hp > 0.0 and ratio <= _boss_phase3_hp:
		target = 3
	elif ratio <= _boss_phase2_hp:
		target = 2
	if target <= _boss_phase:
		return
	for p in range(_boss_phase + 1, target + 1):
		_boss_phase = p
		damage *= 1.3
		move_speed *= 1.15
		EventBus.emit("boss_stage_changed", {"npc_id": npc_id, "phase": p})


func _load_boss_skills(skills_v) -> void:
	## Boss 技能表解析（phase=解锁阶段，cooldown=冷却秒，telegraph=前摇秒）
	_boss_skills.clear()
	_boss_skill_cd.clear()
	if not (skills_v is Array):
		return
	for skill in skills_v:
		if skill is Dictionary and not (skill as Dictionary).is_empty():
			_boss_skill_cd[_boss_skills.size()] = 0.0
			_boss_skills.append(skill)


func _update_boss_skills(delta: float) -> void:
	## 技能调度：前摇结算优先；否则按阶段/冷却/距离选一个技能释放
	if _boss_skills.is_empty():
		return
	for key in _boss_skill_cd.keys():
		_boss_skill_cd[key] = maxf(float(_boss_skill_cd[key]) - delta, 0.0)
	if not _pending_skill.is_empty():
		_pending_timer -= delta
		if _pending_timer <= 0.0:
			_resolve_pending_skill()
		return
	if player_ref == null or not is_instance_valid(player_ref) or player_ref.hp <= 0.0:
		return
	if has_skill_status("silence") or is_skill_incapacitated():
		return
	if global_position.distance_to(player_ref.global_position) > aggro_range * 1.2:
		return
	for i in _boss_skills.size():
		var skill: Dictionary = _boss_skills[i]
		if int(skill.get("phase", 1)) > _boss_phase:
			continue
		if float(_boss_skill_cd.get(i, 0.0)) > 0.0:
			continue
		_boss_skill_cd[i] = float(skill.get("cooldown", 10.0))
		_cast_boss_skill(skill)
		return


func _cast_boss_skill(skill: Dictionary) -> void:
	match String(skill.get("type", "")):
		"summon":
			_summon_minions(str(skill.get("creature", "")), int(skill.get("count", 1)))
		"aoe":
			_pending_skill = skill.duplicate(true)
			_pending_timer = float(skill.get("telegraph", 0.8))
			_show_telegraph_ring(float(skill.get("radius", 3.0)))
		"beam":
			_pending_skill = skill.duplicate(true)
			_pending_timer = float(skill.get("telegraph", 1.0))
			var dir: Vector3 = player_ref.global_position - global_position
			dir.y = 0.0
			dir = dir.normalized() if dir.length() > 0.01 else Vector3.FORWARD
			_pending_skill["_direction"] = dir
			_show_telegraph_line(float(skill.get("range", 8.0)), float(skill.get("width", 1.2)), dir)


func _resolve_pending_skill() -> void:
	## 前摇结束：AOE 圆形判定 / 光束直线判定 → 伤害
	var skill: Dictionary = _pending_skill
	_pending_skill = {}
	_clear_telegraph()
	if skill.is_empty() or player_ref == null or not is_instance_valid(player_ref) or player_ref.hp <= 0.0:
		return
	var dmg: float = float(skill.get("damage", 20))
	match String(skill.get("type", "")):
		"aoe":
			if global_position.distance_to(player_ref.global_position) <= float(skill.get("radius", 3.0)) + 0.5:
				_deal_boss_skill_damage(dmg)
		"beam":
			var origin: Vector3 = global_position
			var dir: Vector3 = skill.get("_direction", Vector3.FORWARD)
			var to_player: Vector3 = player_ref.global_position - origin
			to_player.y = 0.0
			var along: float = to_player.dot(dir)
			var perp: float = (to_player - dir * along).length()
			if along >= 0.0 and along <= float(skill.get("range", 8.0)) \
					and perp <= float(skill.get("width", 1.2)) * 0.5 + 0.5:
				_deal_boss_skill_damage(dmg)


func _deal_boss_skill_damage(amount: float) -> void:
	if combat_system != null:
		combat_system.deal_damage(self, player_ref, int(round(amount)), "physical")
	else:
		player_ref.take_damage(amount, self)


func _summon_minions(creature_id: String, count: int) -> void:
	## 召唤小怪（Boss 数据 boss_skills.creature/count）
	var data = DataRegistry.get_data("creatures", creature_id)
	if not (data is Dictionary) or (data as Dictionary).is_empty():
		return
	var parent_node: Node = get_parent()
	if parent_node == null or count <= 0:
		return
	for _i in count:
		var npc: NPC3D = NPC3D.new()
		npc.name = "Minion"
		npc.setup(data, _terrain_world, player_ref)
		npc.time_system = time_system
		npc.combat_system = combat_system
		npc.use_navigation()
		parent_node.add_child(npc)
		var angle: float = randf() * TAU
		var pos: Vector3 = global_position + Vector3(cos(angle), 0, sin(angle)) * randf_range(2.0, 4.5)
		if _terrain_world != null:
			pos.y = _terrain_world.get_height(pos.x, pos.z) + 0.2
		npc.global_position = pos


func _show_telegraph_ring(radius: float) -> void:
	_clear_telegraph()
	var mesh: MeshInstance3D = MeshInstance3D.new()
	var cyl: CylinderMesh = CylinderMesh.new()
	cyl.top_radius = radius
	cyl.bottom_radius = radius
	cyl.height = 0.06
	cyl.radial_segments = 24
	mesh.mesh = cyl
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_color = Color(0.9, 0.2, 0.15, 0.35)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mesh.material_override = mat
	mesh.position = Vector3(0, 0.08, 0)
	add_child(mesh)
	_telegraph_node = mesh


func _show_telegraph_line(length: float, width: float, dir: Vector3) -> void:
	_clear_telegraph()
	var mesh: MeshInstance3D = MeshInstance3D.new()
	var box: BoxMesh = BoxMesh.new()
	box.size = Vector3(width, 0.06, length)
	mesh.mesh = box
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_color = Color(0.9, 0.2, 0.15, 0.3)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mesh.material_override = mat
	add_child(mesh)
	mesh.top_level = true
	var mid: Vector3 = global_position + dir * (length * 0.5)
	mesh.global_position = Vector3(mid.x, global_position.y + 0.08, mid.z)
	mesh.rotation.y = atan2(dir.x, dir.z)
	_telegraph_node = mesh


func _clear_telegraph() -> void:
	if _telegraph_node != null and is_instance_valid(_telegraph_node):
		_telegraph_node.queue_free()
	_telegraph_node = null


func _clear_pending_skill() -> void:
	_pending_skill = {}
	_pending_timer = 0.0
	_clear_telegraph()


func _die() -> void:
	state = AIState.DEAD
	_dead_timer = DEAD_FADE_TIME
	_hide_overhead_ui()
	_clear_pending_skill()
	_skill_control.clear()
	_skill_dots.clear()
	_clear_frozen_visual()
	_set_skill_hidden(false)
	_knock_vel = Vector3.ZERO
	died.emit(self)
	_drop_loot()
	# 死亡触发异能（explode_death / self_destruct）：范围伤害 + 爆炸闪光
	if not _trigger_ability.is_empty() and player_ref != null and is_instance_valid(player_ref):
		var aoe: float = float(_trigger_ability.get("aoe", 3.0))
		if global_position.distance_to(player_ref.global_position) <= aoe:
			if combat_system != null:
				combat_system.deal_damage(self, player_ref, int(_trigger_ability.get("damage", 20)), String(_trigger_ability.get("damage_type", "physical")))
			else:
				player_ref.take_damage(float(_trigger_ability.get("damage", 20)), self)
		var boom: MeshInstance3D = MeshInstance3D.new()
		var sphere: SphereMesh = SphereMesh.new()
		sphere.radius = aoe
		sphere.height = aoe * 2.0
		boom.mesh = sphere
		boom.position = Vector3(0, 0.8, 0)
		var boom_mat: StandardMaterial3D = StandardMaterial3D.new()
		boom_mat.albedo_color = Color(1.0, 0.45, 0.1, 0.55)
		boom_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		boom_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		boom.material_override = boom_mat
		add_child(boom)
	# 横切注入：广播被击杀单位属性，供 MOD（如新人类击杀触发晶核）按属性解析掉落
	var abilities_v = enemy_data.get("abilities", [])
	EventBus.emit("entity_death", {
		"entity_id": npc_id,
		"entity_name": npc_name,
		"category": str(enemy_data.get("category", "")),
		"position": global_position,
		"race": str(enemy_data.get("race", "")),
		"faction": faction_id,
		"behavior": behavior,
		"movement": movement_mode,
		"damage_type": damage_type,
		"abilities": abilities_v.duplicate() if abilities_v is Array else [],
		"max_hp": max_hp,
		"damage": damage,
		"armor": armor,
		"experience": int(enemy_data.get("experience", 0)),
		"is_boss": is_boss,
		"is_elite": is_elite,
		"is_boss_unit": is_boss_unit,
		"is_animal": is_animal,
		"is_first_kill": is_first_kill,
		"loot_mult": loot_mult,
	})
	if is_boss:
		EventBus.emit("boss_defeated", {"npc_id": npc_id, "npc_name": npc_name, "first_kill": is_first_kill})


func _drop_loot() -> void:
	## 死亡掉落：数据 drops 表 → 地面 ItemPickup（chance 判定，数量合并）
	## Boss 首杀使用 first_kill_drops（保底 T4 材料），重复击杀使用 drops
	var table_key: String = "drops"
	if is_boss and is_first_kill and enemy_data.has("first_kill_drops"):
		table_key = "first_kill_drops"
	var drops_v = enemy_data.get(table_key, [])
	if not (drops_v is Array):
		return
	var parent_node: Node = get_parent()
	if parent_node == null:
		return
	for drop in (drops_v as Array):
		if not (drop is Dictionary):
			continue
		if randf() > float((drop as Dictionary).get("chance", 1.0)):
			continue
		_spawn_loot_entry(str((drop as Dictionary).get("id", "")), float((drop as Dictionary).get("count", 1)))
	# 精英必掉（§12.1）：额外保底 1 份配饰制作材料
	if is_elite and not _elite_guaranteed_drop.is_empty():
		_spawn_loot_entry(str(_elite_guaranteed_drop.get("id", "")),
			float(_elite_guaranteed_drop.get("count", 1)))


func _spawn_loot_entry(drop_id: String, count: float) -> void:
	if drop_id.is_empty():
		return
	var parent_node: Node = get_parent()
	if parent_node == null:
		return
	var item_v = DataRegistry.get_item(drop_id)
	if item_v == null:
		item_v = DataRegistry.get_data("tools", drop_id)
	if not (item_v is Dictionary):
		return
	var item: Dictionary = (item_v as Dictionary).duplicate(true)
	item["quantity"] = maxi(1, int(round(count * loot_mult * DifficultyManager.get_resource_drop_mult())))
	var pickup: ItemPickup = ItemPickup.new()
	pickup.setup(item)
	parent_node.add_child(pickup)
	var offset: Vector3 = Vector3(randf_range(-1.0, 1.0), 0, randf_range(-1.0, 1.0))
	var ppos: Vector3 = global_position + offset
	if _terrain_world != null:
		ppos.y = _terrain_world.get_height(ppos.x, ppos.z) + 0.1
	pickup.global_position = ppos


func _handle_death(delta: float) -> void:
	## 死亡表现：倒地下沉 + 渐隐
	_dead_timer -= delta
	var t: float = clampf(_dead_timer / DEAD_FADE_TIME, 0.0, 1.0)
	if _visual != null and _visual.has_method("set_fade"):
		_visual.set_fade(t)
	_hide_overhead_ui()
	position.y -= delta * 0.4
	if _dead_timer <= 0.0:
		queue_free()


func is_dead() -> bool:
	return state == AIState.DEAD


func revive_by_skill() -> void:
	## 复活术：被击败但尚未消散的单位被复活（回满生命并清除异常状态）
	if state != AIState.DEAD:
		return
	state = AIState.IDLE
	hp = max_hp
	_dead_timer = 0.0
	_skill_control.clear()
	_skill_dots.clear()
	_knock_vel = Vector3.ZERO
	_hide_overhead_ui()
	_clear_frozen_visual()
	_set_skill_hidden(false)
	visible = true
	if _visual != null and _visual.has_method("set_fade"):
		_visual.set_fade(1.0)
	_refresh_label()
