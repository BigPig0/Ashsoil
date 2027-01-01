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
	await get_tree().process_frame
	_check("creation 3d preview exists", creation._preview_model != null and creation._preview_subviewport != null, "")
	_check("creation controls", creation._name_input != null and creation._style_tiles.has("hair") and creation._color_buttons.size() == 7
		and creation._color_buttons.has("mouth_color"), "colors=%d" % creation._color_buttons.size())
	# 首次进入创建页即全部随机：姓名/属性/外观不是固定默认值
	var default_look: bool = true
	for key in creation._color_buttons:
		if (creation._color_buttons[key] as ColorPickerButton).color != CharacterCreationUI3D.DEFAULT_COLORS[key]:
			default_look = false
	for kind in creation._selected_style:
		var default_style: int = 1 if kind == "hair" else 0
		if int(creation._selected_style[kind]) != default_style:
			default_look = false
	var attr_sum: int = 0
	for k in creation._attributes.keys():
		if str(k) != "backpack":
			attr_sum += int(creation._attributes[k])
	var bp_val: int = int(creation._attributes.get("backpack", -1))
	_check("first open randomizes name/attributes/appearance", creation._name_input.text.strip_edges() != ""
		and attr_sum == 30 and bp_val >= 30 and bp_val <= 60 and not default_look,
		"name=%s attrs=%s default_look=%s" % [creation._name_input.text, str(creation._attributes), str(default_look)])
	# 三列布局：左预览 / 中姓名·属性·天赋 / 右捏脸铺满到最右
	var preview_rect: Rect2 = creation._preview_frame.get_global_rect()
	var info_rect: Rect2 = creation._info_frame.get_global_rect()
	var custom_rect: Rect2 = creation._custom_frame.get_global_rect()
	var vp_w: float = creation.get_viewport().get_visible_rect().size.x
	_check("creation columns left-to-right fill right edge", preview_rect.end.x <= info_rect.position.x + 2.0
		and info_rect.end.x <= custom_rect.position.x + 2.0 and preview_rect.position.x <= 60.0
		and custom_rect.end.x >= vp_w - 60.0 and custom_rect.size.x > info_rect.size.x * 2.0,
		"preview=%s info=%s custom=%s vp_w=%.0f" % [str(preview_rect), str(info_rect), str(custom_rect), vp_w])
	_check("info column holds name/attrs/basic talents/innate", creation._info_frame.is_ancestor_of(creation._name_input)
		and creation._info_frame.is_ancestor_of(creation._attr_rand_btn)
		and creation._info_frame.is_ancestor_of(creation._basic_talent_label)
		and creation._info_frame.is_ancestor_of(creation._innate_grid), "")
	var face_tile: Button = creation._style_tiles["face"][0] as Button
	_check("customization column holds face parts", creation._custom_frame.is_ancestor_of(creation._height_slider)
		and creation._custom_frame.is_ancestor_of(face_tile), "")
	# 部件顺序：躯干→脸型→发型→眉毛→眼睛→鼻子→嘴
	var part_order_actual: Array = creation._style_sections.keys().slice(0, 7)
	_check("part order torso/face/hair/brows/eyes/nose/mouth", part_order_actual == ["torso", "face", "hair", "brows", "eyes", "nose", "mouth"],
		str(part_order_actual))
	# 标题行：不显示选中项名；颜色选择器靠左紧跟部件名且垂直居中
	var header_ok: bool = true
	for kind in ["hair", "eyes", "mouth", "outfit_top", "outfit_bottom", "outfit_shoes"]:
		var title_lbl: Label = creation._style_header_labels.get(kind, null) as Label
		var picker: ColorPickerButton = creation._style_header_color_pickers.get(kind, null) as ColorPickerButton
		if title_lbl == null or picker == null or title_lbl.get_parent().get_child_count() != 2:
			header_ok = false
			continue
		var gap: float = picker.position.x - (title_lbl.position.x + title_lbl.size.x)
		var cy_title: float = title_lbl.position.y + title_lbl.size.y * 0.5
		var cy_picker: float = picker.position.y + picker.size.y * 0.5
		if gap < 2.0 or gap > 22.0 or absf(cy_title - cy_picker) > 4.0:
			header_ok = false
	_check("part header has no selected name, color picker left next to title aligned", header_ok,
		"pickers=%d" % creation._style_header_color_pickers.size())
	# 图标格子尺寸：眼睛加宽、发型/脸型/鼻子放大
	var eyes_tile: Button = creation._style_tiles["eyes"][0] as Button
	var hair_tile: Button = creation._style_tiles["hair"][0] as Button
	var nose_tile: Button = creation._style_tiles["nose"][0] as Button
	_check("eyes tile widened; hair/face/nose tiles enlarged", eyes_tile.custom_minimum_size.x > eyes_tile.custom_minimum_size.y
		and eyes_tile.custom_minimum_size.x >= 100.0 and hair_tile.custom_minimum_size.x >= 80.0
		and face_tile.custom_minimum_size.x >= 84.0 and nose_tile.custom_minimum_size.x >= 88.0,
		"eyes=%s hair=%s face=%s nose=%s" % [str(eyes_tile.custom_minimum_size), str(hair_tile.custom_minimum_size),
			str(face_tile.custom_minimum_size), str(nose_tile.custom_minimum_size)])
	# 捏脸图标：使用高分 3D 模型烘焙缩略图（不再是低清矢量/发光边）
	var thumb_ok: bool = true
	var thumb_detail: String = ""
	for kind in ["face", "hair", "brows", "eyes", "nose", "mouth"]:
		var tile_b: Button = creation._style_tiles[kind][0] as Button
		var icon_node: Node = tile_b.get_node_or_null("Icon")
		if not (icon_node is TextureRect) or (icon_node as TextureRect).texture == null:
			thumb_ok = false
			thumb_detail += kind + ":none "
			continue
		var tex: Texture2D = (icon_node as TextureRect).texture
		thumb_detail += "%s:%dx%d " % [kind, tex.get_width(), tex.get_height()]
		if tex.get_width() < 300 or tex.get_height() < 200:
			thumb_ok = false
	_check("face parts use baked high-res 3D rendered thumbnails", thumb_ok, thumb_detail)
	# 图标配色：发型/眉毛为自然发色（非全白），眉毛带肤色额头底
	var hair_tex: Texture2D = creation._style_icon_texture("hair", 1)
	var hair_brown: bool = false
	var hair_white: int = 0
	var hair_skin_bg: bool = false
	if hair_tex != null:
		var himg: Image = hair_tex.get_image()
		var corner: Color = himg.get_pixel(1, 1)
		hair_skin_bg = corner.a > 0.95 and corner.r > 0.8 and corner.g > 0.65 and corner.b > 0.55
		for y in range(0, himg.get_height(), 6):
			for x in range(0, himg.get_width(), 6):
				var c: Color = himg.get_pixel(x, y)
				if c.a <= 0.7:
					continue
				if c.r > c.g and c.g > c.b and c.r < 0.6:
					hair_brown = true
				if c.r > 0.85 and c.g > 0.85 and c.b > 0.85:
					hair_white += 1
	_check("hair icon natural brown on skin background (no white silhouette)", hair_brown and hair_white == 0 and hair_skin_bg,
		"brown=%s white=%d skin_bg=%s" % [str(hair_brown), hair_white, str(hair_skin_bg)])
	var brow_tex: Texture2D = creation._style_icon_texture("brows", 0)
	var brow_skin: bool = false
	var brow_dark: bool = false
	if brow_tex != null:
		var bimg: Image = brow_tex.get_image()
		for y in range(0, bimg.get_height(), 4):
			for x in range(0, bimg.get_width(), 4):
				var c2: Color = bimg.get_pixel(x, y)
				if c2.a <= 0.9:
					continue
				if c2.r > 0.8 and c2.g > 0.65 and c2.b > 0.55:
					brow_skin = true
				if c2.r < 0.45 and c2.g < 0.35 and c2.b < 0.3:
					brow_dark = true
	_check("brow icon natural dark brows on skin background", brow_skin and brow_dark,
		"skin=%s dark=%s" % [str(brow_skin), str(brow_dark)])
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
	var extra_ids: Array[String] = []
	for cfg_v in creation._extra_random_attrs():
		extra_ids.append(str((cfg_v as Dictionary).get("id", "")))
	_check("creation attrs exclude mod ability attrs", attr_ids.size() == 3
		and not attr_ids.has("attr.affinity") and not attr_ids.has("attr.ability_proficiency")
		and extra_ids.has("attr.backpack"),
		str(attr_ids) + " extra=" + str(extra_ids))
	var sum_a: int = 0
	for k in creation._attributes.keys():
		if str(k) != "backpack":
			sum_a += int(creation._attributes[k])
	var bp_now: int = int(creation._attributes.get("backpack", -1))
	_check("random attrs budget valid (backpack 30-60 rolled separately)", sum_a == 30
		and creation._attributes.size() == 4 and bp_now >= 30 and bp_now <= 60, str(creation._attributes))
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
	var basic_ok: bool = creation._basic_talents is Dictionary and creation._basic_talent_label != null \
		and not creation._basic_talent_label.text.is_empty()
	for bk in creation._basic_talents.keys():
		var bv = creation._basic_talents[bk]
		if not (bv is Dictionary) or not (bv as Dictionary).has("speed_mult") or not (bv as Dictionary).has("stamina_mult"):
			basic_ok = false
	_check("creation rolls basic talents + shows summary", basic_ok, str(creation._basic_talents))

	# ② 操作：设置姓名/外观/属性/先天 → 确认 → 数据签名正确
	creation._name_input.text = "3D旅人"
	creation._select_style("hair", 3, false)
	# 外观经颜色选择器读取（预览模型同步由回调驱动）
	creation._color_buttons["skin_color"].color = Color(0.3, 0.6, 0.9)
	creation._color_buttons["mouth_color"].color = Color(0.2, 0.4, 0.6)
	creation._preview_model.set_appearance_all({"hairstyle": 3, "skin_color": Color(0.3, 0.6, 0.9), "mouth_color": Color(0.2, 0.4, 0.6)})
	creation._attributes = {"strength": 12, "agility": 10, "speed": 8, "backpack": 42}
	creation._selected_innate = creation._offers[0]
	var confirmed_data: Array = []
	creation.confirmed.connect(func(appearance: Dictionary, char_name: String, attributes: Dictionary, skills: Array, basic_talents: Dictionary) -> void:
		confirmed_data.clear()
		confirmed_data.append(appearance)
		confirmed_data.append(char_name)
		confirmed_data.append(attributes)
		confirmed_data.append(skills)
		confirmed_data.append(basic_talents))
	creation._on_confirm()
	_check("confirm emits data", confirmed_data.size() == 5, "size=%d" % confirmed_data.size())
	if confirmed_data.size() == 5:
		var appearance: Dictionary = confirmed_data[0]
		var char_name: String = confirmed_data[1]
		var attributes: Dictionary = confirmed_data[2]
		var skills: Array = confirmed_data[3]
		var basic_talents: Dictionary = confirmed_data[4]
		_check("basic talents emitted", basic_talents == creation._basic_talents, str(basic_talents))
		_check("appearance html colors", str(appearance.get("skin_color", "")).begins_with("#"), str(appearance.get("skin_color")))
		_check("hairstyle stored", int(appearance.get("hairstyle", -1)) == 3, "")
		_check("customization stored", appearance.has("face_style") and appearance.has("outfit_top")
			and appearance.has("height") and appearance.has("weight") and appearance.has("mouth_color"), str(appearance))
		_check("name correct", char_name == "3D旅人", char_name)
		_check("attributes correct", int(attributes.get("strength", 0)) == 12 and int(attributes.get("speed", 0)) == 8
			and int(attributes.get("backpack", 0)) == 42, str(attributes))
		_check("innate in skills", skills.size() == 1 and str(skills[0].get("category", "")) != "", str(skills))

	# ③ 创建的数据 = 游戏使用：创建角色 + 进 3D 验证外观/属性/先天发放
	GameManager.create_new_character(confirmed_data[0], confirmed_data[1], confirmed_data[2], confirmed_data[3], confirmed_data[4])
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
	var mouth_col: Color = model._mouth_mat.albedo_color
	_check("creation mouth color applied to model", absf(mouth_col.r - 0.2) < 0.02 and absf(mouth_col.g - 0.4) < 0.02 and absf(mouth_col.b - 0.6) < 0.02,
		str(mouth_col))
	_check("creation attributes applied", int(main3d.player.attributes.get("strength", 0)) == 12
		and int(main3d.player.attributes.get("backpack", 0)) == 42, str(main3d.player.attributes))
	_check("backpack attribute controls inventory capacity", main3d.player.inv.inventory.size() == 42,
		"capacity=%d" % main3d.player.inv.inventory.size())
	_check("creation basic talents applied", main3d.player.basic_talents == confirmed_data[4], str(main3d.player.basic_talents))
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
	# 创建选择唯一生效：不追发随机开局天赋/默认物资/自动异能；背包只含所选先天
	var expected_talents: int = 1 if innate_cat == "talent" else 0
	_check("talents match creation choice only", main3d.player.talents.size() == expected_talents
		and (expected_talents == 0 or main3d.player.has_talent(innate_id)),
		"talents=%d expected=%d" % [main3d.player.talents.size(), expected_talents])
	var inventory_total: int = 0
	for slot in main3d.player.inv.inventory:
		if slot is Dictionary:
			inventory_total += int((slot as Dictionary).get("quantity", 1))
	for slot in main3d.player.inv.hotbar:
		if slot is Dictionary:
			inventory_total += int((slot as Dictionary).get("quantity", 1))
	var expected_items: int = int(innate.get("quantity", 1)) if innate_cat in ["item", "tool", "skill"] else 0
	_check("no extra default items in inventory", inventory_total == expected_items
		and not main3d.player.get_hotbar_selected_item().get("id", "").begins_with("ability.fire."),
		"items=%d expected=%d" % [inventory_total, expected_items])

	# ④ 3D 世界创建表单：表单字段 → 分步预览生成 → 玩家确认/重新生成 → meta 与预览图
	var world_creation: WorldCreationUI3D = WorldCreationUI3D.new()
	add_child(world_creation)
	world_creation.open()
	_check("no preview before world generation", world_creation._preview_texture != null
		and world_creation._preview_texture.texture == null and world_creation._gen_state == WorldCreationUI3D.GenState.READY,
		"state=%d" % world_creation._gen_state)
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
	var seen_status: Dictionary = {}
	var seen_textures: Dictionary = {}
	var saw_confirm_before_done: bool = world_creation._confirm_btn.visible
	for wait_i in 1500:
		if world_creation.is_generation_done():
			break
		if world_creation._preview_status != null:
			seen_status[world_creation._preview_status.text] = true
		if world_creation._preview_texture != null and world_creation._preview_texture.texture != null:
			seen_textures[str(world_creation._preview_texture.texture.get_rid())] = true
		await get_tree().process_frame
	_check("preview updates across staged generation", world_creation.is_generation_done()
		and seen_status.size() >= 4 and seen_textures.size() >= 4,
		"statuses=%d textures=%d" % [seen_status.size(), seen_textures.size()])
	_check("not confirmed automatically after generation", meta_confirmed.is_empty() and not saw_confirm_before_done
		and world_creation._confirm_btn.visible and world_creation._regenerate_btn.visible
		and not world_creation._create_btn.visible, "")
	var first_img: Image = world_creation.get_generated_preview_image()
	var first_img_bytes: PackedByteArray = first_img.get_data() if first_img != null else PackedByteArray()
	var first_seed_text: String = world_creation._seed_input.text
	# 不满意 → 重新生成（新种子 + 新预览，不创建世界）
	world_creation._on_regenerate()
	for wait_i in 1500:
		if world_creation.is_generation_done():
			break
		await get_tree().process_frame
	var second_img: Image = world_creation.get_generated_preview_image()
	var second_bytes: PackedByteArray = second_img.get_data() if second_img != null else PackedByteArray()
	_check("regenerate rerolls seed and preview", world_creation._seed_input.text != first_seed_text
		and second_bytes.size() > 0 and second_bytes != first_img_bytes and meta_confirmed.is_empty(),
		"seed %s→%s" % [first_seed_text, world_creation._seed_input.text])
	# 改回原种子并重新生成 → 确认创建
	world_creation._seed_input.text = "myseed3d"
	world_creation._on_confirm()
	for wait_i in 1500:
		if world_creation.is_generation_done():
			break
		await get_tree().process_frame
	_check("confirm kept pending before final click", meta_confirmed.is_empty() and world_creation.is_generation_done(), "")
	world_creation._on_confirm_final()
	_check("world form meta full", meta_confirmed.size() == 1 and (meta_confirmed[0] as Dictionary).get("world_name", "") == "3D新世界" and int((meta_confirmed[0] as Dictionary).get("seed", 0)) == String("myseed3d").hash() and int((meta_confirmed[0] as Dictionary).get("difficulty", 0)) == 2 and str((meta_confirmed[0] as Dictionary).get("temperature_mode", "")) == "cold" and str((meta_confirmed[0] as Dictionary).get("death_rule", "")) == "hotbar" and float((meta_confirmed[0] as Dictionary).get("cycle_duration_seconds", 0)) == 600.0, "")
	_check("world size stored", meta_confirmed.size() == 1 and (meta_confirmed[0] as Dictionary).get("world_size", []) == [2048, 2048], str(meta_confirmed))
	_check("new world uses preview image as initial card preview", meta_confirmed.size() == 1
		and SaveSystem.load_world_preview(str((meta_confirmed[0] as Dictionary).get("world_id", ""))) != null, "")
	_check("new world flags enabled", meta_confirmed.size() == 1
		and bool((meta_confirmed[0] as Dictionary).get("region_content", false))
		and bool((meta_confirmed[0] as Dictionary).get("initial_surface_population", false)), "")

	# ⑤ 主菜单进入角色创建页：必须走 open()（首次进入即随机姓名/属性/外观）
	var menu: MainMenu = MainMenu.new()
	add_child(menu)
	await get_tree().process_frame
	menu._show_character_creation()
	await get_tree().process_frame
	var menu_creation: CharacterCreationUI3D = menu._character_creation
	var menu_look_changed: bool = false
	if menu_creation != null:
		for key in menu_creation._color_buttons:
			if (menu_creation._color_buttons[key] as ColorPickerButton).color != CharacterCreationUI3D.DEFAULT_COLORS[key]:
				menu_look_changed = true
	_check("main menu character creation entry randomizes first open", menu_creation != null and menu_creation.visible
		and menu_creation._name_input != null and menu_creation._name_input.text.strip_edges() != "" and menu_look_changed,
		"visible=%s name=%s" % [str(menu_creation != null and menu_creation.visible), str(menu_creation._name_input.text if menu_creation != null and menu_creation._name_input != null else "")])
	menu.queue_free()

	print("RESULT: %s (%d fails)" % ["ALL PASS" if _fails == 0 else "HAS FAILS", _fails])
	get_tree().quit(0 if _fails == 0 else 1)
