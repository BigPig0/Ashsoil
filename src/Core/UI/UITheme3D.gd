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


static func card_style(hover: bool = false) -> StyleBoxFlat:
	## 选择界面角色/世界卡片：大圆角 + 青铜边 + 投影（悬停亮金描边）
	var s: StyleBoxFlat = StyleBoxFlat.new()
	s.bg_color = Color(0.085, 0.09, 0.108, 0.98)
	s.border_color = BORDER_SELECTED if hover else BORDER_DIM
	s.set_border_width_all(2 if hover else 1)
	s.set_corner_radius_all(14)
	s.content_margin_left = 0.0
	s.content_margin_right = 0.0
	s.content_margin_top = 0.0
	s.content_margin_bottom = 0.0
	s.shadow_color = Color(0, 0, 0, 0.5)
	s.shadow_size = 10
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


# ============================================================
# 全局 UI 套件（V4.0 正式版观感：菜单 / HUD / 表单 / 焦点 / 背景）
# ============================================================

## 语义色
const ACCENT: Color = Color(0.95, 0.78, 0.38)			# 主强调金
const ACCENT_DIM: Color = Color(0.55, 0.46, 0.28)		# 暗金
const DANGER: Color = Color(0.85, 0.32, 0.26)			# 危险红
const SUCCESS: Color = Color(0.45, 0.78, 0.42)			# 成功绿
const HP_COLOR: Color = Color(0.82, 0.22, 0.18)
const ENERGY_COLOR: Color = Color(0.32, 0.56, 0.92)

## 字号（1080p 基准；PC 正文 ≥18、界面标题分级）
const FONT_TITLE: int = 64
const FONT_H1: int = 30
const FONT_H2: int = 20
const FONT_BODY: int = 16
const FONT_SMALL: int = 13


static func focus_ring() -> StyleBoxFlat:
	## 键盘焦点环：亮金描边 + 透明填充（与悬停色区分，手柄/键盘可辨识）
	var s: StyleBoxFlat = StyleBoxFlat.new()
	s.bg_color = Color(0, 0, 0, 0)
	s.border_color = BORDER_SELECTED
	s.set_border_width_all(2)
	s.set_corner_radius_all(6)
	s.set_expand_margin_all(2.0)
	s.content_margin_left = 0.0
	s.content_margin_right = 0.0
	s.content_margin_top = 0.0
	s.content_margin_bottom = 0.0
	return s


static func apply_focus_visible(btn: Control) -> void:
	## 给控件挂可见焦点环（焦点环画在 focus stylebox 上）
	btn.add_theme_stylebox_override("focus", focus_ring())


static func label(text: String, size: int = FONT_BODY, color: Color = TEXT) -> Label:
	## 统一文字标签（带轻描边保证任何背景可读）
	var l: Label = Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	if size <= FONT_SMALL:
		l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.6))
		l.add_theme_constant_override("outline_size", 3)
	return l


static func title_label(text: String, size: int = FONT_H1, color: Color = ACCENT) -> Label:
	## 标题文字
	return label(text, size, color)


static func divider(width: float, height: float = 2.0, color: Color = ACCENT_DIM) -> ColorRect:
	## 金色分隔线
	var line: ColorRect = ColorRect.new()
	line.color = color
	line.custom_minimum_size = Vector2(width, height)
	line.size = Vector2(width, height)
	return line


static func _styled_button(min_size: Vector2, normal: StyleBoxFlat, hover: StyleBoxFlat, pressed: StyleBoxFlat,
		font_color: Color, font_size: int) -> Button:
	var btn: Button = Button.new()
	btn.custom_minimum_size = min_size
	btn.add_theme_font_size_override("font_size", font_size)
	btn.add_theme_color_override("font_color", font_color)
	btn.add_theme_color_override("font_hover_color", Color(1.0, 0.96, 0.86))
	btn.add_theme_color_override("font_pressed_color", BORDER_SELECTED)
	btn.add_theme_color_override("font_disabled_color", Color(0.5, 0.5, 0.5))
	btn.add_theme_stylebox_override("normal", normal)
	btn.add_theme_stylebox_override("hover", hover)
	btn.add_theme_stylebox_override("pressed", pressed)
	btn.add_theme_stylebox_override("disabled", normal)
	apply_focus_visible(btn)
	return btn


static func menu_button(text: String, min_size: Vector2 = Vector2(340, 56)) -> Button:
	## 主菜单大按钮：左侧金色竖条 + 悬停亮金
	var mk := func(accent: Color, bg: Color, border: Color, left_bar: bool) -> StyleBoxFlat:
		var s: StyleBoxFlat = StyleBoxFlat.new()
		s.bg_color = bg
		s.border_color = border
		s.set_border_width_all(1)
		if left_bar:
			s.border_width_left = 3
			s.border_color = accent
		s.set_corner_radius_all(6)
		s.content_margin_left = 18.0
		s.content_margin_right = 14.0
		s.content_margin_top = 8.0
		s.content_margin_bottom = 8.0
		return s
	var btn: Button = _styled_button(
		min_size,
		mk.call(ACCENT_DIM, Color(0.09, 0.10, 0.13, 0.92), Color(0.24, 0.22, 0.18, 1.0), true),
		mk.call(ACCENT, Color(0.16, 0.15, 0.14, 0.96), Color(0.42, 0.36, 0.26, 1.0), true),
		mk.call(ACCENT, Color(0.20, 0.18, 0.15, 1.0), Color(0.52, 0.44, 0.30, 1.0), true),
		Color(0.88, 0.86, 0.80), FONT_H2)
	btn.text = text
	btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	return btn


static func primary_button(text: String, min_size: Vector2 = Vector2(200, 46)) -> Button:
	## 主操作按钮（确认/进入）：暗金底 + 亮金字
	var mk := func(bg: Color, border: Color) -> StyleBoxFlat:
		var s: StyleBoxFlat = StyleBoxFlat.new()
		s.bg_color = bg
		s.border_color = border
		s.set_border_width_all(1)
		s.set_corner_radius_all(6)
		s.content_margin_left = 16.0
		s.content_margin_right = 16.0
		s.content_margin_top = 8.0
		s.content_margin_bottom = 8.0
		return s
	var btn: Button = _styled_button(
		min_size,
		mk.call(Color(0.30, 0.24, 0.12, 1.0), ACCENT_DIM),
		mk.call(Color(0.42, 0.33, 0.16, 1.0), ACCENT),
		mk.call(Color(0.24, 0.19, 0.10, 1.0), ACCENT),
		ACCENT, FONT_H2)
	btn.text = text
	return btn


static func ghost_button(text: String, min_size: Vector2 = Vector2(140, 46)) -> Button:
	## 次级按钮（取消/返回）
	var btn: Button = _styled_button(
		min_size,
		button_style(false),
		button_style(true),
		button_style(true),
		Color(0.80, 0.79, 0.74), FONT_BODY)
	btn.text = text
	return btn


static func danger_button(text: String, min_size: Vector2 = Vector2(140, 46)) -> Button:
	## 危险按钮（删除）：红字暗底
	var mk := func(bg: Color, border: Color) -> StyleBoxFlat:
		var s: StyleBoxFlat = StyleBoxFlat.new()
		s.bg_color = bg
		s.border_color = border
		s.set_border_width_all(1)
		s.set_corner_radius_all(6)
		s.content_margin_left = 16.0
		s.content_margin_right = 16.0
		s.content_margin_top = 8.0
		s.content_margin_bottom = 8.0
		return s
	var btn: Button = _styled_button(
		min_size,
		mk.call(Color(0.16, 0.09, 0.09, 1.0), Color(0.45, 0.24, 0.22)),
		mk.call(Color(0.26, 0.12, 0.11, 1.0), DANGER),
		mk.call(Color(0.12, 0.07, 0.07, 1.0), DANGER),
		Color(0.94, 0.62, 0.56), FONT_BODY)
	btn.text = text
	return btn


static func menu_background(with_embers: bool = true) -> Control:
	## 全屏菜单背景：垂直渐变 + 缓升余烬粒子 + 暗角（全部程序化生成）
	var holder: Control = Control.new()
	holder.name = "MenuBackground"
	holder.set_anchors_preset(Control.PRESET_FULL_RECT)
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# 垂直渐变底
	var grad: Gradient = Gradient.new()
	grad.colors = PackedColorArray([Color(0.043, 0.048, 0.066), Color(0.075, 0.062, 0.052), Color(0.028, 0.03, 0.04)])
	grad.offsets = PackedFloat32Array([0.0, 0.55, 1.0])
	var grad_tex: GradientTexture2D = GradientTexture2D.new()
	grad_tex.gradient = grad
	grad_tex.fill_from = Vector2(0.5, 0.0)
	grad_tex.fill_to = Vector2(0.5, 1.0)
	var bg: TextureRect = TextureRect.new()
	bg.texture = grad_tex
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.add_child(bg)
	if with_embers:
		# 余烬粒子（灰烬世界观：缓慢上升的微光尘粒）
		var dot: Gradient = Gradient.new()
		dot.colors = PackedColorArray([Color(1.0, 0.9, 0.7, 1.0), Color(1.0, 0.85, 0.55, 0.0)])
		var dot_tex: GradientTexture2D = GradientTexture2D.new()
		dot_tex.gradient = dot
		dot_tex.fill = GradientTexture2D.FILL_RADIAL
		dot_tex.fill_from = Vector2(0.5, 0.5)
		dot_tex.fill_to = Vector2(0.5, 0.0)
		dot_tex.width = 6
		dot_tex.height = 6
		var embers: CPUParticles2D = CPUParticles2D.new()
		embers.texture = dot_tex
		embers.amount = 42
		embers.lifetime = 9.0
		embers.preprocess = 9.0
		embers.emission_shape = CPUParticles2D.EMISSION_SHAPE_RECTANGLE
		embers.emission_rect_extents = Vector2(1100, 10)
		embers.direction = Vector2(0, -1)
		embers.spread = 12.0
		embers.gravity = Vector2(0, -6)
		embers.initial_velocity_min = 8.0
		embers.initial_velocity_max = 26.0
		embers.scale_amount_min = 0.5
		embers.scale_amount_max = 1.4
		embers.color = Color(1.0, 0.85, 0.6, 0.34)
		embers.position = Vector2(960, 1140)
		holder.add_child(embers)
	# 暗角
	var vg: Gradient = Gradient.new()
	vg.colors = PackedColorArray([Color(0, 0, 0, 0.0), Color(0, 0, 0, 0.42)])
	vg.offsets = PackedFloat32Array([0.55, 1.0])
	var vg_tex: GradientTexture2D = GradientTexture2D.new()
	vg_tex.gradient = vg
	vg_tex.fill = GradientTexture2D.FILL_RADIAL
	vg_tex.fill_from = Vector2(0.5, 0.5)
	vg_tex.fill_to = Vector2(0.5, -0.18)
	var vignette: TextureRect = TextureRect.new()
	vignette.texture = vg_tex
	vignette.set_anchors_preset(Control.PRESET_FULL_RECT)
	vignette.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.add_child(vignette)
	return holder


static func hud_panel_style(alpha: float = 0.62) -> StyleBoxFlat:
	## HUD 信息框：半透明深底 + 细暗边（信息可读但不喧宾夺主）
	var s: StyleBoxFlat = StyleBoxFlat.new()
	s.bg_color = Color(0.05, 0.055, 0.075, alpha)
	s.border_color = Color(0.30, 0.27, 0.21, 0.85)
	s.set_border_width_all(1)
	s.set_corner_radius_all(8)
	s.content_margin_left = 12.0
	s.content_margin_right = 12.0
	s.content_margin_top = 10.0
	s.content_margin_bottom = 10.0
	return s


static func hud_bar(bar_width: float, bar_height: float, fill_color: Color, max_value: float = 100.0) -> ProgressBar:
	## HUD 进度条：深底 + 亮色填充 + 内圆角
	var bar: ProgressBar = ProgressBar.new()
	bar.custom_minimum_size = Vector2(bar_width, bar_height)
	bar.size = Vector2(bar_width, bar_height)
	bar.min_value = 0
	bar.max_value = max_value
	bar.value = max_value
	bar.show_percentage = false
	var bg: StyleBoxFlat = StyleBoxFlat.new()
	bg.bg_color = Color(0.10, 0.10, 0.12, 0.9)
	bg.border_color = Color(0, 0, 0, 0.55)
	bg.set_border_width_all(1)
	bg.set_corner_radius_all(int(bar_height * 0.35))
	bar.add_theme_stylebox_override("background", bg)
	var fill: StyleBoxFlat = StyleBoxFlat.new()
	fill.bg_color = fill_color
	fill.set_corner_radius_all(int(bar_height * 0.35))
	fill.content_margin_left = 2.0
	fill.content_margin_top = 2.0
	fill.content_margin_bottom = 2.0
	fill.content_margin_right = 2.0
	bar.add_theme_stylebox_override("fill", fill)
	return bar


static func buff_icon(short_text: String, color: Color, icon_size: float = 26.0, negative: bool = false, corner_text: String = "") -> PanelContainer:
	## HUD Buff/Debuff 图标（策划 §8.1 左上）：彩色方格 + 居中短标签 + 右下角倒计时/层数 + tooltip；负面状态用暗红底
	var panel: PanelContainer = PanelContainer.new()
	panel.custom_minimum_size = Vector2(icon_size, icon_size)
	panel.size = Vector2(icon_size, icon_size)
	var s: StyleBoxFlat = StyleBoxFlat.new()
	if negative:
		s.bg_color = Color(0.30, 0.06, 0.06, 0.92)
	else:
		s.bg_color = Color(color.r * 0.35, color.g * 0.35, color.b * 0.35, 0.92)
	s.border_color = color
	s.set_border_width_all(2)
	s.set_corner_radius_all(5)
	s.content_margin_left = 0.0
	s.content_margin_right = 0.0
	s.content_margin_top = 0.0
	s.content_margin_bottom = 0.0
	panel.add_theme_stylebox_override("panel", s)
	var text: Label = label(short_text, FONT_SMALL, Color(1.0, 0.97, 0.92))
	text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	text.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(text)
	if not corner_text.is_empty():
		var corner: Label = label(corner_text, 9, Color(0.97, 0.95, 0.90))
		corner.name = "Corner"
		corner.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		corner.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
		corner.mouse_filter = Control.MOUSE_FILTER_IGNORE
		panel.add_child(corner)
	return panel


static func apply_line_edit(edit: LineEdit, min_size: Vector2 = Vector2(260, 34)) -> void:
	## 输入框：深底 + 暗边 + 聚焦亮金
	edit.custom_minimum_size = min_size
	var normal: StyleBoxFlat = StyleBoxFlat.new()
	normal.bg_color = Color(0.10, 0.105, 0.13)
	normal.border_color = BORDER_DIM
	normal.set_border_width_all(1)
	normal.set_corner_radius_all(4)
	normal.content_margin_left = 10.0
	var focus: StyleBoxFlat = StyleBoxFlat.new()
	focus.bg_color = Color(0.13, 0.135, 0.16)
	focus.border_color = BORDER_SELECTED
	focus.set_border_width_all(1)
	focus.set_corner_radius_all(4)
	focus.content_margin_left = 10.0
	edit.add_theme_stylebox_override("normal", normal)
	edit.add_theme_stylebox_override("focus", focus)
	edit.add_theme_color_override("font_color", TEXT)
	edit.add_theme_color_override("caret_color", ACCENT)
	edit.add_theme_color_override("placeholder_color", Color(0.5, 0.5, 0.52))


static func apply_option_button(opt: OptionButton, min_size: Vector2 = Vector2(200, 34)) -> void:
	## 下拉框（与输入框同语言）
	var normal: StyleBoxFlat = StyleBoxFlat.new()
	normal.bg_color = Color(0.10, 0.105, 0.13)
	normal.border_color = BORDER_DIM
	normal.set_border_width_all(1)
	normal.set_corner_radius_all(4)
	normal.content_margin_left = 10.0
	normal.content_margin_right = 26.0
	var hover: StyleBoxFlat = normal.duplicate()
	hover.border_color = BORDER
	hover.bg_color = Color(0.14, 0.145, 0.17)
	opt.custom_minimum_size = min_size
	opt.add_theme_stylebox_override("normal", normal)
	opt.add_theme_stylebox_override("hover", hover)
	opt.add_theme_stylebox_override("pressed", hover)
	opt.add_theme_color_override("font_color", TEXT)
	opt.add_theme_color_override("font_hover_color", Color.WHITE)
	apply_focus_visible(opt)


static func apply_spin_box(spin: SpinBox, min_size: Vector2 = Vector2(200, 34)) -> void:
	apply_line_edit(spin.get_line_edit(), min_size)


static func apply_h_slider(slider: HSlider, min_size: Vector2 = Vector2(220, 26)) -> void:
	## 横向滑块（捏脸身高/体型等有限调整）
	slider.custom_minimum_size = min_size
	slider.size = min_size
	slider.focus_mode = Control.FOCUS_ALL
	slider.add_theme_color_override("grabber_area", ACCENT)
	slider.add_theme_color_override("grabber_area_highlight", ACCENT)


static func style_item_list(list: ItemList) -> void:
	## 列表：深底 + 悬停/选中亮金（与格子语言一致）
	var panel: StyleBoxFlat = StyleBoxFlat.new()
	panel.bg_color = Color(0.075, 0.08, 0.10, 0.92)
	panel.border_color = BORDER_DIM
	panel.set_border_width_all(1)
	panel.set_corner_radius_all(8)
	panel.content_margin_left = 6.0
	panel.content_margin_right = 6.0
	panel.content_margin_top = 6.0
	panel.content_margin_bottom = 6.0
	list.add_theme_stylebox_override("panel", panel)
	var sel: StyleBoxFlat = StyleBoxFlat.new()
	sel.bg_color = Color(0.95, 0.78, 0.38, 0.16)
	sel.border_color = Color(0.95, 0.78, 0.38, 0.55)
	sel.set_border_width_all(1)
	sel.set_corner_radius_all(4)
	list.add_theme_stylebox_override("selected", sel)
	list.add_theme_stylebox_override("selected_focus", sel)
	var hover: StyleBoxFlat = StyleBoxFlat.new()
	hover.bg_color = Color(1, 1, 1, 0.05)
	hover.set_corner_radius_all(4)
	list.add_theme_stylebox_override("hovered", hover)
	list.add_theme_stylebox_override("cursor", StyleBoxEmpty.new())
	list.add_theme_color_override("font_color", TEXT)
	list.add_theme_color_override("font_hovered_color", Color.WHITE)
	list.add_theme_color_override("font_selected_color", Color(1.0, 0.94, 0.78))
	list.add_theme_color_override("guide_color", Color(1, 1, 1, 0.04))


static func form_row(label_text: String, field: Control, label_width: float = 96.0) -> HBoxContainer:
	## 表单行：左标签 + 右控件（标签右对齐，间距统一）
	var row: HBoxContainer = HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	var l: Label = label(label_text, FONT_BODY, TEXT_DIM)
	l.custom_minimum_size = Vector2(label_width, 0)
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(l)
	row.add_child(field)
	return row


static func apply_safe_area(margin: MarginContainer, base: int = 20) -> void:
	## 安全区留白（桌面取固定边距；移动端由系统安全区额外内缩）
	var left: int = base
	var top: int = base
	var right: int = base
	var bottom: int = base
	if OS.has_feature("mobile"):
		var safe: Rect2 = DisplayServer.get_display_safe_area()
		var win: Rect2 = Rect2(Vector2(DisplayServer.window_get_position()), Vector2(DisplayServer.window_get_size()))
		var inner: Rect2 = safe.intersection(win)
		if inner.size.x > 0 and win.size.x > 0:
			left = maxi(left, int(inner.position.x - win.position.x))
			top = maxi(top, int(inner.position.y - win.position.y))
			right = maxi(right, int(win.end.x - inner.end.x))
			bottom = maxi(bottom, int(win.end.y - inner.end.y))
	margin.add_theme_constant_override("margin_left", left)
	margin.add_theme_constant_override("margin_top", top)
	margin.add_theme_constant_override("margin_right", right)
	margin.add_theme_constant_override("margin_bottom", bottom)


static func build_theme() -> Theme:
	## 项目级 Theme：为未显式定制的界面（设置/存档/MOD 面板等）提供统一视觉语言。
	## 挂在菜单根 Control.theme 上，子控件自动继承；游戏内面板仍走显式 UITheme3D 接口。
	var t: Theme = Theme.new()
	# —— Button：默认即 ghost 按钮观感 ——
	t.set_stylebox("normal", "Button", button_style(false))
	t.set_stylebox("hover", "Button", button_style(true))
	t.set_stylebox("pressed", "Button", button_style(true))
	var disabled: StyleBoxFlat = button_style(false)
	disabled.bg_color = Color(0.10, 0.105, 0.12, 0.7)
	t.set_stylebox("disabled", "Button", disabled)
	t.set_stylebox("focus", "Button", focus_ring())
	t.set_color("font_color", "Button", Color(0.80, 0.79, 0.74))
	t.set_color("font_hover_color", "Button", Color(1.0, 0.96, 0.86))
	t.set_color("font_pressed_color", "Button", BORDER_SELECTED)
	t.set_color("font_disabled_color", "Button", Color(0.45, 0.45, 0.47))
	t.set_font_size("font_size", "Button", FONT_BODY)
	# —— Label ——
	t.set_color("font_color", "Label", TEXT)
	# —— Panel / PanelContainer ——
	t.set_stylebox("panel", "PanelContainer", panel_style())
	t.set_stylebox("panel", "Panel", panel_style())
	# —— LineEdit ——
	var le_normal: StyleBoxFlat = StyleBoxFlat.new()
	le_normal.bg_color = Color(0.10, 0.105, 0.13)
	le_normal.border_color = BORDER_DIM
	le_normal.set_border_width_all(1)
	le_normal.set_corner_radius_all(4)
	le_normal.content_margin_left = 10.0
	le_normal.content_margin_right = 10.0
	var le_focus: StyleBoxFlat = le_normal.duplicate()
	le_focus.border_color = BORDER_SELECTED
	le_focus.bg_color = Color(0.13, 0.135, 0.16)
	t.set_stylebox("normal", "LineEdit", le_normal)
	t.set_stylebox("focus", "LineEdit", le_focus)
	t.set_stylebox("read_only", "LineEdit", le_normal)
	t.set_color("font_color", "LineEdit", TEXT)
	t.set_color("caret_color", "LineEdit", ACCENT)
	t.set_color("placeholder_color", "LineEdit", Color(0.5, 0.5, 0.52))
	t.set_font_size("font_size", "LineEdit", FONT_BODY)
	# —— OptionButton（同 Button 基底 + 深色弹层）——
	var ob_normal: StyleBoxFlat = le_normal.duplicate()
	ob_normal.content_margin_right = 26.0
	var ob_hover: StyleBoxFlat = ob_normal.duplicate()
	ob_hover.border_color = BORDER
	ob_hover.bg_color = Color(0.14, 0.145, 0.17)
	t.set_stylebox("normal", "OptionButton", ob_normal)
	t.set_stylebox("hover", "OptionButton", ob_hover)
	t.set_stylebox("pressed", "OptionButton", ob_hover)
	t.set_stylebox("focus", "OptionButton", focus_ring())
	t.set_color("font_color", "OptionButton", TEXT)
	t.set_color("font_hover_color", "OptionButton", Color.WHITE)
	t.set_stylebox("panel", "PopupMenu", panel_style())
	t.set_color("font_color", "PopupMenu", TEXT)
	t.set_color("font_hover_color", "PopupMenu", Color(1.0, 0.94, 0.78))
	# —— ProgressBar（暗底金填充，单值条通用）——
	var pb_bg: StyleBoxFlat = StyleBoxFlat.new()
	pb_bg.bg_color = Color(0.10, 0.10, 0.12, 0.9)
	pb_bg.border_color = Color(0, 0, 0, 0.55)
	pb_bg.set_border_width_all(1)
	pb_bg.set_corner_radius_all(4)
	var pb_fill: StyleBoxFlat = StyleBoxFlat.new()
	pb_fill.bg_color = ACCENT_DIM
	pb_fill.set_corner_radius_all(4)
	t.set_stylebox("background", "ProgressBar", pb_bg)
	t.set_stylebox("fill", "ProgressBar", pb_fill)
	# —— ItemList（列表同语言）——
	var il_panel: StyleBoxFlat = StyleBoxFlat.new()
	il_panel.bg_color = Color(0.075, 0.08, 0.10, 0.92)
	il_panel.border_color = BORDER_DIM
	il_panel.set_border_width_all(1)
	il_panel.set_corner_radius_all(8)
	il_panel.content_margin_left = 6.0
	il_panel.content_margin_right = 6.0
	il_panel.content_margin_top = 6.0
	il_panel.content_margin_bottom = 6.0
	var il_sel: StyleBoxFlat = StyleBoxFlat.new()
	il_sel.bg_color = Color(0.95, 0.78, 0.38, 0.16)
	il_sel.border_color = Color(0.95, 0.78, 0.38, 0.55)
	il_sel.set_border_width_all(1)
	il_sel.set_corner_radius_all(4)
	var il_hover: StyleBoxFlat = StyleBoxFlat.new()
	il_hover.bg_color = Color(1, 1, 1, 0.05)
	il_hover.set_corner_radius_all(4)
	t.set_stylebox("panel", "ItemList", il_panel)
	t.set_stylebox("selected", "ItemList", il_sel)
	t.set_stylebox("selected_focus", "ItemList", il_sel)
	t.set_stylebox("hovered", "ItemList", il_hover)
	t.set_color("font_color", "ItemList", TEXT)
	t.set_color("font_hovered_color", "ItemList", Color.WHITE)
	t.set_color("font_selected_color", "ItemList", Color(1.0, 0.94, 0.78))
	t.set_color("guide_color", "ItemList", Color(1, 1, 1, 0.04))
	# —— CheckBox / CheckButton ——
	t.set_color("font_color", "CheckBox", TEXT)
	t.set_color("font_color", "CheckButton", TEXT)
	# —— 滚动条（细暗条）——
	var grabber: StyleBoxFlat = StyleBoxFlat.new()
	grabber.bg_color = Color(0.30, 0.28, 0.24, 0.8)
	grabber.set_corner_radius_all(4)
	var grabber_hl: StyleBoxFlat = grabber.duplicate()
	grabber_hl.bg_color = Color(0.46, 0.39, 0.27, 0.9)
	var scroll_bg: StyleBoxFlat = StyleBoxFlat.new()
	scroll_bg.bg_color = Color(0, 0, 0, 0.12)
	scroll_bg.set_corner_radius_all(4)
	for sb in ["VScrollBar", "HScrollBar"]:
		t.set_stylebox("grabber", sb, grabber)
		t.set_stylebox("grabber_highlight", sb, grabber_hl)
		t.set_stylebox("grabber_pressed", sb, grabber_hl)
		t.set_stylebox("scroll", sb, scroll_bg)
	return t
