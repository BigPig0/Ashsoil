extends RefCounted
class_name SmartMaterial
## Stylized Realism 统一智能材质与色调映射（worldgen.visual_style 数据驱动）
##
## 两视角共用同一套 Environment 色调映射（第三人称俯视 / 第一人称同参）；
## 统一 PBR 材质键（wood/stone/metal/cloth/leather/fur/organic/skin/hair/eye/water/terrain/emissive）
## 同时作用于 GLB 模型材质、程序化回退网格、地形与角色分件材质，保证跨视角观感一致。

static var _cfg: Dictionary = {}
static var _cfg_loaded: bool = false


static func get_config() -> Dictionary:
	if _cfg_loaded:
		return _cfg
	_cfg_loaded = true
	var v = DataRegistry.get_data("worldgen", "worldgen.visual_style")
	if v is Dictionary:
		_cfg = v
	return _cfg


static func params(key: String) -> Dictionary:
	## 取某智能材质键的参数（缺省回退 cloth）
	var mats_v = get_config().get("materials", {})
	if not (mats_v is Dictionary):
		return {}
	var mats: Dictionary = mats_v
	var p = mats.get(key, null)
	if p is Dictionary:
		return p
	var fallback = mats.get("cloth", {})
	return fallback if fallback is Dictionary else {}


static func apply_to(mat: StandardMaterial3D, key: String) -> void:
	## 把智能材质参数套到 StandardMaterial3D（不改 albedo，保留调用方染色）
	if mat == null:
		return
	var p: Dictionary = params(key)
	if p.is_empty():
		return
	if p.has("roughness"):
		mat.roughness = float(p["roughness"])
	if p.has("metallic"):
		mat.metallic = float(p["metallic"])
	if p.has("specular"):
		mat.metallic_specular = float(p["specular"])
	if p.has("rim") and float(p["rim"]) > 0.0:
		mat.rim_enabled = true
		mat.rim = float(p["rim"])
		mat.rim_tint = clampf(float(p.get("rim_tint", 0.5)), 0.0, 1.0)
	else:
		mat.rim_enabled = false
	if p.has("clearcoat"):
		var cc: float = float(p["clearcoat"])
		mat.clearcoat_enabled = cc > 0.0
		mat.clearcoat = cc
		mat.clearcoat_roughness = clampf(0.12 if cc > 0.3 else 0.35, 0.0, 1.0)
	if key == "skin" and p.has("subsurf"):
		mat.subsurf_scatter_enabled = true
		mat.subsurf_scatter_strength = float(p["subsurf"])


static func make_material(key: String, color: Color) -> StandardMaterial3D:
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_color = color
	apply_to(mat, key)
	return mat


static func key_for_material_name(mat_name: String) -> String:
	## 按 GLB/Blender 材质资源名归类智能材质键（_bmat 风格后缀 / player m_ 前缀）
	var n: String = mat_name.to_lower()
	if n.is_empty():
		return ""
	if n.begins_with("m_"):
		var mkey: String = n.substr(2)
		var direct: Dictionary = {
			"skin": "skin", "hair": "hair", "eye": "eye", "mouth": "organic",
			"upper": "cloth", "lower": "cloth", "shoe": "leather",
			"torso": "skin", "legs": "skin", "arm": "skin", "foot": "skin",
			"trim": "leather", "metal": "metal", "sclera": "eye", "pupil": "hair",
		}
		if direct.has(mkey):
			return str(direct[mkey])
		return "organic"
	for k in ["emit", "glow", "window", "lamp", "crystal", "flame", "fire", "light", "orb", "water", "shell", "metal", "iron", "steel", "copper", "gold", "chitin", "cloth", "fabric", "leather", "hide", "fur", "skin", "hair", "leaf", "needle", "bark", "wood", "plank", "timber", "stone", "rock", "stone", "trim", "door", "bone", "produce", "gel"]:
		if not n.contains(k):
			continue
		if k in ["emit", "glow", "window", "lamp", "flame", "fire", "light"]:
			return "emissive"
		if k in ["metal", "iron", "steel", "copper", "gold"]:
			return "metal"
		if k in ["cloth", "fabric"]:
			return "cloth"
		if k in ["leather", "hide", "trim"]:
			return "leather"
		if k == "fur":
			return "fur"
		if k == "skin":
			return "skin"
		if k == "hair":
			return "hair"
		if k in ["leaf", "needle", "produce", "gel", "bone", "shell", "chitin"]:
			return "organic"
		if k in ["bark", "wood", "plank", "timber", "door"]:
			return "wood"
		if k in ["stone", "rock"]:
			return "stone"
		return "organic"
	return ""


static func tune_model(root: Node3D) -> void:
	## 遍历已加载 GLB 场景：按材质名套统一智能材质参数（保留贴图与 albedo）
	if root == null:
		return
	if root is MeshInstance3D:
		var mi: MeshInstance3D = root as MeshInstance3D
		if mi.mesh != null:
			for surface in mi.mesh.get_surface_count():
				var mat: Material = mi.get_active_material(surface)
				if mat is StandardMaterial3D:
					var sm: StandardMaterial3D = mat as StandardMaterial3D
					if sm.emission_enabled and sm.emission != Color.BLACK:
						continue		# 自发光材质保持原样
					var key: String = key_for_material_name(sm.resource_name)
					if not key.is_empty():
						apply_to(sm, key)
	for child in root.get_children():
		tune_model(child as Node3D if child is Node3D else null)


static func tone_mapper_index(mode: String) -> int:
	match mode.to_lower():
		"linear":
			return Environment.TONE_MAPPER_LINEAR
		"reinhard":
			return Environment.TONE_MAPPER_REINHARDT
		"aces":
			return Environment.TONE_MAPPER_ACES
		"agx":
			return Environment.TONE_MAPPER_AGX
		_:
			return Environment.TONE_MAPPER_FILMIC


static func apply_environment(env: Environment) -> void:
	## 统一色调映射（两视角同参）：tonemap/曝光/AO/辉光/雾（worldgen.visual_style.tonemap）
	if env == null:
		return
	var cfg: Dictionary = get_config()
	var tm_v = cfg.get("tonemap", {})
	if not (tm_v is Dictionary):
		return
	var tm: Dictionary = tm_v
	env.tonemap_mode = tone_mapper_index(str(tm.get("mode", "filmic")))
	env.tonemap_exposure = float(tm.get("exposure", 1.0))
	env.tonemap_white = float(tm.get("white", 6.0))
	env.ssao_enabled = bool(tm.get("ssao_enabled", true))
	env.ssao_radius = float(tm.get("ssao_radius", 1.2))
	env.ssao_intensity = float(tm.get("ssao_intensity", 1.5))
	env.ssil_enabled = bool(tm.get("ssil_enabled", true))
	env.ssil_intensity = float(tm.get("ssil_intensity", 0.45))
	env.glow_enabled = bool(tm.get("glow_enabled", true))
	env.glow_intensity = float(tm.get("glow_intensity", 0.35))
	env.glow_strength = float(tm.get("glow_strength", 0.95))
	env.glow_bloom = float(tm.get("glow_bloom", 0.06))
	var fog_c: Array = tm.get("fog_color", [])
	if fog_c is Array and fog_c.size() >= 3:
		env.fog_light_color = Color(float(fog_c[0]), float(fog_c[1]), float(fog_c[2]))
	if tm.has("fog_density"):
		env.fog_density = float(tm["fog_density"])
	if tm.has("ambient_energy"):
		env.ambient_light_energy = float(tm["ambient_energy"])
