extends Control
class_name MainMenu
## 主菜单场景根节点
## 实现策划案 §8.1.1 主菜单与单人游戏流程链
##
## 子 UI 切换通过 show/hide 实现:
##   [显示主页] → 单人游戏 → [角色选择] → 选中并继续 → [世界选择]
##                                          → 新建角色 → [角色创建] → 确认 → [角色选择]
##                                              → [世界选择] → 新建世界 → [世界创建] → 确认 → [世界选择]
##                                                          → 选中并进入游戏 → GameManager.enter_game
##   [显示主页] → 加载存档 → [槽位选择] → 加载存档并进入游戏
##   [显示主页] → 设置 / MOD 管理
##
## GameManager.enter_game 触发后，SceneSwitcher 切换到 Main.tscn

# ============================================================
# UI 子节点（动态创建）
# ============================================================
var _home_panel: Control  # 主菜单按钮页
var _character_selection: CharacterSelectionUI
var _character_creation: CharacterCreationUI
var _world_selection: WorldSelectionUI
var _world_creation: WorldCreationUI
var _settings_panel: SettingsPanel
var _load_save_ui: SaveSlotsUI  # 加载存档界面（槽位选择）
var _mods_panel: ModsPanel  # §2.15.11 MOD 管理界面

# ============================================================
# Lifecycle
# ============================================================
func _ready() -> void:
	_build_home_panel()
	_create_sub_uis()
	_show_home()
	# 等待 MOD 加载完成
	if not ModManager.get_mod_count() > 0:
		ModManager.all_mods_loaded.connect(_on_mods_loaded)
	else:
		_on_mods_loaded()

func _on_mods_loaded() -> void:
	print("[MainMenu] 所有 MOD 加载完成，主菜单就绪")

# ============================================================
# Home Panel (主菜单按钮页)
# ============================================================
func _build_home_panel() -> void:
	_home_panel = Control.new()
	_home_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_home_panel)

	# 背景
	var bg: ColorRect = ColorRect.new()
	bg.color = Color(0.05, 0.05, 0.08, 1.0)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	_home_panel.add_child(bg)

	# 标题
	var title: Label = Label.new()
	title.text = "灰壤：觉醒之地"
	title.add_theme_font_size_override("font_size", 48)
	title.add_theme_color_override("font_color", Color(0.9, 0.7, 0.3))
	title.position = Vector2(0, 100)
	title.size = Vector2(get_viewport().get_visible_rect().size.x, 80)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_home_panel.add_child(title)

	# 副标题
	var subtitle: Label = Label.new()
	subtitle.text = "Ashsoil: Awakened Land"
	subtitle.add_theme_font_size_override("font_size", 18)
	subtitle.add_theme_color_override("font_color", Color(0.6, 0.6, 0.6))
	subtitle.position = Vector2(0, 180)
	subtitle.size = Vector2(get_viewport().get_visible_rect().size.x, 30)
	subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_home_panel.add_child(subtitle)

	# 按钮容器（居中）
	var button_container: VBoxContainer = VBoxContainer.new()
	var screen_w: float = get_viewport().get_visible_rect().size.x
	button_container.position = Vector2(screen_w / 2 - 110, 260)
	button_container.size = Vector2(220, 380)
	button_container.add_theme_constant_override("separation", 12)
	_home_panel.add_child(button_container)

	_add_menu_button(button_container, "单人游戏", _on_singleplayer_pressed)
	_add_menu_button(button_container, "加载存档", _on_load_save_pressed)
	_add_menu_button(button_container, "设置", _on_settings_pressed)
	_add_menu_button(button_container, "MOD 管理", _on_mods_pressed)
	_add_menu_button(button_container, "退出游戏", _on_quit_pressed)

func _add_menu_button(parent: Control, text: String, callback: Callable) -> Button:
	var btn: Button = Button.new()
	btn.text = text
	btn.custom_minimum_size = Vector2(220, 50)
	btn.add_theme_font_size_override("font_size", 18)
	btn.pressed.connect(callback)
	parent.add_child(btn)
	return btn

# ============================================================
# Sub-UIs
# ============================================================
func _create_sub_uis() -> void:
	# 角色选择/创建 UI 会立即构建 SkeletonCharacter 预览，需等核心数据（character_parts/skeleton）加载完，
	# 否则出现「部件配置缺失 / 骨骼回退」的泛滥 WARNING 且预览空白。ModManager 数据为延迟加载。
	if not ModManager.is_loaded:
		await ModManager.all_mods_loaded

	# 角色选择
	_character_selection = CharacterSelectionUI.new()
	_character_selection.set_anchors_preset(Control.PRESET_FULL_RECT)
	_character_selection.continue_pressed.connect(_on_character_selected)
	_character_selection.create_new_pressed.connect(_on_create_new_character)
	_character_selection.back_pressed.connect(_show_home)
	add_child(_character_selection)

	# 角色创建
	_character_creation = CharacterCreationUI.new()
	_character_creation.set_anchors_preset(Control.PRESET_FULL_RECT)
	_character_creation.confirmed.connect(_on_character_created)
	_character_creation.cancelled.connect(_show_character_selection)
	add_child(_character_creation)

	# 世界选择
	_world_selection = WorldSelectionUI.new()
	_world_selection.set_anchors_preset(Control.PRESET_FULL_RECT)
	_world_selection.continue_pressed.connect(_on_world_selected)
	_world_selection.create_new_pressed.connect(_on_create_new_world)
	_world_selection.back_pressed.connect(_show_character_selection)
	add_child(_world_selection)

	# 世界创建
	_world_creation = WorldCreationUI.new()
	_world_creation.set_anchors_preset(Control.PRESET_FULL_RECT)
	_world_creation.confirmed.connect(_on_world_created)
	_world_creation.cancelled.connect(_show_world_selection)
	add_child(_world_creation)

	# 设置面板
	_settings_panel = SettingsPanel.new()
	_settings_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	_settings_panel.back_pressed.connect(_show_home)
	add_child(_settings_panel)

	# 加载存档面板（SaveSlotsUI 加载模式）
	_load_save_ui = SaveSlotsUI.new()
	_load_save_ui.set_anchors_preset(Control.PRESET_FULL_RECT)
	_load_save_ui.back_pressed.connect(_show_home)
	_load_save_ui.load_requested.connect(_on_load_save_slot_selected)
	add_child(_load_save_ui)

	# §2.15.11 MOD 管理面板
	_mods_panel = ModsPanel.new()
	_mods_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	_mods_panel.back_pressed.connect(_show_home)
	add_child(_mods_panel)

	# 子 UI 全部创建完成（可能因等待数据加载而异步）后，确保回到主页，
	# 避免异步期间新建的子 UI 默认可见叠在主菜单上
	_show_home()

# ============================================================
# Panel Switching
# ============================================================
func _hide_all_panels() -> void:
	if _home_panel:
		_home_panel.visible = false
	if _character_selection:
		_character_selection.visible = false
	if _character_creation:
		_character_creation.visible = false
	if _world_selection:
		_world_selection.visible = false
	if _world_creation:
		_world_creation.visible = false
	if _settings_panel:
		_settings_panel.visible = false
	if _load_save_ui:
		_load_save_ui.visible = false
	if _mods_panel:
		_mods_panel.visible = false

func _show_home() -> void:
	_hide_all_panels()
	_home_panel.visible = true
	GameManager.change_state(GameManager.GameState.MAIN_MENU)

func _show_character_selection() -> void:
	_hide_all_panels()
	_character_selection.visible = true
	_character_selection.refresh()
	GameManager.change_state(GameManager.GameState.CHARACTER_SELECT)

func _show_character_creation() -> void:
	_hide_all_panels()
	# CharacterCreationUI 自身 queue_free 后需要重新创建
	if not is_instance_valid(_character_creation):
		_character_creation = CharacterCreationUI.new()
		_character_creation.set_anchors_preset(Control.PRESET_FULL_RECT)
		_character_creation.confirmed.connect(_on_character_created)
		_character_creation.cancelled.connect(_show_character_selection)
		add_child(_character_creation)
	_character_creation.visible = true
	GameManager.change_state(GameManager.GameState.CHARACTER_CREATE)

func _show_world_selection() -> void:
	_hide_all_panels()
	if not is_instance_valid(_world_selection):
		_world_selection = WorldSelectionUI.new()
		_world_selection.set_anchors_preset(Control.PRESET_FULL_RECT)
		_world_selection.continue_pressed.connect(_on_world_selected)
		_world_selection.create_new_pressed.connect(_on_create_new_world)
		_world_selection.back_pressed.connect(_show_character_selection)
		add_child(_world_selection)
	_world_selection.visible = true
	_world_selection.refresh()
	GameManager.change_state(GameManager.GameState.WORLD_SELECT)

func _show_world_creation() -> void:
	_hide_all_panels()
	if not is_instance_valid(_world_creation):
		_world_creation = WorldCreationUI.new()
		_world_creation.set_anchors_preset(Control.PRESET_FULL_RECT)
		_world_creation.confirmed.connect(_on_world_created)
		_world_creation.cancelled.connect(_show_world_selection)
		add_child(_world_creation)
	_world_creation.visible = true
	GameManager.change_state(GameManager.GameState.WORLD_CREATE)

# ============================================================
# Button Handlers - 主菜单
# ============================================================
func _on_singleplayer_pressed() -> void:
	_show_character_selection()

func _on_load_save_pressed() -> void:
	## 显示加载存档面板（槽位选择，加载模式）
	_hide_all_panels()
	_load_save_ui.show_for_load()

func _on_load_save_slot_selected(world_id: String, slot: int) -> void:
	## 玩家在加载存档 UI 中选定一个槽位
	## 1. 加载世界元数据 + 玩家+世界快照到 GameManager.current_save_data
	## 2. 设置当前角色（从角色数据 last_played_world 推断）
	## 3. 切换到 Main.tscn，由 Main 读取 current_save_data 应用存档
	var world_meta: Dictionary = SaveSystem.load_world_meta(world_id)
	if world_meta.is_empty():
		push_error("[MainMenu] 无法加载世界 %s 元数据" % world_id)
		return
	# 选择该世界：写入 GameManager.current_world_meta
	GameManager.select_world(world_meta)
	# 通过角色数据 last_played_world 推断关联角色（若无则用空角色，Main.tscn 走默认）
	var char_data: Dictionary = _find_character_for_world(world_id)
	if not char_data.is_empty():
		GameManager.select_character(char_data)
	# 调用 load_game 把 player.dat + world.dat 读入 current_save_data
	var ok: bool = GameManager.load_game(slot)
	if not ok:
		push_error("[MainMenu] 加载槽位 %d 失败" % slot)
		return
	# 进入游戏（V4.0：读档 → 3D 世界读取 3D 自动存档；旧 2D 存档格式已废弃，无需迁移）
	GameManager.enter_game(GameManager.current_character, GameManager.current_world_meta)
	GameManager.load_3d_quicksave = true
	SceneSwitcher.change_scene_to_file("res://Scenes/Main3D.tscn")

## 查找与该世界最近关联的角色（遍历角色数据 last_played_world 匹配）
func _find_character_for_world(world_id: String) -> Dictionary:
	for entry in SaveSystem.list_characters():
		if String(entry.get("last_played_world", "")) == world_id:
			var char_id: String = String(entry.get("char_id", ""))
			if not char_id.is_empty():
				return SaveSystem.load_character(char_id)
	return {}

func _on_settings_pressed() -> void:
	## 显示设置面板
	_hide_all_panels()
	_settings_panel.show_panel()

func _on_mods_pressed() -> void:
	## 显示 MOD 管理面板（§2.15.11）
	_hide_all_panels()
	_mods_panel.show_panel()

func _on_quit_pressed() -> void:
	get_tree().quit()

# ============================================================
# Sub-UI Signal Handlers
# ============================================================
func _on_character_selected(_char_data: Dictionary) -> void:
	# 角色选中并继续 → 进入世界选择
	_show_world_selection()

func _on_create_new_character() -> void:
	# 新建角色 → 进入角色创建
	_show_character_creation()

func _on_character_created(appearance: Dictionary, name: String, attributes: Dictionary = {}, skills: Array = []) -> void:
	# 角色创建确认 → GameManager 保存 → 回到角色选择
	GameManager.create_new_character(appearance, name, attributes, skills)
	_show_character_selection()

func _on_world_selected(_world_meta: Dictionary) -> void:
	# 世界选中并进入游戏 → GameManager.enter_game → 切换 Main3D.tscn（V4.0 3D 世界）
	GameManager.enter_game(GameManager.current_character, GameManager.current_world_meta)
	SceneSwitcher.change_scene_to_file("res://Scenes/Main3D.tscn")

func _on_create_new_world() -> void:
	# 新建世界 → 进入世界创建
	_show_world_creation()

func _on_world_created(_world_meta: Dictionary) -> void:
	# 世界创建确认 → 回到世界选择
	_show_world_selection()

