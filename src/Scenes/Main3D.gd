extends Node3D
class_name Main3D
## V4.0 3D 主场景入口（Phase 1）：平滑高度场地形 + 第三人称点击移动玩家 + 地形编辑面板
##
## 职责：
## ① 构建 WorldEnvironment（天空/环境光/雾）+ DirectionalLight3D（太阳，实时阴影）+ 海平面水面
## ② 创建 TerrainWorld 与 Player3D，出生点取地形高度
## ③ 正常模式：左键点地面 = 移动指令（带移动标记）；鼠标不锁定，始终用于 UI 点击
## ④ 编辑模式（Tab）：显示地形编辑面板，左键施加笔刷（策划 ⚡.4）
## ⑤ HUD：操作提示（CanvasLayer 解耦）

const WORLD_SEED: int = 20261205
const BRUSH_RADIUS_DEFAULT: float = 6.0
const BRUSH_STRENGTH_DEFAULT: float = 0.6
const MOVE_MARKER_LIFE: float = 0.6

var terrain_world: TerrainWorld = null
var player: Player3D = null
var sun_light: DirectionalLight3D = null
var world_environment: WorldEnvironment = null
var time_system: TimeSystem = null
var day_night: DayNightLighting = null
var combat_system: CombatSystem = null
var spawn_system: SpawnSystem3D = null

var edit_mode: bool = false
var brush_tool: String = "raise"		# raise / lower / smooth / paint
var brush_paint: String = "grass"		# 涂刷模式的地表类型
var brush_radius: float = BRUSH_RADIUS_DEFAULT
var brush_strength: float = BRUSH_STRENGTH_DEFAULT

var _hint_label: Label = null
var _edit_panel: PanelContainer = null
var _tool_buttons: Dictionary = {}		# tool/paint 名 → Button
var _move_marker: MeshInstance3D = null
var _marker_timer: float = 0.0
var _hp_bar: ProgressBar = null
var _hp_text: Label = null
var _toast_label: Label = null
var _toast_timer: float = 0.0
var _clock_label: Label = null

const HINT_NORMAL: String = "左键点地面移动 / 空格跳跃 / 方向键转视角 / V 切相机 / Tab 地形编辑 / T 加速时间 / F5 存档 F9 读档"
const HINT_EDIT: String = "编辑模式：左键在地面施加笔刷（按住连续）· Tab/Esc 退出"


func _ready() -> void:
	_build_time_system()
	_build_environment()
	_build_hud()
	# ModManager 数据为延迟加载（call_deferred）：等待 mods_loaded 后再建世界与玩家
	if DataRegistry.is_ready():
		_build_world_and_player()
	else:
		EventBus.subscribe("mods_loaded", _on_mods_loaded)


func _exit_tree() -> void:
	if not DataRegistry.is_ready():
		EventBus.unsubscribe("mods_loaded", _on_mods_loaded)


func _on_mods_loaded(_data = null) -> void:
	EventBus.unsubscribe("mods_loaded", _on_mods_loaded)
	_build_world_and_player()


func _build_time_system() -> void:
	## TimeSystem 作为 Main 子节点（架构规则），空配置走默认（日长 600s/夜长 300s/日出 6:00 日落 18:00）
	time_system = TimeSystem.new()
	time_system.name = "TimeSystem"
	add_child(time_system)
	time_system.init_from_world_config({"seed": WORLD_SEED})


func _build_environment() -> void:
	world_environment = WorldEnvironment.new()
	var env: Environment = Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky: Sky = Sky.new()
	var sky_mat: ProceduralSkyMaterial = ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.35, 0.52, 0.72)
	sky_mat.sky_horizon_color = Color(0.62, 0.65, 0.68)
	sky_mat.ground_bottom_color = Color(0.2, 0.18, 0.16)
	sky_mat.ground_horizon_color = Color(0.5, 0.48, 0.45)
	sky.sky_material = sky_mat
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 1.0
	# 距离雾：压缩视距并掩盖 Chunk 加载边界（策划 §8.8.4）
	env.fog_enabled = true
	env.fog_light_color = Color(0.62, 0.65, 0.68)
	env.fog_density = 0.004
	world_environment.environment = env
	add_child(world_environment)

	sun_light = DirectionalLight3D.new()
	sun_light.rotation_degrees = Vector3(-55.0, 30.0, 0.0)
	sun_light.light_energy = 1.2
	sun_light.light_color = Color(1.0, 0.96, 0.9)
	sun_light.shadow_enabled = true
	add_child(sun_light)

	# 昼夜光照驱动（策划 ⚡.5）：夜晚环境光压至接近全黑，仅篝火光源照明
	day_night = DayNightLighting.new()
	day_night.name = "DayNightLighting"
	day_night.sun_light = sun_light
	day_night.environment = env
	day_night.time_system = time_system
	add_child(day_night)


func _build_world_and_player() -> void:
	terrain_world = TerrainWorld.new()
	terrain_world.name = "TerrainWorld"
	terrain_world.set_world_seed(WORLD_SEED)
	add_child(terrain_world)
	_build_water()

	player = Player3D.new()
	player.name = "Player3D"
	add_child(player)
	# 同步生成出生点周围 3×3 区块，保证出生地面存在（其余区块由流式加载补全）
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			terrain_world.create_chunk(Vector2i(dx, dz))
	var spawn: Vector3 = Vector3(16.5, 0, 16.5)
	spawn.y = terrain_world.get_height(spawn.x, spawn.z) + 0.2
	player.global_position = spawn
	player.velocity = Vector3.ZERO
	_build_move_marker()
	_place_demo_campfires(spawn)
	# 进入游玩状态（game_time 才会推进，昼夜循环生效）
	GameManager.change_state(GameManager.GameState.PLAYING)
	# 战斗与生成系统（Phase 3）
	combat_system = CombatSystem.new()
	combat_system.name = "CombatSystem"
	add_child(combat_system)
	player.set_combat_system(combat_system)
	spawn_system = SpawnSystem3D.new()
	spawn_system.name = "SpawnSystem"
	spawn_system.terrain_world = terrain_world
	spawn_system.player = player
	spawn_system.time_system = time_system
	spawn_system.combat_system = combat_system
	spawn_system.npc_root = self
	add_child(spawn_system)
	player.died.connect(_on_player_died)
	player.hp_changed.connect(_on_player_hp_changed)
	_on_player_hp_changed(player.hp, Player3D.PLAYER_MAX_HP)


func _show_toast(text: String) -> void:
	_toast_label.text = text
	_toast_timer = 3.0


# ---------- 存档 / 读档（Phase 4，SaveSystem 自动槽） ----------

const DEMO_WORLD_ID: String = "world3d_demo"

func _save_game() -> void:
	## 快存：玩家状态 + 游戏时间 + 季节档案 + 地形编辑（策划 ⚡.6 Phase 4）
	var state: Dictionary = {
		"version": 1,
		"seed": WORLD_SEED,
		"game_time": GameManager.game_time,
		"player": {
			"position": [player.global_position.x, player.global_position.y, player.global_position.z],
			"hp": player.hp,
		},
		"time": time_system.get_season_archive_snapshot(),
		"terrain": terrain_world.get_save_snapshot(),
	}
	if SaveSystem.save_world_state_slot(DEMO_WORLD_ID, SaveSystem.AUTO_SLOT, state):
		_show_toast("已保存（F9 读取）")
	else:
		_show_toast("保存失败")


func _load_game() -> void:
	## 快读：恢复地形编辑/时间/玩家
	var state: Dictionary = SaveSystem.load_world_state_slot(DEMO_WORLD_ID, SaveSystem.AUTO_SLOT)
	if state.is_empty():
		_show_toast("没有存档（F5 保存）")
		return
	terrain_world.restore_from_snapshot(state.get("terrain", {}))
	GameManager.game_time = float(state.get("game_time", 0.0))
	time_system.restore_season_archive(state.get("time", {}))
	var player_state: Dictionary = state.get("player", {})
	var pos_arr: Array = player_state.get("position", [])
	if pos_arr.size() == 3:
		player.global_position = Vector3(float(pos_arr[0]), float(pos_arr[1]) + 0.2, float(pos_arr[2]))
		player.cancel_move()
	player.hp = float(player_state.get("hp", Player3D.PLAYER_MAX_HP))
	player.hp_changed.emit(player.hp, Player3D.PLAYER_MAX_HP)
	_show_toast("已读取存档")


func _on_player_hp_changed(hp: float, max_hp: float) -> void:
	_hp_bar.value = hp
	_hp_bar.max_value = max_hp
	_hp_text.text = "生命 %d/%d" % [int(ceili(hp)), int(max_hp)]
	if hp < max_hp * 0.35:
		_hp_text.modulate = Color(1, 0.4, 0.35)
	else:
		_hp_text.modulate = Color(1, 1, 1)


func _on_player_died() -> void:
	## Phase 3 简化复活：回出生点满血（正式死亡机制 §2.12 于 Phase 4/5 接通）
	var spawn: Vector3 = Vector3(16.5, 0, 16.5)
	spawn.y = terrain_world.get_height(spawn.x, spawn.z) + 0.2
	player.revive_at(spawn)
	_show_toast("你被击倒了，已在出生点复活（正式死亡机制 Phase 4/5 接通）")


func _place_demo_campfires(spawn: Vector3) -> void:
	## Phase 2 验证用篝火（数据驱动：light_radius 等读自 buildings.building.campfire）
	var offsets: Array[Vector2] = [Vector2(3.0, 2.5), Vector2(-2.5, 4.0), Vector2(-4.0, -3.0)]
	for offset in offsets:
		var pos: Vector3 = Vector3(spawn.x + offset.x, 0, spawn.z + offset.y)
		pos.y = terrain_world.get_height(pos.x, pos.z)
		var fire: CampfireProp = CampfireProp.new()
		fire.name = "Campfire"
		add_child(fire)
		fire.global_position = pos


func _build_water() -> void:
	## 海平面半透明水面（策划 ⚡.5：水体下方为海床地形）
	var water: MeshInstance3D = MeshInstance3D.new()
	water.name = "WaterPlane"
	var plane: PlaneMesh = PlaneMesh.new()
	plane.size = Vector2(4096, 4096)
	water.mesh = plane
	water.position = Vector3(0, TerrainWorld.SEA_LEVEL - 0.15, 0)
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_color = Color(0.16, 0.4, 0.75, 0.55)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.roughness = 0.15
	mat.metallic = 0.1
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	water.mesh.surface_set_material(0, mat)
	water.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(water)


func _build_move_marker() -> void:
	## 点击移动标记：贴地圆环，淡出
	_move_marker = MeshInstance3D.new()
	_move_marker.name = "MoveMarker"
	var torus: TorusMesh = TorusMesh.new()
	torus.inner_radius = 0.32
	torus.outer_radius = 0.4
	_move_marker.mesh = torus
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_color = Color(0.3, 0.85, 0.4, 0.8)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.no_depth_test = false
	_move_marker.material_override = mat
	_move_marker.visible = false
	_move_marker.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_move_marker)


# ---------- HUD 与编辑面板 ----------

func _build_hud() -> void:
	## HUD 挂 CanvasLayer，与 3D 世界渲染解耦（策划 ⚡.7）
	var canvas: CanvasLayer = CanvasLayer.new()
	canvas.name = "HUD"
	add_child(canvas)

	_hint_label = Label.new()
	_hint_label.name = "Hint"
	_hint_label.position = Vector2(24, 1020)
	_hint_label.add_theme_font_size_override("font_size", 18)
	_hint_label.text = HINT_NORMAL
	canvas.add_child(_hint_label)

	# 游戏时钟（第 N 天 HH:MM，TimeSystem 数据驱动）
	_clock_label = Label.new()
	_clock_label.name = "Clock"
	_clock_label.position = Vector2(1650, 24)
	_clock_label.add_theme_font_size_override("font_size", 24)
	canvas.add_child(_clock_label)

	# 玩家血条（Phase 3）
	_hp_bar = ProgressBar.new()
	_hp_bar.name = "PlayerHP"
	_hp_bar.position = Vector2(24, 984)
	_hp_bar.size = Vector2(260, 20)
	_hp_bar.min_value = 0
	_hp_bar.max_value = 100
	_hp_bar.value = 100
	_hp_bar.show_percentage = false
	canvas.add_child(_hp_bar)
	_hp_text = Label.new()
	_hp_text.position = Vector2(24, 960)
	_hp_text.add_theme_font_size_override("font_size", 16)
	canvas.add_child(_hp_text)

	_toast_label = Label.new()
	_toast_label.position = Vector2(24, 930)
	_toast_label.add_theme_font_size_override("font_size", 18)
	_toast_label.modulate = Color(1, 1, 0.8)
	canvas.add_child(_toast_label)

	_build_edit_panel(canvas)


func _build_edit_panel(canvas: CanvasLayer) -> void:
	## 地形编辑面板（策划 ⚡.3：类魔兽地图编辑器，非方块拆格）
	_edit_panel = PanelContainer.new()
	_edit_panel.name = "EditPanel"
	_edit_panel.position = Vector2(24, 120)
	_edit_panel.visible = false
	canvas.add_child(_edit_panel)

	var vbox: VBoxContainer = VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 8)
	_edit_panel.add_child(vbox)

	var title: Label = Label.new()
	title.text = "地形编辑器（Tab/Esc 关闭）"
	title.add_theme_font_size_override("font_size", 20)
	vbox.add_child(title)

	# 笔刷工具：抬升 / 下压 / 平滑 / 涂刷
	var tools_row: HBoxContainer = HBoxContainer.new()
	tools_row.add_theme_constant_override("separation", 6)
	vbox.add_child(tools_row)
	for tool_def in [["raise", "抬升"], ["lower", "下压"], ["smooth", "平滑"], ["paint", "涂刷"]]:
		var btn: Button = Button.new()
		btn.text = tool_def[1]
		btn.toggle_mode = true
		btn.focus_mode = Control.FOCUS_NONE		# 防 Tab 焦点切换吃掉按键
		btn.pressed.connect(_on_tool_pressed.bind(tool_def[0]))
		tools_row.add_child(btn)
		_tool_buttons[tool_def[0]] = btn

	# 涂刷目标：草 / 泥 / 沙 / 石
	var paint_row: HBoxContainer = HBoxContainer.new()
	paint_row.add_theme_constant_override("separation", 6)
	vbox.add_child(paint_row)
	for paint_def in [["grass", "草地"], ["dirt", "泥地"], ["sand", "沙地"], ["stone", "石头"]]:
		var btn: Button = Button.new()
		btn.text = paint_def[1]
		btn.toggle_mode = true
		btn.focus_mode = Control.FOCUS_NONE
		btn.pressed.connect(_on_paint_pressed.bind(paint_def[0]))
		paint_row.add_child(btn)
		_tool_buttons[paint_def[0]] = btn

	# 笔刷半径
	var radius_row: HBoxContainer = HBoxContainer.new()
	vbox.add_child(radius_row)
	var radius_label: Label = Label.new()
	radius_label.text = "半径 %d" % int(brush_radius)
	radius_row.add_child(radius_label)
	var radius_slider: HSlider = HSlider.new()
	radius_slider.min_value = 2.0
	radius_slider.max_value = 15.0
	radius_slider.step = 1.0
	radius_slider.value = brush_radius
	radius_slider.custom_minimum_size = Vector2(180, 20)
	radius_slider.focus_mode = Control.FOCUS_NONE
	radius_slider.value_changed.connect(func(v: float) -> void:
		brush_radius = v
		radius_label.text = "半径 %d" % int(v))
	radius_row.add_child(radius_slider)

	# 笔刷强度
	var strength_row: HBoxContainer = HBoxContainer.new()
	vbox.add_child(strength_row)
	var strength_label: Label = Label.new()
	strength_label.text = "强度 %.1f" % brush_strength
	strength_row.add_child(strength_label)
	var strength_slider: HSlider = HSlider.new()
	strength_slider.min_value = 0.1
	strength_slider.max_value = 1.0
	strength_slider.step = 0.05
	strength_slider.value = brush_strength
	strength_slider.custom_minimum_size = Vector2(180, 20)
	strength_slider.focus_mode = Control.FOCUS_NONE
	strength_slider.value_changed.connect(func(v: float) -> void:
		brush_strength = v
		strength_label.text = "强度 %.1f" % v)
	strength_row.add_child(strength_slider)

	# 初始按钮状态
	_refresh_tool_buttons()


func _refresh_tool_buttons() -> void:
	for tool_name in ["raise", "lower", "smooth", "paint"]:
		var btn: Button = _tool_buttons.get(tool_name, null)
		if btn != null:
			btn.button_pressed = (tool_name == brush_tool)
	for paint_name in ["grass", "dirt", "sand", "stone"]:
		var btn: Button = _tool_buttons.get(paint_name, null)
		if btn != null:
			btn.button_pressed = (paint_name == brush_paint)


func _on_tool_pressed(tool_name: String) -> void:
	brush_tool = tool_name
	_refresh_tool_buttons()


func _on_paint_pressed(paint_name: String) -> void:
	brush_paint = paint_name
	_refresh_tool_buttons()


# ---------- 模式切换与鼠标指令 ----------

func _input(event: InputEvent) -> void:
	## 用 _input 优先处理 Tab（编辑模式下面板控件会吃掉 Tab 的焦点切换）
	if event.is_action_pressed("toggle_edit"):
		_set_edit_mode(not edit_mode)
		get_viewport().set_input_as_handled()
	elif edit_mode and event.is_action_pressed("pause"):
		# Esc 双保险退出编辑模式
		_set_edit_mode(false)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("time_speed_toggle"):
		# T：昼夜演示变速 1x ↔ 60x（Phase 2 验证用）
		var scale_now: float = GameManager.game_time_scale
		GameManager.game_time_scale = 60.0 if scale_now < 2.0 else 1.0
		_hint_label.text = "时间流速 ×%d" % int(GameManager.game_time_scale)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("quicksave"):
		_save_game()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("quickload"):
		_load_game()
		get_viewport().set_input_as_handled()


func _unhandled_input(event: InputEvent) -> void:
	## 正常模式：左键点地面 = 移动指令；点敌人 = 攻击目标（走近自动攻击，策划 ⚡.2）
	if edit_mode or player == null or terrain_world == null:
		return
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		if get_viewport().gui_get_hovered_control() != null:
			return
		var camera: Camera3D = player.get_camera()
		if camera == null:
			return
		var origin: Vector3 = camera.project_ray_origin(event.position)
		var dir: Vector3 = camera.project_ray_normal(event.position)
		var hit: Dictionary = terrain_world.raycast_terrain(origin, dir, 200.0, player.get_rid())
		if hit.is_empty():
			return
		var collider: Object = hit.get("collider")
		if collider is NPC3D and not (collider as NPC3D).is_dead():
			player.set_attack_target(collider)
			_show_move_marker((collider as NPC3D).global_position, Color(0.9, 0.25, 0.2))
		else:
			player.move_to(hit["position"])
			_show_move_marker(hit["position"], Color(0.3, 0.85, 0.4))
		get_viewport().set_input_as_handled()


func _set_edit_mode(enabled: bool) -> void:
	edit_mode = enabled
	_edit_panel.visible = enabled
	player.input_enabled = not enabled
	if enabled:
		player.cancel_move()
		_hint_label.text = HINT_EDIT
	else:
		_hint_label.text = HINT_NORMAL


func _show_move_marker(pos: Vector3, color: Color = Color(0.3, 0.85, 0.4)) -> void:
	_move_marker.visible = true
	_move_marker.global_position = Vector3(pos.x, pos.y + 0.05, pos.z)
	(_move_marker.material_override as StandardMaterial3D).albedo_color = color
	_marker_timer = MOVE_MARKER_LIFE


func _process(delta: float) -> void:
	if _marker_timer > 0.0:
		_marker_timer -= delta
		if _marker_timer <= 0.0:
			_move_marker.visible = false
	if _toast_timer > 0.0:
		_toast_timer -= delta
		if _toast_timer <= 0.0:
			_toast_label.text = ""
	# 游戏时钟
	if time_system != null:
		_clock_label.text = "第 %d 天  %s" % [time_system.get_day(), time_system.get_game_time_string()]
	if not edit_mode or player == null or terrain_world == null:
		return
	if not Input.is_action_pressed("attack"):
		return
	# 鼠标悬停在面板等 UI 上时不施加笔刷
	if get_viewport().gui_get_hovered_control() != null:
		return
	var mouse_pos: Vector2 = get_viewport().get_mouse_position()
	var camera: Camera3D = player.get_camera()
	if camera == null:
		return
	var origin: Vector3 = camera.project_ray_origin(mouse_pos)
	var dir: Vector3 = camera.project_ray_normal(mouse_pos)
	var hit: Dictionary = terrain_world.raycast_terrain(origin, dir, 200.0, player.get_rid())
	if hit.is_empty():
		return
	terrain_world.apply_brush(hit["position"], brush_tool, brush_radius, brush_strength, brush_paint if brush_tool == "paint" else "", delta)
