extends Node
## 临时校验（用后删除）：玩家握持档案 / 二骨 IK / 动作事件 / 装备渲染手

var _fails: int = 0


func _check(label: String, ok: bool, detail: String = "") -> void:
	if ok:
		print("PASS  %s %s" % [label, detail])
	else:
		_fails += 1
		print("FAIL  %s %s" % [label, detail])


func _ready() -> void:
	EventBus.subscribe("mods_loaded", _on_mods_loaded)


func _on_mods_loaded(_data = null) -> void:
	var poses: Array = DataRegistry.get_all("poses")
	_check("poses_loaded", poses.size() >= 10, "count=%d" % poses.size())

	var model: CharacterModel = CharacterModel.new()
	add_child(model)
	var rig: PlayerActionRig = PlayerActionRig.new()
	add_child(rig)
	rig.setup(model)

	var bow: Dictionary = {"id": "tool.bow.wood", "type": "bow", "category": "tool"}
	var grip: Dictionary = rig.get_grip(bow)
	_check("bow_hand_left", str(grip.get("hand", "")) == "left", str(grip))
	var spear_data: Dictionary = DataRegistry.get_data("tools", "tool.spear.wood")
	var spear_grip: Dictionary = rig.get_grip(spear_data)
	_check("spear_grip_height", absf(float(spear_grip.get("grip_height", 0.0)) - 0.55) < 0.001,
			str(spear_grip))
	rig.set_held_items(bow, {})
	for i in range(90):
		rig.update(1.0 / 60.0, 0.0)
	var inv: Transform3D = model.global_transform.affine_inverse()
	var hand_local: Vector3 = inv * model.hand_left.global_position
	var clear_x: float = model.get_hand_clearance_x()
	var target: Vector3 = Vector3(-maxf(0.26, clear_x), 0.97, -0.10)
	_check("ik_reach_idle", hand_local.distance_to(target) < 0.06, "hand=%s" % str(hand_local))
	var shoulder_local: Vector3 = inv * model.arm_left.global_position
	var elbow_local: Vector3 = inv * model.elbow_left.global_position
	_check("upper_len", absf(shoulder_local.distance_to(elbow_local) - 0.26) < 0.01,
			"len=%.3f" % shoulder_local.distance_to(elbow_local))
	_check("fore_len", absf(elbow_local.distance_to(hand_local) - 0.24) < 0.01,
			"len=%.3f" % elbow_local.distance_to(hand_local))

	var hits: Array = [0]
	rig.action_event.connect(func(name: String, _info: Dictionary) -> void:
		if name == "hit":
			hits[0] += 1
	)
	var slash_dur: float = rig.play("action.slash_1h")
	_check("slash_play", slash_dur > 0.0, "dur=%.2f" % slash_dur)
	for i in range(60):
		rig.update(1.0 / 60.0, 0.0)
	_check("slash_hit_once", hits[0] == 1, "hits=%d" % hits[0])
	_check("slash_finished", not rig.is_busy())

	var releases: Array = [0]
	var consumes: Array = [0]
	rig.action_event.connect(func(name: String, _info: Dictionary) -> void:
		if name == "release":
			releases[0] += 1
		elif name == "consume":
			consumes[0] += 1
	)
	rig.play("action.bow_draw")
	for i in range(60):
		rig.update(1.0 / 60.0, 0.0)
	_check("bow_release_once", releases[0] == 1, "releases=%d" % releases[0])
	rig.play("action.eat")
	for i in range(60):
		rig.update(1.0 / 60.0, 0.0)
	_check("eat_consume_once", consumes[0] == 1, "consumes=%d" % consumes[0])

	var thrust_dur: float = rig.play("action.spear_thrust")
	_check("spear_thrust_play", thrust_dur > 0.0, "dur=%.2f" % thrust_dur)
	for i in range(60):
		rig.update(1.0 / 60.0, 0.0)
	_check("spear_thrust_hit_once", hits[0] == 2, "hits=%d" % hits[0])
	_check("spear_thrust_finished", not rig.is_busy())

	var player: Player3D = Player3D.new()
	add_child(player)
	await get_tree().process_frame
	_check("player_rig", player._action_rig != null)
	# 空手朝前攻击需同时带 harvest，否则浆果灌木无法徒手采集
	var bare_ctx: Dictionary = player._attack_context_forward()
	var bare_has_harvest: bool = false
	for entry in bare_ctx.get("attack_types", []):
		if entry is Dictionary and str((entry as Dictionary).get("attack_type", "")) == "harvest":
			bare_has_harvest = true
	_check("bare_hand_forward_harvest", bare_has_harvest, str(bare_ctx.get("attack_types", [])))
	# 端到端：空手朝前挥击应能采掉浆果灌木
	var bush: WorldProp = WorldProp.new()
	bush.setup_object(DataRegistry.get_data("objects", "object.raspberry_bush"), WorldProp.Kind.HERB)
	add_child(bush)
	bush.global_position = Vector3(0, 0, -0.8)
	await get_tree().process_frame
	player.rotation.y = 0.0
	player._resolve_melee_forward(bare_ctx)
	_check("bare_hand_harvests_berry_bush", bush.destroyed, "")
	bush.queue_free()
	player.equipment["right_hand"] = bow.duplicate(true)
	player._apply_equipment_visuals()
	_check("bow_render_left", player._held_right != null
			and player._held_right.get_parent() == player.get_model().hand_left)
	var axe_data: Dictionary = DataRegistry.get_data("tools", "tool.axe.wood")
	var sword_data: Dictionary = DataRegistry.get_data("tools", "tool.sword.wood")
	_check("axe_action_chop", player._attack_action_id(axe_data, {}) == "action.chop",
			player._attack_action_id(axe_data, {}))
	_check("sword_action_slash", player._attack_action_id(sword_data, {}) == "action.slash_1h",
			player._attack_action_id(sword_data, {}))
	_check("spear_action_thrust", player._attack_action_id(spear_data, {}) == "action.spear_thrust",
			player._attack_action_id(spear_data, {}))

	print("RESULT %s (%d fails)" % ["PASS" if _fails == 0 else "FAIL", _fails])
	get_tree().quit()
