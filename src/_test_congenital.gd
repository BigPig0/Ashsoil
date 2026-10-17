extends Node

# 先天（初始加成）系统 headless 测试
# 运行：godot --headless --path src res://_test_congenital.tscn
# 任一断言失败退出码 1

var _pass: int = 0
var _fail: int = 0

func _ready() -> void:
	await get_tree().process_frame
	_test_config()
	_test_resolve()
	_test_roll()
	await get_tree().process_frame
	print("RESULT: %d PASS, %d FAIL" % [_pass, _fail])
	get_tree().quit(0 if _fail == 0 else 1)

func _check(cond: bool, msg: String) -> void:
	if cond:
		_pass += 1
	else:
		_fail += 1
		print("  [FAIL] ", msg)

func _test_config() -> void:
	print("[先天配置]")
	var cfg: Dictionary = Congenital.get_config()
	_check(int(cfg.get("offer_count", 0)) == 6, "offer_count=6，实际 %s" % str(cfg.get("offer_count")))
	_check(int(cfg.get("pick_count", 0)) == 1, "pick_count=1")
	var pool: Array = cfg.get("pool", [])
	_check(pool.size() >= 3, "候选池含多个条目，实际 %d" % pool.size())
	# 池条目均有 category+id
	var has_talent: bool = false
	var has_skill: bool = false
	var has_item: bool = false
	for e in pool:
		var cat: String = String((e as Dictionary).get("category", ""))
		if cat == "talent": has_talent = true
		if cat == "skill": has_skill = true
		if cat == "item": has_item = true
	_check(has_talent, "候选池含 天赋")
	_check(has_skill, "候选池含 技能")
	_check(has_item, "候选池含 物品")

func _test_resolve() -> void:
	print("[先天条目解析]")
	var skill: Dictionary = Congenital.resolve_entry("skill", "skill.core.harvest")
	_check(String(skill.get("category", "")) == "skill", "技能类别解析")
	_check(String(skill.get("type_label", "")) == "技能", "技能类型名=技能")
	_check(not String(skill.get("name", "")).is_empty(), "技能名称非空")
	var talent: Dictionary = Congenital.resolve_entry("talent", "talent.core.strong")
	_check(String(talent.get("type_label", "")) == "天赋", "天赋类型名=天赋")
	_check(not String(talent.get("name", "")).is_empty(), "天赋名称非空")
	var item: Dictionary = Congenital.resolve_entry("item", "item.wood", 10)
	_check(String(item.get("type_label", "")) == "物品", "物品类型名=物品")
	_check(int(item.get("quantity", 0)) == 10, "物品数量=10")
	var tool: Dictionary = Congenital.resolve_entry("tool", "tool.axe.stone")
	_check(String(tool.get("type_label", "")) == "工具", "工具类型名=工具")

func _test_roll() -> void:
	print("[先天候选随机（不按类别，只列具体）]")
	var cfg: Dictionary = Congenital.get_config()
	var offers: Array = Congenital.roll_offers()
	_check(offers.size() > 0, "滚动出候选，实际 %d" % offers.size())
	_check(offers.size() <= int(cfg.get("offer_count", 6)), "候选数 ≤ offer_count")
	# 无重复条目
	var seen: Dictionary = {}
	var dup: bool = false
	for o in offers:
		var key: String = "%s/%s" % [String(o.get("category", "")), String(o.get("id", ""))]
		if seen.has(key):
			dup = true
		seen[key] = true
	_check(not dup, "候选无重复条目")
	# 每个都是具体条目（有 category 与 id 与 name）
	var all_valid: bool = true
	for o in offers:
		if String(o.get("id", "")).is_empty() or String(o.get("category", "")).is_empty() or String(o.get("name", "")).is_empty():
			all_valid = false
	_check(all_valid, "每个候选均为具体条目")
