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

var _source: Node3D = null
var _target: Node3D = null
var _direction: Vector3 = Vector3.FORWARD
var _life_left: float = 0.0
var _combat_system: CombatSystem = null


func setup(source: Node3D, target: Node3D, p_damage: float, p_speed: float, p_lifetime: float, p_color: Color = Color(0.4, 0.75, 0.2)) -> void:
	_source = source
	_target = target
	damage = p_damage
	speed = p_speed
	lifetime = p_lifetime
	color = p_color


func _ready() -> void:
	_life_left = lifetime
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_color = color
	mat.emission_enabled = true
	mat.emission = color
	mat.emission_energy_multiplier = 1.6
	var mesh: MeshInstance3D = MeshInstance3D.new()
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
		queue_free()
		return
	# 命中：接近目标（且已离开发射者一段距离避免自伤）
	if _target != null and is_instance_valid(_target):
		var dist: float = global_position.distance_to(_target.global_position + Vector3(0, 0.9, 0))
		if dist <= HIT_RADIUS and global_position.distance_to(_source.global_position if _source != null else global_position) > 0.6:
			_hit()
			return

func _hit() -> void:
	if combat_system_ref() != null:
		combat_system_ref().deal_damage(_source, _target, int(damage))
	elif _target.has_method("take_damage"):
		_target.take_damage(damage, _source)
	queue_free()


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
