extends Control
class_name ChestUI
## 储物箱界面
## E键交互储物箱时打开，显示15格存储空间

const SLOT_SIZE: int = 44
const SLOT_GAP: int = 4
const COLS: int = 5
const ROWS: int = 3

var _panel: Panel
var _is_visible: bool = false
var _player: Player
var _chest_pos: Vector2 = Vector2(-1, -1)
var _slots: Array[ColorRect] = []
var _labels: Array[Label] = []

func _ready() -> void:
	EventBus.subscribe("toggle_chest", _on_toggle_chest)
	_create_panel()
	hide()

func _create_panel() -> void:
	var viewport_size: Vector2 = get_viewport().get_visible_rect().size
	var panel_w: float = float(COLS * (SLOT_SIZE + SLOT_GAP) + SLOT_GAP + 20)
	var panel_h: float = float(ROWS * (SLOT_SIZE + SLOT_GAP) + SLOT_GAP + 50)

	_panel = Panel.new()
	_panel.name = "ChestPanel"
	_panel.size = Vector2(panel_w, panel_h)
	_panel.position = Vector2((viewport_size.x - panel_w) / 2.0, (viewport_size.y - panel_h) / 2.0)

	var style: StyleBoxFlat = StyleBoxFlat.new()
	style.bg_color = Color(0.12, 0.1, 0.08, 0.95)
	style.border_width_left = 2
	style.border_width_right = 2
	style.border_width_top = 2
	style.border_width_bottom = 2
	style.border_color = Color(0.5, 0.4, 0.2)
	_panel.add_theme_stylebox_override("panel", style)
	add_child(_panel)

	# 标题
	var title: Label = Label.new()
	title.text = "储物箱"
	title.add_theme_font_size_override("font_size", 16)
	title.add_theme_color_override("font_color", Color.WHITE)
	title.position = Vector2(10, 8)
	_panel.add_child(title)

	# 关闭按钮
	var close_btn: Button = Button.new()
	close_btn.text = "X"
	close_btn.position = Vector2(panel_w - 30, 8)
	close_btn.size = Vector2(24, 24)
	close_btn.add_theme_font_size_override("font_size", 14)
	close_btn.pressed.connect(_on_close)
	_panel.add_child(close_btn)

	# 创建槽位
	var start_x: float = 10.0
	var start_y: float = 36.0
	for i in range(COLS * ROWS):
		var row: int = i / COLS
		var col: int = i % COLS
		var x: float = start_x + col * (SLOT_SIZE + SLOT_GAP)
		var y: float = start_y + row * (SLOT_SIZE + SLOT_GAP)

		var slot: ColorRect = ColorRect.new()
		slot.size = Vector2(SLOT_SIZE, SLOT_SIZE)
		slot.position = Vector2(x, y)
		slot.color = Color(0.15, 0.12, 0.08, 0.9)
		slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_panel.add_child(slot)
		_slots.append(slot)

		var label: Label = Label.new()
		label.position = Vector2(x + 2, y + 2)
		label.size = Vector2(SLOT_SIZE - 4, SLOT_SIZE - 4)
		label.add_theme_font_size_override("font_size", 9)
		label.add_theme_color_override("font_color", Color.WHITE)
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_panel.add_child(label)
		_labels.append(label)

func _on_toggle_chest(data: Variant) -> void:
	if data is Dictionary:
		_chest_pos = data.get("position", Vector2(-1, -1))
		if _chest_pos.x < 0:
			_is_visible = false
			hide()
			return
		_is_visible = not _is_visible
		if _is_visible:
			_ensure_player()
			_refresh()
			show()
		else:
			hide()

func _on_close() -> void:
	_is_visible = false
	hide()

func _ensure_player() -> void:
	if not _player or not is_instance_valid(_player):
		_player = get_tree().get_first_node_in_group("player") as Player

func _refresh() -> void:
	var building_sys: BuildingSystem = get_node_or_null("/root/Main/BuildingSystem") as BuildingSystem
	if not building_sys:
		return
	var storage: Array = building_sys.get_chest_storage(_chest_pos)
	for i in range(COLS * ROWS):
		if i < storage.size():
			var item = storage[i]
			if item != null and item is Dictionary:
				var item_name: String = item.get("name", item.get("id", ""))
				var qty: int = item.get("quantity", 1)
				_labels[i].text = "%s\nx%d" % [item_name, qty]
				_slots[i].color = Color(0.2, 0.16, 0.1, 0.9)
			else:
				_labels[i].text = ""
				_slots[i].color = Color(0.15, 0.12, 0.08, 0.9)
		else:
			_labels[i].text = ""
			_slots[i].color = Color(0.15, 0.12, 0.08, 0.9)

func _process(_delta: float) -> void:
	if _is_visible:
		_refresh()
