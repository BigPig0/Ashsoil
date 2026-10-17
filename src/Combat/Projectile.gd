extends Area2D
class_name Projectile
## 投射物（远程攻击）
## 数据驱动：从武器配置的 attack_types.RANGED.projectile 字段加载
## 物理模型：position + velocity，AABB 检测 NPC 命中，tile 检测撞墙消失
##
## 配置字段（武器 JSON 中 attack_types.RANGED.projectile）：
##   size: [w, h]        AABB 像素尺寸
##   speed: float         速度（像素/秒）
##   lifetime: float      存活秒数（超时自动销毁）
##   pierce: int          穿透次数（命中 N 个目标后消失；0 表示命中即销毁）
##   gravity: float       重力加速度（像素/秒²，0 表示直线飞行；JSON 字段名，GDScript 变量为 proj_gravity 以避开 Area2D 内置属性）
##   texture: String      可选，贴图路径
##   color: [r,g,b,a]     可选，无贴图时用色块

const TILE_SIZE: int = 32

var velocity: Vector2 = Vector2.ZERO
var lifetime: float = 2.0
var pierce: int = 0
var proj_gravity: float = 0.0
var damage: int = 10
var knockback: float = 50.0
var _hit_targets: Array[Node] = []  # 已命中目标（避免重复）
var _hit_objects: Array[Vector2] = []  # 已命中对象 root_pos（避免重复）
var _age: float = 0.0
var _collision_shape: CollisionShape2D
var _world: Node  # World 节点（用于查 tile）
var _source: Node = null  # 攻击者（用于 §2.11.2 属性公式）
var _attack_type_def: Dictionary = {}  # 完整 attack_type 定义（用于 calculate_damage）
var _attack_type: String = "ranged"
var _attack_method: String = "arrow"  # 攻击方式（attack_methods 类别，用于决定伤害公式）

## 初始化投射物
func init(start_pos: Vector2, direction: Vector2, projectile_data: Dictionary, dmg: int, kb: float, world: Node, source: Node = null, attack_type_def: Dictionary = {}) -> void:
	position = start_pos
	damage = dmg
	knockback = kb
	_world = world
	_source = source
	_attack_type_def = attack_type_def.duplicate(true)
	_attack_type = String(attack_type_def.get("type", "ranged"))
	_attack_method = String(attack_type_def.get("method", attack_type_def.get("type", "arrow")))
	# 速度
	var speed: float = float(projectile_data.get("speed", 400.0))
	velocity = direction.normalized() * speed
	# 生命周期
	lifetime = float(projectile_data.get("lifetime", 2.0))
	# 穿透
	pierce = int(projectile_data.get("pierce", 0))
	proj_gravity = float(projectile_data.get("gravity", 0.0))
	# 创建碰撞形状（AABB）
	var size_arr = projectile_data.get("size", [4, 4])
	var w: float = 4.0
	var h: float = 4.0
	if size_arr is Array and size_arr.size() >= 2:
		w = float(size_arr[0])
		h = float(size_arr[1])
	var shape := RectangleShape2D.new()
	shape.size = Vector2(w, h)
	_collision_shape = CollisionShape2D.new()
	_collision_shape.shape = shape
	add_child(_collision_shape)
	# 可选：贴图或色块
	var tex_path: String = String(projectile_data.get("texture", ""))
	if not tex_path.is_empty():
		var tex = AssetsPaths.load_texture(tex_path)
		if tex:
			var sprite := Sprite2D.new()
			sprite.texture = tex
			add_child(sprite)
	else:
		var color_arr = projectile_data.get("color", [1.0, 0.8, 0.0, 1.0])
		if color_arr is Array and color_arr.size() >= 4:
			var rect := ColorRect.new()
			rect.size = Vector2(w, h)
			rect.position = Vector2(-w / 2.0, -h / 2.0)
			rect.color = Color(float(color_arr[0]), float(color_arr[1]), float(color_arr[2]), float(color_arr[3]))
			add_child(rect)
	# 监听 area_entered（命中其他角色）
	area_entered.connect(_on_area_entered)
	# 加入 group 方便统一管理
	add_to_group("projectiles")

func _physics_process(delta: float) -> void:
	# 重力
	velocity.y += proj_gravity * delta
	# 移动
	position += velocity * delta
	# 生命周期
	_age += delta
	if _age >= lifetime:
		queue_free()
		return
	# tile 碰撞（撞墙消失）
	if _check_tile_collision():
		queue_free()
		return

## tile 碰撞检测：投射物 AABB 覆盖的 tile 任意一个是固体就消失
## 同时检测对象 sprite AABB 相交（命中配置了 ranged 交互的对象）
func _check_tile_collision() -> bool:
	if _world == null:
		return false
	var aabb: Rect2 = _get_aabb()
	var tx_min: int = int(floor(aabb.position.x / TILE_SIZE))
	var tx_max: int = int(floor((aabb.position.x + aabb.size.x - 0.01) / TILE_SIZE))
	var ty_min: int = int(floor(aabb.position.y / TILE_SIZE))
	var ty_max: int = int(floor((aabb.position.y + aabb.size.y - 0.01) / TILE_SIZE))
	# 1. 检查对象 sprite AABB 命中（遍历视野内对象主位置）
	var objects: Dictionary = _world.world_data.get("objects", {})
	for root_pos_key in objects:
		var root_pos: Vector2 = Vector2(root_pos_key)
		if root_pos in _hit_objects:
			continue
		var obj: Dictionary = objects[root_pos_key]
		if obj.has("root"):
			continue  # 跳过引用 tile
		var obj_type: String = String(obj.get("type", ""))
		if obj_type.is_empty():
			continue
		# 查询对象是否支持 ranged 攻击
		var interaction: Dictionary = DataRegistry.get_object_interactions(obj_type, "ranged")
		if interaction.is_empty():
			continue  # 对象不支持 ranged 攻击，投射物穿过
		# 计算 sprite AABB
		var sprite_size: Vector2i = AABBPhysics.get_object_sprite_size(obj_type)
		var obj_aabb: Rect2 = AABBPhysics.get_object_sprite_aabb(root_pos, sprite_size.x, sprite_size.y)
		# 检查相交
		if not aabb.intersects(obj_aabb):
			continue
		# 命中！通过 EventBus 通知 Player 触发对象交互
		EventBus.emit("melee_hit_object", {
			"root_pos": root_pos,
			"obj_type": obj_type,
			"attack_type": "ranged",
			"power": damage,
			"source": self
		})
		_hit_objects.append(root_pos)
		return true  # 投射物命中对象后消失
	# 2. 检查 tile 碰撞（固体 tile 撞墙消失）
	for tx in range(tx_min, tx_max + 1):
		for ty in range(ty_min, ty_max + 1):
			var tile: Dictionary = _world.get_tile(Vector2(tx, ty))
			var ttype: String = String(tile.get("type", ""))
			# 空白 tile 视为固体（撞墙）
			if ttype.is_empty():
				return true
			# 检查 tile 上是否有阻挡对象（blocks_movement=true 的对象会让投射物消失）
			if objects.has(Vector2(tx, ty)):
				var obj: Dictionary = objects[Vector2(tx, ty)]
				var root_pos: Vector2 = Vector2(obj.get("root", Vector2(tx, ty)))
				var root_obj: Dictionary = objects.get(root_pos, {})
				var obj_type: String = String(root_obj.get("type", ""))
				if not obj_type.is_empty() and DataRegistry.is_object_blocking(obj_type):
					return true
	return false

## 命中其他角色
func _on_area_entered(area: Area2D) -> void:
	var target = area.get_parent()
	if target == null or not (target is Character):
		return
	if target in _hit_targets:
		return
	# §2.11.2 属性公式：通过 CombatSystem.calculate_damage 应用力量加成/暴击/护甲减免
	var damage_to_apply: int = damage
	if _source != null and not _attack_type_def.is_empty():
		var combat: Node = _get_combat_system()
		if combat != null:
			damage_to_apply = combat.calculate_damage(_source, target, _attack_type_def, _attack_method)
	target.take_damage(damage_to_apply, _source if _source != null else self)
	# 击退 + §6.4.3 硬直（按击退距离设置硬直时间）
	if "knockback_resist" in target:
		var resist: float = float(target.knockback_resist)
		var kb_dir: Vector2 = velocity.normalized()
		var dist: float = knockback * (1.0 - resist)
		target.position += kb_dir * dist
		if target is Character:
			target.apply_knockback_stagger(dist)
	_hit_targets.append(target)
	# 穿透检查
	if pierce <= 0:
		queue_free()
	else:
		pierce -= 1

## 获取 CombatSystem 节点（位于 /root/Main/CombatSystem）
func _get_combat_system() -> Node:
	var main: Node = get_tree().current_scene
	if main == null:
		return null
	return main.get_node_or_null("CombatSystem")

## 获取投射物 AABB（世界坐标）
func _get_aabb() -> Rect2:
	var shape: RectangleShape2D = _collision_shape.shape as RectangleShape2D
	if shape == null:
		return Rect2(position, Vector2(4, 4))
	var half: Vector2 = shape.size / 2.0
	return Rect2(position - half, shape.size)
