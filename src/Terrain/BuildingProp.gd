extends StaticBody3D
class_name BuildingProp
## 建筑实体（Phase 5）：buildings JSON 数据驱动放置 + Low-Poly 占位视觉 + 名字标签
##
## 特例：building.campfire 使用 CampfireProp（带光源）；其余为占位盒体
## 拆除（§2.10）：镐类工具攻击扣 hp，归零后发出 destroyed，由 Main3D 发放 salvage 回收材料

signal destroyed(prop: Node3D)

const FLASH_TIME: float = 0.15

var building_data: Dictionary = {}
var hp: float = 100.0
var max_hp: float = 100.0
var is_open: bool = false			## 门：是否开启（碰撞关闭 + 模型旋转）
var storage_items: Array = []		## 储物箱/储罐格物品（长度 = storage_slots）
var _model: Node3D = null			## 外部模型根（门开关旋转用）
var _col: CollisionShape3D = null	## 碰撞体（门开启时禁用）
var _blocks_movement: bool = false
var _reclaimed: bool = false

var _label: Label3D = null
var _material: StandardMaterial3D = null
var _flash_timer: float = 0.0


static func footprint(data: Dictionary) -> Vector2:
	## 建筑占地尺寸（米）：兼容 size=[w,d] 与 size={width,height} 两种数据写法
	var s: Variant = data.get("size", [1, 1])
	if s is Array and (s as Array).size() >= 2:
		return Vector2(maxf(float(s[0]), 0.5), maxf(float(s[1]), 0.5))
	if s is Dictionary:
		return Vector2(maxf(float(s.get("width", 1)), 0.5), maxf(float(s.get("height", 1)), 0.5))
	return Vector2.ONE


static func reclaim_attack_matches(attack_types: Array, configured: Variant = null) -> bool:
	## 可放置物回收攻击判定：默认接受采集/砍伐/挖掘（空手 harvest 亦可）
	var allowed: Array = ["harvest", "chop", "mine"]
	if configured is Array and not (configured as Array).is_empty():
		allowed = configured
	for at in attack_types:
		if not (at is Dictionary):
			continue
		var provided: String = str((at as Dictionary).get("attack_type", ""))
		for req in allowed:
			if DataRegistry.attack_type_matches(provided, str(req)):
				return true
	return false


func setup(data: Dictionary) -> void:
	building_data = data
	hp = float(data.get("hp", 100))
	max_hp = hp


func _ready() -> void:
	add_to_group("buildings3d")
	if is_door() or is_storage():
		add_to_group("interactables")
	var foot: Vector2 = footprint(building_data)
	var width: float = maxf(foot.x * 0.8, 0.6)
	var depth: float = maxf(foot.y * 0.8, 0.6)
	# 优先加载数据指定的 3D 模型（本体内置或 MOD 资产）；缺失回退 Low-Poly 占位盒体
	var model: Node3D = PathResolver.load_model_for_data(building_data)
	if model != null:
		_model = model
		add_child(model)
	else:
		var mat: StandardMaterial3D = StandardMaterial3D.new()
		mat.albedo_color = Color(0.62, 0.5, 0.36)
		mat.roughness = 1.0
		_material = mat
		var body: MeshInstance3D = MeshInstance3D.new()
		var box: BoxMesh = BoxMesh.new()
		box.size = Vector3(width, 1.4, depth)
		body.mesh = box
		body.position = Vector3(0, 0.7, 0)
		body.material_override = mat
		add_child(body)
	var col: CollisionShape3D = CollisionShape3D.new()
	var shape: BoxShape3D = BoxShape3D.new()
	shape.size = Vector3(width, 1.4, depth)
	col.shape = shape
	col.position = Vector3(0, 0.7, 0)
	add_child(col)
	_label = Label3D.new()
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_label.font_size = 22
	_label.outline_size = 5
	_label.text = I18nManager.data_display_name(building_data, "game.building.name")
	_label.position = Vector3(0, 1.9, 0)
	add_child(_label)
	_col = col
	_blocks_movement = bool(building_data.get("blocks_movement", false))
	if not _blocks_movement:
		col.disabled = true
	var slots: int = int(building_data.get("storage_slots", 0))
	if slots > 0 and storage_items.size() != slots:
		storage_items.resize(slots)
		storage_items.fill(null)
	if is_door():
		set_door_open(is_open, true)


func hit_by_tool(attack_types: Array, damage: float, _source: Node) -> String:
	## 可放置建筑（储物箱/篝火等）：采集攻击直接拆下为可拾取物品小块（不经 HP/回收材料）
	if bool(building_data.get("placeable", false)):
		if not bool(building_data.get("destructible", true)):
			return I18nManager.t("game.building.cannot_demolish")
		if _reclaimed:
			return ""
		if not reclaim_attack_matches(attack_types, building_data.get("reclaim_attack_types", null)):
			return I18nManager.t("game.building.need_gather_tool")
		_reclaimed = true
		destroyed.emit(self)
		return ""
	## 拆除（§2.10）：仅镐类工具（attack_type=mine）可拆；hp 归零发出 destroyed
	if not bool(building_data.get("destructible", true)):
		return I18nManager.t("game.building.cannot_demolish")
	var can_mine: bool = false
	for at in attack_types:
		if at is Dictionary and DataRegistry.attack_type_matches(str((at as Dictionary).get("attack_type", "")), "mine"):
			can_mine = true
			break
	if not can_mine:
		return I18nManager.t("game.build.need_pickaxe")
	hp = maxf(0.0, hp - damage)
	if damage > 0.0:
		EventBus.emit("damage_number", {
			"amount": damage,
			"position": global_position + Vector3(0, 1.0, 0),
			"kind": "building",
			"from_player": _source is Player3D,
		})
	_flash_timer = FLASH_TIME
	if _label != null:
		_label.text = I18nManager.t("game.building.label", {
		"name": I18nManager.data_display_name(building_data, "game.building.name"),
		"hp": int(ceili(hp)),
	})
	if hp <= 0.0:
		destroyed.emit(self)
	return ""


func _process(delta: float) -> void:
	if _flash_timer > 0.0:
		_flash_timer = maxf(_flash_timer - delta, 0.0)
		if _material != null:
			_material.emission_enabled = _flash_timer > 0.0
			_material.emission = Color(0.7, 0.1, 0.1)


# ---------- 互动（F）：储物箱 / 门 ----------

func is_door() -> bool:
	return str(building_data.get("function", "")) == "door"


func is_storage() -> bool:
	return str(building_data.get("function", "")) == "storage" and int(building_data.get("storage_slots", 0)) > 0


func set_door_open(open: bool, _instant: bool = false) -> void:
	## 开门：关闭碰撞并旋转门模型；关门恢复
	is_open = open
	if _col != null:
		_col.disabled = is_open or not _blocks_movement
	if _model != null:
		_model.rotation.y = PI * 0.5 if is_open else 0.0


func toggle_door() -> void:
	set_door_open(not is_open)


func get_interact_prompt_key() -> String:
	if is_door():
		var key: String = str(building_data.get("interact_prompt_close" if is_open else "interact_prompt_open", ""))
		if key.is_empty():
			key = "game.interact.door_close" if is_open else "game.interact.door_open"
		return key
	if is_storage():
		var key2: String = str(building_data.get("interact_prompt", "game.interact.open"))
		return key2 if not key2.is_empty() else "game.interact.open"
	return ""


func get_interact_height() -> float:
	if is_door():
		return 2.25
	return 1.55
