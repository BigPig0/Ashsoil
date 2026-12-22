extends Node
## 路径解析器
## 负责定位外部 core/ 和 mod/ 目录，支持 zip 解压到 user://cache/
##
## 目录约定（打包后 = exe 同级；开发期 = 项目根 = src 父目录）：
##   {game_root}/core/              本体数据+资源（或 core.zip 解压到 user://cache/core/）
##     core/core.json               本体元信息
##     core/data/cores/<名称>.json     类型/规则/配置（文件名即类别，集中管理）
##     core/data/<category>/           内容数据（每条目一个文件，如 items/wood.json）
##     core/assets/textures/...     资源图片
##   {game_root}/mod/               MOD 目录（每个子目录或 *.zip 解压到 user://cache/mods/{id}/）
##
## 用法：
##   PathResolver.get_core_root()
##   PathResolver.resolve_core("data/items/wood.json")
##   PathResolver.list_mod_dirs()
##   PathResolver.load_external_texture(absolute_path)
##   PathResolver.load_external_json(absolute_path)

const CACHE_ROOT: String = "user://cache/"

var _game_root: String = ""
var _core_root: String = ""
var _mods_root: String = ""
var _is_editor_mode: bool = false
## 模型场景缓存：{ 绝对路径: PackedScene }，避免同一模型反复读盘解析
var _scene_cache: Dictionary = {}

func _ready() -> void:
	_detect_game_root()
	_resolve_core_root()
	_resolve_mods_root()
	print("[PathResolver] game_root=%s core_root=%s mods_root=%s" % [_game_root, _core_root, _mods_root])


func _exit_tree() -> void:
	## 释放模型缓存，避免退出时资源仍被 Autoload 持有
	_scene_cache.clear()

# ============================================================
# 初始化
# ============================================================
func _detect_game_root() -> void:
	## 检测游戏根目录
	# 编辑器运行时 OS.get_executable_path() 返回 Godot 编辑器路径
	# 打包后返回 exe 路径，根目录 = exe 所在目录
	var exe_path: String = OS.get_executable_path()
	var exe_file: String = exe_path.get_file().to_lower()
	if exe_file.begins_with("godot"):
		_is_editor_mode = true
		# 编辑器模式：根目录 = res:// 的父目录（即 src/ 的父目录）
		var res_global: String = ProjectSettings.globalize_path("res://")
		# res_global 形如 "d:/Code/Ashsoil/src/"，取父目录
		_game_root = res_global.substr(0, res_global.length() - 5)  # 去掉末尾 "src/"
		if _game_root.ends_with("/") or _game_root.ends_with("\\"):
			_game_root = _game_root.substr(0, _game_root.length() - 1)
	else:
		_is_editor_mode = false
		_game_root = exe_path.get_base_dir()
	# 统一路径分隔符
	_game_root = _game_root.replace("\\", "/")

func _resolve_core_root() -> void:
	## 解析 core 目录：优先外部目录，其次 core.zip 解压
	var core_dir: String = _game_root + "/core/"
	if DirAccess.dir_exists_absolute(core_dir):
		_core_root = core_dir
		return
	# 尝试 core.zip
	var zip_path: String = _game_root + "/core.zip"
	if FileAccess.file_exists(zip_path):
		var extract_to: String = CACHE_ROOT + "core/"
		if _extract_zip(zip_path, extract_to):
			_core_root = extract_to
			return
	push_error("[PathResolver] 找不到 core/ 或 core.zip，game_root=" + _game_root)
	_core_root = core_dir  # 保留路径便于错误排查

func _resolve_mods_root() -> void:
	## 解析 mod 目录：扫描外部目录，解压其中的 *.zip 到 cache
	var mod_dir: String = _game_root + "/mod/"
	if DirAccess.dir_exists_absolute(mod_dir):
		_mods_root = mod_dir
		_extract_mod_zips()
		return
	# mod 目录不存在，使用空 mods_root（无 MOD）
	_mods_root = ""

func _extract_mod_zips() -> void:
	## 解压 mod/ 目录下所有 *.zip 到 user://cache/mods/{name}/
	var dir := DirAccess.open(_mods_root)
	if dir == null:
		return
	dir.list_dir_begin()
	var file_name: String = dir.get_next()
	while file_name != "":
		if not dir.current_is_dir() and file_name.ends_with(".zip"):
			var zip_path: String = _mods_root + file_name
			var mod_id: String = file_name.trim_suffix(".zip")
			var extract_to: String = CACHE_ROOT + "mods/" + mod_id + "/"
			_extract_zip(zip_path, extract_to)
		file_name = dir.get_next()
	dir.list_dir_end()

func _extract_zip(zip_path: String, extract_to: String) -> bool:
	## 解压 zip 到指定目录
	var reader := ZIPReader.new()
	var err: int = reader.open(zip_path)
	if err != OK:
		push_error("[PathResolver] 无法打开 zip: %s (err=%d)" % [zip_path, err])
		return false
	var files: PackedStringArray = reader.get_files()
	for path in files:
		# 跳过目录条目
		if path.ends_with("/"):
			continue
		var target: String = extract_to + path
		var target_dir: String = target.get_base_dir()
		DirAccess.make_dir_recursive_absolute(target_dir)
		var data: PackedByteArray = reader.read_file(path)
		var file := FileAccess.open(target, FileAccess.WRITE)
		if file:
			file.store_buffer(data)
			file.close()
	reader.close()
	print("[PathResolver] 解压完成: %s -> %s (%d 个文件)" % [zip_path, extract_to, files.size()])
	return true

# ============================================================
# Public API
# ============================================================
func is_editor_mode() -> bool:
	return _is_editor_mode

func get_game_root() -> String:
	return _game_root

func get_core_root() -> String:
	return _core_root

func get_mods_root() -> String:
	return _mods_root

func resolve_core(relative_path: String) -> String:
	## 返回 core 目录下的绝对路径
	# relative_path 不应以 / 开头
	if relative_path.begins_with("/"):
		relative_path = relative_path.substr(1)
	return _core_root + relative_path

func resolve_mod(mod_id: String, relative_path: String) -> String:
	## 返回 MOD 目录下的绝对路径（优先外部目录，其次 cache）
	if relative_path.begins_with("/"):
		relative_path = relative_path.substr(1)
	# 1. 外部 mod 目录
	if _mods_root != "":
		var mod_path: String = _mods_root + mod_id + "/"
		if DirAccess.dir_exists_absolute(mod_path):
			return mod_path + relative_path
	# 2. cache 目录（zip 解压）
	var cache_path: String = CACHE_ROOT + "mods/" + mod_id + "/"
	if DirAccess.dir_exists_absolute(cache_path):
		return cache_path + relative_path
	return ""

func resolve_asset(ns: String, relative_path: String) -> String:
	## 资源路径解析（§2.15.7）：ns 为 "core" 或 MOD id
	## relative_path 相对该命名空间的 assets/ 目录（如 "textures/items/wood.png"）
	## 兼容旧写法：自动剥离 "assets/" 前缀；找不到返回空串
	var rel: String = _normalize_asset_rel(relative_path)
	if ns == "" or ns == "core":
		if _core_root == "":
			return ""
		return _core_root + "assets/" + rel
	return resolve_mod(ns, "assets/" + rel)

func resolve_asset_any(relative_path: String) -> String:
	## 跨命名空间查找资源：core 优先，其次各 MOD（返回第一个真实存在的文件，未找到返回空串）
	## 用于 model 字段未声明所属命名空间时的兜底解析
	var rel: String = _normalize_asset_rel(relative_path)
	if rel == "":
		return ""
	if _core_root != "":
		var core_path: String = _core_root + "assets/" + rel
		if FileAccess.file_exists(core_path):
			return core_path
	for mod_path in list_mod_dirs():
		var mod_asset: String = mod_path + "assets/" + rel
		if FileAccess.file_exists(mod_asset):
			return mod_asset
	return ""

func _normalize_asset_rel(relative_path: String) -> String:
	## 归一化资源相对路径：去空白 / res:// 前缀 / 前导斜杠 / assets/ 前缀
	var rel: String = relative_path.strip_edges()
	rel = rel.trim_prefix("res://")
	rel = rel.trim_prefix("/")
	if rel.begins_with("assets/"):
		rel = rel.substr("assets/".length())
	return rel

func load_asset_texture(ns: String, relative_path: String, mipmaps: bool = false) -> Texture2D:
	## 按命名空间加载资源贴图；缺失返回 null（调用方回退程序化图标）
	var path: String = resolve_asset(ns, relative_path)
	if path == "":
		return null
	return load_external_texture(path, mipmaps)

func icon_path_for_data(data: Dictionary) -> String:
	## 按数据解析 icon 字段的绝对路径（物品/技能图标等 2D 贴图）
	## 解析顺序：数据所属命名空间（含覆盖链）→ core → 各 MOD；均不存在返回空串
	var rel: String = String(data.get("icon", ""))
	if _normalize_asset_rel(rel) == "":
		return ""
	var category: String = String(data.get("category", ""))
	var data_id: String = String(data.get("id", ""))
	if category != "" and data_id != "":
		var owner_ns: String = DataRegistry.get_owner_ns(category, data_id, "icon")
		if owner_ns == "":
			# 数据里的 category 可能是物品子类型，不是注册表类别；按全类别兜底查找
			owner_ns = DataRegistry.get_owner_ns("", data_id, "icon")
		if owner_ns != "":
			var owned: String = resolve_asset(owner_ns, rel)
			if owned != "" and FileAccess.file_exists(owned):
				return owned
	return resolve_asset_any(rel)

func load_icon_for_data(data: Dictionary) -> Texture2D:
	## 按数据加载图标贴图；无 icon 字段或文件缺失返回 null（调用方回退程序化图标）
	var path: String = icon_path_for_data(data)
	if path == "":
		return null
	return load_external_texture(path)

func load_asset_scene(absolute_path: String) -> Node3D:
	## 从外部绝对路径加载 3D 模型（GLB/GLTF），运行时解析，无需资源导入
	## 失败或格式不支持返回 null（调用方回退程序化 Low-Poly 网格）
	## 同一路径解析一次后缓存 PackedScene，后续实例化复用
	if absolute_path == "" or not FileAccess.file_exists(absolute_path):
		return null
	var ext: String = absolute_path.get_extension().to_lower()
	if ext != "glb" and ext != "gltf":
		return null
	if _scene_cache.has(absolute_path):
		var cached = _scene_cache[absolute_path]
		if cached is PackedScene:
			return (cached as PackedScene).instantiate() as Node3D
		return null
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var err: int = doc.append_from_file(absolute_path, state)
	if err != OK:
		push_warning("[PathResolver] 无法加载模型: %s (err=%d)" % [absolute_path, err])
		return null
	var scene: Node3D = doc.generate_scene(state)
	if scene == null:
		push_warning("[PathResolver] 模型生成场景失败: %s" % absolute_path)
		return null
	# 缓存模板（pack 失败不缓存，每次重新解析）
	var packed := PackedScene.new()
	if packed.pack(scene) == OK:
		_scene_cache[absolute_path] = packed
	return scene

func model_path_for_data(data: Dictionary) -> String:
	## 按数据解析 model 字段的绝对路径（§2.15.7）
	## 解析顺序：数据所属命名空间（含覆盖链）→ core → 各 MOD；均不存在返回空串
	var rel: String = String(data.get("model", ""))
	if _normalize_asset_rel(rel) == "":
		# 兼容对象数据的 sprite.model 内嵌写法（core objects 既有数据格式）
		var sprite_v = data.get("sprite", null)
		if sprite_v is Dictionary:
			rel = String((sprite_v as Dictionary).get("model", ""))
	if _normalize_asset_rel(rel) == "":
		return ""
	var category: String = String(data.get("category", ""))
	var data_id: String = String(data.get("id", ""))
	if category != "" and data_id != "":
		var owner_ns: String = DataRegistry.get_owner_ns(category, data_id, "model")
		if owner_ns == "":
			# 数据里的 category 可能是物品子类型，不是注册表类别；按全类别兜底查找
			owner_ns = DataRegistry.get_owner_ns("", data_id, "model")
		if owner_ns != "":
			var owned: String = resolve_asset(owner_ns, rel)
			if owned != "" and FileAccess.file_exists(owned):
				return owned
	return resolve_asset_any(rel)

func load_model_for_data(data: Dictionary) -> Node3D:
	## 按数据加载 3D 模型；无 model 字段或文件缺失返回 null（调用方回退程序化视觉）
	## 同时应用可选展示变换字段：model_scale / model_offset / model_rotation（角度制）
	var model: Node3D = load_asset_scene(model_path_for_data(data))
	if model == null:
		return null
	SmartMaterial.tune_model(model)
	_apply_model_transform(model, data)
	return model

func _apply_model_transform(model: Node3D, data: Dictionary) -> void:
	## 应用数据中的模型展示变换（均为可选字段，缺省保持原样）
	var scale_v: Variant = data.get("model_scale", null)
	if scale_v is float or scale_v is int:
		model.scale = Vector3.ONE * float(scale_v)
	elif scale_v is Array and (scale_v as Array).size() >= 3:
		var s: Array = scale_v
		model.scale = Vector3(float(s[0]), float(s[1]), float(s[2]))
	var offset_v: Variant = data.get("model_offset", null)
	if offset_v is Array and (offset_v as Array).size() >= 3:
		var o: Array = offset_v
		model.position = Vector3(float(o[0]), float(o[1]), float(o[2]))
	var rot_v: Variant = data.get("model_rotation", null)
	if rot_v is Array and (rot_v as Array).size() >= 3:
		var r: Array = rot_v
		model.rotation_degrees = Vector3(float(r[0]), float(r[1]), float(r[2]))

func list_mod_dirs() -> Array[String]:
	## 列出所有 MOD 目录路径（外部目录 + cache 目录）
	var result: Array[String] = []
	# 1. 外部 mod 目录下的子目录
	if _mods_root != "" and DirAccess.dir_exists_absolute(_mods_root):
		var dir := DirAccess.open(_mods_root)
		if dir:
			dir.list_dir_begin()
			var name: String = dir.get_next()
			while name != "":
				if dir.current_is_dir() and not name.begins_with("."):
					result.append(_mods_root + name + "/")
				name = dir.get_next()
			dir.list_dir_end()
	# 2. cache 目录（zip 解压的 MOD）
	var cache_mods: String = CACHE_ROOT + "mods/"
	if DirAccess.dir_exists_absolute(cache_mods):
		var cdir := DirAccess.open(cache_mods)
		if cdir:
			cdir.list_dir_begin()
			var name: String = cdir.get_next()
			while name != "":
				if cdir.current_is_dir() and not name.begins_with("."):
					var full_path: String = cache_mods + name + "/"
					if not result.has(full_path):
						result.append(full_path)
				name = cdir.get_next()
			cdir.list_dir_end()
	return result

# ============================================================
# 外部资源加载
# ============================================================
func load_external_texture(absolute_path: String, mipmaps: bool = false) -> Texture2D:
	## 从外部绝对路径加载纹理（PNG/JPG），不需要 .import 文件
	# 用 Image.load + ImageTexture 创建，绕过 Godot 资源导入系统
	if not FileAccess.file_exists(absolute_path):
		return null
	var image := Image.new()
	var err: int = image.load(absolute_path)
	if err != OK:
		push_warning("[PathResolver] 无法加载图片: %s (err=%d)" % [absolute_path, err])
		return null
	if mipmaps:
		image.generate_mipmaps()
	return ImageTexture.create_from_image(image)

func load_external_audio(absolute_path: String) -> AudioStream:
	## 从外部绝对路径加载音频（OGG/WAV），无需资源导入
	if not FileAccess.file_exists(absolute_path):
		return null
	var ext: String = absolute_path.get_extension().to_lower()
	if ext == "ogg":
		return AudioStreamOggVorbis.load_from_file(absolute_path)
	if ext == "wav":
		return AudioStreamWAV.load_from_file(absolute_path)
	return null

func load_audio_asset(relative_path: String) -> AudioStream:
	## 加载音频资源（相对 assets/audio/，不含扩展名）
	## 顺序：项目内置 res://assets/audio → core/MOD 外部 assets/audio（.ogg 优先，回退 .wav）
	for ext in [".ogg", ".wav"]:
		var res_path: String = "res://assets/audio/%s%s" % [relative_path, ext]
		if ResourceLoader.exists(res_path):
			return load(res_path) as AudioStream
	for ext in [".ogg", ".wav"]:
		var abs_path: String = resolve_asset_any("audio/%s%s" % [relative_path, ext])
		if abs_path != "":
			var stream: AudioStream = load_external_audio(abs_path)
			if stream != null:
				return stream
	return null

func load_external_json(absolute_path: String) -> Variant:
	## 从外部绝对路径加载 JSON，返回解析后的数据（Dictionary/Array/null）
	if not FileAccess.file_exists(absolute_path):
		return null
	var file := FileAccess.open(absolute_path, FileAccess.READ)
	if file == null:
		return null
	var text: String = file.get_as_text()
	file.close()
	var json := JSON.new()
	if json.parse(text) == OK:
		return json.data
	push_warning("[PathResolver] JSON 解析失败: " + absolute_path)
	return null

func load_external_script(absolute_path: String) -> Script:
	## 从外部绝对路径加载 GDScript
	# Godot 4.x 支持直接 load() 外部 .gd 文件
	if not FileAccess.file_exists(absolute_path):
		return null
	var script = load(absolute_path)
	return script as Script
