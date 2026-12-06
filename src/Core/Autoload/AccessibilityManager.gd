extends Node
## 无障碍选项（策划 §10.3）
##
## 色盲滤镜（红绿/蓝黄/全色盲）：全屏 CanvasLayer Shader 颜色矩阵覆盖
## 字体大小：ThemeDB 全局默认字号
## 屏幕震动 / 持续按下：读写设置，供游戏侧判定
## 失焦自动暂停：Main3D 在窗口失焦时读取并打开暂停菜单
## 设置持久化：user://settings.json 的 accessibility 段

const SETTINGS_PATH: String = "user://settings.json"
const SHADER_CODE: String = """
shader_type canvas_item;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform int mode = 0;

void fragment() {
	vec4 src = texture(screen_tex, SCREEN_UV);
	vec3 c = src.rgb;
	if (mode == 1) {
		// 红绿色盲（deuteranopia 近似）
		c = vec3(dot(c, vec3(0.625, 0.375, 0.0)),
			dot(c, vec3(0.7, 0.3, 0.0)),
			dot(c, vec3(0.0, 0.3, 0.7)));
	} else if (mode == 2) {
		// 蓝黄色盲（tritanopia 近似）
		c = vec3(dot(c, vec3(0.95, 0.05, 0.0)),
			dot(c, vec3(0.0, 0.433, 0.567)),
			dot(c, vec3(0.0, 0.475, 0.525)));
	} else if (mode == 3) {
		// 全色盲（灰度）
		float g = dot(c, vec3(0.299, 0.587, 0.114));
		c = vec3(g);
	}
	COLOR = vec4(c, src.a);
}
"""

var _colorblind_mode: int = 0
var _font_size: int = 16
var _screenshake: bool = true
var _hold_to_act: bool = true
var _auto_pause: bool = true

var _overlay_layer: CanvasLayer = null
var _overlay_rect: ColorRect = null
var _overlay_mat: ShaderMaterial = null


func _ready() -> void:
	_load_settings()
	_build_overlay()
	_apply_all()


func _build_overlay() -> void:
	_overlay_layer = CanvasLayer.new()
	_overlay_layer.name = "AccessibilityOverlay"
	_overlay_layer.layer = 1000
	add_child(_overlay_layer)
	_overlay_rect = ColorRect.new()
	_overlay_rect.name = "ColorblindFilter"
	_overlay_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overlay_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_overlay_rect.color = Color(1, 1, 1, 1)
	var shader: Shader = Shader.new()
	shader.code = SHADER_CODE
	_overlay_mat = ShaderMaterial.new()
	_overlay_mat.shader = shader
	_overlay_rect.material = _overlay_mat
	_overlay_layer.add_child(_overlay_rect)


func _apply_all() -> void:
	_apply_colorblind()
	_apply_font_size()


func _apply_colorblind() -> void:
	if _overlay_rect == null or _overlay_mat == null:
		return
	_overlay_rect.visible = _colorblind_mode != 0
	_overlay_mat.set_shader_parameter("mode", _colorblind_mode)


func _apply_font_size() -> void:
	ThemeDB.fallback_font_size = _font_size


# ============================================================
# Public API
# ============================================================
func get_colorblind_mode() -> int:
	return _colorblind_mode


func set_colorblind_mode(mode: int) -> void:
	_colorblind_mode = clampi(mode, 0, 3)
	_apply_colorblind()
	_save_settings()


func get_font_size() -> int:
	return _font_size


func set_font_size(size: int) -> void:
	_font_size = clampi(size, 12, 24)
	_apply_font_size()
	_save_settings()


func is_screenshake_enabled() -> bool:
	return _screenshake


func set_screenshake_enabled(enabled: bool) -> void:
	_screenshake = enabled
	_save_settings()


func is_hold_to_act() -> bool:
	return _hold_to_act


func set_hold_to_act(enabled: bool) -> void:
	_hold_to_act = enabled
	_save_settings()


func is_auto_pause() -> bool:
	return _auto_pause


func set_auto_pause(enabled: bool) -> void:
	_auto_pause = enabled
	_save_settings()


# ============================================================
# 持久化
# ============================================================
func _load_settings() -> void:
	var settings: Dictionary = _read_settings()
	var acc_v = settings.get("accessibility", {})
	if not (acc_v is Dictionary):
		return
	var acc: Dictionary = acc_v
	_colorblind_mode = clampi(int(acc.get("colorblind_mode", 0)), 0, 3)
	_font_size = clampi(int(acc.get("font_size", 16)), 12, 24)
	_screenshake = bool(acc.get("screenshake", true))
	_hold_to_act = bool(acc.get("hold_to_act", true))
	_auto_pause = bool(acc.get("auto_pause", true))


func _save_settings() -> void:
	var settings: Dictionary = _read_settings()
	settings["accessibility"] = {
		"colorblind_mode": _colorblind_mode,
		"font_size": _font_size,
		"screenshake": _screenshake,
		"hold_to_act": _hold_to_act,
		"auto_pause": _auto_pause,
	}
	var file: FileAccess = FileAccess.open(SETTINGS_PATH, FileAccess.WRITE)
	if file == null:
		return
	file.store_string(JSON.stringify(settings, "\t"))
	file.close()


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
