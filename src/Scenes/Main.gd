extends Node
class_name Main
## 游戏主场景入口 - Demo 模式：直接进入游戏

@onready var _world: World = $World as World
@onready var _player: Player = $World/Player as Player
@onready var _hud: HUD = $HUD as HUD

var _day_night_modulate: CanvasModulate

# §12.5 Boss 阶段切换视觉提示：屏幕震动
# 屏幕震动通过给 _world / _hud 一个临时 offset，震动时间结束后归零
var _screen_shake_time: float = 0.0
var _screen_shake_intensity: float = 0.0
var _screen_shake_duration: float = 0.5  # 默认 0.5 秒
# 缓存 Camera2D 用于震动（Player 持有相机）
var _player_camera: Camera2D = null
# 阶段切换时记录原始 offset，避免叠加丢失
var _camera_original_offset: Vector2 = Vector2.ZERO
var _camera_offset_applied: bool = false

func _ready() -> void:
	# §11.2 拦截窗口关闭请求，确保 _notification(WM_CLOSE_REQUEST) 能保存存档后再退出
	get_tree().auto_accept_quit = false
	_initialize_systems()
	_create_day_night_modulate()
	_wrap_hud_in_canvas_layer()
	EventBus.subscribe("building_placed", _on_building_changed)
	EventBus.subscribe("building_removed", _on_building_changed)
	EventBus.subscribe("building_interacted", _on_building_changed)
	EventBus.subscribe("drop_bag_created", _on_drop_bag_created)
	# §12.5 Boss 阶段切换：屏幕震动 + BGM 切换
	EventBus.subscribe("boss_stage_changed", _on_boss_stage_changed)
	# 从主菜单流程进入游戏：GameManager.current_character / current_world_meta 已设置
	_start_game_from_menu()

func _start_game_from_menu() -> void:
	## 从主菜单进入游戏：使用 GameManager 中的角色与世界元数据
	## 若 GameManager.current_save_data 非空（来自"加载存档"），
	## 则跳过世界生成，直接应用存档中的世界快照与玩家状态。
	# 确保节点引用有效
	if not _world:
		_world = get_node("World") as World
	if not _player:
		_player = get_node("World/Player") as Player

	# 从 GameManager 读取世界元数据，转换为世界生成配置
	var world_meta: Dictionary = GameManager.current_world_meta
	# world_size 在存档中是 [x, y] 数组，转回 Vector2
	var size_val: Variant = world_meta.get("world_size", Vector2(200, 200))
	var world_size: Vector2 = Vector2(200, 200)
	if size_val is Vector2:
		world_size = size_val as Vector2
	elif size_val is Array and (size_val as Array).size() >= 2:
		world_size = Vector2(int((size_val as Array)[0]), int((size_val as Array)[1]))
	var config: Dictionary = {
		"world_name": String(world_meta.get("world_name", "新世界")),
		"seed": int(world_meta.get("seed", 12345)),
		"world_size": world_size,
		"difficulty": int(world_meta.get("difficulty", 1)),
		"death_rule": String(world_meta.get("death_rule", "all")),
		"cycle_duration_seconds": float(world_meta.get("cycle_duration_seconds", 900.0)),
		"sunrise_time": String(world_meta.get("sunrise_time", "06:00")),
		"sunset_time": String(world_meta.get("sunset_time", "18:00")),
		"transition_duration": float(world_meta.get("transition_duration", 3600.0))
	}

	# 判定：是否从存档加载（current_save_data 由 GameManager.load_game 填充）
	var save_data: Dictionary = GameManager.current_save_data
	var is_loading: bool = not save_data.is_empty() and save_data.has("player") and save_data.has("world")

	var world_data: Dictionary
	if is_loading:
		# 加载模式：使用存档中的世界快照，跳过世界生成
		world_data = save_data["world"]
		print("[Main] 从存档加载：跳过世界生成（slot=%d）" % int(save_data.get("slot", 0)))
	else:
		# 新游戏模式：生成新世界
		var generator: WorldGenerator = get_node("WorldGenerator") as WorldGenerator
		world_data = generator.generate_world(config)
		# 生成地表对象
		_generate_surface_objects(world_data)
		# 清除出生点周围的对象，确保玩家不被卡住
		_clear_spawn_area(world_data)

	# 初始化世界和渲染器
	_world.init_from_data(world_data)
	# §5 玩家进度曲线：从存档恢复 progression 状态（新世界由 world_created 事件初始化为默认值）
	if is_loading and world_data.has("progression"):
		ProgressionManager.load_progression_snapshot(world_data["progression"])
	var renderer: WorldRenderer = WorldRenderer.new()
	renderer.name = "WorldRenderer"
	_world.add_child(renderer)
	renderer.owner = _world
	# 物件渲染器（YSort 容器，2.5D 深度排序）
	# Player/NPC/建筑/物件都挂到这里，Godot 按 Y 坐标自动排序
	var object_renderer: ObjectRenderer = ObjectRenderer.new()
	object_renderer.name = "ObjectRenderer"
	_world.add_child(object_renderer)
	object_renderer.owner = _world
	_world.object_layer = object_renderer
	# 把 Player 从 World reparent 到 ObjectRenderer，参与 Y 排序
	if _player.get_parent() == _world:
		_world.remove_child(_player)
		object_renderer.add_child(_player)
	# 地形改造光标（监听 edit_mode_changed，激活时跟随鼠标显示半透明预览）
	var TerrainCursorScript: Script = preload("res://World/TerrainCursor.gd")
	var terrain_cursor: Node2D = TerrainCursorScript.new() as Node2D
	terrain_cursor.name = "TerrainCursor"
	_world.add_child(terrain_cursor)
	terrain_cursor.owner = _world

	GameManager.create_world(config)

	# 初始化时间系统
	var time_sys: TimeSystem = get_node("TimeSystem") as TimeSystem
	time_sys.init_from_world_config(config)
	# §2.3.7 从存档恢复季节档案（新世界由 init_from_world_config 自动生成）
	if is_loading and world_data.has("season_archive"):
		time_sys.restore_season_archive(world_data["season_archive"])

	# 通知所有 MOD：世界已创建
	ModManager.notify_world_created(world_data)

	# 生成玩家位置（加载模式优先用存档中的位置）
	if is_loading:
		var player_data: Dictionary = save_data["player"]
		_player.apply_save_data(player_data)
		print("[Main] 已应用玩家存档：位置=%s HP=%d" % [str(_player.position), _player.current_health])
	else:
		var spawn_tile: Vector2 = world_data.get("spawn_point", Vector2(100, 100))
		_player.position = spawn_tile * 32.0 + Vector2(16, 16)

	# 应用角色外观（来自主菜单创建/选择的角色）
	var char_data: Dictionary = GameManager.current_character
	var char_name: String = char_data.get("name", "Player")
	_player.character_name = char_name
	# 应用角色初始属性（B2: 创建时随机生成，仅新游戏生效；存档加载用存档中的属性）
	var char_attrs: Dictionary = char_data.get("attributes", {})
	for attr_key in ["strength", "agility", "speed"]:
		if char_attrs.has(attr_key):
			_player.set(attr_key, int(char_attrs[attr_key]))
	# 应用角色先天（创建时选择了 1 项具体天赋/技能/物品/工具；天赋直接生效，技能入快捷栏/背包，物品/工具开局给予）
	# 存档条目: [{ "category": String, "id": String, "quantity": int, "seed": int, ... }]
	var char_skills_v: Variant = char_data.get("skills", [])
	var char_skills: Array = char_skills_v if char_skills_v is Array else []
	if not is_loading:
		for s in char_skills:
			if not (s is Dictionary):
				continue
			var innate: Dictionary = s as Dictionary
			var innate_id: String = String(innate.get("id", ""))
			var inbound_cat: String = String(innate.get("category", ""))
			# 旧存档无 category：按 skills→talents 顺序自动判定
			if inbound_cat == "":
				if DataRegistry.get_data("skills", innate_id) is Dictionary:
					inbound_cat = "skill"
				elif DataRegistry.get_data("talents", innate_id) is Dictionary:
					inbound_cat = "talent"
				elif DataRegistry.get_data("items", innate_id) is Dictionary:
					inbound_cat = "item"
				elif DataRegistry.get_data("tools", innate_id) is Dictionary:
					inbound_cat = "tool"
			match inbound_cat:
				"skill":
					_player.add_skill(innate)
				"talent":
					_player.learn_talent(innate)
				"tool":
					var tool_data: Variant = DataRegistry.get_data("tools", innate_id)
					if tool_data is Dictionary and not (tool_data as Dictionary).is_empty():
						_player.store_item(tool_data as Dictionary, int(innate.get("quantity", 1)))
				"item", _:
					_player._give_item(innate_id, int(innate.get("quantity", 1)))
	if not is_loading:
		# §5.2 玩家进度曲线：新世界创建时应用 HP 对数倍率
		# 存档加载时不应用（存档已包含 max_health）
		var hp_mult: float = ProgressionManager.get_player_hp_mult()
		_player.max_health = int(round(100.0 * hp_mult))
		_player.current_health = _player.max_health
	# 应用外观到 Player 的可视节点（SkeletonCharacter）
	var appearance: Dictionary = char_data.get("appearance", {})
	if not appearance.is_empty() and _player.has_method("_apply_character_appearance"):
		_player._apply_character_appearance(appearance)

	# 仅新游戏给玩家初始物品（加载模式保留存档中的物品）
	if not is_loading:
		_player._give_starter_items()

	# 设置相机限制，防止地图边缘移动到屏幕中间
	_setup_camera_limits(world_data)

	# 显示 HUD
	_hud.show()

	GameManager.start_playing()
	# 消费完毕，清空 current_save_data 避免重复应用
	GameManager.current_save_data = {}
	print("游戏已启动！角色: %s, 世界: %s%s" % [char_name, config["world_name"], " (从存档加载)" if is_loading else ""])
	print("WASD 移动，左键使用选中物品，右键放置方块/建筑，0-9数字键/滚轮切换槽位")

func _notification(what: int) -> void:
	## §11.2 退出存档：玩家直接关闭窗口时也保存到 slot 0
	# Godot 4 中 NOTIFICATION_WM_CLOSE_REQUEST 是 Node 的常量（不在 MainLoop 上）
	if what == Node.NOTIFICATION_WM_CLOSE_REQUEST:
		if GameManager.current_state == GameManager.GameState.PLAYING:
			print("[Main] 窗口关闭请求：保存到 slot 0")
			GameManager.save_game(SaveSystem.AUTO_SLOT)
		get_tree().quit()

func _initialize_systems() -> void:
	var systems: Array[Node] = [
		preload("res://Core/Systems/InventorySystem.gd").new(),
		preload("res://Core/Systems/BuildingSystem.gd").new(),
		preload("res://Core/Systems/CombatSystem.gd").new(),
		preload("res://Core/Systems/MapSystem.gd").new(),
		preload("res://Core/Systems/TimeSystem.gd").new(),
		preload("res://Core/Systems/LayerSystem.gd").new(),
		preload("res://Core/Systems/WorldGenerator.gd").new(),
		preload("res://Core/Systems/SpawnSystem.gd").new(),
		preload("res://Core/Physics/AABBPhysics.gd").new()
	]
	for sys in systems:
		sys.name = sys.get_script().resource_path.get_file().trim_suffix(".gd")
		add_child(sys)

func _create_day_night_modulate() -> void:
	_day_night_modulate = CanvasModulate.new()
	_day_night_modulate.name = "DayNightModulate"
	_day_night_modulate.color = Color(1.0, 1.0, 1.0, 1.0)
	add_child(_day_night_modulate)

func _wrap_hud_in_canvas_layer() -> void:
	## 将 HUD 放入 CanvasLayer，确保始终固定在屏幕上，不随地图移动
	var canvas_layer: CanvasLayer = CanvasLayer.new()
	canvas_layer.name = "HUDCanvasLayer"
	canvas_layer.layer = 100  # 高层级确保渲染在最前面
	add_child(canvas_layer)
	# 将 HUD 从 Main 直接子节点移到 CanvasLayer 下
	if _hud:
		remove_child(_hud)
		canvas_layer.add_child(_hud)

func _setup_camera_limits(world_data: Dictionary) -> void:
	## 设置相机边界，防止地图边缘进入屏幕中间
	var cam: Camera2D = _player.get_node_or_null("Camera2D") as Camera2D
	if not cam:
		return
	var world_size: Vector2 = world_data.get("size", Vector2(200, 200))
	var max_px: float = world_size.x * 32.0
	var max_py: float = world_size.y * 32.0
	cam.limit_left = 0
	cam.limit_top = 0
	cam.limit_right = int(max_px)
	cam.limit_bottom = int(max_py)

func _on_all_mods_loaded() -> void:
	# 兼容性保留：从主菜单进入时 MOD 应该已经加载完成
	print("主场景：所有MOD加载完成")

func _generate_surface_objects(world_data: Dictionary) -> void:
	## 在世界生成后，按地形类型和概率在 tiles 上放置对象
	## 对象 type 字段对应 AssetsPaths.OBJECT_ATLAS_POS 中的 key
	## WorldRenderer 通过 type 直接查询 atlas 位置渲染
	## 多格对象：主位置 = 对象占用区域的左下角 tile；其他被占用 tile 标记 occupied_by
	var tiles: Dictionary = world_data.get("tiles", {})
	var objects: Dictionary = {}
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = world_data.get("seed", 12345) + 9999

	# 先收集所有有效位置（按地形类型分组，便于按顺序生成多格对象）
	var grass_positions: Array = []
	var dirt_positions: Array = []
	var water_positions: Array = []
	for pos in tiles:
		var tile: Dictionary = tiles[pos]
		var ttype: String = String(tile.get("type", ""))
		match ttype:
			"grass":
				grass_positions.append(pos)
			"dirt":
				dirt_positions.append(pos)
			"water":
				water_positions.append(pos)

	# 草地对象生成
	for pos in grass_positions:
		if objects.has(pos):
			continue  # 已被多格对象占用
		var roll: float = rng.randf()
		if roll > 0.88:
			# 树木：70% 普通树（1×2），30% 苹果树（2×2，其中 50% 已结果）
			var tree_roll: float = rng.randf()
			var obj_type: String = ""
			if tree_roll < 0.7:
				obj_type = "tree"
			elif tree_roll < 0.85:
				obj_type = "apple_tree"
			else:
				obj_type = "apple_tree_fruit"
			if _try_place_multitile_object(objects, tiles, pos, obj_type):
				pass
		elif roll > 0.84:
			# 灌木：80% 树莓（其中 50% 已结果），20% 草丛变体
			var bush_roll: float = rng.randf()
			if bush_roll < 0.4:
				objects[pos] = {"type": "raspberry_bush"}
			elif bush_roll < 0.8:
				objects[pos] = {"type": "raspberry_bush_fruit"}
			else:
				objects[pos] = {"type": "grass_tuft_pair"}
		elif roll > 0.79:
			# 草丛：50% 单棵，50% 两棵
			if rng.randf() < 0.5:
				objects[pos] = {"type": "grass_tuft"}
			else:
				objects[pos] = {"type": "grass_tuft_pair"}
		elif roll > 0.76:
			# 蘑菇：60% 普通蘑菇，40% 毒蘑菇（单/双随机）
			var mush_roll: float = rng.randf()
			if mush_roll < 0.3:
				objects[pos] = {"type": "mushroom"}
			elif mush_roll < 0.6:
				objects[pos] = {"type": "mushroom_pair"}
			elif mush_roll < 0.8:
				objects[pos] = {"type": "poison_mushroom"}
			else:
				objects[pos] = {"type": "poison_mushroom_pair"}
		elif roll > 0.73:
			# 花：5 种花随机 + 向日葵（1×2）
			var flower_roll: float = rng.randf()
			if flower_roll < 0.25:
				objects[pos] = {"type": "flower_yellow_small"}
			elif flower_roll < 0.5:
				objects[pos] = {"type": "flower_yellow_large"}
			elif flower_roll < 0.7:
				objects[pos] = {"type": "flower_blue_large"}
			elif flower_roll < 0.9:
				objects[pos] = {"type": "flower_red_small"}
			else:
				_try_place_multitile_object(objects, tiles, pos, "sunflower")

	# 泥地对象生成
	for pos in dirt_positions:
		if objects.has(pos):
			continue
		var roll: float = rng.randf()
		if roll > 0.92:
			objects[pos] = {"type": "stone_large"}
		elif roll > 0.88:
			objects[pos] = {"type": "stone_small"}
		elif roll > 0.86:
			# 矿石（保留原 ore_* 类型，渲染由矿石专用逻辑处理）
			var ore_id: String = _pick_ore_type(rng)
			var ore_data = DataRegistry.get_data("ores", ore_id)
			if ore_data != null and ore_data is Dictionary:
				objects[pos] = {
					"type": "ore_" + ore_id,
					"ore_id": ore_id,
					"hp": int(ore_data.get("hp", 30))
				}
		elif roll > 0.84:
			# 倒木：60% 木材主干（1×1），40% 砍倒的树木（2×1）
			if rng.randf() < 0.6:
				objects[pos] = {"type": "chopped_log"}
			else:
				_try_place_multitile_object(objects, tiles, pos, "chopped_tree")

	# 水面对象生成
	for pos in water_positions:
		if objects.has(pos):
			continue
		var roll: float = rng.randf()
		if roll > 0.94:
			if rng.randf() < 0.6:
				objects[pos] = {"type": "water_lily_single"}
			else:
				objects[pos] = {"type": "water_lily_pair"}
		elif roll > 0.91:
			if rng.randf() < 0.7:
				objects[pos] = {"type": "water_stone_small"}
			else:
				objects[pos] = {"type": "water_stone_large"}

	world_data["objects"] = objects

func _try_place_multitile_object(objects: Dictionary, tiles: Dictionary, root_pos: Vector2, obj_type: String) -> bool:
	## 尝试在 root_pos（左下角）放置多格对象
	## 检查对象占用的所有 tile 是否都可用（地形匹配 + 未被占用）
	## 占用规则：
	##   - 主位置 = root_pos（左下角）
	##   - 占用区域：x ∈ [root_pos.x - (w-1), root_pos.x]，y ∈ [root_pos.y - (h-1), root_pos.y]
	##   - 所有占用 tile 必须存在且未被其他对象占用
	## 返回是否放置成功
	var size_val: Variant = AssetsPaths.OBJECT_ATLAS_SIZE.get(obj_type, null)
	var w: int = 1
	var h: int = 1
	if size_val != null:
		w = int((size_val as Vector2i).x)
		h = int((size_val as Vector2i).y)

	# 检查所有占用 tile 是否可用
	for i in range(w):
		for j in range(h):
			var tile_pos: Vector2 = Vector2(root_pos.x - (w - 1 - i), root_pos.y - (h - 1 - j))
			# 检查 tile 是否存在
			if not tiles.has(tile_pos):
				return false
			# 检查是否已被其他对象占用
			if objects.has(tile_pos):
				return false

	# 放置对象：在主位置存完整数据，其他占用 tile 存引用
	objects[root_pos] = {"type": obj_type}
	for i in range(w):
		for j in range(h):
			if i == w - 1 and j == h - 1:
				continue  # 主位置已存
			var tile_pos: Vector2 = Vector2(root_pos.x - (w - 1 - i), root_pos.y - (h - 1 - j))
			objects[tile_pos] = {"type": obj_type, "root": root_pos}
	return true

func _pick_ore_type(rng: RandomNumberGenerator) -> String:
	## 随机选择矿石类型
	var roll: float = rng.randf()
	if roll < 0.5:
		return "ore.coal"
	elif roll < 0.85:
		return "ore.iron"
	else:
		return "ore.adamantine"

func _clear_spawn_area(world_data: Dictionary) -> void:
	## 清除出生点周围 3x3 瓦片范围内的对象，确保玩家不会被卡住
	## 对多格对象：若命中引用 tile，则连同主位置一起清空
	var spawn: Vector2 = world_data.get("spawn_point", Vector2(100, 100))
	var objects: Dictionary = world_data.get("objects", {})
	# 第一遍：收集所有需要清空的主位置
	var roots_to_erase: Array = []
	for dx in range(-2, 3):  # 扩大范围到 5×5，确保多格对象的根部也被清空
		for dy in range(-2, 3):
			var pos: Vector2 = Vector2(spawn.x + dx, spawn.y + dy)
			if not objects.has(pos):
				continue
			var obj: Dictionary = objects[pos]
			if obj.has("root"):
				var root_pos: Vector2 = Vector2(obj["root"])
				if not roots_to_erase.has(root_pos):
					roots_to_erase.append(root_pos)
			else:
				roots_to_erase.append(pos)
	# 第二遍：清空每个主位置对应的所有占用 tile
	for root_pos in roots_to_erase:
		_erase_object_all_tiles(objects, root_pos)
	world_data["objects"] = objects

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
	for i in range(w):
		for j in range(h):
			var tile_pos: Vector2 = Vector2(root_pos.x - (w - 1 - i), root_pos.y - (h - 1 - j))
			objects.erase(tile_pos)

func _process(_delta: float) -> void:
	if GameManager.current_state != GameManager.GameState.PLAYING:
		return
	if not _day_night_modulate:
		return

	var time_sys: TimeSystem = get_node_or_null("TimeSystem") as TimeSystem
	if not time_sys:
		return

	_update_day_night(time_sys)
	_update_dirt_regeneration()
	_update_campfire_effects(_delta)
	_update_building_render()
	_update_drop_bag_pickup()
	# §12.5 Boss 阶段切换屏幕震动
	_update_screen_shake(_delta)
	# 通知所有 MOD：每帧更新
	ModManager.notify_tick(_delta)

# ============================================================
# §12.5 Boss 阶段切换视觉/音频提示
# ============================================================
func _on_boss_stage_changed(data: Variant) -> void:
	## Boss HP ≤ 50% 进入阶段 2 时触发：
	## - 屏幕震动 0.5 秒（强度 8 像素）
	## - BGM 切换到 Boss 战斗曲（如配置了 Boss 专属 BGM）
	## - 玩家 HUD 顶部弹出 Toast 提示"Boss 进入狂暴状态"
	if not (data is Dictionary):
		return
	var boss: Node = data.get("boss", null)
	var new_stage: int = int(data.get("new_stage", 0))
	var hp_ratio: float = float(data.get("hp_ratio", 1.0))
	if not is_instance_valid(boss):
		return
	# 阶段 2 切换才震动（暂只支持 2 阶段 Boss）
	if new_stage == 1:
		_trigger_screen_shake(8.0, 0.5)
		# 切换 Boss BGM（ AudioManager 接口：play_bgm(stream_id, fade_sec) ）
		# 当前无音频资源，仅打印日志
		var boss_name: String = boss.get("character_name")
		if boss_name.is_empty():
			boss_name = "Boss"
		print("[Main] Boss 阶段切换: %s → 阶段 %d (HP=%.0f%%)" % [boss_name, new_stage, hp_ratio * 100.0])
		AudioManager.play_sfx("boss_roar")  # 若 sfx 不存在则静默失败（AudioManager 内部判空）
		# HUD Toast 提示
		if _hud and _hud.has_method("show_toast"):
			_hud.show_toast("Boss 进入狂暴状态！")

func _trigger_screen_shake(intensity: float, duration: float) -> void:
	## 触发屏幕震动
	## 强度 = 像素偏移幅度；持续时间内衰减到 0
	_screen_shake_intensity = intensity
	_screen_shake_time = duration
	_screen_shake_duration = duration
	# 缓存 Player 的 Camera2D
	if _player_camera == null and is_instance_valid(_player):
		_player_camera = _player.get_node_or_null("Camera2D") as Camera2D
	if _player_camera != null and not _camera_offset_applied:
		_camera_original_offset = _player_camera.offset
		_camera_offset_applied = true

func _update_screen_shake(delta: float) -> void:
	## 每帧更新屏幕震动效果
	## 震动曲线：强度 × (剩余时间 / 总时长) 的指数衰减
	if _screen_shake_time <= 0.0:
		return
	_screen_shake_time -= delta
	if _screen_shake_time <= 0.0:
		# 震动结束：归零 Camera2D offset
		_screen_shake_time = 0.0
		_screen_shake_intensity = 0.0
		if _player_camera != null and _camera_offset_applied:
			_player_camera.offset = _camera_original_offset
			_camera_offset_applied = false
		return
	# 计算当前帧的随机偏移（衰减）
	var ratio: float = _screen_shake_time / _screen_shake_duration
	var current_intensity: float = _screen_shake_intensity * ratio
	var offset: Vector2 = Vector2(
		randf_range(-current_intensity, current_intensity),
		randf_range(-current_intensity, current_intensity)
	)
	if _player_camera != null:
		_player_camera.offset = _camera_original_offset + offset

func _update_day_night(time_sys: TimeSystem) -> void:
	## 数据驱动昼夜：基于游戏内小时判定阶段
	## 4 阶段：夜晚 / 黎明 / 白天 / 黄昏
	## 黎明和黄昏以 sunrise/sunset 为中心，左右各占 transition/2
	var hour: float = time_sys.get_game_hour()
	var sunrise: float = time_sys.sunrise_hour
	var sunset: float = time_sys.sunset_hour
	var transition_h: float = time_sys.get_transition_hours()
	# 过渡半宽（避免超过白天长度的一半）
	var half_trans: float = minf(transition_h * 0.5, (sunset - sunrise) * 0.5)

	# 夜晚色：纯黑，无光源处完全不可见（按像素乘法作用于所有 CanvasItem）
	# CanvasModulate 是乘法叠加：dark_color * tile_color = 暗淡后的颜色
	# (0.0, 0.0, 0.0) 让 tile 颜色变成 0，完全看不见；只有 PointLight2D 加亮区域可见
	var dark_color: Color = Color(0.0, 0.0, 0.0, 1.0)
	var light_color: Color = Color(1.0, 1.0, 1.0, 1.0)

	# 判定当前阶段并计算 CanvasModulate
	# 注：hour 范围 0~24，黎明在 sunrise 附近，黄昏在 sunset 附近
	var dawn_start: float = sunrise - half_trans
	var dawn_end: float = sunrise + half_trans
	var dusk_start: float = sunset - half_trans
	var dusk_end: float = sunset + half_trans

	if hour >= dawn_end and hour < dusk_start:
		# 白天：完全可见
		_day_night_modulate.color = light_color
	elif hour >= dusk_end or hour < dawn_start:
		# 夜晚：完全黑暗
		_day_night_modulate.color = dark_color
	elif hour >= dawn_start and hour < dawn_end:
		# 黎明：dark → light（sin 加速曲线，开始慢后加快）
		var t: float = (hour - dawn_start) / (dawn_end - dawn_start)
		var factor: float = sin(t * PI * 0.5)  # 0 → 1，平滑加速
		_day_night_modulate.color = dark_color.lerp(light_color, factor)
	else:
		# 黄昏：light → dark（sin 减速曲线）
		var t: float = (hour - dusk_start) / (dusk_end - dusk_start)
		var factor: float = sin(t * PI * 0.5)
		_day_night_modulate.color = light_color.lerp(dark_color, factor)

	# 叠加天气颜色效果
	_day_night_modulate.color = _apply_weather_color(_day_night_modulate.color, time_sys)
	# §2.5.2 温度模式屏幕色调（暖色/冷色/红色/蓝色偏移）
	_day_night_modulate.color = _apply_temperature_tint(_day_night_modulate.color, time_sys)

	# 计算当前暗度（0=最亮，1=最暗），用于控制光源开关
	var modulate_color: Color = _day_night_modulate.color
	var darkness: float = 1.0 - (modulate_color.r + modulate_color.g + modulate_color.b) / 3.0

	# 光源开关：暗度 > 0.3 时启用光源（覆盖夜晚 + 黎明后半段 + 黄昏后半段）
	var lights_on: bool = darkness > 0.3
	var lights: Array = get_tree().get_nodes_in_group("light_sources")
	for node in lights:
		if node is PointLight2D:
			node.enabled = lights_on

	# CanvasModulate 已作用于所有 CanvasItem（tile + 物件 + 建筑），实现完全黑暗
	# WorldRenderer overlay alpha=0，避免干扰 CanvasModulate 的纯净黑暗
	var renderer: WorldRenderer = _world.get_node_or_null("WorldRenderer") as WorldRenderer
	if renderer:
		renderer.day_night_color = Color(0.0, 0.0, 0.0, 0.0)

func _update_dirt_regeneration() -> void:
	## 泥土再生：经过足够时间 + 附近有水源 → 恢复为 reverts_to 指定的地形
	## 再生目标地形从 terrain JSON 的 reverts_to 字段读取（数据驱动）
	## 不再硬编码 "dirt" → "grass" 的转换关系
	## §11.6 性能优化：每 5 秒检查一次，不是每帧遍历所有 dirt_tiles
	## （每帧遍历 N 个 dirt × 49 次 get_tile 邻居查询会导致严重卡顿）
	if not _world:
		return
	var world_data: Dictionary = _world.world_data
	var dirt_tiles: Dictionary = world_data.get("dirt_tiles", {})
	if dirt_tiles.is_empty():
		return

	# 累积计时器，5 秒检查一次再生
	_dirt_regen_timer += get_process_delta_time()
	if _dirt_regen_timer < 5.0:
		return
	_dirt_regen_timer = 0.0

	var now: float = Time.get_ticks_msec() / 1000.0
	# §2.5.2 植物生长倍率：高温 1.2×（再生时间 ÷ 1.2，更快）、寒冷 0.7×（再生时间 ÷ 0.7，更慢）
	# 烈火地狱/冰河时代：倍率 0，完全不生长
	var time_sys_ts: TimeSystem = get_node_or_null("TimeSystem") as TimeSystem
	var plant_mult: float = 1.0
	if time_sys_ts != null:
		plant_mult = time_sys_ts.get_plant_growth_mult()
	if plant_mult <= 0.0:
		return  # 烈火地狱/冰河时代：植物完全不生长
	var regen_time: float = 30.0 / plant_mult  # 高温模式 25 秒，寒冷模式 ~43 秒
	var to_regen: Array[Vector2] = []

	for pos in dirt_tiles:
		var dirt_time: float = float(dirt_tiles[pos])
		if now - dirt_time < regen_time:
			continue
		# 检查附近3格内是否有水源
		if _has_water_nearby(pos, 3):
			to_regen.append(pos)

	for pos in to_regen:
		# 检查该位置当前地形，按 reverts_to 字段决定再生目标
		var tile: Dictionary = _world.get_tile(pos)
		var current_type: String = String(tile.get("type", ""))
		var revert_to: String = DataRegistry.get_terrain_reverts_to(current_type)
		if not revert_to.is_empty():
			_world.set_tile(pos, {"type": revert_to, "layer": 0})
		dirt_tiles.erase(pos)

	if not to_regen.is_empty():
		world_data["dirt_tiles"] = dirt_tiles

func _has_water_nearby(pos: Vector2, radius: int) -> bool:
	## 检查附近是否有水瓦片
	if not _world:
		return false
	for dx in range(-radius, radius + 1):
		for dy in range(-radius, radius + 1):
			if abs(dx) + abs(dy) > radius:
				continue
			var check_pos: Vector2 = Vector2(pos.x + dx, pos.y + dy)
			var tile: Dictionary = _world.get_tile(check_pos)
			if tile.get("type") == "water":
				return true
	return false

# ============================================================
# Building System Integration
# ============================================================
var _campfire_heal_timer: float = 0.0
## §11.6 泥土再生检查计时器（每 5 秒检查一次，避免每帧遍历 dirt_tiles）
var _dirt_regen_timer: float = 0.0
var _building_render_nodes: Dictionary = {}  # { Vector2: ColorRect/Node2D }
var _building_light_nodes: Dictionary = {}  # { Vector2: PointLight2D }
var _light_texture: GradientTexture2D  # 共享光源纹理（PointLight2D 用）

# Drop bags
var _drop_bags: Dictionary = {}  # { Vector2: { "items": Array, "expire_time": float } }
var _drop_bag_nodes: Dictionary = {}  # { Vector2: ColorRect }

func _update_campfire_effects(delta: float) -> void:
	## 篝火回血效果 + §2.5.2 火势蔓延倍率
	## 火势蔓延倍率影响篝火有效作用范围（高温 +50%、烈火地狱 +100%、寒冷 -50%、冰河时代 0% 火无法燃烧）
	if not _player:
		return
	var building_sys: BuildingSystem = get_node_or_null("BuildingSystem") as BuildingSystem
	if not building_sys:
		return

	# §2.5.2 火势蔓延倍率
	var time_sys_cf: TimeSystem = get_node_or_null("TimeSystem") as TimeSystem
	var fire_mult: float = 1.0
	if time_sys_cf != null:
		fire_mult = time_sys_cf.get_fire_spread_mult()
	# 冰河时代：火无法燃烧 → 跳过篝火效果
	if fire_mult <= 0.0:
		_campfire_heal_timer = 0.0
		return

	var campfires: Array[Vector2] = building_sys.get_all_campfires()
	# 范围 3 tile × fire_mult（火势蔓延更广）
	var campfire_range: float = 3.0 * 32.0 * fire_mult
	var near_campfire: bool = false
	for campfire_pos in campfires:
		var campfire_center: Vector2 = campfire_pos * 32.0 + Vector2(16, 16)
		if _player.position.distance_to(campfire_center) <= campfire_range:
			near_campfire = true
			_campfire_heal_timer += delta
			# 高温模式火更旺 → 回血频率 ×1.5；寒冷模式 ×0.7（用 fire_mult 模拟）
			var heal_interval: float = 2.0 / fire_mult
			if _campfire_heal_timer >= heal_interval:
				_campfire_heal_timer = 0.0
				if _player.current_health < _player.max_health:
					_player.heal(1)
			break
	if not near_campfire:
		_campfire_heal_timer = 0.0

var _building_render_dirty: bool = false
func _on_building_changed(_data = null) -> void:
	_building_render_dirty = true

func _update_building_render() -> void:
	## 渲染已放置的建筑（仅在建筑变化时重建）
	if not _building_render_dirty:
		return
	_building_render_dirty = false

	var building_sys: BuildingSystem = get_node_or_null("BuildingSystem") as BuildingSystem
	if not building_sys:
		return
	if not _world:
		return
	# 建筑挂到 object_layer（YSort 容器），与物件/玩家统一深度排序
	var object_layer: Node2D = _world.object_layer
	if not object_layer:
		# 兜底：挂到 WorldRenderer（不参与 Y-sort，但至少能显示）
		object_layer = _world.get_node_or_null("WorldRenderer") as Node2D
	if not object_layer:
		return

	# 清除旧渲染节点
	for node in _building_render_nodes.values():
		node.queue_free()
	_building_render_nodes.clear()
	# 清除旧建筑光源
	for node in _building_light_nodes.values():
		node.queue_free()
	_building_light_nodes.clear()

	var buildings: Array = building_sys.get_all_buildings()
	for b in buildings:
		var pos: Vector2 = b.get("position", Vector2.ZERO)
		var building: Dictionary = b.get("building", {})
		var building_id: String = building.get("id", "")
		# position = 建筑底部中心（Y-sort 按此 y 排序）
		var bottom_pos: Vector2 = pos * 32.0 + Vector2(16, 32)

		# 优先使用贴图，缺失时回退到 ColorRect
		# 动态计算缩放比例，保证显示尺寸固定为 32x32（与源图分辨率解耦）
		const BUILDING_DISPLAY_SIZE: int = 32
		var building_tex: Texture2D = AssetsPaths.get_building_texture(building_id)
		if building_tex != null:
			var sprite: Sprite2D = Sprite2D.new()
			sprite.texture = building_tex
			sprite.position = bottom_pos
			sprite.centered = false
			# 按源图实际尺寸计算缩放，保证显示尺寸固定
			var src_w: float = float(building_tex.get_width())
			var src_h: float = float(building_tex.get_height())
			if src_w > 0.0 and src_h > 0.0:
				sprite.scale = Vector2(BUILDING_DISPLAY_SIZE / src_w, BUILDING_DISPLAY_SIZE / src_h)
			# offset 让纹理左下角对齐到 position（源像素，会被 scale 放大）
			# 纹理左上角默认在 position，要让左下角在 position：offset = (-src_w/2, -src_h)
			sprite.offset = Vector2(-src_w / 2.0, -src_h)
			object_layer.add_child(sprite)
			_building_render_nodes[pos] = sprite
		else:
			# 无贴图：用 Node2D 容器包裹 ColorRect，让 Y-sort 按 bottom_pos.y 排序
			var container: Node2D = Node2D.new()
			container.position = bottom_pos
			var rect: ColorRect = ColorRect.new()
			rect.size = Vector2(28, 28)
			rect.position = Vector2(-14, -28)  # 左上角相对底部中心
			rect.color = _get_building_color(building_id, building)
			rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
			container.add_child(rect)
			object_layer.add_child(container)
			_building_render_nodes[pos] = container

		# 数据驱动光源：建筑有 light_radius>0 时添加 PointLight2D
		# 光源作为独立节点直接挂到 object_layer，避免被建筑节点的 scale 影响
		# 颜色接近白色稍暖，能量适中，避免加亮后过曝
		var light_radius_val: Variant = building.get("light_radius", 0)
		var light_radius: int = int(light_radius_val) if light_radius_val != null else 0
		if light_radius > 0:
			var light := PointLight2D.new()
			light.name = "BuildingLight_%d_%d" % [int(pos.x), int(pos.y)]
			light.position = bottom_pos
			light.enabled = false  # 由昼夜循环统一开关
			light.color = Color(1.0, 0.90, 0.70, 0.95)  # 接近白色，稍暖模拟火光
			light.energy = 1.1  # 适中能量
			light.texture = _get_light_texture()
			light.texture_scale = float(light_radius) * 32.0 / 64.0
			light.z_index = 10
			light.add_to_group("light_sources")
			object_layer.add_child(light)
			_building_light_nodes[pos] = light

		# 门状态显示（仅当回退到 ColorRect 时显示）
		if building_id == "building.door" and building_tex == null and _building_render_nodes.has(pos):
			var door_node = _building_render_nodes[pos]
			if door_node is Node2D:
				var door_rect: ColorRect = door_node.get_child(0) as ColorRect if door_node.get_child_count() > 0 else null
				if door_rect:
					var is_open: bool = building.get("door_open", false)
					if is_open:
						door_rect.color = Color(0.3, 0.7, 0.3, 0.7)
					else:
						door_rect.color = Color(0.6, 0.3, 0.1, 0.9)

func _get_light_texture() -> GradientTexture2D:
	## 共享光源纹理（径向渐变白色→透明），供所有 PointLight2D 使用
	# 首次调用时创建，之后复用，避免为每个光源单独生成纹理
	if _light_texture != null:
		return _light_texture
	_light_texture = GradientTexture2D.new()
	_light_texture.fill = GradientTexture2D.FILL_RADIAL
	_light_texture.fill_from = Vector2(0.5, 0.5)
	_light_texture.fill_to = Vector2(1.0, 0.5)
	_light_texture.width = 128
	_light_texture.height = 128
	var grad := Gradient.new()
	grad.set_color(0, Color(1, 1, 1, 1))
	grad.remove_point(1)
	grad.add_point(0.6, Color(1, 1, 1, 0.6))
	grad.add_point(1.0, Color(1, 1, 1, 0))
	_light_texture.gradient = grad
	return _light_texture

func _get_building_color(building_id: String, building: Dictionary) -> Color:
	## 根据建筑类型返回颜色
	match building_id:
		"building.spawn_point": return Color(0.3, 0.8, 0.8, 0.9)
		"building.wall": return Color(0.5, 0.4, 0.3, 0.9)
		"building.floor": return Color(0.6, 0.5, 0.4, 0.7)
		"building.door": return Color(0.6, 0.3, 0.1, 0.9)
		"building.chest": return Color(0.7, 0.5, 0.2, 0.9)
		"building.campfire": return Color(1.0, 0.5, 0.1, 0.9)
		"building.workbench": return Color(0.5, 0.4, 0.3, 0.9)
		_: return Color(0.5, 0.5, 0.5, 0.9)

func _apply_weather_color(base_color: Color, time_sys: TimeSystem) -> Color:
	## 根据当前天气叠加颜色效果
	## 重要：保留黑暗程度，仅在非纯黑时叠加天气色调
	## 这样夜晚 CanvasModulate=(0,0,0) 时不会被天气提亮，确保无光源处完全不可见
	var weather_name: String = time_sys.get_weather_name()
	# 夜晚（base_color 接近黑）时不叠加天气提亮，避免破坏全黑
	var base_brightness: float = (base_color.r + base_color.g + base_color.b) / 3.0
	if base_brightness < 0.05:
		return base_color  # 保持纯黑，不被天气提亮
	var result: Color = base_color
	match weather_name:
		"rain":
			result = result.lerp(Color(0.5, 0.55, 0.7, 1.0), 0.4)
		"storm":
			result = result.lerp(Color(0.3, 0.35, 0.45, 1.0), 0.6)
		"snow":
			result = result.lerp(Color(0.8, 0.85, 0.9, 1.0), 0.5)
		"fog":
			result = result.lerp(Color(0.7, 0.75, 0.8, 1.0), 0.5)
		"cloudy":
			result = result.lerp(Color(0.65, 0.7, 0.75, 1.0), 0.3)
	return result

func _apply_temperature_tint(base_color: Color, time_sys: TimeSystem) -> Color:
	## §2.5.2 温度模式屏幕色调偏移
	## 正常=无偏色，高温=暖色，烈火地狱=红橙色，寒冷=冷色，冰河时代=蓝白色
	## 同样保护夜晚纯黑（base_brightness < 0.05 时不叠加）
	var base_brightness: float = (base_color.r + base_color.g + base_color.b) / 3.0
	if base_brightness < 0.05:
		return base_color
	var tint: Dictionary = time_sys.get_screen_tint()
	var target_color: Color = tint.get("color", Color(1.0, 1.0, 1.0, 1.0))
	var intensity: float = float(tint.get("intensity", 0.0))
	if intensity <= 0.0:
		return base_color
	return base_color.lerp(target_color, intensity)

# ============================================================
# Drop Bag System
# ============================================================
func _on_drop_bag_created(data: Variant) -> void:
	## 创建掉落物包
	if data is Dictionary:
		var pos: Vector2 = data.get("position", Vector2.ZERO)
		var items: Array = data.get("items", [])
		if _drop_bags.has(pos):
			# 合并到已有掉落物
			_drop_bags[pos]["items"].append_array(items)
		else:
			_drop_bags[pos] = {
				"items": items,
				"expire_time": Time.get_unix_time_from_system() + 300.0  # 5分钟后消失
			}
		# 创建/更新渲染节点
		_update_drop_bag_render(pos)

func _update_drop_bag_render(pos: Vector2) -> void:
	## 渲染掉落物（挂到 object_layer 参与深度排序）
	if not _world:
		return
	var object_layer: Node2D = _world.object_layer
	if not object_layer:
		object_layer = _world.get_node_or_null("WorldRenderer") as Node2D
	if not object_layer:
		return

	# 如果已有渲染节点，更新即可
	if _drop_bag_nodes.has(pos):
		return

	# 用 Node2D 容器包裹 ColorRect，让 Y-sort 按 tile 底部排序
	var bottom_pos: Vector2 = pos * 32.0 + Vector2(16, 32)
	var container: Node2D = Node2D.new()
	container.position = bottom_pos
	var rect: ColorRect = ColorRect.new()
	rect.size = Vector2(12, 12)
	rect.position = Vector2(-6, -12)  # 左上角相对底部中心
	rect.color = Color(1.0, 0.85, 0.0, 0.9)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	container.add_child(rect)
	object_layer.add_child(container)
	_drop_bag_nodes[pos] = container

func _update_drop_bag_pickup() -> void:
	## 检测玩家是否踩到掉落物
	if not _player:
		return
	var player_tile: Vector2 = (_player.position / 32.0).floor()
	var to_remove: Array[Vector2] = []
	var now: float = Time.get_unix_time_from_system()

	for pos in _drop_bags:
		# 过期清理
		if now > _drop_bags[pos].get("expire_time", now + 300):
			to_remove.append(pos)
			continue
		# 拾取检测
		if pos == player_tile:
			var items: Array = _drop_bags[pos].get("items", [])
			for item in items:
				if item is Dictionary:
					_player.add_item(item, item.get("quantity", 1))
			to_remove.append(pos)

	# 清理
	for pos in to_remove:
		_drop_bags.erase(pos)
		if _drop_bag_nodes.has(pos):
			_drop_bag_nodes[pos].queue_free()
			_drop_bag_nodes.erase(pos)