extends Control
class_name HUD
## HUD - 游戏内主界面
## 泰拉瑞亚风格：单槽位选中，左键选中/右键拖拽，滚轮切换

const SLOT_SIZE: int = 48
const SLOT_GAP: int = 4
const HOTBAR_Y: int = 20  # 距底部距离

var _player: Player
var _hotbar_slots: Array[TextureRect] = []
var _hotbar_item_icons: Array[TextureRect] = []  # 每个槽位的物品图标
var _hotbar_labels: Array[Label] = []
var _selection_rect: TextureRect
var _health_bar: ColorRect
var _health_bar_bg: TextureRect
var _health_label: Label

# Time indicator
var _time_label: Label
var _season_weather_label: Label

# Mining progress bar
var _mining_bar: ColorRect
var _time_system: TimeSystem

# Tooltip
var _tooltip

# Death screen
var _death_screen: ColorRect
var _death_label: Label
var _death_countdown: float = 0.0
var _death_showing: bool = false

# Attribute bar
var _attr_label: Label

# Drag state - 右键拖拽物品
var _dragging: bool = false
var _drag_source_index: int = -1
var _drag_ghost: ColorRect

# 背包按钮（左下角）
var _inventory_button: Button
# 技能 / 天赋按钮（左下角，纵向排列）
var _skill_button: Button
var _talent_button: Button

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	EventBus.subscribe("player_spawned", _on_player_spawned)
	EventBus.subscribe("hotbar_changed", _on_hotbar_changed)
	EventBus.subscribe("mining_progress", _on_mining_progress)
	_create_hotbar()
	_create_drag_ghost()
	_create_health_bar()
	_create_time_label()
	_create_mining_bar()
	_create_inventory_ui()
	_create_inventory_button()
	_create_skill_button()
	_create_talent_panel()
	_create_talent_button()
	_create_crafting_ui()
	_create_chest_ui()
	_create_right_toolbar()
	_create_building_panel()
	_create_tooltip()
	_create_death_screen()
	_create_minimap()
	_create_largemap()
	_create_attr_bar()
	_create_pause_menu()
	EventBus.subscribe("player_death", _on_player_death)
	_time_system = get_node_or_null("/root/Main/TimeSystem") as TimeSystem

func _create_pause_menu() -> void:
	## 创建暂停菜单（Esc 唤起）
	var menu: PauseMenu = PauseMenu.new()
	menu.name = "PauseMenu"
	menu.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(menu)

func _create_hotbar() -> void:
	var viewport_size: Vector2 = get_viewport().get_visible_rect().size

	# 加载贴图（如可用）
	var hotbar_bg_tex: Texture2D = AssetsPaths.load_texture(AssetsPaths.UI_HOTBAR_BG)
	var slot_tex: Texture2D = AssetsPaths.load_texture(AssetsPaths.UI_SLOT)
	var slot_selected_tex: Texture2D = AssetsPaths.load_texture(AssetsPaths.UI_SLOT_SELECTED)

	# 快捷栏背景（用 hotbar_bg.png 或回退到 ColorRect）
	var bar_width: int = 10 * SLOT_SIZE + 9 * SLOT_GAP + 12
	var bar_position: Vector2 = Vector2((viewport_size.x - bar_width) / 2.0, viewport_size.y - HOTBAR_Y - SLOT_SIZE - 8)

	if hotbar_bg_tex != null:
		# 贴图模式：用 hotbar_bg.png 作为整条背景
		# expand_mode = IGNORE_SIZE + stretch_mode = SCALE 让显示尺寸与源图像素解耦
		var bar: TextureRect = TextureRect.new()
		bar.name = "HotbarBg"
		bar.texture = hotbar_bg_tex
		bar.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		bar.stretch_mode = TextureRect.STRETCH_SCALE
		bar.size = Vector2(bar_width, SLOT_SIZE + 8)
		bar.position = bar_position
		bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(bar)
	else:
		# 回退：ColorRect 背景
		var bar_rect: ColorRect = ColorRect.new()
		bar_rect.name = "HotbarBg"
		bar_rect.size = Vector2(bar_width, SLOT_SIZE + 8)
		bar_rect.color = Color(0.15, 0.15, 0.2, 0.85)
		bar_rect.position = bar_position
		bar_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(bar_rect)

	# 选中框（用 slot_selected.png 或回退到 ColorRect）
	if slot_selected_tex != null:
		_selection_rect = TextureRect.new()
		_selection_rect.texture = slot_selected_tex
		_selection_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		_selection_rect.stretch_mode = TextureRect.STRETCH_SCALE
		_selection_rect.size = Vector2(SLOT_SIZE + 4, SLOT_SIZE + 4)
		_selection_rect.position = bar_position + Vector2(2, 2)
		_selection_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_selection_rect)
	else:
		_selection_rect = TextureRect.new()
		_selection_rect.size = Vector2(SLOT_SIZE + 4, SLOT_SIZE + 4)
		_selection_rect.position = bar_position + Vector2(2, 2)
		_selection_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_selection_rect)

	# 10 个物品槽（用 slot.png 或回退到 ColorRect）
	for i in range(10):
		var slot_position: Vector2 = bar_position + Vector2(4 + i * (SLOT_SIZE + SLOT_GAP), 4)
		var slot: TextureRect
		if slot_tex != null:
			slot = TextureRect.new()
			slot.texture = slot_tex
			slot.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			slot.size = Vector2(SLOT_SIZE, SLOT_SIZE)
		else:
			slot = TextureRect.new()
			slot.size = Vector2(SLOT_SIZE, SLOT_SIZE)
			# 回退时用 ColorRect 风格，但 TextureRect 没有颜色属性，所以这里用 modulate
			slot.modulate = Color(0.25, 0.25, 0.35, 0.9)
		slot.name = "Slot%d" % i
		slot.position = slot_position
		slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(slot)
		_hotbar_slots.append(slot)

		# 数字标签（自左向右 1-9,0；对应快捷键）
		var label: Label = Label.new()
		label.name = "Label%d" % i
		label.text = str((i + 1) % 10)
		label.add_theme_font_size_override("font_size", 12)
		label.add_theme_color_override("font_color", Color(0.6, 0.6, 0.7))
		label.position = slot_position + Vector2(2, 2)
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(label)
		_hotbar_labels.append(label)

		# 物品图标层（叠加在槽位上方，初始空）
		# expand_mode = IGNORE_SIZE 让显示尺寸固定，不受源图比例影响
		# stretch_mode = KEEP_ASPECT_CENTERED 保持图标比例居中
		var item_icon: TextureRect = TextureRect.new()
		item_icon.name = "ItemIcon%d" % i
		item_icon.size = Vector2(SLOT_SIZE - 8, SLOT_SIZE - 8)
		item_icon.position = slot_position + Vector2(4, 4)
		item_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		item_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		item_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		item_icon.visible = false
		add_child(item_icon)
		_hotbar_item_icons.append(item_icon)

		# 物品数量标签
		var qty_label: Label = Label.new()
		qty_label.name = "Qty%d" % i
		qty_label.add_theme_font_size_override("font_size", 11)
		qty_label.add_theme_color_override("font_color", Color.WHITE)
		qty_label.position = slot_position + Vector2(2, SLOT_SIZE - 16)
		qty_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(qty_label)
		_hotbar_labels.append(qty_label)

func _create_drag_ghost() -> void:
	## 拖拽物品时的半透明幽灵方块
	_drag_ghost = ColorRect.new()
	_drag_ghost.name = "DragGhost"
	_drag_ghost.size = Vector2(SLOT_SIZE, SLOT_SIZE)
	_drag_ghost.color = Color(1, 1, 1, 0.6)
	_drag_ghost.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_drag_ghost.visible = false
	add_child(_drag_ghost)

func _create_health_bar() -> void:
	var viewport_size: Vector2 = get_viewport().get_visible_rect().size

	# 加载贴图（如可用）
	var hp_bar_tex: Texture2D = AssetsPaths.load_texture(AssetsPaths.UI_HEALTH_BAR_200)

	# 背景层：用 health_bar_200.png 或回退到 ColorRect
	if hp_bar_tex != null:
		_health_bar_bg = TextureRect.new()
		_health_bar_bg.texture = hp_bar_tex
		_health_bar_bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		_health_bar_bg.size = Vector2(200, 20)
		_health_bar_bg.position = Vector2(20, 20)
		_health_bar_bg.modulate = Color(0.3, 0.3, 0.3, 0.8)  # 暗色作为背景
		_health_bar_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_health_bar_bg)
	else:
		var bg_rect: ColorRect = ColorRect.new()
		bg_rect.name = "HealthBg"
		bg_rect.size = Vector2(200, 20)
		bg_rect.color = Color(0.1, 0.1, 0.1, 0.8)
		bg_rect.position = Vector2(20, 20)
		bg_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(bg_rect)
		_health_bar_bg = TextureRect.new()
		_health_bar_bg.size = Vector2(200, 20)
		_health_bar_bg.position = Vector2(20, 20)
		_health_bar_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_health_bar_bg)

	# 前景层：血条长度
	_health_bar = ColorRect.new()
	_health_bar.name = "HealthBar"
	_health_bar.size = Vector2(200, 20)
	_health_bar.color = Color(0.8, 0.2, 0.2, 0.9)
	_health_bar.position = Vector2(20, 20)
	_health_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_health_bar)

	_health_label = Label.new()
	_health_label.name = "HealthLabel"
	_health_label.add_theme_font_size_override("font_size", 14)
	_health_label.add_theme_color_override("font_color", Color.WHITE)
	_health_label.position = Vector2(24, 20)
	_health_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_health_label)

func _create_time_label() -> void:
	## 顶部居中时间显示：白天/夜晚 + 时段 + 天数
	## _time_label 主行（大字号显示白天/夜晚），_season_weather_label 副行（时段/季节/天气/温度）
	var viewport_size: Vector2 = get_viewport().get_visible_rect().size
	var panel_width: int = 360

	_time_label = Label.new()
	_time_label.name = "TimeLabel"
	_time_label.add_theme_font_size_override("font_size", 18)
	_time_label.add_theme_color_override("font_color", Color.WHITE)
	_time_label.size = Vector2(panel_width, 24)
	_time_label.position = Vector2((viewport_size.x - panel_width) / 2.0, 10)
	_time_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_time_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_time_label)

	_season_weather_label = Label.new()
	_season_weather_label.name = "SeasonWeatherLabel"
	_season_weather_label.add_theme_font_size_override("font_size", 13)
	_season_weather_label.add_theme_color_override("font_color", Color(0.85, 0.85, 1.0))
	_season_weather_label.size = Vector2(panel_width + 100, 20)
	_season_weather_label.position = Vector2((viewport_size.x - panel_width - 100) / 2.0, 34)
	_season_weather_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_season_weather_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_season_weather_label)

func _create_mining_bar() -> void:
	_mining_bar = ColorRect.new()
	_mining_bar.name = "MiningBar"
	_mining_bar.size = Vector2(100, 8)
	_mining_bar.color = Color(1.0, 0.85, 0.0, 0.9)
	_mining_bar.visible = false
	add_child(_mining_bar)

func _create_inventory_ui() -> void:
	var InventoryUIScript: Script = preload("res://Core/UI/InventoryUI.gd")
	var inventory_ui: Control = InventoryUIScript.new()
	inventory_ui.name = "InventoryUI"
	add_child(inventory_ui)

func _create_inventory_button() -> void:
	## 左下角"背包(B)"按钮：点击触发与 B 键相同的背包开关
	_inventory_button = Button.new()
	_inventory_button.name = "InventoryButton"
	_inventory_button.text = "背包(B)"
	_inventory_button.custom_minimum_size = Vector2(120, 40)
	_inventory_button.add_theme_font_size_override("font_size", 16)
	var viewport_size: Vector2 = get_viewport().get_visible_rect().size
	_inventory_button.position = Vector2(16, viewport_size.y - HOTBAR_Y - SLOT_SIZE - 8 - 50)
	_inventory_button.pressed.connect(func(): EventBus.emit("toggle_inventory"))
	add_child(_inventory_button)

func _make_bottom_left_button(name_text: String, y_offset: float, register: String) -> Button:
	## 生成左下角按钮（纵向排列在背包按钮上方）
	var btn: Button = Button.new()
	btn.name = name_text
	btn.text = name_text
	btn.custom_minimum_size = Vector2(120, 40)
	btn.add_theme_font_size_override("font_size", 16)
	var viewport_size: Vector2 = get_viewport().get_visible_rect().size
	btn.position = Vector2(16, y_offset)
	btn.pressed.connect(func(): EventBus.emit(register))
	add_child(btn)
	return btn

# 技能按钮复用背包面板：点击技能按钮 = 打开/关闭背包（技能与物品合并显示）
func _create_skill_button() -> void:
	_skill_button = _make_bottom_left_button("技能", _inventory_button.position.y - 46, "toggle_skill_panel")

func _create_talent_button() -> void:
	_talent_button = _make_bottom_left_button("天赋", _inventory_button.position.y - 92, "toggle_talent_panel")

func _create_talent_panel() -> void:
	var TalentPanelScript: Script = preload("res://Core/UI/TalentPanel.gd")
	var panel: Control = TalentPanelScript.new()
	panel.name = "TalentPanel"
	add_child(panel)

func _create_crafting_ui() -> void:
	var CraftingUIScript: Script = preload("res://Core/UI/CraftingUI.gd")
	var crafting_ui: Control = CraftingUIScript.new()
	crafting_ui.name = "CraftingUI"
	add_child(crafting_ui)

func _create_tooltip() -> void:
	var TooltipScript: Script = preload("res://Core/UI/ItemTooltip.gd")
	_tooltip = TooltipScript.new()
	_tooltip.name = "ItemTooltip"
	add_child(_tooltip)

func _create_death_screen() -> void:
	## 创建死亡画面覆盖层
	var viewport_size: Vector2 = get_viewport().get_visible_rect().size

	_death_screen = ColorRect.new()
	_death_screen.name = "DeathScreen"
	_death_screen.size = viewport_size
	_death_screen.color = Color(0.8, 0.0, 0.0, 0.5)
	_death_screen.visible = false
	add_child(_death_screen)

	_death_label = Label.new()
	_death_label.name = "DeathLabel"
	_death_label.text = "你已死亡"
	_death_label.add_theme_font_size_override("font_size", 32)
	_death_label.add_theme_color_override("font_color", Color.WHITE)
	_death_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_death_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_death_label.size = viewport_size
	_death_screen.add_child(_death_label)

func _create_minimap() -> void:
	var MiniMapScript: Script = preload("res://Core/UI/MiniMap.gd")
	var minimap: Control = MiniMapScript.new()
	minimap.name = "MiniMap"
	add_child(minimap)

func _create_largemap() -> void:
	var LargeMapScript: Script = preload("res://Core/UI/LargeMap.gd")
	var largemap: Control = LargeMapScript.new()
	largemap.name = "LargeMap"
	add_child(largemap)

func _create_chest_ui() -> void:
	var ChestUIScript: Script = preload("res://Core/UI/ChestUI.gd")
	var chest_ui: Control = ChestUIScript.new()
	chest_ui.name = "ChestUI"
	add_child(chest_ui)

func _create_right_toolbar() -> void:
	## 右侧操作栏（建造/制造/科研）
	var ToolbarScript: Script = preload("res://Core/UI/RightToolbar.gd")
	var toolbar: Control = ToolbarScript.new()
	toolbar.name = "RightToolbar"
	add_child(toolbar)

func _create_building_panel() -> void:
	## 建造面板（红警2 风格竖长条，地形/建造两个 tab）
	var PanelScript: Script = preload("res://Core/UI/BuildingPanel.gd")
	var panel: Control = PanelScript.new()
	panel.name = "BuildingPanel"
	add_child(panel)

func _create_attr_bar() -> void:
	## 创建属性显示栏
	_attr_label = Label.new()
	_attr_label.name = "AttrLabel"
	_attr_label.add_theme_font_size_override("font_size", 12)
	_attr_label.add_theme_color_override("font_color", Color(0.7, 0.7, 0.7))
	_attr_label.position = Vector2(10, 60)
	add_child(_attr_label)

func _update_attr_display() -> void:
	## 更新属性显示
	if not _player:
		return
	_attr_label.text = "力量: %d  敏捷: %d  速度: %d" % [_player.strength, _player.agility, _player.speed]

func _on_player_death(data: Variant) -> void:
	## 显示死亡画面
	_death_showing = true
	_death_countdown = 5.0  # 5秒后复活
	_death_screen.visible = true
	_death_label.text = "你已死亡\n5 秒后复活"

func _respawn_player() -> void:
	## 复活玩家
	_death_showing = false
	_death_screen.visible = false
	if _player and _player.has_method("_respawn"):
		_player._respawn()

func _on_player_spawned(player) -> void:
	_player = player
	_player.health_changed.connect(_on_health_changed)
	_update_health_display()

func _on_hotbar_changed(data: Dictionary) -> void:
	_update_selection()

func _on_mining_progress(data: Dictionary) -> void:
	var progress: float = data.get("progress", -1.0)
	if progress < 0.0:
		_mining_bar.visible = false
		return
	_mining_bar.visible = true
	var mouse_pos: Vector2 = get_viewport().get_mouse_position()
	_mining_bar.position = mouse_pos - Vector2(50, 20)
	_mining_bar.size.x = 100.0 * progress

func _process(_delta: float) -> void:
	# 延迟获取 Player：若 HUD._ready 早于 Player._ready，会错过 player_spawned 事件
	# 在 _process 中重试查找 player group 的第一个节点
	if not is_instance_valid(_player):
		_player = get_tree().get_first_node_in_group("player") as Player
		if _player and not _player.health_changed.is_connected(_on_health_changed):
			_player.health_changed.connect(_on_health_changed)
		if not _player:
			return
	# 死亡倒计时
	if _death_showing:
		_death_countdown -= _delta
		if _death_countdown <= 0.0:
			_respawn_player()
		else:
			_death_label.text = "你已死亡\n%d 秒后复活" % int(ceil(_death_countdown))
		return
	_update_hotbar_display()
	_update_health_display()
	_update_time_display()
	_update_attr_display()
	_update_hotbar_hover()
	_update_drag_ghost()

func _update_time_display() -> void:
	# 延迟获取 TimeSystem：HUD._ready 在 Main._ready 之前执行，
	# 此时 TimeSystem 尚未创建，需在 _process 中重试获取
	if not _time_system:
		_time_system = get_node_or_null("/root/Main/TimeSystem") as TimeSystem
		if not _time_system:
			return
	var day: int = _time_system.get_day()
	# 直接显示游戏内时间（HH:MM）
	var time_str: String = _time_system.get_game_time_string()
	# 判定昼夜：用游戏内小时比较 sunrise/sunset（与 Main._update_day_night 一致）
	var hour: float = _time_system.get_game_hour()
	var is_day: bool = hour >= _time_system.sunrise_hour and hour < _time_system.sunset_hour
	# 主行：突出"白天/夜晚"标识，白天用金色，夜晚用淡蓝色
	if is_day:
		_time_label.text = "☀ %s  ·  第 %d 天 · 白天" % [time_str, day]
		_time_label.add_theme_color_override("font_color", Color(1.0, 0.92, 0.55))
	else:
		_time_label.text = "☾ %s  ·  第 %d 天 · 夜晚" % [time_str, day]
		_time_label.add_theme_color_override("font_color", Color(0.7, 0.85, 1.0))

	# 副行：季节模式 + 季节 + 剩余天数 + 天气 + 温度
	var season_mode: String = _time_system.get_season_mode_name()
	var season: String = _time_system.get_season_display_name()
	var remaining: int = _time_system.get_season_remaining_days()
	var weather: String = _time_system.get_weather_display_name()
	var temp: float = _time_system.get_current_temperature()
	_season_weather_label.text = "%s[%s·剩%d天]  ·  %s  ·  %.0f°C" % [season, season_mode, remaining, weather, temp]

func _update_hotbar_display() -> void:
	for i in range(10):
		var item: Dictionary = _player.get_hotbar_content_at(i)
		var has_item: bool = not item.is_empty()
		# 更新物品图标（优先用贴图；无 icon 配置（技能/天赋等）统一回退默认图标）
		if i < _hotbar_item_icons.size():
			var icon: TextureRect = _hotbar_item_icons[i]
			if has_item:
				var item_id: String = item.get("id", "")
				icon.texture = AssetsPaths.get_icon_or_default(item_id)
				icon.visible = true
				_hotbar_slots[i].modulate = Color.WHITE
			else:
				icon.visible = false
				_hotbar_slots[i].modulate = Color.WHITE

		# 更新数量标签（每两个label一组: 数字+数量）
		var qty_idx: int = i * 2 + 1
		if qty_idx < _hotbar_labels.size():
			if has_item and item.get("quantity", 1) > 1:
				_hotbar_labels[qty_idx].text = str(item.get("quantity", 1))
			else:
				_hotbar_labels[qty_idx].text = ""

	_update_selection()

func _update_selection() -> void:
	if not _player:
		return
	var idx: int = _player.hotbar_index
	var base_pos: Vector2 = _hotbar_slots[0].position
	_selection_rect.position = base_pos + Vector2(idx * (SLOT_SIZE + SLOT_GAP) - 2, -2)

func _update_hotbar_hover() -> void:
	## 检测鼠标悬停在快捷栏物品上，显示提示
	if not _tooltip or not _player or _dragging:
		return
	var mouse_pos: Vector2 = get_local_mouse_position()
	for i in range(10):
		if i >= _hotbar_slots.size():
			break
		var slot_rect: Rect2 = Rect2(_hotbar_slots[i].position, _hotbar_slots[i].size)
		if slot_rect.has_point(mouse_pos):
			var item: Dictionary = _player.get_hotbar_content_at(i)
			if not item.is_empty():
				_tooltip.show_tooltip(item, get_viewport().get_mouse_position())
				return
	_tooltip.hide()

func _update_drag_ghost() -> void:
	## 更新拖拽幽灵方块的位置
	if _dragging and _drag_ghost:
		_drag_ghost.position = get_local_mouse_position() - Vector2(SLOT_SIZE / 2.0, SLOT_SIZE / 2.0)

func _gui_input(event: InputEvent) -> void:
	## 泰拉瑞亚风格工具栏交互
	# 左键点击槽位 = 选中，右键点击槽位 = 拿起/放下物品（直接存储，非引用）
	if not event is InputEventMouseButton or not event.pressed:
		return
	if not _player:
		return

	var mouse_pos: Vector2 = get_local_mouse_position()
	var slot_index: int = _get_slot_at(mouse_pos)

	if _dragging:
		if event.button_index == MOUSE_BUTTON_LEFT:
			if slot_index >= 0:
				_swap_items(_drag_source_index, slot_index)
			_end_drag()
		elif event.button_index == MOUSE_BUTTON_RIGHT:
			_end_drag()
		accept_event()
		return

	if slot_index >= 0:
		if event.button_index == MOUSE_BUTTON_LEFT:
			_player.hotbar_index = slot_index
			EventBus.emit("hotbar_changed", {"index": slot_index})
			accept_event()
		elif event.button_index == MOUSE_BUTTON_RIGHT:
			# 右键：拿起物品/技能进行拖拽（快捷栏直接存储物品与技能）
			if _player.hotbar[slot_index] is Dictionary:
				_start_drag(slot_index)
			accept_event()

func _get_slot_at(mouse_pos: Vector2) -> int:
	## 返回鼠标所在的槽位索引，-1 表示不在任何槽位上
	for i in range(10):
		if i >= _hotbar_slots.size():
			break
		var slot_rect: Rect2 = Rect2(_hotbar_slots[i].position, _hotbar_slots[i].size)
		if slot_rect.has_point(mouse_pos):
			return i
	return -1

func _start_drag(index: int) -> void:
	_dragging = true
	_drag_source_index = index
	# 显示实际物品图标作为拖拽幽灵
	var item: Dictionary = _player.hotbar[index] if index >= 0 and index < _player.hotbar.size() and _player.hotbar[index] is Dictionary else {}
	if not item.is_empty():
		_drag_ghost.color = Color(1, 1, 1, 0.7)
	else:
		_drag_ghost.color = Color(1, 1, 1, 0.3)
	_drag_ghost.visible = true
	_drag_ghost.position = get_local_mouse_position() - Vector2(SLOT_SIZE / 2.0, SLOT_SIZE / 2.0)

func _end_drag() -> void:
	_dragging = false
	_drag_source_index = -1
	_drag_ghost.visible = false

func _swap_items(a: int, b: int) -> void:
	## 交换两个快捷栏槽位的物品/技能（快捷栏直接存储）
	if a == b:
		return
	if a < 0 or a >= _player.hotbar.size() or b < 0 or b >= _player.hotbar.size():
		return
	var temp = _player.hotbar[a]
	_player.hotbar[a] = _player.hotbar[b]
	_player.hotbar[b] = temp

func _update_health_display() -> void:
	if not _player:
		return
	var ratio: float = float(_player.current_health) / float(_player.max_health)
	_health_bar.size.x = 200.0 * ratio
	_health_label.text = "%d / %d  HP" % [_player.current_health, _player.max_health]

func _on_health_changed(_current: int, _max_hp: int) -> void:
	_update_health_display()

func _get_item_color(item: Dictionary) -> Color:
	var t: String = item.get("type", "")
	match t:
		"tool": return Color(0.5, 0.5, 0.6, 0.9)
		"weapon": return Color(0.7, 0.4, 0.3, 0.9)
		"material": return Color(0.4, 0.5, 0.4, 0.9)
		"food": return Color(0.7, 0.5, 0.3, 0.9)
		"placeable": return Color(0.5, 0.6, 0.7, 0.9)
		_: return Color(0.35, 0.35, 0.45, 0.9)

func _on_toggle_inventory(_data = null) -> void:
	pass

func _on_toggle_map(_data = null) -> void:
	pass