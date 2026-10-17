extends Control
class_name LargeMap
## 全屏大地图 - M键打开/关闭
## 显示全部已探索区域，以玩家为中心

const TILE_SIZE: int = 4
const SCROLL_MARGIN: float = 0.25  # 玩家移到屏幕边缘1/4处时滚动

var _player: Player
var _world: World
var _map_system: MapSystem
var _visible: bool = false
var _camera_center: Vector2 = Vector2.ZERO

func _ready() -> void:
	EventBus.subscribe("player_spawned", _on_player_spawned)
	EventBus.subscribe("toggle_map", _on_toggle_map)
	hide()

func _on_player_spawned(player: Node) -> void:
	_player = player as Player
	_world = get_node_or_null("/root/Main/World") as World
	_map_system = get_node_or_null("/root/Main/MapSystem") as MapSystem

func _on_toggle_map(_data = null) -> void:
	_visible = not _visible
	if _visible:
		_camera_center = _player.position if _player else Vector2.ZERO
		show()
	else:
		hide()

func _process(_delta: float) -> void:
	if not _visible or not _player:
		return
	queue_redraw()

func _draw() -> void:
	if not _world or not _player:
		return

	var viewport_size: Vector2 = get_viewport().get_visible_rect().size
	# 半透明背景
	draw_rect(Rect2(Vector2.ZERO, viewport_size), Color(0.0, 0.0, 0.0, 0.7), true)

	# 玩家为中心
	var center: Vector2 = _player.position
	var half_width: int = int(viewport_size.x / 2.0 / TILE_SIZE)
	var half_height: int = int(viewport_size.y / 2.0 / TILE_SIZE)

	var start_tile_x: int = int(center.x / 32.0) - half_width
	var start_tile_y: int = int(center.y / 32.0) - half_height

	for screen_x in range(half_width * 2 + 1):
		for screen_y in range(half_height * 2 + 1):
			var world_x: int = start_tile_x + screen_x
			var world_y: int = start_tile_y + screen_y
			var tile_pos: Vector2 = Vector2(world_x, world_y)

			var draw_x: float = float(screen_x) * TILE_SIZE
			var draw_y: float = float(screen_y) * TILE_SIZE

			# 超出世界边界
			if world_x < 0 or world_y < 0:
				draw_rect(Rect2(draw_x, draw_y, TILE_SIZE, TILE_SIZE), Color(0.0, 0.0, 0.0), true)
				continue

			# 检查是否探索过
			var explored: bool = true
			if _map_system:
				explored = _map_system.is_explored(tile_pos)

			if not explored:
				draw_rect(Rect2(draw_x, draw_y, TILE_SIZE, TILE_SIZE), Color(0.05, 0.05, 0.05), true)
				continue

			var tile: Dictionary = _world.get_tile(tile_pos)
			var color: Color = _get_tile_color(tile)
			draw_rect(Rect2(draw_x, draw_y, TILE_SIZE, TILE_SIZE), color, true)

	# 绘制玩家位置
	var player_screen_x: float = (center.x / 32.0 - start_tile_x) * TILE_SIZE
	var player_screen_y: float = (center.y / 32.0 - start_tile_y) * TILE_SIZE
	var points: PackedVector2Array = [
		Vector2(player_screen_x, player_screen_y - 8),
		Vector2(player_screen_x - 5, player_screen_y + 5),
		Vector2(player_screen_x + 5, player_screen_y + 5),
	]
	draw_colored_polygon(points, Color.WHITE)

	# 绘制建筑和复活点
	var building_sys: BuildingSystem = get_node_or_null("/root/Main/BuildingSystem") as BuildingSystem
	if building_sys:
		var buildings: Array = building_sys.get_all_buildings()
		for b in buildings:
			var b_pos: Vector2 = b.get("position", Vector2.ZERO)
			var bsx: float = (b_pos.x - start_tile_x) * TILE_SIZE
			var bsy: float = (b_pos.y - start_tile_y) * TILE_SIZE
			if bsx >= 0 and bsy >= 0 and bsx < viewport_size.x and bsy < viewport_size.y:
				var building: Dictionary = b.get("building", {})
				var b_id: String = building.get("id", "")
				draw_circle(Vector2(bsx + TILE_SIZE / 2.0, bsy + TILE_SIZE / 2.0), 3.0, _get_building_dot_color(b_id))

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