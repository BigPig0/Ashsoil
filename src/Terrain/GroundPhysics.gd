extends Node
class_name GroundPhysics
## 地面/支撑物理：地形升降联动树木/矿物/建筑/物品/单位，堆叠物品失去支撑后下落，单位被抬升地面顶起
## 参数来自 worldgen.placement.support（gravity/snap_epsilon）；地形编辑通过 TerrainWorld.terrain_region_edited 通知

var terrain_world: TerrainWorld = null
var gravity: float = 22.0
var snap_epsilon: float = 0.06

var _active: Dictionary = {}			## instance_id -> {node, vy}：正在下落的支撑实体
var _pending_regions: Array = []		## [{center, radius}]：待处理的支撑刷新区域


func _ready() -> void:
	var cfg_v = DataRegistry.get_data("worldgen", "worldgen.placement")
	if cfg_v is Dictionary and (cfg_v as Dictionary).get("support", {}) is Dictionary:
		var sup: Dictionary = (cfg_v as Dictionary).get("support", {})
		gravity = maxf(float(sup.get("gravity", gravity)), 1.0)
		snap_epsilon = maxf(float(sup.get("snap_epsilon", snap_epsilon)), 0.005)


func notify_region(center: Vector3, radius: float) -> void:
	## 标记区域：稍后物理帧刷新区域内实体支撑（留 1 帧让 queue_free 节点碰撞真正移除）
	_pending_regions.append({"center": center, "radius": maxf(radius, 0.5), "delay": 2})


func _physics_process(delta: float) -> void:
	if not _pending_regions.is_empty():
		var pending: Array = _pending_regions
		_pending_regions = []
		for reg in pending:
			var delay: int = int(reg.get("delay", 0)) - 1
			if delay > 0:
				reg["delay"] = delay
				_pending_regions.append(reg)
				continue
			refresh_region(reg.get("center", Vector3.ZERO), float(reg.get("radius", 2.0)))
	if _active.is_empty():
		return
	var ids: Array = _active.keys()
	for id in ids:
		if not _active.has(id):
			continue
		var st: Dictionary = _active[id]
		var node = st.get("node", null)
		if node == null or not is_instance_valid(node) or (node is Node3D and (node as Node3D).is_queued_for_deletion()):
			_active.erase(id)
			continue
		if not (node is Node3D):
			_active.erase(id)
			continue
		var node3: Node3D = node as Node3D
		var vy: float = float(st.get("vy", 0.0)) - gravity * delta
		st["vy"] = vy
		var pos: Vector3 = node3.global_position
		var new_y: float = pos.y + vy * delta
		var support_y: float = _support_y_for(node3, pos)
		if new_y <= support_y + 0.002:
			pos.y = support_y
			node3.global_position = pos
			_active.erase(id)
		else:
			pos.y = new_y
			node3.global_position = pos
		_refresh_dependents_above(node3)


func refresh_region(center: Vector3, radius: float) -> void:
	## 刷新区域内实体支撑：① 地形锚定实体（建筑/采集物/篝火）② 单位抬升 ③ 物品射线支撑
	if terrain_world == null:
		return
	var grounded: Array = []
	var supported: Array = []
	var units: Array = []
	var reach: float = maxf(radius, 0.5) + 6.0
	var reach_sq: float = reach * reach
	for group in ["world_props", "buildings3d"]:
		for node in get_tree().get_nodes_in_group(group):
			if not (node is Node3D) or (node as Node3D).is_queued_for_deletion():
				continue
			if not (node is BuildingProp or node is WorldProp or node is CampfireProp):
				continue
			if _flat_d2((node as Node3D).global_position, center) <= reach_sq:
				grounded.append(node as Node3D)
	for group in ["placed_items3d", "item_pickups"]:
		for node in get_tree().get_nodes_in_group(group):
			if not (node is Node3D) or (node as Node3D).is_queued_for_deletion():
				continue
			if _flat_d2((node as Node3D).global_position, center) <= reach_sq:
				supported.append(node as Node3D)
	var p: Node = get_tree().get_first_node_in_group("player")
	if p is Node3D and is_instance_valid(p) and not (p as Node3D).is_queued_for_deletion() \
			and _flat_d2((p as Node3D).global_position, center) <= reach_sq:
		units.append(p as Node3D)
	for node in get_tree().get_nodes_in_group("npc3d"):
		if not (node is Node3D) or (node as Node3D).is_queued_for_deletion():
			continue
		if _flat_d2((node as Node3D).global_position, center) <= reach_sq:
			units.append(node as Node3D)
	# 先让锚定地形实体升降/开始下落，再抬升单位，最后刷新依赖表面的物品
	for node in grounded:
		_sync_anchored(node)
	for node in units:
		_lift_unit(node)
	for node in supported:
		_sync_supported(node)


func _flat_d2(a: Vector3, b: Vector3) -> float:
	var dx: float = a.x - b.x
	var dz: float = a.z - b.z
	return dx * dx + dz * dz


func _sync_anchored(node: Node3D) -> void:
	if terrain_world == null:
		return
	var pos: Vector3 = node.global_position
	var support_y: float = terrain_world.get_height(pos.x, pos.z)
	_apply_support(node, support_y)


func _sync_supported(node: Node3D) -> void:
	var pos: Vector3 = node.global_position
	var support_y: float = _support_y_for(node, pos)
	_apply_support(node, support_y)


func _apply_support(node: Node3D, support_y: float) -> void:
	var pos: Vector3 = node.global_position
	var id: int = node.get_instance_id()
	var diff: float = support_y - pos.y
	if diff > snap_epsilon:
		pos.y = support_y
		node.global_position = pos
		_active.erase(id)
		if node is BuildingProp or node is PlacedItemProp or node is ItemPickup:
			_lift_stacked_above(node, diff)
		_refresh_dependents_above(node)
	elif diff < -snap_epsilon:
		if not _active.has(id):
			_active[id] = {"node": node, "vy": 0.0}
	else:
		if absf(diff) > 0.001:
			pos.y = support_y
			node.global_position = pos
		_active.erase(id)


func detach_wall_mounted(center: Vector3, radius: float) -> void:
	## 支撑建筑/墙被拆或消失：附近斜插墙面的物品脱离墙面参与下落
	var r2: float = maxf(radius, 1.0) * maxf(radius, 1.0)
	for node in get_tree().get_nodes_in_group("placed_items3d"):
		if not (node is PlacedItemProp):
			continue
		var pip: PlacedItemProp = node as PlacedItemProp
		if pip.wall_mounted and _flat_d2(pip.global_position, center) <= r2:
			pip.wall_mounted = false


func _support_y_for(node: Node3D, pos: Vector3) -> float:
	if node is PlacedItemProp and (node as PlacedItemProp).wall_mounted:
		return pos.y
	if terrain_world == null:
		return pos.y
	if node is WorldProp or node is BuildingProp or node is CampfireProp:
		return terrain_world.get_height(pos.x, pos.z)
	var terrain_h: float = terrain_world.get_height(pos.x, pos.z)
	if node.get_world_3d() == null:
		return terrain_h
	var space: PhysicsDirectSpaceState3D = node.get_world_3d().direct_space_state
	if space == null:
		return terrain_h
	var exclude: Array[RID] = []
	if node is CollisionObject3D:
		exclude.append((node as CollisionObject3D).get_rid())
	# 从物体脚底略上方往下打，避免把上方堆叠物误判为下方物体的支撑
	var from_y: float = pos.y + 0.5
	var hit_y: float = terrain_h
	var from: Vector3 = Vector3(pos.x, from_y, pos.z)
	var to: Vector3 = Vector3(pos.x, pos.y - 160.0, pos.z)
	for _attempt in 5:
		var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(from, to, 1, exclude)
		var hit: Dictionary = space.intersect_ray(query)
		if hit.is_empty():
			break
		var col = hit.get("collider")
		if col is Player3D or col is NPC3D:
			# 单位和树木/矿物不作为物品支撑面（避免物品挂在树冠/单位头顶）
			if col is CollisionObject3D:
				var rid: RID = (col as CollisionObject3D).get_rid()
				if not exclude.has(rid):
					exclude.append(rid)
			continue
		hit_y = maxf(hit_y, float((hit["position"] as Vector3).y))
		break
	return hit_y


func _lift_unit(node: Node3D) -> void:
	if terrain_world == null:
		return
	var pos: Vector3 = node.global_position
	var terrain_h: float = terrain_world.get_height(pos.x, pos.z)
	var support_y: float = terrain_h
	if node.get_world_3d() != null and node.get_world_3d().direct_space_state != null:
		var space: PhysicsDirectSpaceState3D = node.get_world_3d().direct_space_state
		var exclude: Array[RID] = []
		if node is CollisionObject3D:
			exclude.append((node as CollisionObject3D).get_rid())
		var from_y: float = maxf(pos.y, terrain_h) + 3.0
		var from: Vector3 = Vector3(pos.x, from_y, pos.z)
		var to: Vector3 = Vector3(pos.x, from_y - 160.0, pos.z)
		for _attempt in 5:
			var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(from, to, 1, exclude)
			var hit: Dictionary = space.intersect_ray(query)
			if hit.is_empty():
				break
			var col = hit.get("collider")
			if col is Player3D or col is NPC3D:
				if col is CollisionObject3D:
					var rid: RID = (col as CollisionObject3D).get_rid()
					if not exclude.has(rid):
						exclude.append(rid)
				continue
			support_y = maxf(support_y, float((hit["position"] as Vector3).y))
			break
	if support_y > pos.y + 0.05:
		pos.y = support_y
		node.global_position = pos
		if node is CharacterBody3D and (node as CharacterBody3D).velocity.y < 0.0:
			(node as CharacterBody3D).velocity.y = 0.0


func _lift_stacked_above(support_node: Node3D, delta_y: float) -> void:
	## 支撑面被地形抬起时，把其上方堆叠的物品同步抬升相同高度（保持相对堆叠）
	if delta_y <= 0.0 or not is_instance_valid(support_node):
		return
	var sp: Vector3 = support_node.global_position
	var radius: float = 1.4
	if support_node is BuildingProp:
		var foot: Vector2 = BuildingProp.footprint((support_node as BuildingProp).building_data)
		radius = maxf(foot.x, foot.y) * 0.65 + 1.2
	var radius_sq: float = radius * radius
	for group in ["placed_items3d", "item_pickups"]:
		for node in get_tree().get_nodes_in_group(group):
			if not (node is Node3D) or node == support_node or (node as Node3D).is_queued_for_deletion():
				continue
			var n3: Node3D = node as Node3D
			var np: Vector3 = n3.global_position
			if np.y < sp.y - 0.15:
				continue
			if _flat_d2(np, sp) <= radius_sq:
				np.y += delta_y
				n3.global_position = np


func _refresh_dependents_above(support_node: Node3D) -> void:
	if not is_instance_valid(support_node) or support_node.is_queued_for_deletion():
		return
	var sp: Vector3 = support_node.global_position
	var radius: float = 1.4
	if support_node is BuildingProp:
		var foot: Vector2 = BuildingProp.footprint((support_node as BuildingProp).building_data)
		radius = maxf(foot.x, foot.y) * 0.65 + 1.2
	var radius_sq: float = radius * radius
	for group in ["placed_items3d", "item_pickups"]:
		for node in get_tree().get_nodes_in_group(group):
			if not (node is Node3D) or node == support_node or (node as Node3D).is_queued_for_deletion():
				continue
			var n3: Node3D = node as Node3D
			var np: Vector3 = n3.global_position
			if np.y < sp.y - 0.15:
				continue
			if _flat_d2(np, sp) <= radius_sq:
				_sync_supported(n3)
