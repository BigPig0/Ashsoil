extends Node
## 临时校验脚本（用后删除）：3D 原生创建界面——角色（3D 预览/外观/属性/先天）+ 世界表单 + 数据直通游戏

var _fails: int = 0


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		print("PASS  %s %s" % [name, detail])
	else:
		_fails += 1
		print("FAIL  %s %s" % [name, detail])


func _ready() -> void:
	SaveSystem.use_test_storage("creation3d")
	EventBus.subscribe("mods_loaded", _on_mods_loaded)


func _on_mods_loaded(_data = null) -> void:
	_run_checks()


func _run_checks() -> void:
	# ① 3D 角色创建界面：实例化 + 3D 预览存在 + 控件齐全
	var creation: CharacterCreationUI3D = CharacterCreationUI3D.new()
	add_child(creation)
	creation.open()
	await get_tree().process_frame
	_check("creation 3d preview exists", creation._preview_model != null and creation._preview_subviewport != null, "")
	_check("creation controls", creation._name_input != null and creation._style_tiles.has("hair") and creation._color_buttons.size() == 6, "colors=%d" % creation._color_buttons.size())
	_check("creation customization controls", creation._height_slider != null and creation._weight_slider != null
		and creation._style_tiles.has("face") and creation._style_tiles.has("eyes")
		and creation._style_tiles.has("outfit_top") and creation._style_tiles.has("outfit_shoes"),
		"styles=%d" % creation._style_tiles.size())
	_check("creation facial 4/16 styles", creation._style_tiles.has("face") and creation._style_tiles["face"].size() == 4
		and creation._style_tiles["eyes"].size() == 16 and creation._style_tiles["brows"].size() == 16
		and creation._style_tiles["nose"].size() == 4 and creation._style_tiles["mouth"].size() == 16,
		"face=%d" % creation._style_tiles.get("face", {}).size())
	_check("creation hair/torso styles", creation._style_tiles.has("hair") and creation._style_tiles["hair"].size() == 20
		and creation._style_tiles.has("torso") and creation._style_tiles["torso"].size() == 4,
		"hair=%d torso=%d" % [creation._style_tiles.get("hair", {}).size(), creation._style_tiles.get("torso", {}).size()])
	_check("innate offers rolled", creation._offers.size() >= 4, "offers=%d" % creation._offers.size())
	# 随机属性按钮：不包含异能等非创建属性；重掷属性点并刷新先天候选
	var attr_ids: Array[String] = []
	for cfg_v in creation._configured_attrs():
		attr_ids.append(str((cfg_v as Dictionary).get("id", "")))
	_check("creation attrs exclude mod ability attrs", attr_ids.size() == 3
		and not attr_ids.has("attr.affinity") and not attr_ids.has("attr.ability_proficiency"),
		str(attr_ids))
	var sum_a: int = 0
	for v in creation._attributes.values():
		sum_a += int(v)
	_check("random attrs budget valid", sum_a == 30 and creation._attributes.size() == 3, str(creation._attributes))
	var changed_attr: bool = false
	for attempt in 12:
		var prev: Dictionary = creation._attributes.duplicate(true)
		creation._attr_rand_btn.pressed.emit()
		if creation._attributes != prev:
			changed_attr = true
			break
	_check("random attributes button changes values", changed_attr, str(creation._attributes))
	_check("random attributes rerolls innate offers", creation._offers.size() >= 4
		and creation._offer_buttons.size() == creation._offers.size()
		and creation._selected_innate.is_empty(), "offers=%d" % creation._offers.size())
	var label_ok: bool = true
	for k in creation._attributes:
		if creation._attr_labels.has(k) and (creation._attr_labels[k] as Label).text != str(int(creation._attributes[k])):
			label_ok = false
	_check("attribute labels refreshed", label_ok, "")

	# ② 操作：设置姓名/外观/属性/先天 → 确认 → 数据签名正确
	creation._name_input.text = "3D旅人"
	creation._select_style("hair", 3, false)
	# 外观经颜色选择器读取（预览模型同步由回调驱动）
	creation._color_buttons["skin_color"].color = Color(0.3, 0.6, 0.9)
	creation._preview_model.set_appearance_all({"hairstyle": 3, "skin_color": Color(0.3, 0.6, 0.9)})
	creation._attributes = {"strength": 12, "agility": 10, "speed": 8}
	creation._selected_innate = creation._offers[0]
	var confirmed_data: Array = []
	creation.confirmed.connect(func(appearance: Dictionary, char_name: String, attributes: Dictionary, skills: Array) -> void:
		confirmed_data.clear()
		confirmed_data.append(appearance)
		confirmed_data.append(char_name)
		confirmed_data.append(attributes)
		confirmed_data.append(skills))
	creation._on_confirm()
	_check("confirm emits data", confirmed_data.size() == 4, "size=%d" % confirmed_data.size())
	if confirmed_data.size() == 4:
		var appearance: Dictionary = confirmed_data[0]
		var char_name: String = confirmed_data[1]
		var attributes: Dictionary = confirmed_data[2]
		var skills: Array = confirmed_data[3]
		_check("appearance html colors", str(appearance.get("skin_color", "")).begins_with("#"), str(appearance.get("skin_color")))
		_check("hairstyle stored", int(appearance.get("hairstyle", -1)) == 3, "")
		_check("customization stored", appearance.has("face_style") and appearance.has("outfit_top")
			and appearance.has("height") and appearance.has("weight"), str(appearance))
		_check("name correct", char_name == "3D旅人", char_name)
		_check("attributes correct", int(attributes.get("strength", 0)) == 12 and int(attributes.get("speed", 0)) == 8, str(attributes))
		_check("innate in skills", skills.size() == 1 and str(skills[0].get("category", "")) != "", str(skills))

	# ③ 创建的数据 = 游戏使用：创建角色 + 进 3D 验证外观/属性/先天发放
	GameManager.create_new_character(confirmed_data[0], confirmed_data[1], confirmed_data[2], confirmed_data[3])
	var world_meta: Dictionary = GameManager.create_new_world({"world_name": "流程验证", "seed_str": "creation3d", "difficulty": 1, "temperature_mode": "inferno", "death_rule": "all"})
	GameManager.enter_game(GameManager.current_character, world_meta)
	var main3d: Main3D = (load("res://Scenes/Main3D.tscn") as PackedScene).instantiate()
	add_child(main3d)
	for i in 20:
		await get_tree().process_frame
	var model: CharacterModel = main3d.player.get_model()
	var skin: Color = model._skin_mat.albedo_color
	_check("creation appearance applied to 3d model", absf(skin.r - 0.3) < 0.02 and absf(skin.b - 0.9) < 0.02, str(skin))
	_check("creation hairstyle applied", int(model.appearance.get("hairstyle", -1)) == 3, "")
	_check("creation attributes applied", int(main3d.player.attributes.get("strength", 0)) == 12, str(main3d.player.attributes))
	_check("world temperature mode applied", main3d.time_system != null and main3d.time_system._temperature_mode == TimeSystem.TemperatureMode.INFERNO,
		"mode=%d" % (main3d.time_system._temperature_mode if main3d.time_system != null else -1))
	# 先天发放：候选条目按 category 入包/学习
	var innate: Dictionary = confirmed_data[3][0]
	var innate_cat: String = str(innate.get("category", ""))
	var innate_id: String = str(innate.get("id", ""))
	match innate_cat:
		"talent":
			_check("innate talent learned", main3d.player.has_talent(innate_id), innate_id)
		_:
			_check("innate item granted", main3d.player.get_item_count(innate_id) >= 1, "%s x%d" % [innate_id, main3d.player.get_item_count(innate_id)])

	# ④ 3D 世界创建表单：字段 → create_new_world meta 全量
	var world_creation: WorldCreationUI3D = WorldCreationUI3D.new()
	add_child(world_creation)
	world_creation.open()
	world_creation._name_input.text = "3D新世界"
	world_creation._size_option.selected = 2
	world_creation._seed_input.text = "myseed3d"
	world_creation._difficulty_option.selected = 2
	world_creation._temperature_option.selected = 3
	world_creation._death_rule_option.selected = 1
	world_creation._cycle_input.value = 600.0
	var meta_confirmed: Array = []
	world_creation.confirmed.connect(func(meta: Dictionary) -> void:
		meta_confirmed.clear()
		meta_confirmed.append(meta))
	world_creation._on_confirm()
	_check("world form meta full", meta_confirmed.size() == 1 and (meta_confirmed[0] as Dictionary).get("world_name", "") == "3D新世界" and int((meta_confirmed[0] as Dictionary).get("seed", 0)) == String("myseed3d").hash() and int((meta_confirmed[0] as Dictionary).get("difficulty", 0)) == 2 and str((meta_confirmed[0] as Dictionary).get("temperature_mode", "")) == "cold" and str((meta_confirmed[0] as Dictionary).get("death_rule", "")) == "hotbar" and float((meta_confirmed[0] as Dictionary).get("cycle_duration_seconds", 0)) == 600.0, "")
	_check("world size stored", meta_confirmed.size() == 1 and (meta_confirmed[0] as Dictionary).get("world_size", []) == [2048, 2048], str(meta_confirmed))

	print("RESULT: %s (%d fails)" % ["ALL PASS" if _fails == 0 else "HAS FAILS", _fails])
	get_tree().quit(0 if _fails == 0 else 1)
