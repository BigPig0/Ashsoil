extends Node
## 创造模式回归（§12.4）：世界标记、无伤害、瞬移、免费制作/建造

var _main: Main3D = null
var _fails: int = 0


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		print("PASS  %s %s" % [name, detail])
	else:
		_fails += 1
		print("FAIL  %s %s" % [name, detail])


func _ready() -> void:
	EventBus.subscribe("mods_loaded", _on_mods_loaded)


func _on_mods_loaded(_data = null) -> void:
	for i in 3:
		await get_tree().process_frame
	await _run_checks()
	print("RESULT creative fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _run_checks() -> void:
	# 直接注入世界元数据（不写存档）
	GameManager.current_world_meta = {"creative_mode": true, "difficulty": 1}
	_check("creative flag readable", GameManager.is_creative())
	_main = Main3D.new()
	add_child(_main)
	for i in 6:
		await get_tree().process_frame
	var player: Player3D = _main.player
	_check("player enters creative mode", player.creative_mode)
	# 无伤害
	var hp_before: float = player.hp
	player.take_damage(30.0)
	_check("creative player takes no damage", is_equal_approx(player.hp, hp_before),
		"%.0f→%.0f" % [hp_before, player.hp])
	# 瞬移
	var target: Vector3 = Vector3(40, 0, 40)
	target.y = _main.terrain_world.get_height(target.x, target.z)
	player.teleport_to(target)
	_check("creative teleport", player.global_position.distance_to(target) < 0.6,
		"dist=%.2f" % player.global_position.distance_to(target))
	# 免费制作（无材料也成功）
	var recipe = DataRegistry.get_recipe("recipe.abyss_shard")
	_check("recipe loaded", recipe is Dictionary)
	if recipe is Dictionary:
		var before: int = player.inv.count_item("item.abyss_crystal")
		_main.crafting_ui._on_craft_pressed(recipe)
		var after: int = player.inv.count_item("item.abyss_crystal")
		_check("creative craft skips materials", after == before + 1, "%d→%d" % [before, after])
	# 免费建造（无材料）
	var building = DataRegistry.get_data("buildings", "building.campfire")
	_check("campfire building loaded", building is Dictionary)
	if building is Dictionary:
		var placed_before: int = get_tree().get_nodes_in_group("buildings3d").size()
		var pos: Vector3 = player.global_position + Vector3(2, 0, 0)
		var ok: bool = _main.try_place_building(building, pos)
		var placed_after: int = get_tree().get_nodes_in_group("buildings3d").size()
		_check("creative build skips materials", ok and placed_after >= placed_before,
			"%d→%d" % [placed_before, placed_after])
	# 非创造模式恢复伤害
	player.creative_mode = false
	var hp2: float = player.hp
	player.take_damage(10.0)
	_check("non-creative takes damage", player.hp < hp2, "%.0f→%.0f" % [hp2, player.hp])
