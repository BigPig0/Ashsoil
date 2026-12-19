extends Node
class_name PlayerActionRig
## 玩家持握与动作层（数据驱动 + 二骨 IK）
##
## 职责：
##  - 按物品握持档案（poses/grips）决定左右手挂点、握点偏移与待机手位
##  - 播放 poses/actions 动作关键帧：手部目标点 + 躯干/手部朝向 + 事件帧
##  - 通过解析式二骨 IK 驱动 CharacterModel 的肩/肘，动作结束平滑回到待机握姿
##
## 动作事件：action_event(event_name, {action, context})，由 Player3D 在命中/释放/
## 进食/播种/放置帧执行结算，保证动画与玩法时序解耦。

signal action_event(event_name: String, info: Dictionary)
signal action_finished(action_id: String)

const UPPER_LEN: float = 0.26		## 与 CharacterModel._build_arm 保持一致
const FORE_LEN: float = 0.24
const MOVE_SMOOTH: float = 24.0		## 手部位置平滑速度（1/s）
const ROT_SMOOTH: float = 20.0		## 手部朝向平滑速度（1/s）

const DEFAULT_IDLE_R: Vector3 = Vector3(0.225, 0.90, -0.02)
const DEFAULT_IDLE_L: Vector3 = Vector3(-0.225, 0.90, -0.02)

var model: CharacterModel = null

var _actions: Dictionary = {}
var _grips: Dictionary = {}
var _anim_time: float = 0.0

var _idle_r: Vector3 = DEFAULT_IDLE_R
var _idle_l: Vector3 = DEFAULT_IDLE_L
var _idle_rrot: Variant = null		## Quaternion 或 null（null = 手部随前臂）
var _idle_lrot: Variant = null

var _cur_r: Vector3 = DEFAULT_IDLE_R
var _cur_l: Vector3 = DEFAULT_IDLE_L
var _cur_rrot: Quaternion = Quaternion.IDENTITY
var _cur_lrot: Quaternion = Quaternion.IDENTITY
var _cur_rrot_valid: bool = false
var _cur_lrot_valid: bool = false

var _action_id: String = ""
var _clip: Dictionary = {}
var _duration: float = 0.0
var _time: float = 0.0
var _context: Dictionary = {}
var _fired: Dictionary = {}


func setup(p_model: CharacterModel) -> void:
	model = p_model
	_load_data()


func _load_data() -> void:
	_actions.clear()
	_grips.clear()
	var all: Array = DataRegistry.get_all("poses")
	for item in all:
		if not (item is Dictionary):
			continue
		var data: Dictionary = item
		var id: String = str(data.get("id", ""))
		if id.begins_with("action."):
			_actions[id] = data
		elif id.begins_with("grip."):
			_grips[id] = data


# ---------- 握持档案 ----------

func get_grip(item: Dictionary) -> Dictionary:
	## 解析握持档案：物品自带 grip > 专属 id > 类型/类别 > 内置回退
	var profile: Dictionary = _builtin_profile(item)
	if item.is_empty():
		return profile
	var id: String = str(item.get("id", ""))
	var item_type: String = str(item.get("type", ""))
	var category: String = str(item.get("category", ""))
	var keys: Array[String] = []
	if not id.is_empty():
		keys.append("grip." + id)
	if id.begins_with("tool.gun."):
		keys.append("grip.gun")
	elif id.begins_with("tool.bow.") or item_type == "bow":
		keys.append("grip.bow")
	elif id.begins_with("tool.shield.") or item_type == "shield":
		keys.append("grip.shield")
	elif id.begins_with("tool.fishing_rod.") or item_type == "fishing_rod" or item_type == "rod":
		keys.append("grip.rod")
	elif id.begins_with("tool.pickaxe."):
		keys.append("grip.pickaxe")
	elif id.begins_with("tool.hoe.") or id.begins_with("tool.sickle."):
		keys.append("grip.hoe")
	elif id.begins_with("tool."):
		keys.append("grip.melee")
	if id == "item.torch":
		keys.append("grip.torch")
	if category == "food" or category == "consumable" or item_type == "food" or item_type == "consumable":
		keys.append("grip.food")
	if item_type == "seed" or category == "seed":
		keys.append("grip.seed")
	for key in keys:
		if _grips.has(key):
			_merge(profile, _grips[key])
			break
	var inline = item.get("grip", null)
	if inline is Dictionary:
		_merge(profile, inline)
	return profile


func _builtin_profile(item: Dictionary) -> Dictionary:
	var id: String = str(item.get("id", ""))
	var item_type: String = str(item.get("type", ""))
	var category: String = str(item.get("category", ""))
	if id.begins_with("tool.gun."):
		return {"hand": "right", "rotation": [-90.0, 0.0, 0.0], "grip_height": 0.12}
	if id.begins_with("tool.bow.") or item_type == "bow":
		return {"hand": "left", "rotation": [0.0, 0.0, 0.0], "grip_height": 0.34}
	if id.begins_with("tool.shield.") or item_type == "shield":
		return {"hand": "left", "rotation": [0.0, 0.0, 0.0], "grip_height": 0.22}
	if id.begins_with("tool.fishing_rod.") or item_type == "fishing_rod" or item_type == "rod":
		return {"hand": "right", "rotation": [-70.0, 0.0, 0.0], "grip_height": 0.18}
	if id == "item.torch":
		return {"hand": "right", "rotation": [0.0, 0.0, 0.0], "grip_height": 0.10}
	if category == "food" or category == "consumable" or item_type == "food" or item_type == "consumable":
		return {"hand": "left", "rotation": [0.0, 0.0, 0.0], "grip_height": 0.05,
				"idle_l": [-0.30, 1.08, -0.18]}
	if item_type == "seed" or category == "seed":
		return {"hand": "left", "rotation": [0.0, 0.0, 0.0], "grip_height": 0.06,
				"idle_l": [-0.28, 1.06, -0.18]}
	return {"hand": "right", "rotation": [-90.0, 0.0, 0.0], "grip_height": 0.22}


func _merge(base: Dictionary, patch: Dictionary) -> void:
	for key in patch.keys():
		base[key] = patch[key]


# ---------- 待机握姿 ----------

func set_held_items(right_item: Dictionary, left_item: Dictionary) -> void:
	_idle_r = DEFAULT_IDLE_R
	_idle_l = DEFAULT_IDLE_L
	_idle_rrot = null
	_idle_lrot = null
	_apply_idle_profile(get_grip(right_item))
	_apply_idle_profile(get_grip(left_item))


func _apply_idle_profile(profile: Dictionary) -> void:
	if profile.has("idle_r"):
		_idle_r = _vec(profile["idle_r"], _idle_r)
	if profile.has("idle_l"):
		_idle_l = _vec(profile["idle_l"], _idle_l)
	if profile.has("idle_rrot"):
		_idle_rrot = _rot_deg(profile["idle_rrot"], Quaternion.IDENTITY)
	if profile.has("idle_lrot"):
		_idle_lrot = _rot_deg(profile["idle_lrot"], Quaternion.IDENTITY)


# ---------- 动作播放 ----------

func play(action_id: String, context: Dictionary = {}) -> float:
	if _actions.is_empty():
		_load_data()
	if not _actions.has(action_id):
		return 0.0
	var clip: Dictionary = _actions[action_id]
	var duration: float = float(clip.get("duration", 0.5))
	if duration <= 0.0:
		return 0.0
	_action_id = action_id
	_clip = clip
	_duration = duration
	_time = 0.0
	_context = context
	_fired.clear()
	return duration


func is_busy() -> bool:
	return not _action_id.is_empty()


func locks_movement() -> bool:
	if _action_id.is_empty():
		return false
	return bool(_clip.get("lock_move", true))


func current_action() -> String:
	return _action_id


func update(delta: float, moving_speed: float) -> void:
	if model == null or model.arm_right == null:
		return
	var move_factor: float = clampf(moving_speed / 4.3, 0.0, 1.0)
	_anim_time += delta * (0.35 + move_factor)
	var swing: float = sin(_anim_time * 6.0) * move_factor
	var target_r: Vector3 = _idle_r
	var target_l: Vector3 = _idle_l
	var want_rrot: Variant = _idle_rrot
	var want_lrot: Variant = _idle_lrot
	if not _action_id.is_empty():
		_time += delta
		var pose: Dictionary = _clip_pose(_time)
		target_r = pose["rhand"]
		target_l = pose["lhand"]
		if pose["rrot"] != null:
			want_rrot = pose["rrot"]
		if pose["lrot"] != null:
			want_lrot = pose["lrot"]
		_fire_events()
		if _time >= _duration:
			var finished_id: String = _action_id
			_action_id = ""
			_clip = {}
			_time = 0.0
			action_finished.emit(finished_id)
	# 待机/行走：手部外张到体型净空（不贴躯干/不插入髋部），行走时轻微反向摆动
	if _action_id.is_empty():
		var clear_x: float = model.get_hand_clearance_x() if model != null else 0.33
		target_r.x = maxf(absf(target_r.x), clear_x)
		target_l.x = -maxf(absf(target_l.x), clear_x)
		target_r += Vector3(0.0, 0.03 * swing, 0.10 * swing)
		target_l += Vector3(0.0, -0.03 * swing, -0.10 * swing)
	var k: float = clampf(delta * MOVE_SMOOTH, 0.0, 1.0)
	_cur_r = _cur_r.lerp(target_r, k)
	_cur_l = _cur_l.lerp(target_l, k)
	_apply_hand_rotation("right", want_rrot, delta)
	_apply_hand_rotation("left", want_lrot, delta)
	_solve_arm(true, _cur_r, want_rrot)
	_solve_arm(false, _cur_l, want_lrot)


func _clip_pose(t: float) -> Dictionary:
	var keys: Array = _clip.get("keys", [])
	var out: Dictionary = {
		"rhand": _idle_r, "lhand": _idle_l, "rrot": null, "lrot": null,
	}
	if keys.size() < 2:
		return out
	var a: Dictionary = keys[0]
	var b: Dictionary = keys[keys.size() - 1]
	for i in range(keys.size() - 1):
		var k0: Dictionary = keys[i]
		var k1: Dictionary = keys[i + 1]
		if t >= float(k0.get("t", 0.0)) and t <= float(k1.get("t", 0.0)):
			a = k0
			b = k1
			break
	var span: float = maxf(float(b.get("t", 0.0)) - float(a.get("t", 0.0)), 0.0001)
	var f: float = clampf((t - float(a.get("t", 0.0))) / span, 0.0, 1.0)
	out["rhand"] = _vec(a.get("rhand", null), _idle_r).lerp(_vec(b.get("rhand", null), _idle_r), f)
	out["lhand"] = _vec(a.get("lhand", null), _idle_l).lerp(_vec(b.get("lhand", null), _idle_l), f)
	var ra: Variant = _key_rot(a, "rrot")
	var rb: Variant = _key_rot(b, "rrot")
	if ra != null and rb != null:
		var qa: Quaternion = ra
		var qb: Quaternion = rb
		out["rrot"] = qa.slerp(qb, f)
	elif ra != null:
		out["rrot"] = ra
	elif rb != null:
		out["rrot"] = rb
	var la: Variant = _key_rot(a, "lrot")
	var lb: Variant = _key_rot(b, "lrot")
	if la != null and lb != null:
		var qla: Quaternion = la
		var qlb: Quaternion = lb
		out["lrot"] = qla.slerp(qlb, f)
	elif la != null:
		out["lrot"] = la
	elif lb != null:
		out["lrot"] = lb
	return out


func _fire_events() -> void:
	var keys: Array = _clip.get("keys", [])
	for i in range(keys.size()):
		var key: Dictionary = keys[i]
		if not key.has("event"):
			continue
		if _fired.has(i):
			continue
		if _time >= float(key.get("t", 0.0)):
			_fired[i] = true
			action_event.emit(str(key["event"]), {"action": _action_id, "context": _context})


func _apply_hand_rotation(side: String, desired: Variant, delta: float) -> void:
	var is_right: bool = side == "right"
	if desired == null:
		if is_right:
			_cur_rrot_valid = false
			if model.hand_right != null:
				model.hand_right.quaternion = Quaternion.IDENTITY
		else:
			_cur_lrot_valid = false
			if model.hand_left != null:
				model.hand_left.quaternion = Quaternion.IDENTITY
		return
	var target: Quaternion = desired
	if is_right:
		if _cur_rrot_valid:
			_cur_rrot = _cur_rrot.slerp(target, clampf(delta * ROT_SMOOTH, 0.0, 1.0))
		else:
			_cur_rrot = target
			_cur_rrot_valid = true
	else:
		if _cur_lrot_valid:
			_cur_lrot = _cur_lrot.slerp(target, clampf(delta * ROT_SMOOTH, 0.0, 1.0))
		else:
			_cur_lrot = target
			_cur_lrot_valid = true


func _solve_arm(is_right: bool, target: Vector3, desired_hand_rot: Variant) -> void:
	var shoulder: Node3D = model.arm_right if is_right else model.arm_left
	var elbow: Node3D = model.elbow_right if is_right else model.elbow_left
	var hand: Node3D = model.hand_right if is_right else model.hand_left
	if shoulder == null or elbow == null or hand == null:
		return
	var origin: Vector3 = shoulder.position
	var to_target: Vector3 = target - origin
	var dist: float = clampf(to_target.length(), 0.05, UPPER_LEN + FORE_LEN - 0.002)
	var dir: Vector3 = to_target.normalized() if to_target.length_squared() > 0.000001 else Vector3.DOWN
	var cos_angle: float = (UPPER_LEN * UPPER_LEN + dist * dist - FORE_LEN * FORE_LEN) / (2.0 * UPPER_LEN * dist)
	var angle: float = acos(clampf(cos_angle, -1.0, 1.0))
	var pole: Vector3 = Vector3(1.0 if is_right else -1.0, 0.0, 0.45)
	var side: Vector3 = pole - dir * pole.dot(dir)
	if side.length_squared() < 0.0001:
		side = Vector3(1.0 if is_right else -1.0, 0.0, 0.0)
		side = side - dir * side.dot(dir)
	side = side.normalized()
	var elbow_pos: Vector3 = origin + dir * (cos(angle) * UPPER_LEN) + side * (sin(angle) * UPPER_LEN)
	var upper_dir: Vector3 = (elbow_pos - origin).normalized()
	shoulder.quaternion = Quaternion(Vector3.DOWN, upper_dir)
	var fore_dir_model: Vector3 = (target - elbow_pos).normalized()
	var fore_dir_local: Vector3 = shoulder.quaternion.inverse() * fore_dir_model
	elbow.quaternion = Quaternion(Vector3.DOWN, fore_dir_local)
	if desired_hand_rot == null:
		hand.quaternion = Quaternion.IDENTITY
	else:
		var parent_q: Quaternion = shoulder.quaternion * elbow.quaternion
		var desired: Quaternion = _cur_rrot if is_right else _cur_lrot
		hand.quaternion = parent_q.inverse() * desired


# ---------- JSON 值转换 ----------

func _vec(value: Variant, fallback: Vector3) -> Vector3:
	if value is Array and (value as Array).size() >= 3:
		var arr: Array = value
		return Vector3(float(arr[0]), float(arr[1]), float(arr[2]))
	return fallback


func _rot_deg(value: Variant, fallback: Quaternion) -> Quaternion:
	if value is Array and (value as Array).size() >= 3:
		var arr: Array = value
		return Quaternion.from_euler(Vector3(deg_to_rad(float(arr[0])),
				deg_to_rad(float(arr[1])), deg_to_rad(float(arr[2]))))
	return fallback


func _key_rot(key: Dictionary, field: String) -> Variant:
	if not key.has(field):
		return null
	return _rot_deg(key[field], Quaternion.IDENTITY)
