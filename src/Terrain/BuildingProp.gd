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


func setup(data: Dictionary) -> void:
	building_data = data
	hp = float(data.get("hp", 100))
	max_hp = hp


func _ready() -> void:
	add_to_group("buildings3d")
	var foot: Vector2 = footprint(building_data)
	var width: float = maxf(foot.x * 0.8, 0.6)
	var depth: float = maxf(foot.y * 0.8, 0.6)
	# 优先加载数据指定的 3D 模型（本体内置或 MOD 资产）；缺失回退 Low-Poly 占位盒体
	var model: Node3D = PathResolver.load_model_for_data(building_data)
	if model != null:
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
	if bool(building_data.get("blocks_movement", false)):
		pass	# 碰撞体已生效
	else:
		col.disabled = true


func hit_by_tool(attack_types: Array, damage: float, _source: Node) -> String:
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
