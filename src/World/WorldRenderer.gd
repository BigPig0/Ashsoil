extends Node2D
class_name WorldRenderer
## 地形渲染器（数据驱动）
## 渲染玩家视野范围内的地形 tile
## 支持任意启用的 terrain 类型（由 DataRegistry 的 enabled 字段决定）
## 渲染规则：
##   - 无 autotile 的地形（如 water）：单 pass，直接画整张贴图（带波动）
##   - 有 autotile 的地形（如 grass/dirt）：双 pass
##     Pass 1 画底色（reverts_to 指定的地形的纯色 tile）
##     Pass 2 画自己的 atlas（按 8-bit mask）
##   - 多 atlas 地形（如 dirt 的 narrow/wide）：按 tile.style 或 style_selection 选择

const TILE_SIZE: int = 32
## §11.6 修复"两侧黑色 + 一格一格闪"：
## 视口 1920×1080，半宽 960px = 30 tile。VIEW_RANGE 必须 > 30 才能覆盖视口。
## 留 4 tile 边距（玩家在中心时，视口外 4 tile 也渲染），
## 避免玩家跨 tile 时新 tile 突然进入视口边缘造成闪烁。
## 1920×1080 视口下 VIEW_RANGE=34 足够；2K/4K 屏幕可适当增大。
const VIEW_RANGE: int = 34

# 通用地形配置/贴图缓存（按 terrain 短名索引，仅含启用地形）
# _terrain_configs[ttype] = {
#   "tile_size": int,
#   "reverts_to": String,
#   "color": Color,               # 贴图加载失败时的色块回退
#   "has_autotile": bool,
#   "code_to_pos": Dictionary,
#   "full_code_map": Dictionary,  # 256-entry 查找表
#   "treat_as_same": Array[String],
#   "style_selection": Dictionary,
# }
var _terrain_configs: Dictionary = {}
# _terrain_textures[ttype] = Texture2D (单 atlas) 或 { "narrow": Tex, "wide": Tex } (多 atlas)
var _terrain_textures: Dictionary = {}
# 启用的地形短名列表（按 layer 排序）
var _enabled_terrain_types: Array = []

var day_night_color: Color = Color(0.0, 0.0, 0.0, 0.0)

var _world: World
var _player: Player
var _last_tile: Vector2 = Vector2(-999, -999)
## §11.6 渲染缓存：tiles 字典在 chunk 变化时重建，避免每次 _draw 重新合并 9 chunks
var _cached_draw_tiles: Dictionary = {}
var _cached_chunk_signature: Vector2 = Vector2(INF, INF)

func _ready() -> void:
	_world = get_parent() as World
	z_index = -1  # 确保地形始终在角色下方
	_load_terrain_configs()
	_load_textures()
	# 订阅地形变化事件，立即刷新渲染（物件/建筑由 ObjectRenderer 独立管理）
	EventBus.subscribe("tile_changed", _on_tile_changed)
	EventBus.subscribe("terrain_edited", _on_tile_changed)

func _ensure_player() -> Player:
	## 通过 group 查找 Player（reparent 后路径会变，group 查找更健壮）
	if _player and is_instance_valid(_player):
		return _player
	_player = get_tree().get_first_node_in_group("player") as Player
	return _player

func _on_tile_changed(_data: Variant) -> void:
	## tile 变化时立即重绘 + 失效缓存
	_cached_chunk_signature = Vector2(INF, INF)
	queue_redraw()

const _CODE_ORDER: Array[String] = ["TL", "T", "TR", "L", "R", "BL", "B", "BR"]
const _CODE_OFFSETS: Array[Vector2] = [
	Vector2(-1, -1), Vector2(0, -1), Vector2(1, -1),
	Vector2(-1, 0),                  Vector2(1, 0),
	Vector2(-1, 1),  Vector2(0, 1),  Vector2(1, 1),
]

func _load_terrain_configs() -> void:
	## 从 DataRegistry 读取所有启用地形，构建 autotile 配置
	## 不再硬编码 grass/dirt 文件名
	_terrain_configs.clear()
	_enabled_terrain_types.clear()
	for terrain in DataRegistry.get_enabled_terrains():
		var ttype: String = String(terrain.get("id", "")).substr("terrain.".length())
		if ttype.is_empty():
			continue
		var config: Dictionary = {}
		config["tile_size"] = int(terrain.get("tile_size", 16))
		config["reverts_to"] = String(terrain.get("reverts_to", ""))
		config["color"] = DataRegistry.get_terrain_color(ttype)
		# autotile 配置
		var autotile = terrain.get("autotile", null)
		config["has_autotile"] = autotile is Dictionary
		if autotile is Dictionary:
			# code_to_pos: 8-bit code → Vector2i 或 Array[Vector2i]
			var code_to_pos: Dictionary = {}
			var raw = autotile.get("code_to_pos", {})
			if raw is Dictionary:
				for key in raw.keys():
					var val = raw[key]
					if val is Array:
						# 判断是 [[col,row],...] 还是 [col, row]
						if val.size() >= 2 and val[0] is Array:
							var positions: Array[Vector2i] = []
							for sub in val:
								if sub is Array and sub.size() >= 2:
									positions.append(Vector2i(int(sub[0]), int(sub[1])))
							if positions.size() > 0:
								code_to_pos[String(key)] = positions
						elif val.size() >= 2:
							code_to_pos[String(key)] = Vector2i(int(val[0]), int(val[1]))
			config["code_to_pos"] = code_to_pos
			# 构建完整 256-entry 查找表：缺失的 code 用 blob 规范化 + 加权位匹配回退
			config["full_code_map"] = _build_full_code_map(code_to_pos)
			# treat_as_same
			var same_arr: Array[String] = []
			var tas = autotile.get("treat_as_same", [])
			if tas is Array:
				for s in tas:
					same_arr.append(String(s))
			config["treat_as_same"] = same_arr
			# style_selection
			config["style_selection"] = autotile.get("style_selection", {})
		_terrain_configs[ttype] = config
		_enabled_terrain_types.append(ttype)

func _load_textures() -> void:
	## 通用化加载所有启用地形的贴图
	## 单 atlas 地形（texture 为字符串）→ 直接存 Texture2D
	## 多 atlas 地形（texture 为字典）→ 存 { "narrow": Tex, "wide": Tex }
	_terrain_textures.clear()
	for ttype in _enabled_terrain_types:
		var tex_entry = _load_terrain_texture_entry(ttype)
		if tex_entry != null:
			_terrain_textures[ttype] = tex_entry

func _load_terrain_texture_entry(ttype: String):
	## 加载单个地形的贴图，返回 Texture2D 或 Dictionary { narrow, wide }
	## 路径来自 AssetsPaths.TERRAIN_TEXTURES（已扫描 terrain JSON 的 texture 字段）
	var path_entry = AssetsPaths.TERRAIN_TEXTURES.get(ttype, null)
	if path_entry == null:
		return null
	if path_entry is String:
		return AssetsPaths.load_texture(String(path_entry))
	if path_entry is Dictionary:
		var entry: Dictionary = {}
		var narrow_path: String = String(path_entry.get("narrow", ""))
		if not narrow_path.is_empty():
			var tex = AssetsPaths.load_texture(narrow_path)
			if tex != null:
				entry["narrow"] = tex
		var wide_path: String = String(path_entry.get("wide", ""))
		if not wide_path.is_empty():
			var tex = AssetsPaths.load_texture(wide_path)
			if tex != null:
				entry["wide"] = tex
		if entry.is_empty():
			return null
		return entry
	return null

func _process(_delta: float) -> void:
	if not _world or _world.world_data.is_empty():
		return
	if not _ensure_player():
		return
	# §11.6 触发流式加载：玩家跨 chunk 时自动加载新 chunk / 卸载远处 chunk
	_world.update_streaming(_player.position)
	var tile_pos: Vector2 = (_player.position / TILE_SIZE).floor()
	if tile_pos != _last_tile:
		_last_tile = tile_pos
		queue_redraw()

func _draw() -> void:
	if not _world or _world.world_data.is_empty():
		return
	if not _ensure_player():
		return
	# §11.6 缓存 tiles 字典：仅在玩家跨 chunk 或 tile 变化时重建
	# 避免每次 _draw 重新合并 9 chunks（9216 entry 临时字典分配）
	var chunk_cx: int = floori(_last_tile.x / float(World.CHUNK_SIZE))
	var chunk_cy: int = floori(_last_tile.y / float(World.CHUNK_SIZE))
	var current_chunk: Vector2 = Vector2(chunk_cx, chunk_cy)
	if current_chunk != _cached_chunk_signature:
		_cached_chunk_signature = current_chunk
		_cached_draw_tiles.clear()
		for chunk in _world.get_loaded_chunks():
			var chunk_obj: Chunk = chunk as Chunk
			if chunk_obj == null:
				continue
			for tile_pos in chunk_obj.tiles.keys():
				_cached_draw_tiles[tile_pos] = chunk_obj.tiles[tile_pos]
	var tiles: Dictionary = _cached_draw_tiles
	var cx: int = int(_last_tile.x)
	var cy: int = int(_last_tile.y)
	var time_ms: int = Time.get_ticks_msec()
	var water_offset: float = sin(time_ms * 0.001) * 2.0

	# 双 pass 渲染（数据驱动，不硬编码地形名）：
	# Pass 1: 底色层
	#   - 无 autotile 地形：画整张贴图（带波动）
	#   - 有 autotile 地形：画 reverts_to 指定的地形的纯色 tile 作底色
	# Pass 2: atlas 上层（只画有 autotile 的地形）
	#   - 按 tile.style 或 style_selection 选择 atlas（单/多 atlas 通用）
	#   - 按 8-bit mask 选择 atlas 中对应 tile

	# Pass 1: 底色层
	for dx in range(-VIEW_RANGE, VIEW_RANGE + 1):
		for dy in range(-VIEW_RANGE, VIEW_RANGE + 1):
			var tx: int = cx + dx
			var ty: int = cy + dy
			var tile_pos: Vector2 = Vector2(tx, ty)
			var tile: Dictionary = tiles.get(tile_pos, {})
			var ttype: String = tile.get("type", "")
			if ttype == "":
				continue
			var draw_x: float = tx * TILE_SIZE
			var draw_y: float = ty * TILE_SIZE
			_draw_terrain_base(ttype, draw_x, draw_y, water_offset)

	# Pass 2: atlas 上层（只画有 autotile 的地形）
	for dx in range(-VIEW_RANGE, VIEW_RANGE + 1):
		for dy in range(-VIEW_RANGE, VIEW_RANGE + 1):
			var tx: int = cx + dx
			var ty: int = cy + dy
			var tile_pos: Vector2 = Vector2(tx, ty)
			var tile: Dictionary = tiles.get(tile_pos, {})
			var ttype: String = tile.get("type", "")
			if ttype == "":
				continue
			var config: Dictionary = _terrain_configs.get(ttype, {})
			if not bool(config.get("has_autotile", false)):
				continue  # 无 autotile 的地形 Pass 1 已画完
			var draw_x: float = tx * TILE_SIZE
			var draw_y: float = ty * TILE_SIZE
			var atlas: Texture2D = _select_atlas_for_tile(ttype, tile, tiles, tile_pos)
			if atlas != null:
				var code: String = _compute_tile_code(tiles, tile_pos, ttype)
				_draw_atlas_tile(atlas, code, draw_x, draw_y, ttype)
			else:
				var fallback_color: Color = config.get("color", Color.MAGENTA)
				draw_rect(Rect2(draw_x, draw_y, TILE_SIZE, TILE_SIZE), fallback_color, true)

	# Day/night overlay
	# 物件渲染已移至 ObjectRenderer（YSort 节点），本渲染器只画地形
	if day_night_color.a > 0.0:
		var viewport_rect: Rect2 = get_viewport_rect()
		var cam_center: Vector2 = _player.position
		draw_rect(Rect2(cam_center - viewport_rect.size / 2.0, viewport_rect.size), day_night_color)

# ============================================================
# 底色层 - 数据驱动：按 reverts_to 字段取底色
# ============================================================
func _draw_terrain_base(ttype: String, draw_x: float, draw_y: float, water_offset: float) -> void:
	## 画 ttype 的底色层
	## - 无 autotile 地形（如 water）：画整张贴图（带波动）
	## - 有 autotile 地形（如 grass/dirt）：画 reverts_to 指定的地形的纯色 tile 作底色
	var config: Dictionary = _terrain_configs.get(ttype, {})
	var has_autotile: bool = bool(config.get("has_autotile", false))
	if not has_autotile:
		# 单贴图地形：直接画整张贴图（带波动）
		_draw_single_texture(ttype, draw_x, draw_y, water_offset)
	else:
		# atlas 地形：画 reverts_to 指定的地形的纯色 tile
		var base_type: String = String(config.get("reverts_to", ""))
		if not base_type.is_empty():
			_draw_pure_tile(base_type, draw_x, draw_y, water_offset)
		# reverts_to 为空表示无底色（透明），Pass 1 不画

func _draw_single_texture(ttype: String, draw_x: float, draw_y: float, water_offset: float) -> void:
	## 画 ttype 的整张贴图（带波动），用于无 autotile 的地形
	var tex_entry = _terrain_textures.get(ttype, null)
	var tex: Texture2D = null
	if tex_entry is Texture2D:
		tex = tex_entry
	elif tex_entry is Dictionary:
		# 多 atlas 地形若未走 autotile 分支，取 narrow 作 fallback
		tex = tex_entry.get("narrow", null)
	if tex == null:
		var config: Dictionary = _terrain_configs.get(ttype, {})
		var color: Color = config.get("color", Color.MAGENTA)
		draw_rect(Rect2(draw_x, draw_y, TILE_SIZE, TILE_SIZE), color, true)
		return
	var bdraw_x: float = draw_x + water_offset
	var bdraw_y: float = draw_y + water_offset * 0.5
	var src: Rect2 = Rect2(0.0, 0.0, float(tex.get_width()), float(tex.get_height()))
	var dst: Rect2 = Rect2(bdraw_x, bdraw_y, float(TILE_SIZE), float(TILE_SIZE))
	draw_texture_rect_region(tex, dst, src)

func _draw_pure_tile(ttype: String, draw_x: float, draw_y: float, water_offset: float) -> void:
	## 画 ttype 的"纯色 tile"（默认 atlas [1,1] 位置或整张贴图）
	## 用于作其他地形的底色（如 grass atlas [1,1] 是纯草 tile，作 dirt 的底色）
	var tex_entry = _terrain_textures.get(ttype, null)
	if tex_entry is Texture2D:
		# 单贴图地形：画整张（带波动）
		_draw_single_texture(ttype, draw_x, draw_y, water_offset)
		return
	if tex_entry is Dictionary:
		# atlas 地形：取 [1,1] 纯色 tile
		var atlas: Texture2D = tex_entry.get("narrow", tex_entry.get("wide", null))
		if atlas == null:
			return
		var config: Dictionary = _terrain_configs.get(ttype, {})
		var tile_size: int = int(config.get("tile_size", 16))
		var src: Rect2 = Rect2(float(tile_size), float(tile_size), float(tile_size), float(tile_size))
		var dst: Rect2 = Rect2(draw_x, draw_y, float(TILE_SIZE), float(TILE_SIZE))
		draw_texture_rect_region(atlas, dst, src)

# ============================================================
# Atlas Autotile - 根据 8 邻居是否是同类地形计算 8-bit code
# ============================================================
func _compute_tile_code(tiles: Dictionary, tile_pos: Vector2, target_type: String) -> String:
	## 8-bit code: 每位表示该方向是否有同类邻居（含 treat_as_same 中定义的同类地形）
	## 顺序: TL T TR L R BL B BR
	var code: String = ""
	for i in range(8):
		var has_same: bool = _is_neighbor_same(tiles, tile_pos + _CODE_OFFSETS[i], target_type)
		code += "1" if has_same else "0"
	return code

func _is_neighbor_same(tiles: Dictionary, tile_pos: Vector2, target_type: String) -> bool:
	## 判断指定位置的 tile 是否与 target_type 视为同类
	## 同类规则从 terrain JSON 的 autotile.treat_as_same 读取
	var tile: Dictionary = tiles.get(tile_pos, {})
	var ttype: String = String(tile.get("type", ""))
	if ttype == target_type:
		return true
	var config: Dictionary = _terrain_configs.get(target_type, {})
	var same_arr: Array = config.get("treat_as_same", [])
	if ttype in same_arr:
		return true
	return false

# ============================================================
# Code Map 补全 - 为缺失的 8-bit code 查找最接近的 atlas tile
# ============================================================
func _build_full_code_map(code_to_pos: Dictionary) -> Dictionary:
	## 构建完整 256-entry code → atlas 位置查找表
	## 对 code_to_pos 中缺失的 code，按以下顺序查找最接近的 tile：
	##   1. Blob 规范化：清除"角位缺少相邻边位"的角位
	##   2. 加权位匹配：找到加权汉明距离最小的现有 code
	if code_to_pos.is_empty():
		return {}
	var full_map: Dictionary = code_to_pos.duplicate(true)
	var existing_codes: Array = code_to_pos.keys()
	var fallback_count: int = 0
	for i in range(256):
		var code: String = _int_to_bin_str(i, 8)
		if full_map.has(code):
			continue
		# 策略 1: Blob 规范化
		var normalized: String = _normalize_blob_code(code)
		if code_to_pos.has(normalized):
			full_map[code] = code_to_pos[normalized]
			continue
		# 策略 2: 加权位匹配
		var closest: String = _find_closest_code(code, existing_codes)
		full_map[code] = code_to_pos[closest]
		fallback_count += 1
	if fallback_count > 0:
		print("[WorldRenderer] %d 个 code 未在 terrain JSON 中定义，已用加权位匹配回退" % fallback_count)
	return full_map

func _normalize_blob_code(code: String) -> String:
	## Blob autotile 规范化：角位仅在两个相邻边位都为 1 时才保留
	## code 顺序: TL T TR L R BL B BR (索引 0-7)
	var tl: String = code.substr(0, 1)
	var t: String = code.substr(1, 1)
	var tr: String = code.substr(2, 1)
	var l: String = code.substr(3, 1)
	var r: String = code.substr(4, 1)
	var bl: String = code.substr(5, 1)
	var b: String = code.substr(6, 1)
	var br: String = code.substr(7, 1)
	if tl == "1" and (t == "0" or l == "0"):
		tl = "0"
	if tr == "1" and (t == "0" or r == "0"):
		tr = "0"
	if bl == "1" and (b == "0" or l == "0"):
		bl = "0"
	if br == "1" and (b == "0" or r == "0"):
		br = "0"
	return tl + t + tr + l + r + bl + b + br

func _find_closest_code(code: String, existing_codes: Array) -> String:
	## 通过加权汉明距离找到最接近的现有 code
	## 边位（T/R/B/L，索引 1/3/4/6）权重 2，角位权重 1
	var cardinal_indices: Array = [1, 3, 4, 6]
	var best: String = String(existing_codes[0])
	var best_diff: int = 999
	for existing in existing_codes:
		var ex: String = String(existing)
		var diff: int = 0
		for i in range(8):
			if code.substr(i, 1) != ex.substr(i, 1):
				diff += 2 if i in cardinal_indices else 1
		if diff < best_diff:
			best_diff = diff
			best = ex
	return best

func _int_to_bin_str(value: int, bits: int) -> String:
	## 将整数转换为指定位数的二进制字符串（高位在前）
	var s: String = ""
	for i in range(bits - 1, -1, -1):
		s += "1" if (value & (1 << i)) else "0"
	return s

func _draw_atlas_tile(atlas: Texture2D, code: String, draw_x: float, draw_y: float, ttype: String) -> void:
	## 从 atlas 中取出对应 code 的 tile，绘制到目标区域
	## 优先使用 full_code_map（256 个 code 完整映射）
	## 同一 code 有多个位置时随机选一个
	## 默认用孤岛 tile [3,3]（避免错误地用中间 tile [1,1] 显示边缘地形）
	var config: Dictionary = _terrain_configs.get(ttype, {})
	var full_map: Dictionary = config.get("full_code_map", {})
	if full_map.is_empty():
		full_map = config.get("code_to_pos", {})
	var tile_size: int = int(config.get("tile_size", 16))
	var pos_val = full_map.get(code, null)
	var atlas_pos: Vector2i = Vector2i(3, 3)  # 默认孤岛 tile
	if pos_val is Array:
		atlas_pos = pos_val[randi() % pos_val.size()]
	elif pos_val is Vector2i:
		atlas_pos = pos_val
	var src_rect: Rect2 = Rect2(
		float(atlas_pos.x * tile_size),
		float(atlas_pos.y * tile_size),
		float(tile_size),
		float(tile_size)
	)
	var dst_rect: Rect2 = Rect2(draw_x, draw_y, float(TILE_SIZE), float(TILE_SIZE))
	draw_texture_rect_region(atlas, dst_rect, src_rect)

# ============================================================
# Atlas 选择 - 数据驱动：支持单 atlas 和多 atlas (narrow/wide) 地形
# tile.style 字段优先（让 MOD/生成器可强制指定）
# 未指定时按 style_selection 配置选择
# ============================================================
func _select_atlas_for_tile(ttype: String, tile: Dictionary, tiles: Dictionary, tile_pos: Vector2) -> Texture2D:
	## 为指定 tile 选择 atlas
	## 单 atlas 地形：直接返回该 atlas
	## 多 atlas 地形：按 tile.style 或 style_selection 选择
	var tex_entry = _terrain_textures.get(ttype, null)
	if tex_entry is Texture2D:
		return tex_entry
	if not (tex_entry is Dictionary):
		return null
	# 多 atlas 地形
	var style: String = String(tile.get("style", ""))
	if not style.is_empty():
		var tex = tex_entry.get(style, null)
		if tex != null:
			return tex
	# 按配置选择：style_selection.by_code 优先（key 是 8-bit code），否则用 default
	var config: Dictionary = _terrain_configs.get(ttype, {})
	var sel: Dictionary = config.get("style_selection", {})
	var by_code: Dictionary = sel.get("by_code", {})
	if not by_code.is_empty():
		var code: String = _compute_tile_code(tiles, tile_pos, ttype)
		var style_key: String = String(by_code.get(code, ""))
		if not style_key.is_empty():
			var tex = tex_entry.get(style_key, null)
			if tex != null:
				return tex
	# 默认风格
	var default_style: String = String(sel.get("default", ""))
	if not default_style.is_empty():
		var tex = tex_entry.get(default_style, null)
		if tex != null:
			return tex
	# 回退：取 narrow，再回退到 wide
	return tex_entry.get("narrow", tex_entry.get("wide", null))
