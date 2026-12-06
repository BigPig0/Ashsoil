extends Node
## 资源与目录规范回归（§2.15.2 / §2.15.7）：
## ① PathResolver.resolve_asset 对 core / MOD 的路径解析（含旧 assets/ 前缀兼容）
## ② 资源缺失返回 null（UI 回退程序化图标）
## ③ MOD 数据目录规范 data/<category>/ 生效，旧布局 <category>/ 仍兼容

const TEST_MOD_ID: String = "_test_assets_mod"
const LEGACY_MOD_ID: String = "_test_assets_legacy"

var _fails: int = 0
var _temp_root: String = ""


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		print("PASS  %s %s" % [name, detail])
	else:
		_fails += 1
		print("FAIL  %s %s" % [name, detail])


func _ready() -> void:
	# ModManager 的类别清单与 MOD 加载是 deferred 的，需等 mods_loaded 后再测
	if DataRegistry.is_ready():
		await _run_and_quit()
	else:
		EventBus.subscribe("mods_loaded", _on_mods_loaded)


func _on_mods_loaded(_data = null) -> void:
	EventBus.unsubscribe("mods_loaded", _on_mods_loaded)
	await _run_and_quit()


func _run_and_quit() -> void:
	await _run_checks()
	print("RESULT assets fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _run_checks() -> void:
	# ① 路径解析
	var core_root: String = PathResolver.get_core_root()
	_check("core root resolved", core_root != "", core_root)
	var core_asset: String = PathResolver.resolve_asset("core", "textures/items/wood.png")
	_check("core asset path", core_asset == core_root + "assets/textures/items/wood.png", core_asset)
	var legacy_asset: String = PathResolver.resolve_asset("core", "assets/textures/items/wood.png")
	_check("legacy assets/ prefix stripped", legacy_asset == core_asset, legacy_asset)
	var mod_asset: String = PathResolver.resolve_asset("ashsoil.zombie", "textures/creatures/zombie.png")
	_check("mod asset path", mod_asset.ends_with("/mod/ashsoil.zombie/assets/textures/creatures/zombie.png"), mod_asset)

	# ② 资源缺失
	_check("missing texture returns null", PathResolver.load_asset_texture("core", "textures/not_exist.png") == null)
	_check("unknown mod asset returns empty", PathResolver.resolve_asset("no.such.mod", "x.png") == "")

	# ③ MOD 数据目录规范：data/<category>/ 生效；单独一个 MOD 验证旧 <category>/ 兼容
	_temp_root = "user://cache/mods/" + TEST_MOD_ID + "/"
	_write_file(_temp_root + "manifest.json", JSON.stringify({
		"id": TEST_MOD_ID, "name": "资源规范测试", "version": "0.0.1", "dependencies": ["core"],
	}))
	_write_file(_temp_root + "data/items/new_layout_item.json", JSON.stringify({
		"id": "item.test_new_layout", "name": "新布局物品", "type": "material",
	}))
	ModManager._scan_mod_directory(_temp_root, true)
	ModManager._load_single_mod(TEST_MOD_ID)
	var new_item = DataRegistry.get_data_by_ns(TEST_MOD_ID, "item.test_new_layout", "items")
	_check("data/<category>/ registered", new_item is Dictionary and not (new_item as Dictionary).is_empty(),
		str(new_item.get("name", "")) if new_item is Dictionary else "null")

	var legacy_root: String = "user://cache/mods/" + LEGACY_MOD_ID + "/"
	_write_file(legacy_root + "manifest.json", JSON.stringify({
		"id": LEGACY_MOD_ID, "name": "旧布局测试", "version": "0.0.1", "dependencies": ["core"],
	}))
	_write_file(legacy_root + "items/legacy_layout_item.json", JSON.stringify({
		"id": "item.test_legacy_layout", "name": "旧布局物品", "type": "material",
	}))
	ModManager._scan_mod_directory(legacy_root, true)
	ModManager._load_single_mod(LEGACY_MOD_ID)
	var legacy_item = DataRegistry.get_data_by_ns(LEGACY_MOD_ID, "item.test_legacy_layout", "items")
	_check("legacy <category>/ registered", legacy_item is Dictionary and not (legacy_item as Dictionary).is_empty(),
		str(legacy_item.get("name", "")) if legacy_item is Dictionary else "null")
	_cleanup()


func _write_file(path: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file != null:
		file.store_string(text)
		file.close()


func _cleanup() -> void:
	_remove_file(_temp_root + "manifest.json")
	_remove_file(_temp_root + "data/items/new_layout_item.json")
	DirAccess.remove_absolute(_temp_root + "data/items")
	DirAccess.remove_absolute(_temp_root + "data")
	DirAccess.remove_absolute(_temp_root)
	var legacy_root: String = "user://cache/mods/" + LEGACY_MOD_ID + "/"
	_remove_file(legacy_root + "manifest.json")
	_remove_file(legacy_root + "items/legacy_layout_item.json")
	DirAccess.remove_absolute(legacy_root + "items")
	DirAccess.remove_absolute(legacy_root)


func _remove_file(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
