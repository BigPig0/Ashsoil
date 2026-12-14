extends Node
## 钓鱼流程回归：手持钓竿模型/甩竿动画、HUD 进度条、移动中断失败

var _main: Main3D = null
var _player: Player3D = null
var _fails: int = 0
var _last_state: int = -1
var _progress_seen: float = -1.0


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
	print("RESULT fishing_flow fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _find_water(center: Vector3) -> Vector3:
	for i in 800:
		var p: Vector3 = center + Vector3(randf_range(-100, 100), 0, randf_range(-100, 100))
		if not _main.terrain_world.is_inside_bounds(p.x, p.z):
			continue
		var h: float = _main.terrain_world.get_height(p.x, p.z)
		if h < TerrainWorld.SEA_LEVEL - 0.4:
			p.y = TerrainWorld.SEA_LEVEL
			return p
	return Vector3.ZERO


func _on_state(state: int) -> void:
	_last_state = state


func _on_progress(progress: float) -> void:
	_progress_seen = progress


func _run_checks() -> void:
	# ① 动作数据 + 钓竿模型
	_check("fish cast action exists", DataRegistry.get_data("poses", "action.fish_cast") is Dictionary, "")
	_check("fish reel action exists", DataRegistry.get_data("poses", "action.fish_reel") is Dictionary, "")
	var rod: Dictionary = DataRegistry.get_data("tools", "tool.fishing_rod.wood")
	_check("rod has model", rod is Dictionary and str((rod as Dictionary).get("model", "")) != "", "")

	_main = Main3D.new()
	add_child(_main)
	for i in 10:
		await get_tree().process_frame
	_player = _main.player
	if _player == null:
		_check("player exists", false)
		return
	_player.fishing_state_changed.connect(_on_state)
	_player.fishing_progress_changed.connect(_on_progress)

	# ② 手持钓竿模型
	_player.inv.hotbar[0] = {"id": "tool.fishing_rod.wood", "quantity": 1, "durability": 80}
	_player.inv.hotbar_index = 0
	_player.hotbar_changed.emit(0)
	for i in 6:
		await get_tree().process_frame
	_check("rod held model created", _player._held_temp != null and is_instance_valid(_player._held_temp), "")

	# ③ 甩竿：进度条显示并推进；状态切 WAIT
	var water: Vector3 = _find_water(_player.global_position)
	if water == Vector3.ZERO:
		_check("water found", false)
		return
	_player.global_position = water + Vector3(0, 0.2, 0)
	_player.velocity = Vector3.ZERO
	var started: bool = _player.try_fishing_click(water)
	_check("cast starts fishing", started and _player._fishing_state == Player3D.FISHING_WAIT,
		str(_player._fishing_state))
	_check("fishing state signal", _last_state == Player3D.FISHING_WAIT, str(_last_state))
	_check("hud fishing panel visible", _main._fishing_panel != null and _main._fishing_panel.visible, "")
	_check("fishing visual bobber/line created", _player._fishing_visual != null
		and _player._fishing_visual.visible
		and _player._fishing_visual.get_node_or_null("Bobber") != null
		and _player._fishing_visual.get_node_or_null("FishingLine") != null, "")
	_check("fishing rod tip resolvable", _player.get_fishing_rod_tip() != _player.global_position, "")
	_main._update_cursor(0.1)
	_check("cursor restored to real pointer while fishing", not _main._cursor_icon.visible
		and not _main._os_cursor_hidden, "icon=%s hidden=%s" % [_main._cursor_icon.visible, _main._os_cursor_hidden])
	_player._update_fishing(1.0)
	_check("progress bar advances", _progress_seen > 0.0
		and _main._fishing_bar.value > 0.0, "progress=%.2f bar=%.1f" % [_progress_seen, _main._fishing_bar.value])
	_check("movement locked (no walk input)", _player.velocity.x == 0.0 and _player.velocity.z == 0.0, "")

	# ④ 移动中断：按方向键 → 本次钓鱼失败、进度条隐藏
	Input.action_press("move_up")
	for i in 6:
		await get_tree().physics_frame
	Input.action_release("move_up")
	_check("moving cancels fishing", _player._fishing_state == Player3D.FISHING_IDLE,
		str(_player._fishing_state))
	_check("hud fishing panel hidden", _main._fishing_panel != null and not _main._fishing_panel.visible, "")
	_check("cancel resets progress", is_zero_approx(_main._fishing_bar.value),
		"%.1f" % _main._fishing_bar.value)
	_check("cancel hides bobber/line", _player._fishing_visual != null
		and not _player._fishing_visual.visible, "")
