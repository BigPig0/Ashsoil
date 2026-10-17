extends Control
class_name CraftingUI
## 制作面板
## 按 C 键打开，显示可制作配方，消耗材料产出物品

const SLOT_SIZE: int = 48
const SLOT_GAP: int = 4

var _panel: Panel
var _visible: bool = false
var _player: Player
var _recipe_types: Array = []        # 所有配方分类
var _recipes: Array = []             # 所有配方
var _recipes_by_type: Dictionary = {}  # { "recipe_type.id": [recipe, ...] }
var _selected_category: String = ""  # 当前选中的配方分类
var _recipe_entries: Array[Dictionary] = []  # [{ recipe, button, materials_label }]
var _crafting: bool = false
var _craft_progress: float = 0.0
var _craft_target: float = 0.0
var _crafting_recipe: Dictionary = {}
var _craft_progress_bar: ColorRect

# 存储已制作的配方计数（用于解锁条件）
var _crafted_recipes: Dictionary = {}  # { "recipe.id": count }

func _ready() -> void:
	EventBus.subscribe("toggle_crafting", _on_toggle_crafting)
	_create_panel()
	hide()

func _create_panel() -> void:
	var viewport_size: Vector2 = get_viewport().get_visible_rect().size

	_panel = Panel.new()
	_panel.name = "CraftingPanel"
	var panel_size: Vector2 = Vector2(560, 400)
	_panel.size = panel_size
	_panel.position = Vector2((viewport_size.x - panel_size.x) / 2.0, (viewport_size.y - panel_size.y) / 2.0)

	var style: StyleBoxFlat = StyleBoxFlat.new()
	style.bg_color = Color(0.1, 0.1, 0.15, 0.95)
	style.border_width_left = 2
	style.border_width_right = 2
	style.border_width_top = 2
	style.border_width_bottom = 2
	style.border_color = Color(0.4, 0.4, 0.5)
	_panel.add_theme_stylebox_override("panel", style)
	add_child(_panel)

	# Close button
	var close_btn: Button = Button.new()
	close_btn.name = "CloseBtn"
	close_btn.text = "X"
	close_btn.position = panel_size - Vector2(30, 30)
	close_btn.size = Vector2(24, 24)
	close_btn.add_theme_font_size_override("font_size", 14)
	close_btn.pressed.connect(_on_close)
	_panel.add_child(close_btn)

	# Title
	var title: Label = Label.new()
	title.name = "Title"
	title.text = "制作"
	title.add_theme_font_size_override("font_size", 18)
	title.add_theme_color_override("font_color", Color.WHITE)
	title.position = Vector2(10, 8)
	_panel.add_child(title)

	# Craft progress bar
	_craft_progress_bar = ColorRect.new()
	_craft_progress_bar.name = "CraftProgress"
	_craft_progress_bar.size = Vector2(0, 6)
	_craft_progress_bar.color = Color(1.0, 0.85, 0.0, 0.9)
	_craft_progress_bar.position = Vector2(10, 36)
	_craft_progress_bar.visible = false
	_panel.add_child(_craft_progress_bar)

func _load_recipes() -> void:
	## 加载配方和配方分类数据
	_recipe_types.clear()
	_recipes.clear()
	_recipes_by_type.clear()
	_crafted_recipes.clear()

	# 加载配方分类
	var all_types: Array = DataRegistry.get_all("recipe_types")
	for t in all_types:
		if t is Dictionary:
			_recipe_types.append(t)

	# 按 order 排序
	_recipe_types.sort_custom(_compare_recipe_types)

	# 加载所有配方
	var all_recipes: Array = DataRegistry.get_all("recipes")
	var building_sys: BuildingSystem = get_node_or_null("/root/Main/BuildingSystem") as BuildingSystem

	for r in all_recipes:
		if r is Dictionary:
			# 检查解锁条件
			if not _is_recipe_unlocked(r):
				continue
			# 检查建筑要求（工作台附近、篝火附近）
			var recipe_type_id: String = r.get("recipe_type", "recipe_type.basic")
			var recipe_type_data: Dictionary = _get_recipe_type(recipe_type_id)
			if recipe_type_data.is_empty():
				continue
			var required_building: String = recipe_type_data.get("required_building", "")
			if required_building != "":
				if building_sys == null:
					continue
				if not _is_near_required_building(building_sys, required_building):
					continue
			_recipes.append(r)
			if not _recipes_by_type.has(recipe_type_id):
				_recipes_by_type[recipe_type_id] = []
			_recipes_by_type[recipe_type_id].append(r)

func _compare_recipe_types(a: Dictionary, b: Dictionary) -> bool:
	return a.get("order", 0) < b.get("order", 0)

func _is_recipe_unlocked(recipe: Dictionary) -> bool:
	## 检查配方的解锁条件是否满足
	var unlock: Dictionary = recipe.get("unlock_condition", {})
	if unlock.is_empty():
		return true

	var cond_type: String = unlock.get("type", "")
	if cond_type == "craft":
		var cond_id: String = unlock.get("id", "")
		var cond_count: int = unlock.get("count", 1)
		return _crafted_recipes.get(cond_id, 0) >= cond_count

	return true

func _is_near_required_building(building_sys: BuildingSystem, building_id: String) -> bool:
	## 检查玩家是否在所需建筑附近
	if not _player:
		return false
	match building_id:
		"building.workbench":
			return building_sys.is_near_workbench(_player.position)
		"building.campfire":
			return building_sys.is_near_campfire(_player.position)
	return true

func _get_recipe_type(type_id: String) -> Dictionary:
	for t in _recipe_types:
		if t.get("id") == type_id:
			return t
	return {}

func _on_toggle_crafting(_data = null) -> void:
	_visible = not _visible
	if _visible:
		_ensure_player()
		_load_recipes()
		_refresh_category_buttons()
		if _recipe_types.size() > 0:
			_selected_category = _recipe_types[0].get("id", "")
			_refresh_recipe_list()
		show()
	else:
		_clear_recipe_list()
		_clear_category_buttons()
		hide()

func _on_close() -> void:
	_visible = false
	_clear_recipe_list()
	_clear_category_buttons()
	hide()

func _ensure_player() -> void:
	if not _player or not is_instance_valid(_player):
		_player = get_tree().get_first_node_in_group("player") as Player

func _clear_category_buttons() -> void:
	## 清除分类按钮
	for child in _panel.get_children():
		if child.name.begins_with("CatBtn"):
			child.queue_free()

func _clear_recipe_list() -> void:
	## 清除配方列表
	for entry in _recipe_entries:
		for child in entry.values():
			if child is Node:
				child.queue_free()
	_recipe_entries.clear()

func _refresh_category_buttons() -> void:
	_clear_category_buttons()
	var y: int = 50
	for t in _recipe_types:
		var btn: Button = Button.new()
		btn.name = "CatBtn_%s" % t.get("id", "")
		btn.text = t.get("name", "未知")
		btn.size = Vector2(120, 30)
		btn.position = Vector2(10, y)
		btn.add_theme_font_size_override("font_size", 13)
		btn.pressed.connect(_on_category_selected.bind(t.get("id", "")))
		_panel.add_child(btn)
		y += 34

func _on_category_selected(cat_id: String) -> void:
	_selected_category = cat_id
	_refresh_recipe_list()

func _refresh_recipe_list() -> void:
	_clear_recipe_list()
	if not _player:
		return

	var recipes: Array = _recipes_by_type.get(_selected_category, [])
	var panel_size: Vector2 = _panel.size
	var start_x: int = 140
	var start_y: int = 50
	var y: int = start_y

	for recipe in recipes:
		if recipe is Dictionary:
			_create_recipe_entry(recipe, start_x, y, panel_size.x - start_x - 10)
			y += 80

func _create_recipe_entry(recipe: Dictionary, x: int, y: int, max_width: int) -> void:
	## 创建单个配方条目
	var panel_pos: Vector2 = _panel.position

	# 产出物品名称
	var name_label: Label = Label.new()
	name_label.name = "RecipeName"
	name_label.text = recipe.get("name", "未知配方")
	name_label.add_theme_font_size_override("font_size", 14)
	name_label.add_theme_color_override("font_color", Color.WHITE)
	name_label.position = Vector2(x, y)
	name_label.size = Vector2(200, 20)
	_panel.add_child(name_label)

	# 材料列表
	var materials: Array = recipe.get("materials", [])
	var mat_text: String = ""
	var can_craft: bool = true
	for mat in materials:
		var mat_id: String = mat.get("id", "")
		var mat_count: int = mat.get("count", 1)
		var mat_data = DataRegistry.get_item(mat_id)
		var mat_name: String = mat_id
		if mat_data != null and mat_data is Dictionary:
			mat_name = mat_data.get("name", mat_id)
		var has_count: int = _count_item(mat_id)
		var enough: bool = has_count >= mat_count
		if not enough:
			can_craft = false
		mat_text += "%s x%d (%d/%d)  " % [mat_name, mat_count, has_count, mat_count]

	var mats_label: Label = Label.new()
	mats_label.name = "RecipeMats"
	mats_label.text = mat_text
	mats_label.add_theme_font_size_override("font_size", 11)
	mats_label.add_theme_color_override("font_color", Color(0.7, 0.7, 0.7))
	mats_label.position = Vector2(x, y + 22)
	mats_label.size = Vector2(max_width - 60, 16)
	mats_label.clip_text = true
	_panel.add_child(mats_label)

	# 制作时间
	var craft_time: float = float(recipe.get("craft_time", 2.0))
	var time_label: Label = Label.new()
	time_label.name = "RecipeTime"
	time_label.text = "%.1f秒" % craft_time
	time_label.add_theme_font_size_override("font_size", 10)
	time_label.add_theme_color_override("font_color", Color(0.5, 0.5, 0.5))
	time_label.position = Vector2(x, y + 40)
	_panel.add_child(time_label)

	# 制作按钮
	var craft_btn: Button = Button.new()
	craft_btn.name = "CraftBtn"
	craft_btn.text = "制作"
	craft_btn.size = Vector2(60, 28)
	craft_btn.position = Vector2(x + max_width - 80, y + 34)
	craft_btn.add_theme_font_size_override("font_size", 12)
	craft_btn.disabled = not can_craft
	craft_btn.pressed.connect(_on_craft_pressed.bind(recipe))
	_panel.add_child(craft_btn)

	_recipe_entries.append({
		"recipe": recipe,
		"button": craft_btn,
		"materials_label": mats_label
	})

func _count_item(item_id: String) -> int:
	## 统计玩家背包中某物品的总数量
	if not _player:
		return 0
	var count: int = 0
	# 物品恒在背包（快捷栏仅引用），只统计背包
	for item in _player.inventory:
		if item != null and item is Dictionary and item.get("id") == item_id:
			count += item.get("quantity", 1)
	return count

func _remove_item_from_player(item_id: String, count: int) -> bool:
	## 从玩家背包中移除指定数量的物品
	if not _player:
		return false
	var remaining: int = count

	# 从主背包移除
	for i in range(_player.inventory.size()):
		if remaining <= 0:
			break
		var item = _player.inventory[i]
		if item != null and item is Dictionary and item.get("id") == item_id:
			var qty: int = item.get("quantity", 1)
			if qty <= remaining:
				remaining -= qty
				_player.clear_inventory_slot(i)  # 清空并解绑引用
			else:
				item["quantity"] = qty - remaining
				remaining = 0

	return remaining <= 0

func _add_item_to_player(item_id: String, count: int) -> void:
	## 将物品添加到玩家背包（快捷栏仅引用，物品恒在背包）
	if not _player:
		return
	var item_data = DataRegistry.get_item(item_id)
	if item_data == null or not (item_data is Dictionary):
		# 尝试从其他分类获取
		item_data = DataRegistry.get_data("tools", item_id)
	if item_data == null or not (item_data is Dictionary):
		item_data = DataRegistry.get_data("buildings", item_id)
	if item_data == null or not (item_data is Dictionary):
		return

	for _i in range(count):
		_player.add_item(item_data, 1)

func _on_craft_pressed(recipe: Dictionary) -> void:
	## 点击制作按钮
	if _crafting:
		return

	# 检查材料
	var materials: Array = recipe.get("materials", [])
	for mat in materials:
		var mat_id: String = mat.get("id", "")
		var mat_count: int = mat.get("count", 1)
		if _count_item(mat_id) < mat_count:
			return

	# 开始制作
	_crafting = true
	_craft_progress = 0.0
	_craft_target = float(recipe.get("craft_time", 2.0))
	_crafting_recipe = recipe
	_craft_progress_bar.visible = true
	_craft_progress_bar.size.x = 0

func _process(delta: float) -> void:
	if not _visible:
		return
	if _crafting:
		_craft_progress += delta
		var ratio: float = clampf(_craft_progress / _craft_target, 0.0, 1.0)
		_craft_progress_bar.size.x = (_panel.size.x - 20) * ratio
		if _craft_progress >= _craft_target:
			_complete_craft()

func _complete_craft() -> void:
	## 完成制作
	# 扣除材料
	var materials: Array = _crafting_recipe.get("materials", [])
	for mat in materials:
		_remove_item_from_player(mat.get("id", ""), mat.get("count", 1))

	# 产出物品
	var result: Dictionary = _crafting_recipe.get("result", {})
	var result_id: String = result.get("id", "")
	var result_count: int = result.get("count", 1)
	_add_item_to_player(result_id, result_count)

	# 记录已制作配方
	var recipe_id: String = _crafting_recipe.get("id", "")
	var is_first_craft: bool = not _crafted_recipes.has(recipe_id)
	_crafted_recipes[recipe_id] = _crafted_recipes.get(recipe_id, 0) + 1

	# §5.3 疲劳期检测：首次制作新配方视为"可感知进步"，刷新疲劳计时
	if is_first_craft:
		ProgressionManager.on_unlock("recipe:%s" % recipe_id)

	# 重置制作状态
	_crafting = false
	_craft_progress = 0.0
	_craft_progress_bar.visible = false
	_crafting_recipe = {}

	# 刷新配方列表（解锁条件可能变化）
	_ensure_player()
	_load_recipes()
	_refresh_recipe_list()

	if is_instance_valid(_player):
		EventBus.emit("action_feedback", {"text": "制作完成: %s" % result.get("id", ""), "position": _player.position})