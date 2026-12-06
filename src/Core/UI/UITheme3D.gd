extends RefCounted
class_name UITheme3D
## V4.0 UI 资源体系（程序化绘制，不依赖任何像素贴图）
##
## 灰烬低多边形风格：深灰底 + 哑光青铜描边；格子为正方形，选中/悬停用亮金描边。
## 所有尺寸与配色集中在此，背包 / 快捷栏 / 天赋等面板共用，保证视觉统一。

## 配色
const BG_DARK: Color = Color(0.065, 0.07, 0.085, 0.97)		# 面板底
const SLOT_BG: Color = Color(0.105, 0.11, 0.135, 1.0)		# 格子底
const SLOT_HOVER: Color = Color(0.16, 0.17, 0.20, 1.0)		# 格子悬停
const SLOT_PRESSED: Color = Color(0.20, 0.21, 0.24, 1.0)	# 格子按下
const BORDER_DIM: Color = Color(0.30, 0.27, 0.21, 1.0)		# 暗描边
const BORDER: Color = Color(0.46, 0.39, 0.27, 1.0)			# 常规描边
const BORDER_SELECTED: Color = Color(0.95, 0.78, 0.38, 1.0)	# 选中亮金
const TEXT: Color = Color(0.90, 0.89, 0.84, 1.0)
const TEXT_DIM: Color = Color(0.66, 0.66, 0.63, 1.0)

## 统一格子尺寸（背包 10 列与快捷栏 10 格严格对齐）
const CELL_SIZE: float = 64.0
const CELL_GAP: float = 4.0


static func panel_style() -> StyleBoxFlat:
	## 面板：深灰底 + 青铜细边 + 圆角 + 投影
	var s: StyleBoxFlat = StyleBoxFlat.new()
	s.bg_color = BG_DARK
	s.border_color = BORDER
	s.set_border_width_all(2)
	s.set_corner_radius_all(10)
	s.content_margin_left = 16.0
	s.content_margin_right = 16.0
	s.content_margin_top = 14.0
	s.content_margin_bottom = 14.0
	s.shadow_color = Color(0, 0, 0, 0.45)
	s.shadow_size = 8
	return s


static func hotbar_bar_style() -> StyleBoxFlat:
	## 快捷栏底条：比格子更暗的半透明托底
	var s: StyleBoxFlat = StyleBoxFlat.new()
	s.bg_color = Color(0.045, 0.048, 0.06, 0.86)
	s.border_color = BORDER_DIM
	s.set_border_width_all(1)
	s.set_corner_radius_all(8)
	s.content_margin_left = 6.0
	s.content_margin_right = 6.0
	s.content_margin_top = 6.0
	s.content_margin_bottom = 6.0
	return s


static func slot_style(selected: bool = false, hover: bool = false, pressed: bool = false) -> StyleBoxFlat:
	## 格子：正方形内用圆角矩形；选中亮金描边，悬停稍亮
	var s: StyleBoxFlat = StyleBoxFlat.new()
	s.bg_color = SLOT_PRESSED if pressed else (SLOT_HOVER if hover else SLOT_BG)
	if selected:
		s.border_color = BORDER_SELECTED
		s.set_border_width_all(2)
	else:
		s.border_color = BORDER if hover else BORDER_DIM
		s.set_border_width_all(1 if not hover else 2)
	s.set_corner_radius_all(4)
	s.content_margin_left = 0.0
	s.content_margin_right = 0.0
	s.content_margin_top = 0.0
	s.content_margin_bottom = 0.0
	if selected:
		s.shadow_color = Color(0.95, 0.78, 0.38, 0.28)
		s.shadow_size = 4
	return s


static func button_style(hover: bool = false) -> StyleBoxFlat:
	## 普通按钮（分页 / 整理 / 关闭）：扁平方块 + 青铜边
	var s: StyleBoxFlat = StyleBoxFlat.new()
	s.bg_color = SLOT_HOVER if hover else Color(0.12, 0.125, 0.15, 1.0)
	s.border_color = BORDER if hover else BORDER_DIM
	s.set_border_width_all(1)
	s.set_corner_radius_all(4)
	s.content_margin_left = 10.0
	s.content_margin_right = 10.0
	s.content_margin_top = 4.0
	s.content_margin_bottom = 4.0
	return s


static func apply_slot(btn: Button, selected: bool = false) -> void:
	## 给格子按钮套用完整四态样式（悬停/按下由 Godot 自动切换）
	btn.add_theme_stylebox_override("normal", slot_style(selected, false, false))
	btn.add_theme_stylebox_override("hover", slot_style(selected, true, false))
	btn.add_theme_stylebox_override("pressed", slot_style(selected, false, true))
	btn.add_theme_stylebox_override("disabled", slot_style(selected, false, false))
	var empty: StyleBoxEmpty = StyleBoxEmpty.new()
	btn.add_theme_stylebox_override("focus", empty)
	btn.add_theme_color_override("font_color", TEXT)


static func apply_button(btn: Button) -> void:
	## 给普通按钮套用统一样式
	btn.add_theme_stylebox_override("normal", button_style(false))
	btn.add_theme_stylebox_override("hover", button_style(true))
	btn.add_theme_stylebox_override("pressed", button_style(true))
	btn.add_theme_color_override("font_color", TEXT)
	btn.add_theme_color_override("font_hover_color", Color.WHITE)
	btn.add_theme_color_override("font_pressed_color", BORDER_SELECTED)
