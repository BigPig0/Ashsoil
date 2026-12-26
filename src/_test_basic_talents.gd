extends Node
## 回归（2026-12-21）：基础天赋随机生成（75% 独立）+ 速度/体力倍率 / 奔跑双击实时耗体力 /
## 游泳天赋门禁 / 攀爬触发+新动作+攻击锁 / 原始行走·挥砍·建造·制作体力 / 背包丢弃区与 Q 拾取范围外落点

var _main: Main3D = null
var _fails: int = 0


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		print("PASS  %s %s" % [name, detail])
	else:
		_fails += 1
		print("FAIL  %s %s" % [name, detail])


func _ready() -> void:
	SaveSystem.use_test_storage("basic_talents")
	EventBus.subscribe("mods_loaded", _on_mods_loaded)


func _on_mods_loaded(_data = null) -> void:
	_main = Main3D.new()
	add_child(_main)
	for i in 10:
		await get_tree().process_frame
	await _run_checks()


func _find_flat_land(center: Vector3, radius_limit: float = 220.0) -> Vector3:
	var tw: TerrainWorld = _main.terrain_world
	for attempt in 1500:
		var p: Vector3 = center + Vector3(randf_range(-radius_limit, radius_limit), 0.0, randf_range(-radius_limit, radius_limit))
		if not tw.is_inside_bounds(p.x, p.z):
			continue
		var h: float = tw.get_height(p.x, p.z)
		if h < TerrainWorld.SEA_LEVEL + 1.5:
			continue
		var flat: bool = true
		for off in [Vector2(3.5, 0), Vector2(-3.5, 0), Vector2(0, 3.5), Vector2(0, -3.5),
				Vector2(2.5, 2.5), Vector2(-2.5, 2.5), Vector2(2.5, -2.5), Vector2(-2.5, -2.5)]:
			if absf(tw.get_height(p.x + off.x, p.z + off.y) - h) > 0.9:
				flat = false
				break
		if not flat:
			continue
		var chunk: Vector2i = Vector2i(int(floor(p.x / 32.0)), int(floor(p.z / 32.0)))
		for dz in range(-1, 2):
			for dx in range(-1, 2):
				tw.create_chunk(chunk + Vector2i(dx, dz))
		return Vector3(p.x, h + 0.35, p.z)
	return Vector3.ZERO


func _settle_on_land(player: Player3D, pos: Vector3) -> void:
	player.global_position = pos
	player.velocity = Vector3.ZERO
	for i in 40:
		await get_tree().physics_frame
		if i >= 4 and player.is_on_floor():
			break


func _aim_for_up(player: Player3D, dir: Vector3) -> void:
	var flat: Vector3 = Vector3(dir.x, 0.0, dir.z).normalized()
	player._cam_yaw = atan2(-flat.x, -flat.z)


func _find_shore_crossing(center: Vector3) -> Dictionary:
	var tw: TerrainWorld = _main.terrain_world
	for attempt in 200:
		var dp: Vector3 = center + Vector3(randf_range(-150, 150), 0.0, randf_range(-150, 150))
		if not tw.is_inside_bounds(dp.x, dp.z) or tw.get_walk_water_depth(dp.x, dp.z) < 1.3:
			continue
		var ang: float = randf() * TAU
		var dir: Vector3 = Vector3(cos(ang), 0.0, sin(ang))
		for step in range(1, 241):
			var q: Vector3 = dp + dir * float(step) * 0.5
			if not tw.is_inside_bounds(q.x, q.z):
				break
			var d: float = tw.get_walk_water_depth(q.x, q.z)
			if d < 0.75:
				# dp 在深水，沿 dir 向外走到浅水 q；朝深水方向 = -dir
				var toward_deep: Vector3 = -dir
				var check: Vector3 = q + toward_deep * 2.0
				var q_try: Vector3 = q
				if not tw.is_inside_bounds(check.x, check.z) or tw.get_walk_water_depth(check.x, check.z) < 1.0:
					# 岸坡更缓：在附近多找 1m
					var check2: Vector3 = q + toward_deep * 3.0
					if not tw.is_inside_bounds(check2.x, check2.z) or tw.get_walk_water_depth(check2.x, check2.z) < 1.0:
						break
				# 找刚好在水深 <0.85 的浅水落点
				for back in range(0, 12):
					var cand: Vector3 = q + toward_deep * (float(back) * 0.15)
					if tw.get_walk_water_depth(cand.x, cand.z) < 0.84:
						q_try = cand
					else:
						break
				# 先同步生成周围区块，避免未加载区块高度与碰撞不一致
				var sc: Vector2i = Vector2i(int(floor(q_try.x / 32.0)), int(floor(q_try.z / 32.0)))
				for sdz in range(-1, 2):
					for sdx in range(-1, 2):
						tw.create_chunk(sc + Vector2i(sdx, sdz))
				var chk: Vector3 = q_try + toward_deep.normalized() * 2.0
				if tw.get_walk_water_depth(q_try.x, q_try.z) < 0.84 \
						and tw.get_walk_water_depth(chk.x, chk.z) >= 1.0:
					return {"shallow": q_try, "dir": toward_deep.normalized()}
				break
	return {}


func _double_tap(action: String) -> void:
	Input.action_press(action)
	await get_tree().physics_frame
	Input.action_release(action)
	await get_tree().physics_frame
	await get_tree().physics_frame
	Input.action_press(action)
	await get_tree().physics_frame


func _run_checks() -> void:
	# ① 基础天赋随机生成：75% 独立拥有 + 拥有时随机速度/体力倍率（以原始行走属性为基准）
	var cfg: Dictionary = BasicTalents.get_config()
	var entries: Array = BasicTalents.entries()
	_check("basic talent config loaded", not cfg.is_empty() and is_equal_approx(BasicTalents.get_chance(), 0.75)
		and entries.size() >= 3, "chance=%.2f entries=%d" % [BasicTalents.get_chance(), entries.size()])
	seed(20261221)
	var present: Dictionary = {"run": 0, "swim": 0, "climb": 0}
	var bad_attrs: bool = false
	var trial_n: int = 400
	for i in trial_n:
		var rolled: Dictionary = BasicTalents.roll_all()
		for kind in present.keys():
			if rolled.has(kind):
				present[kind] = int(present[kind]) + 1
				var a: Dictionary = rolled[kind]
				var entry: Dictionary = BasicTalents.get_entry(str(kind))
				var sp: float = float(a.get("speed_mult", 0.0))
				var st: float = float(a.get("stamina_mult", 0.0))
				if sp < float(entry.get("speed_mult_min", 0.0)) - 0.001 or sp > float(entry.get("speed_mult_max", 0.0)) + 0.001 \
						or st < float(entry.get("stamina_mult_min", 0.0)) - 0.001 or st > float(entry.get("stamina_mult_max", 0.0)) + 0.001:
					bad_attrs = true
	var ratios_ok: bool = true
	for kind in present.keys():
		var ratio: float = float(present[kind]) / float(trial_n)
		if ratio < 0.66 or ratio > 0.84:
			ratios_ok = false
	_check("basic talents independent ~75% chance", ratios_ok, "counts=%s" % str(present))
	_check("basic talent random speed/stamina within config ranges", not bad_attrs, "")
	var gm_char: Dictionary = GameManager.create_new_character({"skin_color": "#ffffff"}, "基础天赋测试", {"strength": 10, "agility": 10, "speed": 10}, [], {"run": {"speed_mult": 1.8, "stamina_mult": 12.0}})
	_check("GameManager stores basic talents with character", gm_char.get("basic_talents", {}) == {"run": {"speed_mult": 1.8, "stamina_mult": 12.0}}, str(gm_char.get("basic_talents", {})))

	var player: Player3D = _main.player
	var inv: InventoryData = player.inv
	var tw: TerrainWorld = _main.terrain_world
	var land: Vector3 = _find_flat_land(player.global_position)
	_check("flat land found", land != Vector3.ZERO, str(land))
	if land == Vector3.ZERO:
		_finish()
		return
	player.mouse_facing_enabled = false
	player.input_enabled = true
	player.set_creative_mode(false)
	player.attributes["speed"] = 10
	player._status_speed_mult = 1.0
	player.weather_speed_mult = 1.0
	player._speed_buff_timer = 0.0
	player._sprint_timer = 0.0
	player.stamina = 100.0

	# ② 奔跑（基础天赋，非技能）：双击任意 WASD 进入，之后任意方向移动=奔跑，站立 0.5s 结束，体力实时消耗
	var talents_all: Dictionary = {
		"run": {"speed_mult": 1.60, "stamina_mult": 10.0},
		"swim": {"speed_mult": 0.60, "stamina_mult": 8.0},
		"climb": {"speed_mult": 0.50, "stamina_mult": 10.0},
	}
	player.set_basic_talents(talents_all)
	await _settle_on_land(player, land)
	player.velocity = Vector3.ZERO
	player._attack_target = null
	player.is_running = false
	player._run_idle_timer = 0.0
	player._run_direction_taps.clear()
	var base_mult: float = player.get_move_speed_multiplier()
	var walk_speed_expected: float = Player3D.WALK_SPEED * base_mult
	player._cam_yaw = 0.0
	Input.action_release("move_right")
	player._run_clock = 0.0
	Input.action_press("move_right")
	await get_tree().physics_frame
	Input.action_release("move_right")
	await get_tree().physics_frame
	await get_tree().physics_frame
	Input.action_press("move_right")
	await get_tree().physics_frame
	await get_tree().physics_frame
	_check("double tap WASD enters run", player.is_running, "tap actions=%s" % str(player._run_direction_taps))
	player.stamina = 100.0
	for i in 14:
		await get_tree().physics_frame
	var run_stamina_drop: float = 100.0 - player.stamina
	var run_speed: float = Vector2(player.velocity.x, player.velocity.z).length()
	_check("run speed uses walk base × talent speed_mult", absf(run_speed - walk_speed_expected * 1.60) < 0.05,
		"speed=%.2f expected=%.2f" % [run_speed, walk_speed_expected * 1.60])
	_check("run drains stamina in real time", run_stamina_drop > 0.4 and run_stamina_drop < 2.5, "drop=%.2f" % run_stamina_drop)
	Input.action_release("move_right")
	for i in 15:
		await get_tree().physics_frame
	_check("standing still keeps run during 0.5s grace", player.is_running, "timer=%.2f" % player._run_idle_timer)
	for i in 30:
		await get_tree().physics_frame
	_check("standing 0.5s ends run", not player.is_running, "timer=%.2f" % player._run_idle_timer)
	# 普通行走体力（原始行走也消耗体力）
	player.velocity = Vector3.ZERO
	player.stamina = 100.0
	Input.action_press("move_left")
	for i in 15:
		await get_tree().physics_frame
	var walk_stamina_drop: float = 100.0 - player.stamina
	Input.action_release("move_left")
	_check("original walking drains stamina", walk_stamina_drop > 0.02 and walk_stamina_drop < run_stamina_drop,
		"walk=%.3f run=%.3f" % [walk_stamina_drop, run_stamina_drop])
	# 无奔跑天赋：双击不进入奔跑
	player.set_basic_talents({"swim": talents_all["swim"]})
	player.is_running = false
	player._run_direction_taps.clear()
	Input.action_press("move_right")
	await get_tree().physics_frame
	Input.action_release("move_right")
	await get_tree().physics_frame
	await get_tree().physics_frame
	Input.action_press("move_right")
	await get_tree().physics_frame
	_check("no run talent cannot double-tap run", not player.is_running, "")
	Input.action_release("move_right")
	await _settle_on_land(player, land)

	# ③ 游泳：深水触发；无游泳天赋无法进入深水区；体力按天赋倍率（基于行走消耗）
	var crossing: Dictionary = _find_shore_crossing(player.global_position)
	_check("shore crossing found", not (crossing as Dictionary).is_empty(), str(crossing))
	if not (crossing as Dictionary).is_empty():
		var shallow: Vector3 = crossing["shallow"]
		var dir: Vector3 = crossing["dir"]
		var sw_depth: float = float((tw.get_walk_water_depth(shallow.x, shallow.z)))
		var shallow_pos: Vector3 = Vector3(shallow.x, tw.get_height(shallow.x, shallow.z) + 0.35, shallow.z)
		# 有游泳天赋：进入深水 → 自动游泳
		player.set_basic_talents({"swim": talents_all["swim"]})
		player.global_position = shallow_pos
		player.velocity = Vector3.ZERO
		_aim_for_up(player, dir)
		for i in 8:
			await get_tree().physics_frame
		player.stamina = 100.0
		Input.action_press("move_up")
		for i in 35:
			await get_tree().physics_frame
		var swim_ok: bool = player.is_swimming
		var swim_mult: float = player.get_move_speed_multiplier()
		player.is_swimming = false
		var base_now: float = player.get_move_speed_multiplier()
		player.is_swimming = true
		var swim_ratio: float = swim_mult / maxf(base_now, 0.001)
		var swim_drop: float = 100.0 - player.stamina
		Input.action_release("move_up")
		_check("swim talent enters deep water and swims", swim_ok, "start_depth=%.2f now=%.2f" % [sw_depth, tw.get_walk_water_depth(player.global_position.x, player.global_position.z)])
		_check("swim speed/stamina use talent multiplier over walk", absf(swim_ratio - 0.60) < 0.02 and swim_drop > walk_stamina_drop,
			"ratio=%.2f drop=%.2f base=%.2f" % [swim_ratio, swim_drop, base_now])
		# 无游泳天赋：同一岸边朝深水移动被阻止
		player.set_basic_talents({"run": talents_all["run"]})
		player.global_position = shallow_pos
		player.velocity = Vector3.ZERO
		_aim_for_up(player, dir)
		for i in 8:
			await get_tree().physics_frame
		Input.action_press("move_up")
		for i in 35:
			await get_tree().physics_frame
		Input.action_release("move_up")
		var blocked_depth: float = tw.get_walk_water_depth(player.global_position.x, player.global_position.z)
		_check("no swim talent cannot enter deep water", not player.is_swimming and blocked_depth < 0.90 + 0.15,
			"depth=%.2f pos=%s" % [blocked_depth, str(player.global_position)])

	# ④ 攀爬：贴住墙壁持续朝其行走触发（需攀爬天赋）；攀爬向上/消耗体力/新动作/攻击锁；无天赋不触发
	player.set_basic_talents(talents_all)
	await _settle_on_land(player, land)
	player.velocity = Vector3.ZERO
	player._attack_target = null
	player.stamina = 100.0
	player._climb_push_timer = 0.0
	var wall_data: Dictionary = DataRegistry.get_data("buildings", "building.wall")
	var wall_pos: Vector3 = land + Vector3(1.15, 0.0, 0.0)
	wall_pos.y = tw.get_height(wall_pos.x, wall_pos.z)
	var wall_node: Node3D = _main._spawn_building_entity(wall_data, wall_pos, 0.0)
	for i in 5:
		await get_tree().physics_frame
	var climb_start_y: float = player.global_position.y
	_aim_for_up(player, Vector3(1, 0, 0))
	Input.action_press("move_up")
	for i in 38:
		await get_tree().physics_frame
	var climbing_started: bool = player.is_climbing
	var climb_y: float = player.global_position.y
	var climb_stamina: float = player.stamina
	var climb_pose_ok: bool = player._model != null and player._model._climb_time > 0.0 \
		and player._model.arm_right != null and player._model.arm_right.rotation.x > 1.4
	_check("climb talent climbs wall by holding into it", climbing_started and climb_y > climb_start_y + 0.15,
		"climb=%s y=%.2f start=%.2f land=%.2f on_floor=%s" % [str(climbing_started), climb_y, climb_start_y, land.y, str(player.is_on_floor())])
	_check("climbing drains stamina and plays climb animation", climb_stamina < 100.0 and climb_pose_ok,
		"stamina=%.1f climb_time=%.2f arm=%.2f" % [climb_stamina, player._model._climb_time if player._model != null else -1.0,
			player._model.arm_right.rotation.x if player._model != null and player._model.arm_right != null else -1.0])
	var attack_blocked: bool = not player.attack_forward()
	var fireball: Dictionary = _main._get_skill_data("ability.fire.fireball")
	var cast_denied: bool = not player.cast_skill_at(fireball, player.global_position)
	_check("cannot attack or cast skill while climbing", attack_blocked and cast_denied,
		"attack_blocked=%s cast_denied=%s" % [str(attack_blocked), str(cast_denied)])
	if player._fp_view != null:
		player._fp_view.update_climbing(0.1, true)
		var fp_ok: bool = player._fp_view._body != null and player._fp_view._body.arm_left.visible \
			and player._fp_view._body.arm_right.rotation_degrees.x > 90.0
		player._fp_view.update_climbing(0.1, false)
		_check("first-person climbing animation poses both arms up", fp_ok, "")
	Input.action_release("move_up")
	var down_start_y: float = player.global_position.y
	Input.action_press("move_down")
	for i in 14:
		await get_tree().physics_frame
	Input.action_release("move_down")
	_check("S moves down while climbing (W/S up/down)", player.is_climbing and player.global_position.y < down_start_y - 0.05,
		"climbing=%s y=%.2f→%.2f" % [str(player.is_climbing), down_start_y, player.global_position.y])
	# Alt 松手：脱离墙面并往下掉
	var release_y: float = player.global_position.y
	Input.action_press("descend")
	await get_tree().physics_frame
	Input.action_release("descend")
	for i in 3:
		await get_tree().physics_frame
	_check("Alt releases climbing and drops", not player.is_climbing and player.global_position.y < release_y - 0.02
		and player.velocity.y <= 0.0,
		"climbing=%s y=%.2f→%.2f vy=%.2f" % [str(player.is_climbing), release_y, player.global_position.y, player.velocity.y])
	# 空格蹬墙远跳 + W 斜上跳
	await _settle_on_land(player, land)
	player.velocity = Vector3.ZERO
	player._climb_push_timer = 0.0
	_aim_for_up(player, Vector3(1, 0, 0))
	Input.action_press("move_up")
	for i in 32:
		await get_tree().physics_frame
	var jump_up_ready: bool = player.is_climbing
	Input.action_press("jump")
	await get_tree().physics_frame
	await get_tree().physics_frame
	Input.action_release("jump")
	Input.action_release("move_up")
	var up_jump_vel: Vector3 = player.velocity
	_check("space jumps farther from wall; W+space diagonal up-jump", jump_up_ready and not player.is_climbing
		and up_jump_vel.y > 2.5 and Vector2(up_jump_vel.x, up_jump_vel.z).length() > 3.5,
		"ready=%s vel=%s" % [str(jump_up_ready), str(up_jump_vel)])
	# S+空格 斜下跳
	await _settle_on_land(player, land)
	player.velocity = Vector3.ZERO
	player._climb_push_timer = 0.0
	_aim_for_up(player, Vector3(1, 0, 0))
	Input.action_press("move_up")
	for i in 32:
		await get_tree().physics_frame
	Input.action_release("move_up")
	var jump_down_ready: bool = player.is_climbing
	Input.action_press("move_down")
	Input.action_press("jump")
	await get_tree().physics_frame
	await get_tree().physics_frame
	Input.action_release("jump")
	Input.action_release("move_down")
	var down_jump_vel: Vector3 = player.velocity
	_check("space jumps farther from wall; S+space diagonal down-jump", jump_down_ready and not player.is_climbing
		and down_jump_vel.y < -1.0 and Vector2(down_jump_vel.x, down_jump_vel.z).length() > 3.5,
		"ready=%s vel=%s" % [str(jump_down_ready), str(down_jump_vel)])
	# 无攀爬天赋：贴墙持续行走不进入攀爬
	await _settle_on_land(player, land)
	player.velocity = Vector3.ZERO
	player.set_basic_talents({"run": talents_all["run"]})
	player._climb_push_timer = 0.0
	_aim_for_up(player, Vector3(1, 0, 0))
	Input.action_press("move_up")
	for i in 35:
		await get_tree().physics_frame
	Input.action_release("move_up")
	_check("no climb talent cannot climb wall", not player.is_climbing, "")
	if is_instance_valid(wall_node):
		wall_node.queue_free()

	# ⑤ 原始挥砍/建造/制作操作消耗体力
	await _settle_on_land(player, land)
	player.velocity = Vector3.ZERO
	player.set_basic_talents({})
	player.stamina = 100.0
	inv.hotbar[9] = null
	inv.hotbar_index = 9
	player._attack_timer = 0.0
	for i in 25:
		await get_tree().physics_frame
	player.stamina = 100.0
	var swing_cost: float = player.get_stamina_action_cost("swing_cost")
	var swung: bool = player.attack_forward()
	_check("swing consumes stamina", swung and swing_cost > 0.0 and is_equal_approx(player.stamina, 100.0 - swing_cost),
		"swung=%s stamina=%.2f cost=%.2f" % [str(swung), player.stamina, swing_cost])
	# 制作
	var recipe: Dictionary = DataRegistry.get_data("recipes", "recipe.arrow")
	player.add_item("item.wood", 5)
	player.add_item("item.feather", 5)
	var arrow_before: int = player.get_item_count("item.arrow")
	player.stamina = 100.0
	var craft_cost: float = player.get_stamina_action_cost("craft_cost")
	_main.crafting_ui._on_craft_pressed(recipe)
	_check("craft consumes stamina", craft_cost > 0.0 and player.get_item_count("item.arrow") > arrow_before
		and is_equal_approx(player.stamina, 100.0 - craft_cost),
		"arrows=%d stamina=%.2f cost=%.2f" % [player.get_item_count("item.arrow"), player.stamina, craft_cost])
	# 建造
	player.add_item("item.wood", 20)
	player.add_item("item.stone", 20)
	var wall2: Dictionary = DataRegistry.get_data("buildings", "building.wall")
	var place_pos: Vector3 = land + Vector3(-1.6, 0.0, 1.6)
	place_pos.y = tw.get_height(place_pos.x, place_pos.z)
	player.stamina = 100.0
	var build_cost: float = player.get_stamina_action_cost("build_cost")
	var placed: bool = _main.try_place_building(wall2, place_pos, 0.0)
	_check("building consumes stamina", placed and build_cost > 0.0 and is_equal_approx(player.stamina, 100.0 - build_cost),
		"placed=%s stamina=%.2f cost=%.2f" % [str(placed), player.stamina, build_cost])

	# ⑥ 背包丢弃区（等同 Q）+ Q 技能拒绝与普通物品落点（朝向侧、拾取范围外）
	await _settle_on_land(player, land)
	player.velocity = Vector3.ZERO
	player.rotation.y = 0.0
	player.mouse_facing_enabled = false
	var facing: Vector3 = -player.global_transform.basis.z
	facing.y = 0.0
	facing = facing.normalized()
	var pickup_radius: float = player.get_pickup_radius()
	# Q 普通物品
	inv.hotbar[7] = {"id": "item.wood", "name": "Wood", "category": "misc", "max_stack": 99, "quantity": 3}
	inv.hotbar_index = 7
	var pickups_before_q: int = get_tree().get_nodes_in_group("item_pickups").size()
	_main._drop_selected_hotbar_item()
	var pickups_q: Array = get_tree().get_nodes_in_group("item_pickups")
	var q_pickup: ItemPickup = pickups_q[pickups_q.size() - 1] as ItemPickup if pickups_q.size() > pickups_before_q else null
	var q_ok: bool = q_pickup != null and str(q_pickup.item_data.get("id", "")) == "item.wood"
	var q_rel: Vector3 = q_pickup.global_position - player.global_position if q_pickup != null else Vector3.ZERO
	var q_horiz: Vector2 = Vector2(q_rel.x, q_rel.z)
	q_ok = q_ok and q_horiz.length() > pickup_radius + 0.3 and Vector3(q_rel.x, 0.0, q_rel.z).normalized().dot(facing) > 0.85
	_check("Q drop lands on facing side outside pickup range", q_ok,
		"dist=%.2f radius=%.2f facing=%.2f" % [q_horiz.length(), pickup_radius, Vector3(q_rel.x, 0.0, q_rel.z).normalized().dot(facing) if q_horiz.length() > 0.01 else -1.0])
	if q_pickup != null:
		q_pickup.queue_free()
	# 背包丢弃区：命中 + 拖入丢弃 → 同 Q 落点
	var inv_ui: InventoryUI3D = _main.inventory_ui
	inv_ui.open()
	await get_tree().process_frame
	var dz_center: Vector2 = inv_ui._drop_zone.get_global_rect().get_center()
	_check("inventory has drop zone hit target", inv_ui._drop_zone != null and str(inv_ui._slot_at(dz_center).get("kind", "")) == "drop", str(inv_ui._slot_at(dz_center)))
	inv_ui._held_item = {"id": "item.wood", "name": "Wood", "category": "misc", "max_stack": 99, "quantity": 2}
	inv_ui._drag_key = "hotbar:8"
	inv_ui._update_ghost()
	var pickups_before_dz: int = get_tree().get_nodes_in_group("item_pickups").size()
	var release_ev: InputEventMouseButton = InputEventMouseButton.new()
	release_ev.button_index = MOUSE_BUTTON_LEFT
	release_ev.pressed = false
	release_ev.position = dz_center
	inv_ui._input(release_ev)
	var pickups_after_dz: Array = get_tree().get_nodes_in_group("item_pickups")
	var dz_pickup: ItemPickup = pickups_after_dz[pickups_after_dz.size() - 1] as ItemPickup if pickups_after_dz.size() > pickups_before_dz else null
	var dz_ok: bool = inv_ui._held_item.is_empty() and dz_pickup != null and str(dz_pickup.item_data.get("id", "")) == "item.wood"
	var dz_rel: Vector3 = dz_pickup.global_position - player.global_position if dz_pickup != null else Vector3.ZERO
	var dz_horiz: Vector2 = Vector2(dz_rel.x, dz_rel.z)
	dz_ok = dz_ok and dz_horiz.length() > pickup_radius + 0.3 and Vector3(dz_rel.x, 0.0, dz_rel.z).normalized().dot(facing) > 0.85
	_check("drag into drop zone discards like Q (facing, outside pickup range)", dz_ok,
		"dist=%.2f held=%s" % [dz_horiz.length(), str(inv_ui._held_item)])
	if dz_pickup != null:
		dz_pickup.queue_free()
	# 技能拖入丢弃区被拒绝（保持手持、无掉落物）
	var harvest_v: Dictionary = DataRegistry.get_skill("skill.core.harvest")
	inv_ui._held_item = harvest_v.duplicate(true)
	inv_ui._drag_key = "grid:0"
	inv_ui._update_ghost()
	var pickups_before_skill: int = get_tree().get_nodes_in_group("item_pickups").size()
	inv_ui._discard_held_item()
	_check("drop zone rejects skill item", not inv_ui._held_item.is_empty()
		and str(inv_ui._held_item.get("id", "")) == "skill.core.harvest"
		and get_tree().get_nodes_in_group("item_pickups").size() == pickups_before_skill, "")
	inv_ui._held_item = {}
	inv_ui._drag_key = ""
	inv_ui._update_ghost()
	inv_ui.close()

	_finish()


func _finish() -> void:
	print("RESULT: %s (%d fails)" % ["ALL PASS" if _fails == 0 else "HAS FAILS", _fails])
	get_tree().quit(0 if _fails == 0 else 1)
