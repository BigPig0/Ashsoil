extends StaticBody3D
class_name PlacedItemProp
## 放置到世界中的物品（如火把）：数据驱动模型 + 可选光源 + 小碰撞体
## 与建筑区分：不占用建筑网格，可在任意已校验地面放置；随世界实体快照持久化。
## 回收：采集攻击拆回可拾取物品小块（信号由 Main3D 生成 ItemPickup 并持久化）

signal destroyed(prop: Node3D)

var item_data: Dictionary = {}
var wall_mounted: bool = false		## 斜插墙面（不参与竖直重力支撑）
var _label: Label3D = null
var _label_player: Node3D = null
var _label_range_sq: float = 25.0
var _label_interval: float = 0.25
var _label_tick: float = 0.0
var _reclaimed: bool = false


func setup(data: Dictionary) -> void:
	item_data = data


func hit_by_tool(attack_types: Array, _damage: float, _source: Node) -> String:
	## 可放置物品（火把等）：采集攻击拆回掉落物小块
	if _reclaimed:
		return ""
	if not BuildingProp.reclaim_attack_matches(attack_types, item_data.get("reclaim_attack_types", null)):
		return I18nManager.t("game.building.need_gather_tool")
	_reclaimed = true
	destroyed.emit(self)
	return ""


func _ready() -> void:
	add_to_group("placed_items3d")
	var model: Node3D = PathResolver.load_model_for_data(item_data)
	if model != null:
		add_child(model)
	else:
		var mesh: MeshInstance3D = MeshInstance3D.new()
		var box: BoxMesh = BoxMesh.new()
		box.size = Vector3(0.25, 0.5, 0.25)
		mesh.mesh = box
		mesh.position = Vector3(0, 0.25, 0)
		var mat: StandardMaterial3D = StandardMaterial3D.new()
		mat.albedo_color = Color(0.72, 0.52, 0.30)
		mat.roughness = 1.0
		mesh.material_override = mat
		add_child(mesh)
	var light_radius: float = float(item_data.get("light_radius", 0))
	if light_radius > 0.0:
		var light: OmniLight3D = OmniLight3D.new()
		light.omni_range = light_radius
		light.light_energy = 1.1
		light.light_color = Color(1.0, 0.78, 0.42)
		light.position = Vector3(0, 0.6, 0)
		add_child(light)
	var col: CollisionShape3D = CollisionShape3D.new()
	var shape: CylinderShape3D = CylinderShape3D.new()
	shape.radius = 0.18
	shape.height = 0.6
	col.shape = shape
	col.position = Vector3(0, 0.3, 0)
	add_child(col)
	_label = Label3D.new()
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_label.font_size = 16
	_label.outline_size = 4
	_label.text = I18nManager.data_display_name(item_data, "?")
	_label.position = Vector3(0, 1.0, 0)
	WorldLabel.apply_shading(_label)
	_label_range_sq = WorldLabel.visible_range_sq()
	_label_interval = WorldLabel.update_interval()
	_label.visible = false
	add_child(_label)


func _process(delta: float) -> void:
	_label_tick -= delta
	if _label_tick <= 0.0:
		_label_tick = _label_interval
		_update_label_proximity()


func _update_label_proximity() -> void:
	if _label == null:
		return
	if _label_player == null or not is_instance_valid(_label_player):
		_label_player = WorldLabel.find_player(self)
	if _label_player == null:
		_label.visible = false
		return
	_label.visible = _label_player.global_position.distance_squared_to(global_position) <= _label_range_sq
