extends RefCounted
class_name SkillBase
## 技能/天赋公共基类（策划 §2.18 技能与天赋数据驱动框架）
## 存放所有技能/天赋共用的元数据字段（id/名称/描述/类型/origin/seed 等），
## 数据来源为合并后的技能字典（数据定义 + 个体 seed 差异），见 Character._resolve_skill。

# ============================================================
# 通用元数据
# ============================================================
var skill_id: String = ""          # 全限定 ID（如 core:talent.core.strong）
var display_name: String = ""      # 显示名称
var description: String = ""       # 描述
var skill_type: String = ""        # "active"（主动技能）/ "passive"（被动天赋）
var origin: String = ""            # originID 逻辑模板（决定执行器类）
var icon: String = ""              # 图标路径
var seed: int = 0                  # 个体种子（-15~15，效果 ±seed%）
var starter_eligible: bool = false # 是否可作为初始技能

var _data: Dictionary = {}         # 合并后的完整技能字典（供子类读取业务字段）

## 从合并字典初始化，返回自身便于链式调用
func setup(data: Dictionary, seed: int = 0) -> SkillBase:
	_data = data.duplicate(true)
	skill_id = String(_data.get("id", ""))
	display_name = I18nManager.data_display_name(_data)
	description = I18nManager.data_text(_data, "description")
	skill_type = String(_data.get("type", ""))
	origin = String(_data.get("origin", ""))
	icon = String(_data.get("icon", ""))
	starter_eligible = bool(_data.get("starter_eligible", false))
	if seed != 0:
		self.seed = seed
	else:
		self.seed = int(_data.get("seed", 0))
	return self

## 个体种子乘数：seed=-15 → 0.85，seed=15 → 1.15
func seed_multiplier() -> float:
	return 1.0 + float(seed) / 100.0

func get_raw_data() -> Dictionary:
	return _data