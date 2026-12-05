extends Control
class_name MiniMap3D
## 小地图（移植 2D MiniMap 布局：右上角）：地形涂刷采样色块 + 玩家/敌人标记
##
## 数据源：TerrainWorld.get_map_color（水面蓝/地表顶点色）；0.5s 刷新一次

const RANGE_METERS: float = 44.0		## 采样半径（米）
const CELL_PX: float = 4.0				## 每格像素（2m/格）

var terrain_world: TerrainWorld = null
var player: Player3D = null
var _redraw_timer: float = 0.0


func _ready() -> void:
	custom_minimum_size = Vector2(176, 176)
	size = Vector2(176, 176)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _process(delta: float) -> void:
	_redraw_timer -= delta
	if _redraw_timer <= 0.0:
		_redraw_timer = 0.5
		queue_redraw()


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.04, 0.04, 0.07, 0.92))
	if terrain_world == null or player == null:
		return
	var center: Vector2 = size * 0.5
	var scale: float = CELL_PX / 2.0		# 2m/格
	var steps: int = int(size.x / CELL_PX)
	var player_pos: Vector3 = player.global_position
	for iy in steps:
		for ix in steps:
			var wx: float = player_pos.x + (ix - steps * 0.5) * 2.0
			var wz: float = player_pos.z + (iy - steps * 0.5) * 2.0
			var color: Color = terrain_world.get_map_color(wx, wz)
			draw_rect(Rect2(Vector2(ix * CELL_PX, iy * CELL_PX), Vector2(CELL_PX, CELL_PX)), color)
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
