extends Node3D
class_name CampfireProp
## 篝火实体（V4.0 Phase 2）：数据驱动（buildings:building.campfire），Low-Poly 视觉 + OmniLight3D 火光闪烁
##
## 数据：light_radius（照明半径）等字段读自 DataRegistry，不硬编码
## 视觉：交叉木柴（Low-Poly 盒体）+ 自发光火焰锥；夜晚是主要光源（策划 ⚡.5）
## 拆除（§2.10）：镐类工具攻击扣 hp，归零后发出 destroyed，由 Main3D 发放 salvage 回收材料

signal destroyed(prop: Node3D)

var building_data: Dictionary = {}
var light_radius: float = 6.0
var hp: float = 50.0
var max_hp: float = 50.0
var _reclaimed: bool = false

var _light: OmniLight3D = null
var _flame: MeshInstance3D = null
var _flicker_time: float = 0.0
var _time_system: TimeSystem = null		## 天气光照倍率来源（§2.4，场景内单例）

const FLAME_BASE_ENERGY: float = 2.6


func _ready() -> void:
	add_to_group("buildings3d")
	if not DataRegistry.get_station_recipe_types(DataRegistry.get_data("buildings", "building.campfire") if DataRegistry.get_data("buildings", "building.campfire") is Dictionary else {}).is_empty():
		add_to_group("interactables")
	var data_result = DataRegistry.get_data("buildings", "building.campfire")
	building_data = data_result if data_result is Dictionary else {}
	light_radius = float(building_data.get("light_radius", 6.0))
	hp = float(building_data.get("hp", 50))
	max_hp = hp
	_build_visuals()
	_time_system = get_tree().get_first_node_in_group("time_system") as TimeSystem
	if _time_system != null:
		_time_system.weather_changed.connect(_on_weather_changed)
	_apply_weather_light()


func _on_weather_changed(_weather: String) -> void:
	_apply_weather_light()


func hit_by_tool(attack_types: Array, damage: float, _source: Node) -> String:
	## 可放置篝火：采集攻击拆下为可拾取物品小块；否则走拆除（仅镐类）
	if bool(building_data.get("placeable", false)):
		if not bool(building_data.get("destructible", true)):
			return I18nManager.t("game.building.cannot_demolish")
		if _reclaimed:
			return ""
		if not BuildingProp.reclaim_attack_matches(attack_types, building_data.get("reclaim_attack_types", null)):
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
	if hp <= 0.0:
		destroyed.emit(self)
	return ""


func _apply_weather_light() -> void:
	## §2.4：雨天/暴风雨/下雪缩小火光照明范围
	if _light == null:
		return
	var mult: float = _time_system.get_weather_light_range_mult() if _time_system != null else 1.0
	_light.omni_range = light_radius * mult


func _build_visuals() -> void:
	# 优先加载数据指定的 3D 模型（本体内置或 MOD 资产）；缺失回退程序化木柴+火焰
	var model: Node3D = PathResolver.load_model_for_data(building_data)
	if model != null:
		add_child(model)
	else:
		# 木柴：三根交叉 Low-Poly 盒体
		var log_mat: StandardMaterial3D = StandardMaterial3D.new()
		log_mat.albedo_color = Color(0.42, 0.3, 0.18)
		log_mat.roughness = 1.0
		for i in 3:
			var log_inst: MeshInstance3D = MeshInstance3D.new()
			var box: BoxMesh = BoxMesh.new()
			box.size = Vector3(0.55, 0.14, 0.14)
			log_inst.mesh = box
			log_inst.rotation = Vector3(0.0, deg_to_rad(60.0 * i), deg_to_rad(18.0))
			log_inst.position = Vector3(0, 0.08, 0)
			log_inst.material_override = log_mat
			add_child(log_inst)
		# 火焰：自发光锥体
		_flame = MeshInstance3D.new()
		var cone: CylinderMesh = CylinderMesh.new()
		cone.top_radius = 0.02
		cone.bottom_radius = 0.16
		cone.height = 0.5
		_flame.mesh = cone
		_flame.position = Vector3(0, 0.32, 0)
		var flame_mat: StandardMaterial3D = StandardMaterial3D.new()
		flame_mat.albedo_color = Color(1.0, 0.62, 0.15)
		flame_mat.emission_enabled = true
		flame_mat.emission = Color(1.0, 0.55, 0.1)
		flame_mat.emission_energy_multiplier = 2.5
		_flame.material_override = flame_mat
		add_child(_flame)
	# 光源：暖色 OmniLight3D，半径取自建筑数据（模型是否自带灯光不影响夜晚可见性）
	_light = OmniLight3D.new()
	_light.omni_range = light_radius
	_light.light_color = Color(1.0, 0.72, 0.4)
	_light.light_energy = FLAME_BASE_ENERGY
	_light.shadow_enabled = false
	_light.position = Vector3(0, 0.5, 0)
	add_child(_light)


func _process(delta: float) -> void:
	## 火光闪烁：双正弦叠加，火焰同步轻微缩放
	_flicker_time += delta
	if _light != null:
		_light.light_energy = FLAME_BASE_ENERGY * (0.86 + 0.1 * sin(_flicker_time * 11.0) + 0.06 * sin(_flicker_time * 17.3 + 1.3))
	if _flame != null:
		var pulse: float = 0.92 + 0.08 * sin(_flicker_time * 9.0)
		_flame.scale = Vector3(pulse, 1.0 + 0.12 * sin(_flicker_time * 13.0), pulse)
