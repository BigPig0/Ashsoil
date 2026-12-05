extends CanvasLayer
class_name LargeMapUI3D
## 大地图（移植 2D LargeMap，M 键）：全屏暗幕 + 居中大地图（8m/格，±300m），玩家居中 + 敌人/掉落物标记

signal closed

var terrain_world: TerrainWorld = null
var player: Player3D = null
var _map: Control = null
var _redraw_timer: float = 0.0


func _ready() -> void:
	layer = 5
	var dim: ColorRect = ColorRect.new()
	dim.color = Color(0, 0, 0, 0.6)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(dim)
	_map = Control.new()
	_map.name = "Map"
	_map.custom_minimum_size = Vector2(760, 760)
	_map.size = Vector2(760, 760)
	_map.anchor_left = 0.5
	_map.anchor_right = 0.5
	_map.anchor_top = 0.5
	_map.anchor_bottom = 0.5
	_map.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_map.grow_vertical = Control.GROW_DIRECTION_BOTH
	_map.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_map.draw.connect(_draw_map)
	add_child(_map)
	visible = false


func open() -> void:
	visible = true
	_map.queue_redraw()


func close() -> void:
	visible = false
	closed.emit()


func is_open() -> bool:
	return visible


func _process(delta: float) -> void:
	if visible:
		_redraw_timer -= delta
		if _redraw_timer <= 0.0:
			_redraw_timer = 0.5
			_map.queue_redraw()


func _draw_map() -> void:
	if terrain_world == null or player == null:
		return
	var map: Control = _map
	map.draw_rect(Rect2(Vector2.ZERO, map.size), Color(0.06, 0.06, 0.09, 0.95))
	var meters_per_px: float = 600.0 / map.size.x		# ±300m 视野
	var scale: float = 1.0 / meters_per_px
	var center: Vector2 = map.size * 0.5
	var player_pos: Vector3 = player.global_position
	var steps: int = int(map.size.x / 4.0)
	for iy in steps:
		for ix in steps:
			var wx: float = player_pos.x + (ix * 4.0 - map.size.x * 0.5) * meters_per_px
			var wz: float = player_pos.z + (iy * 4.0 - map.size.y * 0.5) * meters_per_px
			var color: Color = terrain_world.get_map_color(wx, wz)
			map.draw_rect(Rect2(Vector2(ix * 4.0, iy * 4.0), Vector2(4, 4)), color.darkened(0.1))
	# 玩家（白色箭头点）
	map.draw_circle(center, 6.0, Color.WHITE)
	map.draw_arc(center, 7.0, 0, TAU, 16, Color(0.1, 0.1, 0.1), 2.0)
	# 敌人（红）/ 掉落物（黄）/ 建筑（青）
	for npc in get_tree().get_nodes_in_group("npc3d"):
		if npc is NPC3D and not (npc as NPC3D).is_dead():
			_draw_marker(map, center, (npc as Node3D).global_position, player_pos, scale, Color(0.9, 0.2, 0.15))
	for pickup in get_tree().get_nodes_in_group("item_pickups"):
		_draw_marker(map, center, (pickup as Node3D).global_position, player_pos, scale, Color(0.95, 0.85, 0.3))
	for building in get_tree().get_nodes_in_group("buildings3d"):
		_draw_marker(map, center, (building as Node3D).global_position, player_pos, scale, Color(0.3, 0.8, 0.8))


func _draw_marker(map: Control, center: Vector2, world_pos: Vector3, player_pos: Vector3, scale: float, color: Color) -> void:
	var offset: Vector2 = Vector2(world_pos.x - player_pos.x, world_pos.z - player_pos.z) * scale
	var half: Vector2 = map.size * 0.5
	if absf(offset.x) > half.x or absf(offset.y) > half.y:
		return
	map.draw_circle(center + offset, 4.0, color)
