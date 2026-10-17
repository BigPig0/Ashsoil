extends Node
class_name Chunk
## 区块
## 管理一个CHUNK_SIZE×CHUNK_SIZE区域的地形数据

var chunk_position: Vector2
var tiles: Dictionary = {}  # { Vector2(world_x, world_y): tile_data }

func init(pos: Vector2, tile_data: Dictionary) -> void:
	chunk_position = pos
	tiles = tile_data

func get_tile(world_pos: Vector2) -> Dictionary:
	return tiles.get(world_pos, {})

func set_tile(world_pos: Vector2, data: Dictionary) -> void:
	tiles[world_pos] = data

func has_tile(world_pos: Vector2) -> bool:
	return tiles.has(world_pos)

func get_tile_count() -> int:
	return tiles.size()