extends Node
## 临时校验脚本（用后删除）：WASD 移动 / 固定 45° 俯视相机 / 死区滚动 / Home 复位 / 快捷栏 HUD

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


func _inject_key(physical_keycode: int, pressed: bool = true) -> void:
	var ev: InputEventKey = InputEventKey.new()
	ev.physical_keycode = physical_keycode as Key
	ev.keycode = physical_keycode as Key
	ev.pressed = pressed
	Input.parse_input_event(ev)


func _runway_ok(x: float, z: float) -> bool:
	## 沿 -Z 30m、宽 ±2m：干燥、每 1m 高差 ≤0.6m、无占格（建筑/篝火/补给箱）
	var tw: TerrainWorld = _main.terrain_world
	if not tw.is_inside_bounds(x, z) or not tw.is_inside_bounds(x, z - 30.0):
		return false
	var prev_h: float = tw.get_base_height(int(floor(x)), int(floor(z)))
	if prev_h < TerrainWorld.SEA_LEVEL + 0.8:
		return false
	for dz in range(0, 31):
		var cz: float = z - float(dz)
		var ch: float = tw.get_base_height(int(floor(x)), int(floor(cz)))
		if ch < TerrainWorld.SEA_LEVEL + 0.6 or absf(ch - prev_h) > 0.6:
			return false
		for dx in [-2.0, 0.0, 2.0]:
			var sh: float = tw.get_base_height(int(floor(x + dx)), int(floor(cz)))
			if absf(sh - ch) > 0.6:
				return false
			if _main.map_grid != null and _main.map_grid.is_occupied(_main.map_grid.world_to_cell(Vector3(x + dx, 0, cz))):
				return false
		prev_h = ch
	return true


func _find_runway(origin: Vector3) -> Vector3:
	## 找长 30m 的可行走平坦条带（随机降临点可能在山坡/小岛/海岸，不保证降临点旁可走）
	var tw: TerrainWorld = _main.terrain_world
	if tw.has_bounds():
		var gx: float = 4.0
		while gx < float(tw.world_bounds.x) - 4.0:
			var gz: float = 34.0
			while gz < float(tw.world_bounds.y) - 4.0:
				if _runway_ok(gx, gz):
					return Vector3(gx, 0, gz)
				gz += 6.0
			gx += 6.0
	else:
		for r in range(0, 260, 6):
			for a in 12:
				var ang: float = TAU * float(a) / 12.0
				var px: float = origin.x + cos(ang) * float(r)
				var pz: float = origin.z + sin(ang) * float(r)
				if _runway_ok(px, pz):
					return Vector3(px, 0, pz)
	return Vector3.ZERO


func _clear_walk_corridor(origin: Vector3) -> void:
	## 清出 -Z 方向 35m 走廊（±2.5m）内的散布物
	for node in get_tree().get_nodes_in_group("world_props"):
		if node is WorldProp:
			var wp: Vector3 = (node as WorldProp).global_position
			if absf(wp.x - origin.x) < 2.5 and wp.z < origin.z + 5.0 and wp.z > origin.z - 35.0:
				(node as WorldProp).queue_free()


func _run_checks() -> void:
	var player: Player3D = _main.player

	# ⓪ 找平坦跑道 + 清走廊 + 贴地站立（随机降临点不保证平坦），等相机锚点收敛
	var open_pos: Vector3 = _find_runway(player.global_position)
	if open_pos == Vector3.ZERO:
		open_pos = player.global_position
	else:
		# 跑道可能远离已加载区块：同步生成周围 3×3 区块保证碰撞
		var rc: Vector2i = Vector2i(
			int(floor(open_pos.x / float(TerrainWorld.CHUNK_SIZE))),
			int(floor(open_pos.z / float(TerrainWorld.CHUNK_SIZE))))
		for dz in range(-1, 2):
			for dx in range(-1, 2):
				_main.terrain_world.create_chunk(rc + Vector2i(dx, dz))
	_clear_walk_corridor(open_pos)
	open_pos.y = _main.terrain_world.get_height(open_pos.x, open_pos.z) + 0.8
	player.global_position = open_pos
	player.velocity = Vector3.ZERO
	player._cam_anchor_ready = false
	for i in 15:
		await get_tree().physics_frame

	# ① 相机基准：固定 45° 俯视（rotation.x ≈ -π/4）
	var pitch: float = player._cam_pitch
	_check("camera base pitch 45°", absf(pitch - (-PI / 4.0)) < 0.01, "pitch=%.3f" % pitch)

	# ② WASD 移动（屏幕方向）：注入 W（前进）
	var pos_before: Vector3 = player.global_position
	_inject_key(KEY_W, true)
	for i in 60:
		await get_tree().physics_frame
	_inject_key(KEY_W, false)
	await get_tree().process_frame
	var moved: Vector3 = player.global_position - pos_before
	moved.y = 0.0
	_check("wasd moves player", moved.length() > 1.0, "moved=%.2f" % moved.length())

	# ③ 边缘滚动：走到屏幕上缘并继续向外 → 锚点平滑滚动，角色停在死区边界，无跳变/闪动
	player.global_position = open_pos
	player._cam_anchor_ready = false
	player.cancel_move()
	player.velocity = Vector3.ZERO
	for i in 3:
		await get_tree().physics_frame
	var anchor_before: Vector3 = player._cam_anchor
	_inject_key(KEY_W, true)
	var max_step: float = 0.0
	var scrolled: bool = false
	for i in 300:
		await get_tree().physics_frame
		var step: float = (player._cam_anchor - anchor_before).length()
		anchor_before = player._cam_anchor
		if step > 0.001:
			scrolled = true
		max_step = maxf(max_step, step)
	_inject_key(KEY_W, false)
	await get_tree().process_frame
	_check("edge scroll activates", scrolled, "")
	# 单帧锚点步长有界（无疯狂跳变/闪动）：45° 视野下滚动速率 ≈ 移动速度，上限给 1.5m 余量
	_check("scroll stable (no flicker)", max_step < 1.5, "max_step=%.3f" % max_step)
	# 角色在屏幕上不再越出上缘死区（收敛）
	var vp_size: Vector2 = get_viewport().get_visible_rect().size
	var player_screen: Vector2 = _main.player.get_camera().unproject_position(player.global_position + Vector3(0, 1.0, 0))
	_check("player stays near top boundary", player_screen.y >= vp_size.y * (0.5 - 0.32) - 60.0, "screen_y=%.0f limit=%.0f" % [player_screen.y, vp_size.y * 0.18 - 60.0])

	# ④ 俯仰限位：长按 ↑ 到顶不超过 45°+15°
	_inject_key(KEY_UP, true)
	for i in 180:
		await get_tree().process_frame
	_inject_key(KEY_UP, false)
	await get_tree().process_frame
	var pitch_max: float = player._cam_pitch
	_check("pitch clamped within ±15°", pitch_max <= -PI / 4.0 + 0.27, "pitch=%.3f" % pitch_max)

	# ⑤ Home 复位：yaw/pitch 回基准
	_inject_key(KEY_LEFT, true)
	for i in 30:
		await get_tree().process_frame
	_inject_key(KEY_LEFT, false)
	await get_tree().process_frame
	_inject_key(KEY_HOME, true)
	_inject_key(KEY_HOME, false)
	await get_tree().process_frame
	_check("home resets view", absf(player._cam_yaw) < 0.01 and absf(player._cam_pitch - (-PI / 4.0)) < 0.01, "yaw=%.3f pitch=%.3f" % [player._cam_yaw, player._cam_pitch])

	# ⑥ 快捷栏 HUD：10 个正方形格子、第 0 格图标显示火球术、位于视口内
	var hotbar: HBoxContainer = _main.find_child("SkillHotbar", true, false) as HBoxContainer
	_check("skill hotbar exists", hotbar != null and hotbar.get_child_count() == 10, "children=%d" % (hotbar.get_child_count() if hotbar else 0))
	if hotbar != null:
		var cell0: Button = hotbar.get_child(0) as Button
		_check("hotbar slots square", cell0.custom_minimum_size == Vector2(UITheme3D.CELL_SIZE, UITheme3D.CELL_SIZE), str(cell0.custom_minimum_size))
		var icon0: ItemIconView = cell0.get_node_or_null("Icon") as ItemIconView
		_check("hotbar shows fireball", icon0 != null and icon0.visible and icon0.item_id == "ability.fire.fireball", icon0.item_id if icon0 else "no icon")
		var rect: Rect2 = hotbar.get_global_rect()
		var viewport_size: Vector2 = get_viewport().get_visible_rect().size
		var in_view: bool = rect.position.x >= 0 and rect.position.y >= 0 and rect.end.x <= viewport_size.x and rect.end.y <= viewport_size.y
		_check("hotbar within viewport", in_view, str(rect))

	# ⑦ 按住左键持续攻击：选中剑后按住（不松开）→ 冷却结束后自动再次挥击
	player.inv.hotbar[0] = {"id": "tool.sword.iron", "quantity": 1, "durability": 180}
	player.inv.hotbar_index = 0
	player.hotbar_changed.emit(0)
	player.mouse_facing_enabled = false
	player.clear_target()
	# 隐藏 HUD，避免鼠标悬停在 HUD 控件上阻止连续攻击（与真实第一人称/无悬停条件等价）
	var hud_hidden: bool = false
	if _main._hud_canvas != null:
		_main._hud_canvas.visible = false
		hud_hidden = true
	await get_tree().process_frame
	var swings: int = 0
	var prev_timer: float = player._attack_timer
	Input.action_press("attack")
	for i in 240:
		await get_tree().physics_frame
		var t: float = player._attack_timer
		if t > prev_timer + 0.1:
			swings += 1
		prev_timer = t
	Input.action_release("attack")
	if hud_hidden:
		_main._hud_canvas.visible = true
	_check("hold left button auto attacks", swings >= 3, "swings=%d" % swings)

	# ⑥ 调试面板（game-ui-ux）：打开聚焦首个控件（手柄可导航），关闭释放焦点；滚动容器防溢出
	_main._set_edit_mode(true)
	await get_tree().process_frame
	var focused: Control = get_viewport().gui_get_focus_owner()
	_check("debug panel focuses on open", focused != null and focused.is_inside_tree()
		and _main._edit_panel.is_ancestor_of(focused), str(focused))
	_check("debug panel scroll container", _main._edit_panel.get_node_or_null("Scroll") != null, "")
	_main._set_edit_mode(false)
	await get_tree().process_frame
	_check("debug panel releases focus on close", get_viewport().gui_get_focus_owner() == null, "")

	print("RESULT: %s (%d fails)" % ["ALL PASS" if _fails == 0 else "HAS FAILS", _fails])
	get_tree().quit(0 if _fails == 0 else 1)
