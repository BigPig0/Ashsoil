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
