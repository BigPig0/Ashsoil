extends Node
## 资源路径管理（完全数据驱动）
## 资源路径分散在 core/data/ 下各数据文件中（按目录扫描，无硬编码文件名）：
##   - object JSON 的 sprite.atlas/tile_size → 图集路径
##   - terrain JSON 的 texture 字段 → 地形贴图路径（data/terrains/ 目录扫描）
##   - data/ui_assets/*.json → UI 资源路径（按 id 索引）
##   - item/tool/building JSON 的 icon 字段 → 物品/建筑图标路径
## 纹理加载统一通过 load_texture()
##
## 数据格式约定：
##   object JSON: "sprite": {"atlas": "path", "tile_size": 16, "name": "tree", "pos": [0, 0], "size": [1, 2]}
##   terrain JSON: "texture": "path" 或 {"narrow": "path", "wide": "path"}
##   ui_assets JSON: [{"id": "ui_asset.xxx", "path": "..."}, ...]
##   item/tool/building JSON: "icon": "assets/textures/items/wood.png"（相对 core_root）

# ============================================================
# Tiles
# ============================================================
var TILE_DIR: String = ""
## 通用地形贴图字典（数据驱动）
## 短名 → 贴图路径（单 atlas 地形）或 { "narrow": path, "wide": path }（多 atlas 地形）
## 例: TERRAIN_TEXTURES["grass"] = "path/to/grass_atlas.png"
##     TERRAIN_TEXTURES["dirt"]  = { "narrow": "...", "wide": "..." }
var TERRAIN_TEXTURES: Dictionary = {}

# ============================================================
# Object Atlas
# ============================================================
var OBJECT_ATLAS: String = ""
var OBJECT_ATLAS_TILE: int = 16
var OBJECT_ATLAS_POS: Dictionary = {}
var OBJECT_ATLAS_SIZE: Dictionary = {}

# ============================================================
# UI
# ============================================================
var UI_DIR: String = ""
var UI_HOTBAR_BG: String = ""
var UI_SLOT: String = ""
var UI_SLOT_SELECTED: String = ""
var UI_HEALTH_BAR_200: String = ""

# ============================================================
# 映射字典（mods_loaded 后从 DataRegistry 构建）
# ============================================================
var ITEM_TEXTURE_MAP: Dictionary = {}
var BUILDING_TEXTURE_MAP: Dictionary = {}

# ============================================================
# 内部状态
# ============================================================
var _texture_cache: Dictionary = {}

# ============================================================
# Lifecycle
# ============================================================
func _ready() -> void:
	_init_tile_paths()
	_init_ui_paths()
	EventBus.subscribe("mods_loaded", _on_mods_loaded)
	print("[AssetsPaths] 资源路径加载完成（tiles/ui 已初始化，atlas 待 mods_loaded）")

func _init_tile_paths() -> void:
	## 遍历 data/terrains/ 目录所有 JSON，按 terrain 短名 + texture 字段填充 TERRAIN_TEXTURES
	## 不再硬编码 grass.json/dirt.json/water.json 文件名，也不按 terrain_id 分支处理
	## 所有地形统一存入 TERRAIN_TEXTURES，由调用方按需读取
	## texture 字段支持两种格式：
	##   - 字符串路径（单 atlas，如 grass/water）
	##   - 字典（多 atlas，如 dirt 的 narrow/wide）
	var core_root: String = PathResolver.get_core_root()
	var terrain_dir: String = PathResolver.resolve_core("data/terrains/")
	TILE_DIR = core_root + "assets/textures/tiles/"
	TERRAIN_TEXTURES.clear()
	var dir := DirAccess.open(terrain_dir)
	if dir == null:
		push_warning("[AssetsPaths] terrain 目录不存在: " + terrain_dir)
		return
	dir.list_dir_begin()
	var file_name: String = dir.get_next()
	while file_name != "":
		if not dir.current_is_dir() and file_name.ends_with(".json"):
			var terrain_type: String = file_name.trim_suffix(".json")
			var terrain_data = PathResolver.load_external_json(terrain_dir + file_name)
			if terrain_data is Dictionary:
				_init_terrain_texture(terrain_type, terrain_data, core_root)
		file_name = dir.get_next()
	dir.list_dir_end()

func _init_terrain_texture(terrain_type: String, terrain_data: Dictionary, core_root: String) -> void:
	## 按 terrain 短名统一存入 TERRAIN_TEXTURES
	## 单 atlas（texture 为字符串）→ 直接存路径字符串
	## 多 atlas（texture 为字典）→ 存 { "narrow": path, "wide": path }
	## 兼容：字典只有 default 字段时，同时赋给 narrow/wide
	var texture_field = terrain_data.get("texture", null)
	if texture_field is String:
		var path: String = core_root + String(texture_field)
		if not path.is_empty():
			TERRAIN_TEXTURES[terrain_type] = path
	elif texture_field is Dictionary:
		var narrow: String = String(texture_field.get("narrow", ""))
		var wide: String = String(texture_field.get("wide", ""))
		if narrow.is_empty() and wide.is_empty():
			var dft: String = String(texture_field.get("default", ""))
			if not dft.is_empty():
				narrow = dft
				wide = dft
		var entry: Dictionary = {}
		if not narrow.is_empty():
			entry["narrow"] = core_root + narrow
		if not wide.is_empty():
			entry["wide"] = core_root + wide
		if not entry.is_empty():
			TERRAIN_TEXTURES[terrain_type] = entry

func get_terrain_texture_path(type: String, style: String = "") -> String:
	## 获取指定地形的贴图路径
	## 单 atlas 地形：忽略 style，返回唯一路径
	## 多 atlas 地形：按 style（"narrow"/"wide"）返回对应路径，未指定 style 返回 default
	if not TERRAIN_TEXTURES.has(type):
		return ""
	var v = TERRAIN_TEXTURES[type]
	if v is String:
		return v
	if v is Dictionary:
		if not style.is_empty():
			var p: String = String(v.get(style, ""))
			if not p.is_empty():
				return p
		# style 未指定或无效，回退到 narrow，再回退到 wide
		var narrow: String = String(v.get("narrow", ""))
		if not narrow.is_empty():
			return narrow
		return String(v.get("wide", ""))
	return ""

func _init_ui_paths() -> void:
	## 遍历 data/ui_assets/ 目录所有 JSON，按 id 字段索引 UI 资源路径
	## 不再硬编码 _assets.json 文件名
	## 支持两种 JSON 格式：
	##   - 数组：[{"id": "ui_asset.xxx", "path": "..."}, ...]
	##   - 字典（兼容旧格式）：{"hotbar_bg": "path", ...}
	## 新格式同时会被 DataRegistry 注册为 ui_assets 类别（通过 register_from_directory）
	var core_root: String = PathResolver.get_core_root()
	UI_DIR = core_root + "assets/textures/ui/"
	var ui_assets_dir: String = PathResolver.resolve_core("data/ui_assets/")
	var dir := DirAccess.open(ui_assets_dir)
	if dir == null:
		push_warning("[AssetsPaths] ui_assets 目录不存在: " + ui_assets_dir)
		return
	dir.list_dir_begin()
	var file_name: String = dir.get_next()
	while file_name != "":
		if not dir.current_is_dir() and file_name.ends_with(".json"):
			var data = PathResolver.load_external_json(ui_assets_dir + file_name)
			_apply_ui_assets(data, core_root)
		file_name = dir.get_next()
	dir.list_dir_end()

func _apply_ui_assets(data: Variant, core_root: String) -> void:
	## 应用 UI 资源数据到对应变量
	## 新格式（数组带 id）按 id 分发；旧格式（扁平 dict）按 key 分发
	if data is Array:
		for entry in data:
			if entry is Dictionary:
				_apply_ui_entry(entry, core_root)
	elif data is Dictionary:
		# 兼容旧格式：扁平 key→path 映射
		for key in data.keys():
			var entry: Dictionary = {"id": "ui_asset." + String(key), "path": String(data[key])}
			_apply_ui_entry(entry, core_root)

func _apply_ui_entry(entry: Dictionary, core_root: String) -> void:
	## 单条 UI 资源：按 id 后缀分发到对应变量
	var id: String = String(entry.get("id", ""))
	var path: String = String(entry.get("path", ""))
	if id.is_empty() or path.is_empty():
		return
	var full_path: String = core_root + path
	# id 形如 "ui_asset.hotbar_bg"，取后缀作为分发 key
	var suffix: String = id.substr(id.find(".") + 1) if id.find(".") >= 0 else id
	match suffix:
		"hotbar_bg": UI_HOTBAR_BG = full_path
		"slot": UI_SLOT = full_path
		"slot_selected": UI_SLOT_SELECTED = full_path
		"health_bar_200": UI_HEALTH_BAR_200 = full_path

# ============================================================
# 索引构建（mods_loaded 后从 DataRegistry 遍历各单位 JSON）
# ============================================================
func _on_mods_loaded(_data: Variant) -> void:
	_build_sprite_index()
	_build_texture_maps()
	print("[AssetsPaths] 索引构建完成: atlas=%s sprites=%d items=%d buildings=%d" % [OBJECT_ATLAS, OBJECT_ATLAS_POS.size(), ITEM_TEXTURE_MAP.size(), BUILDING_TEXTURE_MAP.size()])

func _build_sprite_index() -> void:
	## 遍历 objects 类别，提取 atlas 路径并构建 sprite 名 → {pos, size} 映射
	OBJECT_ATLAS_POS.clear()
	OBJECT_ATLAS_SIZE.clear()
	var core_root: String = PathResolver.get_core_root()
	var atlas_initialized: bool = false
	for data in DataRegistry.get_all("objects"):
		if data is Dictionary:
			# 从第一个有效 object 的 sprite.atlas 提取图集路径和 tile_size
			if not atlas_initialized:
				var sprite = data.get("sprite", null)
				if sprite is Dictionary:
					var atlas_path: String = String(sprite.get("atlas", ""))
					if not atlas_path.is_empty():
						OBJECT_ATLAS = core_root + atlas_path
					OBJECT_ATLAS_TILE = int(sprite.get("tile_size", 16))
					atlas_initialized = true
			_register_sprite_from_object(data)

func _register_sprite_from_object(obj_data: Dictionary) -> void:
	## 从单个 object 数据提取 sprite 信息注册到索引
	var sprite = obj_data.get("sprite", null)
	var sprite_name: String = ""
	if sprite is Dictionary:
		sprite_name = String(sprite.get("name", ""))
		if not sprite_name.is_empty():
			var pos = sprite.get("pos", null)
			if pos is Array and pos.size() >= 2:
				OBJECT_ATLAS_POS[sprite_name] = Vector2i(int(pos[0]), int(pos[1]))
			var size = sprite.get("size", null)
			if size is Array and size.size() >= 2:
				OBJECT_ATLAS_SIZE[sprite_name] = Vector2i(int(size[0]), int(size[1]))
	# variants 中的子 sprite 也注册到索引
	var variants = obj_data.get("variants", null)
	if variants is Dictionary:
		for vkey in variants.keys():
			var v = variants[vkey]
			if v is Dictionary:
				var vname: String = String(v.get("name", ""))
				if vname.is_empty():
					vname = sprite_name  # 继承主 sprite name
				if not vname.is_empty():
					var vpos = v.get("pos", null)
					if vpos is Array and vpos.size() >= 2:
						OBJECT_ATLAS_POS[vname] = Vector2i(int(vpos[0]), int(vpos[1]))
					var vsize = v.get("size", null)
					if vsize is Array and vsize.size() >= 2:
						OBJECT_ATLAS_SIZE[vname] = Vector2i(int(vsize[0]), int(vsize[1]))

func _build_texture_maps() -> void:
	## 遍历 items/tools/skills/talents/buildings 类别，构建 id → icon 路径映射
	ITEM_TEXTURE_MAP.clear()
	BUILDING_TEXTURE_MAP.clear()
	var core_root: String = PathResolver.get_core_root()
	# items + tools + skills + talents → ITEM_TEXTURE_MAP
	for data in DataRegistry.get_all("items"):
		if data is Dictionary:
			_register_icon(data, core_root, ITEM_TEXTURE_MAP)
	for data in DataRegistry.get_all("tools"):
		if data is Dictionary:
			_register_icon(data, core_root, ITEM_TEXTURE_MAP)
	for data in DataRegistry.get_all("skills"):
		if data is Dictionary:
			_register_icon(data, core_root, ITEM_TEXTURE_MAP)
	for data in DataRegistry.get_all("talents"):
		if data is Dictionary:
			_register_icon(data, core_root, ITEM_TEXTURE_MAP)
	# buildings → BUILDING_TEXTURE_MAP
	for data in DataRegistry.get_all("buildings"):
		if data is Dictionary:
			_register_icon(data, core_root, BUILDING_TEXTURE_MAP)

func _register_icon(data: Dictionary, core_root: String, target_map: Dictionary) -> void:
	var id: String = String(data.get("id", ""))
	var icon: String = String(data.get("icon", ""))
	if id.is_empty() or icon.is_empty():
		return
	target_map[id] = _resolve_icon_path(icon, core_root)

func _resolve_icon_path(icon: String, core_root: String) -> String:
	## 解析 icon 路径：相对路径拼接 core_root，绝对路径直接返回
	if icon.begins_with("res://") or icon.begins_with("/"):
		return icon
	if icon.length() > 1 and icon[1] == ":":
		return icon
	return core_root + icon

# ============================================================
# 纹理加载 API
# ============================================================
func load_texture(path: String) -> Texture2D:
	## 统一纹理加载入口
	## 支持：外部绝对路径（Image.load）、res:// 路径（Godot load）
	if path.is_empty():
		return null
	if _texture_cache.has(path):
		return _texture_cache[path]
	var tex: Texture2D = null
	if path.begins_with("res://"):
		tex = load(path) as Texture2D
	else:
		tex = PathResolver.load_external_texture(path)
	if tex != null:
		_texture_cache[path] = tex
	return tex

func get_item_texture(item_id: String) -> Texture2D:
	## 根据物品 ID 获取贴图
	var path: String = ITEM_TEXTURE_MAP.get(item_id, "")
	if path.is_empty():
		return null
	return load_texture(path)

func get_default_icon() -> Texture2D:
	## 统一默认图标（问号方块）：物品/技能/天赋未配置 icon 字段时使用
	return load_texture(PathResolver.get_core_root() + "assets/textures/ui/default_icon.png")

func get_icon_or_default(id: String) -> Texture2D:
	## 统一图标获取入口：有配置用配置贴图，无配置回退默认图标
	var tex: Texture2D = get_item_texture(id)
	if tex != null:
		return tex
	return get_default_icon()

func get_building_texture(building_id: String) -> Texture2D:
	## 根据建筑 ID 获取贴图
	var path: String = BUILDING_TEXTURE_MAP.get(building_id, "")
	if path.is_empty():
		return null
	return load_texture(path)
