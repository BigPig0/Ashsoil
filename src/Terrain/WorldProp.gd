extends StaticBody3D
class_name WorldProp
## 世界物件（Phase 5）：树/石/树桩/耕地/作物——数据驱动（objects/plants JSON）+ Low-Poly 占位视觉
##
## 采集：玩家点击攻击（chop/mine）→ 扣血 → 破坏时按 drops 掉落入包，transform_to 变树桩
## 耕作：PLOT 耕地块（点击播种）→ CROP 作物（growth_time 生长，成熟点击收获）

signal prop_destroyed(prop: WorldProp)

enum Kind { TREE, ROCK, STUMP, PLOT, CROP, HERB, CHEST }

const FLASH_TIME: float = 0.15

var kind: int = Kind.TREE
var object_data: Dictionary = {}
var plant_data: Dictionary = {}
var hp: float = 30.0
var max_hp: float = 30.0
var destroyed: bool = false

## 作物状态
var growth_time: float = 60.0
var growth_progress: float = 0.0
var is_mature: bool = false
var is_planted: bool = false
var planted_in_plot: bool = true		## 是否种在耕地上（false=直接种在地面，收获后移除节点）
var germinated: bool = false			## 是否已发芽（播种/埋种初始为 false，需温度与土壤湿度满足才发芽）
var germ_timer: float = 0.0				## 发芽条件累计时间（满足条件时累积）
var buried_seed: bool = false			## 成熟作物自然死亡后自动埋下的种子（等待条件发芽）
var map_grid: MapGrid = null			## 土壤湿度来源（Main3D 注入；缺失回退默认湿度）
var cell_temperature: CellTemperatureSystem = null	## 单元格温度来源（Main3D 注入；缺失回退外部气温）
var _stage_index: int = 0
var _harvested: bool = false		## 可再生采集物（HERB）是否处于采空状态

var _visual: Node3D = null
var _material: StandardMaterial3D = null
var _label: Label3D = null
var _label_enabled: bool = true
var _label_player: Node3D = null
var _label_range_sq: float = 25.0
var _label_interval: float = 0.25
var _label_tick: float = 0.0
var _label_progress_tick: float = 0.0
var _time_system: TimeSystem = null		## 天气/温度生长倍率来源（§2.4，场景内单例）
var _temp_status: String = ""			## 作物温度应激状态：""/cold/heat（冻伤/热伤）
var _plant_cfg: Dictionary = {}			## 植物温度应激配置缓存（worldgen.environment.default）
var _flash_timer: float = 0.0
var _radiation_tick_timer: float = 0.0		## 辐射暴露结算节流（0.5s 一次）
var _last_drops: Array = []
var _tier_warned: bool = false


func setup_object(data: Dictionary, prop_kind: int) -> void:
	object_data = data
	kind = prop_kind
	hp = float(data.get("hp", 30))
	max_hp = hp


func setup_plant(data: Dictionary) -> void:
	plant_data = data
	kind = Kind.CROP
	growth_time = float(data.get("growth_time", 60))
	hp = float(data.get("hp", 10))
	max_hp = hp
	_stage_index = 0
	germinated = false
	germ_timer = 0.0
	buried_seed = false


func _ready() -> void:
	_material = StandardMaterial3D.new()
	SmartMaterial.apply_to(_material, "wood")
	add_to_group("world_props")
	if kind == Kind.CHEST:
		add_to_group("interactables")
	# 优先加载数据指定的 3D 模型（本体内置或 MOD 资产）；耕地/作物为动态生长视觉，保持程序化
	var model: Node3D = null
	if kind != Kind.PLOT and kind != Kind.CROP:
		model = PathResolver.load_model_for_data(object_data)
	if model != null:
		_visual = model
		add_child(model)
	else:
		match kind:
			Kind.TREE:
				_build_tree()
			Kind.ROCK:
				_build_rock()
			Kind.STUMP:
				_build_stump()
			Kind.PLOT:
				_build_plot()
			Kind.CROP:
				_build_crop()
			Kind.HERB:
				_build_herb()
			Kind.CHEST:
				_build_chest()
	# 可攀爬高大树干：外部模型无碰撞体时补圆柱树干碰撞（与程序化树干一致，可碰撞/可攀爬）
	if model != null and kind == Kind.TREE and bool(object_data.get("climbable", false)):
		var has_col: bool = false
		for child in get_children():
			if child is CollisionShape3D:
				has_col = true
				break
		if not has_col:
			var col: CollisionShape3D = CollisionShape3D.new()
			var shape: CylinderShape3D = CylinderShape3D.new()
			shape.radius = float(object_data.get("climb_radius", 0.45))
			shape.height = float(object_data.get("climb_height", 4.5))
			col.shape = shape
			col.position = Vector3(0, shape.height * 0.5, 0)
			add_child(col)
	_time_system = get_tree().get_first_node_in_group("time_system") as TimeSystem


func _physics_process(delta: float) -> void:
	_label_tick -= delta
	if _label_tick <= 0.0:
		_label_tick = _label_interval
		_update_label_proximity()
	if kind == Kind.CROP and is_planted:
		# 仅刷新玩家附近可见作物的生长标签（避免每 0.5s 全量重建 Label3D 文字）
		_label_progress_tick -= delta
		if _label_progress_tick <= 0.0:
			_label_progress_tick = 0.5
			if _label != null and _label.visible:
				_refresh_label()
		# 未发芽种子/埋种：只等待温度与土壤湿度满足发芽条件，不受温度应激/不生长
		if not germinated:
			_update_germination(delta)
			if _flash_timer > 0.0:
				_flash_timer = maxf(_flash_timer - delta, 0.0)
			return
		# 温度/干旱应激先结算（冻伤/热伤/干旱 → 掉血，回到耐受区间缓慢恢复）；死亡后转耕地/移除/埋种
		_update_temperature_stress(delta)
		if hp <= 0.0 or not is_planted:
			if _flash_timer > 0.0:
				_flash_timer = maxf(_flash_timer - delta, 0.0)
			return
		if not is_mature:
			# 生长按游戏时间流速（T 加速也加速生长）× 天气生长倍率（§2.4）× 室外温度生长倍率（§2.5）
			# 受伤作物生长放缓（生命值越低越慢）
			var weather_growth: float = _time_system.get_weather_plant_growth_mult() if _time_system != null else 1.0
			var temp_growth: float = get_temperature_growth_mult(_current_outdoor_temperature())
			var health_factor: float = 0.5 + 0.5 * clampf(hp / maxf(max_hp, 0.001), 0.0, 1.0)
			growth_progress += delta * GameManager.game_time_scale * weather_growth * temp_growth * health_factor
			var old_stage: int = _stage_index
			var was_mature: bool = is_mature
			if growth_progress >= growth_time:
				is_mature = true
			_stage_index = current_stage()
			_refresh_crop_visual()
			if _stage_index != old_stage or is_mature != was_mature:
				_refresh_label()
		# 辐射作物（apocalypse）：成熟后对半径内玩家持续辐射伤害 + 概率附加辐射病
		if is_mature:
			_update_radiation(delta)
	if _flash_timer > 0.0:
		_flash_timer = maxf(_flash_timer - delta, 0.0)
		if _material != null:
			_material.emission_enabled = _flash_timer > 0.0
			_material.emission = Color(0.7, 0.1, 0.1)


# ---------- 植物温度应激（§2.5.6） ----------

func _update_radiation(delta: float) -> void:
	## 辐射作物（数据字段 `radiation`: {radius, dps, buff, buff_chance_per_sec}）：
	## 成熟后对半径内玩家每秒结算辐射伤害（damage_type.radiation，armor_scale=0.2）
	var radiation_v = object_data.get("radiation", null)
	if not (radiation_v is Dictionary):
		return
	var cfg: Dictionary = radiation_v
	var radius: float = float(cfg.get("radius", 0.0))
	if radius <= 0.0:
		return
	_radiation_tick_timer = maxf(0.0, _radiation_tick_timer - delta)
	if _radiation_tick_timer > 0.0:
		return
	_radiation_tick_timer = 0.5
	var player: Node = get_tree().get_first_node_in_group("player")
	if player == null or not is_instance_valid(player):
		return
	if (player as Node3D).global_position.distance_to(global_position) > radius:
		return
	if player.has_method("apply_radiation_tick"):
		player.apply_radiation_tick(float(cfg.get("dps", 2.0)), 0.5,
			str(cfg.get("buff", "")), float(cfg.get("buff_chance_per_sec", 0.0)))


func _get_plant_cfg() -> Dictionary:
	if not _plant_cfg.is_empty():
		return _plant_cfg
	var data_v = DataRegistry.get_data("worldgen", "worldgen.environment.default")
	if data_v is Dictionary and not (data_v as Dictionary).is_empty():
		_plant_cfg = data_v
	return _plant_cfg


func _resolve_cell_temperature() -> CellTemperatureSystem:
	if cell_temperature != null and is_instance_valid(cell_temperature):
		return cell_temperature
	# 兼容直接放入 Main3D 的植株：向上查找宿主注入的单元格温度系统（独立测试植株仍走外部气温）
	if not is_inside_tree():
		return null
	var n: Node = get_parent()
	while n != null:
		var v = n.get("cell_temperature")
		if v is CellTemperatureSystem:
			cell_temperature = v as CellTemperatureSystem
			return cell_temperature
		n = n.get_parent()
	return null


func _current_outdoor_temperature() -> float:
	## 植株所在单元格温度（Main3D 注入/宿主提供）；缺失时回退时间系统外部气温（独立测试环境 20°C）
	var ct: CellTemperatureSystem = _resolve_cell_temperature()
	if ct != null:
		return ct.get_temperature_at_world(global_position)
	return _time_system.get_current_temperature() if _time_system != null else 20.0


func _current_soil_moisture() -> float:
	## 当前格土壤湿度（MapGrid；无网格/独立测试回退 50）
	if map_grid != null:
		return map_grid.get_moisture(global_position.x, global_position.z)
	return 50.0


func get_germination_bounds() -> Dictionary:
	## 发芽条件（植物 germination 可覆盖，否则用最适生长温度带 + 环境默认湿度/时长配置）
	var cfg: Dictionary = _get_plant_cfg()
	var g_v = plant_data.get("germination", {})
	var g: Dictionary = g_v if g_v is Dictionary else {}
	var tb: Dictionary = get_temp_bounds()
	return {
		"temp_min": float(g.get("temp_min", tb["min"])),
		"temp_max": float(g.get("temp_max", tb["max"])),
		"moisture_min": float(g.get("moisture_min", cfg.get("plant_germination_moisture_min", 15.0))),
		"time": maxf(float(g.get("time", cfg.get("plant_germination_time_seconds", 8.0))), 0.01),
	}


func can_germinate() -> bool:
	if germinated or not is_planted:
		return false
	var b: Dictionary = get_germination_bounds()
	var temp: float = _current_outdoor_temperature()
	if temp < float(b["temp_min"]) or temp > float(b["temp_max"]):
		return false
	return _current_soil_moisture() >= float(b["moisture_min"])


func _update_germination(delta: float) -> void:
	if not is_planted or germinated:
		return
	if not can_germinate():
		return
	var b: Dictionary = get_germination_bounds()
	germ_timer += delta * GameManager.game_time_scale
	if germ_timer < float(b["time"]):
		return
	# 条件满足足够时间 → 发芽成幼苗（生命回满、生长从零开始）
	germinated = true
	buried_seed = false
	germ_timer = 0.0
	growth_progress = 0.0
	is_mature = false
	_stage_index = 0
	hp = max_hp
	_temp_status = ""
	_refresh_crop_visual()
	_refresh_label()


func get_temp_bounds() -> Dictionary:
	## 植物温度耐受区间：min/max = 存活界限（之外受伤），growth_min/growth_max = 最适生长区间
	## 旧数据只有 min/max 时，最适区间取中间 50%
	var t_v = plant_data.get("temperature", {})
	var t: Dictionary = t_v if t_v is Dictionary else {}
	var tmin: float = float(t.get("min", -10.0))
	var tmax: float = float(t.get("max", 45.0))
	if tmax <= tmin:
		tmax = tmin + 1.0
	var span: float = tmax - tmin
	var gmin: float = float(t.get("growth_min", tmin + span * 0.25))
	var gmax: float = float(t.get("growth_max", tmax - span * 0.25))
	gmin = clampf(gmin, tmin, tmax)
	gmax = clampf(gmax, tmin, tmax)
	if gmax <= gmin:
		gmin = tmin
		gmax = tmax
	return {"min": tmin, "max": tmax, "growth_min": gmin, "growth_max": gmax}


func get_temperature_growth_mult(temp: float) -> float:
	## 温度生长倍率：最适区间 1.0；向存活边界线性降到 edge_mult；超出存活界限 0（并开始受伤）
	var b: Dictionary = get_temp_bounds()
	var tmin: float = float(b["min"])
	var tmax: float = float(b["max"])
	var gmin: float = float(b["growth_min"])
	var gmax: float = float(b["growth_max"])
	if temp < tmin or temp > tmax:
		return 0.0
	var edge_mult: float = float(_get_plant_cfg().get("plant_growth_edge_mult", 0.2))
	if temp < gmin:
		return lerpf(edge_mult, 1.0, inverse_lerp(tmin, gmin, temp))
	if temp > gmax:
		return lerpf(1.0, edge_mult, inverse_lerp(gmax, tmax, temp))
	return 1.0


func _update_temperature_stress(delta: float) -> void:
	## 温度/干旱应激：超出存活界限或土壤过干持续掉 HP，越界越多伤害越高；回到区间缓慢回血
	if not is_planted:
		return
	var cfg: Dictionary = _get_plant_cfg()
	var temp: float = _current_outdoor_temperature()
	var b: Dictionary = get_temp_bounds()
	var full_delta: float = maxf(float(cfg.get("plant_temp_full_damage_delta_c", 8.0)), 0.1)
	var rate: float = 0.0
	var status: String = ""
	if temp < float(b["min"]):
		rate = float(cfg.get("plant_cold_damage_per_sec", 1.2)) \
			* (1.0 + clampf((float(b["min"]) - temp) / full_delta, 0.0, 1.0))
		status = "cold"
	elif temp > float(b["max"]):
		rate = float(cfg.get("plant_heat_damage_per_sec", 1.2)) \
			* (1.0 + clampf((temp - float(b["max"])) / full_delta, 0.0, 1.0))
		status = "heat"
	elif bool(plant_data.get("needs_water", false)):
		var dry_threshold: float = float(cfg.get("plant_drought_moisture_threshold", 5.0))
		var moist: float = _current_soil_moisture()
		if moist < dry_threshold:
			var deficit: float = clampf((dry_threshold - moist) / maxf(dry_threshold, 0.1), 0.0, 1.0)
			rate = float(cfg.get("plant_drought_damage_per_sec", 0.8)) * (1.0 + deficit)
			status = "drought"
	if not status.is_empty():
		hp = maxf(0.0, hp - rate * delta)
		if _temp_status != status:
			_temp_status = status
			_refresh_label()
		if hp <= 0.0:
			_die_from_temperature(status)
		return
	if not _temp_status.is_empty():
		_temp_status = ""
		_refresh_label()
	if hp < max_hp:
		hp = minf(max_hp, hp + float(cfg.get("plant_temp_regen_per_sec", 0.4)) * delta)


func _die_from_temperature(cause: String) -> void:
	## 自然死亡（冻死/热死/旱死）：成熟作物不掉落物品，自动埋一颗种子等待发芽条件；未成熟耕地复原为空耕地/地面移除
	var plant_name: String = I18nManager.data_display_name(plant_data, "game.crop")
	var was_mature: bool = is_mature or growth_progress >= growth_time - 0.001
	EventBus.emit("crop_temp_death", {
		"name": plant_name, "cause": cause, "position": global_position,
		"mature": was_mature, "buried_seed": was_mature,
		"plant_id": str(plant_data.get("id", "")),
	})
	_temp_status = ""
	if was_mature:
		buried_seed = true
		germinated = false
		germ_timer = 0.0
		growth_progress = 0.0
		is_mature = false
		_stage_index = 0
		hp = max_hp
		_refresh_crop_visual()
		_refresh_label()
		return
	if not planted_in_plot:
		queue_free()
		return
	# 清空作物视觉/碰撞/标签后重建空耕地
	for child in get_children():
		remove_child(child)
		child.queue_free()
	_visual = null
	_label = null
	_material = StandardMaterial3D.new()
	_material.roughness = 1.0
	kind = Kind.PLOT
	setup_object({"id": "farm.plot", "name": "耕地"}, Kind.PLOT)
	plant_data = {}
	is_planted = false
	is_mature = false
	germinated = false
	germ_timer = 0.0
	buried_seed = false
	growth_progress = 0.0
	_build_plot()


func hit_by_tool(attack_types: Array, damage: float, source: Node, tool_level: int = 0) -> String:
	## 宝箱不能被攻击/采集：只能用 F 互动打开
	if kind == Kind.CHEST:
		return I18nManager.t("game.interact.chest_cannot_attack")
	## 工具门控（V4.0 移植 §2.7/§2.6）：物件交互按 attack_type 匹配工具的 attack_types
	## 匹配成功 → 扣血并记录该交互的掉落表；不匹配 → 返回提示文案
	## 内容体系 §3.2：mine_tier 高于工具等级 → 可挖但伤害减半，破坏时只掉石块（"挖了白挖"）
	for interaction in object_data.get("interactions", []):
		var it_type: String = str(interaction.get("attack_type", ""))
		for at in attack_types:
			if at is Dictionary and DataRegistry.attack_type_matches(str((at as Dictionary).get("attack_type", "")), it_type):
				var mine_tier: int = int(object_data.get("mine_tier", 0))
				var gated: bool = mine_tier > tool_level
				var effective_damage: float = damage * (0.5 if gated else 1.0)
				hp = maxf(0.0, hp - effective_damage)
				if effective_damage > 0.0:
					EventBus.emit("damage_number", {
						"amount": effective_damage,
						"position": global_position + Vector3(0, 1.2, 0),
						"kind": _damage_kind(),
						"from_player": source is Player3D,
					})
				_flash_timer = FLASH_TIME
				if gated and not _tier_warned:
					_tier_warned = true
					if source is Player3D:
						(source as Player3D).notify_toast.emit(I18nManager.t("game.tool.tier_low"))
				if _label != null:
					_label.text = "%s %d" % [I18nManager.data_display_name(object_data), int(ceili(hp))]
				if hp <= 0.0:
					if gated:
						_last_drops = [{"id": "item.stone", "count": 1, "chance": 1.0}]
					else:
						_last_drops = interaction.get("drops", []).duplicate(true)
					destroyed = true
					prop_destroyed.emit(self)
				return ""
	var required: String = ""
	for interaction in object_data.get("interactions", []):
		required = str(interaction.get("attack_type", ""))
		break
	var need_name: String = required
	var at_data = DataRegistry.get_data("attack_types", "attack_type." + required)
	if at_data is Dictionary and not at_data.is_empty():
		need_name = I18nManager.data_display_name(at_data, required)
	return I18nManager.t("game.tool.need_action", {"action": need_name})


func take_damage(amount: float, source: Node = null) -> void:
	if destroyed or kind == Kind.CHEST:
		return
	hp = maxf(0.0, hp - amount)
	if amount > 0.0:
		EventBus.emit("damage_number", {
			"amount": amount,
			"position": global_position + Vector3(0, 1.2, 0),
			"kind": _damage_kind(),
			"from_player": source is Player3D,
		})
	_flash_timer = FLASH_TIME
	if _label != null and kind != Kind.CROP:
		_label.text = "%s %d" % [I18nManager.data_display_name(object_data), int(ceili(hp))]
	if hp <= 0.0:
		destroyed = true
		prop_destroyed.emit(self)


func _damage_kind() -> String:
	## 采集命中音效/飘字分类：树木→木、岩石→石、草/作物→植物
	match kind:
		Kind.ROCK:
			return "stone"
		Kind.HERB, Kind.CROP:
			return "plant"
	return "wood"


# ---------- 视觉 ----------

func _build_tree() -> void:
	_material.albedo_color = Color(0.35, 0.52, 0.25)
	_visual = Node3D.new()
	add_child(_visual)
	var trunk: MeshInstance3D = MeshInstance3D.new()
	var cyl: CylinderMesh = CylinderMesh.new()
	cyl.top_radius = 0.22
	cyl.bottom_radius = 0.32
	cyl.height = 2.6
	trunk.mesh = cyl
	trunk.position = Vector3(0, 1.3, 0)
	var bark_mat: StandardMaterial3D = StandardMaterial3D.new()
	bark_mat.albedo_color = Color(0.4, 0.28, 0.16)
	bark_mat.roughness = 1.0
	trunk.material_override = bark_mat
	_visual.add_child(trunk)
	for i in 2:
		var cone: MeshInstance3D = MeshInstance3D.new()
		var cone_mesh: CylinderMesh = CylinderMesh.new()
		cone_mesh.top_radius = 0.05
		cone_mesh.bottom_radius = 1.5 - i * 0.55
		cone_mesh.height = 1.6
		cone.mesh = cone_mesh
		cone.position = Vector3(0, 2.8 + i * 1.1, 0)
		cone.material_override = _material
		_visual.add_child(cone)
	var col: CollisionShape3D = CollisionShape3D.new()
	var shape: CylinderShape3D = CylinderShape3D.new()
	shape.radius = 0.45
	shape.height = 4.5
	col.shape = shape
	col.position = Vector3(0, 2.25, 0)
	add_child(col)
	_add_label(4.8)


func _build_rock() -> void:
	## 岩石/矿脉：data.color 染色（102 坐标与 0~1 权重均兼容；矿脉在灰岩中可辨识）
	_material.albedo_color = _object_color(Color(0.52, 0.52, 0.52))
	var rock: MeshInstance3D = MeshInstance3D.new()
	var sphere: SphereMesh = SphereMesh.new()
	sphere.radius = 0.7
	sphere.height = 1.1
	rock.mesh = sphere
	rock.position = Vector3(0, 0.4, 0)
	rock.scale = Vector3(1.0, 0.7, 1.0)
	rock.material_override = _material
	add_child(rock)
	var col: CollisionShape3D = CollisionShape3D.new()
	var shape: BoxShape3D = BoxShape3D.new()
	shape.size = Vector3(1.2, 0.9, 1.2)
	col.shape = shape
	col.position = Vector3(0, 0.45, 0)
	add_child(col)
	_add_label(1.4)


func _build_stump() -> void:
	_material.albedo_color = Color(0.4, 0.28, 0.16)
	var stump: MeshInstance3D = MeshInstance3D.new()
	var cyl: CylinderMesh = CylinderMesh.new()
	cyl.top_radius = 0.3
	cyl.bottom_radius = 0.36
	cyl.height = 0.5
	stump.mesh = cyl
	stump.position = Vector3(0, 0.25, 0)
	stump.material_override = _material
	add_child(stump)
	var col: CollisionShape3D = CollisionShape3D.new()
	var shape: CylinderShape3D = CylinderShape3D.new()
	shape.radius = 0.4
	shape.height = 0.6
	col.shape = shape
	col.position = Vector3(0, 0.3, 0)
	add_child(col)


func _build_plot() -> void:
	## 耕地块：棕色圆盘 + 点击目标碰撞体
	_material.albedo_color = Color(0.45, 0.32, 0.18)
	var disc: MeshInstance3D = MeshInstance3D.new()
	var cyl: CylinderMesh = CylinderMesh.new()
	cyl.top_radius = 0.9
	cyl.bottom_radius = 0.95
	cyl.height = 0.12
	disc.mesh = cyl
	disc.position = Vector3(0, 0.06, 0)
	disc.material_override = _material
	add_child(disc)
	var col: CollisionShape3D = CollisionShape3D.new()
	var shape: CylinderShape3D = CylinderShape3D.new()
	shape.radius = 1.0
	shape.height = 0.8
	col.shape = shape
	col.position = Vector3(0, 0.3, 0)
	add_child(col)
	_add_label(1.2)
	_refresh_label()


func _build_chest() -> void:
	## 宝箱：箱体 + 盖 + 锁扣（颜色由 object_data.color 决定），一次性开启
	_material.albedo_color = _object_color(Color(0.55, 0.42, 0.28))
	var base: MeshInstance3D = MeshInstance3D.new()
	var box: BoxMesh = BoxMesh.new()
	box.size = Vector3(1.1, 0.6, 0.8)
	base.mesh = box
	base.position = Vector3(0, 0.3, 0)
	base.material_override = _material
	add_child(base)
	var lid: MeshInstance3D = MeshInstance3D.new()
	var lid_box: BoxMesh = BoxMesh.new()
	lid_box.size = Vector3(1.16, 0.22, 0.86)
	lid.mesh = lid_box
	lid.position = Vector3(0, 0.68, 0)
	lid.material_override = _material
	add_child(lid)
	var lock: MeshInstance3D = MeshInstance3D.new()
	var lock_box: BoxMesh = BoxMesh.new()
	lock_box.size = Vector3(0.16, 0.24, 0.08)
	lock.mesh = lock_box
	lock.position = Vector3(0, 0.52, -0.44)
	var lock_mat: StandardMaterial3D = StandardMaterial3D.new()
	lock_mat.albedo_color = Color(0.85, 0.72, 0.3)
	lock_mat.metallic = 0.6
	lock.material_override = lock_mat
	add_child(lock)
	_visual = base
	var col: CollisionShape3D = CollisionShape3D.new()
	var shape: BoxShape3D = BoxShape3D.new()
	shape.size = Vector3(1.2, 1.0, 0.9)
	col.shape = shape
	col.position = Vector3(0, 0.5, 0)
	add_child(col)
	_add_label(1.3)


func _build_herb() -> void:
	## 灌木/草药：低矮叶簇 + 可选果实小球，颜色由 object_data.color 决定
	_material.albedo_color = _object_color(Color(0.45, 0.62, 0.3))
	var cluster: Node3D = Node3D.new()
	add_child(cluster)
	for i in 3:
		var leaf: MeshInstance3D = MeshInstance3D.new()
		var cone: CylinderMesh = CylinderMesh.new()
		cone.top_radius = 0.02
		cone.bottom_radius = 0.3
		cone.height = 0.7
		leaf.mesh = cone
		leaf.position = Vector3(cos(i * TAU / 3.0) * 0.12, 0.32, sin(i * TAU / 3.0) * 0.12)
		leaf.rotation = Vector3(deg_to_rad(12.0), i * TAU / 3.0, deg_to_rad(10.0))
		leaf.material_override = _material
		cluster.add_child(leaf)
	if bool(object_data.get("show_fruit", false)):
		var fruit_mat: StandardMaterial3D = StandardMaterial3D.new()
		fruit_mat.albedo_color = Color(0.78, 0.2, 0.25)
		fruit_mat.roughness = 0.8
		for i in 3:
			var berry: MeshInstance3D = MeshInstance3D.new()
			var sphere: SphereMesh = SphereMesh.new()
			sphere.radius = 0.07
			sphere.height = 0.14
			berry.mesh = sphere
			berry.position = Vector3(cos(i * TAU / 3.0 + 0.6) * 0.2, 0.45, sin(i * TAU / 3.0 + 0.6) * 0.2)
			berry.material_override = fruit_mat
			cluster.add_child(berry)
	_visual = cluster
	var col: CollisionShape3D = CollisionShape3D.new()
	var shape: CylinderShape3D = CylinderShape3D.new()
	shape.radius = 0.55
	shape.height = 1.0
	col.shape = shape
	col.position = Vector3(0, 0.5, 0)
	add_child(col)
	_add_label(1.1)


func _build_crop() -> void:
	## 作物/种植树：有 model 用 Low-Poly 模型，否则程序化幼苗；碰撞与标签单独建立
	_build_crop_visual()
	var is_tree: bool = str(plant_data.get("category", "")) == "tree"
	var col: CollisionShape3D = CollisionShape3D.new()
	if is_tree:
		var box: BoxShape3D = BoxShape3D.new()
		box.size = Vector3(0.7, 1.8, 0.7)
		col.shape = box
		col.position = Vector3(0, 0.9, 0)
	else:
		var shape: CylinderShape3D = CylinderShape3D.new()
		shape.radius = 0.4
		shape.height = 1.0
		col.shape = shape
		col.position = Vector3(0, 0.4, 0)
	add_child(col)
	_add_label(1.9 if is_tree else 1.0)
	_refresh_crop_visual()
	_refresh_label()


func _build_crop_visual() -> void:
	## 植物视觉：数据 model（树木等）优先；否则程序化幼苗
	var model_path: String = str(plant_data.get("model", ""))
	if model_path != "":
		var model: Node3D = PathResolver.load_model_for_data(plant_data)
		if model != null:
			_visual = model
			add_child(model)
			return
	_material = StandardMaterial3D.new()
	_material.roughness = 1.0
	_material.albedo_color = Color(0.4, 0.7, 0.3)
	var sprout: MeshInstance3D = MeshInstance3D.new()
	var cone: CylinderMesh = CylinderMesh.new()
	cone.top_radius = 0.02
	cone.bottom_radius = 0.16
	cone.height = 0.4
	sprout.mesh = cone
	sprout.position = Vector3(0, 0.2, 0)
	sprout.material_override = _material
	add_child(sprout)
	_visual = sprout


func _object_color(default_color: Color) -> Color:
	## object_data.color 兼容两种格式：[r,g,b] 0~255（旧 ores）或 0~1（新对象数据）
	var c = object_data.get("color", [])
	if c is Array and (c as Array).size() >= 3:
		var arr: Array = c
		if float(arr[0]) > 1.0 or float(arr[1]) > 1.0 or float(arr[2]) > 1.0:
			return Color(float(arr[0]) / 255.0, float(arr[1]) / 255.0, float(arr[2]) / 255.0)
		return Color(float(arr[0]), float(arr[1]), float(arr[2]))
	return default_color


func _add_label(height: float) -> void:
	_label = Label3D.new()
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_label.font_size = 20
	_label.outline_size = 5
	_label.position = Vector3(0, height, 0)
	WorldLabel.apply_shading(_label)
	_label_range_sq = WorldLabel.visible_range_sq()
	_label_interval = WorldLabel.update_interval()
	_label_tick = 0.0
	_label.visible = false
	add_child(_label)
	_refresh_label()
	_update_label_proximity()


func _update_label_proximity() -> void:
	## 仅近处显示（worldgen.world_labels.visible_range），远处隐藏避免夜里满屏文字
	if _label == null:
		return
	var was_visible: bool = _label.visible
	if _label_player == null or not is_instance_valid(_label_player):
		_label_player = WorldLabel.find_player(self)
	if _label_player == null:
		_label.visible = false
		return
	_label.visible = _label_enabled \
		and _label_player.global_position.distance_squared_to(global_position) <= _label_range_sq
	if _label.visible and not was_visible and kind == Kind.CROP and is_planted:
		_refresh_label()


func _refresh_label() -> void:
	if _label == null:
		return
	var new_text: String = ""
	match kind:
		Kind.TREE, Kind.ROCK:
			new_text = "%s %d" % [I18nManager.data_display_name(object_data, "?"), int(ceili(hp))]
		Kind.STUMP:
			new_text = I18nManager.data_display_name(object_data, "game.content.stump")
		Kind.PLOT:
			new_text = I18nManager.t("game.farm.plot_empty")
		Kind.CROP:
			if not is_planted:
				new_text = I18nManager.t("game.farm.plot_empty")
			elif not germinated:
				new_text = I18nManager.t(
					"game.farm.buried_seed" if buried_seed else "game.farm.seed_ungerminated",
					{"name": I18nManager.data_display_name(plant_data, "game.crop")})
			elif not _temp_status.is_empty():
				var hp_pct: int = int(roundf(hp / maxf(max_hp, 0.001) * 100.0))
				var stress_key: String = "game.farm.overheating"
				if _temp_status == "cold":
					stress_key = "game.farm.freezing"
				elif _temp_status == "drought":
					stress_key = "game.farm.drought_stress"
				new_text = I18nManager.t(
					stress_key,
					{"name": I18nManager.data_display_name(plant_data, "game.crop"), "hp": hp_pct})
			elif can_harvest():
				var stage_name: String = current_stage_name()
				if stage_name != "":
					new_text = I18nManager.t("game.farm.harvestable_stage", {
						"name": I18nManager.data_display_name(plant_data, "game.crop"),
						"stage": stage_name,
					})
				else:
					new_text = I18nManager.t("game.farm.harvestable", {"name": I18nManager.data_display_name(plant_data, "game.crop")})
			else:
				var stage_text: String = current_stage_name()
				if stage_text != "":
					new_text = I18nManager.t("game.farm.growth_stage", {
						"name": I18nManager.data_display_name(plant_data, "game.crop"),
						"stage": stage_text,
						"percent": int(growth_progress / growth_time * 100.0),
					})
				else:
					new_text = I18nManager.t("game.farm.growth_label", {
						"name": I18nManager.data_display_name(plant_data, "game.crop"),
						"percent": int(growth_progress / growth_time * 100.0),
					})
		Kind.HERB:
			new_text = I18nManager.data_display_name(object_data, "game.content.herb")
		Kind.CHEST:
			new_text = I18nManager.data_display_name(object_data, "game.content.chest")
	if _label.text != new_text:
		_label.text = new_text


func _refresh_crop_visual() -> void:
	## 作物生长视觉：未发芽/埋种呈极小种子状态；发芽后按阶段缩放模型/幼苗；程序化作物成熟时结果
	if _visual == null:
		return
	if not germinated:
		_visual.scale = Vector3.ONE * (0.08 if buried_seed else 0.12)
		return
	var t: float = clampf(growth_progress / growth_time, 0.0, 1.0)
	var scale_value: float = lerpf(0.4, 1.0, t)
	var defs: Array = plant_data.get("stage_defs", [])
	if not defs.is_empty():
		var idx: int = clampi(current_stage(), 0, defs.size() - 1)
		scale_value = float((defs[idx] as Dictionary).get("scale", scale_value))
	_visual.scale = Vector3.ONE * scale_value
	# 程序化作物成熟结果（树木/模型植物不额外挂球）
	if is_mature and str(plant_data.get("model", "")) == "" and _visual.get_child_count() == 0:
		var fruit: MeshInstance3D = MeshInstance3D.new()
		var sphere: SphereMesh = SphereMesh.new()
		sphere.radius = 0.18
		sphere.height = 0.36
		fruit.mesh = sphere
		fruit.position = Vector3(0, 0.45, 0)
		var fruit_mat: StandardMaterial3D = StandardMaterial3D.new()
		fruit_mat.albedo_color = Color(0.85, 0.75, 0.25)
		fruit_mat.roughness = 1.0
		fruit.material_override = fruit_mat
		_visual.add_child(fruit)


func stage_count() -> int:
	## 阶段数：优先 stage_defs，其次数据 stages，最后 1
	var defs: Array = plant_data.get("stage_defs", [])
	if not defs.is_empty():
		return defs.size()
	return maxi(1, int(plant_data.get("stages", 1)))


func current_stage() -> int:
	## 当前阶段：按进度与 stage_defs 的 at 阈值；无 stage_defs 时按 stages 均分
	var defs: Array = plant_data.get("stage_defs", [])
	var t: float = clampf(growth_progress / maxf(growth_time, 0.001), 0.0, 1.0)
	if not defs.is_empty():
		var picked: int = 0
		for i in defs.size():
			var at: float = float((defs[i] as Dictionary).get("at", float(i) / float(defs.size())))
			if t >= at:
				picked = i
		return picked
	return clampi(int(floor(t * float(stage_count()))), 0, stage_count() - 1)


func current_stage_name() -> String:
	var defs: Array = plant_data.get("stage_defs", [])
	if defs.is_empty():
		return ""
	var idx: int = clampi(current_stage(), 0, defs.size() - 1)
	return str((defs[idx] as Dictionary).get("name", ""))


func current_stage_drops() -> Array:
	var defs: Array = plant_data.get("stage_defs", [])
	if defs.is_empty():
		return plant_data.get("harvest", [])
	var idx: int = clampi(current_stage(), 0, defs.size() - 1)
	return (defs[idx] as Dictionary).get("drops", [])


func can_harvest() -> bool:
	## 可收获：未发芽/埋种不可收获；有阶段掉落则当前阶段非空；否则必须成熟
	if not germinated:
		return false
	var defs: Array = plant_data.get("stage_defs", [])
	if not defs.is_empty():
		return not current_stage_drops().is_empty()
	return is_mature


func plant_crop(plant: Dictionary, in_plot: bool = true) -> void:
	## 播种：耕地或直接种在地面（in_plot=false 时收获后移除节点）
	plant_data = plant
	kind = Kind.CROP
	is_planted = true
	planted_in_plot = in_plot
	growth_time = float(plant.get("growth_time", 60))
	growth_progress = 0.0
	is_mature = false
	_stage_index = 0
	germinated = false
	germ_timer = 0.0
	buried_seed = false
	hp = float(plant.get("hp", 10))
	max_hp = hp
	# 移除旧视觉，保留碰撞/标签
	for child in get_children():
		if child is CollisionShape3D or child is Label3D:
			continue
		child.queue_free()
	_visual = null
	_build_crop_visual()
	_refresh_crop_visual()
	_refresh_label()


func harvest_crop() -> Array:
	## 收获：返回当前阶段配置的掉落（阶段不同材料不同）
	var drops: Array = current_stage_drops().duplicate(true)
	_refresh_label()
	return drops


func is_dead() -> bool:
	return destroyed


func get_drops() -> Array:
	## 采集掉落表：优先最近一次匹配交互的 drops
	if not _last_drops.is_empty():
		return _last_drops
	for interaction in object_data.get("interactions", []):
		if interaction.has("drops"):
			return interaction.get("drops", [])
	return []


# ---------- 可再生采集物（HERB） ----------

func set_harvested() -> void:
	## 采空：隐藏视觉并禁用交互，等待 Main3D 按 respawn_days 重生
	_harvested = true
	destroyed = false
	hp = max_hp
	_last_drops.clear()
	_set_interactable(false)


func respawn() -> void:
	_harvested = false
	destroyed = false
	hp = max_hp
	_set_interactable(true)


func is_harvested() -> bool:
	return _harvested


func _set_interactable(enabled: bool) -> void:
	_label_enabled = enabled
	if _visual != null:
		_visual.visible = enabled
	if _label != null:
		_update_label_proximity()
	for child in get_children():
		if child is CollisionShape3D:
			(child as CollisionShape3D).set_deferred("disabled", not enabled)


func get_interact_prompt_key() -> String:
	if kind == Kind.CHEST:
		var key: String = str(object_data.get("interact_prompt", "game.interact.open"))
		return key if not key.is_empty() else "game.interact.open"
	return ""


func get_interact_height() -> float:
	if kind == Kind.CHEST:
		return 1.45
	if kind == Kind.CROP:
		return 1.1
	return 0.0
