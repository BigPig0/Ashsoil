extends Node
## §2.14 数据注册表回归：依赖链短引用解析 + 命名空间可见性 + 显式覆盖声明
## 覆盖：§2.14.2.1（依赖 = 可见性）/ §2.14.3.2（覆盖权限）/ §2.14.3.3（字段级覆盖）/ §2.14.3.5（解析顺序）

var _fails: int = 0


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		print("PASS  %s %s" % [name, detail])
	else:
		_fails += 1
		print("FAIL  %s %s" % [name, detail])


func _ready() -> void:
	EventBus.subscribe("mods_loaded", _on_mods_loaded)


func _on_mods_loaded(_data = null) -> void:
	for i in 3:
		await get_tree().process_frame
	_run_checks()
	print("RESULT data_registry_deps fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _run_checks() -> void:
	# ① 真实 MOD 依赖链可见性
	_check("apocalypse sees farming",
		DataRegistry.is_namespace_visible("ashsoil.farming.apocalypse", "ashsoil.farming"))
	_check("zombie cannot see farming",
		not DataRegistry.is_namespace_visible("ashsoil.zombie", "ashsoil.farming"))
	_check("ability sees zombie (direct dep)",
		DataRegistry.is_namespace_visible("ashsoil.ability", "ashsoil.zombie"))
	_check("zombie cannot see ability",
		not DataRegistry.is_namespace_visible("ashsoil.zombie", "ashsoil.ability"))
	_check("everyone sees core",
		DataRegistry.is_namespace_visible("ashsoil.zombie", "core")
		and DataRegistry.is_namespace_visible("ashsoil.farming.apocalypse", "core"))

	# ② 解析顺序：自身 → 直接依赖 → 传递依赖 → core
	var apoc_order: Array = DataRegistry.get_namespace_visibility("ashsoil.farming.apocalypse")
	var order_ok: bool = not apoc_order.is_empty() \
		and String(apoc_order[0]) == "ashsoil.farming.apocalypse" \
		and apoc_order.has("ashsoil.farming") \
		and apoc_order.has("core") \
		and apoc_order.find("ashsoil.farming") < apoc_order.find("core")
	_check("apocalypse resolution order", order_ok, str(apoc_order))

	# ---- 合成命名空间（仅本测试进程内有效，测试结束即退出）----
	# 数据：同一逻辑 ID 在 self/dep/trans/core 各有不同取值
	DataRegistry.register_data("core", "item.dupe", {"id": "item.dupe", "value": "core"}, "items")
	DataRegistry.register_data("test.trans", "item.dupe", {"id": "item.dupe", "value": "trans"}, "items")
	DataRegistry.register_data("test.dep", "item.dupe", {"id": "item.dupe", "value": "dep"}, "items")
	DataRegistry.register_data("test.self", "item.dupe", {"id": "item.dupe", "value": "self"}, "items")
	DataRegistry.register_data("test.hidden", "item.secret", {"id": "item.secret", "value": "hidden"}, "items")
	DataRegistry.register_data("test.dep", "item.potion",
		{"id": "item.potion", "name": "药水", "value": 1}, "items")

	DataRegistry.set_namespace_visibility({
		"test.self": ["test.self", "test.dep", "test.trans", "core"],
		"test.dep": ["test.dep", "test.trans", "core"],
		"test.trans": ["test.trans", "core"],
		"test.hidden": ["test.hidden", "core"],
		"core": ["core"],
	})

	# ③ 短引用解析优先级
	_check("self namespace wins",
		String(DataRegistry.get_data_in_context("test.self", "item.dupe").get("value", "")) == "self")
	_check("direct dep wins when self lacks",
		String(DataRegistry.get_data_in_context("test.dep", "item.dupe").get("value", "")) == "dep")
	_check("transitive dep resolves",
		String(DataRegistry.get_data_in_context("test.trans", "item.dupe").get("value", "")) == "trans")
	_check("core fallback resolves",
		String(DataRegistry.get_data_in_context("test.hidden", "item.dupe").get("value", "")) == "core")

	# ④ 可见性拦截（全限定引用）
	_check("invisible namespace short-ref blocked",
		DataRegistry.get_data_in_context("test.self", "test.hidden:item.secret").is_empty())
	_check("visible namespace qualified-ref ok",
		String(DataRegistry.get_data_in_context("test.self", "test.dep:item.dupe").get("value", "")) == "dep")

	# ⑤ 覆盖权限判定
	_check("can_override visible target", DataRegistry.can_override("test.self", "test.dep:item.potion"))
	_check("cannot override invisible target", not DataRegistry.can_override("test.self", "test.hidden:item.secret"))
	_check("ModAPI.can_override delegates", not ModAPI.can_override("test.self", "test.hidden:item.secret"))

	# ⑥ JSON 覆盖声明：字段级（override_fields + data 包裹）
	var fields_ok: bool = ModManager._try_apply_override("test.self", {
		"id": "item.potion",
		"override": "test.dep:item.potion",
		"override_fields": ["value"],
		"data": {"value": 5},
	})
	var potion: Dictionary = DataRegistry.get_data_by_ns("test.dep", "item.potion", "items")
	_check("override_fields applied",
		fields_ok and int(potion.get("value", 0)) == 5 and String(potion.get("name", "")) == "药水",
		"value=%s name=%s" % [str(potion.get("value", -1)), str(potion.get("name", ""))])

	# ⑦ 整体替换：载荷缺 id/category 时由注册表回填
	var whole_ok: bool = ModManager._try_apply_override("test.self", {
		"override": "test.dep:item.potion",
		"data": {"value": 9},
	})
	potion = DataRegistry.get_data_by_ns("test.dep", "item.potion", "items")
	_check("whole replacement keeps metadata",
		whole_ok and int(potion.get("value", 0)) == 9 \
		and String(potion.get("id", "")) == "item.potion" \
		and String(potion.get("category", "")) == "items",
		"value=%s id=%s category=%s" % [str(potion.get("value", -1)), str(potion.get("id", "")), str(potion.get("category", ""))])

	# ⑧ 原始值保留（覆盖后 get_original 仍可查）
	var original: Dictionary = DataRegistry.get_original("test.dep:item.potion", "items")
	_check("original preserved after overrides", int(original.get("value", 0)) == 1, str(original.get("value", -1)))

	# ⑨ ModAPI.resolve_data 与依赖链解析一致
	_check("ModAPI.resolve_data context",
		String(ModAPI.resolve_data("test.self", "item.dupe").get("value", "")) == "self")
