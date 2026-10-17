extends Node
## 技能/天赋 origin 注册中心（Autoload 单例）
## 根据数据字典的 origin 字段，动态实例化对应的执行器子类。
## - 本体 origin 子类在 _ready 中注册
## - MOD 可通过 ModAPI.register_skill_origin() 注入自定义 origin 子类
## - create_active() / create_passive() 返回 SkillBase 实例；未注册自 origin 返回 null

const CORE_ACTIVE_ORIGINS := {
	"projectile": preload("res://Core/Skills/Origins/Active/ProjectileSkill.gd"),
	"aoe": preload("res://Core/Skills/Origins/Active/AoeSkill.gd"),
	"self_buff": preload("res://Core/Skills/Origins/Active/SelfBuffSkill.gd"),
	"summon": preload("res://Core/Skills/Origins/Active/SummonSkill.gd"),
	"melee_cleave": preload("res://Core/Skills/Origins/Active/MeleeCleaveSkill.gd"),
	"dash": preload("res://Core/Skills/Origins/Active/DashSkill.gd"),
}

const CORE_PASSIVE_ORIGINS := {
	"attr_boost": preload("res://Core/Skills/Origins/Passive/AttrBoostTalent.gd"),
	"passive_boost": preload("res://Core/Skills/Origins/Passive/PassiveBoostTalent.gd"),
	"build_modifier": preload("res://Core/Skills/Origins/Passive/BuildModifierTalent.gd"),
	"craft_modifier": preload("res://Core/Skills/Origins/Passive/CraftModifierTalent.gd"),
	"inventory_expand": preload("res://Core/Skills/Origins/Passive/InventoryExpandTalent.gd"),
	"harvest_boost": preload("res://Core/Skills/Origins/Passive/HarvestBoostTalent.gd"),
	"craft_upgrade": preload("res://Core/Skills/Origins/Passive/CraftUpgradeTalent.gd"),
	"fishing_modifier": preload("res://Core/Skills/Origins/Passive/FishingModifierTalent.gd"),
}

var _active_origins: Dictionary = {}    # { origin_id: GDScript }
var _passive_origins: Dictionary = {}   # { origin_id: GDScript }

func _ready() -> void:
	_active_origins = CORE_ACTIVE_ORIGINS.duplicate()
	_passive_origins = CORE_PASSIVE_ORIGINS.duplicate()

## 注册新的主动 origin 子类（返回 true 表示注册成功）
func register_active_origin(origin_id: String, script: Script) -> bool:
	if origin_id.is_empty() or script == null:
		return false
	_active_origins[origin_id] = script
	return true

## 注册新的被动 origin 子类（返回 true 表示注册成功）
func register_passive_origin(origin_id: String, script: Script) -> bool:
	if origin_id.is_empty() or script == null:
		return false
	_passive_origins[origin_id] = script
	return true

## MOD 注入点：统一注册 origin 执行器（校验脚本基类后按 is_passive 分流）
## - 主动 origin 脚本须继承 ActiveSkill
## - 被动 origin 脚本须继承 PassiveTalent
func register_skill_origin(mod_id: String, origin_id: String, script: Script, is_passive: bool = false) -> bool:
	if origin_id.is_empty() or script == null:
		push_warning("[OriginRegistry] MOD %s 注册 origin 失败：参数为空" % mod_id)
		return false
	var ancestor: Script = PassiveTalent if is_passive else ActiveSkill
	if not _script_inherits(script, ancestor):
		push_warning("[OriginRegistry] MOD %s 注册 origin %s 失败：脚本基类不符（应为 %s）" % [mod_id, origin_id, ancestor.resource_path])
		return false
	var ok: bool = register_passive_origin(origin_id, script) if is_passive else register_active_origin(origin_id, script)
	if ok:
		print("[OriginRegistry] MOD %s 注册 %s origin: %s" % [mod_id, "被动" if is_passive else "主动", origin_id])
	return ok

## 校验 script 是否继承自 ancestor（沿 get_base_script 链回溯）
func _script_inherits(script: Script, ancestor: Script) -> bool:
	var cur: Script = script
	while cur != null:
		if cur == ancestor:
			return true
		cur = cur.get_base_script()
	return false

## 根据数据字典创建主动技能执行器；origin 未注册返回 null
func create_active(data: Dictionary) -> ActiveSkill:
	var origin_id: String = String(data.get("origin", ""))
	var script: Script = _active_origins.get(origin_id, null)
	if script == null:
		push_warning("[OriginRegistry] 未注册的主动 origin: %s（skill_id=%s）" % [origin_id, data.get("id", "")])
		return null
	var skill: ActiveSkill = script.new()
	skill.setup(data)
	return skill

## 根据数据字典创建被动天赋执行器；origin 未注册返回 null
func create_passive(data: Dictionary) -> PassiveTalent:
	var origin_id: String = String(data.get("origin", ""))
	var script: Script = _passive_origins.get(origin_id, null)
	if script == null:
		push_warning("[OriginRegistry] 未注册的被动 origin: %s（skill_id=%s）" % [origin_id, data.get("id", "")])
		return null
	var talent: PassiveTalent = script.new()
	talent.setup(data)
	return talent

## 校验：数据字典的 origin 是否已注册
func has_active_origin(origin_id: String) -> bool:
	return _active_origins.has(origin_id)

func has_passive_origin(origin_id: String) -> bool:
	return _passive_origins.has(origin_id)