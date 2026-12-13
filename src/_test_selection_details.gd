extends Node
## 角色/世界选择界面「详情」弹窗回归：打开、聚焦关闭按钮、关闭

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
	print("RESULT selection_details fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _run_checks() -> void:
	SaveSystem.use_test_storage("selection_details")
	SaveSystem.save_character({
		"char_id": "char_details_test", "name": "详情测试", "created_at": 1700000000,
		"play_time": 7200.0,
		"appearance": {}, "attributes": {"strength": 12, "agility": 9, "speed": 11},
		"skills": [{"category": "talent", "id": "talent.core.strong", "quantity": 1}],
	})
	SaveSystem.save_world_meta("world_details_test", {
		"world_name": "详情测试世界", "seed": 4242, "created_at": 1700000000,
		"last_played_at": 1700000100, "game_day": 6, "difficulty": 2,
		"world_size": [128, 96], "mods": ["core"],
	})

	var char_ui: CharacterSelectionUI = CharacterSelectionUI.new()
	add_child(char_ui)
	for i in 4:
		await get_tree().process_frame
	_check("character list built", char_ui._grid.get_child_count() >= 2,
		"cards=%d" % char_ui._grid.get_child_count())
	char_ui._show_character_details(0)
	_check("character detail opens", char_ui._detail_overlay != null, "")
	await get_tree().process_frame
	_check("character detail focuses control", get_viewport().gui_get_focus_owner() != null,
		str(get_viewport().gui_get_focus_owner()))
	char_ui._close_details()
	_check("character detail closes", char_ui._detail_overlay == null, "")
	char_ui.queue_free()

	var world_ui: WorldSelectionUI = WorldSelectionUI.new()
	add_child(world_ui)
	for i in 4:
		await get_tree().process_frame
	_check("world list built", world_ui._grid.get_child_count() >= 2,
		"cards=%d" % world_ui._grid.get_child_count())
	world_ui._show_world_details(0)
	_check("world detail opens", world_ui._detail_overlay != null, "")
	await get_tree().process_frame
	_check("world detail focuses control", get_viewport().gui_get_focus_owner() != null,
		str(get_viewport().gui_get_focus_owner()))
	world_ui._close_details()
	_check("world detail closes", world_ui._detail_overlay == null, "")
	world_ui.queue_free()
