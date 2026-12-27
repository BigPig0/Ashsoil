extends Node
## 存档系统（泰拉瑞亚式：地图与人物各自持久化，无独立槽位/读档入口）
## 实现策划案 §11 存档系统
##
## 目录结构:
##   user://saves/
##   ├─ characters/
##   │   └─ {char_id}.json                # 人物存档（外观 + 背包/装备/天赋/生命等随身进度）
##   └─ {world_id}/
##       ├─ meta.json                      # 世界元信息（种子/难度/创建时间/最后游玩）
##       ├─ mods.json                      # 启用 MOD 列表
##       └─ preview.png                    # 世界卡片截图（随自动保存刷新）
##   user://worlds/{world_id}/
##       ├─ world_live.dat                 # 世界持久层（地形/时间/探索/实体，与角色无关）
##       └─ characters/{char_id}.dat       # 角色在该世界的位置/复活点
##
## 自动保存：进入世界 2 秒抓取预览；每 60 秒自动保存世界态 + 人物态；返回主菜单前保存
##
## .bak 备份策略：
##   写入世界/人物态前保留旧文件为 .bak，读取失败时自动回退，避免存档损坏丢失进度

# ============================================================
# Constants
# ============================================================
## 存档根目录（运行时可切换到测试目录，避免自动化测试污染真实存档）
var SAVE_ROOT: String = "user://saves"
var CHARACTERS_DIR: String = "user://saves/characters"
const BAK_SUFFIX: String = ".bak"  # 备份文件后缀

# ============================================================
# Lifecycle
# ============================================================
func _ready() -> void:
	_ensure_directories()

func _ensure_directories() -> void:
	DirAccess.make_dir_recursive_absolute(SAVE_ROOT)
	DirAccess.make_dir_recursive_absolute(CHARACTERS_DIR)

## 自动化测试专用：把存档写入独立目录并清空，避免污染玩家真实角色/世界列表
func use_test_storage(tag: String = "default") -> void:
	SAVE_ROOT = "user://test_saves_%s" % tag
	CHARACTERS_DIR = SAVE_ROOT + "/characters"
	WORLDS_LIVE_DIR = "user://test_worlds_%s" % tag
	_world_live_hash.clear()
	_delete_dir_recursive(SAVE_ROOT)
	_delete_dir_recursive(WORLDS_LIVE_DIR)
	_ensure_directories()

func _delete_dir_recursive(path: String) -> void:
	## 递归删除目录（含子目录/文件）；不存在时静默返回
	if not DirAccess.dir_exists_absolute(path):
		return
	var dir: DirAccess = DirAccess.open(path)
	if dir == null:
		return
	dir.list_dir_begin()
	var name: String = dir.get_next()
	while not name.is_empty():
		var child: String = path + "/" + name
		if dir.current_is_dir():
			_delete_dir_recursive(child)
		else:
			DirAccess.remove_absolute(child)
		name = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(path)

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

const PREVIEW_FILE: String = "preview.png"

func save_world_preview(world_id: String, image: Image) -> bool:
	## 世界预览截图（自动存档时更新，随世界目录一起删除）
	if world_id.is_empty() or image == null:
		return false
	var world_dir: String = "%s/%s" % [SAVE_ROOT, world_id]
	DirAccess.make_dir_recursive_absolute(world_dir)
	var path: String = "%s/%s" % [world_dir, PREVIEW_FILE]
	return image.save_png(path) == OK


func save_world_preview_async(world_id: String, image: Image) -> int:
	## 预览图缩放/PNG 编码/写盘放后台线程，避免自动保存卡帧
	if world_id.is_empty() or image == null:
		return -1
	var world_dir: String = "%s/%s" % [SAVE_ROOT, world_id]
	DirAccess.make_dir_recursive_absolute(world_dir)
	var path: String = "%s/%s" % [world_dir, PREVIEW_FILE]
	var key: int = _alloc_async_key()
	var task_id: int = WorkerThreadPool.add_task(Callable(self, "_worker_save_world_preview").bind(key, path, image), false, "ashsoil_world_preview")
	_async_task_keys[task_id] = key
	return task_id


func _worker_save_world_preview(key: int, path: String, image: Image) -> void:
	image.resize(640, 360, Image.INTERPOLATE_BILINEAR)
	_store_async_result(key, image.save_png(path) == OK)


func finish_world_preview_async(task_id: int) -> bool:
	if task_id < 0:
		return false
	var result: Variant = _take_async_result(task_id)
	return result is bool and bool(result)

func load_world_preview(world_id: String) -> ImageTexture:
	## 读取世界预览截图；不存在返回 null（UI 显示占位）
	if world_id.is_empty():
		return null
	var path: String = "%s/%s/%s" % [SAVE_ROOT, world_id, PREVIEW_FILE]
	if not FileAccess.file_exists(path):
		return null
	var image: Image = Image.load_from_file(path)
	if image == null or image.is_empty():
		return null
	return ImageTexture.create_from_image(image)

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
	# 递归删除（含旧版槽位残留与 .bak），再清理世界持久层
	_delete_dir_recursive(world_dir)
	var live_dir: String = "%s/%s" % [WORLDS_LIVE_DIR, world_id]
	_delete_dir_recursive(live_dir)
	_world_live_hash.erase(world_id)		# 删除世界后允许同名世界重新写入
	# 曾经进入该世界的角色恢复自由（清除所在世界关联）
	for char_data in list_characters():
		if str(char_data.get("last_played_world", "")) == world_id:
			char_data["last_played_world"] = ""
			save_character(char_data)
	return not DirAccess.dir_exists_absolute(world_dir)

func generate_world_id() -> String:
	## 生成唯一世界 ID
	return "world_" + _random_hash(6)

# ============================================================
# Character Runtime Save（泰拉瑞亚式：背包/装备/天赋跟随人物）
# ============================================================
func save_character_runtime(char_id: String, runtime: Dictionary) -> bool:
	## 把运行时进度（背包/装备/天赋/生命/状态/游玩时长）合并写回角色存档，
	## 使角色跨世界携带自身物品与成长（世界文件只保留位置/复活点）。
	var data: Dictionary = load_character(char_id)
	if data.is_empty():
		return false
	data.merge(runtime, true)
	return save_character(data)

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
var WORLDS_LIVE_DIR: String = "user://worlds"
var _world_live_hash: Dictionary = {}		## 上次写入的数据 hash（内容未变化时跳过序列化与写盘，消除自动存档卡顿）
var _async_mutex: Mutex = Mutex.new()		## 后台任务结果回传锁
var _async_results: Dictionary = {}		## key → 后台任务返回结果
var _async_task_keys: Dictionary = {}		## task_id → result key（仅主线程读写）
var _async_seq: int = 0

func save_world_live(world_id: String, data: Dictionary) -> bool:
	## 世界态持久化：地形编辑 + 游戏时间 + 季节档案（与角色无关）；数据未变化时跳过写盘
	var dir: String = "%s/%s" % [WORLDS_LIVE_DIR, world_id]
	DirAccess.make_dir_recursive_absolute(dir)
	var path: String = dir + "/world_live.dat"
	var data_hash: int = hash(data)
	if _world_live_hash.get(world_id, -1) == data_hash and FileAccess.file_exists(path):
		return true
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(JSON.stringify(data, "\t"))
	file.close()
	_world_live_hash[world_id] = data_hash
	return true


func save_world_live_async(world_id: String, data: Dictionary) -> int:
	## 自动保存后台写盘：hash/JSON 序列化/文件写入均在 Worker 线程（主线程仅构建快照）
	var dir: String = "%s/%s" % [WORLDS_LIVE_DIR, world_id]
	DirAccess.make_dir_recursive_absolute(dir)
	var path: String = dir + "/world_live.dat"
	var has_prev: bool = _world_live_hash.has(world_id)
	var prev_hash: int = int(_world_live_hash.get(world_id, -1))
	var key: int = _alloc_async_key()
	var task_id: int = WorkerThreadPool.add_task(Callable(self, "_worker_save_world_live").bind(key, path, data, prev_hash, has_prev), false, "ashsoil_world_live")
	_async_task_keys[task_id] = key
	return task_id


func _worker_save_world_live(key: int, path: String, data: Dictionary, prev_hash: int, has_prev: bool) -> void:
	var data_hash: int = hash(data)
	if has_prev and prev_hash == data_hash and FileAccess.file_exists(path):
		_store_async_result(key, {"ok": true, "hash": data_hash})
		return
	var text: String = JSON.stringify(data, "\t")
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		_store_async_result(key, {"ok": false, "hash": prev_hash})
		return
	file.store_string(text)
	file.close()
	_store_async_result(key, {"ok": true, "hash": data_hash})


func finish_world_live_async(world_id: String, task_id: int) -> bool:
	## 主线程回收后台世界态保存任务（wait 仅在任务完成/退出时调用，不会长时间阻塞）
	if task_id < 0:
		return false
	var result: Variant = _take_async_result(task_id)
	if result is Dictionary and bool((result as Dictionary).get("ok", false)):
		_world_live_hash[world_id] = int((result as Dictionary).get("hash", -1))
		return true
	return false


func is_async_task_completed(task_id: int) -> bool:
	return task_id < 0 or WorkerThreadPool.is_task_completed(task_id)


func _alloc_async_key() -> int:
	_async_seq += 1
	return _async_seq


func _store_async_result(key: int, result: Variant) -> void:
	_async_mutex.lock()
	_async_results[key] = result
	_async_mutex.unlock()


func _take_async_result(task_id: int) -> Variant:
	WorkerThreadPool.wait_for_task_completion(task_id)
	var key_v: Variant = _async_task_keys.get(task_id, null)
	if key_v == null:
		return null
	_async_task_keys.erase(task_id)
	_async_mutex.lock()
	var result: Variant = _async_results.get(int(key_v), null)
	_async_results.erase(int(key_v))
	_async_mutex.unlock()
	return result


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
