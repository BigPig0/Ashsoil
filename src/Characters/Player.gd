extends Character
class_name Player
## 玩家类 - 移动、相机、方块交互
## 工具栏采用泰拉瑞亚风格：单槽位选中，左键主功能，右键副功能
## V3.0: 集成 SkeletonCharacter 人物定制与外观系统（策划案 §2.19）

# ============================================================
# Movement
# ============================================================
const MOVE_SPEED: float = 300.0

var velocity: Vector2 = Vector2.ZERO
var _map_system: MapSystem
var _world: World

# 攻击冷却
var _attack_timer: float = 0.0

# 角色可视化节点（人物定制系统，路线B：Skeleton2D 骨骼动画）
var _visual: SkeletonCharacter

# ============================================================
# Attack / Action (数据驱动：attack_types 配置 + interactions 响应)
# ============================================================
# 攻击动作状态：对象采集/砍伐/挖掘 或 对敌人近战
# 远程攻击是即时的，不进入持续动作状态
var _action_active: bool = false
var _action_target_pos: Vector2 = Vector2.ZERO  # 对象 root 位置（tile 坐标）
var _action_attack_type: String = ""  # gather / chop / mine / melee
var _action_power: int = 0           # 每次命中扣减的 HP
var _action_range: float = 32.0      # 攻击距离（像素）
var _action_cooldown: float = 0.5    # 命中冷却（秒）
var _action_tick_timer: float = 0.0  # 距离下次命中的剩余时间
var _action_max_hp: int = 1           # 目标对象初始 HP（用于进度显示）
var _action_primary: bool = true     # true=左键触发, false=右键触发

# 主动技能冷却：{ skill_id: 剩余秒 }；异能能量由 status["status.energy"] 提供
var _skill_cooldowns: Dictionary = {}
const TALENT_DAMAGE_BONUS: float = 0.10  # 每个已装备被动天赋提供的伤害加成（占无数字字段暂时统一）

# ============================================================
# Light - 手持光源（数据驱动：根据 hotbar 选中物品的 light_radius）
# ============================================================
var _player_light: PointLight2D
var _current_light_radius: int = 0   # 当前生效的光照半径（0=无光源）

func _ready() -> void:
	super._ready()
	# 2.5D Y-sort：z_index=0 让 YSort 容器按 position.y 自动排序
	# 可视节点内部层 z_index 相对 Player 本地叠加
	z_index = 0
	add_to_group("player")  # 注册到 player group，供 WorldRenderer/ObjectRenderer 查找
	died.connect(_on_player_died)
	call_deferred("_init_map_system")
	EventBus.subscribe("world_created", _on_world_created)
	EventBus.subscribe("melee_hit_object", _on_melee_hit_object)
	_create_visual()
	_setup_camera()
	_create_player_light()

func _create_visual() -> void:
	## 创建角色可视化节点（替代旧的蓝色方块）
	# 隐藏场景中可能存在的旧 Sprite2D
	var old_sprite: Sprite2D = get_node_or_null("Sprite2D") as Sprite2D
	if old_sprite:
		old_sprite.visible = false
	# 创建 SkeletonCharacter（路线B：骨骼动画）
	_visual = SkeletonCharacter.new()
	_visual.name = "SkeletonVisual"
	add_child(_visual)
	_visual.set_moving(false)

func _apply_character_appearance(appearance: Dictionary) -> void:
	## 应用角色外观（从存档读取后调用）
	if _visual and not appearance.is_empty():
		_visual.import_appearance(appearance)

func _setup_camera() -> void:
	var cam: Camera2D = Camera2D.new()
	cam.name = "Camera2D"
	cam.zoom = Vector2(1.0, 1.0)
	# §11.6 修复"角色跳着走"视觉卡顿：
	# position_smoothing_enabled 会让相机以指数衰减追赶玩家位置，
	# 玩家位置每帧小数变化时，相机追赶速度不匹配导致 sprite 在屏幕上抖动。
	# 玩家就是相机中心，直接跟随位置（position_smoothing_enabled=false）
	# 消除相机延迟带来的视觉抖动。
	cam.position_smoothing_enabled = false
	cam.drag_horizontal_enabled = false
	cam.drag_vertical_enabled = false
	add_child(cam)
	cam.make_current()

func _create_player_light() -> void:
	## 创建手持光源 PointLight2D（数据驱动，根据手持物品的 light_radius 启用/调整）
	# 默认不启用，仅当选中物品有 light_radius>0 时启用
	# 光源颜色接近白色（稍暖），能量适中，避免加亮后过曝成暖色
	_player_light = PointLight2D.new()
	_player_light.name = "PlayerLight"
	_player_light.enabled = false
	_player_light.color = Color(1.0, 0.95, 0.85, 0.9)  # 接近白色，稍暖模拟火光
	_player_light.energy = 0.9  # 适中能量，避免过曝
	_player_light.texture = _create_light_texture()
	_player_light.texture_scale = 3.0
	_player_light.z_index = 10  # 高于角色，低于 UI
	_player_light.add_to_group("light_sources")
	add_child(_player_light)

func _create_light_texture() -> GradientTexture2D:
	## 程序化生成径向渐变纹理（白色→透明），用于 PointLight2D
	var tex := GradientTexture2D.new()
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(1.0, 0.5)
	tex.width = 128
	tex.height = 128
	var grad := Gradient.new()
	grad.set_color(0, Color(1, 1, 1, 1))
	grad.remove_point(1)
	grad.add_point(0.6, Color(1, 1, 1, 0.6))
	grad.add_point(1.0, Color(1, 1, 1, 0))
	tex.gradient = grad
	return tex

func _update_player_light() -> void:
	## 根据手持物品的 light_radius 调整光源大小
	# enabled 由 Main._update_day_night 通过 light_sources group 统一开关（白天关，夜晚开）
	# 这里只负责 texture_scale：radius=0 时 scale=0（不发光），radius>0 时按格数换算
	var item: Dictionary = get_hotbar_item()
	var radius_val: Variant = item.get("light_radius", 0)
	var radius: int = int(radius_val) if radius_val != null else 0
	if radius == _current_light_radius:
		return
	# light_radius 单位为格，1 格 = 32 像素；PointLight2D 纹理半径为 64 像素
	# texture_scale = (radius_cells * 32) / 64
	_player_light.texture_scale = float(radius) * 32.0 / 64.0
	_current_light_radius = radius

func _init_map_system() -> void:
	_map_system = get_node_or_null("/root/Main/MapSystem") as MapSystem
	_world = get_node_or_null("/root/Main/World") as World

func _process(delta: float) -> void:
	if GameManager.current_state != GameManager.GameState.PLAYING:
		return
	if is_dead:
		return
	# §11.6 性能：UI/视觉相关放在 _process，但移动逻辑统一到 _physics_process
	# 避免渲染帧率与物理帧率不同步导致位置/动画状态抖动
	# 无敌时间递减（每帧，确保 UI 显示同步）
	if invulnerable_timer > 0.0:
		invulnerable_timer -= delta
	# 攻击冷却递减（每帧，确保响应灵敏）
	if _attack_timer > 0.0:
		_attack_timer -= delta
	_tick_skill_cooldowns(delta)
	_update_player_light()

func _physics_process(delta: float) -> void:
	if GameManager.current_state != GameManager.GameState.PLAYING:
		return
	if is_dead:
		return
	# §11.6 输入 + 移动 + 视觉统一到 _physics_process
	# 物理帧率固定（默认 60Hz），位置更新与动画状态完全同步，避免渲染抖动
	_handle_input()
	_move(delta)
	_update_action(delta)
	_update_exploration()
	_update_visual(delta)

func _update_visual(delta: float) -> void:
	## 更新角色可视化（朝向、移动状态）
	if _visual == null:
		return
	var mouse_pos: Vector2 = get_global_mouse_position()
	# 朝向由鼠标位置决定：角色朝向光标，四方向选离光标最近的一个（鬼谷八荒战斗场景策略）。
	# 与移动方向解耦——方向键只负责移动，不改变朝向。
	_visual.set_direction(_facing_from_aim(mouse_pos - global_position))
	# 手臂指向鼠标（供挥砍/持握武器跟随）
	_visual.set_aim_target(mouse_pos)
	# 移动状态
	if velocity.length() > 1.0:
		_visual.set_moving(true)
	else:
		_visual.set_moving(false)

func _facing_from_aim(aim: Vector2) -> Vector2:
	## 鼠标相对玩家的方向向量 → 四方向中最接近的核心方向向量（取主导轴）
	if aim.length() < 0.01:
		return Vector2(0, 1)
	if absf(aim.x) >= absf(aim.y):
		return Vector2(signf(aim.x), 0)
	return Vector2(0, signf(aim.y))

func _handle_input() -> void:
	var input_dir: Vector2 = Vector2(
		Input.get_axis("move_left", "move_right"),
		Input.get_axis("move_up", "move_down")
	)
	velocity = input_dir.normalized() * MOVE_SPEED * (1.0 + speed * 0.02)

	# 左键 - 使用选中物品的主功能（挖掘/攻击）
	if Input.is_action_just_pressed("attack"):
		_use_selected_item(true)
	if Input.is_action_just_released("attack"):
		_reset_action()

	# 右键 - 使用选中物品的副功能（放置方块/建筑）
	if Input.is_action_just_pressed("interact"):
		_use_selected_item(false)
	if Input.is_action_just_released("interact"):
		_reset_action()

	# 鼠标滚轮 - 切换快捷栏选中槽位
	if Input.is_action_just_pressed("hotbar_next"):
		hotbar_index = (hotbar_index + 1) % hotbar.size()
		EventBus.emit("hotbar_changed", {"index": hotbar_index})
	if Input.is_action_just_pressed("hotbar_prev"):
		hotbar_index = (hotbar_index - 1 + hotbar.size()) % hotbar.size()
		EventBus.emit("hotbar_changed", {"index": hotbar_index})

	# 快捷栏切换（键盘 1-9,0 自左向右；数字键 "0" 对应最右槽位）
	for n in range(10):
		if Input.is_action_just_pressed("hotbar_%d" % n):
			hotbar_index = (n + 9) % 10
			EventBus.emit("hotbar_changed", {"index": hotbar_index})

	# 背包
	if Input.is_action_just_pressed("inventory"):
		EventBus.emit("toggle_inventory")

	# 制作
	if Input.is_action_just_pressed("craft"):
		EventBus.emit("toggle_crafting")

	# 地图
	if Input.is_action_just_pressed("map"):
		EventBus.emit("toggle_map")

	# 交互（E键）
	if Input.is_action_just_pressed("interact_key"):
		_interact_with_building()

	# 丢弃（Q键）
	if Input.is_action_just_pressed("drop"):
		_drop_selected_item()

	# 删除（X键）- 删除鼠标位置的 tile 或对象（编辑模式用）
	if Input.is_action_just_pressed("delete"):
		_delete_at_mouse()

	# 暂停（Esc 切换暂停菜单显示，由 PauseMenu 处理状态切换）
	# 仅在 PLAYING 状态下触发显示，关闭由 PauseMenu._input 接管
	if Input.is_action_just_pressed("pause") and not GameManager.is_paused:
		# 死亡画面显示时，Esc 不再切换暂停菜单（避免冲突）
		if not is_dead:
			EventBus.emit("toggle_pause_menu", {})

# ============================================================
# Item Usage (数据驱动：通过 attack_types 配置选择攻击类型)
# ============================================================
func _get_current_attack_type_def() -> Dictionary:
	## 当前选中应使用的攻击类型定义：优先快捷栏槽位条目（物品或技能）的 attack_types 首个；
	## 否则回退 tool.hand 采集配置
	var item: Dictionary = get_hotbar_item()
	var atks: Array = item.get("attack_types", []) if item.get("attack_types", null) is Array else []
	if not atks.is_empty():
		return atks[0] if atks[0] is Dictionary else {}
	var hand_data: Variant = DataRegistry.get_data("items", "tool.hand")
	if hand_data is Dictionary:
		var h_atks: Array = (hand_data as Dictionary).get("attack_types", [])
		if not h_atks.is_empty() and h_atks[0] is Dictionary:
			return h_atks[0]
	return {}

func _use_selected_item(primary: bool) -> void:
	## 使用选中物品：primary=true 主功能，false 副功能
	# 检查鼠标是否在 UI 区域
	var mouse_pos: Vector2 = get_viewport().get_mouse_position()
	var viewport_h: float = get_viewport().get_visible_rect().size.y
	if mouse_pos.y > viewport_h - 90:
		return
	# 鼠标悬停在任意 UI 控件（面板/按钮）上时不触发世界操作
	# （防止在技能/天赋/背包面板中点击时，误用当前选中快捷栏槽位的物品）
	if get_viewport().gui_get_hovered_control() != null:
		return

	var item: Dictionary = get_hotbar_item()

	# 主动技能：与普通物品一样直接存放在快捷栏（type == "active"）
	# 左键触发：有 attack_types（如采集）→ 走攻击管线，否则主动施放
	if is_active_skill_item(item):
		if primary:
			var satks: Array = item.get("attack_types", []) if item.get("attack_types", null) is Array else []
			if not satks.is_empty():
				_start_attack(satks[0] if satks[0] is Dictionary else {})
			else:
				_cast_active_skill(item)
		return

	if primary:
		# 主功能：优先攻击（含空手采集）；无攻击定义走物品类别逻辑
		var def: Dictionary = _get_current_attack_type_def()
		if not def.is_empty():
			_start_attack(def)
			return
		if item.is_empty():
			return
		var item_type: String = item.get("type", "")
		match item_type:
			"consumable":
				_use_consumable()
			"equipment":
				_equip_selected()
			_:
				pass  # 材料/杂项没有主功能
	else:
		# 副功能：放置/交互
		if item.is_empty():
			return
		var item_id: String = item.get("id", "")
		if item_id.begins_with("building."):
			_place_building(item_id)
		elif item_type_in(item, ["material", "misc"]):
			_place_block(item)
		# 材料类副功能不做额外操作

func item_type_in(item: Dictionary, types: Array) -> bool:
	## 辅助：检查物品 type 是否在给定列表中
	return String(item.get("type", "")) in types

# ============================================================
# Attack - 统一的攻击动作启动（数据驱动，全部走 MeleeHitbox/Projectile）
# ============================================================
func _start_attack(attack_type_def: Dictionary) -> void:
	## 启动一次攻击
	## - 远程攻击方式（arrow/throw/gun 等，由 attack_methods 配置 is_ranged=true）→ 生成 Projectile
	## - 其他方式（melee/hand 等）→ 生成 MeleeHitbox
	## MeleeHitbox 自动检测 sprite AABB 命中（对象）和 area_entered 命中（角色）
	## 多个对象 sprite 重叠时全部命中
	var method: String = String(attack_type_def.get("method", attack_type_def.get("type", "")))
	# §2.11.2 攻击速度公式：cooldown = base / (1 + 敏捷/100)
	var cooldown: float = _apply_agility_speed_mult(float(attack_type_def.get("cooldown", 0.5)))

	# 全局冷却检查（防止快速连发）
	if _attack_timer > 0.0:
		return

	# 远程攻击：生成 Projectile（按攻击方式配置 is_ranged 判定）
	if _is_ranged_method(method):
		_do_ranged_attack(attack_type_def)
		_attack_timer = cooldown
		return

	# 近战类攻击方式：生成 MeleeHitbox
	_spawn_melee_hitbox(attack_type_def)
	_attack_timer = cooldown
	# 攻击音效（数据驱动，按攻击方式区分）
	var sfx_name: String = "attack_" + method
	AudioManager.play_sfx(sfx_name)

## 判断攻击方式是否为远程（查询 attack_methods 配置的 is_ranged 字段，数据驱动，MOD 可扩展）
func _is_ranged_method(method: String) -> bool:
	if method.is_empty():
		return false
	var m: Dictionary = DataRegistry.get_data("attack_methods", "attack_method." + method)
	return bool(m.get("is_ranged", false))

func _get_attack_method(def: Dictionary) -> String:
	## 提取攻击方式 method（关联 attack_methods.motion，用于手臂动作）
	return String(def.get("method", ""))

## §2.11.2 属性公式：攻击速度 = 武器基础速度 × (1 + 敏捷/100)
## cooldown 与速度成反比：cooldown = base_cooldown / (1 + 敏捷/100)
func _apply_agility_speed_mult(base_cooldown: float) -> float:
	var mult: float = 1.0 + float(agility) / 100.0
	if mult <= 0.0:
		return base_cooldown
	return base_cooldown / mult

## 生成 MeleeHitbox（统一入口，被 _start_attack 和持续动作调用）
## 同时设置 _action_active，让按住鼠标时 _update_action 能持续生成新 hitbox
func _spawn_melee_hitbox(attack_type_def: Dictionary) -> void:
	_consume_tool_durability()  # §6 每次挥击消耗 1 耐久（含持续采集的连续挥击）
	var mouse_pos: Vector2 = get_global_mouse_position()
	var aim_dir: Vector2 = (mouse_pos - position).normalized()
	if aim_dir.length() < 0.01:
		aim_dir = Vector2(1, 0)
	# hitbox 中心 = 玩家 pivot + collision_offset + offset（按朝向翻转 X）
	var offset_arr = attack_type_def.get("hitbox_offset", [30, 0])
	var offset_x: float = float(offset_arr[0]) if offset_arr is Array and offset_arr.size() >= 1 else 30.0
	var offset_y: float = float(offset_arr[1]) if offset_arr is Array and offset_arr.size() >= 2 else 0.0
	if aim_dir.x < 0:
		offset_x = -offset_x
	var hitbox_center: Vector2 = position + collision_offset + Vector2(offset_x, offset_y)
	# hitbox 尺寸
	var size_arr = attack_type_def.get("hitbox_size", [60, 60])
	var hb_w: float = float(size_arr[0]) if size_arr is Array and size_arr.size() >= 1 else 60.0
	var hb_h: float = float(size_arr[1]) if size_arr is Array and size_arr.size() >= 2 else 60.0
	# §2.11.2 挖掘力公式：对采集类（mine/gather/chop）应用 strength/5 加成
	# attack 类型走 CombatSystem.calculate_damage 路径（攻击伤害公式），不在此处加成
	var atype: String = String(attack_type_def.get("type", attack_type_def.get("attack_type", "melee")))
	var scaled_def: Dictionary = attack_type_def.duplicate(true)
	if atype != "melee" and atype != "ranged" and atype != "attack":
		var base_power: int = int(attack_type_def.get("power", 0))
		scaled_def["power"] = base_power + _get_mining_power_bonus()
	# 创建 MeleeHitbox 节点
	var hitbox_script: Script = preload("res://Combat/MeleeHitbox.gd")
	var hitbox: Area2D = Area2D.new()
	hitbox.set_script(hitbox_script)
	var parent_node: Node = get_parent()
	if parent_node:
		parent_node.add_child(hitbox)
	else:
		get_tree().current_scene.add_child(hitbox)
	hitbox.init(hitbox_center, Vector2(hb_w, hb_h), self, scaled_def)
	hitbox.set_world(_world)
	# 挥动反馈（按攻击方式 method 查询对应手臂动作）
	if _visual:
		_visual.start_attack(_get_attack_method(attack_type_def))
	# §2.11.2 采集速度公式：cooldown = base / (1 + 敏捷/100)
	# （持续动作节流：按住鼠标时多久生成下一个 hitbox）
	_action_active = true
	_action_primary = true
	_action_cooldown = _apply_agility_speed_mult(float(attack_type_def.get("cooldown", 0.5)))
	_action_tick_timer = 0.0

## §2.11.2 属性公式：挖掘力 = 工具基础挖掘力 + 力量/5
## 用于 mine/gather/chop 类型攻击对象时的 power 加成
func _get_mining_power_bonus() -> int:
	return int(strength / 5)

## §6 工具耐久：每次挥击/发射消耗 1 点耐久，归零损坏移除
## 快捷栏直接存放物品，耐久直接作用于槽位物品（无 durability 字段的技能等条目自然跳过）
func _consume_tool_durability() -> void:
	var it = hotbar[hotbar_index]
	if not (it is Dictionary):
		return
	if not it.has("durability") or not it.has("max_durability"):
		return
	var dur: int = int(it["durability"]) - 1
	if dur > 0:
		it["durability"] = dur
	else:
		_break_tool(it)
	EventBus.emit("hotbar_changed", {"index": hotbar_index})

func _break_tool(it: Dictionary) -> void:
	## 工具损坏：清空快捷栏槽位中的物品
	var name_text: String = String(it.get("name", "工具"))
	hotbar[hotbar_index] = null
	EventBus.emit("action_feedback", {"text": name_text + " 损坏了", "position": position})
	if AudioManager:
		AudioManager.play_sfx("tool_break")

## §6 深层矿物镐校验：返回目标物件的等级要求（矿石 hardness，非矿物返回 0）
func _hardness_required(obj_type: String) -> int:
	if obj_type.is_empty():
		return 0
	var entry: Dictionary = DataRegistry.get_object_data_by_type(obj_type)
	var data: Variant = entry.get("data", {})
	if data is Dictionary:
		return int((data as Dictionary).get("hardness", 0))
	return 0

## 返回当前选中工具是否能开采该矿物（等级校验）
func _tool_can_mine(obj_type: String) -> bool:
	var need: int = _hardness_required(obj_type)
	if need <= 0:
		return true  # 非矿物，无等级要求
	return int(get_hotbar_item().get("level", 0)) >= need

## 接收 MeleeHitbox 命中对象事件（数据驱动交互）
func _on_melee_hit_object(data: Dictionary) -> void:
	if not _world:
		return
	var root_pos: Vector2 = Vector2(data.get("root_pos", Vector2.ZERO))
	var obj_type: String = String(data.get("obj_type", ""))
	var attack_type: String = String(data.get("attack_type", ""))
	var power: int = int(data.get("power", 0))
	var objects: Dictionary = _world.world_data.get("objects", {})
	if not objects.has(root_pos):
		return
	var obj: Dictionary = objects[root_pos]
	var interaction: Dictionary = DataRegistry.get_object_interactions(obj_type, attack_type)
	if interaction.is_empty():
		return
	# §6 深层矿物镐校验：工具等级不足时无法开采
	if not _tool_can_mine(obj_type):
		var need: int = _hardness_required(obj_type)
		EventBus.emit("action_feedback", {"text": "需要 %d 级工具挖掘" % need, "position": root_pos * 32.0 + Vector2(16, 16)})
		return
	# 扣减对象 HP
	var current_hp: int = int(obj.get("hp", 1))
	current_hp -= power
	if current_hp > 0:
		obj["hp"] = current_hp
		objects[root_pos] = obj
		_world.world_data["objects"] = objects
		# 进度显示
		var max_hp: int = int(DataRegistry.get_object_max_hp(obj_type))
		if max_hp < 1:
			max_hp = 1
		var ratio: float = clampf(float(max_hp - current_hp) / float(max_hp), 0.0, 1.0)
		EventBus.emit("mining_progress", {"progress": ratio, "position": root_pos})
		return
	# HP <= 0：触发交互效果（drops / transform_to / consume）
	_apply_interaction_effects(objects, root_pos, obj_type, interaction)

# ============================================================
# Action Update - 持续动作（按住鼠标持续生成 MeleeHitbox）
# ============================================================
func _update_action(delta: float) -> void:
	if not _action_active:
		return
	# 检查按键是否仍然按住
	var action: String = "attack" if _action_primary else "interact"
	if not Input.is_action_pressed(action):
		_reset_action()
		return
	# 节流：累积时间到达 cooldown 时生成新 MeleeHitbox（hitbox 会自动检测命中）
	_action_tick_timer += delta
	if _action_tick_timer >= _action_cooldown:
		_action_tick_timer -= _action_cooldown
		# 获取当前应使用的攻击类型定义（含空手采集回退）
		var def: Dictionary = _get_current_attack_type_def()
		if def.is_empty():
			_reset_action()
			return
		_spawn_melee_hitbox(def)

func _do_attack_hit() -> void:
	## 执行一次命中：扣减对象 HP，HP<=0 时触发交互效果
	if _visual:
		_visual.start_swing()

	if not _world or not _action_active:
		_reset_action()
		return

	var objects: Dictionary = _world.world_data.get("objects", {})
	if not objects.has(_action_target_pos):
		_reset_action()
		return

	var obj: Dictionary = objects[_action_target_pos]
	var obj_type: String = String(obj.get("type", ""))
	var interaction: Dictionary = DataRegistry.get_object_interactions(obj_type, _action_attack_type)
	if interaction.is_empty():
		# 对象不再支持此攻击类型（可能被其他逻辑改了），中止
		_reset_action()
		return
	# §6 深层矿物镐校验：工具等级不足，停止持续采集
	if not _tool_can_mine(obj_type):
		EventBus.emit("action_feedback", {"text": "需要 %d 级工具挖掘" % _hardness_required(obj_type), "position": _action_target_pos * 32.0 + Vector2(16, 16)})
		_reset_action()
		return

	# 扣减 HP（world_data 中的 hp 字段）
	var current_hp: int = int(obj.get("hp", 1))
	current_hp -= _action_power
	if current_hp > 0:
		# 还没破坏，更新 HP 并继续
		obj["hp"] = current_hp
		objects[_action_target_pos] = obj
		_world.world_data["objects"] = objects
		# 进度 = (max_hp - current_hp) / max_hp
		var ratio: float = clampf(float(_action_max_hp - current_hp) / float(_action_max_hp), 0.0, 1.0)
		EventBus.emit("mining_progress", {"progress": ratio, "position": _action_target_pos})
		return

	# HP <= 0：触发交互效果（drops / transform_to / consume）
	_apply_interaction_effects(objects, _action_target_pos, obj_type, interaction)
	_reset_action()

func _apply_interaction_effects(objects: Dictionary, root_pos: Vector2, obj_type: String, interaction: Dictionary) -> void:
	## 应用交互效果：drops + transform_to + consume（数据驱动，无硬编码对象类型）
	var tile_center: Vector2 = root_pos * 32.0 + Vector2(16, 16)

	# 1. 掉落物品（按 chance 概率；走 §6 保底，稀有掉落 N 次内必出）
	var drops: Array = interaction.get("drops", []) if interaction.get("drops", null) is Array else []
	for drop in drops:
		if not (drop is Dictionary):
			continue
		var chance: float = float(drop.get("chance", 1.0))
		var item_id: String = String(drop.get("id", ""))
		if not DropLuck.roll(item_id, chance):
			continue
		var count: int = int(drop.get("count", 1))
		if not item_id.is_empty():
			_give_item(item_id, count)

	# 2. 处理对象状态变化
	var transform_to: String = String(interaction.get("transform_to", ""))
	var consume: bool = bool(interaction.get("consume", false))

	if not transform_to.is_empty():
		# 变形：将 type 替换为 transform_to 对应的 sprite/variant 名
		# 约定：transform_to 形如 "object.tree_stump"，去掉 "object." 前缀即新 type
		var new_type: String = transform_to.substr("object.".length()) if transform_to.begins_with("object.") else transform_to
		# 保留对象的其他字段（root 引用等由多格逻辑处理，这里只换 type）
		# 先清空多格占用，再以新 type 重新放置（仅主位置）
		_erase_object_all_tiles(objects, root_pos)
		objects[root_pos] = {"type": new_type}
		_world.world_data["objects"] = objects
		EventBus.emit("object_changed", {"position": root_pos, "removed": false})
		EventBus.emit("action_feedback", {"text": "采集完成", "position": tile_center})
	elif consume:
		# 消耗：完全移除对象
		_erase_object_all_tiles(objects, root_pos)
		_world.world_data["objects"] = objects
		EventBus.emit("object_changed", {"position": root_pos, "removed": true})
		EventBus.emit("action_feedback", {"text": "采集完成", "position": tile_center})
	else:
		# 既不变形也不消耗：仅保存掉落效果，对象保留
		_world.world_data["objects"] = objects

func _erase_object_all_tiles(objects: Dictionary, root_pos: Vector2) -> void:
	## 清空多格对象占用的所有 tile（主位置 + 引用 tile）
	## 根据 OBJECT_ATLAS_SIZE 计算占用区域
	if not objects.has(root_pos):
		return
	var root_obj: Dictionary = objects[root_pos]
	var obj_type: String = String(root_obj.get("type", ""))
	var size_val: Variant = AssetsPaths.OBJECT_ATLAS_SIZE.get(obj_type, null)
	var w: int = 1
	var h: int = 1
	if size_val != null:
		w = int((size_val as Vector2i).x)
		h = int((size_val as Vector2i).y)
	# 遍历占用区域所有 tile 并删除
	for i in range(w):
		for j in range(h):
			var tile_pos: Vector2 = Vector2(root_pos.x - (w - 1 - i), root_pos.y - (h - 1 - j))
			objects.erase(tile_pos)

func _get_object_root_at(objects: Dictionary, tile_pos: Vector2) -> Vector2:
	## 获取 tile_pos 处对象的主位置
	## - 如果该 tile 是对象主位置 → 返回 tile_pos
	## - 如果该 tile 是多格对象的引用 tile → 返回 root 字段值
	## - 如果该 tile 没有对象 → 返回 Vector2(-1, -1)
	if not objects.has(tile_pos):
		return Vector2(-1, -1)
	var obj: Dictionary = objects[tile_pos]
	if obj.has("root"):
		return Vector2(obj["root"])
	return tile_pos

func _drop_ore_loot(ore_id: String) -> void:
	## 已废弃：矿石掉落由 _apply_interaction_effects 通过 interactions 配置统一处理
	## 保留空函数仅为兼容旧调用点（如有）
	pass

func _reset_action() -> void:
	_action_active = false
	_action_target_pos = Vector2.ZERO
	_action_attack_type = ""
	_action_power = 0
	_action_range = 32.0
	_action_cooldown = 0.5
	_action_tick_timer = 0.0
	_action_max_hp = 1
	EventBus.emit("mining_progress", {"progress": -1.0, "position": Vector2.ZERO})

func _place_block(item: Dictionary) -> void:
	## 放置方块（材料类物品右键）
	if item.is_empty():
		return

	var mouse_pos: Vector2 = get_global_mouse_position()
	var tile_pos: Vector2 = (mouse_pos / 32.0).floor()
	if _world:
		var item_id: String = item.get("id", "")
		if item_id == "item.wood":
			_world.set_tile(tile_pos, {"type": "dirt", "layer": 0, "style": "narrow"})
			_remove_item_from_hotbar(hotbar_index)
		# 其他材料暂不支持放置为 tile

func _place_building(building_id: String) -> void:
	var mouse_pos: Vector2 = get_global_mouse_position()
	var tile_pos: Vector2 = (mouse_pos / 32.0).floor()
	var building_sys: BuildingSystem = get_node_or_null("/root/Main/BuildingSystem") as BuildingSystem
	if building_sys:
		var placed: bool = building_sys.place_building(building_id, tile_pos)
		if placed:
			_remove_item_from_hotbar(hotbar_index)

func _interact_with_building() -> void:
	## E键与附近建筑交互
	var building_sys: BuildingSystem = get_node_or_null("/root/Main/BuildingSystem") as BuildingSystem
	if not building_sys:
		return

	var player_tile: Vector2 = (position / 32.0).floor()
	var nearest: Dictionary = building_sys.get_nearest_building(player_tile, 2)
	if nearest.is_empty():
		return

	var building_id: String = nearest.get("id", "")
	var building_pos: Vector2 = nearest.get("position", Vector2.ZERO)

	match building_id:
		"building.spawn_point":
			_respawn_point = building_pos
			EventBus.emit("action_feedback", {"text": "已设置复活点", "position": position})
		"building.chest":
			EventBus.emit("toggle_chest", {"position": building_pos})
		"building.door":
			building_sys.toggle_door(building_pos)
		_:
			pass  # 其他建筑无交互

func _drop_selected_item() -> void:
	## Q键丢弃当前选中物品（快捷栏直接存放物品，直接丢弃槽位物品/技能）
	var item = hotbar[hotbar_index]
	if not (item is Dictionary):
		return
	var drop_pos: Vector2 = (position / 32.0).floor()
	EventBus.emit("drop_bag_created", {
		"position": drop_pos,
		"items": [item.duplicate(true)]
	})
	hotbar[hotbar_index] = null
	EventBus.emit("hotbar_changed", {"index": hotbar_index})

# ============================================================
# Melee / Ranged Attack - 数据驱动（MeleeHitbox / Projectile）
# ============================================================
func _try_melee_attack_enemy(attack_type_def: Dictionary) -> bool:
	## 近战攻击：生成 MeleeHitbox（临时 AABB），命中 Character 造成伤害
	## 返回 true 表示已生成 hitbox（无论是否命中）
	## hitbox_size/hitbox_offset 来自武器配置；offset 按朝向翻转 X
	var mouse_pos: Vector2 = get_global_mouse_position()
	var aim_dir: Vector2 = (mouse_pos - position).normalized()
	if aim_dir.length() < 0.01:
		aim_dir = Vector2(1, 0)
	# hitbox 中心 = 玩家 pivot + offset（按朝向翻转 X）
	var offset_arr = attack_type_def.get("hitbox_offset", [30, 0])
	var offset_x: float = float(offset_arr[0]) if offset_arr is Array and offset_arr.size() >= 1 else 30.0
	var offset_y: float = float(offset_arr[1]) if offset_arr is Array and offset_arr.size() >= 2 else 0.0
	# 朝向左（mouse.x < player.x）时翻转 X
	if aim_dir.x < 0:
		offset_x = -offset_x
	# hitbox 中心世界坐标：玩家 position + collision_offset + offset
	# collision_offset 让 hitbox 跟随角色底部中心（不让 hitbox 在头顶）
	var hitbox_center: Vector2 = position + collision_offset + Vector2(offset_x, offset_y)
	# hitbox 尺寸
	var size_arr = attack_type_def.get("hitbox_size", [60, 60])
	var hb_w: float = float(size_arr[0]) if size_arr is Array and size_arr.size() >= 1 else 60.0
	var hb_h: float = float(size_arr[1]) if size_arr is Array and size_arr.size() >= 2 else 60.0
	# 创建 MeleeHitbox 节点
	var hitbox_script: Script = preload("res://Combat/MeleeHitbox.gd")
	var hitbox: Area2D = Area2D.new()
	hitbox.set_script(hitbox_script)
	# 挂到玩家父节点（ObjectRenderer 或 World），让坐标与世界一致
	var parent_node: Node = get_parent()
	if parent_node:
		parent_node.add_child(hitbox)
	else:
		get_tree().current_scene.add_child(hitbox)
	hitbox.init(hitbox_center, Vector2(hb_w, hb_h), self, attack_type_def)
	# 挥动反馈（按攻击方式 method 查询对应手臂动作）
	if _visual:
		_visual.start_attack(_get_attack_method(attack_type_def))
	EventBus.emit("action_feedback", {"text": "挥击", "position": mouse_pos})
	return true  # 已生成 hitbox，消耗冷却

func _do_ranged_attack(attack_type_def: Dictionary) -> void:
	## 远程攻击：生成 Projectile 投射物
	## projectile 配置来自 attack_type_def.projectile（内嵌字典）
	_consume_tool_durability()  # §6 远程攻击（弓/枪）消耗 1 耐久
	var mouse_pos: Vector2 = get_global_mouse_position()
	var aim_dir: Vector2 = (mouse_pos - position).normalized()
	if aim_dir.length() < 0.01:
		aim_dir = Vector2(1, 0)
	# 获取 projectile 配置（支持两种形态：内嵌字典 / 数据注册表 String ID）
	var proj_val: Variant = attack_type_def.get("projectile", {})
	var proj_data: Dictionary = {}
	if proj_val is Dictionary:
		proj_data = proj_val
	elif proj_val is String and not String(proj_val).is_empty():
		# String ID：从 projectiles 类别解析（数据驱动，MOD 可覆盖）
		var resolved: Dictionary = DataRegistry.get_data("projectiles", String(proj_val))
		if not resolved.is_empty():
			proj_data = resolved
	if proj_data.is_empty():
		# fallback：无 projectile 配置时走旧的即时命中逻辑
		_do_ranged_attack_instant(attack_type_def)
		return
	# 起始位置：玩家 position + 朝向偏移（避免一出生就撞自己）
	var start_pos: Vector2 = position + aim_dir * 20.0
	# 创建 Projectile 节点
	var proj_script: Script = preload("res://Combat/Projectile.gd")
	var projectile: Area2D = Area2D.new()
	projectile.set_script(proj_script)
	# 挂到玩家父节点
	var parent_node: Node = get_parent()
	if parent_node:
		parent_node.add_child(projectile)
	else:
		get_tree().current_scene.add_child(projectile)
	# 计算伤害（用 combat system 或直接用配置值）
	var dmg: int = int(attack_type_def.get("damage", 10))
	var kb: float = float(attack_type_def.get("knockback", 30.0))
	# 找 World 节点（用于 tile 碰撞）
	var world_node: Node = null
	if _world:
		world_node = _world
	else:
		world_node = get_tree().current_scene.get_node_or_null("World")
	projectile.init(start_pos, aim_dir, proj_data, dmg, kb, world_node, self, attack_type_def)
	# 远程手臂反馈（method 为 arrow/gun 时 motion=none，手臂仅保持指向）
	if _visual:
		_visual.start_attack(_get_attack_method(attack_type_def))
	EventBus.emit("action_feedback", {"text": "发射", "position": mouse_pos})

## fallback：无 projectile 配置时的旧即时命中逻辑
func _do_ranged_attack_instant(attack_type_def: Dictionary) -> void:
	var combat: CombatSystem = get_node_or_null("/root/Main/CombatSystem") as CombatSystem
	if combat == null:
		return
	var arange: float = float(attack_type_def.get("range", 320.0))
	var mouse_pos: Vector2 = get_global_mouse_position()
	var aim_dir: Vector2 = (mouse_pos - position).normalized()
	if aim_dir.length() < 0.01:
		return
	var enemies: Array = get_tree().get_nodes_in_group("enemies")
	var best_enemy: Node = null
	var best_dist: float = arange
	for enemy in enemies:
		if not is_instance_valid(enemy):
			continue
		var to_enemy: Vector2 = enemy.position - position
		var dist: float = to_enemy.length()
		if dist > arange or dist < 1.0:
			continue
		var angle_diff: float = rad_to_deg(acos(clampf(aim_dir.dot(to_enemy.normalized()), -1.0, 1.0)))
		if angle_diff > 15.0:
			continue
		if dist < best_dist:
			best_dist = dist
			best_enemy = enemy
	if best_enemy == null:
		if _visual:
			_visual.start_attack(_get_attack_method(attack_type_def))
		EventBus.emit("action_feedback", {"text": "未命中", "position": mouse_pos})
		return
	var dmg: int = combat.calculate_damage(self, best_enemy, get_hotbar_item(), String(attack_type_def.get("method", attack_type_def.get("type", "ranged"))))
	combat.deal_damage(self, best_enemy, dmg, "physical")
	_apply_knockback_to(best_enemy, attack_type_def)
	if _visual:
		_visual.start_attack(_get_attack_method(attack_type_def))
	EventBus.emit("action_feedback", {"text": "命中!", "position": mouse_pos})

func _apply_knockback_to(target: Node, attack_type_def: Dictionary) -> void:
	## 击退效果（读取 attack_type_def 的 knockback 字段）
	if not is_instance_valid(target):
		return
	var knockback: float = float(attack_type_def.get("knockback", 0.0)) + strength * 0.2
	var resist: float = 0.0
	var victim_resist = target.get("knockback_resist")
	if victim_resist != null:
		resist = float(victim_resist)
	var effective: float = knockback * (1.0 - resist)
	if effective > 0.1:
		var dir: Vector2 = (target.position - position).normalized()
		target.position += dir * effective * 8.0

# ============================================================
# Consumable Usage
# ============================================================
func _use_consumable() -> void:
	## 使用消耗品（食物/药水）
	var item: Dictionary = get_hotbar_item()
	if item.is_empty():
		return
	var use_effect: Dictionary = item.get("use_effect", {})
	if use_effect.is_empty():
		return

	# 应用效果
	if use_effect.has("health"):
		heal(int(use_effect["health"]))
	if use_effect.has("satiety"):
		var current: int = int(status.get("status.satiety", 0))
		status["status.satiety"] = current + int(use_effect["satiety"])
	if use_effect.has("energy"):
		var current_e: int = int(status.get("status.energy", 0))
		status["status.energy"] = current_e + int(use_effect["energy"])

	# 消耗一个
	_remove_item_from_hotbar(hotbar_index)
	EventBus.emit("action_feedback", {"text": "食用了 " + item.get("name", ""), "position": position})

# ============================================================
# Active Skill / Talent（主动技能与被动天赋：数据驱动）
# ============================================================
func _tick_skill_cooldowns(delta: float) -> void:
	## 冷却计时（每帧）
	if _skill_cooldowns.is_empty():
		return
	var done: Array[String] = []
	for sid in _skill_cooldowns:
		var remain: float = float(_skill_cooldowns[sid]) - delta
		if remain <= 0.0:
			done.append(String(sid))
		else:
			_skill_cooldowns[sid] = remain
	for sid in done:
		_skill_cooldowns.erase(sid)

func _passive_damage_mult() -> float:
	## 已装备被动天赋提供的全局伤害加成（数据驱动 damage_mult）
	return 1.0 + get_talent_damage_mult()

# 已应用的天赋属性加成（用于刷新时扣除）
var _talent_bonus_applied: Dictionary = {"strength": 0, "agility": 0, "speed": 0, "max_health": 0, "armor": 0}
var _talent_applied_once: bool = false

func refresh_talent_effects() -> void:
	## 重新计算并应用已装备天赋的属性加成（装配/解除后调用）
	## 先扣除旧加成，再按当前 talent_slots 累加新加成
	if _talent_applied_once:
		strength -= int(_talent_bonus_applied["strength"])
		agility -= int(_talent_bonus_applied["agility"])
		speed -= int(_talent_bonus_applied["speed"])
		max_health -= int(_talent_bonus_applied["max_health"])
		armor -= int(_talent_bonus_applied["armor"])
	var bonus: Dictionary = get_talent_stat_bonus()
	strength += int(bonus["strength"])
	agility += int(bonus["agility"])
	speed += int(bonus["speed"])
	max_health += int(bonus["max_health"])
	armor += int(bonus["armor"])
	_talent_bonus_applied = bonus.duplicate(true)
	_talent_applied_once = true
	# 生命上限变化时钳制当前生命
	if current_health > max_health:
		current_health = max_health

func _calc_skill_damage(skill: Dictionary) -> int:
	## 技能伤害 = base_damage × (1 + Σ stat_scaling×属性) × 被动天赋加成
	var dmg: float = float(skill.get("base_damage", 0))
	var scaling: Variant = skill.get("stat_scaling", {})
	if scaling is Dictionary:
		for k in (scaling as Dictionary):
			var attr_val: float = 0.0
			if k == "strength":
				attr_val = float(strength)
			elif k == "agility":
				attr_val = float(agility)
			elif k == "speed":
				attr_val = float(speed)
			elif k == "armor":
				attr_val = float(armor)
			dmg += float((scaling as Dictionary)[k]) * attr_val
	return int(round(dmg * _passive_damage_mult()))

func _cast_active_skill(skill: Dictionary) -> void:
	## 主动技能施放入口：公共门禁（冷却/能量）→ 按 origin 分发执行器 → 无 origin 走 legacy 兜底
	var skill_id: String = String(skill.get("id", ""))
	if skill_id.is_empty():
		return
	if _skill_cooldowns.has(skill_id) and float(_skill_cooldowns[skill_id]) > 0.0:
		return  # 冷却中
	var cost: int = int(skill.get("energy_cost", 0))
	var energy: int = int(status.get("status.energy", 0))
	if cost > 0 and energy < cost:
		EventBus.emit("action_feedback", {"text": "异能能量不足", "position": position})
		return
	if cost > 0:
		status["status.energy"] = energy - cost
	_skill_cooldowns[skill_id] = float(skill.get("base_cooldown", 0.0))

	# origin 分发：已注册 origin 的技能由执行器接管（伤害含属性缩放/被动加成/个体 seed）
	var executor: ActiveSkill = SkillOriginRegistry.create_active(skill)
	if executor != null:
		executor.execute(self, get_global_mouse_position())
		return
	# 未声明 origin / origin 未注册：保留旧硬编码逻辑（兼容存量数据与 MOD）
	_cast_active_skill_legacy(skill)

func _cast_active_skill_legacy(skill: Dictionary) -> void:
	## 旧版施放逻辑（heal / AoE 硬编码），供未声明 origin 的技能兜底（如 ashsoil.ability）
	var effects: Array = skill.get("effects", []) if skill.get("effects", null) is Array else []
	var affinity: String = String(skill.get("affinity", ""))
	var is_heal: bool = affinity == "healing" or ("heal" in effects)
	var dmg: int = _calc_skill_damage(skill)
	var skill_name: String = String(skill.get("name", "技能"))

	if is_heal and dmg >= 0:
		heal(max(1, dmg))
		EventBus.emit("action_feedback", {"text": skill_name + " 恢复 " + str(dmg) + " HP", "position": position})
		if _visual:
			_visual.start_attack("cast")
		return

	# 伤害：以鼠标指向点为圆心 AoE 命中敌人
	var target_pos: Vector2 = get_global_mouse_position()
	var aoe_px: float = float(skill.get("aoe", 2.0)) * 32.0
	var combat: CombatSystem = get_node_or_null("/root/Main/CombatSystem") as CombatSystem
	var hit_count: int = 0
	for enemy in get_tree().get_nodes_in_group("enemies"):
		if not is_instance_valid(enemy):
			continue
		if enemy.position.distance_to(target_pos) > aoe_px:
			continue
		if combat != null:
			combat.deal_damage(self, enemy, dmg, String(skill.get("damage_type", "physical")))
		hit_count += 1
	EventBus.emit("action_feedback", {"text": skill_name + (" 命中 %d 个目标" % hit_count) if hit_count > 0 else skill_name + " 未命中", "position": target_pos})
	if _visual:
		_visual.start_attack("cast")

# ============================================================
# Equipment System
# ============================================================
func _equip_selected() -> void:
	## 装备选中物品（使用可视节点装备槽，左右手独立）
	var item: Dictionary = get_hotbar_item()
	if item.is_empty():
		return
	var slot: String = _get_equip_slot(item)
	# 通过可视节点装备（自动处理双手冲突）
	if _visual:
		var old_item: Dictionary = _visual.unequip_slot(slot)
		if not old_item.is_empty():
			_remove_equipment_bonus(old_item)
			add_item(old_item, 1)
		_visual.equip_item(slot, item)
	# 应用属性加成
	_apply_equipment_bonus(item)
	_remove_item_from_hotbar(hotbar_index)
	EventBus.emit("action_feedback", {"text": "装备了 " + item.get("name", ""), "position": position})

func _get_equip_slot(item: Dictionary) -> String:
	## 装备槽映射（策划 §2.19 六槽：head/body_top/body_bottom/shoes/left_hand/right_hand）
	## 武器默认右手，盾牌左手；护甲按部位映射
	var t: String = item.get("type", "")
	match t:
		"sword", "bat", "machete", "pistol", "rifle", "shotgun", "smg", "weapon", "bow", "axe", "pickaxe", "hoe", "hammer":
			return "right_hand"
		"shield":
			return "left_hand"
		"helmet", "head":
			return "head"
		"equipment", "armor", "body_top":
			return "body_top"
		"legs", "pants", "body_bottom":
			return "body_bottom"
		"shoes", "boots":
			return "shoes"
		_:
			return "right_hand"

func _apply_equipment_bonus(item: Dictionary) -> void:
	## 应用装备属性加成
	var bonus: Dictionary = _equipment_bonus(item)
	strength += int(bonus["strength"])
	armor += int(bonus["armor"])
	speed += int(bonus["speed"])
	agility += int(bonus["agility"])

func _remove_equipment_bonus(item: Dictionary) -> void:
	## 移除装备属性加成
	var bonus: Dictionary = _equipment_bonus(item)
	strength -= int(bonus["strength"])
	armor -= int(bonus["armor"])
	speed -= int(bonus["speed"])
	agility -= int(bonus["agility"])

func _equipment_bonus(item: Dictionary) -> Dictionary:
	## 计算装备的属性加成（供 apply/remove 及存档基础属性换算复用）
	## 护甲字段兼容：部分 MOD 装备用 armor_value，统一回退
	## §6.5 装备强度曲线：装备护甲随游戏阶段乘以强度倍率（EARLY1.0→MID1.3→LATE1.6→END1.8）
	var base_armor: int = int(item.get("armor", item.get("armor_value", 0)))
	var armor_scaled: int = int(round(base_armor * ProgressionManager.get_equipment_strength_mult()))
	return {
		"strength": int(item.get("strength", item.get("damage", 0))),
		"armor": armor_scaled,
		"speed": int(item.get("speed", 0)),
		"agility": int(item.get("agility", 0)),
	}

func _equipped_bonus_total() -> Dictionary:
	## 汇总当前所有已装备物品的属性加成
	var total := {"strength": 0, "armor": 0, "speed": 0, "agility": 0}
	if _visual == null:
		return total
	for slot in _equipment_slot_names():
		var item: Dictionary = _visual.get_equipped(slot)
		if item.is_empty():
			continue
		var bonus: Dictionary = _equipment_bonus(item)
		total["strength"] += int(bonus["strength"])
		total["armor"] += int(bonus["armor"])
		total["speed"] += int(bonus["speed"])
		total["agility"] += int(bonus["agility"])
	return total

## 六槽名称（策划 §2.19）
const EQUIPMENT_SLOTS: Array[String] = [
	"head", "body_top", "body_bottom", "shoes", "left_hand", "right_hand"
]

func _equipment_slot_names() -> Array[String]:
	## 以视觉节点实际槽位为准（保证与 _visual.equipment_slots 一致）
	if _visual != null and not _visual.equipment_slots.is_empty():
		return _visual.equipment_slots.keys()
	return EQUIPMENT_SLOTS

func _restore_equipment(snapshot: Dictionary) -> void:
	## 从存档恢复装备：写入视觉节点 + 叠加属性加成（基础属性已在 apply_save_data 存回 base 值）。
	## 兼容旧存档槽名迁移：body → body_top；accessory 槽已裁撤，其物品不随武装恢复（保留在物品栏）。
	if _visual == null:
		return
	for slot in snapshot:
		var item: Variant = snapshot[slot]
		if not (item is Dictionary) or (item as Dictionary).is_empty():
			continue
		var target: String = _migrate_equip_slot(String(slot))
		if target.is_empty() or not _visual.equipment_slots.has(target):
			continue
		_visual.equip_item(target, item as Dictionary)
		_apply_equipment_bonus(item as Dictionary)

func _migrate_equip_slot(slot: String) -> String:
	## 旧槽名 → 新槽名；无对应目标（如裁撤的 accessory）返回空串表示丢弃
	match slot:
		"body": return "body_top"
		"accessory": return ""  # 已裁撤：不恢复
		_: return slot

# 复活点
var _respawn_point: Vector2 = Vector2(-1, -1)

# ============================================================
# Save / Load (供 GameManager.save_game 调用)
# ============================================================
func get_save_data() -> Dictionary:
	## 收集玩家运行时数据用于存档
	## Vector2 等会被 JSON.stringify 转为字符串，加载时需手动还原
	## 属性存基础值（减去装备加成与天赋加成），加载时重新装备/应用叠加，避免重复累计
	var bonus: Dictionary = _equipped_bonus_total()
	var tbonus: Dictionary = _talent_bonus_applied
	return {
		"position": [position.x, position.y],
		"velocity": [velocity.x, velocity.y],
		"current_health": current_health,
		"max_health": max_health - int(tbonus["max_health"]),
		"strength": strength - int(bonus["strength"]) - int(tbonus["strength"]),
		"agility": agility - int(bonus["agility"]) - int(tbonus["agility"]),
		"speed": speed - int(bonus["speed"]) - int(tbonus["speed"]),
		"armor": armor - int(bonus["armor"]) - int(tbonus["armor"]),
		"talent_slots": talent_slots.duplicate(true),
		"talent_max_count": talent_max_count,
		"hotbar_index": hotbar_index,
		"inventory": inventory.duplicate(true),
		"hotbar": hotbar.duplicate(true),
		"equipment": _visual.get_equipment_snapshot() if _visual else {},
		"respawn_point": [_respawn_point.x, _respawn_point.y],
		"is_dead": is_dead
	}

func apply_save_data(data: Dictionary) -> void:
	## 从存档恢复玩家状态
	if data.is_empty():
		return
	var pos_arr: Array = data.get("position", [0, 0])
	if pos_arr.size() >= 2:
		position = Vector2(float(pos_arr[0]), float(pos_arr[1]))
	current_health = int(data.get("current_health", max_health))
	max_health = int(data.get("max_health", 100))
	strength = int(data.get("strength", 10))
	agility = int(data.get("agility", 10))
	speed = int(data.get("speed", 10))
	armor = int(data.get("armor", 0))
	hotbar_index = int(data.get("hotbar_index", 0))
	var inv_var: Variant = data.get("inventory", [])
	if inv_var is Array:
		inventory = (inv_var as Array).duplicate(true)
		# 兼容旧存档（30格）：补齐到当前背包容量的空槽
		if inventory.size() < INVENTORY_SIZE:
			inventory.resize(INVENTORY_SIZE)
	var hb_var: Variant = data.get("hotbar", [])
	if hb_var is Array:
		var hb_arr: Array = hb_var as Array
		for i in range(hotbar.size()):
			var val: Variant = hb_arr[i] if i < hb_arr.size() else null
			if val is Dictionary:
				var vd: Dictionary = val as Dictionary
				if vd.has("id"):
					# 新格式（直接存储物品/技能）：直接放入快捷栏
					hotbar[i] = vd.duplicate(true)
				else:
					# 旧 kind/skill 引用格式：技能已重置（不再迁移），置空
					hotbar[i] = null
			elif val is int or val is float:
				# 极旧格式（int 引用索引）：跳过（引用已无意义）
				pass
			else:
				hotbar[i] = null
		# 检查极旧格式：快捷栏直接存物品字典（有 id 无 kind）
		for i in range(hotbar.size()):
			if hotbar[i] is Dictionary and (hotbar[i] as Dictionary).has("id") and not (hotbar[i] as Dictionary).has("kind"):
				# 这是上面已写入的新格式物品，无需额外处理
				pass
	# 天赋最大数
	talent_max_count = int(data.get("talent_max_count", talent_max_count))
	# 生效的天赋列表（被动技能）读取；过滤旧存档的 null 占位
	var talents_var: Variant = data.get("talent_slots", [])
	if talents_var is Array:
		var t_arr: Array = talents_var as Array
		talent_slots.clear()
		for t in t_arr:
			if t is Dictionary:
				talent_slots.append((t as Dictionary).duplicate(true))
		if talent_slots.size() > talent_max_count:
			talent_slots.resize(talent_max_count)
	var equip_var: Variant = data.get("equipment", {})
	if equip_var is Dictionary:
		_restore_equipment(equip_var as Dictionary)
	var rsp_arr: Array = data.get("respawn_point", [-1, -1])
	if rsp_arr.size() >= 2:
		_respawn_point = Vector2(float(rsp_arr[0]), float(rsp_arr[1]))
	is_dead = bool(data.get("is_dead", false))

# ============================================================
# Death & Respawn
# ============================================================
func _on_player_died(killer: Node) -> void:
	## 玩家死亡处理
	# 掉落物品
	_drop_items_on_death()

	# 通知主场景显示死亡画面
	EventBus.emit("player_death", {
		"position": position,
		"killer": killer.get_name() if killer else ""
	})

func _drop_items_on_death() -> void:
	## 根据死亡规则掉落物品（快捷栏直接存储物品，技能绑定不掉落）
	var world: World = get_node_or_null("/root/Main/World") as World
	if not world:
		return
	var world_data: Dictionary = world.world_data
	var death_rule: String = world_data.get("death_rule", "hotbar")
	var drop_items: Array[Dictionary] = []

	match death_rule:
		"all":
			# 全部掉落：所有背包物品
			for item in inventory:
				if item is Dictionary:
					drop_items.append(item)
			inventory.clear()
			inventory.resize(INVENTORY_SIZE)
			for i in range(hotbar.size()):
				if hotbar[i] is Dictionary:
					drop_items.append(hotbar[i])
				hotbar[i] = null
		"hotbar":
			# 保留快捷栏物品，掉落背包中不在快捷栏的物品
			var keep_ids: Array = []
			for i in range(hotbar.size()):
				if hotbar[i] is Dictionary:
					keep_ids.append((hotbar[i] as Dictionary).get("id", ""))
			for i in range(inventory.size()):
				var item: Variant = inventory[i]
				if item is Dictionary and not keep_ids.has((item as Dictionary).get("id", "")):
					drop_items.append(item)
					inventory[i] = null
		"none":
			# 不掉落
			pass

	if not drop_items.is_empty():
		var drop_pos: Vector2 = (position / 32.0).floor()
		EventBus.emit("drop_bag_created", {
			"position": drop_pos,
			"items": drop_items
		})

func _respawn() -> void:
	## 复活玩家
	is_dead = false
	current_health = max_health
	invulnerable_timer = 3.0  # 3秒无敌

	# 传送到复活点或出生点
	var spawn_pos: Vector2
	if _respawn_point.x >= 0:
		spawn_pos = _respawn_point * 32.0 + Vector2(16, 16)
	else:
		# 使用世界出生点
		var world: World = get_node_or_null("/root/Main/World") as World
		if world and world.world_data.has("spawn_point"):
			spawn_pos = world.world_data["spawn_point"]
		else:
			spawn_pos = Vector2.ZERO

	position = spawn_pos
	EventBus.emit("player_respawned", {"position": spawn_pos})

func _get_attack_range(item: Dictionary) -> float:
	## 已废弃：攻击距离由 attack_types 数组中的 range 字段提供
	## 保留作为兼容查询接口（如 UI 显示）
	if item.is_empty():
		return 32.0
	var attack_types: Array = item.get("attack_types", []) if item.get("attack_types", null) is Array else []
	if attack_types.is_empty():
		return 32.0
	# 取第一个攻击类型的 range
	var first: Dictionary = attack_types[0] if attack_types[0] is Dictionary else {}
	return float(first.get("range", 32.0))

func _get_tool_mine_speed() -> float:
	## 已废弃：挖掘速度由 attack_types 的 cooldown 控制命中节流
	## 保留作为兼容查询接口
	return 1.0

# ============================================================
# Movement
# ============================================================
func _move(delta: float) -> void:
	## 像素级移动（由 AABBPhysics 处理碰撞推回）
	if not _world:
		position += velocity * delta
		return
	# 世界边界检查（基于 AABB，不让角色穿出地图）
	var world_size: Vector2 = _world.world_data.get("size", Vector2(200, 200))
	var max_px: float = world_size.x * 32.0
	var max_py: float = world_size.y * 32.0
	var aabb: Rect2 = get_aabb()
	# 限制 velocity 不让 AABB 越界（先 clamp velocity，再交给 physics 推回 tile/对象）
	if aabb.position.x < 0.0 and velocity.x < 0.0:
		velocity.x = 0.0
	if aabb.position.x + aabb.size.x > max_px and velocity.x > 0.0:
		velocity.x = 0.0
	if aabb.position.y < 0.0 and velocity.y < 0.0:
		velocity.y = 0.0
	if aabb.position.y + aabb.size.y > max_py and velocity.y > 0.0:
		velocity.y = 0.0
	# AABBPhysics 接管 tile + 对象碰撞推回
	move_with_physics(_world, velocity, delta)

func _can_move_to(target_pos: Vector2) -> bool:
	## 检查目标位置是否可通行（用于其他系统的查询，如 NPC 路径检测）
	## 注意：实际碰撞由 AABBPhysics 处理，此函数仅做简单 tile 检查
	if not _world:
		return true
	var tile_pos: Vector2 = (target_pos / 32.0).floor()
	var tile: Dictionary = _world.get_tile(tile_pos)
	var ttype: String = String(tile.get("type", ""))
	if ttype.is_empty():
		return walkable_terrains.is_empty() or walkable_terrains.has("")
	if not walkable_terrains.is_empty() and not walkable_terrains.has(ttype):
		return false
	return true

func _give_item(item_id: String, qty: int) -> void:
	## 给予玩家物品：优先存入当前选中快捷栏（空槽），否则存入背包
	var item_data = DataRegistry.get_item(item_id)
	if item_data == null or not (item_data is Dictionary):
		return
	# 当前选中槽为空：直接放入快捷栏，否则存入背包
	if hotbar_index >= 0 and hotbar_index < hotbar.size() and hotbar[hotbar_index] == null:
		var new_item: Dictionary = item_data.duplicate(true)
		new_item["quantity"] = qty
		hotbar[hotbar_index] = new_item
		EventBus.emit("hotbar_changed", {"index": hotbar_index})
	else:
		store_item(item_data, qty)

func _remove_item_from_hotbar(hotbar_slot: int) -> void:
	## 消耗/移除快捷栏槽位物品 1 个；主动技能（非消耗品）不消耗
	if hotbar_slot < 0 or hotbar_slot >= hotbar.size():
		return
	var item = hotbar[hotbar_slot]
	if not (item is Dictionary):
		return
	if is_active_skill_item(item):
		return  # 技能不可被消耗
	var qty: int = int(item.get("quantity", 1))
	if qty <= 1:
		hotbar[hotbar_slot] = null
	else:
		item["quantity"] = qty - 1

## §11.6 缓存上次探索的 tile_pos，跨 tile 才调用 explore_radius（不是每帧）
var _last_explore_tile: Vector2 = Vector2(INF, INF)

func _update_exploration() -> void:
	if _map_system:
		var tile_pos: Vector2 = (position / 32.0).floor()
		if tile_pos != _last_explore_tile:
			_last_explore_tile = tile_pos
			_map_system.explore_radius(tile_pos)

# ============================================================
# 删除（编辑模式）- X键删除鼠标位置的 tile 或对象
# ============================================================
func _delete_at_mouse() -> void:
	## 删除鼠标位置的 tile 或对象
	## 优先删除对象（树/石头/建筑），无对象时删除 tile 本身
	if _world == null:
		return
	var mouse_pos: Vector2 = get_global_mouse_position()
	var tile_pos: Vector2 = (mouse_pos / 32.0).floor()
	var tile_center: Vector2 = tile_pos * 32.0 + Vector2(16, 16)
	if position.distance_to(tile_center) > 128.0:
		return  # 距离过远不可删除

	# 1. 先检查是否有对象（树/石头/矿石/建筑）
	# 对多格对象：通过 root 字段找到主位置，清空整个对象的所有占用 tile
	var objects: Dictionary = _world.world_data.get("objects", {})
	var root_pos: Vector2 = _get_object_root_at(objects, tile_pos)
	if root_pos.x >= 0:
		_erase_object_all_tiles(objects, root_pos)
		_world.world_data["objects"] = objects
		EventBus.emit("object_changed", {"position": root_pos, "removed": true})
		EventBus.emit("action_feedback", {"text": "删除了对象", "position": tile_center})
		return

	# 2. 检查是否有建筑（在 Main.gd 中管理）
	var buildings_node: Node = get_node_or_null("/root/Main/Buildings")
	if buildings_node != null:
		for building in buildings_node.get_children():
			var b_pos: Vector2 = building.get("grid_position") if building.get("grid_position") != null else Vector2(-9999, -9999)
			if b_pos == tile_pos:
				building.queue_free()
				EventBus.emit("building_removed", {"position": tile_pos})
				EventBus.emit("action_feedback", {"text": "删除了建筑", "position": tile_center})
				return

	# 3. 删除 tile 本身（按 terrain 配置的 reverts_to 字段决定恢复目标，数据驱动）
	var tile: Dictionary = _world.get_tile(tile_pos)
	if tile.is_empty():
		return
	var current_type: String = String(tile.get("type", ""))
	var new_type: String = DataRegistry.get_terrain_reverts_to(current_type)
	if new_type.is_empty():
		_world.set_tile(tile_pos, {})
	else:
		_world.set_tile(tile_pos, {"type": new_type, "layer": 0})
	EventBus.emit("action_feedback", {"text": "删除了地形", "position": tile_center})

func _on_world_created(data) -> void:
	if data.has("spawn_point"):
		position = data["spawn_point"]
	# 加载玩家种族数据（race.player），填充 walkable_terrains 和触碰体积（数据驱动）
	var race_data = DataRegistry.get_data("races", "race.player")
	if race_data is Dictionary and not race_data.is_empty():
		var wt = race_data.get("walkable_terrains", [])
		if wt is Array:
			walkable_terrains = wt
		# 加载 collision_size 并重建碰撞体
		apply_race_collision(race_data)
	EventBus.emit("player_spawned", self)
	# 应用已装备天赋的被动效果（新角色或读档后）
	refresh_talent_effects()

func _give_starter_items() -> void:
	## 给玩家初始物品：统一直接存入快捷栏/背包（物品与技能均直存）
	# 从第一格开始绑定
	hotbar_index = 0

	# 1) 默认第一个武器栏（槽位0）直接放入"采集"技能（替代原固定"手"工具）
	var harvest_data_v: Variant = DataRegistry.get_skill("skill.core.harvest")
	if harvest_data_v is Dictionary:
		var hd: Dictionary = (harvest_data_v as Dictionary).duplicate(true)
		hd["quantity"] = 1
		hotbar[0] = hd

	# 工具物品
	var tool_ids: Array[String] = ["tool.pickaxe.stone", "tool.axe.stone"]
	for tid in tool_ids:
		var tool_data = DataRegistry.get_data("tools", tid)
		if tool_data != null:
			_bind_to_hotbar(tool_data)

	# 建筑物品
	var building_ids: Array[String] = ["building.campfire", "building.wall", "building.chest"]
	for bid in building_ids:
		var building_data = DataRegistry.get_data("buildings", bid)
		if building_data != null:
			_bind_to_hotbar(building_data)

	# 初始化选中槽位为 0
	hotbar_index = 0
	EventBus.emit("hotbar_changed", {"index": 0})
	# 新角色随机获得若干初始被动天赋（直接生效，存入 talent_slots）
	_give_starter_talents()

func _give_starter_talents() -> void:
	## 新角色随机获得若干初始被动天赋（直接生效，存入 talent_slots）
	var pool: Array = []
	for t in DataRegistry.get_all("talents"):
		if t is Dictionary and bool((t as Dictionary).get("starter_eligible", false)):
			pool.append(t)
	if pool.is_empty():
		return
	# 随机洗牌后取前 2 个（不同角色得到不同初始天赋）；受 talent_max_count 限制
	for i in range(pool.size() - 1, 0, -1):
		var j: int = randi_range(0, i)
		var tmp = pool[i]
		pool[i] = pool[j]
		pool[j] = tmp
	var count: int = mini(2, pool.size())
	for i in range(count):
		var t: Dictionary = (pool[i] as Dictionary)
		learn_talent(t)

func _bind_to_hotbar(item_data: Dictionary) -> void:
	## 将物品直接放入第一个空的快捷栏槽位
	for i in range(hotbar.size()):
		if hotbar[i] == null:
			var new_item: Dictionary = item_data.duplicate(true)
			new_item["quantity"] = 1
			hotbar[i] = new_item
			return
