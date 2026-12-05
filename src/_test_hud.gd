extends Node
## 临时校验脚本（用后删除）：UI 移植——天赋/角色数据/天气 HUD/面板互斥/存档含天赋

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

	# ① 天气/季节/温度 HUD 文本（TimeSystem 数据驱动）
	var weather_text: String = _main._weather_label.text
	_check("weather hud populated", weather_text.contains("·") and weather_text.contains("°C"), weather_text)
	# 布局对齐 2D：HP 文本在左上、小地图、按钮列
	_check("hp text 2d format", _main._hp_text.text.contains("HP"), _main._hp_text.text)
	_check("minimap exists", _main.get_node_or_null("HUD/MiniMap") != null, "")
	_check("left buttons exist", _main.get_node_or_null("HUD/LeftButtons") != null and _main.get_node_or_null("HUD/LeftButtons").get_child_count() == 3, "")
	_check("right buttons exist", _main.get_node_or_null("HUD/RightButtons") != null and _main.get_node_or_null("HUD/RightButtons").get_child_count() == 3, "")

	# ② 天赋学习：attr_boosts 加成生效（大力士 +10 力量）
	var strong: Dictionary = DataRegistry.get_talent("talent.core.strong")
	_check("learn strong talent", player.learn_talent(strong) and player.get_display_attribute("strength") == 10 + 10, "str=%d" % player.get_display_attribute("strength"))
	_check("duplicate learn rejected", not player.learn_talent(strong), "")
	var ironclad: Dictionary = DataRegistry.get_talent("talent.core.ironclad")
	player.learn_talent(ironclad)
	var toughness: Dictionary = DataRegistry.get_talent("talent.core.toughness")
	player.learn_talent(toughness)
	_check("max_health bonus applied", player.max_hp == Player3D.PLAYER_MAX_HP + 15.0, "max=%.0f" % player.max_hp)
	_check("defense bonus applied", player.get_display_attribute("defense") == 15, "def=%d" % player.get_display_attribute("defense"))

	# ③ 护盾技能减伤（钢铁皮肤，异能 effects: armor）
	var iron_skill: Dictionary = _main._get_skill_data("ability.body.iron_skin")
	player.energy = Player3D.ENERGY_MAX
	player.cast_skill_at(iron_skill, player.global_position)
	var hp0: float = player.hp
	player.take_damage(20.0)
	_check("shield halves damage", absf((hp0 - player.hp) - 10.0) < 0.5, "lost=%.0f" % (hp0 - player.hp))

	# ④ 天赋面板：打开/学习/已学习状态
	_main.talent_ui.open()
	_check("talent ui opens", _main.talent_ui.is_open(), "")
	_main.talent_ui.close()
	_check("talent ui closes", not _main.talent_ui.is_open(), "")

	# ⑤ 角色数据面板：文本包含属性与已学天赋
	_main.character_ui.open()
	_main.character_ui.refresh()
	var char_text: String = _main.character_ui._attr_label.text
	_check("character panel shows attrs", char_text.contains("力量") and char_text.contains("护甲"), "")
	_check("character panel shows talents", _main.character_ui._talent_label.text.contains("大力"), _main.character_ui._talent_label.text)
	_main.character_ui.close()

	# ⑥ 面板互斥：走真实键位流程（_input → _close_all_panels）
	_main.inventory_ui.open()
	var ev: InputEventKey = InputEventKey.new()
	ev.physical_keycode = KEY_J
	ev.keycode = KEY_J
	ev.pressed = true
	Input.parse_input_event(ev)
	await get_tree().process_frame
	_check("panels mutually exclusive", _main.talent_ui.is_open() and not _main.inventory_ui.is_open(), "")
	_main.talent_ui.close()

	# ⑦ 存档含天赋：F5 保存 → 修改 → 读档恢复
	player.talents.clear()
	player._recalc_talent_bonus()
	player.learn_talent(DataRegistry.get_talent("talent.core.strong"))
	player.learn_talent(DataRegistry.get_talent("talent.core.toughness"))
	_main._save_game()
	player.talents.clear()
	player._recalc_talent_bonus()
	_main._load_game()
	_check("talents persist via save", player.has_talent("talent.core.strong") and player.has_talent("talent.core.toughness"), "count=%d" % player.talents.size())
	_check("max_hp restored from talents", player.max_hp == Player3D.PLAYER_MAX_HP + 15.0, "max=%.0f" % player.max_hp)

	print("RESULT: %s (%d fails)" % ["ALL PASS" if _fails == 0 else "HAS FAILS", _fails])
	get_tree().quit(0 if _fails == 0 else 1)
