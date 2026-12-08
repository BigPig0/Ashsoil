extends CanvasLayer
class_name LargeMapUI3D
## 全屏大地图（移植 2D LargeMap，M 键 / 小地图按钮）：覆盖整个游戏界面 + 查看整个世界
##
## 战争迷雾：
## ① 未探索区域 → 纯黑不可见
## ② 已探索但不在玩家视野内 → 只显示地形，不显示单位/怪物/物品/建筑标记
## ③ 玩家视野内 → 地形 + 全部标记
## 地形纹理缓存（世界静态，编辑时失效），迷雾与标记每 0.5s 刷新

signal closed

const MARGIN: float = 40.0
const TEX_SIZE: int = 256
const MARKER_VIEW_RANGE: float = 40.0		## 标记可见半径（米，略小于探索揭示半径）
const FOG_COLOR: Color = Color(0.015, 0.015, 0.025, 1.0)
const VOID_COLOR: Color = Color(0.01, 0.01, 0.02, 1.0)

var terrain_world: TerrainWorld = null
var player: Player3D = null

var _map: Control = null
var _terrain_tex: ImageTexture = null
var _tex_span: Rect2 = Rect2()
var _tex_dirty: bool = true
var _redraw_timer: float = 0.0
var _title_label: Label = null
var _hint_label: Label = null
var _close_btn: Button = null


func _ready() -> void:
	layer = 5
	var dim: ColorRect = ColorRect.new()
	dim.color = Color(0, 0, 0, 0.78)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(dim)
	_map = Control.new()
	_map.name = "Map"
	_map.set_anchors_preset(Control.PRESET_FULL_RECT)
	_map.mouse_filter = Control.MOUSE_FILTER_PASS
	_map.draw.connect(_draw_map)
	add_child(_map)
	# 标题
	var title: Label = Label.new()
	title.text = I18nManager.t("ui.map.world_title")
	_title_label = title
	title.position = Vector2(24, 14)
	title.add_theme_font_size_override("font_size", 24)
	title.add_theme_color_override("font_color", Color(0.95, 0.85, 0.55))
	_map.add_child(title)
	# 底部提示
	var hint: Label = Label.new()
	hint.text = I18nManager.t("ui.map.hint")
	_hint_label = hint
	hint.anchor_left = 0.0
	hint.anchor_right = 1.0
	hint.anchor_top = 1.0
	hint.anchor_bottom = 1.0
	hint.offset_top = -34.0
	hint.offset_bottom = -8.0
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.add_theme_font_size_override("font_size", 15)
	hint.add_theme_color_override("font_color", Color(0.75, 0.73, 0.66))
	_map.add_child(hint)
	# 关闭按钮
	var close_btn: Button = Button.new()
	close_btn.text = "×"
	close_btn.tooltip_text = I18nManager.t("ui.map.close_tooltip")
	_close_btn = close_btn
	close_btn.focus_mode = Control.FOCUS_NONE
	close_btn.custom_minimum_size = Vector2(40, 40)
	close_btn.anchor_left = 1.0
	close_btn.anchor_right = 1.0
	close_btn.offset_left = -56.0
	close_btn.offset_top = 14.0
	close_btn.offset_right = -16.0
	close_btn.offset_bottom = 54.0
	close_btn.add_theme_font_size_override("font_size", 20)
	close_btn.pressed.connect(close)
	_map.add_child(close_btn)
	visible = false
	I18nManager.language_changed.connect(_on_language_changed)


func _on_language_changed(_lang: String) -> void:
	## 语言切换：更新标题/提示/按钮 tooltip
	if _title_label != null:
		_title_label.text = I18nManager.t("ui.map.world_title")
	if _hint_label != null:
		_hint_label.text = I18nManager.t("ui.map.hint")
	if _close_btn != null:
		_close_btn.tooltip_text = I18nManager.t("ui.map.close_tooltip")
	_map.queue_redraw()


func open() -> void:
	visible = true
	_redraw_timer = 0.0
	_map.queue_redraw()


func close() -> void:
	visible = false
	closed.emit()


func is_open() -> bool:
	return visible


func mark_terrain_dirty() -> void:
	_tex_dirty = true


func _process(delta: float) -> void:
	if not visible:
		return
	_redraw_timer -= delta
	if _redraw_timer <= 0.0:
		_redraw_timer = 0.5
		_map.queue_redraw()


func _draw_map() -> void:
	var vp: Vector2 = _map.size
	_map.draw_rect(Rect2(Vector2.ZERO, vp), Color(0.02, 0.02, 0.03, 0.98))
	if terrain_world == null or player == null:
		return
	var span: Rect2 = _compute_span()
	if _tex_dirty or _terrain_tex == null or not span.is_equal_approx(_tex_span):
		_rebuild_texture(span)
	var avail: Vector2 = vp - Vector2(MARGIN * 2.0, MARGIN * 2.0)
	if avail.x <= 16.0 or avail.y <= 16.0:
		return
	var scale: float = minf(avail.x / maxf(span.size.x, 1.0), avail.y / maxf(span.size.y, 1.0))
	var draw_size: Vector2 = span.size * scale
	var origin: Vector2 = (vp - draw_size) * 0.5
	var world_rect: Rect2 = Rect2(origin, draw_size)
	# 地形底图（已探索区域在迷雾绘制后可见）
	_map.draw_texture_rect(_terrain_tex, world_rect, false)
	# 战争迷雾：未探索格覆盖纯黑
	var cell: float = TerrainWorld.EXPLORE_CELL
	var min_cx: int = int(floor(span.position.x / cell))
	var max_cx: int = int(floor((span.position.x + span.size.x) / cell))
	var min_cz: int = int(floor(span.position.y / cell))
	var max_cz: int = int(floor((span.position.y + span.size.y) / cell))
	var cell_px: Vector2 = Vector2(cell, cell) * scale
	for cz in range(min_cz, max_cz + 1):
		for cx in range(min_cx, max_cx + 1):
			var center_x: float = (float(cx) + 0.5) * cell
			var center_z: float = (float(cz) + 0.5) * cell
			if terrain_world.is_explored(center_x, center_z):
				continue
			var cell_pos: Vector2 = origin + (Vector2(float(cx), float(cz)) * cell - span.position) * scale
			var fog_rect: Rect2 = Rect2(cell_pos, cell_px).intersection(world_rect)
			if fog_rect.size.x > 0.0 and fog_rect.size.y > 0.0:
				_map.draw_rect(fog_rect, FOG_COLOR)
	# 世界边界描边（界外为虚空）
	_map.draw_rect(world_rect, Color(0.68, 0.6, 0.42, 0.95), false, 2.0)
	# 视野内标记（怪物/掉落物/建筑）
	for npc in get_tree().get_nodes_in_group("npc3d"):
		if npc is NPC3D and not (npc as NPC3D).is_dead():
			_draw_marker(npc as Node3D, span, origin, scale, Color(0.92, 0.2, 0.15), 4.0)
	for pickup in get_tree().get_nodes_in_group("item_pickups"):
		_draw_marker(pickup as Node3D, span, origin, scale, Color(0.96, 0.86, 0.32), 3.0)
	for building in get_tree().get_nodes_in_group("buildings3d"):
		_draw_marker(building as Node3D, span, origin, scale, Color(0.3, 0.85, 0.85), 4.0)
	# 玩家（白色圆点 + 朝向线）
	var ppos: Vector2 = _world_to_screen(player.global_position, span, origin, scale)
	_map.draw_circle(ppos, 5.0, Color.WHITE)
	_map.draw_arc(ppos, 7.0, 0.0, TAU, 16, Color(0.1, 0.1, 0.1), 2.0)
	var yaw: float = player.rotation.y
	var forward: Vector2 = Vector2(-sin(yaw), -cos(yaw))
	_map.draw_line(ppos, ppos + forward * 14.0, Color(1.0, 0.9, 0.45), 2.0)


func _compute_span() -> Rect2:
	## 大地图覆盖范围：有边界 = 整个世界；无边界 = 玩家周围 600m（按 100m 对齐，避免频繁重建纹理）
	if terrain_world.has_bounds():
		return Rect2(Vector2.ZERO, Vector2(terrain_world.world_bounds))
	var p: Vector3 = player.global_position
	var center: Vector2 = Vector2(roundf(p.x / 100.0) * 100.0, roundf(p.z / 100.0) * 100.0)
	return Rect2(center - Vector2(300, 300), Vector2(600, 600))


func _rebuild_texture(span: Rect2) -> void:
	## 世界地形底图（静态缓存；地形编辑后由 Main3D 调 mark_terrain_dirty 失效）
	var image: Image = Image.create(TEX_SIZE, TEX_SIZE, false, Image.FORMAT_RGBA8)
	for py in TEX_SIZE:
		var wz: float = span.position.y + (float(py) + 0.5) / float(TEX_SIZE) * span.size.y
		for px in TEX_SIZE:
			var wx: float = span.position.x + (float(px) + 0.5) / float(TEX_SIZE) * span.size.x
			image.set_pixel(px, py, terrain_world.get_map_color(wx, wz))
	_terrain_tex = ImageTexture.create_from_image(image)
	_tex_span = span
	_tex_dirty = false


func _world_to_screen(world_pos: Vector3, span: Rect2, origin: Vector2, scale: float) -> Vector2:
	return origin + (Vector2(world_pos.x, world_pos.z) - span.position) * scale


func _draw_marker(node: Node3D, span: Rect2, origin: Vector2, scale: float, color: Color, radius: float) -> void:
	if node == null:
		return
	var pos: Vector3 = node.global_position
	# 只在玩家视野内显示标记（视野外即使已探索也只显示地形）
	if Vector2(pos.x - player.global_position.x, pos.z - player.global_position.z).length() > MARKER_VIEW_RANGE:
		return
	if not terrain_world.is_explored(pos.x, pos.z):
		return
	_map.draw_circle(_world_to_screen(pos, span, origin, scale), radius, color)
