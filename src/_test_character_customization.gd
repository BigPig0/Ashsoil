extends Node
## 临时校验：角色捏脸/服装定制数据、CharacterModel 部件、身高/体重、装备覆盖恢复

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
	var all: Array = DataRegistry.get_all("customization")
	_check("customization_loaded", all.size() >= 40, "count=%d" % all.size())
	var kinds: Dictionary = {}
	for entry_v in all:
		if entry_v is Dictionary:
			var kind: String = str((entry_v as Dictionary).get("kind", ""))
			kinds[kind] = int(kinds.get(kind, 0)) + 1
	_check("customization_kinds", int(kinds.get("hair", 0)) == 20 and int(kinds.get("torso", 0)) == 4
		and int(kinds.get("face", 0)) == 4
		and int(kinds.get("eyes", 0)) == 16 and int(kinds.get("brows", 0)) == 16
		and int(kinds.get("nose", 0)) == 4 and int(kinds.get("mouth", 0)) == 16
		and int(kinds.get("outfit_top", 0)) == 4
		and int(kinds.get("outfit_bottom", 0)) == 4 and int(kinds.get("outfit_shoes", 0)) == 4,
		str(kinds))

	var model: CharacterModel = CharacterModel.new()
	add_child(model)
	model.set_customization_enabled(true)
	_check("customization_enabled", model.customization_enabled, "")
	_check("custom_parts_built", model._custom_parts.size() >= 10, "parts=%d" % model._custom_parts.size())
	_check("hair_parts_built", model.hair_node.get_child_count() > 0, "hair=%d" % model.hair_node.get_child_count())
	_check("default_shoes_hidden", model._default_shoes.size() == 2 and not (model._default_shoes[0] as MeshInstance3D).visible, "")
	# 玩家着衣模式：被服装接替的基础皮肤件必须隐藏（防衣下露肤）
	var covered_hidden: bool = true
	for mesh_v in ((model._variant_meshes.get("Torso", {}) as Dictionary).get(0, []) as Array):
		var tmesh: MeshInstance3D = mesh_v
		if model._is_covered_torso_part(tmesh.name) and tmesh.visible:
			covered_hidden = false
	_check("covered base body hidden while dressed", covered_hidden, "")
	var b1_skin: int = 0
	for mesh_v in ((model._variant_meshes.get("Bottom", {}) as Dictionary).get(1, []) as Array):
		if (mesh_v as MeshInstance3D).name.contains("kneeskin"):
			b1_skin += 1
	var b2_skin: int = 0
	for mesh_v in ((model._variant_meshes.get("Bottom", {}) as Dictionary).get(2, []) as Array):
		if (mesh_v as MeshInstance3D).name.contains("legskin"):
			b2_skin += 1
	_check("exposed skin meshes under bottoms present", b1_skin == 2 and b2_skin == 2,
		"shorts=%d skirt=%d" % [b1_skin, b2_skin])
	# 4 体型 = 完整身体变体；服装按 体型*4+款式 生成；玩家模式隐藏被服装接替的基础身体部件
	for t in 4:
		_check("torso %d has 2 feet + full body parts" % t,
			(model._torso_feet.get(t, []) as Array).size() == 2
			and (model._variant_meshes.get("Torso", {}) as Dictionary).has(t)
			and ((model._variant_meshes.get("Torso", {}) as Dictionary)[t] as Array).size() >= 30,
			"parts=%d" % (((model._variant_meshes.get("Torso", {}) as Dictionary).get(t, [])) as Array).size())
	_check("outfit variants per torso (16)",
		(model._variant_meshes.get("Top", {}) as Dictionary).size() == 16
		and (model._variant_meshes.get("Bottom", {}) as Dictionary).size() == 16
		and (model._variant_meshes.get("Shoes", {}) as Dictionary).size() == 16,
		"top=%d bottom=%d shoes=%d" % [
			(model._variant_meshes.get("Top", {}) as Dictionary).size(),
			(model._variant_meshes.get("Bottom", {}) as Dictionary).size(),
			(model._variant_meshes.get("Shoes", {}) as Dictionary).size()])

	# 旧存档外观（#RRGGBB）→ 新样式键兼容
	model.import_2d_appearance({
		"skin_color": "#4d99e6", "hair_color": "#221100", "eye_color": "#88aaff",
		"upper_color": "#336699", "lower_color": "#222233", "shoe_color": "#111111",
		"hairstyle": 5, "face_style": 3, "eye_style": 2, "brow_style": 1,
		"nose_style": 2, "mouth_style": 3,
		"outfit_top": 3, "outfit_bottom": 2, "outfit_shoes": 1,
		"height": 1.06, "weight": 1.15,
	})
	_check("appearance_styles_applied", int(model.appearance.get("face_style", -1)) == 3
		and int(model.appearance.get("outfit_top", -1)) == 3, "")
	var fs3_visible: bool = false
	var fs0_hidden: bool = true
	for mesh_v in ((model._variant_meshes.get("Eyes", {}) as Dictionary).get(2, []) as Array):
		var em: MeshInstance3D = mesh_v
		if em.name.ends_with("_f3") and em.visible:
			fs3_visible = true
		if not em.name.ends_with("_f3") and em.visible:
			fs0_hidden = false
	_check("facial features follow selected face style", fs3_visible and fs0_hidden, "")
	_check("height_leg_len", absf(model._leg_len - 0.975) < 0.01, "%.3f" % model._leg_len)
	_check("height_shoulder_shift", absf(model.arm_right.position.y - 1.455) < 0.01, "%.3f" % model.arm_right.position.y)
	_check("weight_torso", absf(model._torso_mesh.scale.x - 1.15) < 0.01, "%.3f" % model._torso_mesh.scale.x)

	# IK 段长不因身高/体重改变
	var inv: Transform3D = model.global_transform.affine_inverse()
	var shoulder: Vector3 = inv * model.arm_right.global_position
	var elbow: Vector3 = inv * model.elbow_right.global_position
	var hand: Vector3 = inv * model.hand_right.global_position
	_check("ik_upper_len_fixed", absf(shoulder.distance_to(elbow) - 0.26) < 0.01, "%.3f" % shoulder.distance_to(elbow))
	_check("ik_fore_len_fixed", absf(elbow.distance_to(hand) - 0.24) < 0.01, "%.3f" % elbow.distance_to(hand))

	# 装备覆盖：颜色/版型/头盔；清空后恢复创建默认
	var baseline_upper: Color = model._upper_mat.albedo_color
	model.set_equipment_visuals({
		"upper_color": Color(0.9, 0.1, 0.1), "lower_color": Color(0.1, 0.9, 0.1),
		"shoe_color": Color(0.1, 0.1, 0.9), "outfit_top": 2,
		"outfit_bottom": 1, "outfit_shoes": 0, "outfit_head": 2,
	})
	_check("equipment_color_override", model._upper_mat.albedo_color.r > 0.85, str(model._upper_mat.albedo_color))
	_check("equipment_style_override", model._effective_int("outfit_top", -1) == 2, "")
	_check("head_gear_hides_hair", not model.hair_node.visible, "visible=%s" % str(model.hair_node.visible))
	model.set_equipment_visuals({})
	_check("equipment_restore_color", model._upper_mat.albedo_color.is_equal_approx(baseline_upper), str(model._upper_mat.albedo_color))
	_check("equipment_restore_hair", model.hair_node.visible, "visible=%s" % str(model.hair_node.visible))

	# 快照往返（存档）
	var snapshot: Dictionary = model.get_appearance_snapshot()
	_check("snapshot_new_keys", snapshot.has("face_style") and snapshot.has("outfit_top") and snapshot.has("height"), "")
	var model2: CharacterModel = CharacterModel.new()
	add_child(model2)
	model2.set_customization_enabled(true)
	model2.restore_appearance(snapshot)
	_check("snapshot_restore", int(model2.appearance.get("face_style", -1)) == 3
		and absf(float(model2.appearance.get("height", 0.0)) - 1.06) < 0.001, "")

	# NPC（未开启定制）：只有发型可见，无五官/服装部件，但保留默认鞋
	var npc_model: CharacterModel = CharacterModel.new()
	add_child(npc_model)
	var only_hair: bool = true
	for group in ["Eyes", "Brows", "Nose", "Mouth", "Top", "Bottom", "Shoes", "Helm"]:
		for style_key in (npc_model._variant_meshes.get(group, {}) as Dictionary).keys():
			for mesh_v in npc_model._variant_meshes[group][style_key]:
				if (mesh_v as MeshInstance3D).visible:
					only_hair = false
	_check("npc_no_face_outfit_parts", only_hair, "variants=%d" % npc_model._custom_parts.size())
	_check("npc_default_shoes_visible", npc_model._default_shoes.size() == 2 and (npc_model._default_shoes[0] as MeshInstance3D).visible, "")

	print("RESULT: %s (%d fails)" % ["ALL PASS" if _fails == 0 else "HAS FAILS", _fails])
	get_tree().quit(0 if _fails == 0 else 1)
