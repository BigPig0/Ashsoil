extends Control
class_name MiniMap3D
## 小地图（移植 2D MiniMap 布局：右上角）：地形涂刷采样色块 + 玩家/敌人标记
##
## 数据源：TerrainWorld.get_map_color（水面蓝/地表顶点色/界外虚空）；0.5s 刷新一次
## 右上角小按钮 → 打开全屏大地图（M 键同效）

signal open_map_requested

const RANGE_METERS: float = 44.0		## 采样半径（米）
const DRAW_CELL_PX: float = 8.0			## 绘制格像素（4m/格：22×22=484 次采样，较 2m 采样减负 4 倍）
const SAMPLE_METERS: float = 4.0

var terrain_world: TerrainWorld = null
var player: Player3D = null
var _redraw_timer: float = 0.0
var _open_btn: Button = null


func _ready() -> void:
	custom_minimum_size = Vector2(176, 176)
	size = Vector2(176, 176)
	# PASS：小地图本身不拦截点击，但子按钮可接收点击
	mouse_filter = Control.MOUSE_FILTER_PASS
	var open_btn: Button = Button.new()
	open_btn.name = "OpenMapButton"
	open_btn.text = "M"
	open_btn.tooltip_text = I18nManager.t("ui.map.open_tooltip")
	_open_btn = open_btn
	open_btn.focus_mode = Control.FOCUS_NONE
	open_btn.custom_minimum_size = Vector2(22, 22)
	open_btn.size = Vector2(22, 22)
	open_btn.position = Vector2(size.x - 26, 4)
	open_btn.add_theme_font_size_override("font_size", 12)
	open_btn.pressed.connect(func() -> void: open_map_requested.emit())
	add_child(open_btn)
	I18nManager.language_changed.connect(_on_language_changed)


func _on_language_changed(_lang: String) -> void:
	if _open_btn != null:
		_open_btn.tooltip_text = I18nManager.t("ui.map.open_tooltip")


func _process(delta: float) -> void:
	_redraw_timer -= delta
	if _redraw_timer <= 0.0:
		_redraw_timer = 0.75
		queue_redraw()


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.04, 0.04, 0.07, 0.92))
	if terrain_world == null or player == null:
		return
	var center: Vector2 = size * 0.5
	var scale: float = DRAW_CELL_PX / SAMPLE_METERS		# 2 px/m（与旧版一致）
	var steps: int = int(ceilf(size.x / DRAW_CELL_PX))
	var player_pos: Vector3 = player.global_position
	for iy in steps:
		for ix in steps:
			var wx: float = player_pos.x + (float(ix) - float(steps) * 0.5 + 0.5) * SAMPLE_METERS
			var wz: float = player_pos.z + (float(iy) - float(steps) * 0.5 + 0.5) * SAMPLE_METERS
			var color: Color = terrain_world.get_map_color(wx, wz)
			if not terrain_world.is_explored(wx, wz):
				color = Color(0.02, 0.02, 0.03)
			draw_rect(Rect2(Vector2(float(ix) * DRAW_CELL_PX, float(iy) * DRAW_CELL_PX), Vector2(DRAW_CELL_PX, DRAW_CELL_PX)), color)
	# 玩家标记（白色圆点居中）
	draw_circle(center, 3.0, Color.WHITE)
	draw_arc(center, 4.0, 0, TAU, 12, Color(0.1, 0.1, 0.1), 1.5)
	# 敌人标记（红点）
	for npc in get_tree().get_nodes_in_group("npc3d"):
		if npc is NPC3D and not (npc as NPC3D).is_dead():
			var offset: Vector2 = Vector2(
				(npc as NPC3D).global_position.x - player_pos.x,
				(npc as NPC3D).global_position.z - player_pos.z
			) * scale
			if offset.length() <= size.x * 0.5:
				draw_circle(center + offset, 2.5, Color(0.9, 0.25, 0.2))
	# 掉落物（黄点）
	for pickup in get_tree().get_nodes_in_group("item_pickups"):
		var p_offset: Vector2 = Vector2(
			(pickup as Node3D).global_position.x - player_pos.x,
			(pickup as Node3D).global_position.z - player_pos.z
		) * scale
		if p_offset.length() <= size.x * 0.5:
			draw_circle(center + p_offset, 2.0, Color(0.95, 0.85, 0.3))
	# 建筑（青点）
	for building in get_tree().get_nodes_in_group("buildings3d"):
		var b_offset: Vector2 = Vector2(
			(building as Node3D).global_position.x - player_pos.x,
			(building as Node3D).global_position.z - player_pos.z
		) * scale
		if b_offset.length() <= size.x * 0.5:
			draw_circle(center + b_offset, 2.5, Color(0.3, 0.85, 0.85))
	# 边框（金色描边，与 2D HUD 风格一致）
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.62, 0.55, 0.38, 0.95), false, 2.0)
