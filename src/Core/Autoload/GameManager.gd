extends Node
## 游戏全局管理器
## 管理游戏状态、场景切换、角色/世界选择、存档等
## 实现策划案 §8.1.1 单人游戏流程链

# ============================================================
# Signals
# ============================================================
signal game_state_changed(old_state: String, new_state: String)
signal world_created(world_data: Dictionary)
signal world_loaded(save_data: Dictionary)
signal enter_game_requested(character: Dictionary, world_meta: Dictionary)

# ============================================================
# Enums
# ============================================================
enum GameState {
	MAIN_MENU,
	CHARACTER_SELECT,
	CHARACTER_CREATE,
	WORLD_SELECT,
	WORLD_CREATE,
	CREATING_WORLD,
	LOADING,
	PLAYING,
	PAUSED,
	GAME_OVER
}

# ============================================================
# State
# ============================================================
var current_state: int = GameState.MAIN_MENU
var world_data: Dictionary = {}
var player_data: Dictionary = {}
var game_time: float = 0.0
## 时间流速倍率（默认 1.0；演示/调试可加速，亦为 MOD 注入点）
var game_time_scale: float = 1.0
var is_paused: bool = false

# 当前选中的角色与世界（§8.1.1 流程链）
var current_character: Dictionary = {}      # 角色存档 { char_id, name, appearance, ... }
var current_world_meta: Dictionary = {}     # 世界元数据 { world_id, world_name, ... }

# ============================================================
# Public API - State Management
# ============================================================
func change_state(new_state: int) -> void:
	var old := current_state
	current_state = new_state
	game_state_changed.emit(_state_name(old), _state_name(new_state))
	EventBus.emit("game_state_changed", {"old": old, "new": new_state})

func _state_name(state: int) -> String:
	match state:
		GameState.MAIN_MENU: return "main_menu"
		GameState.CHARACTER_SELECT: return "character_select"
		GameState.CHARACTER_CREATE: return "character_create"
		GameState.WORLD_SELECT: return "world_select"
		GameState.WORLD_CREATE: return "world_create"
		GameState.CREATING_WORLD: return "creating_world"
		GameState.LOADING: return "loading"
		GameState.PLAYING: return "playing"
		GameState.PAUSED: return "paused"
		GameState.GAME_OVER: return "game_over"
	return "unknown"

# ============================================================
# Public API - Character Selection (§8.3.1)
# ============================================================
func select_character(char_data: Dictionary) -> void:
	## 玩家在角色选择界面选中一个角色
	current_character = char_data.duplicate(true)
	EventBus.emit("character_selected", current_character)

func create_new_character(appearance: Dictionary, name: String, attributes: Dictionary = {}, skills: Array = [], basic_talents: Variant = null) -> Dictionary:
	## 玩家在角色创建界面确认创建新角色
	## 返回新角色数据
	## attributes: { "strength": int, "agility": int, "speed": int }（B2 创建时随机生成）
	## skills: [{ "category": String, "id": String, "quantity": int, "seed": int, ... }]（先天：创建时选择的具体天赋/技能/物品/工具）
	## basic_talents: { "run"/"swim"/"climb": { "speed_mult": float, "stamina_mult": float } }（基础天赋，随机生成；null 时自动生成）
	var basic_data: Dictionary = (basic_talents as Dictionary).duplicate(true) if basic_talents is Dictionary else BasicTalents.roll_all()
	var attr_copy: Dictionary = attributes.duplicate(true)
	if not attr_copy.has("backpack"):
		## 背包属性：角色创建时独立随机 30~60（范围来自 status_attrs attr.backpack）
		var bp_cfg = DataRegistry.get_data("status_attrs", "attr.backpack")
		var bp_lo: int = 30
		var bp_hi: int = 60
		if bp_cfg is Dictionary and not (bp_cfg as Dictionary).is_empty():
			bp_lo = int((bp_cfg as Dictionary).get("min_value", 30))
			bp_hi = int((bp_cfg as Dictionary).get("max_value", 60))
		attr_copy["backpack"] = randi_range(bp_lo, bp_hi)
	var char_data: Dictionary = {
		"char_id": SaveSystem.generate_char_id(),
		"name": name,
		"created_at": Time.get_unix_time_from_system(),
		"appearance": appearance,
		"attributes": attr_copy,
		"skills": skills.duplicate(true),
		"basic_talents": basic_data,
		"last_played_world": "",
		"play_time": 0
	}
	if SaveSystem.save_character(char_data):
		current_character = char_data.duplicate(true)
		EventBus.emit("character_created", current_character)
	return char_data

# ============================================================
# Public API - World Selection (§8.4.1)
# ============================================================
func select_world(world_meta: Dictionary) -> void:
	## 玩家在世界选择界面选中一个世界
	current_world_meta = world_meta.duplicate(true)
	EventBus.emit("world_selected", current_world_meta)

func _sanitize_terrain_types(types_v: Variant) -> Array:
	var out: Array = []
	if types_v is Array:
		for t in (types_v as Array):
			var tid: String = str(t)
			if not tid.is_empty() and not out.has(tid):
				out.append(tid)
	return out


func create_new_world(config: Dictionary) -> Dictionary:
	## 玩家在世界创建界面确认创建新世界
	## config: { world_name, world_size, seed, difficulty, temperature_mode, death_rule,
	##           cycle_duration_seconds, sunrise_time, sunset_time, transition_duration }
	## 返回新世界元数据
	var world_id: String = SaveSystem.generate_world_id()
	var seed_value: int = int(config.get("seed", 0))
	if seed_value == 0:
		# 将字符串种子哈希为整数，或随机生成
		var seed_str: String = str(config.get("seed_str", ""))
		if seed_str.is_empty():
			seed_value = int(Time.get_unix_time_from_system()) % 1000000
		else:
			seed_value = seed_str.hash()
	# world_size 存为 [x, y] 数组，避免 JSON 序列化 Vector2 为字符串
	var size_val: Variant = config.get("world_size", Vector2(1024, 1024))
	var size_array: Array = []
	if size_val is Vector2:
		size_array = [int((size_val as Vector2).x), int((size_val as Vector2).y)]
	elif size_val is Array:
		size_array = (size_val as Array).duplicate()
	else:
		size_array = [1024, 1024]
	# 昼夜配置：循环总时长（现实秒）/ 日出时间（游戏内 HH:MM）/ 日落时间 / 过渡时长（游戏内秒）
	# 旧字段 day_duration/night_duration 不再使用，但 is_daytime() 等历史 API 在旧存档读取时仍回退到默认值
	var world_meta: Dictionary = {
		"world_id": world_id,
		"world_name": String(config.get("world_name", I18nManager.t("ui.world_create.default_name"))),
		"seed": seed_value,
		"world_size": size_array,
		"difficulty": int(config.get("difficulty", 1)),
		"temperature_mode": String(config.get("temperature_mode", "normal")),
		"death_rule": String(config.get("death_rule", "all")),
		"terrain_types": _sanitize_terrain_types(config.get("terrain_types", [])),
		"creative_mode": bool(config.get("creative_mode", false)),
		"cycle_duration_seconds": float(config.get("cycle_duration_seconds", 900.0)),
		"sunrise_time": String(config.get("sunrise_time", "06:00")),
		"sunset_time": String(config.get("sunset_time", "18:00")),
		"transition_duration": float(config.get("transition_duration", 3600.0)),
		"created_at": Time.get_unix_time_from_system(),
		"last_played_at": 0,
		"game_day": 1,
		"play_time": 0.0,
		"initial_surface_population": true,
		"region_content": true
	}
	SaveSystem.save_world_meta(world_id, world_meta)
	# 保存当前启用的 MOD 列表
	var mods: Array = ModManager.get_loaded_mods()
	SaveSystem.save_world_mods(world_id, mods)
	current_world_meta = world_meta.duplicate(true)
	EventBus.emit("world_meta_created", current_world_meta)
	return world_meta

# ============================================================
# Public API - Enter Game (§8.1.1 步骤 3)
# ============================================================
func enter_game(character: Dictionary, world_meta: Dictionary) -> void:
	## 角色与世界都选定后，进入游戏
	## 触发 Main.tscn 加载并启动游戏
	current_character = character.duplicate(true)
	current_world_meta = world_meta.duplicate(true)
	# 更新角色 last_played_world（用于加载存档时反查关联角色）
	current_character["last_played_world"] = world_meta.get("world_id", "")
	SaveSystem.save_character(current_character)
	# 发出请求，由场景管理器切换到 Main.tscn
	enter_game_requested.emit(current_character, current_world_meta)
	EventBus.emit("enter_game", {
		"character": current_character,
		"world": current_world_meta
	})

func return_to_main_menu() -> void:
	## 退出游戏世界，返回主菜单
	current_character = {}
	current_world_meta = {}
	world_data = {}
	player_data = {}
	game_time = 0.0
	change_state(GameState.MAIN_MENU)
	SceneSwitcher.change_scene_to_file("res://Scenes/MainMenu.tscn")

# ============================================================
# Public API - World (in-game)
# ============================================================
func create_world(config: Dictionary) -> void:
	## 进入游戏后由 Main.gd 调用，初始化世界数据
	## config: { world_name, seed, world_size, difficulty, death_rule, day_duration, night_duration }
	change_state(GameState.CREATING_WORLD)
	world_data = config.duplicate(true)
	world_data["created_at"] = Time.get_unix_time_from_system()
	world_created.emit(world_data)
	EventBus.emit("world_created", world_data)

func start_playing() -> void:
	change_state(GameState.PLAYING)

func pause_game() -> void:
	if current_state == GameState.PLAYING:
		is_paused = true
		change_state(GameState.PAUSED)

func resume_game() -> void:
	if current_state == GameState.PAUSED:
		is_paused = false
		change_state(GameState.PLAYING)

func game_over(reason: String = "") -> void:
	change_state(GameState.GAME_OVER)
	EventBus.emit("player_died", {"reason": reason})

# ============================================================
# Public API - Time
# ============================================================
func get_game_time() -> float:
	return game_time

## 一天对应的现实秒数（cycle_duration_seconds）
func get_cycle_duration_seconds() -> float:
	# 优先读新字段；旧存档回退到 day_duration + night_duration
	var cycle: float = float(world_data.get("cycle_duration_seconds", 0.0))
	if cycle <= 0.0:
		var day_dur: float = float(world_data.get("day_duration", 600.0))
		var night_dur: float = float(world_data.get("night_duration", 300.0))
		cycle = day_dur + night_dur
	return cycle

## 当前游戏内小时（0.0 ~ 24.0）
## game_time=0 对应游戏内 sunrise_time，确保玩家进入世界时为日出时刻
func get_game_hour() -> float:
	var cycle: float = get_cycle_duration_seconds()
	if cycle <= 0.0:
		return 6.0  # 兜底
	# 1 现实秒 = (24 / cycle) 游戏内小时
	var hours_per_second: float = 24.0 / cycle
	# 玩家进入时（game_time=0）对应 sunrise_time，所以加 sunrise_hour 作为偏移
	var sunrise_hour: float = parse_time_string(String(world_data.get("sunrise_time", "06:00")))
	var game_hour: float = fmod(game_time * hours_per_second + sunrise_hour, 24.0)
	if game_hour < 0.0:
		game_hour += 24.0
	return game_hour

## 解析 "HH:MM" 为小时浮点数
static func parse_time_string(time_str: String) -> float:
	var parts: PackedStringArray = time_str.split(":")
	if parts.size() < 2:
		return 6.0
	var h: int = int(parts[0])
	var m: int = int(parts[1])
	return float(h) + float(m) / 60.0

func get_game_day() -> int:
	var cycle: float = get_cycle_duration_seconds()
	if cycle <= 0.0:
		return 1
	return int(game_time / cycle) + 1

## 当前是否为白天（仅判定昼夜阶段，不含过渡）
## 用游戏内小时判定：sunrise <= hour < sunset 为白天
func is_creative() -> bool:
	## 创造模式（§12.4）：无限资源 / 无伤害 / 飞行 / 瞬移；成就与统计在该模式下禁用
	return current_world_meta is Dictionary and bool((current_world_meta as Dictionary).get("creative_mode", false))


func is_daytime() -> bool:
	var game_hour: float = get_game_hour()
	var sunrise_hour: float = parse_time_string(String(world_data.get("sunrise_time", "06:00")))
	var sunset_hour: float = parse_time_string(String(world_data.get("sunset_time", "18:00")))
	return game_hour >= sunrise_hour and game_hour < sunset_hour

# ============================================================
# Public API - Save/Load (§11.2 存档系统)
# ============================================================
## 泰拉瑞亚式存档：世界态由 Main3D 自动保存，人物随身进度写回角色存档，
## 不再提供独立槽位存/读档入口（主菜单"加载存档"已移除）。

func _find_player() -> Node:
	## 通过 group 查找 Player 节点（reparent 后路径不固定）
	var tree: SceneTree = get_tree()
	if tree:
		return tree.get_first_node_in_group("player")
	return null

# ============================================================
# Lifecycle
# ============================================================
func _ready() -> void:
	## 自动保存由 Main3D 负责（60 秒定时 + 返回主菜单前），此处不再挂钩槽位存档
	pass

# ============================================================
# Process
# ============================================================
func _process(delta: float) -> void:
	if current_state == GameState.PLAYING and not is_paused:
		game_time += delta * game_time_scale