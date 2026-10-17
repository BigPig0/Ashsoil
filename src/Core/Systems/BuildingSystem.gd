extends Node
class_name BuildingSystem
## 建筑系统
## 管理建筑放置、拆除、交互、功能

# ============================================================
# Signals
# ============================================================
signal building_placed(building_id: String, position: Vector2)
signal building_removed(building_id: String, position: Vector2)
signal building_interacted(building_id: String, position: Vector2)
signal campfire_toggled(position: Vector2, active: bool)

# ============================================================
# State
# ============================================================
var _placed_buildings: Dictionary = {}  # { Vector2(ix,iy): { "id": ..., "data": ..., "layer": ..., "door_open": bool } }
var _chest_storages: Dictionary = {}   # { Vector2: Array[15] } 储物箱数据
var _respawn_points: Array[Vector2] = []  # 复活点位置列表
## §5.3 已建造过的建筑类型集合（用于疲劳期检测：首次建造新类型 = 可感知进步）
var _built_building_types: Dictionary = {}  # { building_id: bool }

# ============================================================
# Public API - Placement
# ============================================================
func can_place(building_id: String, world_pos: Vector2, layer: int = 1) -> bool:
	## 检查是否可以在指定位置放置建筑
	var data: Variant = DataRegistry.get_building(building_id)
	if data == null:
		return false

	# 检查是否已有建筑
	if _placed_buildings.has(world_pos):
		return false

	# 检查是否需要地面
	if data.get("requires_ground", true):
		# 简化：默认允许放置
		pass

	return true

func place_building(building_id: String, world_pos: Vector2, layer: int = 1) -> bool:
	if not can_place(building_id, world_pos, layer):
		return false

	var data: Variant = DataRegistry.get_building(building_id)
	var placed := {
		"id": building_id,
		"data": data.duplicate(true),
		"layer": layer,
		"placed_at": Time.get_unix_time_from_system(),
		"door_open": false
	}
	_placed_buildings[world_pos] = placed

	# 初始化储物箱
	if building_id == "building.chest":
		_chest_storages[world_pos] = []
		_chest_storages[world_pos].resize(15)
		for i in range(15):
			_chest_storages[world_pos][i] = null

	# §5.3 疲劳期检测：首次建造新建筑类型视为"可感知进步"，刷新疲劳计时
	if not _built_building_types.has(building_id):
		_built_building_types[building_id] = true
		ProgressionManager.on_unlock("building:%s" % building_id)

	building_placed.emit(building_id, world_pos)
	EventBus.emit("building_placed", {"building_id": building_id, "position": world_pos, "layer": layer})
	return true

func remove_building(world_pos: Vector2) -> bool:
	if not _placed_buildings.has(world_pos):
		return false
	var building_id: String = _placed_buildings[world_pos]["id"]
	_placed_buildings.erase(world_pos)

	# 清理储物箱
	if building_id == "building.chest":
		_chest_storages.erase(world_pos)

	# 清理复活点
	_respawn_points.erase(world_pos)

	building_removed.emit(building_id, world_pos)
	EventBus.emit("building_removed", {"building_id": building_id, "position": world_pos})
	return true

func interact_building(world_pos: Vector2) -> void:
	if not _placed_buildings.has(world_pos):
		return
	var building_id: String = _placed_buildings[world_pos]["id"]
	building_interacted.emit(building_id, world_pos)
	EventBus.emit("building_interacted", {"building_id": building_id, "position": world_pos})

# ============================================================
# Public API - Query
# ============================================================
func get_building_at(world_pos: Vector2) -> Dictionary:
	return _placed_buildings.get(world_pos, {})

func get_all_buildings() -> Array:
	var result: Array = []
	for pos in _placed_buildings:
		result.append({
			"position": pos,
			"building": _placed_buildings[pos]
		})
	return result

func get_buildings_by_category(category: String) -> Array:
	var result: Array = []
	for pos in _placed_buildings:
		var b: Dictionary = _placed_buildings[pos]
		var cat: String = b.get("data", {}).get("category", "")
		if cat == category:
			result.append({"position": pos, "building": b})
	return result

func get_building_count() -> int:
	return _placed_buildings.size()

func get_nearest_building(from_pos: Vector2, radius: int = 2) -> Dictionary:
	## 获取指定位置附近最近的建筑
	var nearest_dist: float = radius + 1.0
	var nearest: Dictionary = {}
	for pos in _placed_buildings:
		var dist: float = from_pos.distance_to(pos)
		if dist <= radius and dist < nearest_dist:
			nearest_dist = dist
			nearest = {
				"id": _placed_buildings[pos].get("id", ""),
				"position": pos,
				"data": _placed_buildings[pos]
			}
	return nearest

func is_near_workbench(player_pos: Vector2, radius: int = 2) -> bool:
	## 检查玩家是否在工作台附近
	for pos in _placed_buildings:
		if _placed_buildings[pos].get("id") == "building.workbench":
			if player_pos.distance_to(pos * 32.0 + Vector2(16, 16)) <= radius * 32.0:
				return true
	return false

func is_near_campfire(player_pos: Vector2, radius: int = 3) -> bool:
	## 检查玩家是否在篝火附近
	for pos in _placed_buildings:
		if _placed_buildings[pos].get("id") == "building.campfire":
			if player_pos.distance_to(pos * 32.0 + Vector2(16, 16)) <= radius * 32.0:
				return true
	return false

func get_all_campfires() -> Array[Vector2]:
	## 获取所有篝火位置
	var result: Array[Vector2] = []
	for pos in _placed_buildings:
		if _placed_buildings[pos].get("id") == "building.campfire":
			result.append(pos)
	return result

# ============================================================
# Public API - Door
# ============================================================
func toggle_door(world_pos: Vector2) -> void:
	## 开关门
	if not _placed_buildings.has(world_pos):
		return
	var building: Dictionary = _placed_buildings[world_pos]
	if building.get("id") != "building.door":
		return
	var is_open: bool = building.get("door_open", false)
	building["door_open"] = not is_open
	# 开门时取消阻挡，关门时恢复阻挡
	var data: Dictionary = building.get("data", {})
	if not is_open:
		data["blocks_movement"] = false
		data["blocks_vision"] = false
	else:
		data["blocks_movement"] = true
		data["blocks_vision"] = true
	building["data"] = data

func is_door_open(world_pos: Vector2) -> bool:
	## 检查门是否开启
	if not _placed_buildings.has(world_pos):
		return false
	return _placed_buildings[world_pos].get("door_open", false)

# ============================================================
# Public API - Chest Storage
# ============================================================
func get_chest_storage(world_pos: Vector2) -> Array:
	## 获取储物箱存储数据
	if not _chest_storages.has(world_pos):
		return []
	return _chest_storages[world_pos]

func set_chest_storage(world_pos: Vector2, data: Array) -> void:
	_chest_storages[world_pos] = data

# ============================================================
# Public API - Respawn
# ============================================================
func add_respawn_point(world_pos: Vector2) -> void:
	if world_pos not in _respawn_points:
		_respawn_points.append(world_pos)

func remove_respawn_point(world_pos: Vector2) -> void:
	_respawn_points.erase(world_pos)

func get_respawn_points() -> Array[Vector2]:
	return _respawn_points