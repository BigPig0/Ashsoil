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

## 点目标模式（玩家技能）：飞向目标点，到达后按 aoe 溅射（无节点目标）
var point_mode: bool = false
var point_target: Vector3 = Vector3.ZERO
var aoe: float = 0.0
var mesh_shape: String = "sphere"		## sphere / cone / bolt（按技能视觉原型）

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
			cone.bottom_radius = 0.16
			cone.height = 0.55
			mesh.mesh = cone
			mesh.rotation.x = PI / 2.0		# 锥尖朝前
		"bolt":
			var bolt: BoxMesh = BoxMesh.new()
			bolt.size = Vector3(0.1, 0.1, 0.7)
			mesh.mesh = bolt
		_:
			var sphere: SphereMesh = SphereMesh.new()
			sphere.radius = 0.14
			sphere.height = 0.28
			mesh.mesh = sphere
	mesh.material_override = mat
	add_child(mesh)
	# 初始方向：指向目标胸口（全 3D 向量，含高低差补偿）
	if _target != null and is_instance_valid(_target):
		var aim: Vector3 = (_target.global_position + Vector3(0, 0.9, 0)) - global_position
		if aim.length() > 0.01:
			_direction = aim.normalized()


func _physics_process(delta: float) -> void:
	global_position += _direction * speed * delta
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


func _explode_at_point() -> void:
	## 到达目标点：AoE 溅射全部敌人 + 爆炸环视觉；无 aoe 时命中最近敌人（单体弹）
	if _exploded:
		return
	_exploded = true
	var cs: CombatSystem = combat_system_ref()
	if aoe > 0.0:
		_spawn_ring(point_target, aoe, color)
		for node in get_tree().get_nodes_in_group("npc3d"):
			if node is NPC3D and not (node as NPC3D).is_dead():
				if (node as NPC3D).global_position.distance_to(point_target) <= aoe:
					if cs != null:
						cs.deal_damage(_source, node, int(damage))
					elif node.has_method("take_damage"):
						node.take_damage(damage, _source)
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
				cs.deal_damage(_source, nearest, int(damage))
			elif nearest.has_method("take_damage"):
				nearest.take_damage(damage, _source)
	queue_free()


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
	if combat_system_ref() != null:
		combat_system_ref().deal_damage(_source, _target, int(damage))
	elif _target.has_method("take_damage"):
		_target.take_damage(damage, _source)
	_try_apply_buff(_target)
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
