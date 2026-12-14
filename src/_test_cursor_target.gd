extends Node
## 鼠标图标/攻击距离钳制/目标轮廓回归：图标类型、可达半径、资源橙/敌对红

var _main: Main3D = null
var _player: Player3D = null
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
	print("RESULT cursor_target fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _select(item_id: String) -> void:
	var data: Dictionary = {}
	if item_id.begins_with("tool."):
		var t = DataRegistry.get_data("tools", item_id)
		data = (t as Dictionary).duplicate(true) if t is Dictionary else {"id": item_id}
	else:
		var it = DataRegistry.get_item(item_id)
		data = (it as Dictionary).duplicate(true) if it is Dictionary else {"id": item_id}
	data["quantity"] = 1
	_player.inv.hotbar[0] = data
	_player.inv.hotbar_index = 0
	_player.hotbar_changed.emit(0)


func _run_checks() -> void:
	_main = Main3D.new()
	add_child(_main)
	for i in 10:
		await get_tree().process_frame
	_player = _main.player
	if _player == null:
		_check("player exists", false)
		return

	# ① 手持物 → 图标类型
	_player.inv.hotbar[0] = null
	_player.inv.hotbar_index = 0
	_check("empty hand icon", _player.get_selected_cursor_kind() == "hand", _player.get_selected_cursor_kind())
	_select("tool.axe.iron")
	_check("axe icon", _player.get_selected_cursor_kind() == "axe", _player.get_selected_cursor_kind())
	_select("tool.pickaxe.iron")
	_check("pickaxe icon", _player.get_selected_cursor_kind() == "pickaxe", _player.get_selected_cursor_kind())
	_select("tool.fishing_rod.wood")
	_check("fishing rod icon", _player.get_selected_cursor_kind() == "hook", _player.get_selected_cursor_kind())
	_select("tool.sword.iron")
	_check("melee icon", _player.get_selected_cursor_kind() == "sword", _player.get_selected_cursor_kind())
	_select("tool.bow.iron")
	_check("bow icon", _player.get_selected_cursor_kind() == "crosshair", _player.get_selected_cursor_kind())
	_select("tool.gun.pistol")
	_check("gun icon", _player.get_selected_cursor_kind() == "crosshair", _player.get_selected_cursor_kind())
	_select("item.wood")
	_check("non-weapon falls back to hand", _player.get_selected_cursor_kind() == "hand", _player.get_selected_cursor_kind())

	# ② 攻击距离读取
	_player.inv.hotbar[0] = null
	_check("empty hand range", is_equal_approx(_player.get_selected_attack_range(), 2.1),
		"%.2f" % _player.get_selected_attack_range())
	_select("tool.sword.iron")
	_check("sword range from data", is_equal_approx(_player.get_selected_attack_range(), 1.6),
		"%.2f" % _player.get_selected_attack_range())
	_select("tool.axe.iron")
	_check("axe range from data", is_equal_approx(_player.get_selected_attack_range(), 1.7),
		"%.2f" % _player.get_selected_attack_range())
	_select("tool.pickaxe.iron")
	_check("pickaxe range from data", is_equal_approx(_player.get_selected_attack_range(), 1.6),
		"%.2f" % _player.get_selected_attack_range())
	_select("tool.bow.iron")
	_check("bow range from data", is_equal_approx(_player.get_selected_attack_range(), 16.0),
		"%.2f" % _player.get_selected_attack_range())
	_select("tool.fishing_rod.wood")
	_check("rod cursor range", is_equal_approx(_player.get_selected_attack_range(), 8.0),
		"%.2f" % _player.get_selected_attack_range())

	# ③ 图标坐标钳制在攻击半径圆内
	var far: Vector3 = _player.global_position + Vector3(40.0, 0.0, 0.0)
	var clamped: Vector3 = _main.get_clamped_cursor_world(far, 2.0)
	var dx: float = clamped.x - _player.global_position.x
	var dz: float = clamped.z - _player.global_position.z
	var clamped_dist: float = sqrt(dx * dx + dz * dz)
	_check("cursor clamped to attack range", clamped_dist <= 2.05,
		"dist=%.2f" % clamped_dist)
	var near: Vector3 = _player.global_position + Vector3(1.0, 0.0, 0.0)
	_check("near cursor unchanged", _main.get_clamped_cursor_world(near, 2.0).distance_to(near) < 0.2, "")

	# ④ 图标控件就绪
	_check("cursor icon created", _main._cursor_icon != null, "")
	_main._cursor_icon.set_kind("crosshair")
	_check("cursor icon kind switch", _main._cursor_icon.kind == "crosshair", _main._cursor_icon.kind)

	# ⑤ 目标轮廓：资源橙 / 敌对红 / 普通无
	var tree_data: Dictionary = DataRegistry.get_data("objects", "object.tree.oak")
	var tree: WorldProp = WorldProp.new()
	tree.setup_object(tree_data, WorldProp.Kind.TREE)
	_main.add_child(tree)
	tree.global_position = _player.global_position + Vector3(3.0, 0.0, 0.0)
	_check("resource classified orange", _main.get_highlight_kind(tree) == "resource",
		_main.get_highlight_kind(tree))
	_main._update_target_highlight(tree)
	_check("resource outline applied", _main._outline_target == tree
		and _main._outline_color_kind == "resource" and not _main._outline_meshes.is_empty(), "")
	_main._clear_target_highlight()
	_check("outline cleared", _main._outline_target == null and _main._outline_meshes.is_empty(), "")
	var hostile: NPC3D = NPC3D.new()
	hostile.behavior = "hostile"
	_check("hostile classified red", _main.get_highlight_kind(hostile) == "hostile", "")
	hostile.behavior = "passive"
	_check("passive has no highlight", _main.get_highlight_kind(hostile) == "", "")
	hostile.free()
	tree.queue_free()
