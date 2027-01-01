extends Node
## 弹药槽回归：箭筒/弹夹分类、整叠装备、弓/枪从对应槽位消耗、箭矢加成、创意模式免消耗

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
	print("RESULT ammo fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _select_tool(tool_id: String) -> Dictionary:
	var data = DataRegistry.get_data("tools", tool_id)
	if not (data is Dictionary):
		return {}
	var tool: Dictionary = (data as Dictionary).duplicate(true)
	tool["quantity"] = 1
	_player.inv.hotbar[0] = tool
	_player.inv.hotbar_index = 0
	return tool


func _equip_ammo(item_id: String, quantity: int) -> Dictionary:
	var data = DataRegistry.get_item(item_id)
	if not (data is Dictionary):
		return {}
	var stack: Dictionary = (data as Dictionary).duplicate(true)
	stack["quantity"] = quantity
	_player.equip_item_direct(stack)
	return stack


func _run_checks() -> void:
	# ① 数据：弹药类别与武器弹药类型
	var arrow: Dictionary = DataRegistry.get_item("item.arrow")
	var iron_arrow: Dictionary = DataRegistry.get_item("item.arrow_iron")
	var bullet: Dictionary = DataRegistry.get_item("item.bullet")
	_check("arrow ammo kind", str(arrow.get("ammo_kind", "")) == "arrow", str(arrow.get("ammo_kind", "")))
	_check("bullet ammo kind", str(bullet.get("ammo_kind", "")) == "bullet", str(bullet.get("ammo_kind", "")))
	var bow: Dictionary = DataRegistry.get_data("tools", "tool.bow.wood")
	var gun: Dictionary = DataRegistry.get_data("tools", "tool.gun.pistol")
	_check("bow wants arrows", str(bow.get("ammo_kind", "")) == "arrow", str(bow.get("ammo_kind", "")))
	_check("gun wants bullets", str(gun.get("ammo_kind", "")) == "bullet", str(gun.get("ammo_kind", "")))

	# ② 主场景 + 装备槽注册
	_main = Main3D.new()
	add_child(_main)
	for i in 10:
		await get_tree().process_frame
	_player = _main.player
	if _player == null:
		_check("player exists", false)
		return
	_check("equipment ui has quiver/magazine",
		_main.equipment_ui.SLOT_ORDER.has("quiver") and _main.equipment_ui.SLOT_ORDER.has("magazine"), "")
	_check("ammo slots registered as drop targets",
		_main.inventory_ui._equipment_slots.has("quiver") and _main.inventory_ui._equipment_slots.has("magazine"), "")

	# ③ 分类：箭→箭筒、子弹→弹夹
	_check("arrow routes to quiver", _player._slot_for_item(arrow) == "quiver", _player._slot_for_item(arrow))
	_check("bullet routes to magazine", _player._slot_for_item(bullet) == "magazine", _player._slot_for_item(bullet))

	# ④ 弓：无箭失败；装备箭筒后可射击并消耗
	_select_tool("tool.bow.wood")
	var no_ammo: Dictionary = _player._attack_context_forward()
	_check("bow without quiver fails", not bool(no_ammo.get("ok", true))
		and str(no_ammo.get("reason", "")) == I18nManager.t("game.attack.need_arrow"), str(no_ammo))
	_equip_ammo("item.arrow", 5)
	_check("quiver keeps stack", int(_player.equipment.get("quiver", {}).get("quantity", 0)) == 5,
		str(_player.equipment.get("quiver", {}).get("quantity", 0)))
	var bow_ctx: Dictionary = _player._attack_context_forward()
	_check("bow fires with quiver arrow", bool(bow_ctx.get("ok", false)) and bool(bow_ctx.get("ranged", false))
		and int(_player.equipment.get("quiver", {}).get("quantity", 0)) == 4,
		"quiver=%d" % int(_player.equipment.get("quiver", {}).get("quantity", 0)))
	var wood_damage: float = float(bow_ctx.get("damage", 0.0))

	# ⑤ 箭矢种类影响伤害（木箭 +3 / 铁箭 +8）
	_player.equipment.erase("quiver")
	_equip_ammo("item.arrow_iron", 3)
	var iron_ctx: Dictionary = _player._attack_context_forward()
	_check("iron arrow adds more damage", float(iron_ctx.get("damage", 0.0)) > wood_damage,
		"wood=%.0f iron=%.0f" % [wood_damage, float(iron_ctx.get("damage", 0.0))])
	_check("iron arrow from quiver consumed", int(_player.equipment.get("quiver", {}).get("quantity", 0)) == 2,
		str(_player.equipment.get("quiver", {}).get("quantity", 0)))

	# ⑥ 枪：无子弹失败；装备弹夹后可射击并消耗
	_select_tool("tool.gun.pistol")
	var gun_no_ammo: Dictionary = _player._attack_context_forward()
	_check("gun without magazine fails", not bool(gun_no_ammo.get("ok", true))
		and str(gun_no_ammo.get("reason", "")) == I18nManager.t("game.attack.need_bullet"), str(gun_no_ammo))
	_equip_ammo("item.bullet", 6)
	var gun_ctx: Dictionary = _player._attack_context_forward()
	_check("gun fires with magazine bullet", bool(gun_ctx.get("ok", false)) and bool(gun_ctx.get("ranged", false))
		and int(_player.equipment.get("magazine", {}).get("quantity", 0)) == 5,
		"magazine=%d" % int(_player.equipment.get("magazine", {}).get("quantity", 0)))

	# ⑦ 卸下弹药槽返还整叠
	var before_inv: int = _player.get_item_count("item.bullet")
	_player.unequip_slot("magazine")
	_check("unequip magazine returns stack", _player.get_item_count("item.bullet") == before_inv + 5,
		"%d→%d" % [before_inv, _player.get_item_count("item.bullet")])
	_check("magazine slot cleared", _player.equipment.get("magazine", null) == null, "")

	# ⑧ 创意模式不消耗弹药
	# ⑤ 枪械由枪决定威力/射程/弹道/冷却；子弹决定附加伤害与效果，枪弹无需现实匹配
	var g_pistol: Dictionary = DataRegistry.get_data("tools", "tool.gun.pistol")
	var g_shotgun: Dictionary = DataRegistry.get_data("tools", "tool.gun.shotgun")
	var g_rifle: Dictionary = DataRegistry.get_data("tools", "tool.gun.rifle")
	var g_smg: Dictionary = DataRegistry.get_data("tools", "tool.gun.smg")
	var g_sniper: Dictionary = DataRegistry.get_data("tools", "tool.gun.sniper")
	_check("gun cooldown design (pistol2/shotgun4/smg0.3/sniper6)",
		is_equal_approx(float(g_pistol.get("attack_speed", 0.0)), 2.0)
		and is_equal_approx(float(g_shotgun.get("attack_speed", 0.0)), 4.0)
		and is_equal_approx(float(g_smg.get("attack_speed", 0.0)), 0.3)
		and is_equal_approx(float(g_sniper.get("attack_speed", 0.0)), 6.0),
		"%s/%s/%s/%s" % [str(g_pistol.get("attack_speed")), str(g_shotgun.get("attack_speed")), str(g_smg.get("attack_speed")), str(g_sniper.get("attack_speed"))])
	_check("gun range design (pistol short, rifle 2x pistol, smg=rifle, sniper 2x rifle, shotgun short)",
		float(g_rifle.get("attack_range", 0.0)) >= float(g_pistol.get("attack_range", 0.0)) * 2.0 - 0.01
		and is_equal_approx(float(g_smg.get("attack_range", 0.0)), float(g_rifle.get("attack_range", 0.0)))
		and is_equal_approx(float(g_sniper.get("attack_range", 0.0)), float(g_rifle.get("attack_range", 0.0)) * 2.0)
		and float(g_shotgun.get("attack_range", 0.0)) <= float(g_pistol.get("attack_range", 0.0)),
		"%s/%s/%s/%s/%s" % [str(g_pistol.get("attack_range")), str(g_shotgun.get("attack_range")), str(g_rifle.get("attack_range")), str(g_smg.get("attack_range")), str(g_sniper.get("attack_range"))])
	_check("gun damage design (sniper max, rifle > pistol)",
		float(g_sniper.get("damage", 0.0)) > float(g_rifle.get("damage", 0.0))
		and float(g_rifle.get("damage", 0.0)) > float(g_pistol.get("damage", 0.0)), "")
	_check("shotgun 6-pellet fan + smg random spread data",
		int(g_shotgun.get("pellets", 0)) == 6 and float(g_shotgun.get("fan_deg", 0.0)) > 0.0
		and int(g_pistol.get("pellets", 1)) == 1
		and float(g_smg.get("spread_deg", 0.0)) > 0.0, "")
	var bullet_ids: Array = ["item.bullet", "item.shell", "item.rifle_ammo", "item.ap_round", "item.explosive_round", "item.incendiary_shell", "item.sniper_round"]
	var bullet_kinds_ok: bool = true
	for bid in bullet_ids:
		var bd = DataRegistry.get_item(str(bid))
		if not (bd is Dictionary) or str((bd as Dictionary).get("ammo_kind", "")) != "bullet":
			bullet_kinds_ok = false
	_check("all bullet ammo share bullet kind (any gun accepts any bullet)", bullet_kinds_ok, str(bullet_ids))
	_check("special bullets define bonus damage + extra effects",
		int((DataRegistry.get_item("item.ap_round") as Dictionary).get("damage_bonus", 0)) == 5
		and float((DataRegistry.get_item("item.ap_round") as Dictionary).get("armor_pen", 0.0)) > 0.0
		and float((DataRegistry.get_item("item.explosive_round") as Dictionary).get("aoe", 0.0)) > 0.0
		and ((DataRegistry.get_item("item.incendiary_shell") as Dictionary).get("effects", []) as Array).size() > 0
		and float((DataRegistry.get_item("item.sniper_round") as Dictionary).get("armor_pen", 0.0)) > 0.0, "")

	# 不同子弹附加伤害（同枪同强度对比）
	_player.equipment.erase("magazine")
	_select_tool("tool.gun.pistol")
	var plain_stack: Dictionary = (DataRegistry.get_item("item.bullet") as Dictionary).duplicate(true)
	plain_stack["quantity"] = 2
	_player.equip_item_direct(plain_stack)
	var ctx_plain: Dictionary = _player._attack_context_forward()
	_player.equipment.erase("magazine")
	var ap_stack2: Dictionary = (DataRegistry.get_item("item.ap_round") as Dictionary).duplicate(true)
	ap_stack2["quantity"] = 2
	_player.equip_item_direct(ap_stack2)
	var ctx_ap2: Dictionary = _player._attack_context_forward()
	_check("ammo damage_bonus adds to gun damage", bool(ctx_plain.get("ok", false)) and bool(ctx_ap2.get("ok", false))
		and is_equal_approx(float(ctx_ap2.get("damage", 0.0)) - float(ctx_plain.get("damage", 0.0)), 5.0),
		"plain=%.1f ap=%.1f" % [float(ctx_plain.get("damage", 0.0)), float(ctx_ap2.get("damage", 0.0))])
	# AP bullet projectile gets armor_pen
	var prev_ids: Dictionary = {}
	for pn in get_tree().get_nodes_in_group("projectiles3d"):
		prev_ids[pn.get_instance_id()] = true
	_player._fire_forward_projectile(ctx_ap2)
	var ap_proj: Projectile3D = null
	for pn in get_tree().get_nodes_in_group("projectiles3d"):
		if pn is Projectile3D and not prev_ids.has(pn.get_instance_id()):
			ap_proj = pn as Projectile3D
			break
	_check("AP round applies armor_pen to projectile", ap_proj != null and ap_proj.armor_pen >= 0.5,
		str(ap_proj.armor_pen) if ap_proj != null else "-1")
	if ap_proj != null:
		ap_proj.queue_free()
	await get_tree().physics_frame
	# Explosive bullet projectile gets aoe
	_player.equipment.erase("magazine")
	var exp_stack: Dictionary = (DataRegistry.get_item("item.explosive_round") as Dictionary).duplicate(true)
	exp_stack["quantity"] = 1
	_player.equip_item_direct(exp_stack)
	var ctx_exp: Dictionary = _player._attack_context_forward()
	prev_ids.clear()
	for pn in get_tree().get_nodes_in_group("projectiles3d"):
		prev_ids[pn.get_instance_id()] = true
	_player._fire_forward_projectile(ctx_exp)
	var exp_proj: Projectile3D = null
	for pn in get_tree().get_nodes_in_group("projectiles3d"):
		if pn is Projectile3D and not prev_ids.has(pn.get_instance_id()):
			exp_proj = pn as Projectile3D
			break
	_check("explosive round applies aoe to projectile", exp_proj != null and exp_proj.aoe > 0.0,
		str(exp_proj.aoe) if exp_proj != null else "-1")
	if exp_proj != null:
		exp_proj.queue_free()
	await get_tree().physics_frame
	# Incendiary effects apply burning on hit
	var ammo_npc: NPC3D = NPC3D.new()
	add_child(ammo_npc)
	ammo_npc.setup(DataRegistry.get_data("enemies", "enemy.zombie.normal"), _main.terrain_world, _player)
	var inc_proj: Projectile3D = Projectile3D.new()
	inc_proj._source = _player
	inc_proj.ammo_effects = {"effects": [{"type": "burning", "dps": 4.0, "duration": 4.0}]}
	inc_proj._apply_ammo_effects(ammo_npc)
	_check("incendiary round applies burning effect", ammo_npc._skill_dots.size() > 0
		and is_equal_approx(float((ammo_npc._skill_dots[0] as Dictionary).get("dps", 0.0)), 4.0)
		and str((ammo_npc._skill_dots[0] as Dictionary).get("damage_type", "")) == "fire", str(ammo_npc._skill_dots))
	inc_proj.free()
	ammo_npc.queue_free()
	# Shotgun consumes 6 bullets and fires 6 fan projectiles
	_player.equipment.erase("magazine")
	_select_tool("tool.gun.shotgun")
	var sg_ammo: Dictionary = (DataRegistry.get_item("item.bullet") as Dictionary).duplicate(true)
	sg_ammo["quantity"] = 7
	_player.equip_item_direct(sg_ammo)
	var prev_sg: Dictionary = {}
	for pn in get_tree().get_nodes_in_group("projectiles3d"):
		prev_sg[pn.get_instance_id()] = true
	var ctx_sg: Dictionary = _player._attack_context_forward()
	var sg_left: int = int(_player.equipment.get("magazine", {}).get("quantity", 0))
	_check("shotgun consumes 6 bullets and marks 6 pellets", bool(ctx_sg.get("ok", false))
		and int(ctx_sg.get("pellets", 0)) == 6 and sg_left == 1, "pellets=%d left=%d" % [int(ctx_sg.get("pellets", 0)), sg_left])
	_player._fire_forward_projectile(ctx_sg)
	var sg_projs: Array = []
	for pn in get_tree().get_nodes_in_group("projectiles3d"):
		if pn is Projectile3D and not prev_sg.has(pn.get_instance_id()) and (pn as Projectile3D).mesh_shape == "bullet":
			sg_projs.append(pn)
	var fan_ok: bool = sg_projs.size() == 6
	if fan_ok:
		var dir_first: Vector3 = (sg_projs[0] as Projectile3D)._velocity.normalized()
		var dir_last: Vector3 = (sg_projs[5] as Projectile3D)._velocity.normalized()
		fan_ok = dir_first.dot(dir_last) < 0.995
	_check("shotgun fires 6 bullets in a fan", fan_ok, "count=%d" % sg_projs.size())
	for pn in sg_projs:
		pn.queue_free()
	await get_tree().physics_frame
	# SMG random spread directions differ
	seed(20270101)
	var smg_dirs: Array = []
	for i in 6:
		var dd: Array[Vector3] = _player._pellet_directions(Vector3.FORWARD, 1, 0.0, float(g_smg.get("spread_deg", 2.5)))
		smg_dirs.append(dd[0])
	var spread_diff: bool = smg_dirs[0].distance_to(smg_dirs[1]) > 0.0005
	_check("smg fires with slight random spread", spread_diff, str(smg_dirs[0]) + " " + str(smg_dirs[1]))

	_player.set_creative_mode(true)
	_player.equipment.erase("quiver")
	_select_tool("tool.bow.wood")
	var empty_creative: Dictionary = _player._attack_context_forward()
	_check("creative fires without ammo", bool(empty_creative.get("ok", false)), str(empty_creative))
	_equip_ammo("item.arrow", 2)
	var creative_ctx: Dictionary = _player._attack_context_forward()
	_check("creative keeps ammo", bool(creative_ctx.get("ok", false))
		and int(_player.equipment.get("quiver", {}).get("quantity", 0)) == 2,
		"quiver=%d" % int(_player.equipment.get("quiver", {}).get("quantity", 0)))
	_player.set_creative_mode(false)
