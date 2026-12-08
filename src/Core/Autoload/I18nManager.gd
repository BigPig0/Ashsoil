extends Node
## 多语言管理系统
## 支持核心和MOD注册翻译文件，键值查找+参数替换+回退链
## 语言持久化到 user://settings.json 的 language 段（与音量/键位/无障碍共用文件，合并写入）

# ============================================================
# Signals
# ============================================================
signal language_changed(language: String)

# ============================================================
# Constants
# ============================================================
const FALLBACK_LANGUAGE := "en_US"
const I18N_DIR := "res://I18n/"
const SETTINGS_PATH := "user://settings.json"
const LANGUAGE_SECTION := "language"
## 语言代码 → 显示名称（界面语言选择用；未收录的语言回退显示代码本身）
const LANGUAGE_NAMES := {
	"zh_CN": "简体中文",
	"en_US": "English",
	"zh_TW": "繁體中文",
	"ja": "日本語",
	"ko": "한국어"
}
## 语言列表排序优先级（未列出的排在后面按字母序）
const LANGUAGE_ORDER := ["zh_CN", "en_US", "zh_TW", "ja", "ko"]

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
	_load_saved_language()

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
	if not _supported_languages.has(FALLBACK_LANGUAGE):
		_supported_languages.append(FALLBACK_LANGUAGE)
	if not _supported_languages.has("zh_CN"):
		_supported_languages.append("zh_CN")

	_sort_supported_languages()

func _sort_supported_languages() -> void:
	## 按 LANGUAGE_ORDER 排序，保证语言下拉框顺序稳定
	var ordered: Array[String] = []
	for lang in LANGUAGE_ORDER:
		if lang in _supported_languages:
			ordered.append(lang)
	var rest: Array[String] = []
	for lang in _supported_languages:
		if not ordered.has(lang):
			rest.append(lang)
	rest.sort()
	ordered.append_array(rest)
	_supported_languages = ordered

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
			_sort_supported_languages()

# ============================================================
# Public API
# ============================================================
func translate(key: String, params: Dictionary = {}) -> String:
	## 获取翻译文本，支持参数替换
	## 例如: translate("ui.damage", {"value": 50}) -> "造成 50 点伤害"
	var text := _get_translation(key)
	if params.is_empty():
		return text
	return text.format(params)

func t(key: String, params: Dictionary = {}) -> String:
	## translate 的简写别名（注意：不能命名为 tr()，会与 Object.tr 原生方法冲突）
	return translate(key, params)

func set_language(lang: String, save: bool = true) -> void:
	## 切换语言；save=true 时写入 user://settings.json
	if lang == current_language:
		return
	if not _supported_languages.has(lang):
		push_warning("I18nManager: 不支持的语言 %s" % lang)
		return
	current_language = lang
	if save:
		_save_language()
	language_changed.emit(lang)
	EventBus.emit("language_changed", {"language": lang})

func get_supported_languages() -> Array[String]:
	return _supported_languages.duplicate()

func get_language_display_name(lang: String) -> String:
	return String(LANGUAGE_NAMES.get(lang, lang))

func get_language_options() -> Array[Dictionary]:
	## 语言下拉框数据：[{ "code": "zh_CN", "name": "简体中文" }, ...]
	var options: Array[Dictionary] = []
	for lang in _supported_languages:
		options.append({"code": lang, "name": get_language_display_name(lang)})
	return options

func get_language_index(lang: String = "") -> int:
	## 返回语言在支持列表中的下标（默认当前语言），未找到返回 0
	var target: String = lang if not lang.is_empty() else current_language
	var idx: int = _supported_languages.find(target)
	return idx if idx >= 0 else 0

func has_key(key: String) -> bool:
	return _translations.has(current_language) and _translations[current_language].has(key)


# ============================================================
# 数据文案（内容名/描述的本地化，§2.15.7）
# ============================================================
func data_display_name(data: Dictionary, fallback_key: String = "") -> String:
	## 数据展示名：优先 name_key 翻译 → MOD 自动内容键 → 数据内联 name → 回退 UI 键
	return data_text(data, "name", fallback_key)

func data_text(data: Dictionary, field: String, fallback_key: String = "") -> String:
	## 通用数据文案读取（name / description 等）
	## 查找顺序：<field>_key 显式翻译 → 自动内容键 mod.<ns>.content.<id>.<field> → 内联字段 → 回退 UI 键
	if data == null or data.is_empty():
		return t(fallback_key) if not fallback_key.is_empty() else ""
	var explicit_key: String = String(data.get(field + "_key", ""))
	if not explicit_key.is_empty() and has_key(explicit_key):
		return _get_translation(explicit_key)
	var auto_key: String = content_key_for(data, field)
	if not auto_key.is_empty() and has_key(auto_key):
		return _get_translation(auto_key)
	var raw: String = String(data.get(field, ""))
	if not raw.is_empty():
		return raw
	return t(fallback_key) if not fallback_key.is_empty() else ""

func content_key_for(data: Dictionary, field: String = "name") -> String:
	## 自动内容键：mod.<命名空间>.content.<逻辑ID>.<字段>
	## 命名空间取字段的实际提供者（含覆盖链）；本体内容暂不自动翻译，返回空串
	var data_id: String = String(data.get("id", ""))
	if data_id.is_empty():
		return ""
	var ns: String = ""
	var parts: PackedStringArray = data_id.split(":", true, 1)
	if parts.size() == 2:
		ns = parts[0]
		data_id = parts[1]
	if ns.is_empty():
		ns = DataRegistry.get_owner_ns(String(data.get("category", "")), data_id, field)
	if ns.is_empty():
		# 数据里的 category 可能是物品子类型（如 material），不是注册表类别；按全类别兜底查找
		ns = DataRegistry.get_owner_ns("", data_id, field)
	if ns.is_empty() or ns == "core":
		return ""
	return "mod.%s.content.%s.%s" % [ns, data_id, field]

# ============================================================
# Persistence
# ============================================================
func _load_saved_language() -> void:
	## 从 user://settings.json 读取上次选择的语言并应用
	var settings: Dictionary = _read_settings()
	var saved: String = str(settings.get(LANGUAGE_SECTION, ""))
	if saved.is_empty() or not _supported_languages.has(saved):
		return
	if saved == current_language:
		return
	current_language = saved
	language_changed.emit(saved)
	EventBus.emit("language_changed", {"language": saved})

func _save_language() -> void:
	## 合并写入：保留 volumes / controls / accessibility / video 等其它段
	var settings: Dictionary = _read_settings()
	settings[LANGUAGE_SECTION] = current_language
	_write_settings(settings)

func _read_settings() -> Dictionary:
	if not FileAccess.file_exists(SETTINGS_PATH):
		return {}
	var file: FileAccess = FileAccess.open(SETTINGS_PATH, FileAccess.READ)
	if file == null:
		return {}
	var text: String = file.get_as_text()
	file.close()
	var parsed: Variant = JSON.parse_string(text)
	return parsed if parsed is Dictionary else {}

func _write_settings(settings: Dictionary) -> void:
	var file: FileAccess = FileAccess.open(SETTINGS_PATH, FileAccess.WRITE)
	if file == null:
		push_warning("I18nManager: 无法写入 %s" % SETTINGS_PATH)
		return
	file.store_string(JSON.stringify(settings, "\t"))
	file.close()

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
