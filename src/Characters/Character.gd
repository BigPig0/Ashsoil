extends Area2D
class_name Character
## 角色基类
## 玩家和NPC的公共属性和方法

# ============================================================
# Signals
# ============================================================
signal health_changed(current: int, max_hp: int)
signal died(killer: Node)
signal damaged(amount: int, source: Node)
signal position_changed(new_pos: Vector2)

# ============================================================
# Basic Attributes
# ============================================================
@export var character_id: String = ""
@export var character_name: String = ""

# 触碰体积（像素级 AABB）
# 数据驱动：从 race JSON 的 collision_size 字段加载，格式 [w_px, h_px]（像素）
# 默认 12×48 像素（约 0.4×1.5 tile，比 tile 窄，能挤过窄缝）
@export var collision_size: Vector2 = Vector2(12, 48)
@export var collision_offset: Vector2 = Vector2(0, -24)  # shape 中心相对 pivot 的偏移（像素）
# 碰撞形状节点（仅用于可视化/调试，实际碰撞由 AABBPhysics 处理）
var _body_collision: CollisionShape2D
var _hitbox_collision: CollisionShape2D

# 基础属性（默认值 10，与 core/data/status_attrs/attrs.json 的 default_value 一致；
# B2: 玩家创建时通过随机生成算法覆写，见 CharacterCreationUI._randomize_attributes）
@export var strength: int = 10     # 力量 - 影响攻击/挖掘
@export var agility: int = 10      # 敏捷 - 影响动作速度
@export var speed: int = 10        # 速度 - 影响移动速度

# 可通行地形列表（从 race JSON 的 walkable_terrains 字段加载）
# 空列表表示"任意地形都可通行"（飞行单位、未配置时的回退）
# 非空列表表示单位只能在这些地形短名上行走（如 ["grass", "dirt"]）
var walkable_terrains: Array = []

# 战斗属性
var armor: int = 0                 # 护甲值
var knockback_resist: float = 0.0   # 击退抗性

# 生命值
@export var max_health: int = 100
var current_health: int = 100
var is_dead: bool = false
var invulnerable_timer: float = 0.0  # 无敌时间

# ============================================================
# Talents（天赋 / 被动技能）
# ============================================================
# 天赋最大数：角色属性，决定天赋面板显示多少格（装配即生效，超出上限无法再学）
var talent_max_count: int = 24
# 已生效的天赋（被动技能）列表：每项为技能字典，全部生效
var talent_slots: Array = []

# ============================================================
# Status & Attributes (Extensible)
# ============================================================
var status: Dictionary = {}    # { "status.energy": 0, "status.ability_level": 0 }
var attrs: Dictionary = {}     # { "attr.affinity": null, "attr.ability_proficiency": {} }

# ============================================================
# Inventory
# ============================================================
const INVENTORY_SIZE: int = 100  # 主背包 10列 × 10行
var inventory: Array = []      # 主背包 100格（物品唯一保存处）
# 快捷栏 10格：直接存放物品或技能（null 空 / Dictionary 数据），与背包拖拽规则一致
var hotbar: Array = []
var hotbar_index: int = 0      # 当前选中快捷栏槽位索引（数组索引 0-9）

# ============================================================
# Equipment
# ============================================================
var equipment: Dictionary = {}  # { "head": ..., "body": ..., "weapon": ... }

# ============================================================
# Stagger（击退硬直，§6.4.3）
# ============================================================
var stagger_timer: float = 0.0

func apply_knockback_stagger(distance_px: float) -> void:
	## 被击退时按距离设置硬直时间：距离 > 20px → 0.3s，否则 0.1s
	if distance_px <= 0.0:
		return
	stagger_timer = 0.3 if distance_px > 20.0 else 0.1

func is_staggered() -> bool:
	return stagger_timer > 0.0

# ============================================================
# Lifecycle
# ============================================================
func _ready() -> void:
	_initialize_arrays()

func _initialize_arrays() -> void:
	inventory.resize(INVENTORY_SIZE)
	hotbar.resize(10)
	talent_slots.clear()
	for i in range(INVENTORY_SIZE):
		inventory[i] = null
	for i in range(10):
		hotbar[i] = null

## 从 race JSON 数据加载触碰体积（collision_size + collision_offset）
## 子类在加载 race_data 后调用
## 字段单位：像素（如 [12, 48] = 12px 宽 × 48px 高）
func apply_race_collision(race_data: Dictionary) -> void:
	var cs = race_data.get("collision_size", null)
	if cs is Array and cs.size() >= 2:
		collision_size = Vector2(float(cs[0]), float(cs[1]))
	var co = race_data.get("collision_offset", null)
	if co is Array and co.size() >= 2:
		collision_offset = Vector2(float(co[0]), float(co[1]))
	# 数据加载后重建可视化碰撞体
	_rebuild_collision_shapes()

## 按 collision_size 动态创建可视化碰撞形状节点
## 注意：实际碰撞由 AABBPhysics 处理（分轴推回），这里的 CollisionShape2D 仅用于调试可视化
## 对齐方式：pivot 在底部中心，shape 中心相对 pivot 偏移 collision_offset
func _rebuild_collision_shapes() -> void:
	if _body_collision and is_instance_valid(_body_collision):
		_body_collision.queue_free()
	if _hitbox_collision and is_instance_valid(_hitbox_collision):
		_hitbox_collision.queue_free()
	for child in get_children():
		if child is CollisionShape2D and child.name == "CollisionShape2D":
			child.queue_free()

	# body 可视化（与 AABBPhysics 的 AABB 一致）
	var body_shape := RectangleShape2D.new()
	body_shape.size = collision_size
	_body_collision = CollisionShape2D.new()
	_body_collision.name = "BodyCollision"
	_body_collision.shape = body_shape
	_body_collision.position = collision_offset
	_body_collision.visible = false  # 默认隐藏，调试时手动 visible = true
	add_child(_body_collision)

	# hitbox 可视化（攻击命中盒，比 body 小一圈）
	var hit_w: float = maxf(collision_size.x - 8.0, 8.0)
	var hit_h: float = maxf(collision_size.y - 8.0, 8.0)
	var hit_shape := RectangleShape2D.new()
	hit_shape.size = Vector2(hit_w, hit_h)
	_hitbox_collision = CollisionShape2D.new()
	_hitbox_collision.name = "HitboxCollision"
	_hitbox_collision.shape = hit_shape
	_hitbox_collision.position = collision_offset
	_hitbox_collision.visible = false
	add_child(_hitbox_collision)

# ============================================================
# Health
# ============================================================
func take_damage(amount: int, source: Node = null) -> int:
	## 受到伤害
	if is_dead or invulnerable_timer > 0.0:
		return 0
	current_health = max(0, current_health - amount)
	health_changed.emit(current_health, max_health)
	damaged.emit(amount, source)
	if current_health <= 0:
		die(source)
	return amount

func heal(amount: int) -> void:
	current_health = min(max_health, current_health + amount)
	health_changed.emit(current_health, max_health)

func die(killer: Node = null) -> void:
	if is_dead:
		return
	is_dead = true
	died.emit(killer)
	EventBus.emit("character_died", {"character": self, "killer": killer, "position": position})

# ============================================================
# Movement
# ============================================================
func get_move_speed() -> float:
	return 100.0 + speed * 10.0

func get_action_speed() -> float:
	return 1.0 + agility * 0.1

# ============================================================
# Walkable Terrain Check (数据驱动，从 race JSON 的 walkable_terrains 字段读取)
# ============================================================
func is_terrain_walkable(ttype: String) -> bool:
	## 判断指定地形类型是否可被本单位通行
	## - walkable_terrains 为空：任意地形都可通行（飞行单位或未配置）
	## - walkable_terrains 非空：必须在列表中
	## §2.5.2 温度影响：水冻结时任何单位都可通行（覆盖 walkable_terrains 限制）
	if ttype == "water":
		var time_sys = get_tree().current_scene.get_node_or_null("TimeSystem") if get_tree() else null
		if time_sys != null and time_sys.has_method("is_water_frozen") and time_sys.is_water_frozen():
			return true
	if walkable_terrains.is_empty():
		return true
	return walkable_terrains.has(ttype)

# ============================================================
# AABB Physics (像素级碰撞，由 AABBPhysics 处理)
# ============================================================
const TILE_SIZE: int = 32

## 获取 AABBPhysics 节点（自动查找，若未找到返回 null）
func get_physics() -> AABBPhysics:
	var p: Node = get_tree().get_first_node_in_group("aabb_physics")
	if p:
		return p as AABBPhysics
	# 兼容：从 Main 子节点查找
	var main: Node = get_tree().current_scene
	if main:
		p = main.get_node_or_null("AABBPhysics")
		if p:
			return p as AABBPhysics
	return null

## 用 AABBPhysics 移动并处理碰撞
## 子类调用此方法代替直接修改 position
func move_with_physics(world: Node, vel: Vector2, delta: float) -> void:
	var physics: AABBPhysics = get_physics()
	if physics == null:
		# fallback：无物理引擎时直接移动
		position += vel * delta
		return
	position = physics.move_and_collide(
		world,
		position,
		vel,
		delta,
		collision_size,
		collision_offset,
		walkable_terrains
	)

## 获取角色 AABB（世界像素坐标）
func get_aabb() -> Rect2:
	return AABBPhysics.get_char_aabb(position, collision_size, collision_offset)

## 返回角色占据的 tile 列表（基于 AABB，仅用于 tile 相关查询，不用于碰撞）
func get_occupied_tiles() -> Array[Vector2i]:
	var aabb: Rect2 = get_aabb()
	var x_min: int = int(floor(aabb.position.x / TILE_SIZE))
	var x_max: int = int(floor((aabb.position.x + aabb.size.x - 0.01) / TILE_SIZE))
	var y_min: int = int(floor(aabb.position.y / TILE_SIZE))
	var y_max: int = int(floor((aabb.position.y + aabb.size.y - 0.01) / TILE_SIZE))
	var tiles: Array[Vector2i] = []
	for x in range(x_min, x_max + 1):
		for y in range(y_min, y_max + 1):
			tiles.append(Vector2i(x, y))
	return tiles

# ============================================================
# Status Helpers
# ============================================================
func get_status(key: String, default = 0):
	return status.get(key, default)

func set_status(key: String, value) -> void:
	status[key] = value

func get_attr(key: String, default = null):
	return attrs.get(key, default)

func set_attr(key: String, value) -> void:
	attrs[key] = value

# ============================================================
# Inventory / Skill / Talent Helpers（快捷栏与背包均直接存放物品/技能）
# ============================================================

## 判断一个背包/快捷栏条目是否为「主动技能物品」（type == "active"）
## 主动技能与普通物品一样直接存入背包与快捷栏，按 item 规则拖拽/使用
func is_active_skill_item(item: Variant) -> bool:
	return item is Dictionary and String((item as Dictionary).get("type", "")) == "active"

func get_hotbar_item(hotbar_slot: int = -1) -> Dictionary:
	## 返回指定（默认当前选中）快捷栏槽位直接存放的物品/技能字典；空槽返回空
	var idx: int = hotbar_slot if hotbar_slot >= 0 else hotbar_index
	if idx < 0 or idx >= hotbar.size():
		return {}
	var item = hotbar[idx]
	return item if item is Dictionary else {}

func get_hotbar_content_at(hotbar_slot: int) -> Dictionary:
	## 返回指定快捷栏槽位直接存放的内容（物品或技能），供 UI 显示/tooltip
	if hotbar_slot >= 0 and hotbar_slot < hotbar.size() and hotbar[hotbar_slot] is Dictionary:
		return hotbar[hotbar_slot]
	return {}

func store_item(item_data: Dictionary, quantity: int = 1) -> int:
	## 将物品存入背包（堆叠已储或放入空位），返回存放的背包格索引；失败返回 -1
	## 主动技能作为非堆叠物品处理（不叠数量），与普通消耗品区分
	var item_id: String = String(item_data.get("id", ""))
	var is_skill: bool = is_active_skill_item(item_data)
	# 主动技能不堆叠；普通物品优先堆叠到已有同 ID 物品
	if not is_skill:
		for i in range(inventory.size()):
			if inventory[i] is Dictionary and inventory[i].get("id") == item_id:
				var max_stack: int = int(inventory[i].get("max_stack", 99))
				var current: int = int(inventory[i].get("quantity", 1))
				if current + quantity <= max_stack:
					inventory[i]["quantity"] = current + quantity
					return i
	# 放入空位
	for i in range(inventory.size()):
		if inventory[i] == null:
			var it: Dictionary = item_data.duplicate(true)
			it["quantity"] = quantity
			inventory[i] = it
			return i
	return -1

## ---- 技能（主动技能 = 普通物品，直接存入背包/快捷栏）----
func add_skill(skill: Dictionary) -> bool:
	## 将主动技能作为物品存入背包（同一技能仅一份，不重复入包），返回是否放入
	if skill.is_empty():
		return false
	var skill_id: String = String(skill.get("id", ""))
	# 已持有同 ID 技能（背包或快捷栏）则跳过
	for slot in hotbar.size():
		if hotbar[slot] is Dictionary and String(hotbar[slot].get("id", "")) == skill_id:
			return false
	for i in range(inventory.size()):
		if inventory[i] is Dictionary and String(inventory[i].get("id", "")) == skill_id:
			return false
	return store_item(skill, 1) >= 0

func clear_inventory_slot(slot: int) -> void:
	## 清空指定背包格（快捷栏直接存放物品，无需同步引用）
	if slot < 0 or slot >= inventory.size():
		return
	inventory[slot] = null

func shift_inventory_slot(slot: int, count: int, direction: int) -> void:
	## 在指定位置插入或移除 N 个物品槽位，其余物品相应右移/左移。
	## direction > 0 = 插入（右移），direction < 0 = 移除（左移），0 = 无操作。
	## 插入时该位置为 null（由调用方填入物品）；移除时该位置被删掉。
	## 注意：快捷栏直接存放物品，无需同步引用。
	if direction == 0:
		return
	if slot < 0 or slot >= inventory.size():
		return
	var abs_count: int = absi(count)
	if direction > 0:
		for i in range(inventory.size() - 1, slot - 1, -1):
			if i + abs_count < inventory.size():
				inventory[i + abs_count] = inventory[i]
			else:
				inventory[i] = null
		for i in range(slot, mini(slot + abs_count, inventory.size())):
			inventory[i] = null
	else:
		for i in range(slot, inventory.size() - abs_count):
			inventory[i] = inventory[i + abs_count]
		for i in range(inventory.size() - abs_count, inventory.size()):
			inventory[i] = null


## ---- 天赋（被动技能）----
func learn_talent(skill: Dictionary) -> bool:
	## 学习一个天赋（直接生效，存入 talent_slots）
	## - 同一天赋不重复
	## - 已生效数量达到 talent_max_count 上限则无法再学
	var skill_id: String = String(skill.get("id", ""))
	if skill_id.is_empty():
		return false
	for t in talent_slots:
		if t is Dictionary and String((t as Dictionary).get("id", "")) == skill_id:
			return true  # 已有
	if talent_slots.size() >= talent_max_count:
		return false  # 天赋最大数已达上限
	talent_slots.append(skill.duplicate(true))
	return true

func has_talent(skill_id: String) -> bool:
	for t in talent_slots:
		if t is Dictionary and String((t as Dictionary).get("id", "")) == skill_id:
			return true
	return false

func remove_talent(talent_slot: int) -> void:
	## 移除生效的天赋（从天赋列表删除并生效失效）
	if talent_slot < 0 or talent_slot >= talent_slots.size():
		return
	talent_slots.remove_at(talent_slot)

func get_equipped_talents() -> Array:
	## 返回已装备天赋的技能字典列表（含完整数据，查询 talents 类目）
	var out: Array = []
	for t in talent_slots:
		if t is Dictionary:
			var sd: Dictionary = t as Dictionary
			var data_v: Variant = DataRegistry.get_talent(String(sd.get("id", "")))
			var merged: Dictionary = (data_v as Dictionary).duplicate(true) if data_v is Dictionary else {}
			merged.merge(sd)
			out.append(merged)
	return out

func get_talent_stat_bonus() -> Dictionary:
	## 汇总已装备天赋提供的属性加成：{strength/agility/speed/max_health/armor: int}
	## 经 SkillOriginRegistry 按 origin 分发 PassiveTalent 执行器（§2.18.12.1）：
	##  - attr_boost → get_stat_bonus()（attr_boosts 列表）
	##  - 旧版 stat_bonus 字段（{ "<属性ID>": <数值> }）由 get_legacy_stat_bonus() 兼容
	## 未识别属性 → 告警并忽略
	var total := {"strength": 0, "agility": 0, "speed": 0, "max_health": 0, "armor": 0}
	for t in talent_slots:
		if not (t is Dictionary):
			continue
		var data_v: Variant = DataRegistry.get_talent(String((t as Dictionary).get("id", "")))
		if not (data_v is Dictionary):
			continue
		var exec: PassiveTalent = SkillOriginRegistry.create_passive(data_v)
		if exec == null:
			continue
		for k in exec.get_stat_bonus():
			_apply_talent_attr(total, String(k), int(exec.get_stat_bonus()[k]))
		for k in exec.get_legacy_stat_bonus():
			_apply_talent_attr(total, String(k), int(exec.get_legacy_stat_bonus()[k]))
	return total

func _apply_talent_attr(total: Dictionary, attr: String, value: int) -> void:
	## 属性ID → 玩家可应用字段映射；未定义属性告警忽略
	match attr:
		"strength":
			total["strength"] = int(total["strength"]) + value
		"agility":
			total["agility"] = int(total["agility"]) + value
		"speed":
			total["speed"] = int(total["speed"]) + value
		"defense", "armor":
			total["armor"] = int(total["armor"]) + value
		"max_health", "health":
			total["max_health"] = int(total["max_health"]) + value
		_:
			push_warning("[Talent] 未识别属性 %s，已忽略" % attr)

func get_talent_damage_mult() -> float:
	## 汇总已装备天赋提供的全局伤害加成：经 PassiveTalent 执行器按 origin 分发（0~）
	## 默认实现读取数据 damage_mult 字段，任意 origin 声明均生效
	var mult: float = 0.0
	for t in talent_slots:
		if not (t is Dictionary):
			continue
		var data_v: Variant = DataRegistry.get_talent(String((t as Dictionary).get("id", "")))
		if not (data_v is Dictionary):
			continue
		var exec: PassiveTalent = SkillOriginRegistry.create_passive(data_v)
		if exec != null:
			mult += exec.get_damage_mult()
	return mult

func add_item(item_data: Dictionary, quantity: int = 1) -> bool:
	# 尝试堆叠到已有物品
	for i in range(inventory.size()):
		if inventory[i] != null and inventory[i].get("id") == item_data.get("id"):
			var max_stack = inventory[i].get("max_stack", 99)
			var current = inventory[i].get("quantity", 1)
			if current + quantity <= max_stack:
				inventory[i]["quantity"] = current + quantity
				return true

	# 放入空位
	for i in range(inventory.size()):
		if inventory[i] == null:
			var item = item_data.duplicate(true)
			item["quantity"] = quantity
			inventory[i] = item
			return true

	return false  # 背包已满

func remove_item(slot: int, quantity: int = 1) -> bool:
	if slot < 0 or slot >= inventory.size():
		return false
	if inventory[slot] == null:
		return false
	var current = inventory[slot].get("quantity", 1)
	if current <= quantity:
		clear_inventory_slot(slot)
	else:
		inventory[slot]["quantity"] = current - quantity
	return true