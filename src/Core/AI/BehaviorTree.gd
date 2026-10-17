class_name BTNode
extends RefCounted
## 行为树节点系统（策划案 §7.2）
## 实现可复用的行为树节点，用于复杂 AI（如 Boss）
## 在 FSM 之上叠加 BT：FSM 决定高层状态（IDLE/CHASE/ATTACK/FLEE/DEAD），
## BT 在 ATTACK/CHASE 状态内决定具体行动顺序
##
## 节点类型表（§7.2）：
##   Composite  Sequence / Selector
##   Decorator  Inverter / Cooldown
##   Condition  HasTarget / HPBelow / IsNight
##   Action     MoveTo / Attack / Summon / CastAbility
##
## 执行模型：
##   actor 是 NPC 节点，BT 节点通过 actor 暴露的接口（bt_* 方法）读取状态/调用动作
##   actor 必须实现以下方法（按需）：
##     - bt_move_to(pos: Vector2, delta: float) -> void
##     - bt_attack() -> int（返回 BTNode.Status）
##     - bt_summon(count: int) -> int
##     - bt_cast_ability(ability_id: String) -> int
##     - aggro_list: AggroList 字段
##     - max_health / current_health 字段

# ============================================================
# 状态枚举
# ============================================================
enum Status {
	SUCCESS,   # 执行成功
	FAILURE,   # 执行失败
	RUNNING    # 执行中，下帧继续
}

# ============================================================
# 基类 execute（子类覆盖）
# ============================================================
func execute(_actor: Node, _delta: float) -> int:
	return Status.FAILURE


# ============================================================
# Composite 节点：组合多个子节点
# ============================================================

## Sequence：顺序执行子节点，全部 SUCCESS 才返回 SUCCESS，遇到 FAILURE/RUNNING 立即返回
class Sequence:
	extends BTNode
	var children: Array = []  # Array[BTNode]

	func _init(children: Array = []) -> void:
		self.children = children

	func execute(actor: Node, delta: float) -> int:
		for child in children:
			var status: int = child.execute(actor, delta)
			if status != Status.SUCCESS:
				return status
		return Status.SUCCESS


## Selector：任一子节点 SUCCESS 即返回 SUCCESS，全部 FAILURE 才返回 FAILURE
class Selector:
	extends BTNode
	var children: Array = []  # Array[BTNode]

	func _init(children: Array = []) -> void:
		self.children = children

	func execute(actor: Node, delta: float) -> int:
		for child in children:
			var status: int = child.execute(actor, delta)
			if status != Status.FAILURE:
				return status
		return Status.FAILURE


# ============================================================
# Decorator 节点：装饰单个子节点
# ============================================================

## Inverter：反转子节点结果（SUCCESS↔FAILURE，RUNNING 不变）
class Inverter:
	extends BTNode
	var child: BTNode

	func _init(child: BTNode) -> void:
		self.child = child

	func execute(actor: Node, delta: float) -> int:
		var status: int = child.execute(actor, delta)
		if status == Status.SUCCESS:
			return Status.FAILURE
		if status == Status.FAILURE:
			return Status.SUCCESS
		return Status.RUNNING


## Cooldown：子节点执行后进入冷却，冷却期间返回 FAILURE
class Cooldown:
	extends BTNode
	var child: BTNode
	var cooldown_time: float
	var _timer: float = 0.0

	func _init(child: BTNode, cooldown_time: float) -> void:
		self.child = child
		self.cooldown_time = cooldown_time

	func execute(actor: Node, delta: float) -> int:
		if _timer > 0.0:
			_timer -= delta
			return Status.FAILURE
		var status: int = child.execute(actor, delta)
		# 成功/失败后启动冷却（RUNNING 不冷却）
		if status == Status.SUCCESS or status == Status.FAILURE:
			_timer = cooldown_time
		return status


# ============================================================
# Condition 节点：返回 SUCCESS/FAILURE 的条件判断
# ============================================================

class Condition:
	extends BTNode

	## 子类覆盖：返回 true 表示条件满足
	func evaluate(_actor: Node) -> bool:
		return false

	func execute(actor: Node, _delta: float) -> int:
		return Status.SUCCESS if evaluate(actor) else Status.FAILURE


## HasTarget：是否有仇恨目标
class HasTarget:
	extends Condition

	func evaluate(actor: Node) -> bool:
		var aggro = actor.get("aggro_list")
		if aggro == null or not (aggro is AggroList):
			return false
		return aggro.get_top() != null


## HPBelow：HP 低于阈值（默认 30%）
class HPBelow:
	extends Condition
	var threshold: float  # 0~1 比例

	func _init(threshold: float = 0.3) -> void:
		self.threshold = threshold

	func evaluate(actor: Node) -> bool:
		var max_hp = actor.get("max_health")
		var cur_hp = actor.get("current_health")
		if max_hp == null or cur_hp == null:
			return false
		var max_f: float = float(max_hp)
		if max_f <= 0.0:
			return false
		return float(cur_hp) < max_f * threshold


## HPInRange：HP 比例在 [low, high) 区间内
## 用于 Boss 阶段切换：阶段 1 BT 中 Sequence(HPInRange(0.5, 1.01), Attack) 表示 HP>=50% 时攻击
class HPInRange:
	extends Condition
	var low: float   # 闭区间下限
	var high: float  # 开区间上限

	func _init(low: float = 0.0, high: float = 1.01) -> void:
		self.low = low
		self.high = high

	func evaluate(actor: Node) -> bool:
		var max_hp = actor.get("max_health")
		var cur_hp = actor.get("current_health")
		if max_hp == null or cur_hp == null:
			return false
		var max_f: float = float(max_hp)
		if max_f <= 0.0:
			return false
		var ratio: float = float(cur_hp) / max_f
		return ratio >= low and ratio < high


## BossStageEqual：Boss 当前阶段是否等于指定值（§12.5 阶段切换）
class BossStageEqual:
	extends Condition
	var stage: int

	func _init(stage: int = 0) -> void:
		self.stage = stage

	func evaluate(actor: Node) -> bool:
		var s = actor.get("boss_stage")
		if s == null:
			return false
		return int(s) == stage


## IsNight：是否夜间
class IsNight:
	extends Condition

	func evaluate(actor: Node) -> bool:
		# 优先通过 TimeSystem.is_daytime() 取反
		var time_sys = actor.get_node_or_null("/root/Main/TimeSystem")
		if time_sys != null and time_sys.has_method("is_daytime"):
			return not time_sys.is_daytime()
		# 回退：通过 GameManager.get_game_hour() 判断 18:00~06:00 为夜间
		if GameManager != null and GameManager.has_method("get_game_hour"):
			var hour: float = GameManager.get_game_hour()
			return hour >= 18.0 or hour < 6.0
		return false


# ============================================================
# Action 节点：执行实际动作
# ============================================================

class Action:
	extends BTNode
	## 基类，子类覆盖 execute


## MoveTo：朝仇恨目标移动
class MoveTo:
	extends Action

	func execute(actor: Node, delta: float) -> int:
		var aggro = actor.get("aggro_list")
		if aggro == null or not (aggro is AggroList):
			return Status.FAILURE
		var target: Node = aggro.get_top()
		if not is_instance_valid(target):
			return Status.FAILURE
		if actor.has_method("bt_move_to"):
			actor.bt_move_to(target.position, delta)
			return Status.RUNNING
		return Status.FAILURE


## Attack：执行攻击
class Attack:
	extends Action

	func execute(actor: Node, _delta: float) -> int:
		if actor.has_method("bt_attack"):
			return int(actor.bt_attack())
		return Status.FAILURE


## Summon：召唤援军（Boss 用）
class Summon:
	extends Action
	var count: int = 3

	func _init(count: int = 3) -> void:
		self.count = count

	func execute(actor: Node, _delta: float) -> int:
		if actor.has_method("bt_summon"):
			return int(actor.bt_summon(count))
		return Status.FAILURE


## CastAbility：释放异能（新人类 NPC 用）
class CastAbility:
	extends Action
	var ability_id: String = ""

	func _init(ability_id: String = "") -> void:
		self.ability_id = ability_id

	func execute(actor: Node, _delta: float) -> int:
		if actor.has_method("bt_cast_ability"):
			return int(actor.bt_cast_ability(ability_id))
		return Status.FAILURE


# ============================================================
# BehaviorTree 容器：持有根节点，提供 tick 接口
# ============================================================

class BehaviorTree:
	extends RefCounted
	var root: BTNode

	func _init(root: BTNode) -> void:
		self.root = root

	## 每帧调用：执行整棵树
	## 返回根节点的 Status
	func tick(actor: Node, delta: float) -> int:
		return root.execute(actor, delta)
