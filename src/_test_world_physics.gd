extends Node
## 放置条件 / 支撑物理 / 投射物碰撞回归：
## ① 建筑放置需地面且未占；小幅不平自动填平；陡坡拒绝
## ② 物品可放任意朝上表面（桌面/屋内），不受建筑网格/坡度限制
## ③ 地形下降/抬升带动树木、矿物、建筑、物品、单位；堆叠物品/单位失去支撑下落
## ④ 投射物遇到墙壁/树木/矿石/物品触发碰撞并结束（aoe 爆炸）

var _main: Main3D = null
var _player: Player3D = null
var _fails: int = 0
var _impacts: Array = []
var _arena_center: Vector3 = Vector3.ZERO
var _arena_h: float = 0.0


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		print("PASS  %s %s" % [name, detail])
	else:
		_fails += 1
		print("FAIL  %s %s" % [name, detail])


func _ready() -> void:
	SaveSystem.use_test_storage("world_physics")
	EventBus.subscribe("mods_loaded", _on_mods_loaded)
	EventBus.subscribe("projectile_impact", _on_projectile_impact)


func _on_projectile_impact(info) -> void:
	if info is Dictionary:
		_impacts.append(info)


func _on_mods_loaded(_data = null) -> void:
	EventBus.unsubscribe("mods_loaded", _on_mods_loaded)
	SaveSystem.save_character({
		"char_id": "char_phys_test", "name": "物理测试", "created_at": 1,
		"appearance": {}, "attributes": {"strength": 10, "agility": 10, "speed": 10}, "skills": [],
	})
	SaveSystem.save_world_meta("world_phys_test", {
		"world_name": "物理测试世界", "seed": 61, "created_at": 1,
		"last_played_at": 1, "game_day": 1, "difficulty": 1, "world_size": [256, 256],
	})
	GameManager.current_character = SaveSystem.load_character("char_phys_test")
	GameManager.current_world_meta = SaveSystem.load_world_meta("world_phys_test")
	GameManager.current_world_meta["world_id"] = "world_phys_test"
	_main = Main3D.new()
	add_child(_main)
	for i in 15:
		await get_tree().process_frame
	await _run_checks()
	print("RESULT world_physics fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _find_high_flat() -> Vector3:
	var tw: TerrainWorld = _main.terrain_world
	for wz in range(20, 236, 4):
		for wx in range(20, 236, 4):
			var h: float = tw.get_base_height(wx, wz)
			if h < TerrainWorld.SEA_LEVEL + 5.0 or h > TerrainWorld.SEA_LEVEL + 12.0:
				continue
			var flat: bool = true
			for off in [Vector2(4, 0), Vector2(-4, 0), Vector2(0, 4), Vector2(0, -4), Vector2(4, 4), Vector2(-4, -4)]:
				if absf(tw.get_base_height(int(wx + off.x), int(wz + off.y)) - h) > 0.35:
					flat = false
					break
			if flat:
				return Vector3(float(wx) + 0.5, h, float(wz) + 0.5)
	return Vector3.ZERO


func _ensure_chunks(pos: Vector3, radius: float) -> void:
	var tw: TerrainWorld = _main.terrain_world
	var x0: int = int(floor((pos.x - radius) / float(TerrainWorld.CHUNK_SIZE)))
	var x1: int = int(floor((pos.x + radius) / float(TerrainWorld.CHUNK_SIZE)))
	var z0: int = int(floor((pos.z - radius) / float(TerrainWorld.CHUNK_SIZE)))
	var z1: int = int(floor((pos.z + radius) / float(TerrainWorld.CHUNK_SIZE)))
	for cz in range(z0, z1 + 1):
		for cx in range(x0, x1 + 1):
			tw.create_chunk(Vector2i(cx, cz))


func _clear_area(center: Vector3, radius: float) -> void:
	var r2: float = radius * radius
	for group in ["world_props", "buildings3d", "placed_items3d", "item_pickups", "npc3d"]:
		for node in get_tree().get_nodes_in_group(group):
			if not (node is Node3D):
				continue
			var n3: Node3D = node as Node3D
			var dx: float = n3.global_position.x - center.x
			var dz: float = n3.global_position.z - center.z
			if dx * dx + dz * dz > r2:
				continue
			if n3 is BuildingProp and _main.map_grid != null:
				var bp: BuildingProp = n3 as BuildingProp
				_main.map_grid.free_cells(_main.building_cells_for(bp.global_position, bp.building_data, bp.rotation.y))
			elif n3 is WorldProp and _main.map_grid != null:
				var wp: WorldProp = n3 as WorldProp
				if wp.kind == WorldProp.Kind.PLOT:
					_main.map_grid.free_cells(_main.building_cells_for(wp.global_position, {"size": [1, 1]}, 0.0))
			n3.queue_free()


func _set_cell_corners(center_xz: Vector2, values: Array) -> Vector2i:
	var tw: TerrainWorld = _main.terrain_world
	var ix: int = int(floor(center_xz.x))
	var iz: int = int(floor(center_xz.y))
	var coords: Vector2i = Vector2i(int(floor(float(ix) / float(TerrainWorld.CHUNK_SIZE))),
		int(floor(float(iz) / float(TerrainWorld.CHUNK_SIZE))))
	var chunk: TerrainChunk = tw.get_chunk(coords)
	if chunk == null:
		chunk = tw.create_chunk(coords)
	if chunk == null:
		return coords
	var lx: int = ix - coords.x * TerrainWorld.CHUNK_SIZE
	var lz: int = iz - coords.y * TerrainWorld.CHUNK_SIZE
	chunk.set_height_local(lx, lz, float(values[0]))
	chunk.set_height_local(lx + 1, lz, float(values[1]))
	chunk.set_height_local(lx, lz + 1, float(values[2]))
	chunk.set_height_local(lx + 1, lz + 1, float(values[3]))
	chunk.rebuild_mesh()
	return coords


func _vertex_height(wx: int, wz: int) -> float:
	var tw: TerrainWorld = _main.terrain_world
	var coords: Vector2i = Vector2i(int(floor(float(wx) / float(TerrainWorld.CHUNK_SIZE))),
		int(floor(float(wz) / float(TerrainWorld.CHUNK_SIZE))))
	var chunk: TerrainChunk = tw.get_chunk(coords)
	if chunk == null:
		return tw.get_height(float(wx), float(wz))
	return chunk.get_height_local(wx - coords.x * TerrainWorld.CHUNK_SIZE, wz - coords.y * TerrainWorld.CHUNK_SIZE)


func _find_item_near(item_id: String, pos: Vector3, max_dist: float = 2.0) -> PlacedItemProp:
	for node in get_tree().get_nodes_in_group("placed_items3d"):
		if node is PlacedItemProp and str((node as PlacedItemProp).item_data.get("id", "")) == item_id:
			if (node as Node3D).global_position.distance_to(pos) <= max_dist:
				return node as PlacedItemProp
	return null


func _select_torch_hotbar(quantity: int = 3) -> void:
	var torch_item: Dictionary = DataRegistry.get_item("item.torch").duplicate(true)
	torch_item["quantity"] = quantity
	_player.inv.hotbar[0] = torch_item
	_player.inv.hotbar_index = 0
	_player.hotbar_changed.emit(0)


func _spawn_projectile_at_target(target_pos: Vector3, hit_y: float, source: Node3D) -> Projectile3D:
	var proj: Projectile3D = Projectile3D.new()
	proj.mesh_shape = "bolt"
	proj.setup_forward(source, 5.0, 24.0, 6.0, 0.15, Color(1, 0.8, 0.2), Vector3(1, 0, 0))
	proj.global_position = Vector3(target_pos.x - 2.5, hit_y, target_pos.z)
	_main.add_child(proj)
	return proj


func _run_checks() -> void:
	_player = _main.player
	var tw: TerrainWorld = _main.terrain_world
	var spot: Vector3 = _find_high_flat()
	_check("high flat test area found", spot != Vector3.ZERO, str(spot))
	if spot == Vector3.ZERO:
		return
	_ensure_chunks(spot, 20.0)
	var arena_h: float = tw.get_height(spot.x, spot.z)
	tw.flatten_rect(Vector3(spot.x, 0.0, spot.z), Vector2(26.0, 26.0), 0.0, arena_h, 1.5)
	_main._world_flags["region_done:%d,%d" % [int(floor(spot.x / 32.0)), int(floor(spot.z / 32.0))]] = true
	_player.global_position = Vector3(spot.x, arena_h + 0.8, spot.z - 3.0)
	_player.velocity = Vector3.ZERO
	await get_tree().physics_frame
	await get_tree().physics_frame
	_clear_area(spot, 18.0)
	await get_tree().process_frame
	await get_tree().physics_frame
	_arena_center = spot
	_arena_h = arena_h
	_check("arena flattened", absf(tw.get_height(spot.x + 6.0, spot.z + 6.0) - arena_h) < 0.05,
		"h=%.2f arena=%.2f" % [tw.get_height(spot.x + 6.0, spot.z + 6.0), arena_h])

	# ① 建筑放置：小幅不平 → 自动填平；建筑需未被单位/建筑占据；陡坡拒绝
	var wall_data: Dictionary = DataRegistry.get_data("buildings", "building.wall").duplicate(true)
	var bump_center: Vector2 = Vector2(spot.x + 9.0, spot.z)
	var cell_pos: Vector3 = Vector3(bump_center.x, arena_h, bump_center.y)
	_set_cell_corners(bump_center, [arena_h - 0.25, arena_h + 0.25, arena_h + 0.2, arena_h - 0.2])
	var can_slight: bool = _main._can_place_at(cell_pos, wall_data, 0.0)
	var wall_placed: BuildingProp = _main._spawn_building_entity(wall_data, cell_pos, 0.0) as BuildingProp
	await get_tree().physics_frame
	var cix: int = int(floor(bump_center.x))
	var ciz: int = int(floor(bump_center.y))
	var corner_h0: float = _vertex_height(cix, ciz)
	var corner_h1: float = _vertex_height(cix + 1, ciz)
	var corner_h2: float = _vertex_height(cix, ciz + 1)
	var corner_h3: float = _vertex_height(cix + 1, ciz + 1)
	var h_spread: float = maxf(maxf(corner_h0, corner_h1), maxf(corner_h2, corner_h3)) \
		- minf(minf(corner_h0, corner_h1), minf(corner_h2, corner_h3))
	_check("slightly uneven ground accepted and auto-flattened", can_slight and wall_placed != null
		and h_spread < 0.05 and absf(wall_placed.global_position.y - corner_h0) < 0.08,
		"can=%s spread=%.3f y=%.2f h=%.2f" % [str(can_slight), h_spread,
			wall_placed.global_position.y if wall_placed != null else -99.0, corner_h0])
	_check("placed building occupies cell", _main.map_grid.is_occupied(_main.map_grid.world_to_cell(cell_pos)), "")
	# 已有建筑占据 → 不可再放
	_check("building cannot overlap existing building", not _main._can_place_at(cell_pos, wall_data, 0.0), "")
	# 单位占据 → 不可放置建筑
	var unit_cell: Vector3 = Vector3(spot.x + 6.5, arena_h, spot.z + 3.5)
	_player.global_position = Vector3(unit_cell.x, tw.get_height(unit_cell.x, unit_cell.z) + 0.5, unit_cell.z)
	await get_tree().physics_frame
	_check("building cannot be placed on unit", not _main._can_place_at(unit_cell, wall_data, 0.0), "")
	_player.global_position = Vector3(spot.x, arena_h + 0.8, spot.z - 3.0)
	# 陡坡 → 拒绝
	var steep_center: Vector2 = Vector2(spot.x + 9.0, spot.z + 3.0)
	_set_cell_corners(steep_center, [arena_h, arena_h + 3.0, arena_h, arena_h + 3.0])
	_check("steep ground rejected for building", not _main._can_place_at(Vector3(steep_center.x, arena_h, steep_center.y), wall_data, 0.0), "")

	# ② 物品放置：任意朝上表面（桌面/屋内），与建筑条件区分
	_check("item can be placed on wall surface (slanted torch)", _main._can_place_item_surface(Vector3(spot.x, arena_h, spot.z), Vector3.RIGHT), "")
	_check("item surface rule rejects downward ceiling", not _main._can_place_item_surface(Vector3(spot.x, arena_h, spot.z), Vector3.DOWN), "")
	_check("item surface rule accepts up surface", _main._can_place_item_surface(Vector3(spot.x, arena_h, spot.z), Vector3.UP), "")
	var table_data: Dictionary = DataRegistry.get_data("buildings", "building.workbench").duplicate(true)
	var table_pos: Vector3 = Vector3(spot.x + 7.0, arena_h, spot.z + 7.5)
	var table: BuildingProp = _main._spawn_building_entity(table_data, table_pos, 0.0) as BuildingProp
	await get_tree().physics_frame
	var table_top: float = table.global_position.y + 1.4
	_select_torch_hotbar(3)
	await get_tree().process_frame
	_main._refresh_held_place_ghost()
	_check("item ghost preview hides footprint square", _main._held_place_ghost != null
		and not _main._held_place_ghost.is_footprint_visible(), "")
	_main._held_place_pos = Vector3(table.global_position.x, table_top + 0.02, table.global_position.z - 0.45)
	_main._held_place_valid = true
	_main._place_held_placeable()
	await get_tree().process_frame
	var torch_on_table: PlacedItemProp = _find_item_near("item.torch", Vector3(table.global_position.x, table_top, table.global_position.z - 0.45), 0.8)
	_check("item placed on table surface (not terrain height)", torch_on_table != null
		and torch_on_table.global_position.y > arena_h + 1.2,
		"y=%.2f top=%.2f" % [torch_on_table.global_position.y if torch_on_table != null else -1.0, table_top])
	# 火把斜插墙面：墙面法线可放置、虚影/实体按倾角朝向、挂墙不落
	var wall_torch_point: Vector3 = Vector3(wall_placed.global_position.x + 0.55, wall_placed.global_position.y + 0.9, wall_placed.global_position.z)
	_select_torch_hotbar(3)
	await get_tree().process_frame
	_main._refresh_held_place_ghost()
	var item_cfg_dbg: Dictionary = _main._item_placement_cfg()
	var wall_basis: Basis = _main._item_surface_basis(Vector3.RIGHT, item_cfg_dbg)
	_main._held_place_pos = wall_torch_point
	_main._held_place_basis = wall_basis
	_main._held_place_wall_mounted = true
	_main._held_place_valid = true
	_main._place_held_placeable()
	await get_tree().process_frame
	var wall_torch: PlacedItemProp = _find_item_near("item.torch", wall_torch_point, 0.8)
	var wall_torch_y0: float = wall_torch.global_position.y if wall_torch != null else -999.0
	_main.ground_physics.notify_region(wall_torch_point, 2.0)
	for i in 20:
		await get_tree().physics_frame
	_check("torch can slant-insert into wall and stays mounted", wall_torch != null and wall_torch.wall_mounted
		and wall_torch.global_transform.basis.y.y < 0.95 and wall_torch.global_transform.basis.y.x > 0.1
		and absf(wall_torch.global_position.y - wall_torch_y0) < 0.08,
		"mounted=%s basis_y=%s y=%.2f→%.2f" % [str(wall_torch.wall_mounted if wall_torch != null else false),
			str(wall_torch.global_transform.basis.y) if wall_torch != null else "?", wall_torch_y0,
			wall_torch.global_position.y if wall_torch != null else -999.0])
	# 屋内地面放置
	var house_data: Dictionary = DataRegistry.get_data("buildings", "building.house").duplicate(true)
	var house_pos: Vector3 = Vector3(spot.x - 7.0, arena_h, spot.z + 7.5)
	var house: BuildingProp = _main._spawn_building_entity(house_data, house_pos, 0.0) as BuildingProp
	await get_tree().physics_frame
	var inside_pos: Vector3 = Vector3(house.global_position.x, tw.get_height(house.global_position.x, house.global_position.z) + 0.02, house.global_position.z)
	_check("item surface rule allows inside house floor", _main._can_place_item_surface(inside_pos, Vector3.UP), "")
	_select_torch_hotbar(3)
	await get_tree().process_frame
	_main._refresh_held_place_ghost()
	_main._held_place_pos = inside_pos
	_main._held_place_valid = true
	_main._place_held_placeable()
	await get_tree().process_frame
	var torch_inside: PlacedItemProp = _find_item_near("item.torch", inside_pos, 0.8)
	_check("item placed inside house", torch_inside != null
		and absf(torch_inside.global_position.x - house.global_position.x) < 1.0
		and absf(torch_inside.global_position.z - house.global_position.z) < 1.0,
		str(torch_inside.global_position) if torch_inside != null else "none")

	# ③ 堆叠：物品在平台上、单位站在平台上；支撑消失后上方的往下掉
	var stack_table_pos: Vector3 = Vector3(spot.x + 7.0, arena_h, spot.z - 7.5)
	var stack_table: BuildingProp = _main._spawn_building_entity(table_data, stack_table_pos, 0.0) as BuildingProp
	await get_tree().physics_frame
	var stack_top: float = stack_table.global_position.y + 1.4
	var stacked_torch: PlacedItemProp = PlacedItemProp.new()
	var torch_item_data: Dictionary = DataRegistry.get_item("item.torch").duplicate(true)
	torch_item_data["quantity"] = 1
	stacked_torch.setup(torch_item_data)
	_main.add_child(stacked_torch)
	stacked_torch.global_position = Vector3(stack_table.global_position.x - 0.45, stack_top + 0.02, stack_table.global_position.z)
	await get_tree().physics_frame
	_main.ground_physics.notify_region(stack_table.global_position, 3.0)
	for i in 12:
		await get_tree().physics_frame
	_check("item settles on platform top", absf(stacked_torch.global_position.y - stack_top) < 0.12,
		"y=%.2f top=%.2f" % [stacked_torch.global_position.y, stack_top])
	# 单位站在平台上
	_player.global_position = Vector3(stack_table.global_position.x + 0.4, stack_top + 0.25, stack_table.global_position.z)
	_player.velocity = Vector3.ZERO
	for i in 20:
		await get_tree().physics_frame
	var player_on_platform_y: float = _player.global_position.y
	_check("unit stands on platform", absf(player_on_platform_y - stack_top) < 0.35,
		"player_y=%.2f top=%.2f" % [player_on_platform_y, stack_top])
	# 拆掉平台：上方物品与单位都下落
	stack_table.hit_by_tool([{"attack_type": "mine"}], 9999.0, _player)
	for i in 90:
		await get_tree().physics_frame
	var ground_y: float = tw.get_height(stack_table_pos.x, stack_table_pos.z)
	_check("stacked item falls after platform removed", stacked_torch.global_position.y < ground_y + 0.4,
		"y=%.2f ground=%.2f" % [stacked_torch.global_position.y, ground_y])
	_check("unit on platform falls after support removed", absf(_player.global_position.y - ground_y) < 0.6,
		"player_y=%.2f ground=%.2f" % [_player.global_position.y, ground_y])
	# 物品叠物品：下方移除上方下落
	var lower_pos: Vector3 = Vector3(spot.x + 4.0, tw.get_height(spot.x + 4.0, spot.z - 7.0), spot.z - 7.0)
	var lower_torch: PlacedItemProp = PlacedItemProp.new()
	lower_torch.setup(torch_item_data.duplicate(true))
	lower_torch.destroyed.connect(_main._on_placed_item_destroyed)
	_main.add_child(lower_torch)
	lower_torch.global_position = lower_pos
	var upper_torch: PlacedItemProp = PlacedItemProp.new()
	upper_torch.setup(torch_item_data.duplicate(true))
	_main.add_child(upper_torch)
	upper_torch.global_position = lower_pos + Vector3(0.0, 0.62, 0.0)
	await get_tree().physics_frame
	_main.ground_physics.notify_region(lower_pos, 2.0)
	for i in 15:
		await get_tree().physics_frame
	var upper_on_lower_y: float = upper_torch.global_position.y
	lower_torch.hit_by_tool([{"attack_type": "harvest"}], 2.0, _player)
	await get_tree().physics_frame
	await get_tree().physics_frame
	# 回收生成的物品小块仍在原处支撑；拾取它后下方支撑才真正消失
	for node in get_tree().get_nodes_in_group("item_pickups"):
		if node is ItemPickup and (node as ItemPickup).global_position.distance_to(lower_pos) < 1.0:
			_main._pickup_item(node as ItemPickup)
			break
	for i in 90:
		await get_tree().physics_frame
	_check("stacked items rest on lower item then fall when removed", upper_on_lower_y > lower_pos.y + 0.4
		and upper_torch.global_position.y < lower_pos.y + 0.35,
		"on_lower=%.2f after=%.2f ground=%.2f" % [upper_on_lower_y, upper_torch.global_position.y, lower_pos.y])

	# ④ 地形下降/抬升联动实体
	var sync_center: Vector3 = Vector3(spot.x, arena_h, spot.z)
	var tree: WorldProp = WorldProp.new()
	tree.setup_object({"id": "object.test_tree", "hp": 20}, WorldProp.Kind.TREE)
	_main.add_child(tree)
	var tree_pos: Vector3 = Vector3(sync_center.x - 2.0, arena_h, sync_center.z - 2.0)
	tree.global_position = tree_pos
	var rock: WorldProp = WorldProp.new()
	rock.setup_object({"id": "object.test_rock", "hp": 20}, WorldProp.Kind.ROCK)
	_main.add_child(rock)
	var rock_pos: Vector3 = Vector3(sync_center.x + 2.0, arena_h, sync_center.z - 2.0)
	rock.global_position = rock_pos
	var sync_wall: BuildingProp = _main._spawn_building_entity(wall_data, Vector3(sync_center.x, arena_h, sync_center.z + 2.0), 0.0) as BuildingProp
	var sync_item: PlacedItemProp = PlacedItemProp.new()
	sync_item.setup(torch_item_data.duplicate(true))
	_main.add_child(sync_item)
	var sync_item_pos: Vector3 = Vector3(sync_center.x + 3.0, arena_h, sync_center.z + 0.5)
	sync_item.global_position = sync_item_pos
	var npc: NPC3D = NPC3D.new()
	npc.setup(DataRegistry.get_data("enemies", "enemy.zombie.normal"), tw, null)
	npc.aggro_range = 0.0
	_main.add_child(npc)
	npc.global_position = Vector3(sync_center.x - 2.0, arena_h + 0.2, sync_center.z + 2.0)
	_player.global_position = Vector3(sync_center.x, arena_h + 0.8, sync_center.z - 4.0)
	_player.velocity = Vector3.ZERO
	await get_tree().physics_frame
	_player.set_physics_process(false)
	_main.ground_physics.notify_region(sync_center, 10.0)
	for i in 8:
		await get_tree().physics_frame
	var base_tree_y: float = tree.global_position.y
	var base_rock_y: float = rock.global_position.y
	var base_wall_y: float = sync_wall.global_position.y
	var base_item_y: float = sync_item.global_position.y
	var base_npc_y: float = npc.global_position.y
	# 下陷 2m
	tw.apply_brush(sync_center, "lower_step", 7.0, 1.0, "", 0.0, 2.0)
	var lowered_h: float = tw.get_height(sync_center.x, sync_center.z)
	await get_tree().physics_frame
	# 恢复玩家物理让它跟着重力下落
	_player.set_physics_process(true)
	for i in 100:
		await get_tree().physics_frame
	var player_lowered_y: float = _player.global_position.y
	_check("terrain lowered", lowered_h < arena_h - 1.5, "h=%.2f" % lowered_h)
	_check("terrain lowering drops tree/rock/building/item/npc/player", tree.global_position.y < base_tree_y - 1.2
		and rock.global_position.y < base_rock_y - 1.2
		and sync_wall.global_position.y < base_wall_y - 1.2
		and sync_item.global_position.y < base_item_y - 1.2
		and npc.global_position.y < base_npc_y - 1.2
		and player_lowered_y < arena_h - 1.2,
		"tree=%.2f rock=%.2f wall=%.2f item=%.2f npc=%.2f player=%.2f target=%.2f" % [
			tree.global_position.y, rock.global_position.y, sync_wall.global_position.y,
			sync_item.global_position.y, npc.global_position.y, player_lowered_y, lowered_h])
	# 抬升 3m：单位/实体被抬起
	tw.apply_brush(sync_center, "raise_step", 7.0, 1.0, "", 0.0, 3.0)
	var raised_h: float = tw.get_height(sync_center.x, sync_center.z)
	_player.set_physics_process(false)
	for i in 10:
		await get_tree().physics_frame
	_check("terrain raised", raised_h > arena_h + 0.5, "h=%.2f" % raised_h)
	var thresholds: Array = [
		["player", _player.global_position.y, tw.get_height(_player.global_position.x, _player.global_position.z)],
		["tree", tree.global_position.y, tw.get_height(tree.global_position.x, tree.global_position.z)],
		["rock", rock.global_position.y, tw.get_height(rock.global_position.x, rock.global_position.z)],
		["wall", sync_wall.global_position.y, tw.get_height(sync_wall.global_position.x, sync_wall.global_position.z)],
		["item", sync_item.global_position.y, tw.get_height(sync_item.global_position.x, sync_item.global_position.z)],
		["npc", npc.global_position.y, tw.get_height(npc.global_position.x, npc.global_position.z)],
	]
	var lift_bad: Array = []
	for entry in thresholds:
		if absf(float(entry[1]) - float(entry[2])) > 0.65:
			lift_bad.append("%s y=%.2f h=%.2f" % [entry[0], float(entry[1]), float(entry[2])])
	_check("terrain raise lifts units and entities", lift_bad.is_empty(), str(lift_bad))
	_player.set_physics_process(true)
	npc.queue_free()

	# ⑤ 投射物碰撞：墙壁/树木/矿物石头/物品
	var row_z: float = spot.z - 10.0
	var wall_row: BuildingProp = _main._spawn_building_entity(wall_data,
		Vector3(spot.x - 8.0, tw.get_height(spot.x - 8.0, row_z), row_z), 0.0) as BuildingProp
	var tree_row: WorldProp = WorldProp.new()
	tree_row.setup_object({"id": "object.test_tree", "hp": 20}, WorldProp.Kind.TREE)
	_main.add_child(tree_row)
	var tree_row_pos: Vector3 = Vector3(spot.x - 4.0, tw.get_height(spot.x - 4.0, row_z), row_z)
	tree_row.global_position = tree_row_pos
	var rock_row: WorldProp = WorldProp.new()
	rock_row.setup_object({"id": "object.test_rock", "hp": 20}, WorldProp.Kind.ROCK)
	_main.add_child(rock_row)
	var rock_row_pos: Vector3 = Vector3(spot.x, tw.get_height(spot.x, row_z), row_z)
	rock_row.global_position = rock_row_pos
	var item_row: PlacedItemProp = PlacedItemProp.new()
	item_row.setup(torch_item_data.duplicate(true))
	_main.add_child(item_row)
	var item_row_pos: Vector3 = Vector3(spot.x + 4.0, tw.get_height(spot.x + 4.0, row_z), row_z)
	item_row.global_position = item_row_pos
	await get_tree().physics_frame
	await get_tree().physics_frame
	var targets: Array = [
		["wall", wall_row, wall_row.global_position],
		["tree", tree_row, tree_row_pos],
		["rock", rock_row, rock_row_pos],
		["item", item_row, item_row_pos],
	]
	for entry in targets:
		var label: String = str(entry[0])
		var target_node: Node3D = entry[1] as Node3D
		var tpos: Vector3 = entry[2] as Vector3
		_impacts.clear()
		var hit_y: float = tpos.y + 0.45
		if label == "wall":
			hit_y = wall_row.global_position.y + 0.7
		var proj: Projectile3D = _spawn_projectile_at_target(tpos, hit_y, _player)
		var gone: bool = false
		for i in 60:
			await get_tree().physics_frame
			if not is_instance_valid(proj) or proj.is_queued_for_deletion():
				gone = true
				break
		var hit_target: bool = false
		for info in _impacts:
			if info.get("collider") == target_node and str(info.get("projectile", "")) != "":
				hit_target = true
				break
		# 同帧撞击后可能已释放，collider 引用仍可在 impact 事件中匹配
		if not hit_target:
			for info in _impacts:
				var col = info.get("collider", null)
				if col == target_node:
					hit_target = true
					break
		_check("projectile collides with %s" % label, gone and hit_target,
			"gone=%s impacts=%d" % [str(gone), _impacts.size()])
	EventBus.unsubscribe("projectile_impact", _on_projectile_impact)
	# ⑥ 单位头顶信息：名字仅靠近显示、无数字后缀；战斗状态显示血条+数字
	var label_spot: Vector3 = Vector3(spot.x + 2.0, 0.0, spot.z - 5.0)
	label_spot.y = tw.get_height(label_spot.x, label_spot.z)
	var label_npc: NPC3D = NPC3D.new()
	label_npc.setup(DataRegistry.get_data("enemies", "enemy.zombie.normal"), tw, _player)
	label_npc.aggro_range = 0.1
	label_npc.day_aggro_range = 0.1
	_main.add_child(label_npc)
	label_npc.global_position = label_spot
	_player.set_physics_process(false)
	_player.global_position = label_spot + Vector3(1.2, 0.3, 0.0)
	await get_tree().physics_frame
	for i in 15:
		await get_tree().physics_frame
	_check("unit name label visible when close and no hp digits", label_npc._hp_label.visible
		and label_npc._hp_label.text == label_npc.npc_name and not label_npc._hp_label.text.contains("/"),
		"text=%s" % label_npc._hp_label.text)
	_check("unit health bar hidden before combat", label_npc._hp_bar_root != null
		and not label_npc._hp_bar_root.visible and not label_npc._hp_value_label.visible, "")
	_player.global_position = label_spot + Vector3(40.0, 0.0, 0.0)
	for i in 15:
		await get_tree().physics_frame
	_check("unit far-away name label hidden", not label_npc._hp_label.visible, "")
	_player.global_position = label_spot + Vector3(1.2, 0.3, 0.0)
	for i in 5:
		await get_tree().physics_frame
	label_npc.take_damage(10.0, _player)
	for i in 15:
		await get_tree().physics_frame
	var label_cfg: Dictionary = DataRegistry.get_data("worldgen", "worldgen.unit_labels")
	var bar_w: float = float(label_cfg.get("bar_width", 1.0))
	_check("unit name label follows lighting without size enlargement", label_npc._hp_label.shaded
		and not label_npc._hp_label.fixed_size and label_npc._hp_label.font_size == 22
		and label_npc._hp_label.outline_size == 5
		and label_npc._hp_value_label.shaded and not label_npc._hp_value_label.fixed_size
		and label_npc._hp_value_label.font_size == 16,
		"shaded=%s fixed=%s font=%d outline=%d value=%d" % [str(label_npc._hp_label.shaded),
			str(label_npc._hp_label.fixed_size), label_npc._hp_label.font_size, label_npc._hp_label.outline_size,
			label_npc._hp_value_label.font_size])
	var small_npc: NPC3D = NPC3D.new()
	small_npc.setup(DataRegistry.get_data("creatures", "creature.rabbit"), tw, _player)
	_main.add_child(small_npc)
	small_npc.global_position = label_spot + Vector3(0.6, 0.0, 0.0)
	await get_tree().physics_frame
	_check("small unit name label original size and shaded", small_npc._hp_label.shaded
		and not small_npc._hp_label.fixed_size and small_npc._hp_label.font_size == 18
		and small_npc._hp_label.outline_size == 5,
		"font=%d shaded=%s" % [small_npc._hp_label.font_size, str(small_npc._hp_label.shaded)])
	small_npc.queue_free()
	var expect_ratio: float = clampf(label_npc.hp / maxf(label_npc.max_hp, 0.001), 0.0, 1.0)
	_check("combat shows health bar with number and fill ratio", label_npc.is_in_combat()
		and label_npc._hp_label.visible and label_npc._hp_bar_root.visible and label_npc._hp_value_label.visible
		and label_npc._hp_label.text == label_npc.npc_name
		and label_npc._hp_value_label.text == "%d/%d" % [int(ceili(label_npc.hp)), int(ceili(label_npc.max_hp))]
		and absf(label_npc._hp_bar_fill.scale.x - maxf(bar_w * expect_ratio, 0.001)) < 0.03,
		"label=%s value=%s fill=%.3f ratio=%.3f" % [label_npc._hp_label.text,
			label_npc._hp_value_label.text, label_npc._hp_bar_fill.scale.x, expect_ratio])
	label_npc.queue_free()
	# ⑦ 世界物件标签：近处才显示 + 随场景光照明暗（掉落物/植物/篱笆/放置物/互动提示）
	var wl_spot: Vector3 = label_spot + Vector3(0.0, 0.0, 1.0)
	var prop: WorldProp = WorldProp.new()
	prop.setup_plant(DataRegistry.get_data("plants", "plant.crop.wheat"))
	_main.add_child(prop)
	prop.global_position = wl_spot
	var fence: BuildingProp = BuildingProp.new()
	fence.setup(DataRegistry.get_data("buildings", "building.fence_wood"))
	_main.add_child(fence)
	fence.global_position = wl_spot + Vector3(1.0, 0.0, 0.0)
	var pickup: ItemPickup = ItemPickup.new()
	pickup.setup(DataRegistry.get_data("items", "item.wood"))
	_main.add_child(pickup)
	pickup.global_position = wl_spot + Vector3(-1.0, 0.0, 0.0)
	var placed: PlacedItemProp = PlacedItemProp.new()
	placed.setup(DataRegistry.get_data("items", "item.wood"))
	_main.add_child(placed)
	placed.global_position = wl_spot + Vector3(0.0, 0.0, 1.0)
	prop._update_label_proximity()
	fence._update_label_proximity()
	pickup._update_label_proximity()
	placed._update_label_proximity()
	var world_labels: Array = [prop._label, fence._label, pickup._label, placed._label]
	var world_shaded: bool = true
	var prompt_unshaded: bool = _main._interact_prompt != null and not _main._interact_prompt.shaded
	var world_near: bool = true
	for lb_v in world_labels:
		var lb: Label3D = lb_v as Label3D
		if lb == null or not lb.shaded:
			world_shaded = false
		if lb == null or not lb.visible:
			world_near = false
	_check("world labels shaded by scene lighting and visible near; F prompt stays unshaded",
		world_shaded and world_near and prompt_unshaded,
		"shaded=%s near=%s prompt_unshaded=%s" % [str(world_shaded), str(world_near), str(prompt_unshaded)])
	# 作物生长标签仅可见时刷新（避免 0.5s 全量重建 Label3D 文字导致卡顿）
	prop.is_planted = true
	prop.germinated = true
	prop.is_mature = false
	prop.growth_progress = 0.0
	prop._stage_index = prop.current_stage()
	prop._label.text = "SENTINEL"
	prop._label.visible = false
	prop._label_tick = 999.0
	prop._label_progress_tick = 0.0
	prop._physics_process(0.01)
	var crop_hidden_unchanged: bool = prop._label.text == "SENTINEL"
	prop._label.visible = true
	prop._label_tick = 999.0
	prop._label_progress_tick = 0.0
	prop._physics_process(0.01)
	_check("crop progress label refreshes only while visible", crop_hidden_unchanged
		and prop._label.text != "SENTINEL",
		"hidden_unchanged=%s after=%s" % [str(crop_hidden_unchanged), prop._label.text])
	_player.global_position = label_spot + Vector3(30.0, 0.0, 0.0)
	prop._update_label_proximity()
	fence._update_label_proximity()
	pickup._update_label_proximity()
	placed._update_label_proximity()
	var world_hidden: bool = true
	for lb_v in world_labels:
		var lb2: Label3D = lb_v as Label3D
		if lb2 == null or lb2.visible:
			world_hidden = false
	_check("world labels hidden when player far (no night white clutter)", world_hidden, "")
	prop.queue_free()
	fence.queue_free()
	pickup.queue_free()
	placed.queue_free()
	_player.global_position = label_spot + Vector3(1.2, 0.3, 0.0)
