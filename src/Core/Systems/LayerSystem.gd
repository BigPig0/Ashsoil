extends Node
class_name LayerSystem
## 层级系统
## 管理地形层（0=地面, 1=地表, 2=天空, -1=地下, -N=更深层）

# ============================================================
# Constants
# ============================================================
const LAYER_TERRAIN := 0
const LAYER_SURFACE := 1
const LAYER_SKY := 2
const LAYER_UNDERGROUND := -1

# ============================================================
# State
# ============================================================
var current_layer: int = LAYER_SURFACE
var _layer_entities: Dictionary = {}  # { layer_int: { Vector2: [entity_refs] } }

# ============================================================
# Public API
# ============================================================
func set_layer(layer: int) -> void:
	current_layer = layer
	EventBus.emit("layer_changed", {"layer": layer})

func get_layer_name(layer: int) -> String:
	match layer:
		LAYER_TERRAIN: return "terrain"
		LAYER_SURFACE: return "surface"
		LAYER_SKY: return "sky"
		LAYER_UNDERGROUND: return "underground"
	return "layer_%d" % layer

func register_entity(layer: int, position: Vector2, entity: Node) -> void:
	if not _layer_entities.has(layer):
		_layer_entities[layer] = {}
	if not _layer_entities[layer].has(position):
		_layer_entities[layer][position] = []
	_layer_entities[layer][position].append(entity)

func unregister_entity(layer: int, position: Vector2, entity: Node) -> void:
	if not _layer_entities.has(layer):
		return
	if not _layer_entities[layer].has(position):
		return
	_layer_entities[layer][position].erase(entity)

func get_entities_at(layer: int, position: Vector2) -> Array:
	if not _layer_entities.has(layer):
		return []
	return _layer_entities[layer].get(position, [])

func get_all_entities_in_layer(layer: int) -> Array:
	var result: Array = []
	if not _layer_entities.has(layer):
		return result
	for pos in _layer_entities[layer]:
		result.append_array(_layer_entities[layer][pos])
	return result

func is_valid_layer(layer: int) -> bool:
	return true  # 开放整数层，无限制