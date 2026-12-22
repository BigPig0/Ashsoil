extends Node
## Stylized Realism 视觉规范回归：统一色调映射 / 智能材质库 / 主角模型重制 / 角色动作曲线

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
	EventBus.unsubscribe("mods_loaded", _on_mods_loaded)
	SaveSystem.use_test_storage("visual_style")
	await _run_checks()
	print("RESULT visual_style fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _all_mesh_materials(root: Node3D) -> Array:
	var out: Array = []
	for node in root.find_children("*", "MeshInstance3D", true, false):
		var mi: MeshInstance3D = node
		if mi.mesh == null:
			continue
		for i in mi.mesh.get_surface_count():
			var m: Material = mi.get_active_material(i)
			if m is StandardMaterial3D:
				out.append(m)
	return out


func _run_checks() -> void:
	# ① 配置：统一色调映射 + 智能材质键
	var cfg = DataRegistry.get_data("worldgen", "worldgen.visual_style")
	_check("visual_style config loaded", cfg is Dictionary and (cfg as Dictionary).has("tonemap")
		and (cfg as Dictionary).has("materials"), str((cfg as Dictionary).keys() if cfg is Dictionary else ""))
	var tm: Dictionary = (cfg as Dictionary).get("tonemap", {}) if cfg is Dictionary else {}
	_check("unified tonemap configured (filmic)", str(tm.get("mode", "")) == "filmic"
		and float(tm.get("exposure", 0.0)) > 0.5, str(tm.get("mode", "")))
	var mats: Dictionary = (cfg as Dictionary).get("materials", {}) if cfg is Dictionary else {}
	var keys_ok: bool = true
	for k in ["wood", "stone", "metal", "cloth", "leather", "skin", "hair", "eye", "water", "terrain", "emissive"]:
		if not mats.has(k) or not (mats[k] is Dictionary):
			keys_ok = false
	_check("smart material keys complete", keys_ok, str(mats.keys()))

	# ② Environment：两视角共用同一 tonemap/AO/glow，主场景环境由配置驱动
	var main: Main3D = Main3D.new()
	add_child(main)
	for i in 16:
		await get_tree().process_frame
	var env: Environment = main.world_environment.environment if main.world_environment != null else null
	_check("main environment smart tonemap", env != null and env.tonemap_mode == SmartMaterial.tone_mapper_index(str(tm.get("mode", "filmic")))
		and is_equal_approx(env.tonemap_exposure, float(tm.get("exposure", 1.0)))
		and env.ssao_enabled == bool(tm.get("ssao_enabled", true))
		and env.glow_enabled == bool(tm.get("glow_enabled", true)),
		"exposure=%.2f ssao=%s" % [env.tonemap_exposure if env != null else 0.0, str(env.ssao_enabled) if env != null else "?"])
	# 材质套用：物品模型与角色材质都获得统一 rim/roughness
	var axe: Dictionary = DataRegistry.get_data("tools", "tool.axe.wood")
	var axe_model: Node3D = PathResolver.load_model_for_data(axe)
	var tuned: bool = false
	if axe_model != null:
		for m in _all_mesh_materials(axe_model):
			var sm: StandardMaterial3D = m
			if sm.rim_enabled:
				tuned = true
		axe_model.free()
	_check("loaded GLB materials tuned by SmartMaterial", tuned, "")
	var cm: CharacterModel = CharacterModel.new()
	add_child(cm)
	cm.set_customization_enabled(true)
	_check("character smart materials (skin matte/hair/upper rim+roughness)",
		cm._skin_mat.rim_enabled and is_equal_approx(cm._skin_mat.roughness, 0.84)
		and is_equal_approx(cm._skin_mat.metallic_specular, 0.18)
		and is_equal_approx(cm._skin_mat.clearcoat, 0.0)
		and cm._hair_mat.rim_enabled and is_equal_approx(cm._hair_mat.roughness, 0.64)
		and cm._upper_mat.rim_enabled and cm._pupil_mat.albedo_color.r < 0.2,
		"skin_r=%.2f skin_spec=%.2f hair_r=%.2f" % [cm._skin_mat.roughness, cm._skin_mat.metallic_specular, cm._hair_mat.roughness])
	# 眼睑/睫毛弧使用肤色材质，避免深色下垂弧线导致双眼呈“囧”字
	var lash_ok: bool = true
	for m in cm._variant_meshes.get("Eyes", {}).get(0, []):
		var lmi: MeshInstance3D = m
		if lmi.name.contains("lash"):
			lash_ok = lash_ok and lmi.get_surface_override_material(0) == cm._skin_mat
	_check("eye lash arcs use skin material (no droopy 囧 eyes)", lash_ok, "")

	# ③ 主角模型重制内容：瞳孔/睫毛/耳廓/发丝细缕 + 规模
	var player_path: String = PathResolver.resolve_asset("core", CharacterModel.MODEL_RELATIVE_PATH)
	var scene: Node3D = PathResolver.load_asset_scene(player_path)
	_check("rebuilt player glb loads", scene != null)
	if scene != null:
		_check("player has pupil/lash/ear helix/hair wisp parts",
			scene.find_child("Eyes_0_pupil_l", true, false) != null
			and scene.find_child("Eyes_0_lash_l", true, false) != null
			and scene.find_child("EarHelixL", true, false) != null
			and scene.find_child("Hair_2_tuft_l_w0", true, false) != null,
			"")
		scene.free()
	_check("player model file non-trivial size", FileAccess.file_exists(player_path)
		and FileAccess.get_file_as_bytes(player_path).size() > 1_000_000,
		"%d KB" % int(FileAccess.get_file_as_bytes(player_path).size() / 1024) if FileAccess.file_exists(player_path) else "0")

	# ④ 动作曲线：待机呼吸/攻击预备-发力/下蹲/泳姿
	cm.animate(0.016, 0.0, false)
	for i in 30:
		cm.animate(0.016, 0.0, false)
	var a0: float = cm._torso_mesh.rotation.x if cm._torso_mesh != null else 0.0
	for i in 45:
		cm.animate(0.016, 0.0, false)
	var a1: float = cm._torso_mesh.rotation.x if cm._torso_mesh != null else 0.0
	_check("idle breathing animates torso", absf(a1 - a0) > 0.001, "%.4f→%.4f" % [a0, a1])
	_check("idle arms spread outward (not clipping torso)",
		cm.arm_left.rotation.z < -0.2 and cm.arm_right.rotation.z > 0.2
		and cm.get_hand_clearance_x() >= 0.33,
		"L=%.2f R=%.2f clear=%.2f" % [cm.arm_left.rotation.z, cm.arm_right.rotation.z,
			cm.get_hand_clearance_x()])
	cm.play_attack()
	var arm_before: float = cm.arm_right.rotation.x if cm.arm_right != null else 0.0
	for i in 8:
		cm.animate(0.016, 0.0, false)
	var arm_windup: float = cm.arm_right.rotation.x if cm.arm_right != null else 0.0
	for i in 32:
		cm.animate(0.016, 0.0, false)
	var arm_after: float = cm.arm_right.rotation.x if cm.arm_right != null else 0.0
	_check("attack has windup and recovery curve", absf(arm_windup - arm_before) > 0.05
		and absf(arm_after - arm_windup) > 0.15, "%.2f→%.2f→%.2f" % [arm_before, arm_windup, arm_after])
	for i in 60:
		cm.animate(0.016, 0.0, false, false, true)
	_check("crouch lowers model smoothly", cm.scale.y < 0.90, "scale=%.2f" % cm.scale.y)
	for i in 30:
		cm.animate(0.016, 0.0, false, false, false)
	_check("stand restores scale", cm.scale.y > 0.95, "scale=%.2f" % cm.scale.y)
	for i in 20:
		cm.animate(0.016, 0.0, false, true, false)
	_check("swim lean pose preserved", cm._torso_mesh != null and cm._torso_mesh.rotation.x < -0.3,
		"torso=%.2f" % (cm._torso_mesh.rotation.x if cm._torso_mesh != null else 0.0))
