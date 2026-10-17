extends Node
class_name DataLoader
## 数据加载器
## 提供统一的JSON文件加载和验证接口

# ============================================================
# Public API
# ============================================================
static func load_json(path: String):
	## 加载单个JSON文件，返回解析结果
	if not FileAccess.file_exists(path):
		push_error("DataLoader: 文件不存在 %s" % path)
		return null

	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		push_error("DataLoader: 无法打开文件 %s" % path)
		return null

	var text := file.get_as_text()
	file.close()

	var json := JSON.new()
	var error := json.parse(text)
	if error != OK:
		push_error("DataLoader: JSON解析失败 %s (行%d: %s)" % [path, json.get_error_line(), json.get_error_message()])
		return null

	return json.data

static func load_json_dir(dir_path: String) -> Array:
	## 加载目录下所有JSON文件，返回数据数组
	var result: Array = []
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return result

	dir.list_dir_begin()
	var file_name := dir.get_next()
	while file_name != "":
		if not dir.current_is_dir() and file_name.ends_with(".json"):
			var data: Variant = load_json(dir_path + "/" + file_name)
			if data != null:
				if data is Array:
					result.append_array(data)
				else:
					result.append(data)
		file_name = dir.get_next()
	dir.list_dir_end()
	return result

static func save_json(path: String, data) -> bool:
	## 保存数据为JSON文件
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		push_error("DataLoader: 无法写入文件 %s" % path)
		return false

	var json_text := JSON.stringify(data, "\t")
	file.store_string(json_text)
	file.close()
	return true

static func file_exists(path: String) -> bool:
	return FileAccess.file_exists(path)

static func dir_exists(path: String) -> bool:
	return DirAccess.dir_exists_absolute(path)