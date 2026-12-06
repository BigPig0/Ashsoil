extends Node
## 路径解析器
## 负责定位外部 core/ 和 mod/ 目录，支持 zip 解压到 user://cache/
##
## 目录约定（打包后 = exe 同级；开发期 = 项目根 = src 父目录）：
##   {game_root}/core/              本体数据+资源（或 core.zip 解压到 user://cache/core/）
##     core/core.json               本体元信息
##     core/data/{category}/*.json  数据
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

func _ready() -> void:
	_detect_game_root()
	_resolve_core_root()
	_resolve_mods_root()
	print("[PathResolver] game_root=%s core_root=%s mods_root=%s" % [_game_root, _core_root, _mods_root])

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
	var rel: String = relative_path.strip_edges()
	rel = rel.trim_prefix("res://")
	rel = rel.trim_prefix("/")
	if rel.begins_with("assets/"):
		rel = rel.substr("assets/".length())
	if ns == "" or ns == "core":
		if _core_root == "":
			return ""
		return _core_root + "assets/" + rel
	return resolve_mod(ns, "assets/" + rel)

func load_asset_texture(ns: String, relative_path: String) -> Texture2D:
	## 按命名空间加载资源贴图；缺失返回 null（调用方回退程序化图标）
	var path: String = resolve_asset(ns, relative_path)
	if path == "":
		return null
	return load_external_texture(path)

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
func load_external_texture(absolute_path: String) -> Texture2D:
	## 从外部绝对路径加载纹理（PNG/JPG），不需要 .import 文件
	# 用 Image.load + ImageTexture 创建，绕过 Godot 资源导入系统
	if not FileAccess.file_exists(absolute_path):
		return null
	var image := Image.new()
	var err: int = image.load(absolute_path)
	if err != OK:
		push_warning("[PathResolver] 无法加载图片: %s (err=%d)" % [absolute_path, err])
		return null
	return ImageTexture.create_from_image(image)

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
