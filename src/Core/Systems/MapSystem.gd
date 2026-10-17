extends Node
class_name MapSystem
## 地图系统
## 管理战争迷雾、探索、小地图

# ============================================================
# Signals
# ============================================================
signal tile_explored(position: Vector2)
signal map_revealed

# ============================================================
# State
# ============================================================
var _explored_tiles: Dictionary = {}   # { Vector2(ix,iy): true }
var _fog_of_war: bool = true
var _explore_radius: int = 5           # 玩家周围探索半径（格）

# ============================================================
# Public API
# ============================================================
func set_fog_of_war(enabled: bool) -> void:
	_fog_of_war = enabled

func is_fog_enabled() -> bool:
	return _fog_of_war

func explore_tile(world_pos: Vector2) -> void:
	if _explored_tiles.has(world_pos):
		return
	_explored_tiles[world_pos] = true
	tile_explored.emit(world_pos)

func is_explored(world_pos: Vector2) -> bool:
	if not _fog_of_war:
		return true
	return _explored_tiles.has(world_pos)

func explore_radius(center: Vector2, radius: int = -1) -> void:
	if radius < 0:
		radius = _explore_radius
	var ix := int(center.x)
	var iy := int(center.y)
	for dx in range(-radius, radius + 1):
		for dy in range(-radius, radius + 1):
			if dx * dx + dy * dy <= radius * radius:
				explore_tile(Vector2(ix + dx, iy + dy))

func reveal_all() -> void:
	_fog_of_war = false
	map_revealed.emit()

func reset_fog() -> void:
	_explored_tiles.clear()
	_fog_of_war = true

func get_explored_count() -> int:
	return _explored_tiles.size()