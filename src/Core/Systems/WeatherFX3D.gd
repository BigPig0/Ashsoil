extends Node3D
class_name WeatherFX3D
## 天气粒子视觉（§2.4 / P3）：雨、雪、雷暴闪电、雾浓度
##
## 数据驱动：weathers/weather.fx 配置粒子数量/速度/尺寸/雾浓度/闪电参数（缺失回退内置默认）
## 粒子跟随玩家（局部区域），不铺满全图；天气由 TimeSystem.weather_changed 驱动

const DEFAULT_CFG: Dictionary = {
	"rain": {"amount": 700, "lifetime": 1.1, "velocity": 24.0, "box": [16.0, 1.0, 16.0],
		"size": [0.02, 0.35], "color": [0.7, 0.8, 1.0, 0.5]},
	"snow": {"amount": 400, "lifetime": 6.0, "velocity": 2.5, "box": [16.0, 1.0, 16.0],
		"size": [0.07, 0.07], "color": [1.0, 1.0, 1.0, 0.85]},
	"storm": {"rain_amount": 1100, "lightning_min": 3.0, "lightning_max": 7.0, "lightning_energy": 3.0},
	"fog_density": {"clear": 0.004, "cloudy": 0.008, "rain": 0.008, "storm": 0.012, "snow": 0.01, "fog": 0.02},
}

var player: Player3D = null
var time_system: TimeSystem = null
var world_environment: WorldEnvironment = null

var _cfg: Dictionary = {}
var _rain: CPUParticles3D = null
var _snow: CPUParticles3D = null
var _flash: DirectionalLight3D = null
var _current_weather: String = "clear"
var _lightning_timer: float = 0.0
var _flash_energy: float = 0.0
var _base_fog_density: float = 0.004
var _particle_textures: Dictionary = {}


func _ready() -> void:
	_load_cfg()
	_build_particles()
	_build_flash()
	if world_environment != null and world_environment.environment != null:
		_base_fog_density = world_environment.environment.fog_density
	if time_system != null:
		time_system.weather_changed.connect(_on_weather_changed)
		_apply_weather(time_system.get_weather_name())


func _load_cfg() -> void:
	var data = DataRegistry.get_data("weathers", "weather.fx")
	_cfg = data if data is Dictionary and not (data as Dictionary).is_empty() else DEFAULT_CFG.duplicate(true)
	for key in ["rain", "snow", "storm", "fog_density"]:
		if not _cfg.has(key):
			_cfg[key] = DEFAULT_CFG[key]


func _on_weather_changed(weather: String) -> void:
	_apply_weather(weather)


func _apply_weather(weather: String) -> void:
	## 天气 → 粒子开关/强度 + 雾浓度 + 闪电节奏
	_current_weather = weather
	var is_storm: bool = weather == "storm"
	var rain_cfg: Dictionary = _cfg.get("rain", {})
	var storm_cfg: Dictionary = _cfg.get("storm", {})
	if _rain != null:
		_rain.emitting = weather == "rain" or is_storm
		_rain.amount = int(storm_cfg.get("rain_amount", 1100)) if is_storm else int(rain_cfg.get("amount", 700))
	if _snow != null:
		_snow.emitting = weather == "snow"
	if is_storm:
		_lightning_timer = randf_range(float(storm_cfg.get("lightning_min", 3.0)),
			float(storm_cfg.get("lightning_max", 7.0)))
	else:
		_lightning_timer = 0.0
		_flash_energy = 0.0
		if _flash != null:
			_flash.light_energy = 0.0
	_apply_fog(weather)


func _apply_fog(weather: String) -> void:
	if world_environment == null or world_environment.environment == null:
		return
	var fog_cfg: Dictionary = _cfg.get("fog_density", {})
	var target: float = float(fog_cfg.get(weather, _base_fog_density))
	world_environment.environment.fog_density = target


func _process(delta: float) -> void:
	# 粒子区域跟随玩家（上空 14m），避免全图粒子
	if player != null and is_instance_valid(player):
		global_position = player.global_position + Vector3(0, 14, 0)
	# 闪电衰减
	if _flash != null and _flash_energy > 0.0:
		_flash_energy = maxf(_flash_energy - delta * 12.0, 0.0)
		_flash.light_energy = _flash_energy
	# 雷暴随机闪电
	if _current_weather == "storm":
		_lightning_timer -= delta
		if _lightning_timer <= 0.0:
			var storm_cfg: Dictionary = _cfg.get("storm", {})
			_lightning_timer = randf_range(float(storm_cfg.get("lightning_min", 3.0)),
				float(storm_cfg.get("lightning_max", 7.0)))
			_trigger_lightning()


func _trigger_lightning() -> void:
	var storm_cfg: Dictionary = _cfg.get("storm", {})
	_flash_energy = float(storm_cfg.get("lightning_energy", 3.0))
	if _flash != null:
		_flash.light_energy = _flash_energy


func is_raining() -> bool:
	return _rain != null and _rain.emitting


func is_snowing() -> bool:
	return _snow != null and _snow.emitting


func _build_particles() -> void:
	_rain = _make_particles("rain", Vector3(0, -1, 0), 4.0, Vector3(1.5, -9.8, 0))
	_snow = _make_particles("snow", Vector3(0, -1, 0), 30.0, Vector3(0.4, -0.8, 0))


func _make_particles(key: String, direction: Vector3, spread: float, gravity: Vector3) -> CPUParticles3D:
	var cfg: Dictionary = _cfg.get(key, {})
	var p: CPUParticles3D = CPUParticles3D.new()
	p.name = key.capitalize()
	p.amount = int(cfg.get("amount", 700))
	p.lifetime = float(cfg.get("lifetime", 1.1))
	p.one_shot = false
	p.emitting = false
	p.direction = direction
	p.spread = spread
	p.initial_velocity_min = float(cfg.get("velocity", 20.0)) * 0.8
	p.initial_velocity_max = float(cfg.get("velocity", 20.0)) * 1.2
	p.gravity = gravity
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	var box_v = cfg.get("box", [16.0, 1.0, 16.0])
	var box: Array = box_v if box_v is Array else [16.0, 1.0, 16.0]
	p.emission_box_extents = Vector3(float(box[0]), float(box[1]), float(box[2]))
	var quad: QuadMesh = QuadMesh.new()
	var size_v = cfg.get("size", [0.02, 0.35])
	var size: Array = size_v if size_v is Array else [0.02, 0.35]
	quad.size = Vector2(float(size[0]), float(size[1]))
	quad.material = _particle_material(key, cfg.get("color", [0.8, 0.85, 1.0, 0.5]))
	p.mesh = quad
	p.visibility_aabb = AABB(Vector3(-30, -25, -30), Vector3(60, 50, 60))
	add_child(p)
	return p


func _particle_material(key: String, color_v) -> StandardMaterial3D:
	## 雨/雪粒子使用受光材质 + 柔边贴图（避免夜里变成发光白方块/白竖线），雨后/雪夜随环境光变暗
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_FIXED_Y if key == "rain" else BaseMaterial3D.BILLBOARD_ENABLED
	var c: Array = color_v if color_v is Array else [0.8, 0.85, 1.0, 0.5]
	mat.albedo_color = Color(float(c[0]), float(c[1]), float(c[2]), float(c[3]) if c.size() > 3 else 0.6)
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.albedo_texture = _particle_texture(key)
	mat.proximity_fade_enabled = true
	mat.proximity_fade_distance = 0.9
	return mat


func _particle_texture(key: String) -> Texture2D:
	if _particle_textures.has(key):
		return _particle_textures[key] as Texture2D
	var size: int = 32
	var img: Image = Image.create(size, size, false, Image.FORMAT_RGBA8)
	for y in size:
		for x in size:
			var u: float = (float(x) + 0.5) / float(size) * 2.0 - 1.0
			var v: float = (float(y) + 0.5) / float(size) * 2.0 - 1.0
			var a: float = 0.0
			if key == "rain":
				a = clampf(1.0 - absf(u) * 4.5, 0.0, 1.0) * (1.0 - pow(absf(v), 3.0))
			else:
				var d: float = sqrt(u * u + v * v)
				a = pow(clampf(1.0 - d, 0.0, 1.0), 1.8)
			img.set_pixel(x, y, Color(1, 1, 1, a))
	var tex: ImageTexture = ImageTexture.create_from_image(img)
	_particle_textures[key] = tex
	return tex


func _build_flash() -> void:
	_flash = DirectionalLight3D.new()
	_flash.name = "LightningFlash"
	_flash.rotation_degrees = Vector3(-55.0, 30.0, 0.0)
	_flash.light_color = Color(0.9, 0.95, 1.0)
	_flash.light_energy = 0.0
	_flash.shadow_enabled = false
	add_child(_flash)
