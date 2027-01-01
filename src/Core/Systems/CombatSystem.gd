extends Node
class_name CombatSystem
## 战斗系统
## 管理伤害计算、攻击范围、击退等

# ============================================================
# Signals
# ============================================================
signal damage_dealt(amount: int, target: Node, damage_type: String)
signal entity_killed(entity: Node, killer: Node)

# ============================================================
# Constants
# ============================================================
const DAMAGE_TYPES := ["physical", "fire", "ice", "lightning", "poison", "true", "fall"]

# ============================================================
# Public API
# ============================================================
func calculate_damage(attacker: Node, target: Node, weapon_data: Dictionary, method: String = "") -> int:
	## 计算最终伤害（数据驱动：从 weapon_data.attack_types 查询指定攻击方式的定义）
	## 伤害公式按攻击方式（attack_methods 配置）决定，不同攻击方式可不同
	## method 为空时回退到旧的 base_damage/damage 字段（向后兼容）
	## 兼容两种 weapon_data 形态：
	##   1. 工具/物品完整字典（含 attack_types 数组）— Player._do_ranged_attack_instant 路径
	##   2. 单项 attack_type_def 字典（含 method/power/cooldown）— MeleeHitbox 路径
	# 1. 解析攻击方式定义
	var attack_def: Dictionary = _find_attack_type(weapon_data, method)
	# 回退：若未找到但 weapon_data 自身就是单项 attack_type_def（有 power 字段），直接采用
	if attack_def.is_empty() and weapon_data.has("power"):
		attack_def = weapon_data
	# 2. 基础伤害：优先 attack_type_def.power，其次 base_damage/damage，默认 10
	var base_damage: int = 0
	if not attack_def.is_empty() and attack_def.has("power"):
		base_damage = int(attack_def.get("power", 0))
	else:
		base_damage = int(weapon_data.get("base_damage", weapon_data.get("damage", 10)))
	# 3. 伤害类型：attack_type_def.damage_type 优先，其次 weapon_data.damage_type，默认 physical
	var damage_type: String = "physical"
	if not attack_def.is_empty() and attack_def.has("damage_type"):
		damage_type = String(attack_def.get("damage_type", "physical"))
	else:
		damage_type = String(weapon_data.get("damage_type", "physical"))

	# 4. 攻击方式 → 决定力量影响伤害的公式（§2.11.2 数据驱动）
	var method_id: String = ""
	if not attack_def.is_empty() and attack_def.has("method"):
		method_id = String(attack_def.get("method", ""))
	if method_id.is_empty():
		method_id = String(weapon_data.get("attack_method", "melee"))
	if not method.is_empty():
		method_id = method
	var attacker_strength: int = 0
	if attacker != null and attacker.get("strength") != null:
		attacker_strength = int(attacker.strength)
	var scaled: float = apply_strength_formula(base_damage, attacker_strength, method_id)

	# 暴击判定：attack_type_def.crit_chance 优先，其次 weapon_data.crit_chance
	var crit_chance: float = 0.05
	if not attack_def.is_empty() and attack_def.has("crit_chance"):
		crit_chance = float(attack_def.get("crit_chance", 0.05))
	else:
		crit_chance = float(weapon_data.get("crit_chance", 0.05))
	var is_crit: bool = randf() < crit_chance
	var crit_mult: float = float(weapon_data.get("crit_multiplier", 1.5)) if is_crit else 1.0

	# 护甲减免（按伤害类型 armor_scale 缩放减免比例）
	var armor_reduction: float = 0.0
	var target_armor = target.get("armor")
	var armor_scale: float = 1.0
	var dt_data: Dictionary = DataRegistry.get_data("damage_types", "damage_type." + damage_type)
	if not dt_data.is_empty():
		armor_scale = float(dt_data.get("armor_scale", 1.0))
	if target_armor != null:
		armor_reduction = float(target_armor) * 0.5 * armor_scale

	# 最终伤害：基础(按攻击方式缩放) × 暴击 - 护甲减免，最小 1
	# §5.2 玩家进度曲线：若攻击者为玩家，叠加 DPS 对数倍率
	var damage: int = int(round(scaled * crit_mult - armor_reduction))
	if attacker != null and attacker.is_in_group("player"):
		damage = int(round(float(damage) * ProgressionManager.get_player_dps_mult()))
	damage = max(1, damage)  # 最小伤害为1

	return damage

## §2.11.2 属性公式：不同攻击方式（attack_methods 配置）使用不同公式计算力量对伤害的影响
## 攻击方式通过 formula_type 声明公式类型，formula_params 提供参数（MOD 可覆盖）
func apply_strength_formula(base_damage: int, strength: int, method_id: String, method_data: Dictionary = {}) -> float:
	## 公开：按攻击方式（attack_methods 配置）计算力量对伤害的影响，供实战伤害路径调用
	## method_data 可传入调用方已取到的配置（避免重复查询）；缺失时按 method_id 查询
	if method_data.is_empty():
		method_data = DataRegistry.get_data("attack_methods", "attack_method." + method_id)
	var formula_type: String = String(method_data.get("formula_type", method_data.get("formula", "mult_percent")))
	var params: Dictionary = method_data.get("formula_params", {})
	var divisor: float = float(params.get("divisor", 100.0))
	var k: float = float(params.get("k", 0.5))
	var str_val: float = float(maxi(strength, 0))
	match formula_type:
		"flat":
			# 伤害不受力量影响（召唤/陷阱）
			return float(base_damage)
		"linear_bonus":
			# 力量每点 +k 线性加成（枪械）
			return float(base_damage) + str_val * k
		"sqrt_bonus":
			# 力量收益边际递减，吃根号（箭矢/魔法）
			return float(base_damage) * (1.0 + sqrt(str_val) / divisor)
		"mult_percent":
			# 力量每点 +1/divisor 的百分比加成（近战/徒手/投掷）
			return float(base_damage) * (1.0 + str_val / divisor)
		_:
			return float(base_damage) * (1.0 + str_val / divisor)

func _find_attack_type(weapon_data: Dictionary, method: String) -> Dictionary:
	## 从 weapon_data.attack_types 数组中查找指定攻击方式（method）的定义
	## 返回空 Dictionary 表示未找到（调用方回退到 legacy 字段）
	if method.is_empty():
		return {}
	var attack_types_raw = weapon_data.get("attack_types", null)
	if not (attack_types_raw is Array):
		return {}
	for atk in attack_types_raw:
		if atk is Dictionary and String(atk.get("method", atk.get("type", ""))) == method:
			return atk
	return {}

func deal_damage(source: Node, target: Node, amount: int, damage_type: String = "physical", armor_pen: float = 0.0) -> void:
	if not is_instance_valid(target):
		return
	# §2.16.3 可变数据机制：发射 entity_damaged，MOD 可修改 amount（如伤害减免/增加）
	var payload: Dictionary = EventBus.emit_mutable("entity_damaged", {
		"amount": amount,
		"source": source,
		"target": target,
		"damage_type": damage_type,
		"weapon": null,
	})
	# 若被取消则不造成伤害
	if payload.get("cancelled", false):
		return
	var final_amount: int = int(payload.get("amount", amount))
	if target.has_method("take_damage"):
		# 伤害类型参与目标减伤计算（damage_types.armor_scale）；旧签名目标按物理处理
		if target is Player3D:
			target.take_damage(final_amount, source, damage_type)
		elif target is NPC3D:
			target.take_damage(final_amount, source, damage_type, armor_pen)
		else:
			target.take_damage(final_amount, source)
		damage_dealt.emit(final_amount, target, damage_type)
		EventBus.emit("damage_dealt", {
			"amount": final_amount,
			"source": source,
			"target": target,
			"damage_type": damage_type
		})

func get_attack_range(tool_data: Dictionary) -> Dictionary:
	## 获取攻击范围 { "reach_min": 1, "reach_max": 3 }
	return {
		"reach_min": tool_data.get("reach_min", 1),
		"reach_max": tool_data.get("reach_max", 1)
	}

func is_in_range(attacker_pos: Vector2, target_pos: Vector2, range_data: Dictionary) -> bool:
	var dist := attacker_pos.distance_to(target_pos)
	return dist >= range_data.get("reach_min", 0) and dist <= range_data.get("reach_max", 1)

func calculate_knockback(attacker: Node, weapon_data: Dictionary) -> float:
	var base_knockback: float = weapon_data.get("knockback", 0.0)
	var strength_bonus := 0.0
	if attacker.has_method("get_attr"):
		var str_val: int = attacker.strength
		strength_bonus = str_val * 0.2
	return base_knockback + strength_bonus

func get_damage_type_name(damage_type: String) -> String:
	return I18nManager.translate("damage." + damage_type)