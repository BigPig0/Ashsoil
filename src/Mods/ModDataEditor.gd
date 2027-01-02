extends RefCounted
class_name ModDataEditor
## MOD 数据编辑器后端：按来源（core / 各 MOD 独立目录）读取、校验、保存 5 类可编辑配置
## 只读写各自来源的原始 JSON 文件，互不混合；保存前生成 .bak 备份

const CATEGORIES: Array[String] = ["items", "tools", "recipes", "buildings", "status_attrs"]
const CATEGORY_LABELS := {
	"items": "ui.mod_editor.cat.items",
	"tools": "ui.mod_editor.cat.tools",
	"recipes": "ui.mod_editor.cat.recipes",
	"buildings": "ui.mod_editor.cat.buildings",
	"status_attrs": "ui.mod_editor.cat.status_attrs",
}


static func resolve_source_root(source_id: String, override_root: String = "") -> String:
	## 来源根目录（带末尾 /）；测试可传 override_root
	var root: String = override_root
	if root.is_empty():
		if source_id == "core":
			root = PathResolver.get_core_root()
		else:
			root = PathResolver.resolve_mod(source_id, "")
			if root.is_empty():
				var info = ModManager.get_mod_info(source_id)
				if info != null:
					root = str(info.path)
	root = root.replace("\\", "/")
	if not root.ends_with("/"):
		root += "/"
	return root


static func list_entries_for_source(source_id: String, category: String, override_root: String = "") -> Array:
	## 列出指定来源指定分类下全部可编辑条目（数组文件逐项展开，文件原地独立编辑）
	var root: String = resolve_source_root(source_id, override_root)
	return list_entries_in_root(root, source_id == "core", category, source_id)


static func list_entries_in_root(root: String, is_core: bool, category: String, source_id: String = "") -> Array:
	var out: Array = []
	if not CATEGORIES.has(category):
		return out
	var target: String = _category_target(root, is_core, category)
	if target.is_empty():
		return out
	var files: Array[String] = []
	if FileAccess.file_exists(target):
		files.append(target)
	elif DirAccess.dir_exists_absolute(target):
		var dir := DirAccess.open(target)
		if dir != null:
			dir.list_dir_begin()
			var fn: String = dir.get_next()
			while fn != "":
				if not dir.current_is_dir() and fn.ends_with(".json"):
					files.append(target + fn)
				fn = dir.get_next()
			dir.list_dir_end()
	files.sort()
	for f in files:
		var parsed = _read_json(f)
		if parsed is Dictionary:
			var d: Dictionary = parsed
			if not _is_entry_dict(d):
				continue
			out.append(_make_entry(source_id, category, f, -1, d))
		elif parsed is Array:
			var arr: Array = parsed
			for i in arr.size():
				if arr[i] is Dictionary and _is_entry_dict(arr[i] as Dictionary):
					out.append(_make_entry(source_id, category, f, i, arr[i] as Dictionary))
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ka: String = str(a.get("display_name", "")) + "|" + str(a.get("id", ""))
		var kb: String = str(b.get("display_name", "")) + "|" + str(b.get("id", ""))
		return ka < kb
	)
	return out


static func _make_entry(source_id: String, category: String, file_path: String, array_index: int, data: Dictionary) -> Dictionary:
	var id: String = str(data.get("id", ""))
	if id == "" and data.has("override"):
		id = str(data.get("override", ""))
	var display_name: String = I18nManager.data_display_name(data, id)
	return {
		"source": source_id,
		"category": category,
		"id": id,
		"display_name": display_name,
		"file_path": file_path,
		"array_index": array_index,
		"data": data.duplicate(true),
	}


static func _is_entry_dict(d: Dictionary) -> bool:
	return d.has("id") or d.has("override") or d.has("skills")


static func _category_target(root: String, is_core: bool, category: String) -> String:
	## core 配置类（如 status_attrs）位于 data/cores/<category>.json；内容类在 data/<category>/
	if is_core:
		var cfg: Dictionary = _read_json(root + "core.json") if FileAccess.file_exists(root + "core.json") else {}
		var cfg_cats: Array = []
		var cfg_dir: String = "cores"
		if cfg.get("config", null) is Dictionary:
			var c: Dictionary = cfg["config"]
			cfg_dir = str(c.get("dir", "cores"))
			var cats_v = c.get("categories", [])
			if cats_v is Array:
				cfg_cats = cats_v
		if cfg_cats.has(category):
			var cfg_file: String = root + "data/" + cfg_dir + "/" + category + ".json"
			if FileAccess.file_exists(cfg_file):
				return cfg_file
		var dir_path: String = root + "data/" + category + "/"
		if DirAccess.dir_exists_absolute(dir_path):
			return dir_path
	var data_dir: String = root + "data/" + category + "/"
	if DirAccess.dir_exists_absolute(data_dir):
		return data_dir
	var legacy_dir: String = root + category + "/"
	if DirAccess.dir_exists_absolute(legacy_dir):
		return legacy_dir
	return ""


static func read_entry_data(entry: Dictionary) -> Dictionary:
	## 从磁盘重新读取某条目当前内容（重载按钮用）
	var path: String = str(entry.get("file_path", ""))
	var parsed = _read_json(path)
	var idx: int = int(entry.get("array_index", -1))
	if parsed is Array and idx >= 0 and idx < (parsed as Array).size() and (parsed as Array)[idx] is Dictionary:
		return ((parsed as Array)[idx] as Dictionary).duplicate(true)
	if parsed is Dictionary and (parsed as Dictionary).get("id", null) != null:
		return (parsed as Dictionary).duplicate(true)
	return {}


static func validate_entry(category: String, data: Dictionary) -> Array[String]:
	## 返回错误码列表（UI 映射 I18n）；空数组=通过
	var errors: Array[String] = []
	var is_override: bool = data.has("override")
	var id: String = str(data.get("id", "")).strip_edges()
	if id.is_empty():
		errors.append("id_empty")
	if not is_override and str(data.get("name", "")).strip_edges().is_empty():
		errors.append("name_empty")
	if data.has("max_stack"):
		var ms = data.get("max_stack")
		if not (ms is int or ms is float) or int(ms) < 1:
			errors.append("max_stack_invalid")
	if category == "recipes" and not is_override:
		var result_v = data.get("result", null)
		if not (result_v is Dictionary) or str((result_v as Dictionary).get("id", "")).strip_edges().is_empty():
			errors.append("recipe_result_invalid")
		var mats_v = data.get("materials", null)
		if mats_v is Array:
			for m in (mats_v as Array):
				if not (m is Dictionary) or str((m as Dictionary).get("id", "")).strip_edges().is_empty() \
						or int((m as Dictionary).get("count", 0)) < 1:
					errors.append("recipe_materials_invalid")
					break
	if category == "buildings" and data.has("size"):
		var size_v = data.get("size")
		if not (size_v is Array) or (size_v as Array).size() < 2:
			errors.append("building_size_invalid")
	if category == "status_attrs" and data.has("min_value") and data.has("max_value"):
		if float(data.get("min_value", 0.0)) > float(data.get("max_value", 0.0)):
			errors.append("status_range_invalid")
	return errors


static func save_entry(entry: Dictionary, new_data: Dictionary) -> Dictionary:
	## 写回条目所属来源文件（数组文件只替换对应下标）；先写 .bak 备份
	var path: String = str(entry.get("file_path", ""))
	if path.is_empty():
		return {"ok": false, "error": "no_path"}
	var idx: int = int(entry.get("array_index", -1))
	var payload: Variant = new_data.duplicate(true)
	if idx >= 0:
		var parsed = _read_json(path)
		if not (parsed is Array) or idx < 0 or idx >= (parsed as Array).size():
			return {"ok": false, "error": "array_mismatch"}
		var arr: Array = parsed
		arr[idx] = payload
		payload = arr
	var text: String = JSON.stringify(payload, "  ", false)
	if text.is_empty():
		return {"ok": false, "error": "serialize_failed"}
	text += "\n"
	if FileAccess.file_exists(path):
		var src := FileAccess.open(path, FileAccess.READ)
		if src != null:
			var backup_text: String = src.get_as_text()
			src.close()
			var bak := FileAccess.open(path + ".bak", FileAccess.WRITE)
			if bak != null:
				bak.store_string(backup_text)
				bak.close()
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return {"ok": false, "error": "write_failed"}
	f.store_string(text)
	f.close()
	return {"ok": true, "path": path}


static func _read_json(path: String):
	if path.is_empty() or not FileAccess.file_exists(path):
		return null
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return null
	var text: String = f.get_as_text()
	f.close()
	var json := JSON.new()
	if json.parse(text) != OK:
		return null
	return json.data
