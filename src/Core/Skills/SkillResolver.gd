extends RefCounted
class_name SkillResolver
## 异能技能效果配置解析：被动/效果默认值/逐技能参数统一来自 worldgen.ability_skill_effects
## 所有数值均由 JSON 驱动，代码只定义参数键名映射与默认兜底

const CONFIG_ID: String = "worldgen.ability_skill_effects"

const AFFINITY_COLORS := {
	"fire": Color(1.0, 0.45, 0.12),
	"ice": Color(0.45, 0.8, 1.0),
	"lightning": Color(0.95, 0.9, 0.3),
	"wind": Color(0.65, 0.95, 0.75),
	"earth": Color(0.75, 0.55, 0.3),
	"spatial": Color(0.7, 0.45, 1.0),
	"plant": Color(0.35, 0.85, 0.35),
	"body": Color(0.95, 0.55, 0.35),
	"psychic": Color(0.85, 0.45, 0.95),
	"healing": Color(0.45, 0.95, 0.55),
	"shadow": Color(0.5, 0.25, 0.75),
	"universal": Color(0.75, 0.75, 1.0),
}

## effect 参数名 → 技能 params 覆盖键名（未列出的同名）
const EFFECT_PARAM_ALIAS := {
	"frozen": {"duration": "freeze_duration"},
	"root": {"duration": "root_duration"},
	"stun": {"duration": "stun_duration"},
	"slow": {"duration": "slow_duration", "ratio": "slow_ratio"},
	"burning": {"dps": "burn_dps", "duration": "burn_duration"},
	"poison": {"dps": "poison_dps", "duration": "poison_duration"},
	"dot": {"dps": "dot_dps", "duration": "dot_duration"},
	"petrified": {"duration": "petrify_duration", "amplify": "petrify_amplify"},
	"vulnerable": {"duration": "vulnerable_duration", "amplify": "vulnerable_amplify"},
	"curse": {"duration": "curse_duration", "damage_mult": "curse_mult"},
	"banish": {"duration": "banish_duration", "stun": "banish_stun"},
	"vision_reduce": {"duration": "vision_duration", "ratio": "vision_ratio"},
	"silence": {"duration": "silence_duration"},
	"control": {"duration": "control_duration"},
	"knockback": {"force": "knockback_force"},
	"knockup": {"force": "knockup_force", "stun": "knockup_stun"},
	"armor": {"armor": "armor_bonus", "duration": "armor_duration"},
	"shield": {"duration": "shield_duration"},
	"speed_boost": {"speed_mult": "speed_mult", "duration": "speed_duration"},
	"energy_regen_boost": {"duration": "energy_duration"},
	"damage_boost": {"ratio": "damage_ratio", "duration": "damage_duration"},
	"damage_taken_up": {"ratio": "damage_taken_ratio", "duration": "damage_taken_duration"},
	"invincible": {"duration": "invincible_duration"},
	"invisible": {"duration": "stealth_duration"},
	"reflect": {"ratio": "reflect_ratio", "duration": "reflect_duration"},
	"heal": {"ratio": "heal_ratio"},
	"heal_aoe": {"ratio": "heal_ratio"},
	"attack_speed_boost": {"speed_mult": "attack_speed_mult", "duration": "speed_duration"},
	"hp_share": {"duration": "duration", "heal_pct_per_sec": "heal_pct_per_sec"},
	"resurrect": {"radius": "revive_radius", "fallback_heal": "fallback_heal"},
	"hp_boost": {"max_hp": "max_hp_bonus", "duration": "max_hp_duration"},
	"slow_attacker": {"ratio": "slow_attackers_ratio", "duration": "slow_attacker_duration"},
	"immune_control": {"duration": "immune_control_duration"},
	"flight": {"duration": "flight_duration"},
}


static func config() -> Dictionary:
	var data = DataRegistry.get_data("worldgen", CONFIG_ID)
	if data is Dictionary:
		return data as Dictionary
	return {}


static func passives() -> Dictionary:
	var cfg: Dictionary = config()
	var p = cfg.get("passives", {})
	return p if p is Dictionary else {}


static func is_passive(skill: Dictionary) -> bool:
	var sid: String = str(skill.get("id", ""))
	if sid != "" and passives().has(sid):
		return true
	return str(skill.get("type", "")) == "passive" and not skill_params(skill).has("detect_kind")


static func skill_params(skill: Dictionary) -> Dictionary:
	var cfg: Dictionary = config()
	var all_v = cfg.get("skills", {})
	if not (all_v is Dictionary):
		return {}
	var p = (all_v as Dictionary).get(str(skill.get("id", "")), {})
	return p if p is Dictionary else {}


static func param(skill: Dictionary, key: String, default_value = null):
	var p: Dictionary = skill_params(skill)
	if p.has(key):
		return p[key]
	return default_value


static func has_flag(skill: Dictionary, key: String) -> bool:
	return bool(param(skill, key, false))


static func effect_params(effect: String, skill: Dictionary) -> Dictionary:
	## 合并效果默认参数与技能覆盖参数（返回的字典键保持效果原始键名）
	var cfg: Dictionary = config()
	var defaults_v = cfg.get("effect_defaults", {})
	var out: Dictionary = {}
	if defaults_v is Dictionary:
		var d = (defaults_v as Dictionary).get(effect, {})
		if d is Dictionary:
			out = (d as Dictionary).duplicate(true)
	var params: Dictionary = skill_params(skill)
	var alias_v = EFFECT_PARAM_ALIAS.get(effect, null)
	if alias_v is Dictionary:
		for k in (alias_v as Dictionary).keys():
			var override_key: String = str((alias_v as Dictionary)[k])
			if params.has(override_key):
				out[str(k)] = params[override_key]
	if params.has(effect) and params[effect] is Dictionary:
		for k in (params[effect] as Dictionary).keys():
			out[str(k)] = params[effect][k]
	return out


static func affinity(skill: Dictionary) -> String:
	var sid: String = str(skill.get("id", ""))
	if sid.begins_with("ability."):
		var parts: PackedStringArray = sid.split(".")
		if parts.size() >= 2:
			return parts[1]
	var p: Dictionary = skill_params(skill)
	if p.has("affinity"):
		return str(p["affinity"])
	var dmg_type: String = str(skill.get("damage_type", ""))
	return dmg_type


static func color_for(skill: Dictionary) -> Color:
	var aff: String = affinity(skill)
	if AFFINITY_COLORS.has(aff):
		return (AFFINITY_COLORS[aff] as Color)
	return Color(0.7, 0.7, 0.85)
