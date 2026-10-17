extends Area2D
class_name MeleeHitbox
## 近战攻击命中盒（临时 AABB）
## 由 Player/NPC 攻击时创建，存在 duration 秒后自动销毁
## 命中 Character → 造成伤害和击退
## 命中对象（树/石头/蘑菇） → 通过 EventBus 通知 Player 触发对象交互
##
## 命中范围用 sprite AABB（对象的 sprite 显示范围），不用 hitbox
## 多个对象 sprite 重叠时，全部命中（同时砍到多棵树）
##
## 配置字段（武器 JSON 中 attack_types 数组的单项）：
##   type: String        攻击类型（gather/chop/mine/melee）
##   power: int          攻击力（用于对象 HP 扣减）
##   damage: int         角色伤害（用于 NPC 命中）
##   hitbox_size: [w,h]  AABB 像素尺寸
##   hitbox_offset: [x,y] 相对角色 pivot 的偏移（按朝向翻转 X）
##   duration: float     存活秒数
##   knockback: float    击退力（像素/秒）

var damage: int = 10
var power: int = 10
var knockback: float = 50.0
var attack_type: String = "melee"
var _attack_method: String = "melee"  # 攻击方式（attack_methods 类别，用于决定伤害公式）
var duration: float = 0.2
var _age: float = 0.0
var _hit_targets: Array[Node] = []
var _hit_objects: Array[Vector2] = []  # 已命中对象的 root_pos（避免重复）
var _source: Node  # 攻击者（用于击退方向和排除自身）
var _collision_shape: CollisionShape2D
var _world: Node  # World 节点（用于查 objects）
var _attack_type_def: Dictionary = {}  # 完整 attack_type 定义（用于 calculate_damage）

func _ready() -> void:
	area_entered.connect(_on_area_entered)

## 初始化 hitbox
## pos: hitbox 中心的世界像素坐标
## size: AABB 像素尺寸
func init(pos: Vector2, size: Vector2, source: Node, data: Dictionary) -> void:
	position = pos
	_source = source
	damage = int(data.get("damage", data.get("power", 10)))
	power = int(data.get("power", damage))
	knockback = float(data.get("knockback", 50.0))
	attack_type = String(data.get("type", data.get("attack_type", "melee")))
	_attack_method = String(data.get("method", data.get("type", "melee")))
	duration = float(data.get("duration", 0.2))
	_attack_type_def = data.duplicate(true)
	# 创建碰撞形状
	var shape := RectangleShape2D.new()
	shape.size = size
	_collision_shape = CollisionShape2D.new()
	_collision_shape.shape = shape
	add_child(_collision_shape)

func _physics_process(delta: float) -> void:
	_age += delta
	# 每帧检查对象命中（不依赖 area_entered，对象不是 Area2D）
	_check_object_hits()
	if _age >= duration:
		queue_free()
		return

## 命中其他角色
func _on_area_entered(area: Area2D) -> void:
	var target = area.get_parent()
	if target == null or not (target is Character):
		return
	if target == _source:
		return  # 不打自己
	if target in _hit_targets:
		return
	# §2.11.2 属性公式：通过 CombatSystem.calculate_damage 应用力量加成/暴击/护甲减免
	var damage_to_apply: int = damage
	var combat: Node = _get_combat_system()
	if combat != null and not _attack_type_def.is_empty():
		damage_to_apply = combat.calculate_damage(_source, target, _attack_type_def, _attack_method)
	target.take_damage(damage_to_apply, _source)
	# 击退 + §6.4.3 硬直（按击退距离设置硬直时间）
	if "knockback_resist" in target:
		var resist: float = float(target.knockback_resist)
		var kb_dir: Vector2 = (target.position - position).normalized()
		if kb_dir.length() < 0.01:
			kb_dir = Vector2(1, 0)
		var dist: float = knockback * (1.0 - resist)
		target.position += kb_dir * dist
		if target is Character:
			target.apply_knockback_stagger(dist)
	_hit_targets.append(target)

## 获取 CombatSystem 节点（位于 /root/Main/CombatSystem）
func _get_combat_system() -> Node:
	var main: Node = get_tree().current_scene
	if main == null:
		return null
	return main.get_node_or_null("CombatSystem")

## 设置 World 节点引用（用于查 objects）
func set_world(world: Node) -> void:
	_world = world

## 获取 MeleeHitbox 自身 AABB（世界坐标）
func get_aabb() -> Rect2:
	var shape: RectangleShape2D = _collision_shape.shape as RectangleShape2D
	if shape == null:
		return Rect2(position, Vector2(4, 4))
	var half: Vector2 = shape.size / 2.0
	return Rect2(position - half, shape.size)

## 每帧扫描视野内对象，检查 sprite AABB 与本 hitbox 是否相交
## 命中所有相交对象（多树重叠时全部命中）
## §11.6 性能优化：只遍历 hitbox AABB 范围内的 objects（4-16 个），
## 不再遍历整个 world_data.objects（大地图可能上万）
func _check_object_hits() -> void:
	if _world == null:
		return
	var objects: Dictionary = _world.world_data.get("objects", {})
	if objects.is_empty():
		return
	var hitbox_aabb: Rect2 = get_aabb()
	# 计算 hitbox AABB 覆盖的 tile 范围（hitbox 通常 60×60 像素 = 2×2 tile）
	# 向外扩展 2 tile 以覆盖大物件（如 2×2 苹果树，sprite 边缘可能延伸到 hitbox 外）
	var min_tx: int = floori((hitbox_aabb.position.x - 64.0) / 32.0)
	var max_tx: int = floori((hitbox_aabb.position.x + hitbox_aabb.size.x + 64.0) / 32.0)
	var min_ty: int = floori((hitbox_aabb.position.y - 64.0) / 32.0)
	var max_ty: int = floori((hitbox_aabb.position.y + hitbox_aabb.size.y + 64.0) / 32.0)
	# 遍历 hitbox 范围内的 tile（最多 6×6 = 36 个，远少于整个 objects 字典）
	for ty in range(min_ty, max_ty + 1):
		for tx in range(min_tx, max_tx + 1):
			var tile_pos: Vector2 = Vector2(tx, ty)
			if not objects.has(tile_pos):
				continue
			# 已命中过 → 跳过
			if tile_pos in _hit_objects:
				continue
			var obj: Dictionary = objects[tile_pos]
			# 跳过引用 tile（有 root 字段）
			if obj.has("root"):
				continue
			var obj_type: String = String(obj.get("type", ""))
			if obj_type.is_empty():
				continue
			# 查询对象是否支持此攻击类型
			var interaction: Dictionary = DataRegistry.get_object_interactions(obj_type, attack_type)
			if interaction.is_empty():
				continue  # 对象不支持此攻击类型，跳过
			# 计算 sprite AABB
			var sprite_size: Vector2i = AABBPhysics.get_object_sprite_size(obj_type)
			var obj_aabb: Rect2 = AABBPhysics.get_object_sprite_aabb(tile_pos, sprite_size.x, sprite_size.y)
			# 检查相交
			if not hitbox_aabb.intersects(obj_aabb):
				continue
			# 命中！通过 EventBus 通知 Player 触发对象交互
			EventBus.emit("melee_hit_object", {
				"root_pos": tile_pos,
				"obj_type": obj_type,
				"attack_type": attack_type,
				"power": power,
				"source": _source
			})
			_hit_objects.append(tile_pos)
