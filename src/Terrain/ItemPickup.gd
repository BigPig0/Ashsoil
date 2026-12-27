extends StaticBody3D
class_name ItemPickup
## 地面掉落物（Phase 5 后期，策划 §2.12 死亡掉落）：低模方块 + 名字标签，点击拾取入包

var item_data: Dictionary = {}
## 存在时长（秒）；<= 0 表示永久存在（§2.12 死亡掉落包按世界规则设置）
var lifetime: float = -1.0
var _age: float = 0.0

var _label: Label3D = null
var _label_player: Node3D = null
var _label_range_sq: float = 25.0
var _label_interval: float = 0.25
var _label_tick: float = 0.0
var _mesh: MeshInstance3D = null
var _model: Node3D = null


func setup(item: Dictionary) -> void:
	item_data = item


func _ready() -> void:
	add_to_group("item_pickups")
	# 优先加载数据指定的 3D 模型（本体内置或 MOD 资产）；缺失回退占位方块
	var model: Node3D = PathResolver.load_model_for_data(item_data)
	if model != null:
		var pickup_scale: float = float(item_data.get("pickup_scale", 0.0))
		if pickup_scale > 0.0:
			model.scale *= pickup_scale
		_model = model
		add_child(model)
	else:
		var mat: StandardMaterial3D = StandardMaterial3D.new()
		mat.albedo_color = Color(0.85, 0.75, 0.4)
		mat.roughness = 0.8
		_mesh = MeshInstance3D.new()
		var box: BoxMesh = BoxMesh.new()
		box.size = Vector3(0.32, 0.32, 0.32)
		_mesh.mesh = box
		_mesh.position = Vector3(0, 0.25, 0)
		_mesh.material_override = mat
		add_child(_mesh)
	var col: CollisionShape3D = CollisionShape3D.new()
	var shape: BoxShape3D = BoxShape3D.new()
	shape.size = Vector3(0.5, 0.6, 0.5)
	col.shape = shape
	col.position = Vector3(0, 0.3, 0)
	add_child(col)
	_label = Label3D.new()
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_label.font_size = 18
	_label.outline_size = 5
	_label.position = Vector3(0, 0.75, 0)
	_label.text = "%s ×%d" % [I18nManager.data_display_name(item_data, "?"), int(item_data.get("quantity", 1))]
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
	# 到期消失（死亡掉落包）；永久掉落物 lifetime <= 0
	if lifetime > 0.0:
		_age += delta
		if _age >= lifetime:
			queue_free()
			return
	# 上下浮动 + 自旋（拾取目标显眼）
	if _model != null:
		_model.rotation.y += delta * 1.2
		_model.position.y = sin(Time.get_ticks_msec() / 1000.0 * 2.0) * 0.04
	elif _mesh != null:
		_mesh.rotation.y += delta * 1.5
		_mesh.position.y = 0.25 + sin(Time.get_ticks_msec() / 1000.0 * 2.0) * 0.05


func _update_label_proximity() -> void:
	if _label == null:
		return
	if _label_player == null or not is_instance_valid(_label_player):
		_label_player = WorldLabel.find_player(self)
	if _label_player == null:
		_label.visible = false
		return
	_label.visible = _label_player.global_position.distance_squared_to(global_position) <= _label_range_sq
