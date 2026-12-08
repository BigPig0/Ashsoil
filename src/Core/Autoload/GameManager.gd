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
signal auto_save_completed(slot: int, success: bool)  # 自动存档完成（含失败）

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

func create_new_character(appearance: Dictionary, name: String, attributes: Dictionary = {}, skills: Array = []) -> Dictionary:
	## 玩家在角色创建界面确认创建新角色
	## 返回新角色数据
	## attributes: { "strength": int, "agility": int, "speed": int }（B2 创建时随机生成）
	## skills: [{ "category": String, "id": String, "quantity": int, "seed": int, ... }]（先天：创建时选择的具体天赋/技能/物品/工具）
	var char_data: Dictionary = {
		"char_id": SaveSystem.generate_char_id(),
		"name": name,
		"created_at": Time.get_unix_time_from_system(),
		"appearance": appearance,
		"attributes": attributes.duplicate(true),
		"skills": skills.duplicate(true),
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
		"creative_mode": bool(config.get("creative_mode", false)),
		"cycle_duration_seconds": float(config.get("cycle_duration_seconds", 900.0)),
		"sunrise_time": String(config.get("sunrise_time", "06:00")),
		"sunset_time": String(config.get("sunset_time", "18:00")),
		"transition_duration": float(config.get("transition_duration", 3600.0)),
		"created_at": Time.get_unix_time_from_system(),
		"last_played_at": 0,
		"game_day": 1,
		"play_time": 0.0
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
func save_game(slot: int = 0) -> bool:
	## 保存当前游戏进度到指定槽位
	## §11.2 存档策略：slot 0=自动存档，slot 1~5=手动存档
	## 1. 收集玩家运行时数据 → slot_{n}/player.dat
	## 2. 收集世界运行时数据 → slot_{n}/world.dat
	## 3. 写入槽位元信息 → slot_{n}/slot_meta.json
	## 4. 更新世界元数据（last_played_at / play_time / game_day）→ meta.json
	## 返回是否全部成功
	var world_id: String = String(current_world_meta.get("world_id", ""))
	if world_id.is_empty():
		push_error("GameManager.save_game: 当前无活跃世界")
		return false
	if slot < 0 or slot >= SaveSystem.MAX_SLOTS:
		push_error("GameManager.save_game: 槽位号 %d 越界（0~%d）" % [slot, SaveSystem.MAX_SLOTS - 1])
		return false

	# 1. 收集玩家数据
	var player: Node = _find_player()
	var player_data: Dictionary = {}
	if player and player.has_method("get_save_data"):
		player_data = player.get_save_data()
	# 写入游戏时间，便于加载后恢复时间系统
	player_data["game_time"] = game_time

	# 2. 收集世界运行时数据
	var world_node: Node = get_node_or_null("/root/Main/World")
	var world_data_snapshot: Dictionary = {}
	if world_node and world_node.has_method("get_world_data_snapshot"):
		world_data_snapshot = world_node.get_world_data_snapshot()
	# §5 玩家进度曲线状态保存到世界数据（世界级状态，不随玩家死亡重置）
	world_data_snapshot["progression"] = ProgressionManager.get_progression_snapshot()
	# §2.3.7 季节档案保存到世界数据（季节模式 + 序列 + 当前位置）
	var time_sys: Node = get_node_or_null("/root/Main/TimeSystem")
	if time_sys and time_sys.has_method("get_season_archive_snapshot"):
		world_data_snapshot["season_archive"] = time_sys.get_season_archive_snapshot()

	# 3. 更新世界元数据
	var meta: Dictionary = current_world_meta.duplicate(true)
	var prev_play_time: float = float(meta.get("play_time", 0.0))
	var now: int = Time.get_unix_time_from_system()
	meta["last_played_at"] = now
	meta["play_time"] = prev_play_time + game_time
	meta["game_day"] = get_game_day()
	meta["save_slot"] = slot

	# 4. 槽位元信息（独立于世界元数据，记录该槽位的保存时刻）
	var slot_meta: Dictionary = {
		"save_time": now,
		"game_day": get_game_day(),
		"play_time": prev_play_time + game_time,
		"player_health": int(player_data.get("current_health", 0)),
		"player_position": player_data.get("position", [0, 0])
	}

	# 5. 写入文件（任意一步失败则整体失败）
	var ok1: bool = SaveSystem.save_player_data_slot(world_id, slot, player_data)
	var ok2: bool = SaveSystem.save_world_state_slot(world_id, slot, world_data_snapshot)
	var ok3: bool = SaveSystem.save_slot_meta(world_id, slot, slot_meta)
	var ok4: bool = SaveSystem.save_world_meta(world_id, meta)
	if ok1 and ok2 and ok3 and ok4:
		current_world_meta = meta
		EventBus.emit("game_saved", {"world_id": world_id, "slot": slot})
		return true
	push_error("GameManager.save_game: 存档失败 player=%s world=%s slot_meta=%s meta=%s" % [ok1, ok2, ok3, ok4])
	return false

func load_game(slot: int = 0) -> bool:
	## 加载指定槽位存档
	## 流程：从主菜单"加载存档"调用 → 读取 player.dat + world.dat → 缓存到 current_save_data
	## Main.tscn 在初始化时消费 current_save_data 应用到玩家与世界
	var world_id: String = String(current_world_meta.get("world_id", ""))
	if world_id.is_empty():
		push_error("GameManager.load_game: 当前无活跃世界")
		return false
	if not SaveSystem.has_save_slot(world_id, slot):
		push_error("GameManager.load_game: 世界 %s 槽位 %d 无存档" % [world_id, slot])
		return false
	var player_data: Dictionary = SaveSystem.load_player_data_slot(world_id, slot)
	var world_state: Dictionary = SaveSystem.load_world_state_slot(world_id, slot)
	if player_data.is_empty() or world_state.is_empty():
		push_error("GameManager.load_game: 存档数据不完整")
		return false
	# 恢复时间
	game_time = float(player_data.get("game_time", 0.0))
	# 缓存到 current_save_data，Main.tscn 初始化时消费
	current_save_data = {
		"player": player_data,
		"world": world_state,
		"slot": slot
	}
	EventBus.emit("game_loaded", {"world_id": world_id, "slot": slot})
	return true

# 加载存档时缓存的玩家+世界快照，Main 在初始化时消费后清空
var current_save_data: Dictionary = {}

## V4.0：主菜单读档 → Main3D 场景读取 3D 自动存档（旧 2D 存档格式已废弃）
var load_3d_quicksave: bool = false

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
	## 监听 TimeSystem 的"日期变化"事件，触发每日自动存档
	## 策划案 §11.2：每游戏日黎明自动覆盖 slot 0
	EventBus.subscribe("day_changed", _on_day_changed)

## 每游戏日黎明触发自动存档（slot 0 = AUTO_SLOT）
func _on_day_changed(_data: Variant) -> void:
	## 仅在 PLAYING 状态触发，避免主菜单/暂停时误存
	if current_state != GameState.PLAYING:
		return
	if is_paused:
		return
	var world_id: String = String(current_world_meta.get("world_id", ""))
	if world_id.is_empty():
		return
	print("[GameManager] 触发每日自动存档（day=%d）" % get_game_day())
	var ok: bool = save_game(SaveSystem.AUTO_SLOT)
	if not ok:
		push_error("[GameManager] 每日自动存档失败")
	auto_save_completed.emit(SaveSystem.AUTO_SLOT, ok)

# ============================================================
# Process
# ============================================================
func _process(delta: float) -> void:
	if current_state == GameState.PLAYING and not is_paused:
		game_time += delta * game_time_scale