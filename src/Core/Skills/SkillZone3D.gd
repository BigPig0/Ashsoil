extends Node3D
class_name SkillZone3D
## 异能持续区域：按 tick 结算伤害/状态/牵引/治疗/分身，可生成阻挡墙体碰撞并挂载持续视觉

var owner_player: Player3D = null
var skill: Dictionary = {}
var cfg: Dictionary = {}
var color: Color = Color(0.7, 0.7, 1.0)
var duration: float = 3.0
var radius: float = 3.0
var tick_interval: float = 0.5
var kind: String = ""
var follow_caster: bool = false
var _time_left: float = 0.0
var _tick_timer: float = 0.0
var _dir: Vector3 = Vector3.FORWARD
var _wall_half: float = 0.0
var _block_body: StaticBody3D = null


func setup(p_player: Player3D, skill_data: Dictionary, zone_cfg: Dictionary, p_color: Color, dir: Vector3, p_pos: Vector3) -> void:
	owner_player = p_player
	skill = skill_data
	cfg = zone_cfg
	color = p_color
	kind = str(cfg.get("kind", ""))
	duration = maxf(float(cfg.get("duration", 3.0)), 0.1)
	radius = maxf(float(cfg.get("radius", 3.0)), 0.5)
	tick_interval = maxf(float(cfg.get("tick", 0.5)), 0.1)
	follow_caster = bool(cfg.get("follow_caster", false))
	_dir = dir.normalized() if dir.length_squared() > 0.001 else Vector3.FORWARD
	_time_left = duration
	_tick_timer = 0.0
	global_position = p_pos
	if _dir.length_squared() > 0.001:
		rotation.y = atan2(_dir.x, _dir.z)
	SkillVfx.make_zone_visual(self, kind, radius, color, duration, Vector3.ZERO)
	if bool(cfg.get("block", false)):
		_wall_half = maxf(float(cfg.get("wall_length", 4.0)), 1.0) * 0.5
		var wall_h: float = maxf(float(cfg.get("wall_height", 2.0)), 1.0)
		SkillVfx.spawn_block_wall(self, _wall_half * 2.0, wall_h, kind, color)
		_block_body = StaticBody3D.new()
		_block_body.collision_layer = 1
		_block_body.collision_mask = 0
		var col: CollisionShape3D = CollisionShape3D.new()
		var shape: BoxShape3D = BoxShape3D.new()
		shape.size = Vector3(_wall_half * 2.0, wall_h, 0.4)
		col.shape = shape
		col.position = Vector3(0, wall_h * 0.5, 0)
		_block_body.add_child(col)
		add_child(_block_body)


func _physics_process(delta: float) -> void:
	if owner_player == null or not is_instance_valid(owner_player):
		queue_free()
		return
	if follow_caster:
		var p: Vector3 = owner_player.global_position
		global_position = Vector3(p.x, p.y, p.z)
	_time_left -= delta
	if _time_left <= 0.0:
		queue_free()
		return
	_tick_timer -= delta
	if _tick_timer > 0.0:
		return
	_tick_timer = tick_interval
	_do_tick()


func _do_tick() -> void:
	if owner_player == null or not is_instance_valid(owner_player) or get_tree() == null:
		return
	# 治疗区域：为施法者持续回复生命
	var heal_pct: float = float(cfg.get("heal_pct_per_sec", 0.0))
	if heal_pct > 0.0 and not owner_player.creative_mode:
		owner_player.hp = minf(owner_player.max_hp, owner_player.hp + owner_player.max_hp * heal_pct * tick_interval)
		owner_player.hp_changed.emit(owner_player.hp, owner_player.max_hp)
	# 能量/持续增益区域在施放时已挂 buff，这里只负责视觉与周期性效果
	var dps: float = float(cfg.get("dps", 0.0))
	var dtype: String = str(cfg.get("damage_type", "physical"))
	var effects_v = cfg.get("effects", [])
	var effects: Array = effects_v if effects_v is Array else []
	var slow_ratio: float = float(cfg.get("slow_ratio", 0.0))
	var slow_dur: float = float(cfg.get("slow_duration", 0.6))
	var pull: float = float(cfg.get("pull", 0.0))
	var knock_force: float = float(cfg.get("knockback_force", 0.0))
	var clone_mode: bool = bool(cfg.get("clone", false))
	var params: Dictionary = SkillResolver.skill_params(skill).duplicate(true)
	for k in ["anti_zombie_mult", "anti_mechanical_mult", "armor_pen", "execute_threshold"]:
		if cfg.has(k):
			params[k] = cfg[k]
	var damage_mult: float = owner_player.get_skill_damage_multiplier(skill, null)
	var wall_hit: bool = bool(cfg.get("block", false)) and _wall_half > 0.0
	for node in get_tree().get_nodes_in_group("npc3d"):
		if not (node is NPC3D):
			continue
		var npc: NPC3D = node as NPC3D
		if npc.is_dead():
			continue
		var to_target: Vector3 = npc.global_position - global_position
		if wall_hit:
			# 墙体区域：局部坐标矩形判定（沿墙长度方向 X，厚度 Z）
			var local_p: Vector3 = global_transform.affine_inverse() * npc.global_position
			if absf(local_p.x) > _wall_half + 0.45 or absf(local_p.z) > 0.9:
				continue
		elif Vector2(to_target.x, to_target.z).length() > radius:
			continue
		if clone_mode and dps > 0.0:
			# 分身只攻击最近的单个敌人
			if _nearest_enemy_distance() < Vector2(to_target.x, to_target.z).length() - 0.01:
				continue
		if pull > 0.0:
			var flat: Vector3 = -to_target
			flat.y = 0.0
			if flat.length() > 0.3:
				npc.apply_skill_knockback(flat.normalized(), pull * tick_interval * 4.0, false)
		if knock_force > 0.0 and to_target.length() > 0.01:
			npc.apply_skill_knockback(to_target.normalized(), knock_force, false)
		if dps > 0.0:
			owner_player.deal_skill_effect_damage(npc, dps * tick_interval * damage_mult, dtype, params)
		if slow_ratio > 0.0:
			npc.apply_skill_status("slow", slow_dur, slow_ratio, owner_player, {})
		for eff_v in effects:
			var eff_name: String = str(eff_v)
			owner_player.apply_skill_effect_to_npc(npc, skill, eff_name, _dir * -1.0, true)


func _nearest_enemy_distance() -> float:
	# clone 攻击最近敌人：返回距本区域中心最近存活敌方距离（无敌人返回 INF）
	var best: float = INF
	for node in get_tree().get_nodes_in_group("npc3d"):
		if not (node is NPC3D) or (node as NPC3D).is_dead():
			continue
		var d: Vector3 = (node as Node3D).global_position - global_position
		var l: float = Vector2(d.x, d.z).length()
		if l <= radius and l < best:
			best = l
	return best



