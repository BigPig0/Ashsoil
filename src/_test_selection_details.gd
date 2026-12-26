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
	SaveSystem.save_world_meta("world_details_test", {
		"world_name": "详情测试世界", "seed": 4242, "created_at": 1700000000,
		"last_played_at": 1700000100, "game_day": 6, "difficulty": 2,
		"world_size": [128, 96], "mods": ["core"],
	})
	SaveSystem.save_character({
		"char_id": "char_details_test", "name": "详情测试", "created_at": 1700000000,
		"play_time": 7200.0, "last_played_world": "world_details_test",
		"appearance": {}, "attributes": {"strength": 12, "agility": 9, "speed": 11},
		"skills": [{"category": "talent", "id": "talent.core.strong", "quantity": 1}],
		"status": {"status.hp": 88.0, "status.satiety": 63.0, "status.thirst": 54.0, "status.stamina": 77.0},
	})
	# 所在世界已不存在的角色：角色选择页清除关联并显示自由
	SaveSystem.save_character({
		"char_id": "char_orphan_test", "name": "自由测试", "created_at": 1699999999,
		"play_time": 120.0, "last_played_world": "world_gone_test",
		"appearance": {}, "attributes": {"strength": 10, "agility": 10, "speed": 10}, "skills": [],
	})

	var char_ui: CharacterSelectionUI = CharacterSelectionUI.new()
	add_child(char_ui)
	for i in 4:
		await get_tree().process_frame
	_check("character list built", char_ui._grid.get_child_count() >= 2,
		"cards=%d" % char_ui._grid.get_child_count())
	# 人物选择界面卡片显示属性与状态
	var card_text: String = _collect_labels(char_ui._grid)
	_check("character card shows attributes", card_text.contains("12") and card_text.contains("9") and card_text.contains("11"),
		card_text)
	_check("character card shows status", card_text.contains("88") and card_text.contains("63") and card_text.contains("54"),
		card_text)
	_check("character card shows linked world name", card_text.contains("详情测试世界"), card_text)
	_check("deleted world link cleared when listing characters",
		not card_text.contains("world_gone_test") and str(SaveSystem.load_character("char_orphan_test").get("last_played_world", "x")) == "",
		card_text)
	char_ui._show_character_details(0)
	_check("character detail opens", char_ui._detail_overlay != null, "")
	await get_tree().process_frame
	_check("character detail focuses control", get_viewport().gui_get_focus_owner() != null,
		str(get_viewport().gui_get_focus_owner()))
	var detail_text: String = _collect_labels(char_ui._detail_overlay)
	_check("character detail shows attributes/status", detail_text.contains("12") and detail_text.contains("88")
		and detail_text.contains("63"), detail_text)
	char_ui._close_details()
	_check("character detail closes", char_ui._detail_overlay == null, "")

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

	# 删除世界：曾进入该世界的角色恢复自由，卡片不再显示已删除世界
	var world_deleted: bool = SaveSystem.delete_world("world_details_test")
	_check("delete world clears characters last world", world_deleted
		and str(SaveSystem.load_character("char_details_test").get("last_played_world", "x")) == "",
		str(SaveSystem.load_character("char_details_test").get("last_played_world", "x")))
	char_ui.refresh()
	for i in 2:
		await get_tree().process_frame
	var refreshed_text: String = _collect_labels(char_ui._grid)
	_check("character card no longer shows deleted world", not refreshed_text.contains("详情测试世界"), refreshed_text)
	char_ui.queue_free()


func _collect_labels(node: Node) -> String:
	var out: String = ""
	if node == null:
		return out
	if node is Label:
		out += (node as Label).text + " | "
	for child in node.get_children():
		out += _collect_labels(child)
	return out
