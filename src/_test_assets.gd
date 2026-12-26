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
	var campfire_data = DataRegistry.get_data("buildings", "building.campfire")
	# 真实模型：数据已声明 model 且资产已生成
	var axe_data = DataRegistry.get_data("tools", "tool.axe.stone")
	var axe_model: Node3D = PathResolver.load_model_for_data(axe_data)
	_check("stone axe model loads", axe_model != null)
	if axe_model != null:
		axe_model.free()
	# 首夜木制资产：7 个条目均声明 icon 与 model（背包图标 + 手持/世界/建筑模型）
	var wood_asset_ids: Array = [
		["items", "item.wood"], ["items", "item.fiber"],
		["tools", "tool.axe.wood"], ["tools", "tool.sword.wood"], ["tools", "tool.spear.wood"],
		["buildings", "building.fence_wood"], ["objects", "object.fiber_bush"],
	]
	for pair in wood_asset_ids:
		var asset_data = DataRegistry.get_data(str(pair[0]), str(pair[1]))
		_check("%s icon loads" % str(pair[1]),
			asset_data is Dictionary and PathResolver.load_icon_for_data(asset_data) != null)
		var asset_model: Node3D = null
		if asset_data is Dictionary:
			asset_model = PathResolver.load_model_for_data(asset_data)
		_check("%s model loads" % str(pair[1]), asset_model != null)
		if asset_model != null:
			asset_model.free()
	# 单位模型：丧尸 JSON 已回填 model，且模型含实际网格
	var zombie_data = DataRegistry.get_data("enemies", "enemy.zombie.normal")
	var zombie_model: Node3D = null
	if zombie_data is Dictionary:
		zombie_model = PathResolver.load_model_for_data(zombie_data)
	_check("zombie unit model loads",
		zombie_model != null and zombie_model.find_children("*", "MeshInstance3D", true, false).size() > 0)
	if zombie_model != null:
		zombie_model.free()
	# 缺失模型：不存在的相对路径应回退
	var missing_model_data: Dictionary = {
		"id": "test.missing_model", "category": "items", "model": "models/items/__missing__.glb",
	}
	_check("missing model path empty", PathResolver.model_path_for_data(missing_model_data) == "")
	_check("missing model load returns null", PathResolver.load_model_for_data(missing_model_data) == null)
	var missing_icon_data: Dictionary = {"id": "test.missing_icon", "category": "items"}
	_check("missing icon load returns null", PathResolver.load_icon_for_data(missing_icon_data) == null)
	# 音频加载链：内置 res://assets/audio 优先
	_check("builtin audio loads", PathResolver.load_audio_asset("sfx/ui/test") != null)
	for sfx_name in ["hit_flesh", "hit_wood", "hit_stone", "hit_plant"]:
		_check("hit sfx %s" % sfx_name, PathResolver.load_audio_asset("sfx/" + sfx_name) != null)
	# 模型展示变换字段（model_scale/offset/rotation）
	var probe: Node3D = Node3D.new()
	PathResolver._apply_model_transform(probe, {
		"model_scale": [2.0, 0.5, 1.5], "model_offset": [1.0, 2.0, 3.0], "model_rotation": [0.0, 90.0, 0.0],
	})
	_check("model transform applied",
		probe.scale.is_equal_approx(Vector3(2.0, 0.5, 1.5))
		and probe.position.is_equal_approx(Vector3(1.0, 2.0, 3.0))
		and is_equal_approx(probe.rotation_degrees.y, 90.0))
	probe.free()
	# 仓库内 MOD 已是新布局（data/<category>/）
	var zombie_data_dir: String = PathResolver.get_mods_root() + "ashsoil.zombie/data/enemies/"
	_check("repo mod uses data/ layout", DirAccess.dir_exists_absolute(zombie_data_dir), zombie_data_dir)
	# 仓库内 MOD 自带内容 i18n（自动内容键；用 MOD 独有物品验证）
	var flesh_data = DataRegistry.get_data("items", "item.rotten_flesh")
	var flesh_key: String = I18nManager.content_key_for(flesh_data)
	_check("mod content key derived", flesh_key == "mod.ashsoil.zombie.content.item.rotten_flesh.name", flesh_key)
	_check("mod content name translated", I18nManager.data_display_name(flesh_data) == "腐肉",
		I18nManager.data_display_name(flesh_data))

	# ③ MOD 数据目录规范：data/<category>/ 生效；单独一个 MOD 验证旧 <category>/ 兼容
	_temp_root = "user://cache/mods/" + TEST_MOD_ID + "/"
	_write_file(_temp_root + "manifest.json", JSON.stringify({
		"id": TEST_MOD_ID, "name": "资源规范测试", "version": "0.0.1", "dependencies": ["core"],
	}))
	_write_file(_temp_root + "data/items/new_layout_item.json", JSON.stringify({
		"id": "item.test_new_layout", "name": "新布局物品", "type": "material",
		"icon": "icons/test_icon.png",
	}))
	_write_png(_temp_root + "assets/icons/test_icon.png")
	_copy_file("res://assets/audio/sfx/ui/test.wav", _temp_root + "assets/audio/sfx/mod_only.wav")
	# MOD i18n：内容文案随 MOD 自带（i18n/<lang>.json，键自动加 mod.<id>. 前缀）
	_write_file(_temp_root + "i18n/zh_CN.json", JSON.stringify({
		"item.test_new_layout.name": "新布局物品",
		"content.item.test_new_layout.name": "新布局物品-译",
	}))
	_write_file(_temp_root + "i18n/en_US.json", JSON.stringify({
		"item.test_new_layout.name": "New Layout Item",
		"content.item.test_new_layout.name": "New Layout Item (translated)",
	}))
	# MOD 覆盖 core 的 model 字段：资源应按覆盖方 MOD 命名空间解析
	_write_file(_temp_root + "data/buildings/override_campfire.json", JSON.stringify({
		"id": "override.test_campfire_model",
		"override": "core:building.campfire",
		"override_fields": ["model"],
		"data": {"model": "models/buildings/test_override.glb"},
	}))
	ModManager._scan_mod_directory(_temp_root, true)
	ModManager._load_single_mod(TEST_MOD_ID)
	var new_item = DataRegistry.get_data_by_ns(TEST_MOD_ID, "item.test_new_layout", "items")
	_check("data/<category>/ registered", new_item is Dictionary and not (new_item as Dictionary).is_empty(),
		str(new_item.get("name", "")) if new_item is Dictionary else "null")
	var i18n_key: String = "mod.%s.item.test_new_layout.name" % TEST_MOD_ID
	var i18n_text: String = I18nManager.t(i18n_key)
	_check("mod i18n registered", i18n_text == "新布局物品" or i18n_text == "New Layout Item", i18n_text)
	if new_item is Dictionary and not (new_item as Dictionary).is_empty():
		var auto_name: String = I18nManager.data_display_name(new_item)
		_check("auto content name translated", auto_name == "新布局物品-译" or auto_name == "New Layout Item (translated)", auto_name)
		_check("mod icon loads", PathResolver.load_icon_for_data(new_item) != null)
	_check("mod audio loads", PathResolver.load_audio_asset("sfx/mod_only") != null)
	var owner_ns: String = DataRegistry.get_owner_ns("buildings", "building.campfire", "model")
	_check("model owner ns follows override", owner_ns == TEST_MOD_ID, owner_ns)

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


func _write_png(path: String) -> void:
	## 写一张 4×4 测试贴图（验证 icon 字段解析与外部贴图加载）
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var image := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	image.fill(Color(0.8, 0.6, 0.3))
	image.save_png(path)


func _copy_file(from_path: String, to_path: String) -> void:
	## 复制资源到测试 MOD（验证外部音频加载链）
	DirAccess.make_dir_recursive_absolute(to_path.get_base_dir())
	var data: PackedByteArray = FileAccess.get_file_as_bytes(from_path)
	if data.is_empty():
		return
	var file := FileAccess.open(to_path, FileAccess.WRITE)
	if file != null:
		file.store_buffer(data)
		file.close()


func _cleanup() -> void:
	_remove_file(_temp_root + "manifest.json")
	_remove_file(_temp_root + "data/items/new_layout_item.json")
	DirAccess.remove_absolute(_temp_root + "data/items")
	_remove_file(_temp_root + "data/buildings/override_campfire.json")
	DirAccess.remove_absolute(_temp_root + "data/buildings")
	DirAccess.remove_absolute(_temp_root + "data")
	_remove_file(_temp_root + "i18n/zh_CN.json")
	_remove_file(_temp_root + "i18n/en_US.json")
	DirAccess.remove_absolute(_temp_root + "i18n")
	_remove_file(_temp_root + "assets/icons/test_icon.png")
	DirAccess.remove_absolute(_temp_root + "assets/icons")
	_remove_file(_temp_root + "assets/audio/sfx/mod_only.wav")
	DirAccess.remove_absolute(_temp_root + "assets/audio/sfx")
	DirAccess.remove_absolute(_temp_root + "assets/audio")
	DirAccess.remove_absolute(_temp_root + "assets")
	DirAccess.remove_absolute(_temp_root)
	var legacy_root: String = "user://cache/mods/" + LEGACY_MOD_ID + "/"
	_remove_file(legacy_root + "manifest.json")
	_remove_file(legacy_root + "items/legacy_layout_item.json")
	DirAccess.remove_absolute(legacy_root + "items")
	DirAccess.remove_absolute(legacy_root)


func _remove_file(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
