extends RefCounted
class_name Locomotion
## 单位行动方式（2026-12-19 数据驱动）：walking 路行 / flying 飞行 / aquatic 水生 / amphibious 两栖
## 单位数据字段 movement（缺省 walking）；速度/高度/水深阈值来自 worldgen.locomotion（MOD 可覆盖）

const WALKING: String = "walking"
const FLYING: String = "flying"
const AQUATIC: String = "aquatic"
const AMPHIBIOUS: String = "amphibious"

static var _cfg_cache: Dictionary = {}
static var _cfg_loaded: bool = false


static func normalize_mode(value: Variant) -> String:
	match str(value).strip_edges().to_lower():
		"fly", "flying", "air":
			return FLYING
		"swim", "aquatic", "water", "fish":
			return AQUATIC
		"amphibian", "amphibious", "amphi":
			return AMPHIBIOUS
		_:
			return WALKING


static func mode_of(data: Dictionary) -> String:
	return normalize_mode(data.get("movement", WALKING))


static func _load_cfg() -> void:
	if _cfg_loaded:
		return
	_cfg_loaded = true
	var v = DataRegistry.get_data("worldgen", "worldgen.locomotion")
	if v is Dictionary:
		_cfg_cache = v


static func mode_cfg(mode: String) -> Dictionary:
	_load_cfg()
	var modes_v = _cfg_cache.get("modes", {})
	if not (modes_v is Dictionary):
		return {}
	var d = (modes_v as Dictionary).get(normalize_mode(mode), {})
	return d if d is Dictionary else {}


static func param(mode: String, key: String, fallback: float) -> float:
	var cfg: Dictionary = mode_cfg(mode)
	var v = cfg.get(key, fallback)
	return float(v) if (v is float or v is int) else fallback


static func water_depth_at(tw: TerrainWorld, wx: float, wz: float) -> float:
	if tw == null:
		return 0.0
	if tw.is_water_frozen_at(wx, wz):
		return 0.0
	return maxf(TerrainWorld.SEA_LEVEL - tw.get_height(wx, wz), 0.0)


static func can_occupy(tw: TerrainWorld, mode: String, wx: float, wz: float, cfg: Dictionary = {}) -> bool:
	## 该行动方式能否进入该平面坐标：路行仅陆地（极浅水），水生需足够水深，飞行/两栖不受限
	if tw == null:
		return true
	if tw.has_bounds() and not tw.is_inside_bounds(wx, wz):
		return false
	var m: String = normalize_mode(mode)
	if m == FLYING or m == AMPHIBIOUS:
		return true
	var frozen: bool = tw.is_water_frozen_at(wx, wz)
	if m == WALKING and frozen:
		return true		# 结冰水面可通行（冰面行走）
	var h: float = tw.get_height(wx, wz)
	var depth: float = maxf(TerrainWorld.SEA_LEVEL - h, 0.0)
	if m == AQUATIC:
		var min_d: float = _cfg_float(cfg, "min_water_depth", 0.8)
		return depth >= min_d
	return depth <= _cfg_float(cfg, "wade_depth_max", 0.05)


static func _cfg_float(cfg: Dictionary, key: String, fallback: float) -> float:
	if cfg.has(key):
		var v = cfg[key]
		if v is float or v is int:
			return float(v)
	return fallback


static func is_valid_spawn(tw: TerrainWorld, data: Dictionary, wx: float, wz: float) -> bool:
	if tw == null:
		return false
	var mode: String = mode_of(data)
	var cfg: Dictionary = mode_cfg(mode)
	if not can_occupy(tw, mode, wx, wz, cfg):
		return false
	if mode == WALKING:
		# 路行单位出生在干燥陆地（海平面以上）
		return tw.get_height(wx, wz) >= TerrainWorld.SEA_LEVEL + 0.05
	return true


static func target_y(tw: TerrainWorld, mode: String, wx: float, wz: float, cfg: Dictionary = {}) -> float:
	## 该模式在 (x,z) 的目标高度：飞行悬浮 / 水生与两栖游泳贴近水面 / 陆地贴地
	var m: String = normalize_mode(mode)
	if tw == null:
		return TerrainWorld.SEA_LEVEL
	var frozen: bool = tw.is_water_frozen_at(wx, wz)
	if frozen and (m == WALKING or m == AMPHIBIOUS):
		return TerrainWorld.SEA_LEVEL + 0.2		# 冰面高度（与陆地路行脚点偏移一致）
	var h: float = tw.get_height(wx, wz)
	var depth: float = maxf(TerrainWorld.SEA_LEVEL - h, 0.0)
	match m:
		FLYING:
			return maxf(h, TerrainWorld.SEA_LEVEL) + _cfg_float(cfg, "hover_height", 2.6)
		AQUATIC:
			var off_a: float = _cfg_float(cfg, "surface_offset", 0.55)
			return maxf(TerrainWorld.SEA_LEVEL - off_a, h + 0.45)
		AMPHIBIOUS:
			if depth >= _cfg_float(cfg, "swim_depth", 0.9):
				var off_p: float = _cfg_float(cfg, "surface_offset", 0.65)
				return maxf(TerrainWorld.SEA_LEVEL - off_p, h + 0.45)
			return h + 0.2
		_:
			return h + 0.2


static func spawn_position(tw: TerrainWorld, data: Dictionary, pos: Vector3) -> Vector3:
	## 按行动方式修正出生/传送后的 y 高度
	if tw == null:
		return pos
	var mode: String = mode_of(data)
	var cfg: Dictionary = mode_cfg(mode)
	var out: Vector3 = pos
	out.y = target_y(tw, mode, pos.x, pos.z, cfg)
	return out
