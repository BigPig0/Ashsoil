extends Node
## I18n 回归：键集合一致性 / 参数替换 / 回退链 / 语言切换 / settings.json 持久化与合并写入
## 另含静态扫描：代码中字面量使用的翻译键必须同时存在于 zh_CN 与 en_US

var _fails: int = 0
var _original_settings: String = ""
var _had_settings: bool = false


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		print("PASS  %s %s" % [name, detail])
	else:
		_fails += 1
		print("FAIL  %s %s" % [name, detail])


func _ready() -> void:
	_had_settings = FileAccess.file_exists(I18nManager.SETTINGS_PATH)
	if _had_settings:
		_original_settings = _read_settings_text()
	EventBus.subscribe("mods_loaded", _on_mods_loaded)


func _on_mods_loaded(_data = null) -> void:
	for i in 3:
		await get_tree().process_frame
	_run_checks()
	print("RESULT i18n fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _run_checks() -> void:
	var zh: Dictionary = _load_json("res://I18n/zh_CN.json")
	var en: Dictionary = _load_json("res://I18n/en_US.json")

	# ① 键集合一致性
	_check("zh/en key count match", zh.size() == en.size(), "zh=%d en=%d" % [zh.size(), en.size()])
	var missing_en: Array = []
	for key in zh:
		if not en.has(key):
			missing_en.append(key)
	var missing_zh: Array = []
	for key in en:
		if not zh.has(key):
			missing_zh.append(key)
	_check("all zh keys exist in en", missing_en.is_empty(), str(missing_en))
	_check("all en keys exist in zh", missing_zh.is_empty(), str(missing_zh))
	_check("no empty translation", _no_empty_values(zh) and _no_empty_values(en))

	# ② 参数替换（zh_CN 为默认测试语言）
	I18nManager.set_language("zh_CN", false)
	_check("param substitution zh", I18nManager.t("game.time.day", {"day": 3}) == "第 3 天",
		I18nManager.t("game.time.day", {"day": 3}))
	I18nManager.set_language("en_US", false)
	_check("param substitution en", I18nManager.t("game.time.day", {"day": 3}) == "Day 3",
		I18nManager.t("game.time.day", {"day": 3}))
	_check("english translation applied", I18nManager.t("ui.main_menu.play") == "Play",
		I18nManager.t("ui.main_menu.play"))

	# ③ 回退链：未知键返回键本身
	var unknown_key: String = "test.missing.key"
	_check("unknown key returns key", I18nManager.t(unknown_key) == unknown_key, I18nManager.t(unknown_key))

	# ④ 语言切换信号
	var fired: Array = []
	var probe: Callable = func(lang: String) -> void: fired.append(lang)
	I18nManager.language_changed.connect(probe)
	I18nManager.set_language("zh_CN", false)
	I18nManager.language_changed.disconnect(probe)
	_check("language_changed emitted", fired == ["zh_CN"], str(fired))

	# ⑤ 持久化 + 合并写入（不得覆盖 volumes/video 等段）
	AudioManager.set_volume(AudioManager.Channel.MASTER, 0.66)
	var settings_before: Dictionary = _read_settings()
	settings_before["video"] = {"fullscreen": false, "vsync": true, "fps": 60}
	_write_settings(settings_before)
	I18nManager.set_language("en_US", true)
	var settings_after: Dictionary = _read_settings()
	_check("language persisted", str(settings_after.get("language", "")) == "en_US",
		str(settings_after.get("language", "")))
	_check("volumes section preserved", settings_after.has("volumes"), str(settings_after.keys()))
	_check("video section preserved", settings_after.has("video"), str(settings_after.keys()))

	# ⑥ 切回 zh_CN 生效
	I18nManager.set_language("zh_CN", true)
	_check("switch back to zh", I18nManager.t("ui.main_menu.play") == "开始游戏",
		I18nManager.t("ui.main_menu.play"))
	_check("zh persisted", str(_read_settings().get("language", "")) == "zh_CN",
		str(_read_settings().get("language", "")))

	# ⑦ 语言选项元数据
	var options: Array[Dictionary] = I18nManager.get_language_options()
	_check("language options non-empty", options.size() >= 2, str(options.size()))
	_check("language display name", I18nManager.get_language_display_name("zh_CN") == "简体中文",
		I18nManager.get_language_display_name("zh_CN"))
	_check("current language index valid", I18nManager.get_language_index() >= 0,
		str(I18nManager.get_language_index()))

	# ⑧ 静态扫描：代码字面量键必须存在于两份 JSON
	var used_keys: Dictionary = _scan_used_keys()
	var missing_literal: Array = []
	for key in used_keys:
		if not zh.has(key) or not en.has(key):
			missing_literal.append(key)
	missing_literal.sort()
	_check("literal keys all translated", missing_literal.is_empty(), str(missing_literal))

	_restore_settings()


func _no_empty_values(dict: Dictionary) -> bool:
	for key in dict:
		if String(dict[key]).strip_edges().is_empty():
			return false
	return true


func _scan_used_keys() -> Dictionary:
	## 扫描 res:// 下所有 .gd，提取 I18nManager.t("...") / I18nManager.translate("...") 字面量键
	var keys: Dictionary = {}
	var regex: RegEx = RegEx.new()
	regex.compile("I18nManager\\.(?:t|translate)\\(\\s*\"([^\"]+)\"")
	var files: Array[String] = []
	_collect_gd_files("res://", files)
	for path in files:
		var file: FileAccess = FileAccess.open(path, FileAccess.READ)
		if file == null:
			continue
		var text: String = file.get_as_text()
		file.close()
		for m in regex.search_all(text):
			var key: String = m.get_string(1)
			# 跳过拼接前缀（如 "damage." + damage_type），其动态键由各自模块负责
			if key.ends_with("."):
				continue
			keys[key] = true
	return keys


func _collect_gd_files(dir_path: String, out_files: Array[String]) -> void:
	var dir: DirAccess = DirAccess.open(dir_path)
	if dir == null:
		return
	dir.list_dir_begin()
	var name: String = dir.get_next()
	while name != "":
		if dir.current_is_dir():
			if not name.begins_with("."):
				_collect_gd_files(dir_path.path_join(name), out_files)
		elif name.ends_with(".gd") and not name.begins_with("_test_"):
			out_files.append(dir_path.path_join(name))
		name = dir.get_next()
	dir.list_dir_end()


func _load_json(path: String) -> Dictionary:
	var file: FileAccess = FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}
	var text: String = file.get_as_text()
	file.close()
	var json: JSON = JSON.new()
	if json.parse(text) != OK:
		return {}
	return json.data


func _read_settings_text() -> String:
	var file: FileAccess = FileAccess.open(I18nManager.SETTINGS_PATH, FileAccess.READ)
	if file == null:
		return ""
	var text: String = file.get_as_text()
	file.close()
	return text


func _read_settings() -> Dictionary:
	var parsed: Variant = JSON.parse_string(_read_settings_text())
	return parsed if parsed is Dictionary else {}


func _write_settings(settings: Dictionary) -> void:
	var file: FileAccess = FileAccess.open(I18nManager.SETTINGS_PATH, FileAccess.WRITE)
	if file == null:
		return
	file.store_string(JSON.stringify(settings, "\t"))
	file.close()


func _restore_settings() -> void:
	## 恢复测试前的 settings.json，避免污染其它回归场景
	I18nManager.set_language("zh_CN", false)
	if _had_settings:
		var file: FileAccess = FileAccess.open(I18nManager.SETTINGS_PATH, FileAccess.WRITE)
		if file != null:
			file.store_string(_original_settings)
			file.close()
	else:
		DirAccess.remove_absolute(I18nManager.SETTINGS_PATH)
