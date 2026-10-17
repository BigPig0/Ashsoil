extends Control
class_name MiniMap
## 小地图组件 - 右上角120x120像素
## 显示玩家周围地形，已探索/未探索区域

const MAP_SIZE: int = 120
const VIEW_RANGE: int = 50  # 显示范围（格）

var _player: Player
var _world: World
var _map_system: MapSystem
var _update_timer: float = 0.0

func _ready() -> void:
	EventBus.subscribe("player_spawned", _on_player_spawned)
	var viewport_size: Vector2 = get_viewport().get_visible_rect().size
	position = Vector2(viewport_size.x - MAP_SIZE - 10, 10)
	size = Vector2(MAP_SIZE, MAP_SIZE)

func _on_player_spawned(player: Node) -> void:
	_player = player as Player
	_world = get_node_or_null("/root/Main/World") as World
	_map_system = get_node_or_null("/root/Main/MapSystem") as MapSystem
	queue_redraw()

func _process(_delta: float) -> void:
	if not _player:
		return
	_update_timer += _delta
	if _update_timer > 0.5:
		_update_timer = 0.0
		queue_redraw()

func _draw() -> void:
	if not _player or not _world:
		return

	var player_tile: Vector2 = (_player.position / 32.0).floor()
	var half_range: int = VIEW_RANGE / 2
	var tile_size: float = float(MAP_SIZE) / float(VIEW_RANGE)

	for ix in range(VIEW_RANGE):
		for iy in range(VIEW_RANGE):
			var world_x: int = int(player_tile.x) - half_range + ix
			var world_y: int = int(player_tile.y) - half_range + iy
			var tile_pos: Vector2 = Vector2(world_x, world_y)

			var draw_pos: Vector2 = Vector2(ix * tile_size, iy * tile_size)
			var draw_size: Vector2 = Vector2(tile_size, tile_size)

			# 检查是否探索过
			var explored: bool = true
			if _map_system:
				explored = _map_system.is_explored(tile_pos)

			if not explored:
				draw_rect(Rect2(draw_pos, draw_size), Color(0.05, 0.05, 0.05), true)
				continue

			# 绘制地形颜色
			var tile: Dictionary = _world.get_tile(tile_pos)
			var color: Color = _get_tile_color(tile)
			draw_rect(Rect2(draw_pos, draw_size), color, true)

	# 绘制玩家位置（白色三角形）
	var player_draw_x: float = float(MAP_SIZE) / 2.0
	var player_draw_y: float = float(MAP_SIZE) / 2.0
	var points: PackedVector2Array = [
		Vector2(player_draw_x, player_draw_y - 6),
		Vector2(player_draw_x - 4, player_draw_y + 4),
		Vector2(player_draw_x + 4, player_draw_y + 4),
	]
	draw_colored_polygon(points, Color.WHITE)

	# 绘制已放置建筑（彩色点）
	var building_sys: BuildingSystem = get_node_or_null("/root/Main/BuildingSystem") as BuildingSystem
	if building_sys:
		var buildings: Array = building_sys.get_all_buildings()
		for b in buildings:
			var b_pos: Vector2 = b.get("position", Vector2.ZERO)
			var dx: float = b_pos.x - player_tile.x
			var dy: float = b_pos.y - player_tile.y
			if abs(dx) <= half_range and abs(dy) <= half_range:
				var bx: float = float(MAP_SIZE) / 2.0 + dx * tile_size
				var by: float = float(MAP_SIZE) / 2.0 + dy * tile_size
				var building: Dictionary = b.get("building", {})
				var b_id: String = building.get("id", "")
				draw_circle(Vector2(bx, by), 2.5, _get_building_dot_color(b_id))

func _get_tile_color(tile: Dictionary) -> Color:
	var tile_type: String = tile.get("type", "unknown")
	match tile_type:
		"grass": return Color(0.25, 0.55, 0.15)
		"dirt": return Color(0.45, 0.35, 0.2)
		"sand": return Color(0.75, 0.7, 0.4)
		"stone": return Color(0.4, 0.4, 0.4)
		"water": return Color(0.15, 0.3, 0.7)
		"snow": return Color(0.85, 0.85, 0.9)
		"swamp": return Color(0.2, 0.35, 0.15)
		_: return Color(0.3, 0.3, 0.3)

func _get_building_dot_color(building_id: String) -> Color:
	match building_id:
		"building.spawn_point": return Color(0.3, 0.8, 0.8)
		"building.chest": return Color(0.7, 0.5, 0.2)
		"building.campfire": return Color(1.0, 0.5, 0.1)
		"building.workbench": return Color(0.5, 0.4, 0.3)
		_: return Color(0.8, 0.8, 0.8)