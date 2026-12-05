extends StaticBody3D
class_name BuildingProp
## 建筑实体（Phase 5）：buildings JSON 数据驱动放置 + Low-Poly 占位视觉 + 名字标签
##
## 特例：building.campfire 使用 CampfireProp（带光源）；其余为占位盒体
## interactable 建筑的交互（工作台制作等）Phase 5 后期接通

var building_data: Dictionary = {}

var _label: Label3D = null


func setup(data: Dictionary) -> void:
	building_data = data


func _ready() -> void:
	add_to_group("buildings3d")
	var size: Array = building_data.get("size", [1, 1])
	var width: float = maxf(float(size[0]) * 0.8, 0.6)
	var depth: float = maxf(float(size[1]) * 0.8, 0.6)
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_color = Color(0.62, 0.5, 0.36)
	mat.roughness = 1.0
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
	_label.text = str(building_data.get("name", "建筑"))
	_label.position = Vector3(0, 1.9, 0)
	add_child(_label)
	if bool(building_data.get("blocks_movement", false)):
		pass	# 碰撞体已生效
	else:
		col.disabled = true
