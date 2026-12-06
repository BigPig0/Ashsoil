extends Node
## 存档系统
## 实现策划案 §11 存档系统
##
## 目录结构（多槽位版本，§11.2/§11.3）:
##   user://saves/
##   ├─ characters/
##   │   └─ {char_id}.json                # 角色存档（含外观）
##   └─ {world_id}/
##       ├─ meta.json                      # 世界元信息（种子/难度/创建时间）
##       ├─ mods.json                      # 启用 MOD 列表
##       ├─ slot_0/                        # 自动存档槽（每游戏日黎明覆盖）
##       │   ├─ player.dat                 # 玩家数据
##       │   ├─ player.dat.bak             # 上次保存的备份（§11.2 .bak 备份策略）
##       │   ├─ world.dat                  # 世界运行时数据
##       │   ├─ world.dat.bak               # 上次保存的备份
##       │   ├─ slot_meta.json            # 槽位元信息（save_time/game_day/play_time）
##       │   └─ slot_meta.json.bak          # 上次保存的备份
##       ├─ slot_1/ ~ slot_5/              # 手动存档槽 ×5
##       │   └─ (同 slot_0 结构)
##       └─ slot_0.bak/                    # （旧目录备份，新版本改用文件级 .bak）
##
## .bak 备份策略（§11.2）：
##   每次写入新文件前，把旧文件重命名为 .bak（覆盖旧 .bak）
##   读取时主文件解析失败 → 自动回退到 .bak，避免存档损坏丢失进度
##
## 旧存档兼容（world_dir/player.dat 直接放在根目录）：
##   首次访问时自动迁移到 slot_0/ 子目录

# ============================================================
# Constants
# ============================================================
const SAVE_ROOT: String = "user://saves"
const CHARACTERS_DIR: String = "user://saves/characters"
const MAX_SLOTS: int = 6            # slot 0=自动，slot 1~5=手动
const AUTO_SLOT: int = 0           # 自动存档槽位
const MANUAL_SLOT_START: int = 1   # 手动存档起始槽位
const MANUAL_SLOT_END: int = 5     # 手动存档结束槽位
const BAK_SUFFIX: String = ".bak"  # 备份文件后缀

# ============================================================
# Lifecycle
# ============================================================
func _ready() -> void:
	_ensure_directories()

func _ensure_directories() -> void:
	DirAccess.make_dir_recursive_absolute(SAVE_ROOT)
	DirAccess.make_dir_recursive_absolute(CHARACTERS_DIR)

# ============================================================
# Character Save/Load
# ============================================================
func save_character(char_data: Dictionary) -> bool:
	## 保存角色到 user://saves/characters/{char_id}.json
	var char_id: String = char_data.get("char_id", "")
	if char_id.is_empty():
		push_error("SaveSystem: char_id 为空，无法保存角色")
		return false
	var path: String = "%s/%s.json" % [CHARACTERS_DIR, char_id]
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		push_error("SaveSystem: 无法写入 %s, 错误: %s" % [path, FileAccess.get_open_error()])
		return false
	file.store_string(JSON.stringify(char_data, "\t"))
	file.close()
	return true

func load_character(char_id: String) -> Dictionary:
	## 读取角色；不存在返回空字典
	var path: String = "%s/%s.json" % [CHARACTERS_DIR, char_id]
	if not FileAccess.file_exists(path):
		return {}
	return _read_json(path)

func list_characters() -> Array[Dictionary]:
	## 列出所有已保存角色（元数据，含 char_id / name / created_at / last_played_world / play_time）
	var result: Array[Dictionary] = []
	var dir: DirAccess = DirAccess.open(CHARACTERS_DIR)
	if dir == null:
		return result
	dir.list_dir_begin()
	var file_name: String = dir.get_next()
	while not file_name.is_empty():
		if file_name.ends_with(".json"):
			var path: String = "%s/%s" % [CHARACTERS_DIR, file_name]
			var data: Dictionary = _read_json(path)
			if not data.is_empty():
				result.append(data)
		file_name = dir.get_next()
	# 按创建时间排序
	result.sort_custom(func(a, b): return int(a.get("created_at", 0)) > int(b.get("created_at", 0)))
	return result

func delete_character(char_id: String) -> bool:
	var path: String = "%s/%s.json" % [CHARACTERS_DIR, char_id]
	if not FileAccess.file_exists(path):
		return false
	var err: int = DirAccess.remove_absolute(path)
	return err == OK

func generate_char_id() -> String:
	## 生成唯一角色 ID
	return "char_" + _random_hash(6)

# ============================================================
# World Save/Load
# ============================================================
func save_world_meta(world_id: String, meta: Dictionary) -> bool:
	var world_dir: String = "%s/%s" % [SAVE_ROOT, world_id]
	DirAccess.make_dir_recursive_absolute(world_dir)
	var path: String = "%s/meta.json" % world_dir
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		push_error("SaveSystem: 无法写入 %s" % path)
		return false
	file.store_string(JSON.stringify(meta, "\t"))
	file.close()
	return true

func load_world_meta(world_id: String) -> Dictionary:
	var path: String = "%s/%s/meta.json" % [SAVE_ROOT, world_id]
	if not FileAccess.file_exists(path):
		return {}
	return _read_json(path)

func save_world_mods(world_id: String, mods: Array) -> bool:
	var world_dir: String = "%s/%s" % [SAVE_ROOT, world_id]
	DirAccess.make_dir_recursive_absolute(world_dir)
	var path: String = "%s/%s/mods.json" % [SAVE_ROOT, world_id]
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(JSON.stringify({"mods": mods}, "\t"))
	file.close()
	return true

func load_world_mods(world_id: String) -> Array:
	var path: String = "%s/%s/mods.json" % [SAVE_ROOT, world_id]
	if not FileAccess.file_exists(path):
		return []
	var data: Dictionary = _read_json(path)
	return data.get("mods", [])

func list_worlds() -> Array[Dictionary]:
	## 列出所有已保存世界（元数据）
	var result: Array[Dictionary] = []
	var dir: DirAccess = DirAccess.open(SAVE_ROOT)
	if dir == null:
		return result
	dir.list_dir_begin()
	var dir_name: String = dir.get_next()
	while not dir_name.is_empty():
		if dir.current_is_dir() and dir_name != "characters":
			var meta: Dictionary = load_world_meta(dir_name)
			if not meta.is_empty():
				meta["world_id"] = dir_name
				result.append(meta)
		dir_name = dir.get_next()
	# 按最后游玩时间倒序
	result.sort_custom(func(a, b): return int(a.get("last_played_at", 0)) > int(b.get("last_played_at", 0)))
	return result

func delete_world(world_id: String) -> bool:
	var world_dir: String = "%s/%s" % [SAVE_ROOT, world_id]
	if not DirAccess.dir_exists_absolute(world_dir):
		return false
	# 递归删除
	var err: int = DirAccess.remove_absolute(world_dir)
	if err != OK:
		# 尝试逐个删除文件
		var dir: DirAccess = DirAccess.open(world_dir)
		if dir:
			dir.list_dir_begin()
			var f: String = dir.get_next()
			while not f.is_empty():
				if not dir.current_is_dir():
					dir.remove(f)
				f = dir.get_next()
			DirAccess.remove_absolute(world_dir)
	return true

func generate_world_id() -> String:
	## 生成唯一世界 ID
	return "world_" + _random_hash(6)

# ============================================================
# Player Data Save/Load (per world, slot-aware)
# ============================================================
## 旧 API（向后兼容）：等价于 slot 0（自动存档槽）
func save_player_data(world_id: String, player_data: Dictionary) -> bool:
	return save_player_data_slot(world_id, AUTO_SLOT, player_data)

func load_player_data(world_id: String) -> Dictionary:
	return load_player_data_slot(world_id, AUTO_SLOT)

# ============================================================
# World State Save/Load (运行时世界数据：tiles / objects / spawn_point 等)
# ============================================================
## 旧 API（向后兼容）：等价于 slot 0
func save_world_state(world_id: String, world_data: Dictionary) -> bool:
	return save_world_state_slot(world_id, AUTO_SLOT, world_data)

func load_world_state(world_id: String) -> Dictionary:
	return load_world_state_slot(world_id, AUTO_SLOT)

func has_world_save(world_id: String) -> bool:
	return has_save_slot(world_id, AUTO_SLOT)

# ============================================================
# Multi-Slot Save API (§11.2/§11.3)
# ============================================================
## 槽位目录路径：user://saves/{world_id}/slot_{n}/
func get_slot_dir(world_id: String, slot: int) -> String:
	return "%s/%s/slot_%d" % [SAVE_ROOT, world_id, slot]

## 槽位元信息路径
func _get_slot_meta_path(world_id: String, slot: int) -> String:
	return "%s/slot_meta.json" % get_slot_dir(world_id, slot)

## 玩家数据路径
func _get_slot_player_path(world_id: String, slot: int) -> String:
	return "%s/player.dat" % get_slot_dir(world_id, slot)

## 世界数据路径
func _get_slot_world_path(world_id: String, slot: int) -> String:
	return "%s/world.dat" % get_slot_dir(world_id, slot)

func save_player_data_slot(world_id: String, slot: int, player_data: Dictionary) -> bool:
	var slot_dir: String = get_slot_dir(world_id, slot)
	DirAccess.make_dir_recursive_absolute(slot_dir)
	var path: String = _get_slot_player_path(world_id, slot)
	_backup_before_write(path)  # §11.2 .bak 备份
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		push_error("SaveSystem: 无法写入 %s" % path)
		return false
	file.store_string(JSON.stringify(player_data, "\t"))
	file.close()
	return true

func load_player_data_slot(world_id: String, slot: int) -> Dictionary:
	# 兼容旧存档：slot 0 若新路径不存在但旧路径（world_dir/player.dat）存在，读取旧路径
	var new_path: String = _get_slot_player_path(world_id, slot)
	if FileAccess.file_exists(new_path):
		return _read_json_with_bak_fallback(new_path)
	if slot == AUTO_SLOT:
		var legacy_path: String = "%s/%s/player.dat" % [SAVE_ROOT, world_id]
		if FileAccess.file_exists(legacy_path):
			return _read_json_with_bak_fallback(legacy_path)
	return {}

func save_world_state_slot(world_id: String, slot: int, world_data: Dictionary) -> bool:
	var slot_dir: String = get_slot_dir(world_id, slot)
	DirAccess.make_dir_recursive_absolute(slot_dir)
	var path: String = _get_slot_world_path(world_id, slot)
	_backup_before_write(path)  # §11.2 .bak 备份
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		push_error("SaveSystem: 无法写入 %s" % path)
		return false
	file.store_string(JSON.stringify(world_data, "\t"))
	file.close()
	return true

func load_world_state_slot(world_id: String, slot: int) -> Dictionary:
	var new_path: String = _get_slot_world_path(world_id, slot)
	if FileAccess.file_exists(new_path):
		return _read_json_with_bak_fallback(new_path)
	# 兼容旧存档
	if slot == AUTO_SLOT:
		var legacy_path: String = "%s/%s/world.dat" % [SAVE_ROOT, world_id]
		if FileAccess.file_exists(legacy_path):
			return _read_json_with_bak_fallback(legacy_path)
	return {}

func has_save_slot(world_id: String, slot: int) -> bool:
	# 新路径存在
	if FileAccess.file_exists(_get_slot_player_path(world_id, slot)) and \
	   FileAccess.file_exists(_get_slot_world_path(world_id, slot)):
		return true
	# 旧路径兼容（仅 slot 0）
	if slot == AUTO_SLOT:
		var world_dir: String = "%s/%s" % [SAVE_ROOT, world_id]
		return FileAccess.file_exists("%s/player.dat" % world_dir) and \
			   FileAccess.file_exists("%s/world.dat" % world_dir)
	return false

## 保存槽位元信息（save_time / game_day / play_time / is_auto）
func save_slot_meta(world_id: String, slot: int, meta: Dictionary) -> bool:
	var slot_dir: String = get_slot_dir(world_id, slot)
	DirAccess.make_dir_recursive_absolute(slot_dir)
	var path: String = _get_slot_meta_path(world_id, slot)
	_backup_before_write(path)  # §11.2 .bak 备份
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	var data: Dictionary = meta.duplicate(true)
	data["slot"] = slot
	data["is_auto"] = (slot == AUTO_SLOT)
	file.store_string(JSON.stringify(data, "\t"))
	file.close()
	return true

func load_slot_meta(world_id: String, slot: int) -> Dictionary:
	var path: String = _get_slot_meta_path(world_id, slot)
	if not FileAccess.file_exists(path):
		# 旧存档无 slot_meta，返回最小元信息（从 world_meta 推断由调用方处理）
		if has_save_slot(world_id, slot):
			return {"slot": slot, "is_auto": (slot == AUTO_SLOT), "save_time": 0, "game_day": 1, "play_time": 0.0}
		return {}
	return _read_json_with_bak_fallback(path)

## 列出指定世界的所有已占用槽位（含元信息）
## 返回 [{ slot, is_auto, save_time, game_day, play_time, world_id, world_meta }]
func list_save_slots(world_id: String) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var world_meta: Dictionary = load_world_meta(world_id)
	for slot in range(MAX_SLOTS):
		if not has_save_slot(world_id, slot):
			continue
		var meta: Dictionary = load_slot_meta(world_id, slot)
		# 旧存档无 save_time，用 player.dat 的修改时间回退
		var save_time: int = int(meta.get("save_time", 0))
		if save_time == 0:
			var ts: int = FileAccess.get_modified_time(_get_slot_player_path(world_id, slot))
			if ts == 0 and slot == AUTO_SLOT:
				ts = FileAccess.get_modified_time("%s/%s/player.dat" % [SAVE_ROOT, world_id])
			meta["save_time"] = ts
		meta["world_id"] = world_id
		meta["world_meta"] = world_meta
		result.append(meta)
	# 按 save_time 倒序（最新在前）
	result.sort_custom(func(a, b): return int(a.get("save_time", 0)) > int(b.get("save_time", 0)))
	return result

## 列出所有世界的所有槽位（用于主菜单"加载存档"）
func list_all_save_slots() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var worlds: Array[Dictionary] = list_worlds()
	for world_meta in worlds:
		var world_id: String = String(world_meta.get("world_id", ""))
		if world_id.is_empty():
			continue
		var slots: Array[Dictionary] = list_save_slots(world_id)
		for slot_meta in slots:
			result.append(slot_meta)
	return result

## 删除指定槽位存档（不删除 world_meta / mods.json）
func delete_save_slot(world_id: String, slot: int) -> bool:
	var slot_dir: String = get_slot_dir(world_id, slot)
	if not DirAccess.dir_exists_absolute(slot_dir):
		# 旧路径兼容：slot 0 旧结构删除 player.dat + world.dat
		if slot == AUTO_SLOT:
			var world_dir: String = "%s/%s" % [SAVE_ROOT, world_id]
			DirAccess.remove_absolute("%s/player.dat" % world_dir)
			DirAccess.remove_absolute("%s/world.dat" % world_dir)
			return true
		return false
	var err: int = DirAccess.remove_absolute(slot_dir)
	if err != OK:
		# 逐个删除文件
		var dir: DirAccess = DirAccess.open(slot_dir)
		if dir:
			dir.list_dir_begin()
			var f: String = dir.get_next()
			while not f.is_empty():
				if not dir.current_is_dir():
					dir.remove(f)
				f = dir.get_next()
			DirAccess.remove_absolute(slot_dir)
	return true

## 获取指定世界最近修改的槽位号（-1 表示无存档）
func get_latest_slot(world_id: String) -> int:
	var slots: Array[Dictionary] = list_save_slots(world_id)
	if slots.is_empty():
		return -1
	return int(slots[0].get("slot", -1))

# ============================================================
# Utilities
# ============================================================
func _read_json(path: String) -> Dictionary:
	var file: FileAccess = FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}
	var text: String = file.get_as_text()
	file.close()
	if text.is_empty():
		return {}
	var parsed: Variant = JSON.parse_string(text)
	if not parsed is Dictionary:
		return {}
	return parsed

## §11.2 .bak 备份策略：写入前把旧文件重命名为 .bak（覆盖旧 .bak）
## path 是主文件路径，自动备份为 path + ".bak"
# ============================================================
# 世界持久层（V4.0 泰拉瑞亚式：世界态与角色态分离，跨会话保持修改）
# ============================================================
const WORLDS_LIVE_DIR: String = "user://worlds"

func save_world_live(world_id: String, data: Dictionary) -> bool:
	## 世界态持久化：地形编辑 + 游戏时间 + 季节档案（与角色无关）
	var dir: String = "%s/%s" % [WORLDS_LIVE_DIR, world_id]
	DirAccess.make_dir_recursive_absolute(dir)
	var path: String = dir + "/world_live.dat"
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(JSON.stringify(data, "\t"))
	file.close()
	return true


func load_world_live(world_id: String) -> Dictionary:
	var path: String = "%s/%s/world_live.dat" % [WORLDS_LIVE_DIR, world_id]
	if not FileAccess.file_exists(path):
		return {}
	var file: FileAccess = FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}
	var parsed = JSON.parse_string(file.get_as_text())
	file.close()
	return parsed if parsed is Dictionary else {}


func save_world_character(world_id: String, char_id: String, data: Dictionary) -> bool:
	## 角色在世界中的状态（按 世界×角色 键，换角色进入各自恢复）
	var dir: String = "%s/%s/characters" % [WORLDS_LIVE_DIR, world_id]
	DirAccess.make_dir_recursive_absolute(dir)
	var path: String = dir + "/%s.dat" % char_id
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(JSON.stringify(data, "\t"))
	file.close()
	return true


func load_world_character(world_id: String, char_id: String) -> Dictionary:
	var path: String = "%s/%s/characters/%s.dat" % [WORLDS_LIVE_DIR, world_id, char_id]
	if not FileAccess.file_exists(path):
		return {}
	var file: FileAccess = FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}
	var parsed = JSON.parse_string(file.get_as_text())
	file.close()
	return parsed if parsed is Dictionary else {}


func _backup_before_write(path: String) -> void:
	if not FileAccess.file_exists(path):
		return  # 无旧文件，无需备份
	var bak_path: String = path + BAK_SUFFIX
	# 删除旧 .bak（若存在）
	if FileAccess.file_exists(bak_path):
		DirAccess.remove_absolute(bak_path)
	# 重命名旧主文件为 .bak
	var err: int = DirAccess.rename_absolute(path, bak_path)
	if err != OK:
		push_warning("SaveSystem: 备份失败 %s → %s (err=%d)" % [path, bak_path, err])

## §11.2 .bak 回退策略：读取主文件解析失败 → 自动回退到 .bak
## 返回首个成功解析的文件内容；两个都失败返回空 Dictionary
func _read_json_with_bak_fallback(path: String) -> Dictionary:
	# 先尝试主文件
	var data: Dictionary = _read_json(path)
	if not data.is_empty():
		return data
	# 主文件解析失败 → 回退到 .bak
	var bak_path: String = path + BAK_SUFFIX
	if FileAccess.file_exists(bak_path):
		push_warning("SaveSystem: 主存档损坏，回退到备份 %s" % bak_path)
		var bak_data: Dictionary = _read_json(bak_path)
		if not bak_data.is_empty():
			# 自动恢复：把 .bak 复制回主文件，下次直接读主文件
			_restore_from_bak(path, bak_path)
			return bak_data
	# 都失败，返回空
	return {}

## 把 .bak 复制回主文件（自动恢复），保留 .bak 不动
func _restore_from_bak(path: String, bak_path: String) -> void:
	var src: FileAccess = FileAccess.open(bak_path, FileAccess.READ)
	if src == null:
		return
	var text: String = src.get_as_text()
	src.close()
	var dst: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if dst == null:
		return
	dst.store_string(text)
	dst.close()

func _random_hash(length: int) -> String:
	const CHARS: String = "abcdefghijklmnopqrstuvwxyz0123456789"
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.randomize()
	var result: String = ""
	for i in range(length):
		result += CHARS[rng.randi() % CHARS.length()]
	return result

# ============================================================
# MOD Consistency Check (§8.4.1)
# ============================================================
func check_mods_consistency(world_id: String, current_mods: Array) -> Dictionary:
	## 检查存档 mods.json 与当前启用 MOD 列表是否一致
	## 返回 { "consistent": bool, "missing": [], "extra": [] }
	var saved_mods: Array = load_world_mods(world_id)
	var saved_set: Dictionary = {}
	for m in saved_mods:
		saved_set[m] = true
	var current_set: Dictionary = {}
	for m in current_mods:
		current_set[m] = true
	var missing: Array = []  # 存档有但当前没启用
	var extra: Array = []    # 当前启用但存档没有
	for m in saved_mods:
		if not current_set.has(m):
			missing.append(m)
	for m in current_mods:
		if not saved_set.has(m):
			extra.append(m)
	return {
		"consistent": missing.is_empty() and extra.is_empty(),
		"missing": missing,
		"extra": extra
	}
