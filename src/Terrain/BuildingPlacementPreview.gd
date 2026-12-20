extends Node3D
class_name BuildingPlacementPreview
## 建造放置虚影（参考命令与征服 3 / 魔兽争霸 3 的 RTS 放置手感）
##
## 组成：
## - 建筑模型（数据 model 字段，缺失回退 Low-Poly 盒体）
## - 模型整体覆盖一层绿/红滤镜（可放置=绿，不可=红）
## - 地面足迹框（半透明底面 + 四边描边 + 正面朝向标记）
##
## 仅为视觉预览：无碰撞体、不加入 buildings3d 组，不阻挡射线/角色。

const COLOR_VALID: Color = Color(0.24, 0.98, 0.34)
const COLOR_INVALID: Color = Color(0.98, 0.24, 0.16)
const COLOR_UNAFFORDABLE: Color = Color(0.66, 0.68, 0.72)

## 过滤光状态（批量建造：绿色可建 / 红色地形不可建 / 灰色材料不足）
enum Tint { INVALID = 0, VALID = 1, UNAFFORDABLE = 2 }

var _overlay: StandardMaterial3D = null			## 模型整体滤镜（ADD 混合）
var _foot_fill: StandardMaterial3D = null		## 足迹底面
var _foot_edge: StandardMaterial3D = null		## 足迹描边 / 朝向标记
var _valid: bool = false
var _tint_state: int = Tint.INVALID
var _footprint_nodes: Array = []
var _footprint_visible: bool = true


func setup(data: Dictionary, is_plot: bool = false, is_plant: bool = false) -> void:
	## 按数据创建虚影；is_plot=耕地薄土层，is_plant=植物幼苗/树苗
	for child in get_children():
		child.queue_free()
	# 模型滤镜（叠加在所有网格之上）
	_overlay = StandardMaterial3D.new()
	_overlay.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_overlay.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_overlay.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_overlay.cull_mode = BaseMaterial3D.CULL_DISABLED
	_overlay.albedo_color = Color(COLOR_INVALID.r, COLOR_INVALID.g, COLOR_INVALID.b, 0.32)
	if is_plant:
		var plant_model_path: String = str(data.get("model", ""))
		var plant_model: Node3D = PathResolver.load_model_for_data(data) if plant_model_path != "" else null
		if plant_model != null:
			plant_model.scale = Vector3.ONE * float(data.get("preview_scale", 0.35))
			add_child(plant_model)
			_disable_shadows(plant_model)
			_apply_overlay(plant_model)
		else:
			var sprout: MeshInstance3D = MeshInstance3D.new()
			var cone: CylinderMesh = CylinderMesh.new()
			cone.top_radius = 0.02
			cone.bottom_radius = 0.18
			cone.height = 0.5
			sprout.mesh = cone
			sprout.position = Vector3(0, 0.25, 0)
			var sprout_mat: StandardMaterial3D = StandardMaterial3D.new()
			sprout_mat.albedo_color = Color(0.42, 0.72, 0.32)
			sprout_mat.roughness = 1.0
			sprout.material_override = sprout_mat
			add_child(sprout)
			_apply_overlay(sprout)
	elif is_plot:
		var soil: MeshInstance3D = MeshInstance3D.new()
		var soil_mesh: BoxMesh = BoxMesh.new()
		soil_mesh.size = Vector3(0.92, 0.10, 0.92)
		soil.mesh = soil_mesh
		soil.position = Vector3(0, 0.05, 0)
		var soil_mat: StandardMaterial3D = StandardMaterial3D.new()
		soil_mat.albedo_color = Color(0.40, 0.29, 0.18)
		soil_mat.roughness = 1.0
		soil.material_override = soil_mat
		soil.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(soil)
		_apply_overlay(soil)
	else:
		var model: Node3D = PathResolver.load_model_for_data(data)
		if model != null:
			add_child(model)
			_disable_shadows(model)
			_apply_overlay(model)
		else:
			var body: MeshInstance3D = MeshInstance3D.new()
			var box: BoxMesh = BoxMesh.new()
			var foot: Vector2 = BuildingProp.footprint(data)
			box.size = Vector3(maxf(foot.x * 0.8, 0.6), 1.4, maxf(foot.y * 0.8, 0.6))
			body.mesh = box
			body.position = Vector3(0, 0.7, 0)
			var mat: StandardMaterial3D = StandardMaterial3D.new()
			mat.albedo_color = Color(0.62, 0.5, 0.36)
			mat.roughness = 1.0
			body.material_override = mat
			body.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(body)
			_apply_overlay(body)
	var foot_size: Vector2 = BuildingProp.footprint(data) if not is_plot else Vector2.ONE
	_build_footprint(foot_size)
	set_state(false)


func _apply_overlay(node: Node) -> void:
	## 给模型的所有网格挂上整体滤镜
	if node is MeshInstance3D:
		(node as MeshInstance3D).material_overlay = _overlay
	for child in node.get_children():
		_apply_overlay(child)


func _disable_shadows(node: Node) -> void:
	if node is GeometryInstance3D:
		(node as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for child in node.get_children():
		_disable_shadows(child)


func _build_footprint(foot: Vector2) -> void:
	## 地面足迹：半透明面 + 四边描边 + 正面（-Z）朝向标记，避免斜坡 z-fighting 抬高 6cm
	_foot_fill = StandardMaterial3D.new()
	_foot_fill.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_foot_fill.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_foot_fill.cull_mode = BaseMaterial3D.CULL_DISABLED
	_foot_fill.albedo_color = Color(COLOR_INVALID.r, COLOR_INVALID.g, COLOR_INVALID.b, 0.16)
	_foot_edge = StandardMaterial3D.new()
	_foot_edge.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_foot_edge.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_foot_edge.albedo_color = Color(COLOR_INVALID.r, COLOR_INVALID.g, COLOR_INVALID.b, 0.9)

	_footprint_nodes.clear()
	var fill: MeshInstance3D = MeshInstance3D.new()
	var plane: PlaneMesh = PlaneMesh.new()
	plane.size = Vector2(maxf(foot.x - 0.06, 0.2), maxf(foot.y - 0.06, 0.2))
	fill.mesh = plane
	fill.position = Vector3(0, 0.06, 0)
	fill.material_override = _foot_fill
	fill.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(fill)
	_footprint_nodes.append(fill)

	var hx: float = foot.x * 0.5
	var hz: float = foot.y * 0.5
	var thickness: float = 0.06
	_add_edge_strip(Vector3(foot.x, 0.02, thickness), Vector3(0, 0.065, -hz))
	_add_edge_strip(Vector3(foot.x, 0.02, thickness), Vector3(0, 0.065, hz))
	_add_edge_strip(Vector3(thickness, 0.02, foot.y), Vector3(-hx, 0.065, 0))
	_add_edge_strip(Vector3(thickness, 0.02, foot.y), Vector3(hx, 0.065, 0))
	# 朝向标记（正面 -Z）：一小段亮边，旋转时可直观看出朝向
	_add_edge_strip(Vector3(minf(foot.x * 0.45, 1.0), 0.03, 0.16), Vector3(0, 0.08, -hz + 0.12))


func _add_edge_strip(size: Vector3, pos: Vector3) -> void:
	var strip: MeshInstance3D = MeshInstance3D.new()
	var box: BoxMesh = BoxMesh.new()
	box.size = size
	strip.mesh = box
	strip.position = pos
	strip.material_override = _foot_edge
	strip.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if not _footprint_visible:
		strip.visible = false
	add_child(strip)
	_footprint_nodes.append(strip)


func set_state(valid: bool) -> void:
	## 兼容入口：true=可建造（绿）/ false=不可建造（红）
	set_tint(Tint.VALID if valid else Tint.INVALID)


func set_tint(state: int) -> void:
	## 更新过滤光：绿=可建造 / 红=地形不可建 / 灰=材料不足
	_tint_state = state
	_valid = state == Tint.VALID
	var c: Color = COLOR_VALID
	if state == Tint.INVALID:
		c = COLOR_INVALID
	elif state == Tint.UNAFFORDABLE:
		c = COLOR_UNAFFORDABLE
	if _overlay != null:
		_overlay.albedo_color = Color(c.r, c.g, c.b, 0.42 if state != Tint.UNAFFORDABLE else 0.34)
	if _foot_fill != null:
		_foot_fill.albedo_color = Color(c.r, c.g, c.b, 0.20 if state != Tint.UNAFFORDABLE else 0.14)
	if _foot_edge != null:
		_foot_edge.albedo_color = Color(c.r, c.g, c.b, 0.95 if state != Tint.UNAFFORDABLE else 0.75)


func get_tint() -> int:
	return _tint_state


func is_valid() -> bool:
	return _valid


func set_footprint_visible(visible_now: bool) -> void:
	## 物品放置虚影只需要模型本身：隐藏地面方框足迹
	_footprint_visible = visible_now
	for n in _footprint_nodes:
		if n is Node3D and is_instance_valid(n):
			(n as Node3D).visible = visible_now


func is_footprint_visible() -> bool:
	return _footprint_visible


func set_preview(pos: Vector3, yaw: float) -> void:
	## 摆放位置（地面点）与绕 Y 轴朝向（弧度）
	global_position = pos
	rotation = Vector3(0, yaw, 0)


func set_preview_basis(pos: Vector3, basis: Basis) -> void:
	## 物品表面/墙面放置：按表面法线计算出的朝向摆放虚影
	global_transform = Transform3D(basis.orthonormalized(), pos)
