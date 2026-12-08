extends Node
## 按键重绑定管理器（策划 §10.4 控制自定义）
## 默认键位来自 project.godot 的 [input] InputMap，玩家自定义覆盖保存到 user://settings.json 的 controls 段
## 覆盖格式：{ "controls": { "move_up": [ { "type": "key", "code": 87 } ] } }
##   - 覆盖项为"该动作的完整事件列表"，因此冲突清理（从其它动作移除同键）也能持久化
##   - 未出现在 controls 段中的动作保持 project.godot 默认键位

signal binding_changed(action: String, description: String)
signal bindings_reset

const SETTINGS_PATH := "user://settings.json"
const SECTION := "controls"

## 可重绑定动作分组（UI 展示顺序与名称）
## name 为中文回退名，name_key 为翻译键（界面优先取翻译）
const ACTION_GROUPS: Array = [
	{"name": "移动", "name_key": "controls.group.movement", "actions": ["move_up", "move_down", "move_left", "move_right", "jump"]},
	{"name": "战斗与交互", "name_key": "controls.group.combat", "actions": ["attack", "interact", "interact_key", "drop", "delete"]},
	{"name": "界面", "name_key": "controls.group.interface", "actions": ["inventory", "craft", "map", "pause", "toggle_edit", "toggle_view", "reset_view", "toggle_talents", "toggle_character"]},
	{"name": "系统", "name_key": "controls.group.system", "actions": ["quicksave", "quickload", "time_speed_toggle"]},
	{"name": "快捷栏", "name_key": "controls.group.hotbar", "actions": [
		"hotbar_0", "hotbar_1", "hotbar_2", "hotbar_3", "hotbar_4",
		"hotbar_5", "hotbar_6", "hotbar_7", "hotbar_8", "hotbar_9",
		"hotbar_prev", "hotbar_next",
	]},
]

## 动作显示名
const ACTION_LABELS: Dictionary = {
	"move_up": "向前移动",
	"move_down": "向后移动",
	"move_left": "向左移动",
	"move_right": "向右移动",
	"jump": "跳跃",
	"attack": "攻击 / 采集",
	"interact": "交互",
	"interact_key": "交互（键盘）",
	"drop": "丢弃物品",
	"delete": "删除物品",
	"inventory": "背包",
	"craft": "制作",
	"map": "地图",
	"pause": "暂停菜单",
	"toggle_edit": "地形编辑",
	"toggle_view": "切换视角",
	"reset_view": "视角复位",
	"toggle_talents": "天赋面板",
	"toggle_character": "角色面板",
	"quicksave": "快速存档",
	"quickload": "快速读档",
	"time_speed_toggle": "时间流速切换",
	"hotbar_0": "快捷栏 1",
	"hotbar_1": "快捷栏 2",
	"hotbar_2": "快捷栏 3",
	"hotbar_3": "快捷栏 4",
	"hotbar_4": "快捷栏 5",
	"hotbar_5": "快捷栏 6",
	"hotbar_6": "快捷栏 7",
	"hotbar_7": "快捷栏 8",
	"hotbar_8": "快捷栏 9",
	"hotbar_9": "快捷栏 10",
	"hotbar_prev": "上一格快捷栏",
	"hotbar_next": "下一格快捷栏",
}

## 默认键位快照：{ action: [spec...] }（_ready 时从 InputMap 捕获，reset 用）
var _defaults: Dictionary = {}


# ============================================================
# Lifecycle
# ============================================================
func _ready() -> void:
	_capture_defaults()
	apply_saved_bindings()


func _capture_defaults() -> void:
	_defaults.clear()
	for action in get_all_actions():
		_defaults[action] = _events_to_specs(InputMap.action_get_events(action))


# ============================================================
# Public API - 查询
# ============================================================
func get_all_actions() -> Array:
	var result: Array = []
	for group in ACTION_GROUPS:
		for action in group.get("actions", []):
			result.append(String(action))
	return result

func get_binding_text(action: String) -> String:
	## 当前绑定显示文本（取首个事件；未绑定返回"未绑定"）
	var events: Array = InputMap.action_get_events(action)
	if events.is_empty():
		return I18nManager.t("ui.controls.unbound")
	return _spec_text(_event_to_spec(events[0]))

func get_action_label(action: String) -> String:
	## 动作显示名（翻译键优先，缺失时回退中文表/动作 ID）
	var key: String = "controls.action.%s" % action
	var text: String = I18nManager.t(key)
	if text != key:
		return text
	return String(ACTION_LABELS.get(action, action))

func get_group_label(group: Dictionary) -> String:
	## 分组显示名（翻译键优先，缺失时回退中文名）
	var key: String = String(group.get("name_key", ""))
	if not key.is_empty():
		var text: String = I18nManager.t(key)
		if text != key:
			return text
	return String(group.get("name", ""))

func has_override(action: String) -> bool:
	## 该动作是否存在玩家自定义覆盖
	var controls: Dictionary = _read_controls()
	return controls.has(action)


# ============================================================
# Public API - 重绑定 / 重置
# ============================================================
func rebind(action: String, event: InputEvent) -> bool:
	## 将动作重绑定为单个事件；自动从其它动作移除同键冲突并持久化
	if not (action in get_all_actions()):
		return false
	var spec: Dictionary = _event_to_spec(event)
	if spec.is_empty():
		return false
	# Esc 保留给暂停/关闭面板，不作为可绑定键
	if String(spec.get("type", "")) == "key" and int(spec.get("code", 0)) == KEY_ESCAPE:
		return false

	_set_action_events(action, [spec])
	var overrides: Dictionary = {}
	overrides[action] = [spec]
	# 冲突清理：同键从其它动作移除，并把结果写为覆盖，保证重启后仍不冲突
	for other in get_all_actions():
		if other == action:
			continue
		var kept: Array = []
		var changed: bool = false
		for other_spec in _events_to_specs(InputMap.action_get_events(other)):
			if _specs_equal(other_spec, spec):
				changed = true
			else:
				kept.append(other_spec)
		if changed:
			_set_action_events(other, kept)
			overrides[other] = kept
	_update_controls(overrides)
	binding_changed.emit(action, get_binding_text(action))
	return true

func reset_action(action: String) -> void:
	## 恢复单个动作为 project.godot 默认键位
	if not _defaults.has(action):
		return
	_set_action_events(action, _defaults[action])
	var controls: Dictionary = _read_controls()
	controls.erase(action)
	_write_controls(controls)
	binding_changed.emit(action, get_binding_text(action))

func reset_all() -> void:
	## 恢复全部默认键位并清除 controls 段（默认值来自 _ready 时的快照）
	for action in _defaults:
		_set_action_events(action, _defaults[action])
	_erase_controls_section()
	bindings_reset.emit()


# ============================================================
# Public API - 持久化
# ============================================================
func apply_saved_bindings() -> void:
	## 应用 user://settings.json 中的 controls 覆盖（启动时调用）
	var controls: Dictionary = _read_controls()
	for action in controls:
		if action not in get_all_actions():
			continue
		var specs = controls[action]
		if specs is Array:
			_set_action_events(action, specs)


# ============================================================
# Internal - InputMap 读写
# ============================================================
func _set_action_events(action: String, specs: Array) -> void:
	if not InputMap.has_action(action):
		return
	InputMap.action_erase_events(action)
	for spec in specs:
		if not (spec is Dictionary):
			continue
		var event: InputEvent = _spec_to_event(spec)
		if event != null:
			InputMap.action_add_event(action, event)

func _events_to_specs(events: Array) -> Array:
	var specs: Array = []
	for event in events:
		var spec: Dictionary = _event_to_spec(event)
		if not spec.is_empty():
			specs.append(spec)
	return specs

func _event_to_spec(event: InputEvent) -> Dictionary:
	if event is InputEventKey:
		var key := event as InputEventKey
		var code: int = int(key.physical_keycode) if key.physical_keycode != 0 else int(key.keycode)
		if code == 0:
			return {}
		return {"type": "key", "code": code}
	if event is InputEventMouseButton:
		return {"type": "mouse", "button": int((event as InputEventMouseButton).button_index)}
	return {}

func _spec_to_event(spec: Dictionary) -> InputEvent:
	match String(spec.get("type", "")):
		"key":
			var key_event := InputEventKey.new()
			key_event.physical_keycode = int(spec.get("code", 0))
			return key_event
		"mouse":
			var mouse_event := InputEventMouseButton.new()
			mouse_event.button_index = int(spec.get("button", 1))
			return mouse_event
	return null

func _specs_equal(a: Dictionary, b: Dictionary) -> bool:
	var type_a: String = String(a.get("type", ""))
	if type_a != String(b.get("type", "")):
		return false
	if type_a == "key":
		return int(a.get("code", -1)) == int(b.get("code", -1))
	if type_a == "mouse":
		return int(a.get("button", -1)) == int(b.get("button", -1))
	return false

func _spec_text(spec: Dictionary) -> String:
	if spec.is_empty():
		return I18nManager.t("ui.controls.unbound")
	match String(spec.get("type", "")):
		"key":
			var code: int = int(spec.get("code", 0))
			var text: String = OS.get_keycode_string(code)
			return text if not text.is_empty() else I18nManager.t("ui.controls.key_n", {"code": code})
		"mouse":
			match int(spec.get("button", 0)):
				MOUSE_BUTTON_LEFT: return I18nManager.t("ui.controls.mouse_left")
				MOUSE_BUTTON_RIGHT: return I18nManager.t("ui.controls.mouse_right")
				MOUSE_BUTTON_MIDDLE: return I18nManager.t("ui.controls.mouse_middle")
				MOUSE_BUTTON_WHEEL_UP: return I18nManager.t("ui.controls.wheel_up")
				MOUSE_BUTTON_WHEEL_DOWN: return I18nManager.t("ui.controls.wheel_down")
				_: return I18nManager.t("ui.controls.mouse_n", {"button": int(spec.get("button", 0))})
	return I18nManager.t("ui.controls.unbound")


# ============================================================
# Internal - settings.json 读写（与 AudioManager/SettingsPanel 共用文件）
# ============================================================
func _read_controls() -> Dictionary:
	var settings: Dictionary = _read_settings()
	var controls = settings.get(SECTION, {})
	return controls if controls is Dictionary else {}

func _update_controls(updates: Dictionary) -> void:
	var controls: Dictionary = _read_controls()
	for action in updates:
		controls[action] = (updates[action] as Array).duplicate(true)
	var settings: Dictionary = _read_settings()
	settings[SECTION] = controls
	_write_settings(settings)

func _write_controls(controls: Dictionary) -> void:
	var settings: Dictionary = _read_settings()
	if controls.is_empty():
		settings.erase(SECTION)
	else:
		settings[SECTION] = controls
	_write_settings(settings)

func _erase_controls_section() -> void:
	var settings: Dictionary = _read_settings()
	settings.erase(SECTION)
	_write_settings(settings)

func _read_settings() -> Dictionary:
	if not FileAccess.file_exists(SETTINGS_PATH):
		return {}
	var file := FileAccess.open(SETTINGS_PATH, FileAccess.READ)
	if file == null:
		return {}
	var text: String = file.get_as_text()
	file.close()
	var parsed = JSON.parse_string(text)
	return parsed if parsed is Dictionary else {}

func _write_settings(settings: Dictionary) -> void:
	var file := FileAccess.open(SETTINGS_PATH, FileAccess.WRITE)
	if file == null:
		push_warning("ControlsManager: 无法写入 %s" % SETTINGS_PATH)
		return
	file.store_string(JSON.stringify(settings, "\t"))
	file.close()
