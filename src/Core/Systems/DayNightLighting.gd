extends Node
class_name DayNightLighting
## 昼夜光照驱动（策划 ⚡.5 / §2.1.4 / §2.5 温度系统屏幕色调的 3D 对应）
##
## 数据源：TimeSystem（游戏时刻 get_game_hour / 日出日落 sunrise_hour / sunset_hour）
## 输出：太阳/月亮 DirectionalLight3D 方向与能量、环境光、天空/雾明暗
## 规则：夜晚环境光压至接近全黑（无光源处几乎不可见，策划 ⚡.5），仅篝火/火把 OmniLight3D 照明

const DAY_SUN_ENERGY: float = 1.2
const NIGHT_MOON_ENERGY: float = 0.07
const DAY_AMBIENT: float = 1.0
const NIGHT_AMBIENT: float = 0.05
const DAY_SKY_ENERGY: float = 1.0
const NIGHT_SKY_ENERGY: float = 0.06
const DAY_FOG_COLOR: Color = Color(0.62, 0.65, 0.68)
const NIGHT_FOG_COLOR: Color = Color(0.012, 0.018, 0.035)
const SUN_COLOR_NOON: Color = Color(1.0, 0.96, 0.9)
const SUN_COLOR_DUSK: Color = Color(1.0, 0.55, 0.35)
const MOON_COLOR: Color = Color(0.55, 0.62, 0.85)

var sun_light: DirectionalLight3D = null
var environment: Environment = null
var time_system: TimeSystem = null


func _process(_delta: float) -> void:
	if sun_light == null or environment == null or time_system == null:
		return
	var hour: float = time_system.get_game_hour()
	# 白天强度 s：日出 0 → 正午 1 → 日落 0（连续平滑，含晨昏过渡）
	var s: float = 0.0
	if hour >= time_system.sunrise_hour and hour <= time_system.sunset_hour:
		var p: float = (hour - time_system.sunrise_hour) / maxf(time_system.sunset_hour - time_system.sunrise_hour, 0.001)
		s = sin(p * PI)
	var day_strength: float = smoothstep(0.0, 0.3, s)

	# 太阳/月亮方向与能量
	if s > 0.005:
		var azimuth: float = lerp(55.0, 295.0, (hour - time_system.sunrise_hour) / maxf(time_system.sunset_hour - time_system.sunrise_hour, 0.001))
		var elevation: float = lerpf(6.0, 68.0, s)
		sun_light.rotation_degrees = Vector3(-elevation, azimuth, 0.0)
		sun_light.light_energy = lerpf(0.25, DAY_SUN_ENERGY, day_strength)
		# 晨昏偏橙、正午偏白
		var dusk_factor: float = 1.0 - smoothstep(0.1, 0.4, s)
		sun_light.light_color = SUN_COLOR_NOON.lerp(SUN_COLOR_DUSK, dusk_factor)
	else:
		# 月亮：固定仰角，极弱冷光
		sun_light.rotation_degrees = Vector3(-40.0, 180.0, 0.0)
		sun_light.light_energy = NIGHT_MOON_ENERGY
		sun_light.light_color = MOON_COLOR

	# 环境光 / 天空 / 雾：夜晚压至接近全黑
	environment.ambient_light_energy = lerpf(NIGHT_AMBIENT, DAY_AMBIENT, day_strength)
	environment.background_energy_multiplier = lerpf(NIGHT_SKY_ENERGY, DAY_SKY_ENERGY, day_strength)
	environment.fog_light_color = NIGHT_FOG_COLOR.lerp(DAY_FOG_COLOR, day_strength)
