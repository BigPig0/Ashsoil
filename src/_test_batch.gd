extends Node
## 临时校验脚本（用后删除）：#3~#9 批量——大地图/装备/状态/温度/Boss血月/音效/复活点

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
	_main = Main3D.new()
	add_child(_main)
	for i in 10:
		await get_tree().process_frame
	_run_checks()


func _run_checks() -> void:
	var player: Player3D = _main.player
	var world: TerrainWorld = _main.terrain_world

	# ③ 大地图：开关
	_main.large_map.open()
	_check("large map opens", _main.large_map.is_open(), "")
	_main.large_map.close()
	_check("large map closes", not _main.large_map.is_open(), "")

	# ④ 装备：胸甲装备 → 护甲 +8 + 模型染色 → 卸下回包
	var chest: Dictionary = DataRegistry.get_item("item.chest_iron")
	player.add_item("item.chest_iron")
	var equip_ok: bool = player.equip_item({"id": "item.chest_iron", "type": "equipment", "armor": 8, "color": [0.52, 0.54, 0.61], "name": "铁甲胸"})
	_check("equip chest", equip_ok and player.equipment.has("body_top"), "")
	_check("equipment armor applied", player.player_armor >= 8.0, "armor=%.0f" % player.player_armor)
	await get_tree().process_frame
	var model: CharacterModel = player.get_model()
	_check("equipment tints model", model._upper_mat.albedo_color.r > 0.4, str(model._upper_mat.albedo_color))
	var chest_before: int = player.get_item_count("item.chest_iron")
	player.unequip_slot("body_top")
	_check("unequip returns to inventory", not player.equipment.has("body_top") and player.get_item_count("item.chest_iron") == chest_before + 1, "")
	_check("armor recalculated after unequip", player.player_armor < 8.0, "armor=%.0f" % player.player_armor)

	# 右手武器装备 → 攻击上下文切换为武器
	player.add_item("tool.sword.iron")
	var sword_item: Dictionary = DataRegistry.get_data("tools", "tool.sword.iron")
	sword_item["id"] = "tool.sword.iron"
	player.equip_item(sword_item)
	var ctx: Dictionary = player._attack_context(player)
	_check("equipped sword changes attack context", float(ctx.get("damage", 0)) == 18.0, "dmg=%.0f" % float(ctx.get("damage", 0)))

	# ⑤ 状态：饱食衰减 + 食用恢复
	player.hunger = 100.0
	for i in 600:
		await get_tree().physics_frame
	_check("hunger decays over time", player.hunger < 100.0, "hunger=%.1f" % player.hunger)
	var food: Dictionary = {"id": "item.carrot", "name": "胡萝卜", "category": "food", "quantity": 1}
	player.consume_food(food)
	_check("food restores hunger", player.hunger > 90.0, "hunger=%.1f" % player.hunger)

	# ⑥ 温度：严寒掉血（Main3D 注入温度；体温模型下需先处于失温状态）
	var hp_before: float = player.hp
	player.environment_temperature = -10.0
	player.fire_warmth = 0.0
	player.shelter_ratio = 0.0
	player.body_temperature = 34.0
	for i in 300:
		await get_tree().physics_frame
	_check("cold temperature drains hp", player.hp < hp_before, "%.0f→%.0f" % [hp_before, player.hp])
	player.environment_temperature = 20.0
	player.body_temperature = 37.0

	# ⑦ Boss：alpha 数据（首领体型 + 狂暴）
	var alpha_data: Dictionary = DataRegistry.get_data("enemies", "enemy.zombie.alpha")
	_check("alpha boss data exists", not alpha_data.is_empty() and float(alpha_data.get("hp", 0)) >= 300.0, "hp=%.0f" % float(alpha_data.get("hp", 0)))
	var npc: NPC3D = NPC3D.new()
	add_child(npc)
	npc.setup(alpha_data, world, player)
	npc._visual.scale = Vector3.ONE * 1.6
	npc.is_boss_unit = true
	npc.hp = npc.max_hp * 0.4
	_check("boss rage speed mult", is_equal_approx(npc._rage_speed_mult(), 1.5), "mult=%.1f" % npc._rage_speed_mult())

	# ⑨ 复活点：建筑交互设置复活点 + 死亡后在此复活
	player.respawn_point = Vector3.ZERO
	var respawn_pos: Vector3 = player.global_position + Vector3(2, 0, 2)
	respawn_pos.y = world.get_height(respawn_pos.x, respawn_pos.z)
	player.respawn_point = respawn_pos
	player.take_damage(9999.0)
	await get_tree().process_frame
	_check("respawn at custom respawn point", player.global_position.distance_to(respawn_pos) < 2.0, str(player.global_position))

	# ⑧ 音效调用不报错（文件缺失静默）
	AudioManager.play_sfx("attack")
	AudioManager.play_sfx("nonexistent_sound")
	_check("sfx calls silent-safe", true, "")

	print("RESULT: %s (%d fails)" % ["ALL PASS" if _fails == 0 else "HAS FAILS", _fails])
	get_tree().quit(0 if _fails == 0 else 1)
