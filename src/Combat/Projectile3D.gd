extends Node3D
class_name Projectile3D
## 3D 弹射物（Phase 5 后期，对齐 2D Projectile 语义）：直线飞行 + 命中距离判定 + 存活时长
##
## 用途：丧尸毒液喷射等远程异能（ability.projectile → projectiles 数据速度/时长）
## 伤害经 CombatSystem.deal_damage（entity_damaged MOD 钩子）

const HIT_RADIUS: float = 0.7

var damage: float = 5.0
var speed: float = 12.0
var lifetime: float = 2.0
var color: Color = Color(0.4, 0.75, 0.2)
var buff_apply: String = ""		## 命中附加的负面状态 ID（ability.buff_apply，策划 §2.18.7）
var buff_chance: float = 1.0	## 附加概率
var damage_type: String = "physical"	## 伤害类型（damage_types 配置 armor_scale 参与目标减伤）

## 点目标模式（玩家技能）：飞向目标点，到达后按 aoe 溅射（无节点目标）
var point_mode: bool = false
var point_target: Vector3 = Vector3.ZERO
var aoe: float = 0.0
var mesh_shape: String = "sphere"		## sphere / cone / bolt（按技能视觉原型）
var fx_style: String = ""			## 技能弹体视觉风格（fireball/ice/shadow/wind/soul 等）
var skill_mode: bool = false		## 玩家技能弹体：命中/爆炸由 Player3D.on_skill_projectile_* 统一结算
var piercing: bool = false			## 穿透：命中后继续飞行
var max_hits: int = 4
var armor_pen: float = 0.0			## 无视护甲比例（非 skill_mode 时生效）
var skill_effects: Array = []		## 技能效果标记（供 Player3D 回调读取）
var hit_targets: Array = []			## 已穿透命中目标（防重复伤害）

## 朝前飞行模式（V4.0 左键固定朝前）：按碰撞体积命中单位，射程耗尽后消失/爆炸
var forward_mode: bool = false
var max_distance: float = 12.0
var hit_radius: float = 0.3
var ignore_height: bool = true		## 第三人称：只按水平距离判定（2D 手感）；第一人称：按 3D 距离考虑高度
var _traveled: float = 0.0

var _source: Node3D = null
var _target: Node3D = null
var _direction: Vector3 = Vector3.FORWARD
var _life_left: float = 0.0
var _combat_system: CombatSystem = null
var _exploded: bool = false


func setup(source: Node3D, target: Node3D, p_damage: float, p_speed: float, p_lifetime: float, p_color: Color = Color(0.4, 0.75, 0.2)) -> void:
	_source = source
	_target = target
	damage = p_damage
	speed = p_speed
	lifetime = p_lifetime
	color = p_color


func setup_forward(source: Node3D, p_damage: float, p_speed: float, p_max_distance: float,
		p_radius: float, p_color: Color, p_direction: Vector3) -> void:
	## 朝前弹道：从手部沿朝向飞行 max_distance，碰撞半径 p_radius
	_source = source
	damage = p_damage
	speed = maxf(p_speed, 1.0)
	max_distance = maxf(p_max_distance, 1.0)
	hit_radius = maxf(p_radius, 0.1)
	color = p_color
	_direction = p_direction.normalized()
	forward_mode = true
	lifetime = max_distance / speed + 0.5



func _ready() -> void:
	_life_left = lifetime
	add_to_group("projectiles3d")
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_color = color
	mat.emission_enabled = true
	mat.emission = color
	mat.emission_energy_multiplier = 1.6
	var mesh: MeshInstance3D = MeshInstance3D.new()
	match mesh_shape:
		"cone":
			var cone: CylinderMesh = CylinderMesh.new()
			cone.top_radius = 0.02
			cone.bottom_radius = 0.22
			cone.height = 0.68
			mesh.mesh = cone
			mesh.rotation.x = PI / 2.0		# 锥尖朝前
		"bolt":
			var bolt: BoxMesh = BoxMesh.new()
			bolt.size = Vector3(0.12, 0.12, 0.85)
			mesh.mesh = bolt
		_:
			var sphere: SphereMesh = SphereMesh.new()
			sphere.radius = 0.22 if fx_style == "fireball" or fx_style == "shadow" else 0.16
			sphere.height = sphere.radius * 2.0
			mesh.mesh = sphere
			if fx_style == "wind" or fx_style == "wind_blade":
				mesh.scale = Vector3(1.8, 0.35, 0.7)
			elif fx_style == "soul":
				mesh.scale = Vector3(0.8, 0.8, 1.5)
	mesh.material_override = mat
	add_child(mesh)
	# 弹体尾迹粒子 + 点光源（技能与普通弹体都有可见拖尾）
	var trail: CPUParticles3D = CPUParticles3D.new()
	trail.amount = 14
	trail.lifetime = 0.35
	trail.local_coords = false
	trail.direction = Vector3.ZERO
	trail.spread = 180.0
	trail.initial_velocity_min = 0.0
	trail.initial_velocity_max = 0.4
	trail.gravity = Vector3.ZERO
	trail.scale_amount_min = 0.5
	trail.scale_amount_max = 1.0
	var trail_mesh: SphereMesh = SphereMesh.new()
	trail_mesh.radius = 0.055
	trail_mesh.height = 0.11
	trail_mesh.radial_segments = 6
	trail_mesh.rings = 3
	var trail_mat: StandardMaterial3D = StandardMaterial3D.new()
	trail_mat.albedo_color = Color(color.r, color.g, color.b, 0.75)
	trail_mat.emission_enabled = true
	trail_mat.emission = color
	trail_mat.emission_energy_multiplier = 1.4
	trail_mesh.material = trail_mat
	trail.mesh = trail_mesh
	add_child(trail)
	var glow: OmniLight3D = OmniLight3D.new()
	glow.light_color = color
	glow.light_energy = 1.2
	glow.omni_range = 3.0
	add_child(glow)
	# 初始方向：点目标/追踪模式指向目标胸口；朝前模式沿用 setup_forward 的方向
	if not forward_mode and _target != null and is_instance_valid(_target):
		var aim: Vector3 = (_target.global_position + Vector3(0, 0.9, 0)) - global_position
		if aim.length() > 0.01:
			_direction = aim.normalized()


func _trace_world(from_pos: Vector3, to_pos: Vector3) -> Dictionary:
	## 弹道线段扫掠：命中墙壁/树木/矿物/石头/放置物等 StaticBody（layer 1）；排除发射者自身
	if get_world_3d() == null:
		return {}
	var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	if space == null:
		return {}
	var exclude: Array[RID] = []
	if _source is CollisionObject3D:
		var src_rid: RID = (_source as CollisionObject3D).get_rid()
		if src_rid.is_valid():
			exclude.append(src_rid)
	var q: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(from_pos, to_pos, 1, exclude)
	var hit: Dictionary = space.intersect_ray(q)
	if hit.is_empty():
		return {}
	var col = hit.get("collider")
	if col is TerrainChunk:
		return {}	# 地面不作为弹道阻挡（保留贴地射击表现）
	return hit


func _on_world_collision(hit: Dictionary) -> void:
	## 遇到墙壁/建筑/树木/矿物/物品：停在此处；aoe 弹爆炸，普通弹消失并广播 projectile_impact
	var col = hit.get("collider")
	var hit_pos: Vector3 = hit.get("position", global_position)
	var normal: Vector3 = hit.get("normal", Vector3.UP)
	global_position = hit_pos
	if _target != null and is_instance_valid(_target) and col == _target and _target is Player3D:
		_hit()
		return
	var info: Dictionary = {
		"position": hit_pos, "normal": normal, "collider": col,
		"projectile": self, "source": _source, "damage": damage, "damage_type": damage_type,
	}
	EventBus.emit("projectile_impact", info)
	if col != null and col.has_method("on_projectile_impact"):
		col.call("on_projectile_impact", info)
	if aoe > 0.0:
		point_target = hit_pos
		_explode_at_point()
	else:
		queue_free()


func _physics_process(delta: float) -> void:
	if forward_mode:
		_process_forward(delta)
		return
	var prev: Vector3 = global_position
	var next_pos: Vector3 = prev + _direction * speed * delta
	var world_hit: Dictionary = _trace_world(prev, next_pos)
	if not world_hit.is_empty():
		_on_world_collision(world_hit)
		return
	global_position = next_pos
	_life_left -= delta
	if _life_left <= 0.0:
		if point_mode and aoe > 0.0:
			_explode_at_point()
		else:
			queue_free()
		return
	if point_mode:
		# 点目标模式：接近目标点即爆炸（_explode_at_point 内部处理 aoe 溅射/单体命中）
		if global_position.distance_to(point_target) <= maxf(speed * delta * 2.5, 0.8):
			_explode_at_point()
		return
	# 命中：接近目标（且已离开发射者一段距离避免自伤）
	if _target != null and is_instance_valid(_target):
		var dist: float = global_position.distance_to(_target.global_position + Vector3(0, 0.9, 0))
		if dist <= HIT_RADIUS and global_position.distance_to(_source.global_position if _source != null else global_position) > 0.6:
			_hit()
			return


func _process_forward(delta: float) -> void:
	## 朝前弹道：先扫掠静态障碍（墙壁/树木/矿物/物品），再检测单位碰撞；射程耗尽后按 aoe 爆炸或消失
	var prev: Vector3 = global_position
	var step: Vector3 = _direction * speed * delta
	var next_pos: Vector3 = prev + step
	if _traveled + step.length() > 0.05:
		var world_hit: Dictionary = _trace_world(prev, next_pos)
		if not world_hit.is_empty():
			_on_world_collision(world_hit)
			return
	global_position = next_pos
	_traveled += step.length()
	var seg_len_sq: float = maxf(step.length_squared(), 0.0001)
	# 离开发射者 0.45m 后才开始判定，避免起手自伤
	if _traveled > 0.45:
		for node in get_tree().get_nodes_in_group("npc3d"):
			if not (node is NPC3D) or node == _source:
				continue
			var npc: NPC3D = node as NPC3D
			if npc.is_dead():
				continue
			var center: Vector3 = npc.global_position + Vector3(0, 0.9, 0)
			var t: float = clampf((center - prev).dot(step) / seg_len_sq, 0.0, 1.0)
			var closest: Vector3 = prev + step * t
			var hdx: float = closest.x - center.x
			var hdz: float = closest.z - center.z
			var horiz: float = sqrt(hdx * hdx + hdz * hdz)
			var hit_ok: bool = false
			if ignore_height:
				# 第三人称：忽略高度，水平距离命中即可（与 2D 体验一致）
				hit_ok = horiz <= hit_radius + 0.45
			else:
				# 第一人称：把单位当作竖直胶囊（脚上 0.2m ~ 1.75m），命中身体任意高度都算命中
				var axis_y: float = clampf(closest.y, npc.global_position.y + 0.2, npc.global_position.y + 1.75)
				var ddx: float = closest.x - npc.global_position.x
				var ddz: float = closest.z - npc.global_position.z
				var ddy: float = closest.y - axis_y
				var tolerance: float = hit_radius + 0.45
				hit_ok = ddx * ddx + ddz * ddz + ddy * ddy <= tolerance * tolerance
			if hit_ok:
				if hit_targets.has(npc):
					continue
				# aoe 弹体：直接在命中点爆炸（范围内单位统一结算）
				if aoe > 0.0:
					point_target = global_position
					_explode_at_point()
					return
				_hit_target(npc)
				if piercing and _exploded == false and is_instance_valid(self) and hit_targets.size() < max_hits:
					continue
				return
	if _traveled >= max_distance:
		if aoe > 0.0:
			point_target = global_position
			_explode_at_point()
		elif skill_mode and _source != null and is_instance_valid(_source) and _source.has_method("on_skill_projectile_expire"):
			_source.call("on_skill_projectile_expire", self)
			queue_free()
		else:
			queue_free()


func _hit_target(target: NPC3D) -> void:
	if target == null or not is_instance_valid(target):
		queue_free()
		return
	if hit_targets.has(target):
		return
	hit_targets.append(target)
	if skill_mode and _source != null and is_instance_valid(_source) and _source.has_method("on_skill_projectile_hit"):
		_source.call("on_skill_projectile_hit", target, self)
		_spawn_hit_flash(target.global_position + Vector3(0, 0.9, 0))
	else:
		if combat_system_ref() != null:
			combat_system_ref().deal_damage(_source, target, int(damage), damage_type, armor_pen)
		elif target.has_method("take_damage"):
			target.take_damage(damage, _source, damage_type, armor_pen)
		_try_apply_buff(target)
		_spawn_hit_flash(target.global_position + Vector3(0, 0.9, 0))
	if not (piercing and hit_targets.size() < max_hits):
		queue_free()


func _explode_at_point() -> void:
	## 到达目标点：AoE 溅射全部敌人 + 爆炸环视觉；无 aoe 时命中最近敌人（单体弹）
	if _exploded:
		return
	_exploded = true
	var cs: CombatSystem = combat_system_ref()
	if skill_mode and _source != null and is_instance_valid(_source) and _source.has_method("on_skill_projectile_explode"):
		_source.call("on_skill_projectile_explode", point_target, self)
		queue_free()
		return
	if aoe > 0.0:
		_spawn_ring(point_target, aoe, color)
		for node in get_tree().get_nodes_in_group("npc3d"):
			if node is NPC3D and not (node as NPC3D).is_dead():
				if (node as NPC3D).global_position.distance_to(point_target) <= aoe:
					if cs != null:
						cs.deal_damage(_source, node, int(damage), damage_type, armor_pen)
					elif node.has_method("take_damage"):
						node.take_damage(damage, _source, damage_type, armor_pen)
	else:
		# 单体弹（如冰锥/雷矢）：落点 1.2m 内最近敌人受击
		var nearest: NPC3D = null
		var nearest_dist: float = 1.2
		for node in get_tree().get_nodes_in_group("npc3d"):
			if node is NPC3D and not (node as NPC3D).is_dead():
				var d: float = (node as NPC3D).global_position.distance_to(point_target)
				if d < nearest_dist:
					nearest = node
					nearest_dist = d
		if nearest != null:
			if cs != null:
				cs.deal_damage(_source, nearest, int(damage), damage_type, armor_pen)
			elif nearest.has_method("take_damage"):
				nearest.take_damage(damage, _source, damage_type, armor_pen)
	queue_free()


func _spawn_hit_flash(pos: Vector3) -> void:
	## 命中处扩散闪光（技能/普通弹体通用）
	var host: Node = get_tree().current_scene if get_tree() != null else null
	if host == null:
		return
	SkillVfx.spawn_sphere_burst(host, pos, 0.55 if aoe <= 0.0 else maxf(aoe * 0.6, 0.8), color, 0.3)


func _spawn_ring(pos: Vector3, radius: float, ring_color: Color) -> void:
	## 地面扩散环（技能 AoE 视觉，异步放大后消散）
	var ring: MeshInstance3D = MeshInstance3D.new()
	var torus: TorusMesh = TorusMesh.new()
	torus.inner_radius = radius * 0.9
	torus.outer_radius = radius
	ring.mesh = torus
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_color = Color(ring_color.r, ring_color.g, ring_color.b, 0.7)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ring.material_override = mat
	get_tree().current_scene.add_child(ring)
	ring.global_position = Vector3(pos.x, pos.y + 0.1, pos.z)
	var tween: Tween = get_tree().create_tween()
	tween.tween_property(ring, "scale", Vector3.ONE * 1.6, 0.35)
	tween.parallel().tween_property(mat, "albedo_color:a", 0.0, 0.35)
	tween.tween_callback(ring.queue_free)

func _hit() -> void:
	if skill_mode and _source != null and is_instance_valid(_source) and _source.has_method("on_skill_projectile_hit"):
		_source.call("on_skill_projectile_hit", _target, self)
		_spawn_hit_flash(_target.global_position + Vector3(0, 0.9, 0))
	else:
		if combat_system_ref() != null:
			combat_system_ref().deal_damage(_source, _target, int(damage), damage_type, armor_pen)
		elif _target.has_method("take_damage"):
			_target.take_damage(damage, _source, damage_type, armor_pen)
		_try_apply_buff(_target)
		_spawn_hit_flash(_target.global_position + Vector3(0, 0.9, 0))
	queue_free()


func _try_apply_buff(target: Node3D) -> void:
	## 命中附加负面状态（能力数据 buff_apply/buff_chance；目标需实现 apply_debuff）
	if buff_apply.is_empty() or target == null or not is_instance_valid(target):
		return
	if randf() > clampf(buff_chance, 0.0, 1.0):
		return
	if target.has_method("apply_debuff"):
		target.call("apply_debuff", buff_apply)


func set_combat_system(system: CombatSystem) -> void:
	_combat_system = system


func combat_system_ref() -> CombatSystem:
	## 优先用注入的引用，否则从目标场景树找 Main 的 CombatSystem 节点
	if _combat_system != null:
		return _combat_system
	var scene = get_tree().current_scene if get_tree() != null else null
	if scene != null and scene.has_node("CombatSystem"):
		return scene.get_node("CombatSystem") as CombatSystem
	return null
