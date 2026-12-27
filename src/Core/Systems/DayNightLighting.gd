extends Node
class_name DayNightLighting
## 昼夜光照与天空（策划 ⚡.5 / §2.1.4 / §2.5）
##
## 数据源：TimeSystem（游戏时刻 get_game_hour / 日出日落 / 天气与 get_daylight_ratio）
## 输出：太阳/月亮 DirectionalLight3D、环境光、雾色 + 程序化天空（蓝天/朝霞晚霞/太阳/月亮/星空/云层）
## 数据：worldgen.sky（太阳月亮云星/夜间星光与各天气亮度，MOD 可覆盖）
## 规则：夜间按天气保留星光/月光（不再全黑）；云层/星空随天气变化；互动 F 提示不受光照影响

const SKY_SHADER: String = """shader_type sky;

uniform vec3 sun_dir = vec3(0.0, 0.7, 0.7);
uniform vec3 moon_dir = vec3(0.0, 0.6, -0.8);
uniform vec3 day_sky_top : source_color = vec3(0.16, 0.42, 0.80);
uniform vec3 day_sky_horizon : source_color = vec3(0.62, 0.80, 0.94);
uniform vec3 night_sky_top : source_color = vec3(0.012, 0.022, 0.055);
uniform vec3 night_sky_horizon : source_color = vec3(0.04, 0.065, 0.13);
uniform vec3 ground_day : source_color = vec3(0.22, 0.25, 0.22);
uniform vec3 ground_night : source_color = vec3(0.012, 0.018, 0.03);
uniform vec3 sunset_color : source_color = vec3(1.0, 0.42, 0.18);
uniform vec3 sun_color : source_color = vec3(1.0, 0.95, 0.82);
uniform vec3 moon_color : source_color = vec3(0.80, 0.86, 1.0);
uniform vec3 cloud_tint : source_color = vec3(1.0, 1.0, 1.0);
uniform float day_strength = 1.0;
uniform float moon_strength = 0.0;
uniform float sun_disc_deg = 2.0;
uniform float moon_disc_deg = 1.8;
uniform float star_density = 0.12;
uniform float star_brightness = 1.0;
uniform float star_strength = 0.0;
uniform float cloud_cover = 0.25;
uniform float cloud_speed = 0.012;
uniform float sky_time = 0.0;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float hash31(vec3 p) {
	p = fract(p * 0.3183099 + vec3(0.1, 0.2, 0.3));
	p *= 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

float fbm(vec2 p) {
	float v = 0.0;
	float amp = 0.5;
	for (int i = 0; i < 3; i++) {
		v += amp * vnoise(p);
		p = vec2(p.x * 1.6 - p.y * 1.2, p.x * 1.2 + p.y * 1.6) * 1.05 + vec2(17.3, 9.1);
		amp *= 0.5;
	}
	return v;
}

float star_layer(vec3 d, float scale, float cutoff) {
	vec3 p = d * scale;
	vec3 cell = floor(p);
	vec3 f = fract(p) - 0.5;
	float rnd = hash31(cell);
	if (rnd < cutoff) {
		return 0.0;
	}
	vec3 off = (vec3(hash31(cell + vec3(1.7, 9.2, 3.1)), hash31(cell + vec3(4.2, 2.8, 8.6)),
		hash31(cell + vec3(7.9, 5.4, 1.3))) - 0.5) * 0.55;
	float dist = length(f - off);
	float size = mix(0.07, 0.15, hash31(cell + vec3(9.1, 3.3, 6.7)));
	float core = 1.0 - smoothstep(size * 0.15, size, dist);
	float twinkle = 0.68 + 0.32 * sin(sky_time * (1.2 + 2.5 * rnd) + rnd * 43.0);
	return core * twinkle * mix(0.45, 1.0, hash31(cell + vec3(2.2, 8.8, 4.4)));
}

void sky() {
	vec3 d = normalize(EYEDIR);
	float up = d.y;
	float h_amt = pow(clamp(1.0 - max(up, 0.0), 0.0, 1.0), 3.0);
	vec3 day_col = mix(day_sky_top, day_sky_horizon, h_amt);
	vec3 night_col = mix(night_sky_top, night_sky_horizon, h_amt);
	vec3 col = mix(night_col, day_col, day_strength);

	vec3 sdir = normalize(sun_dir);
	float sun_y = sdir.y;
	float sun_dot = max(dot(d, sdir), 0.0);
	float twilight = smoothstep(-0.18, 0.02, sun_y) * (1.0 - smoothstep(0.10, 0.45, sun_y));
	float horizon_glow = pow(clamp(1.0 - max(up, 0.0), 0.0, 1.0), 4.0);
	col = mix(col, sunset_color, horizon_glow * twilight * 0.55);
	col += sunset_color * pow(sun_dot, 8.0) * twilight * 0.35;

	// 星空：夜晚 + 天气能见度 + 云层遮挡
	if (star_strength > 0.001) {
		float cutoff1 = 1.0 - clamp(star_density, 0.0, 0.45);
		float cutoff2 = 1.0 - clamp(star_density, 0.0, 0.45) * 0.35;
		float s = max(star_layer(d, 45.0, cutoff1), star_layer(d, 90.0, cutoff2) * 0.7);
		col += vec3(1.0, 0.96, 0.88) * s * star_strength * 1.35 * smoothstep(0.0, 0.10, up);
	}

	// 月亮（圆盘 + 冷色光晕 + 轻微月面纹理）
	vec3 mdir = normalize(moon_dir);
	float md = max(dot(d, mdir), 0.0);
	float moon_cos = cos(radians(moon_disc_deg));
	float moon_disc = smoothstep(moon_cos - 0.00035, moon_cos + 0.00035, dot(d, mdir));
	moon_disc *= moon_strength * smoothstep(0.0, 0.08, mdir.y);
	float moon_mottle = 0.84 + 0.16 * vnoise(vec2(d.x + d.z * 0.7, d.y + d.z * 0.4) * 65.0);
	col += moon_color * (moon_disc * moon_mottle + pow(md, 160.0) * 0.20 * moon_strength);

	// 太阳（圆盘 + 光晕，低角度偏暖）
	float sun_cos = cos(radians(sun_disc_deg));
	float sun_disc = smoothstep(sun_cos - 0.00035, sun_cos + 0.00035, dot(d, sdir));
	sun_disc *= smoothstep(-0.03, 0.03, sun_y);
	vec3 sun_tint = mix(sunset_color, sun_color, smoothstep(0.04, 0.32, sun_y));
	col += sun_tint * (sun_disc * 1.1 + pow(sun_dot, 110.0) * 0.30 * smoothstep(-0.03, 0.05, sun_y));

	// 云层（白天与夜晚均可见；覆盖度/色调由天气驱动）
	if (up > 0.0) {
		vec2 uv = d.xz / max(up + 0.18, 0.12) * 0.65 + vec2(sky_time * cloud_speed, sky_time * cloud_speed * 0.35);
		float n = fbm(uv);
		float n2 = fbm(uv * 2.1 + vec2(11.0, 7.0));
		float threshold = 0.76 - clamp(cloud_cover, 0.0, 1.0) * 0.58;
		float mask = smoothstep(threshold, threshold + 0.18, n);
		mask *= smoothstep(0.0, 0.10, up);
		float shade = clamp(0.72 + 0.38 * n2, 0.55, 1.10);
		vec3 day_cloud = cloud_tint * mix(0.72, 1.15, shade);
		vec3 night_cloud = cloud_tint * vec3(0.08, 0.11, 0.18) * mix(0.7, 1.25, shade);
		vec3 cloud_col = mix(night_cloud, day_cloud, day_strength);
		cloud_col += moon_color * 0.07 * moon_strength * shade;
		col = mix(col, cloud_col, clamp(mask * 0.92, 0.0, 1.0));
	}

	if (up < 0.0) {
		vec3 ground = mix(ground_night, ground_day, day_strength);
		col = mix(col, ground, clamp(-up * 4.0, 0.0, 1.0));
	}
	COLOR = col;
}
"""

var sun_light: DirectionalLight3D = null
var environment: Environment = null
var time_system: TimeSystem = null
var sky_material: ShaderMaterial = null

var _sky_cfg: Dictionary = {}
var _cfg_loaded: bool = false
var _sky_time: float = 0.0
# 最近一帧天空状态（测试/诊断）
var last_weather: String = ""
var last_day_strength: float = 1.0
var last_night_ambient: float = 0.0
var last_star_strength: float = 0.0
var last_cloud_cover: float = 0.0
var last_fog_begin: float = 0.0
var last_fog_end: float = 0.0
var last_sun_dir: Vector3 = Vector3.UP
var last_moon_dir: Vector3 = Vector3.UP


func _ready() -> void:
	_ensure_cfg()
	_build_sky()
	_process(0.0)


func _ensure_cfg() -> void:
	if _cfg_loaded or not DataRegistry.is_ready():
		return
	_cfg_loaded = true
	var v = DataRegistry.get_data("worldgen", "worldgen.sky")
	_sky_cfg = v if v is Dictionary else {}


func _build_sky() -> void:
	if environment == null:
		return
	var shader: Shader = Shader.new()
	shader.code = SKY_SHADER
	sky_material = ShaderMaterial.new()
	sky_material.shader = shader
	var sky: Sky = Sky.new()
	sky.sky_material = sky_material
	# 天空 uniforms 每帧变化（云/星动画）；低分辨率辐射图（默认 AUTOMATIC 增量）避免重建高分辨率 cubemap 造成卡顿
	sky.radiance_size = Sky.RADIANCE_SIZE_32
	environment.sky = sky
	environment.background_mode = Environment.BG_SKY
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR


func _process(delta: float) -> void:
	if sun_light == null or environment == null or time_system == null:
		return
	_ensure_cfg()
	var hour: float = time_system.get_game_hour()
	var day_strength: float = clampf(time_system.get_daylight_ratio(), 0.0, 1.0)
	var night: float = 1.0 - day_strength
	var weather: String = time_system.get_weather_name()
	var wcfg: Dictionary = _weather_cfg(weather)

	var sunrise: float = time_system.sunrise_hour
	var sunset: float = time_system.sunset_hour
	var sun_state: Dictionary = _sun_state(hour, sunrise, sunset, day_strength)
	var moon_state: Dictionary = _moon_state(hour, sunrise, sunset)
	var sun_vec: Vector3 = sun_state["dir"]
	var moon_vec: Vector3 = moon_state["dir"]

	var sun_mult: float = _w_float(wcfg, "sun_mult", 1.0)
	if float(sun_state["s"]) > 0.005 or day_strength > 0.01:
		sun_light.rotation_degrees = Vector3(-float(sun_state["elev"]), float(sun_state["az"]), 0.0)
		sun_light.light_energy = lerpf(0.05, _cfg_float("day_sun_energy", 1.2), day_strength) * sun_mult
		var dusk_factor: float = 1.0 - smoothstep(0.1, 0.4, float(sun_state["s"]))
		sun_light.light_color = _cfg_color("sun_color", Color(1.0, 0.95, 0.82)).lerp(
			_cfg_color("sunset_color", Color(1.0, 0.42, 0.18)), dusk_factor)
	else:
		sun_light.rotation_degrees = Vector3(-float(moon_state["elev"]), float(moon_state["az"]), 0.0)
		sun_light.light_energy = _w_float(wcfg, "moon_energy", 0.36)
		sun_light.light_color = _cfg_color("moon_color", Color(0.80, 0.86, 1.0))

	var night_ambient: float = _w_float(wcfg, "night_ambient", 0.36)
	var day_ambient: float = _cfg_float("day_ambient", 1.0)
	environment.ambient_light_energy = lerpf(night_ambient, day_ambient, day_strength)
	environment.ambient_light_color = _cfg_color("night_ambient_color", Color(0.36, 0.46, 0.74)).lerp(
		_cfg_color("day_ambient_color", Color(0.82, 0.88, 1.0)), day_strength)
	environment.background_energy_multiplier = 1.0
	var cloud_cover: float = _w_float(wcfg, "cloud_cover", 0.25)
	var cloud_tint: Color = _w_color(wcfg, "cloud_tint", Color(1.0, 1.0, 1.0))
	var fog_day: Color = _cfg_color("day_fog_color", Color(0.62, 0.65, 0.68))
	var fog_night: Color = _cfg_color("night_fog_color", Color(0.035, 0.05, 0.09))
	var fog_tint: Color = Color(1.0, 1.0, 1.0).lerp(cloud_tint, 0.6)
	environment.fog_light_color = fog_night.lerp(fog_day, day_strength) * fog_tint
	_apply_distance_fog(weather, day_strength)

	_sky_time += delta
	var star_visibility: float = _w_float(wcfg, "star_visibility", 1.0)
	var star_strength: float = night * star_visibility * _cfg_float("star_brightness", 0.9)
	var moon_strength: float = night * clampf(1.0 - cloud_cover * 0.95, 0.05, 1.0)
	if sky_material != null:
		sky_material.set_shader_parameter("sun_dir", sun_vec)
		sky_material.set_shader_parameter("moon_dir", moon_vec)
		sky_material.set_shader_parameter("day_strength", day_strength)
		sky_material.set_shader_parameter("moon_strength", moon_strength)
		sky_material.set_shader_parameter("day_sky_top", _cfg_color("day_sky_top", Color(0.16, 0.42, 0.80)))
		sky_material.set_shader_parameter("day_sky_horizon", _cfg_color("day_sky_horizon", Color(0.62, 0.80, 0.94)))
		sky_material.set_shader_parameter("night_sky_top", _cfg_color("night_sky_top", Color(0.012, 0.022, 0.055)))
		sky_material.set_shader_parameter("night_sky_horizon", _cfg_color("night_sky_horizon", Color(0.04, 0.065, 0.13)))
		sky_material.set_shader_parameter("ground_day", _cfg_color("ground_day", Color(0.22, 0.25, 0.22)))
		sky_material.set_shader_parameter("ground_night", _cfg_color("ground_night", Color(0.012, 0.018, 0.03)))
		sky_material.set_shader_parameter("sunset_color", _cfg_color("sunset_color", Color(1.0, 0.42, 0.18)))
		sky_material.set_shader_parameter("sun_color", _cfg_color("sun_color", Color(1.0, 0.95, 0.82)))
		sky_material.set_shader_parameter("moon_color", _cfg_color("moon_color", Color(0.80, 0.86, 1.0)))
		sky_material.set_shader_parameter("cloud_tint", cloud_tint)
		sky_material.set_shader_parameter("sun_disc_deg", _cfg_float("sun_disc_deg", 2.0))
		sky_material.set_shader_parameter("moon_disc_deg", _cfg_float("moon_disc_deg", 1.8))
		sky_material.set_shader_parameter("star_density", _cfg_float("star_density", 0.12))
		sky_material.set_shader_parameter("star_brightness", _cfg_float("star_brightness", 0.9))
		sky_material.set_shader_parameter("star_strength", star_strength)
		sky_material.set_shader_parameter("cloud_cover", cloud_cover)
		sky_material.set_shader_parameter("cloud_speed", _cfg_float("cloud_speed", 0.012))
		sky_material.set_shader_parameter("sky_time", _sky_time)

	last_weather = weather
	last_day_strength = day_strength
	last_night_ambient = night_ambient
	last_star_strength = star_strength
	last_cloud_cover = cloud_cover
	last_sun_dir = sun_vec
	last_moon_dir = moon_vec


func _sun_state(hour: float, sunrise: float, sunset: float, day_strength: float) -> Dictionary:
	var day_len: float = maxf(sunset - sunrise, 0.001)
	if (hour >= sunrise and hour <= sunset) or day_strength > 0.01:
		var p: float = clampf((hour - sunrise) / day_len, 0.0, 1.0)
		var s: float = sin(p * PI)
		var elev: float = lerpf(6.0, 68.0, s)
		var az: float = lerpf(55.0, 295.0, p)
		return {"s": maxf(s, 0.0), "elev": elev, "az": az, "dir": _dir_from_angles(elev, az)}
	var night_len: float = maxf(24.0 - (sunset - sunrise), 0.001)
	var q: float = 0.0
	if hour > sunset:
		q = (hour - sunset) / night_len
	else:
		q = ((24.0 - sunset) + hour) / night_len
	q = clampf(q, 0.0, 1.0)
	var elev_n: float = -sin(q * PI) * 40.0
	var az_n: float = lerpf(295.0, 415.0, q)
	return {"s": 0.0, "elev": elev_n, "az": az_n, "dir": _dir_from_angles(elev_n, az_n)}


func _moon_state(hour: float, sunrise: float, sunset: float) -> Dictionary:
	var night_len: float = maxf(24.0 - (sunset - sunrise), 0.001)
	var q: float = 0.5
	if hour >= sunset or hour < sunrise:
		if hour >= sunset:
			q = (hour - sunset) / night_len
		else:
			q = ((24.0 - sunset) + hour) / night_len
		q = clampf(q, 0.0, 1.0)
	var elev: float = lerpf(8.0, 55.0, sin(q * PI))
	var az: float = lerpf(65.0, 295.0, q)
	return {"elev": elev, "az": az, "dir": _dir_from_angles(elev, az)}


func _dir_from_angles(elev_deg: float, az_deg: float) -> Vector3:
	## 与 DirectionalLight3D.rotation_degrees = Vector3(-elev, az, 0) 对应的指向天体方向（+Z 为光源方向）
	var e: float = deg_to_rad(elev_deg)
	var a: float = deg_to_rad(az_deg)
	return Vector3(cos(e) * sin(a), sin(e), cos(e) * cos(a)).normalized()


func _apply_distance_fog(weather: String, day_strength: float) -> void:
	## 按天气 × 昼夜的距离雾：第三人称只糊远处；第一人称同参数（天空不受影响，俯视地面按距离生效）
	if environment == null:
		return
	var fog_cfg: Dictionary = {}
	var fv = _sky_cfg.get("fog", null)
	if fv is Dictionary:
		fog_cfg = fv
	environment.fog_enabled = true
	environment.fog_sky_affect = clampf(float(fog_cfg.get("sky_affect", 0.0)), 0.0, 1.0)
	var wv = fog_cfg.get("weather", null)
	var wcfg: Dictionary = {}
	if wv is Dictionary and (wv as Dictionary).get(weather, null) is Dictionary:
		wcfg = (wv as Dictionary)[weather]
	var begin_day: float = float(wcfg.get("day_begin", 45.0))
	var end_day: float = float(wcfg.get("day_end", 125.0))
	var begin_night: float = float(wcfg.get("night_begin", 30.0))
	var end_night: float = float(wcfg.get("night_end", 95.0))
	var begin: float = lerpf(begin_night, begin_day, day_strength)
	var end: float = lerpf(end_night, end_day, day_strength)
	if str(fog_cfg.get("mode", "depth")).to_lower() == "exponential":
		environment.fog_mode = Environment.FOG_MODE_EXPONENTIAL
		environment.fog_density = float(fog_cfg.get("density", 0.01))
	else:
		environment.fog_mode = Environment.FOG_MODE_DEPTH
		environment.fog_depth_begin = maxf(begin, 0.0)
		environment.fog_depth_end = maxf(end, environment.fog_depth_begin + 1.0)
		environment.fog_depth_curve = clampf(float(fog_cfg.get("curve", 1.0)), 0.01, 4.0)
	last_fog_begin = begin
	last_fog_end = end


func _weather_cfg(weather: String) -> Dictionary:
	var wv = _sky_cfg.get("weather", null)
	if wv is Dictionary:
		var entry = (wv as Dictionary).get(weather, null)
		if entry is Dictionary:
			return entry
	return {}


func _cfg_float(key: String, fallback: float) -> float:
	var v = _sky_cfg.get(key, null)
	return float(v) if (v is float or v is int) else fallback


func _cfg_color(key: String, fallback: Color) -> Color:
	return _color_from(_sky_cfg.get(key, null), fallback)


func _w_float(wcfg: Dictionary, key: String, fallback: float) -> float:
	var v = wcfg.get(key, null)
	return float(v) if (v is float or v is int) else fallback


func _w_color(wcfg: Dictionary, key: String, fallback: Color) -> Color:
	return _color_from(wcfg.get(key, null), fallback)


func _color_from(v: Variant, fallback: Color) -> Color:
	if v is Array and (v as Array).size() >= 3:
		return Color(float((v as Array)[0]), float((v as Array)[1]), float((v as Array)[2]))
	if v is Color:
		return v as Color
	return fallback
