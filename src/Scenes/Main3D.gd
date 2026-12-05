extends Node3D
class_name Main3D
## V4.0 3D 主场景入口（Phase 1 竖切）：voxel 世界 + 第一人称玩家 + 昼夜光照骨架
##
## 职责：
## ① 构建 WorldEnvironment（天空/环境光/雾）+ DirectionalLight3D（太阳，实时阴影）
## ② 创建 VoxelWorld 并按种子生成地形，出生点取地表高度
## ③ 创建 Player3D 并接线：方块选择/挖/放信号 → HUD 反馈
## ④ HUD：准星 + 选中方块提示 + 事件 Toast（暂用 Label）

const WORLD_SEED: int = 20261205

var voxel_world: VoxelWorld = null
var player: Player3D = null
var sun_light: DirectionalLight3D = null
var world_environment: WorldEnvironment = null

var _crosshair: Control = null
var _block_label: Label = null
var _toast_label: Label = null
var _toast_timer: float = 0.0


func _ready() -> void:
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
	env.fog_density = 0.008
	world_environment.environment = env
	add_child(world_environment)

	sun_light = DirectionalLight3D.new()
	sun_light.rotation_degrees = Vector3(-55.0, 30.0, 0.0)
	sun_light.light_energy = 1.2
	sun_light.light_color = Color(1.0, 0.96, 0.9)
	sun_light.shadow_enabled = true
	add_child(sun_light)


func _build_world_and_player() -> void:
	voxel_world = VoxelWorld.new()
	voxel_world.name = "VoxelWorld"
	voxel_world.set_world_seed(WORLD_SEED)
	add_child(voxel_world)

	player = Player3D.new()
	player.name = "Player3D"
	add_child(player)
	player.setup(voxel_world)
	# 同步生成出生点周围 3×3 区块，保证出生地面存在（其余区块由流式加载补全）
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			voxel_world.create_chunk(Vector3i(dx, 0, dz))
	var spawn: Vector3 = Vector3(8.5, 0, 8.5)
	var surface_y: int = voxel_world.get_surface_height(int(spawn.x), int(spawn.z))
	spawn.y = float(surface_y) + 0.2
	player.global_position = spawn
	player.velocity = Vector3.ZERO
	_connect_events()
	_refresh_selected_block()


func _build_hud() -> void:
	## HUD 挂 CanvasLayer，与 3D 世界渲染解耦（策划 ⚡.7）
	var canvas: CanvasLayer = CanvasLayer.new()
	canvas.name = "HUD"
	add_child(canvas)

	_crosshair = Control.new()
	_crosshair.name = "Crosshair"
	_crosshair.set_anchors_preset(Control.PRESET_CENTER)
	_crosshair.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var h_line: ColorRect = ColorRect.new()
	h_line.color = Color(1, 1, 1, 0.85)
	h_line.position = Vector2(-8, -1)
	h_line.size = Vector2(16, 2)
	_crosshair.add_child(h_line)
	var v_line: ColorRect = ColorRect.new()
	v_line.color = Color(1, 1, 1, 0.85)
	v_line.position = Vector2(-1, -8)
	v_line.size = Vector2(2, 16)
	_crosshair.add_child(v_line)
	canvas.add_child(_crosshair)

	_block_label = Label.new()
	_block_label.name = "SelectedBlock"
	_block_label.position = Vector2(24, 964)
	_block_label.add_theme_font_size_override("font_size", 22)
	canvas.add_child(_block_label)

	_toast_label = Label.new()
	_toast_label.name = "Toast"
	_toast_label.position = Vector2(24, 920)
	_toast_label.add_theme_font_size_override("font_size", 18)
	_toast_label.modulate = Color(1, 1, 0.8)
	canvas.add_child(_toast_label)


func _connect_events() -> void:
	player.selected_block_changed.connect(_on_selected_block_changed)
	player.block_broken_by_player.connect(_on_block_broken)
	player.block_placed_by_player.connect(_on_block_placed)
	# 初始刷新选中方块提示
	_refresh_selected_block()


func _refresh_selected_block() -> void:
	var placeable: Array[int] = voxel_world.get_placeable_block_ids()
	if placeable.is_empty():
		_block_label.text = "无可放置方块"
		return
	var block_id: int = placeable[0]
	_block_label.text = "手持：%s（滚轮/数字键切换）" % voxel_world.get_block_name(block_id)


func _on_selected_block_changed(block_id: int, block_name: String) -> void:
	_block_label.text = "手持：%s（滚轮/数字键切换）" % block_name


func _on_block_broken(_world_pos: Vector3i, block_name: String) -> void:
	_show_toast("挖掉了 %s" % block_name)


func _on_block_placed(_world_pos: Vector3i, block_name: String) -> void:
	_show_toast("放置了 %s" % block_name)


func _show_toast(text: String) -> void:
	_toast_label.text = text
	_toast_timer = 2.0


func _process(delta: float) -> void:
	if _toast_timer > 0.0:
		_toast_timer -= delta
		if _toast_timer <= 0.0:
			_toast_label.text = ""
