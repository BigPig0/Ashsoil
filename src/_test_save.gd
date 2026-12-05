extends Node
## 临时校验脚本（用后删除）：Phase 4——地形编辑持久化（卸载恢复 + 存档 JSON 往返）

var _world: TerrainWorld = null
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
	var host: Node3D = Node3D.new()
	add_child(host)
	_world = TerrainWorld.new()
	_world.set_world_seed(42)
	host.add_child(_world)
	_world.create_chunk(Vector2i(0, 0))
	_world.create_chunk(Vector2i(1, 0))
	_run_checks(host)


func _run_checks(host: Node3D) -> void:
	# ① 笔刷编辑 → 卸载区块 → 重新生成：编辑保留
	var before: float = _world.get_height(5.0, 5.0)
	_world.apply_brush(Vector3(5, 0, 5), "raise", 4.0, 1.0, "", 1.0)
	var after_edit: float = _world.get_height(5.0, 5.0)
	_check("brush raises", after_edit > before, "%.2f→%.2f" % [before, after_edit])
	# 模拟区块卸载
	_world._chunks[Vector2i(0, 0)].queue_free()
	_world._chunks.erase(Vector2i(0, 0))
	_world.create_chunk(Vector2i(0, 0))
	var after_reload: float = _world.get_height(5.0, 5.0)
	_check("edit survives chunk unload", is_equal_approx(after_edit, after_reload), "edit=%.2f reload=%.2f" % [after_edit, after_reload])

	# ② 未编辑区块不受影响
	var untouched: float = _world.get_height(40.0, 5.0)		# chunk (1,0) 未编辑
	_check("unedited chunk intact", untouched > 0.0, "%.2f" % untouched)

	# ③ 存档快照 JSON 往返：改掉编辑 → 读档 → 编辑恢复
	var snapshot: Dictionary = _world.get_save_snapshot()
	var json_text: String = JSON.stringify(snapshot)
	var parsed: Dictionary = JSON.parse_string(json_text)
	var before_restore: float = _world.get_height(5.0, 5.0)
	# 模拟读档前又把地形刷平（下压多次）
	for i in 8:
		_world.apply_brush(Vector3(5, 0, 5), "lower", 4.0, 1.0, "", 1.0)
	var lowered: float = _world.get_height(5.0, 5.0)
	_check("second edit lowers", lowered < before_restore, "%.2f→%.2f" % [before_restore, lowered])
	_world.restore_from_snapshot(parsed)
	var restored: float = _world.get_height(5.0, 5.0)
	_check("load restores saved terrain", is_equal_approx(restored, after_edit), "saved=%.2f restored=%.2f" % [after_edit, restored])

	print("RESULT: %s (%d fails)" % ["ALL PASS" if _fails == 0 else "HAS FAILS", _fails])
	get_tree().quit(0 if _fails == 0 else 1)
