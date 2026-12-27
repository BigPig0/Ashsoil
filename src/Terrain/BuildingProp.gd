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
var _col: CollisionShape3D = null	## 碰撞体（独立门开启时禁用）
var _door_col: CollisionShape3D = null	## 可进入建筑门洞碰撞（开启时禁用）
var _door_pivot: Node3D = null		## 可进入建筑门铰链节点（开关旋转）
var _roof_nodes: Array = []			## 可进入建筑顶部节点（玩家在室内第三人称时隐藏）
var _interior_player: Node3D = null
var _interior_timer: float = 0.0
var _blocks_movement: bool = false
var _roof_cols: Array = []		## 可进入建筑屋顶斜坡碰撞
var _reclaimed: bool = false

var _label: Label3D = null
var _label_player: Node3D = null
var _label_range_sq: float = 25.0
var _label_interval: float = 0.25
var _label_tick: float = 0.0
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
	if is_door() or is_storage() or is_enterable() or is_crafting_station():
		add_to_group("interactables")
	_blocks_movement = bool(building_data.get("blocks_movement", false))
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
	if is_enterable():
		_build_enterable_setup()
	else:
		var col: CollisionShape3D = CollisionShape3D.new()
		var shape: BoxShape3D = BoxShape3D.new()
		shape.size = Vector3(width, 1.4, depth)
		col.shape = shape
		col.position = Vector3(0, 0.7, 0)
		add_child(col)
		_col = col
		if not _blocks_movement:
			col.disabled = true
	_label = Label3D.new()
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_label.font_size = 22
	_label.outline_size = 5
	_label.text = I18nManager.data_display_name(building_data, "game.building.name")
	_label.position = Vector3(0, 1.9, 0)
	WorldLabel.apply_shading(_label)
	_label_range_sq = WorldLabel.visible_range_sq()
	_label_interval = WorldLabel.update_interval()
	_label.visible = false
	add_child(_label)
	var slots: int = int(building_data.get("storage_slots", 0))
	if slots > 0 and storage_items.size() != slots:
		storage_items.resize(slots)
		storage_items.fill(null)
	if has_usable_door():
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
		if is_storage() and _storage_has_items():
			return I18nManager.t("game.interact.storage_not_empty")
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
	_label_tick -= delta
	if _label_tick <= 0.0:
		_label_tick = _label_interval
		_update_label_proximity()
	if _flash_timer > 0.0:
		_flash_timer = maxf(_flash_timer - delta, 0.0)
		if _material != null:
			_material.emission_enabled = _flash_timer > 0.0
			_material.emission = Color(0.7, 0.1, 0.1)
	if is_enterable() and not _roof_nodes.is_empty():
		_interior_timer -= delta
		if _interior_timer <= 0.0:
			_interior_timer = 0.15
			_update_roof_visibility()


func _update_label_proximity() -> void:
	## 仅近处显示（worldgen.world_labels.visible_range），远处隐藏避免夜里满屏文字
	if _label == null:
		return
	if _label_player == null or not is_instance_valid(_label_player):
		_label_player = WorldLabel.find_player(self)
	if _label_player == null:
		_label.visible = false
		return
	_label.visible = _label_player.global_position.distance_squared_to(global_position) <= _label_range_sq


# ---------- 互动（F）：储物箱 / 门 ----------

func is_door() -> bool:
	return str(building_data.get("function", "")) == "door"


func is_storage() -> bool:
	return str(building_data.get("function", "")) == "storage" and int(building_data.get("storage_slots", 0)) > 0


func _interior_cfg() -> Dictionary:
	var v = building_data.get("interior", {})
	return v if v is Dictionary else {}


func is_enterable() -> bool:
	## 可进入建筑（房屋/谷仓等）：数据需声明 enterable:true 与 interior 室内/门/屋顶参数
	return bool(building_data.get("enterable", false)) and not _interior_cfg().is_empty()


func has_usable_door() -> bool:
	return is_door() or is_enterable()


func get_station_recipe_types() -> Array:
	## 作为制作站可解锁的配方类型列表（F 制作）
	return DataRegistry.get_station_recipe_types(building_data)


func is_crafting_station() -> bool:
	return not get_station_recipe_types().is_empty()


func _storage_has_items() -> bool:
	for slot in storage_items:
		if slot is Dictionary and not (slot as Dictionary).is_empty() and int((slot as Dictionary).get("quantity", 1)) > 0:
			return true
	return false


func _add_collider_box(center: Vector3, size: Vector3) -> CollisionShape3D:
	var cs: CollisionShape3D = CollisionShape3D.new()
	var box: BoxShape3D = BoxShape3D.new()
	box.size = size
	cs.shape = box
	cs.position = center
	add_child(cs)
	if not _blocks_movement:
		cs.disabled = true
	return cs


func _player_in_interior() -> bool:
	## 玩家当前是否处于本建筑室内（用于储物建筑室内开启储物/第三人称隐藏屋顶）
	if not is_enterable():
		return false
	if _interior_player == null or not is_instance_valid(_interior_player):
		_interior_player = get_tree().get_first_node_in_group("player") as Node3D
	return _interior_player != null and _is_point_inside_interior(_interior_player.global_position)


func is_player_inside_interior() -> bool:
	return _player_in_interior()


func get_climb_top_y() -> float:
	## 可进入建筑：攀爬到墙顶（屋檐）即翻上屋顶；不把屋顶斜坡峰值作为攀爬终点
	if not is_enterable():
		return global_position.y
	var cfg: Dictionary = _interior_cfg()
	var h: float = maxf(float(cfg.get("height", 2.8)), 1.0)
	var base_h: float = maxf(float(cfg.get("base_height", 0.0)), 0.0)
	return global_position.y + base_h + h


func get_roof_surface_y_at(world_pos: Vector3) -> float:
	## 屋顶外表面世界高度（人字坡按 |x| 线性降低；含碰撞厚度）
	var cfg: Dictionary = _interior_cfg()
	var foot: Vector2 = footprint(building_data)
	var w: float = maxf(float(cfg.get("width", foot.x)), 1.5)
	var d: float = maxf(float(cfg.get("depth", foot.y)), 1.5)
	var h: float = maxf(float(cfg.get("height", 2.8)), 1.8)
	var base_h: float = maxf(float(cfg.get("base_height", 0.0)), 0.0)
	var roof_h: float = maxf(float(cfg.get("roof_height", 0.0)), 0.02)
	var thick: float = clampf(float(cfg.get("roof_thickness", 0.18)), 0.08, 0.6)
	var local: Vector3 = global_transform.affine_inverse() * world_pos
	var half_w: float = maxf(w * 0.5, 0.25)
	var lx: float = clampf(local.x, -half_w, half_w)
	var lz: float = clampf(local.z, -d * 0.5, d * 0.5)
	var slope_len: float = sqrt(half_w * half_w + roof_h * roof_h)
	var surf_y: float = base_h + h + roof_h * maxf(1.0 - absf(lx) / half_w, 0.0) + thick * (half_w / slope_len)
	return (global_transform * Vector3(lx, surf_y, lz)).y


func _build_roof_colliders(cfg: Dictionary, w: float, d: float, h: float, base_h: float) -> void:
	## 人字坡屋顶碰撞：左右两片斜面 Box，可站立且阻挡室内跳出/穿顶
	var roof_h: float = float(cfg.get("roof_height", 0.0))
	if roof_h <= 0.02:
		return
	var thick: float = clampf(float(cfg.get("roof_thickness", 0.18)), 0.08, 0.6)
	var half_w: float = maxf(w * 0.5, 0.25)
	var depth: float = maxf(d, 0.5)
	var slope_len: float = sqrt(half_w * half_w + roof_h * roof_h)
	var eave_y: float = base_h + h
	for side_v in [-1.0, 1.0]:
		var s: float = float(side_v)
		var dx: float = -s * half_w
		var slope_angle: float = atan2(roof_h, dx)
		var normal: Vector3 = Vector3(s * roof_h, half_w, 0.0).normalized()
		var center: Vector3 = Vector3(
			s * half_w * 0.5 + normal.x * thick * 0.5,
			eave_y + roof_h * 0.5 + normal.y * thick * 0.5,
			0.0)
		var cs: CollisionShape3D = CollisionShape3D.new()
		var box: BoxShape3D = BoxShape3D.new()
		box.size = Vector3(slope_len + 0.06, thick, depth)
		cs.shape = box
		cs.position = center
		cs.rotation.z = slope_angle
		add_child(cs)
		if not _blocks_movement:
			cs.disabled = true
		_roof_cols.append(cs)

func _build_enterable_setup() -> void:
	## 可进入建筑：四周墙体碰撞（门洞留缺口）+ 独立门碰撞 + 门铰链节点 + 屋顶节点缓存
	var cfg: Dictionary = _interior_cfg()
	var foot: Vector2 = footprint(building_data)
	var w: float = maxf(float(cfg.get("width", foot.x)), 1.5)
	var d: float = maxf(float(cfg.get("depth", foot.y)), 1.5)
	var h: float = maxf(float(cfg.get("height", 2.8)), 1.8)
	var t: float = clampf(float(cfg.get("wall_thickness", 0.18)), 0.06, 0.6)
	var base_h: float = maxf(float(cfg.get("base_height", 0.0)), 0.0)
	var wall_h: float = base_h + h
	var yc: float = wall_h * 0.5
	var door_v = cfg.get("door", {})
	var door_cfg: Dictionary = door_v if door_v is Dictionary else {}
	var dw: float = clampf(float(door_cfg.get("width", 1.0)), 0.6, maxf(w - t * 2.0 - 0.2, 0.7))
	var dh: float = clampf(float(door_cfg.get("height", 2.0)), 1.0, maxf(h - 0.15, 1.1))
	var side: String = str(door_cfg.get("side", "front"))
	var off: float = float(door_cfg.get("offset", 0.0))
	# 非门三面完整墙体
	if side != "front":
		_add_collider_box(Vector3(0.0, yc, -(d * 0.5 - t * 0.5)), Vector3(w, wall_h, t))
	if side != "back":
		_add_collider_box(Vector3(0.0, yc, d * 0.5 - t * 0.5), Vector3(w, wall_h, t))
	if side != "left":
		_add_collider_box(Vector3(-(w * 0.5 - t * 0.5), yc, 0.0), Vector3(t, wall_h, d))
	if side != "right":
		_add_collider_box(Vector3(w * 0.5 - t * 0.5, yc, 0.0), Vector3(t, wall_h, d))
	# 门所在墙面：门洞两侧墙段 + 门楣
	var horizontal: bool = side == "front" or side == "back"
	var span: float = w if horizontal else d
	var wall_pos: Vector3 = Vector3.ZERO
	if side == "front":
		wall_pos = Vector3(0.0, 0.0, -(d * 0.5 - t * 0.5))
	elif side == "back":
		wall_pos = Vector3(0.0, 0.0, d * 0.5 - t * 0.5)
	elif side == "left":
		wall_pos = Vector3(-(w * 0.5 - t * 0.5), 0.0, 0.0)
	else:
		wall_pos = Vector3(w * 0.5 - t * 0.5, 0.0, 0.0)
	var gap_lo: float = off - dw * 0.5
	var gap_hi: float = off + dw * 0.5
	var lo: float = -span * 0.5
	var hi: float = span * 0.5
	if gap_lo - lo > 0.02:
		var len_l: float = gap_lo - lo
		var ca_l: float = (lo + gap_lo) * 0.5
		var c_l: Vector3 = wall_pos
		var s_l: Vector3
		if horizontal:
			c_l.x += ca_l
			s_l = Vector3(len_l, wall_h, t)
		else:
			c_l.z += ca_l
			s_l = Vector3(t, wall_h, len_l)
		_add_collider_box(Vector3(c_l.x, yc, c_l.z), s_l)
	if hi - gap_hi > 0.02:
		var len_r: float = hi - gap_hi
		var ca_r: float = (gap_hi + hi) * 0.5
		var c_r: Vector3 = wall_pos
		var s_r: Vector3
		if horizontal:
			c_r.x += ca_r
			s_r = Vector3(len_r, wall_h, t)
		else:
			c_r.z += ca_r
			s_r = Vector3(t, wall_h, len_r)
		_add_collider_box(Vector3(c_r.x, yc, c_r.z), s_r)
	var lintel_h: float = wall_h - (base_h + dh)
	if lintel_h > 0.02:
		var ly: float = base_h + dh + lintel_h * 0.5
		var c_top: Vector3 = wall_pos
		var s_top: Vector3
		if horizontal:
			c_top.x += off
			s_top = Vector3(dw, lintel_h, t)
		else:
			c_top.z += off
			s_top = Vector3(t, lintel_h, dw)
		_add_collider_box(Vector3(c_top.x, ly, c_top.z), s_top)
	# 门碰撞：关闭阻挡，开启禁用
	var door_center: Vector3 = wall_pos
	var door_h_total: float = base_h + dh
	if horizontal:
		door_center.x += off
		_door_col = _add_collider_box(Vector3(door_center.x, door_h_total * 0.5, door_center.z),
			Vector3(dw, door_h_total, maxf(t, 0.12)))
	else:
		door_center.z += off
		_door_col = _add_collider_box(Vector3(door_center.x, door_h_total * 0.5, door_center.z),
			Vector3(maxf(t, 0.12), door_h_total, dw))
	_build_roof_colliders(cfg, w, d, h, base_h)
	# 模型门铰链 / 屋顶节点
	if _model != null:
		var door_node_name: String = str(cfg.get("door_node", "door_hinge"))
		var dn: Node = _model.find_child(door_node_name, true, false)
		if dn == null:
			dn = _model.find_child("door", true, false)
		if dn is Node3D:
			_door_pivot = dn as Node3D
		var roof_v = cfg.get("roof_nodes", ["roof"])
		var roof_names: Array = roof_v if roof_v is Array else []
		for rn_name in roof_names:
			var rn: Node = _model.find_child(str(rn_name), true, false)
			if rn is Node3D:
				_roof_nodes.append(rn)


func _is_point_inside_interior(world_pos: Vector3) -> bool:
	var cfg: Dictionary = _interior_cfg()
	var foot: Vector2 = footprint(building_data)
	var w: float = maxf(float(cfg.get("width", foot.x)), 1.5)
	var d: float = maxf(float(cfg.get("depth", foot.y)), 1.5)
	var h: float = maxf(float(cfg.get("height", 2.8)), 1.8)
	var base_h: float = maxf(float(cfg.get("base_height", 0.0)), 0.0)
	var local: Vector3 = global_transform.affine_inverse() * world_pos
	if local.y < -1.0 or local.y > base_h + h - 0.08:
		return false
	return absf(local.x) <= w * 0.5 - 0.02 and absf(local.z) <= d * 0.5 - 0.02


func _update_roof_visibility() -> void:
	## 玩家在室内且第三人称时隐藏建筑顶部，露出室内与角色；离开/第一人称恢复
	if _interior_player == null or not is_instance_valid(_interior_player):
		_interior_player = get_tree().get_first_node_in_group("player") as Node3D
	var hide_roof: bool = false
	if _interior_player != null:
		var fp: bool = false
		var fp_v = _interior_player.get("is_first_person")
		if fp_v != null:
			fp = bool(fp_v)
		if not fp and _is_point_inside_interior(_interior_player.global_position):
			hide_roof = true
	for rn in _roof_nodes:
		if rn is Node3D and is_instance_valid(rn):
			(rn as Node3D).visible = not hide_roof


func set_door_open(open: bool, _instant: bool = false) -> void:
	## 开门：关闭碰撞并旋转门模型；关门恢复（独立门旋转整模型，可进入建筑旋转门铰链）
	is_open = open
	if _col != null:
		_col.disabled = is_open or not _blocks_movement
	if _door_col != null:
		_door_col.disabled = is_open or not _blocks_movement
	if is_enterable():
		if _door_pivot != null:
			_door_pivot.rotation.y = PI * 0.5 if is_open else 0.0
	elif is_door() and _model != null:
		_model.rotation.y = PI * 0.5 if is_open else 0.0


func toggle_door() -> void:
	set_door_open(not is_open)


func get_interact_highlight_nodes() -> Array:
	## 互动黄色光边只描门本体：可进入建筑仅返回门铰链节点，独立门/储物箱返回整个建筑
	if is_enterable():
		if _door_pivot != null and is_instance_valid(_door_pivot):
			return [_door_pivot]
		return []
	return [self]


func get_interact_prompt_key() -> String:
	if is_crafting_station():
		return "game.interact.craft"
	if has_usable_door():
		if is_enterable() and is_storage() and _player_in_interior():
			var skey: String = str(building_data.get("interact_prompt", "game.interact.open"))
			return skey if not skey.is_empty() else "game.interact.open"
		var key: String = str(building_data.get("interact_prompt_close" if is_open else "interact_prompt_open", ""))
		if key.is_empty():
			var door_v = _interior_cfg().get("door", {}) if is_enterable() else {}
			if door_v is Dictionary:
				key = str((door_v as Dictionary).get("prompt_close" if is_open else "prompt_open", ""))
		if key.is_empty():
			key = "game.interact.door_close" if is_open else "game.interact.door_open"
		return key
	if is_storage():
		var key2: String = str(building_data.get("interact_prompt", "game.interact.open"))
		return key2 if not key2.is_empty() else "game.interact.open"
	return ""


func get_interact_world_position() -> Vector3:
	## 互动探测/提示锚点：可进入建筑取门位置，其余取建筑中心
	if is_enterable():
		var cfg: Dictionary = _interior_cfg()
		var foot: Vector2 = footprint(building_data)
		var w: float = maxf(float(cfg.get("width", foot.x)), 1.5)
		var d: float = maxf(float(cfg.get("depth", foot.y)), 1.5)
		var door_v = cfg.get("door", {})
		var door_cfg: Dictionary = door_v if door_v is Dictionary else {}
		var side: String = str(door_cfg.get("side", "front"))
		var off: float = float(door_cfg.get("offset", 0.0))
		var local: Vector3 = Vector3.ZERO
		if side == "front":
			local = Vector3(off, 0.0, -(d * 0.5))
		elif side == "back":
			local = Vector3(off, 0.0, d * 0.5)
		elif side == "left":
			local = Vector3(-(w * 0.5), 0.0, off)
		else:
			local = Vector3(w * 0.5, 0.0, off)
		return global_transform * local
	return global_position


func get_interact_height() -> float:
	if is_enterable():
		var cfg: Dictionary = _interior_cfg()
		var door_v = cfg.get("door", {})
		var dc: Dictionary = door_v if door_v is Dictionary else {}
		return maxf(float(cfg.get("base_height", 0.0)) + float(dc.get("height", 2.0)) + 0.35, 2.0)
	if is_door():
		return 2.25
	return 1.55
