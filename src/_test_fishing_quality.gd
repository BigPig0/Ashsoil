extends Node
## 钓鱼品质回归：竿属性（成功率/时间/宝箱率/鱼池/宝箱池权重）与结算分发

var _main: Main3D = null
var _player: Player3D = null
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
	await _run_checks()
	print("RESULT fishing_quality fails=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _run_checks() -> void:
	# ① 三种品质竿的属性齐全且逐级变强
	var ids: Array = ["tool.fishing_rod.wood", "tool.fishing_rod.iron", "tool.fishing_rod.adamantine"]
	var bad: Array = []
	var last_success: float = 0.0
	var last_bite_max: float = 999.0
	var last_treasure: float = -1.0
	for rid in ids:
		var data = DataRegistry.get_data("tools", rid)
		if not (data is Dictionary) or not (data as Dictionary).has("fishing"):
			bad.append("missing:" + rid)
			continue
		var f: Dictionary = (data as Dictionary).get("fishing")
		for key in ["success_chance", "bite_min", "bite_max", "hook_window", "treasure_chance", "fish_pool", "treasure_pool"]:
			if not f.has(key):
				bad.append("%s.%s" % [rid, key])
		var success: float = float(f.get("success_chance", 0.0))
		var bite_max: float = float(f.get("bite_max", 0.0))
		var treasure: float = float(f.get("treasure_chance", 0.0))
		if success < last_success:
			bad.append("success-order:" + rid)
		if bite_max > last_bite_max:
			bad.append("time-order:" + rid)
		if treasure < last_treasure:
			bad.append("treasure-order:" + rid)
		last_success = success
		last_bite_max = bite_max
		last_treasure = treasure
	_check("3 rod qualities configured & ordered", bad.is_empty(), str(bad))

	# ② 鱼池 / 宝箱池条目均可解析
	var resolve_bad: Array = []
	for rid in ids:
		var f: Dictionary = (DataRegistry.get_data("tools", rid) as Dictionary).get("fishing")
		for key in ["fish_pool", "treasure_pool"]:
			for entry in f.get(key, []):
				var eid: String = str((entry as Dictionary).get("id", ""))
				if DataRegistry.get_item(eid).is_empty():
					resolve_bad.append(eid)
	_check("fish & treasure pools resolve", resolve_bad.is_empty(), str(resolve_bad))

	_main = Main3D.new()
	add_child(_main)
	for i in 10:
		await get_tree().process_frame
	_player = _main.player

	# ③ 成功率：0% 必失败 / 100% 必成功
	var fail_cfg: Dictionary = {"success_chance": 0.0, "fish_pool": [{"id": "item.fish_small", "weight": 1}]}
	var fail_result: Dictionary = _player.roll_fishing_result(fail_cfg)
	_check("zero success fails", not bool(fail_result.get("success", true)), str(fail_result))
	var ok_cfg: Dictionary = {
		"success_chance": 1.0, "treasure_chance": 0.0,
		"fish_pool": [{"id": "item.fish_small", "weight": 1}],
	}
	var ok_result: Dictionary = _player.roll_fishing_result(ok_cfg)
	_check("100% success catches fish", bool(ok_result.get("success", false))
		and str(ok_result.get("kind", "")) == "fish" and str(ok_result.get("id", "")) == "item.fish_small",
		str(ok_result))

	# ④ 宝箱率：100% 走宝箱池；宝箱池为空时回退鱼池
	var treasure_cfg: Dictionary = {
		"success_chance": 1.0, "treasure_chance": 1.0,
		"fish_pool": [{"id": "item.fish_small", "weight": 1}],
		"treasure_pool": [{"id": "item.iron_bar", "weight": 1}],
	}
	var treasure_result: Dictionary = _player.roll_fishing_result(treasure_cfg)
	_check("treasure chance routes to treasure pool", str(treasure_result.get("kind", "")) == "treasure"
		and str(treasure_result.get("id", "")) == "item.iron_bar", str(treasure_result))
	var fallback_cfg: Dictionary = {
		"success_chance": 1.0, "treasure_chance": 1.0,
		"fish_pool": [{"id": "item.fish_small", "weight": 1}],
		"treasure_pool": [],
	}
	var fallback_result: Dictionary = _player.roll_fishing_result(fallback_cfg)
	_check("empty treasure pool falls back to fish", str(fallback_result.get("kind", "")) == "fish"
		and str(fallback_result.get("id", "")) == "item.fish_small", str(fallback_result))

	# ⑤ 池内比例：1:3 权重的实际占比约 25% : 75%
	var pool: Array = [{"id": "a", "weight": 1}, {"id": "b", "weight": 3}]
	var count_a: int = 0
	var count_b: int = 0
	for i in 10000:
		var picked: String = _player._roll_fishing_pool(pool)
		if picked == "a":
			count_a += 1
		elif picked == "b":
			count_b += 1
	var ratio: float = float(count_b) / float(maxi(count_a + count_b, 1))
	_check("pool weights respected", absf(ratio - 0.75) < 0.03, "b=%.3f" % ratio)

	# ⑥ 单次等待时间落在配置区间内
	for rid in ids:
		var f: Dictionary = (DataRegistry.get_data("tools", rid) as Dictionary).get("fishing")
		var t_min: float = float(f.get("bite_min", 0.0))
		var t_max: float = float(f.get("bite_max", 0.0))
		var time_bad: bool = false
		for i in 200:
			var t: float = _player.get_fishing_wait_time(f)
			if t < t_min - 0.01 or t > t_max + 0.01:
				time_bad = true
		_check("wait time within rod range " + rid, not time_bad, "%.1f~%.1f" % [t_min, t_max])

	# ⑦ 起竿入包 / 失败磨损：合成配置直接结算
	_player.inv.hotbar[0] = {"id": "tool.fishing_rod.iron", "quantity": 1, "durability": 100}
	_player.inv.hotbar_index = 0
	var fish_before: int = _player.get_item_count("item.fish_small")
	_player._catch_fish({"success_chance": 1.0, "treasure_chance": 0.0,
		"fish_pool": [{"id": "item.fish_small", "weight": 1}]})
	_check("catch adds item", _player.get_item_count("item.fish_small") == fish_before + 1,
		"%d→%d" % [fish_before, _player.get_item_count("item.fish_small")])
	var dura_after: int = int(_player.get_hotbar_selected_item().get("durability", 100))
	_check("catch consumes durability", dura_after < 100, str(dura_after))
	_player._catch_fish({"success_chance": 0.0, "fish_pool": []})
	_check("failed reel wears rod too", int(_player.get_hotbar_selected_item().get("durability", 100)) < dura_after,
		str(_player.get_hotbar_selected_item().get("durability", 100)))
