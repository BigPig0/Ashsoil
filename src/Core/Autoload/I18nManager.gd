extends Node
## 多语言管理系统
## 支持核心和MOD注册翻译文件，键值查找+参数替换+回退链

# ============================================================
# Signals
# ============================================================
signal language_changed(language: String)

# ============================================================
# Constants
# ============================================================
const FALLBACK_LANGUAGE := "en_US"
const I18N_DIR := "res://I18n/"

# ============================================================
# State
# ============================================================
var current_language: String = "zh_CN"
var _translations: Dictionary = {}   # { "zh_CN": { "key": "value" } }
var _supported_languages: Array[String] = []

# ============================================================
# Lifecycle
# ============================================================
func _ready() -> void:
	_load_core_translations()

# ============================================================
# Core Translation Loading
# ============================================================
func _load_core_translations() -> void:
	var dir := DirAccess.open(I18N_DIR)
	if dir == null:
		push_warning("I18nManager: 未找到翻译目录 %s" % I18N_DIR)
		_translations["zh_CN"] = {}
		_translations["en_US"] = {}
		_supported_languages = ["zh_CN", "en_US"]
		return

	dir.list_dir_begin()
	var file_name := dir.get_next()
	while file_name != "":
		if not dir.current_is_dir() and file_name.ends_with(".json"):
			var lang := file_name.trim_suffix(".json")
			var path := I18N_DIR + file_name
			var data := _load_json(path)
			if not data.is_empty():
				_translations[lang] = data
				_supported_languages.append(lang)
		file_name = dir.get_next()
	dir.list_dir_end()

	# 确保回退语言存在
	if not _translations.has(FALLBACK_LANGUAGE):
		_translations[FALLBACK_LANGUAGE] = {}

# ============================================================
# MOD Translation Registration
# ============================================================
func register_mod_translations(mod_id: String, translations: Dictionary) -> void:
	## translations 格式: { "zh_CN": { "key": "value" }, "en_US": {...} }
	for lang in translations:
		if not _translations.has(lang):
			_translations[lang] = {}
		var mod_prefix := "mod.%s." % mod_id
		for key in translations[lang]:
			var full_key: String = mod_prefix + key
			_translations[lang][full_key] = translations[lang][key]
		if lang not in _supported_languages:
			_supported_languages.append(lang)

# ============================================================
# Public API
# ============================================================
func translate(key: String, params: Dictionary = {}) -> String:
	## 获取翻译文本，支持参数替换
	## 例如: tr("ui.damage", {"value": 50}) -> "造成 50 点伤害"
	var text := _get_translation(key)
	if params.is_empty():
		return text
	return text.format(params)

func set_language(lang: String) -> void:
	if lang in _supported_languages:
		current_language = lang
		language_changed.emit(lang)
	else:
		push_warning("I18nManager: 不支持的语言 %s" % lang)

func get_supported_languages() -> Array[String]:
	return _supported_languages.duplicate()

func has_key(key: String) -> bool:
	return _translations.has(current_language) and _translations[current_language].has(key)

# ============================================================
# Internal
# ============================================================
func _get_translation(key: String) -> String:
	# 1. 当前语言
	if _translations.has(current_language) and _translations[current_language].has(key):
		return _translations[current_language][key]
	# 2. 回退语言
	if _translations.has(FALLBACK_LANGUAGE) and _translations[FALLBACK_LANGUAGE].has(key):
		return _translations[FALLBACK_LANGUAGE][key]
	# 3. 返回 key 本身
	return key

func _load_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}
	var text := file.get_as_text()
	file.close()
	var json := JSON.new()
	var error := json.parse(text)
	if error == OK:
		return json.data
	push_warning("I18nManager: JSON解析失败 %s" % path)
	return {}