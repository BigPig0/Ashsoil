extends Node
## MOD 编辑器回归（2027-01-02）：core/各 MOD 独立读取保存、5 类数据、数组文件、校验与 UI 编辑预览

var _fails: int = 0
var _base_dir: String = ""
var _core_root: String = ""
var _mod_a_root: String = ""
var _mod_b_root: String = ""


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		print("PASS  %s %s" % [name, detail])
	else:
		_fails += 1
		print("FAIL  %s %s" % [name, detail])


func _ready() -> void:
	SaveSystem.use_test_storage("mod_editor_test")
	if DataRegistry.is_ready():
		await _run_checks()
	else:
		EventBus.subscribe("mods_loaded", _on_mods_loaded)


func _on_mods_loaded(_data = null) -> void:
	await _run_checks()


func _write_json(path: String, data: Variant) -> void:
	var dir: String = path.get_base_dir()
	DirAccess.make_dir_recursive_absolute(dir)
	var f: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	f.store_string(JSON.stringify(data, "  ", false) + "\n")
	f.close()


func _read_json(path: String) -> Variant:
	var f: FileAccess = FileAccess.open(path, FileAccess.READ)
	if f == null:
		return null
	var v = JSON.parse_string(f.get_as_text())
	f.close()
	return v


func _make_fixture() -> void:
	_base_dir = "user://mod_editor_test_%d/" % int(Time.get_ticks_usec())
	_core_root = ProjectSettings.globalize_path(_base_dir + "core/").replace("\\", "/")
	_mod_a_root = ProjectSettings.globalize_path(_base_dir + "mod_a/").replace("\\", "/")
	_mod_b_root = ProjectSettings.globalize_path(_base_dir + "mod_b/").replace("\\", "/")
	# core
	_write_json(_core_root + "core.json", {"id": "core", "name": "Core", "version": "1.0.0", "config": {"dir": "cores", "categories": ["status_attrs"]}})
	_write_json(_core_root + "data/items/wood.json", {"id": "item.test_wood", "name": "测试木材", "type": "material", "max_stack": 20, "weight": 0.5, "icon": "x.png", "model": "m.glb"})
	_write_json(_core_root + "data/tools/axe.json", {"id": "tool.test_axe", "name": "测试斧", "type": "axe", "category": "tool", "damage": 5, "max_stack": 1})
	_write_json(_core_root + "data/recipes/axe.json", {"id": "recipe.test_axe", "name": "测试斧配方", "result": {"id": "tool.test_axe", "count": 1}, "materials": [{"id": "item.test_wood", "count": 2}], "craft_time": 1.0})
	_write_json(_core_root + "data/buildings/bench.json", {"id": "building.test_bench", "name": "测试工作台", "category": "crafting", "size": [2, 1], "hp": 100})
	_write_json(_core_root + "data/cores/status_attrs.json", [
		{"id": "status.test_a", "name": "测试状态A", "type": "integer", "default_value": 10, "min_value": 0, "max_value": 100, "bind": ""},
		{"id": "status.test_b", "name": "测试状态B", "type": "integer", "default_value": 20, "min_value": 0, "max_value": 100, "bind": ""},
	])
	# mod A
	_write_json(_mod_a_root + "mod.json", {"id": "mod.a", "name": "MOD A", "version": "1.0.0", "dependencies": ["core"]})
	_write_json(_mod_a_root + "data/items/a_item.json", {"id": "item.a_item", "name": "A物品", "type": "material", "max_stack": 5})
	_write_json(_mod_a_root + "data/tools/a_tool.json", {"id": "tool.a_tool", "name": "A工具", "type": "axe", "damage": 3})
	_write_json(_mod_a_root + "data/recipes/a_recipe.json", {"id": "recipe.a_recipe", "name": "A配方", "result": {"id": "item.a_item", "count": 1}, "materials": [{"id": "item.test_wood", "count": 1}]})
	_write_json(_mod_a_root + "data/buildings/a_building.json", {"id": "building.a_building", "name": "A建筑", "size": [1, 1], "hp": 10})
	_write_json(_mod_a_root + "data/status_attrs/status_attrs.json", [
		{"id": "status.a_1", "name": "A属性1", "default_value": 1, "min_value": 0, "max_value": 10},
		{"id": "status.a_2", "name": "A属性2", "default_value": 2, "min_value": 0, "max_value": 10},
	])
	# mod B
	_write_json(_mod_b_root + "mod.json", {"id": "mod.b", "name": "MOD B", "version": "1.0.0", "dependencies": ["core"]})
	_write_json(_mod_b_root + "data/items/b_item.json", {"id": "item.b_item", "name": "B物品", "type": "material", "max_stack": 99})


func _cleanup_fixture() -> void:
	if _base_dir.is_empty():
		return
	var abs_dir: String = ProjectSettings.globalize_path(_base_dir)
	_remove_recursive(abs_dir)


func _remove_recursive(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	var dir: DirAccess = DirAccess.open(path)
	if dir == null:
		return
	dir.list_dir_begin()
	var fn: String = dir.get_next()
	while fn != "":
		if fn != "." and fn != "..":
			var full: String = path + "/" + fn
			if dir.current_is_dir():
				_remove_recursive(full)
			else:
				DirAccess.remove_absolute(full)
		fn = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(path)


func _run_checks() -> void:
	_make_fixture()
	# ---- 后端：来源独立列表 ----
	var core_items: Array = ModDataEditor.list_entries_in_root(_core_root, true, "items", "core")
	var core_tools: Array = ModDataEditor.list_entries_in_root(_core_root, true, "tools", "core")
	var core_recipes: Array = ModDataEditor.list_entries_in_root(_core_root, true, "recipes", "core")
	var core_buildings: Array = ModDataEditor.list_entries_in_root(_core_root, true, "buildings", "core")
	var core_status: Array = ModDataEditor.list_entries_in_root(_core_root, true, "status_attrs", "core")
	var mod_a_items: Array = ModDataEditor.list_entries_in_root(_mod_a_root, false, "items", "mod.a")
	var mod_a_status: Array = ModDataEditor.list_entries_in_root(_mod_a_root, false, "status_attrs", "mod.a")
	var mod_b_items: Array = ModDataEditor.list_entries_in_root(_mod_b_root, false, "items", "mod.b")
	_check("5 categories listed independently", core_items.size() == 1 and core_tools.size() == 1 and core_recipes.size() == 1
		and core_buildings.size() == 1 and core_status.size() == 2, "%d/%d/%d/%d/%d" % [core_items.size(), core_tools.size(), core_recipes.size(), core_buildings.size(), core_status.size()])
	_check("mod sources independent", mod_a_items.size() == 1 and str(mod_a_items[0].get("id", "")) == "item.a_item"
		and mod_a_status.size() == 2 and mod_b_items.size() == 1 and str(mod_b_items[0].get("id", "")) == "item.b_item", "")
	# ---- 后端：保存只改目标来源 + 数组下标保留 + 备份 ----
	var core_entry: Dictionary = core_items[0]
	var edited: Dictionary = (core_entry.data as Dictionary).duplicate(true)
	edited["name"] = "改名木材"
	edited["max_stack"] = 12
	var save_res: Dictionary = ModDataEditor.save_entry(core_entry, edited)
	var core_file: Dictionary = _read_json(_core_root + "data/items/wood.json")
	var mod_a_file: Dictionary = _read_json(_mod_a_root + "data/items/a_item.json")
	var mod_b_file: Dictionary = _read_json(_mod_b_root + "data/items/b_item.json")
	_check("save core item writes only core file", bool(save_res.get("ok", false)) and str(core_file.get("name", "")) == "改名木材"
		and int(core_file.get("max_stack", 0)) == 12 and str(mod_a_file.get("name", "")) == "A物品"
		and str(mod_b_file.get("name", "")) == "B物品", str(save_res))
	_check("save creates backup", FileAccess.file_exists(_core_root + "data/items/wood.json.bak"), "")
	var status_entry: Dictionary = mod_a_status[1]
	var edited_status: Dictionary = (status_entry.data as Dictionary).duplicate(true)
	edited_status["default_value"] = 7
	var res_status: Dictionary = ModDataEditor.save_entry(status_entry, edited_status)
	var arr_after: Array = _read_json(_mod_a_root + "data/status_attrs/status_attrs.json")
	_check("array file edit preserves sibling entries", bool(res_status.get("ok", false)) and arr_after.size() == 2
		and int((arr_after[0] as Dictionary).get("default_value", -1)) == 1
		and int((arr_after[1] as Dictionary).get("default_value", -1)) == 7, str(res_status))
	# ---- 校验 ----
	_check("validation rejects empty id and bad recipe", ModDataEditor.validate_entry("items", {"id": "", "name": "x"}).has("id_empty")
		and ModDataEditor.validate_entry("recipes", {"id": "recipe.x", "name": "x", "result": {}}).has("recipe_result_invalid")
		and ModDataEditor.validate_entry("recipes", {"id": "recipe.x", "name": "x", "result": {"id": "item.a", "count": 1}, "materials": []}).is_empty(), "")

	# ---- UI：独立编辑 MOD A，不影响其他来源 ----
	var editor: ModEditorUI3D = ModEditorUI3D.new()
	editor.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(editor)
	editor.root_override = {"core": _core_root, "mod.a": _mod_a_root, "mod.b": _mod_b_root}
	await get_tree().process_frame
	editor.open_source("mod.a")
	await get_tree().process_frame
	_check("editor opens source with 5 category tabs", editor.visible and editor._tab_buttons.size() == 5, str(editor._tab_buttons.keys()))
	_check("editor entry list loaded", editor._filtered.size() == 1 and str(editor._working.get("id", "")) == "item.a_item", str(editor._working.get("id", "")))
	_check("editor preview tooltip built", editor._preview_tip.text.contains("A物品"), editor._preview_tip.text)
	editor._on_text_changed("A物品改名", editor._working, "name")
	_check("editor edits update working + preview + dirty", str(editor._working.get("name", "")) == "A物品改名"
		and editor._preview_tip.text.contains("A物品改名") and editor._dirty, editor._preview_tip.text)
	editor._on_save_pressed()
	var a_after: Dictionary = _read_json(_mod_a_root + "data/items/a_item.json")
	var b_after: Dictionary = _read_json(_mod_b_root + "data/items/b_item.json")
	_check("editor saves only target mod source", str(a_after.get("name", "")) == "A物品改名" and str(b_after.get("name", "")) == "B物品", str(a_after.get("name", "")))
	# 切换分类到系统属性（数组文件）并编辑
	editor._on_tab_pressed("status_attrs")
	await get_tree().process_frame
	_check("editor status_attrs list has array entries", editor._filtered.size() == 2, "count=%d" % editor._filtered.size())
	editor._entry_list.select(1)
	editor._on_entry_selected(1)
	await get_tree().process_frame
	editor._on_number_changed(42.0, editor._working, "default_value", true)
	editor._on_save_pressed()
	var mod_status_after: Array = _read_json(_mod_a_root + "data/status_attrs/status_attrs.json")
	_check("editor saves status_attrs array entry", int((mod_status_after[0] as Dictionary).get("default_value", -1)) == 1
		and int((mod_status_after[1] as Dictionary).get("default_value", -1)) == 42, str(mod_status_after))
	# 重新打开 core：独立
	editor.open_source("core")
	await get_tree().process_frame
	_check("editor core source independent from mods", editor._filtered.size() == 1 and str(editor._working.get("id", "")) == "item.test_wood"
		and str(editor._working.get("name", "")) == "改名木材", str(editor._working.get("name", "")))
	editor._on_text_changed("核心木材改名", editor._working, "name")
	editor._on_save_pressed()
	var core_after: Dictionary = _read_json(_core_root + "data/items/wood.json")
	var a_after2: Dictionary = _read_json(_mod_a_root + "data/items/a_item.json")
	_check("editor core save does not touch mods", str(core_after.get("name", "")) == "核心木材改名" and str(a_after2.get("name", "")) == "A物品改名", "")
	# 配方/建筑/工具分类可打开且预览正常
	for cat in ["tools", "recipes", "buildings"]:
		editor._on_tab_pressed(cat)
		await get_tree().process_frame
		_check("editor category %s loads entry and preview" % cat, editor._filtered.size() == 1
			and not editor._preview_tip.text.is_empty(), str(editor._filtered.size()))

	# ---- ModsPanel 接入：core 与每个 MOD 独立编辑入口 ----
	var panel: ModsPanel = ModsPanel.new()
	panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(panel)
	await get_tree().process_frame
	panel._mod_editor.root_override = {"core": _core_root, "mod.a": _mod_a_root, "mod.b": _mod_b_root}
	panel._open_editor("mod.b")
	await get_tree().process_frame
	_check("ModsPanel opens editor for specific mod", panel._mod_editor.visible and panel._mod_editor._source_id == "mod.b"
		and panel._mod_editor._filtered.size() == 1 and str(panel._mod_editor._working.get("id", "")) == "item.b_item", str(panel._mod_editor._working.get("id", "")))
	panel._mod_editor._on_close_pressed()
	_check("editor close returns to mods panel", not panel._mod_editor.visible, "")

	# ---- 真实数据只读打开（不保存）----
	editor.root_override = {}
	editor.open_source("core")
	await get_tree().process_frame
	var real_core_ok: bool = editor._filtered.size() > 0 and not editor._preview_tip.text.is_empty()
	editor._on_tab_pressed("status_attrs")
	await get_tree().process_frame
	var real_status_ok: bool = editor._filtered.size() > 0 and editor._status_box.visible
	editor.open_source("ashsoil.ability")
	await get_tree().process_frame
	var real_mod_ok: bool = editor._filtered.size() > 0 and str(editor._working.get("id", "")) != ""
	_check("editor opens real core 5 categories and real mod independently",
		real_core_ok and real_status_ok and real_mod_ok,
		"core=%s status=%s mod=%s" % [str(real_core_ok), str(real_status_ok), str(real_mod_ok)])

	editor.queue_free()
	panel.queue_free()
	_cleanup_fixture()
	print("RESULT mod_editor fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)
