extends CanvasLayer
class_name EquipmentUI3D
## 装备面板（与背包同时打开）：头盔/胸甲/腿甲/靴子/左右手 + 5 个配饰槽
## 拖拽：背包中的物品拖到槽位后由 InventoryUI3D 调用 player.equip_item_direct 生效；
## 点击槽位可卸下（返还背包）。

signal closed

const SLOT_ORDER: Array[String] = ["head", "body_top", "body_bottom", "shoes", "right_hand", "left_hand", "quiver", "magazine"]
const ACCESSORY_SLOTS: Array[String] = ["accessory_1", "accessory_2", "accessory_3", "accessory_4", "accessory_5"]

var player: Player3D = null
var _panel: PanelContainer = null
var _slot_buttons: Dictionary = {}
var _slot_labels: Dictionary = {}
var _slot_counts: Dictionary = {}
var _title_label: Label = null
var _acc_title: Label = null
var _hint_label: Label = null


func setup(p_player: Player3D) -> void:
	player = p_player


func _ready() -> void:
	layer = 4
	_build_ui()
	visible = false
	I18nManager.language_changed.connect(_on_language_changed)


func _on_language_changed(_lang: String) -> void:
	## 只刷新文案，不重建槽位（背包已注册这些控件，重建会失效）
	if _title_label != null:
		_title_label.text = I18nManager.t("ui.equipment.title")
	if _acc_title != null:
		_acc_title.text = I18nManager.t("ui.equipment.accessories")
	if _hint_label != null:
		_hint_label.text = I18nManager.t("ui.equipment.hint")
	for slot in _slot_labels.keys():
		(_slot_labels[slot] as Label).text = _slot_name(str(slot))
	refresh()


func _build_ui() -> void:
	_panel = PanelContainer.new()
	_panel.name = "EquipmentPanel"
	_panel.add_theme_stylebox_override("panel", UITheme3D.panel_style())
	_panel.anchor_left = 1.0
	_panel.anchor_right = 1.0
	_panel.anchor_top = 0.5
	_panel.anchor_bottom = 0.5
	_panel.offset_left = -380.0
	_panel.offset_right = -24.0
	_panel.offset_top = -292.0
	_panel.offset_bottom = 292.0
	add_child(_panel)
	var vbox: VBoxContainer = VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 10)
	_panel.add_child(vbox)

	var title_row: HBoxContainer = HBoxContainer.new()
	vbox.add_child(title_row)
	var title: Label = UITheme3D.label(I18nManager.t("ui.equipment.title"), UITheme3D.FONT_H2, UITheme3D.ACCENT)
	_title_label = title
	title_row.add_child(title)
	var spacer: Control = Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_row.add_child(spacer)
	var close_btn: Button = UITheme3D.ghost_button("X", Vector2(36, 30))
	close_btn.focus_mode = Control.FOCUS_NONE
	close_btn.pressed.connect(close)
	title_row.add_child(close_btn)

	# 六个主装备槽（2 列 × 3 行）
	var grid: GridContainer = GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 10)
	vbox.add_child(grid)
	for slot in SLOT_ORDER:
		var cell: Control = _make_slot(slot)
		grid.add_child(cell)
		_slot_buttons[slot] = cell
	# 配饰 5 栏
	var acc_title: Label = UITheme3D.label(I18nManager.t("ui.equipment.accessories"), UITheme3D.FONT_SMALL, UITheme3D.TEXT_DIM)
	_acc_title = acc_title
	vbox.add_child(acc_title)
	var acc_row: HBoxContainer = HBoxContainer.new()
	acc_row.add_theme_constant_override("separation", 6)
	vbox.add_child(acc_row)
	for slot in ACCESSORY_SLOTS:
		var cell2: Control = _make_slot(slot, true)
		acc_row.add_child(cell2)
		_slot_buttons[slot] = cell2
	var hint: Label = UITheme3D.label(I18nManager.t("ui.equipment.hint"), UITheme3D.FONT_SMALL, UITheme3D.TEXT_DIM)
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint_label = hint
	vbox.add_child(hint)


func _make_slot(slot: String, small: bool = false) -> Control:
	var wrap: VBoxContainer = VBoxContainer.new()
	wrap.add_theme_constant_override("separation", 2)
	var btn: Button = Button.new()
	var side: float = 48.0 if small else 76.0
	btn.name = "Button"
	btn.custom_minimum_size = Vector2(side, side)
	btn.size = Vector2(side, side)
	btn.focus_mode = Control.FOCUS_NONE
	UITheme3D.apply_slot(btn, false)
	btn.pressed.connect(_on_slot_pressed.bind(slot))
	wrap.add_child(btn)
	var icon: ItemIconView = ItemIconView.new()
	icon.name = "Icon"
	icon.position = Vector2(6, 6)
	icon.size = Vector2(side - 12, side - 12)
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	btn.add_child(icon)
	var count_label: Label = UITheme3D.label("", 11, Color(1, 1, 1))
	count_label.name = "Count"
	count_label.position = Vector2(side - 34, side - 20)
	count_label.size = Vector2(28, 16)
	count_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	count_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	count_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	count_label.add_theme_constant_override("outline_size", 3)
	count_label.visible = false
	btn.add_child(count_label)
	_slot_counts[slot] = count_label
	var label: Label = UITheme3D.label(_slot_name(slot), UITheme3D.FONT_SMALL, UITheme3D.TEXT_DIM)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_slot_labels[slot] = label
	wrap.add_child(label)
	return wrap


func _slot_name(slot: String) -> String:
	if slot.begins_with("accessory_"):
		return I18nManager.t("ui.equipment.accessory_n", {"n": slot.substr(slot.length() - 1)})
	return I18nManager.t("ui.equipment.slot." + slot)


func get_slot_controls() -> Dictionary:
	## InventoryUI3D 注册拖放目标：槽位 → 可点击控件（Button）
	var out: Dictionary = {}
	for slot in _slot_buttons.keys():
		var wrap: Control = _slot_buttons[slot]
		var btn: Button = wrap.get_node_or_null("Button") as Button
		if btn == null:
			for child in wrap.get_children():
				if child is Button:
					btn = child
					break
		if btn != null:
			out[slot] = btn
	return out


func refresh() -> void:
	if player == null:
		return
	for slot in _slot_buttons.keys():
		var wrap: Control = _slot_buttons[slot]
		var btn: Button = wrap.get_node_or_null("Button") as Button
		if btn == null:
			for child in wrap.get_children():
				if child is Button:
					btn = child
					break
		if btn == null:
			continue
		var icon: ItemIconView = btn.get_node_or_null("Icon") as ItemIconView
		var item_v = player.equipment.get(slot, null)
		var item: Dictionary = item_v if item_v is Dictionary else {}
		if icon != null:
			if item.is_empty():
				icon.clear()
				icon.visible = false
			else:
				icon.set_item(item)
				icon.visible = true
		var count_label: Label = _slot_counts.get(slot, null)
		if count_label != null:
			var qty: int = int(item.get("quantity", 1)) if not item.is_empty() else 0
			if not item.is_empty() and (str(item.get("type", "")) == "ammo" or qty > 1):
				count_label.text = str(qty)
				count_label.visible = true
			else:
				count_label.visible = false
		if item.is_empty():
			btn.tooltip_text = I18nManager.t("ui.equipment.empty")
		else:
			var armor_value: int = int(item.get("armor_value", item.get("armor", 0)))
			var quantity_text: String = ""
			if str(item.get("type", "")) == "ammo":
				quantity_text = "  ×%d" % int(item.get("quantity", 1))
			btn.tooltip_text = "%s%s%s" % [
				I18nManager.data_display_name(item, str(item.get("id", ""))),
				quantity_text,
				("  护甲 +%d" % armor_value) if armor_value > 0 else "",
			]
		# 有装备时高亮描边，空槽保持暗淡
		UITheme3D.apply_slot(btn, not item.is_empty())


func _on_slot_pressed(slot: String) -> void:
	if player == null:
		return
	var item_v = player.equipment.get(slot, null)
	if item_v is Dictionary and not (item_v as Dictionary).is_empty():
		player.unequip_slot(slot)
	refresh()


func open() -> void:
	visible = true
	refresh()


func close() -> void:
	visible = false
	closed.emit()


func is_open() -> bool:
	return visible
