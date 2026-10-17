extends Node2D
class_name World
## 世界根节点 - 管理区块、实体
##
## §11.6 Chunk 流式加载：
##   - 不再启动时全量生成所有 chunk，而是按玩家位置动态加载/卸载
##   - 仅保留玩家周围 VIEW_RADIUS 范围内的 chunk（默认 3×3 = 9 个）
##   - 卸载 chunk 时把 chunk 内的 tile 数据已实时同步到 world_data.tiles（set_tile 双写）
##   - 远处单位的 AI 由 §7.5 性能预算单独处理（见 NPC._process 降频/卸载）
##   - 对外 API（get_tile / set_tile / get_chunk_at）保持不变，调用方无需感知流式

var world_data: Dictionary = {}
var _chunks: Dictionary = {}  # 仅含当前已加载的 chunk：{ Vector2(chunk_x, chunk_y): Chunk }
var _entities: Array[Node] = []

## 物件渲染层（YSort 节点，2.5D 深度排序容器）
## 由 Main 在初始化时创建 ObjectRenderer 后赋值
## SpawnSystem/BuildingSystem 等系统通过此引用把动态节点挂到 YSort 层
var object_layer: Node2D = null

const CHUNK_SIZE: int = 32

## §11.6 流式加载半径（chunk 数）
## 玩家所在 chunk 周围 VIEW_RADIUS 圈内的 chunk 全部加载
## VIEW_RADIUS=1 → 3×3 = 9 chunks = 9216 tiles
## VIEW_RADIUS=2 → 5×5 = 25 chunks = 25600 tiles（更远的视野但更耗内存）
const VIEW_RADIUS: int = 1

## 玩家上次所在 chunk，用于检测何时需要重新流式加载
var _last_player_chunk: Vector2 = Vector2(INF, INF)

# ============================================================
# Public API
# ============================================================
func init_from_data(data: Dictionary) -> void:
	world_data = data
	_normalize_vector2_keys()
	# §11.6 不再全量生成 chunk，改为按玩家位置流式加载
	# 首次加载由 WorldRenderer._process 或 Main 调用 update_streaming 触发
	# 但为了保证 spawn_point 附近立即可用，预加载出生点所在 chunk
	var spawn: Vector2 = world_data.get("spawn_point", Vector2(100, 100))
	update_streaming(spawn * 32.0)

## §11.6 流式加载入口：根据玩家像素坐标加载/卸载 chunk
## 由 WorldRenderer._process 在玩家 tile 变化时调用
## 也可由其他系统主动调用（如传送后强制刷新）
## 注意：参数必须是像素坐标（player.position），不是 tile 坐标
func update_streaming(player_pixel_pos: Vector2) -> void:
	var player_chunk: Vector2 = _pixel_to_chunk_pos(player_pixel_pos)
	if player_chunk == _last_player_chunk:
		return  # 玩家未跨 chunk，无需更新
	_last_player_chunk = player_chunk
	_load_chunks_around(player_chunk)
	_unload_distant_chunks(player_chunk)
	EventBus.emit("chunks_streamed", {"center_chunk": player_chunk})

## 获取当前已加载的所有 chunk（供渲染器遍历，避免读全量 world_data.tiles）
func get_loaded_chunks() -> Array:
	return _chunks.values()

## 获取当前已加载的 chunk 数
func get_loaded_chunk_count() -> int:
	return _chunks.size()

## 修复 Vector2 字典 key 在 JSON 存档中变为字符串的问题
## Godot 4 的 JSON.stringify 对 Dictionary 中 Vector2 key 会调用 String(Vector2)，
## 输出格式为 "(x, y)"（带括号），加载时需还原回 Vector2，否则用 Vector2 查询会失败。
## 同时还原 spawn_point / size 等 Vector2 值字段，以及 objects 字典 value 中的 root 字段。
func _normalize_vector2_keys() -> void:
	for field in ["tiles", "objects"]:
		var dict_val: Variant = world_data.get(field, null)
		if not (dict_val is Dictionary):
			continue
		var dict: Dictionary = dict_val as Dictionary
		if dict.is_empty():
			continue
		var first_key: Variant = dict.keys()[0]
		if first_key is Vector2:
			continue  # 已是 Vector2，无需转换
		var new_dict: Dictionary = {}
		for key in dict.keys():
			var v: Vector2 = _to_vector2(key)
			if v != Vector2(INF, INF):
				new_dict[v] = dict[key]
		world_data[field] = new_dict
	# 还原 objects 字典 value 中的 "root" 字段（多格对象的引用 tile 指向主位置）
	var objects_v: Variant = world_data.get("objects", null)
	if objects_v is Dictionary:
		var objects: Dictionary = objects_v as Dictionary
		for key in objects.keys():
			var obj_var: Variant = objects[key]
			if not (obj_var is Dictionary):
				continue
			var obj: Dictionary = obj_var as Dictionary
			if obj.has("root"):
				var root_v: Vector2 = _to_vector2(obj["root"])
				if root_v != Vector2(INF, INF):
					obj["root"] = root_v
	# 还原 Vector2 值字段（spawn_point / size）
	for field in ["spawn_point", "size"]:
		var val: Variant = world_data.get(field, null)
		if val is Vector2:
			continue  # 已是 Vector2
		var restored: Vector2 = _to_vector2(val)
		if restored != Vector2(INF, INF):
			world_data[field] = restored

## 把存档中的字符串/数组 key 还原为 Vector2
## 支持以下格式：
##   - Vector2 直接返回
##   - 字符串 "(x, y)"（Godot 默认 String(Vector2) 格式，带括号）
##   - 字符串 "x, y"（无括号）
##   - 数组 [x, y]
func _to_vector2(key: Variant) -> Vector2:
	if key is Vector2:
		return key as Vector2
	if key is String:
		var s: String = (key as String).strip_edges()
		# 去除 Godot Vector2 字符串格式的括号 "(x, y)"
		if s.begins_with("(") and s.ends_with(")"):
			s = s.substr(1, s.length() - 2)
		var parts: PackedStringArray = s.split(",")
		if parts.size() >= 2:
			return Vector2(float(parts[0].strip_edges()), float(parts[1].strip_edges()))
	if key is Array and (key as Array).size() >= 2:
		return Vector2(float((key as Array)[0]), float((key as Array)[1]))
	return Vector2(INF, INF)  # 无效 key 标记

## §11.6 把像素坐标转换为 chunk 坐标
func _pixel_to_chunk_pos(pixel_pos: Vector2) -> Vector2:
	var tile_pos: Vector2 = (pixel_pos / 32.0).floor()
	return _tile_to_chunk_pos(tile_pos)

## §11.6 把 tile 坐标转换为 chunk 坐标
## 使用 floori(x / CHUNK_SIZE) 正确处理负数（floori 向下取整）
func _tile_to_chunk_pos(tile_pos: Vector2) -> Vector2:
	var cx: int = floori(tile_pos.x / float(CHUNK_SIZE))
	var cy: int = floori(tile_pos.y / float(CHUNK_SIZE))
	return Vector2(cx, cy)

## §11.6 加载玩家周围 VIEW_RADIUS 圈内的所有 chunk
## chunk 数据从 world_data.tiles 中切片生成
func _load_chunks_around(center_chunk: Vector2) -> void:
	var tiles: Dictionary = world_data.get("tiles", {})
	for dx in range(-VIEW_RADIUS, VIEW_RADIUS + 1):
		for dy in range(-VIEW_RADIUS, VIEW_RADIUS + 1):
			var chunk_pos: Vector2 = Vector2(center_chunk.x + dx, center_chunk.y + dy)
			if _chunks.has(chunk_pos):
				continue  # 已加载
			var chunk_data: Dictionary = _extract_chunk_data(tiles, int(chunk_pos.x), int(chunk_pos.y))
			var chunk: Chunk = Chunk.new()
			chunk.init(chunk_pos, chunk_data)
			_chunks[chunk_pos] = chunk
			EventBus.emit("chunk_loaded", {"chunk_pos": chunk_pos})

## §11.6 卸载距离玩家过远的 chunk
## 卸载范围：chunk 与玩家 chunk 的切比雪夫距离 > VIEW_RADIUS
## 卸载前 chunk 内的 tile 已实时同步到 world_data.tiles（set_tile 双写保证），无需额外保存
func _unload_distant_chunks(center_chunk: Vector2) -> void:
	var to_unload: Array = []
	for chunk_pos in _chunks.keys():
		var dx: int = abs(int(chunk_pos.x) - int(center_chunk.x))
		var dy: int = abs(int(chunk_pos.y) - int(center_chunk.y))
		if dx > VIEW_RADIUS or dy > VIEW_RADIUS:
			to_unload.append(chunk_pos)
	for chunk_pos in to_unload:
		var chunk: Chunk = _chunks[chunk_pos]
		# 同步 chunk 内的 tile 回 world_data.tiles（防止 set_tile 未覆盖的情况）
		# 注：set_tile 已双写，正常情况下 world_data.tiles 已是最新；此同步仅作为兜底
		var world_tiles: Dictionary = world_data.get("tiles", {})
		for tile_pos in chunk.tiles.keys():
			world_tiles[tile_pos] = chunk.tiles[tile_pos]
		world_data["tiles"] = world_tiles
		_chunks.erase(chunk_pos)
		EventBus.emit("chunk_unloaded", {"chunk_pos": chunk_pos})

func _extract_chunk_data(tiles: Dictionary, cx: int, cy: int) -> Dictionary:
	var chunk_tiles := {}
	for x in range(cx * CHUNK_SIZE, (cx + 1) * CHUNK_SIZE):
		for y in range(cy * CHUNK_SIZE, (cy + 1) * CHUNK_SIZE):
			var pos := Vector2(x, y)
			if tiles.has(pos):
				chunk_tiles[pos] = tiles[pos]
	return chunk_tiles

func get_chunk_at(world_pos: Vector2) -> Chunk:
	## §11.6 world_pos 是 tile 坐标（与 set_tile/get_tile 的 API 一致）
	var chunk_pos: Vector2 = _tile_to_chunk_pos(world_pos)
	return _chunks.get(chunk_pos, null)

## §11.6 兼容旧 API：返回玩家附近所有 chunk 内的 tile（供旧代码遍历）
## 注意：调用方应优先使用 get_loaded_chunks() 遍历，避免此方法在大地图上重复创建字典
func get_tile(world_pos: Vector2) -> Dictionary:
	var chunk: Chunk = get_chunk_at(world_pos)
	if chunk:
		return chunk.get_tile(world_pos)
	# §11.6 chunk 未加载时回退到 world_data.tiles（保证逻辑正确性，但性能差）
	var tiles: Dictionary = world_data.get("tiles", {})
	return tiles.get(world_pos, {})

func set_tile(world_pos: Vector2, tile_data: Dictionary) -> void:
	var chunk: Chunk = get_chunk_at(world_pos)
	if chunk:
		chunk.set_tile(world_pos, tile_data)
	# 同时更新 world_data 中的 tiles（供存档和未加载 chunk 的回退查询）
	var tiles: Dictionary = world_data.get("tiles", {})
	if tile_data.is_empty():
		tiles.erase(world_pos)
	else:
		tiles[world_pos] = tile_data
	world_data["tiles"] = tiles
	# 通知渲染器立即刷新
	EventBus.emit("tile_changed", {"position": world_pos, "data": tile_data})

func remove_tile(world_pos: Vector2) -> void:
	set_tile(world_pos, {})

func register_entity(entity: Node) -> void:
	_entities.append(entity)
	add_child(entity)

func unregister_entity(entity: Node) -> void:
	_entities.erase(entity)

func get_entities_in_range(center: Vector2, radius: float) -> Array:
	var result: Array = []
	for entity in _entities:
		if is_instance_valid(entity) and entity.position.distance_to(center) <= radius:
			result.append(entity)
	return result

func get_world_size() -> Vector2:
	return world_data.get("size", Vector2(500, 500))

func get_spawn_point() -> Vector2:
	return world_data.get("spawn_point", Vector2(250, 250))

## §11.6 强制重新加载所有流式 chunk（用于传送/跳转后刷新）
func force_reload_streaming(player_world_pos: Vector2) -> void:
	_last_player_chunk = Vector2(INF, INF)
	update_streaming(player_world_pos)

# ============================================================
# Save Snapshot (供 GameManager.save_game 调用)
# ============================================================
func get_world_data_snapshot() -> Dictionary:
	## 收集世界运行时数据用于存档
	## 只保留加载时实际需要的字段：
	##   - tiles: 地形数据（Vector2 key，JSON 序列化为 "(x, y)" 字符串，加载时由 _normalize_vector2_keys 还原）
	##   - objects: 地表物件（含多格对象 root 引用）
	##   - spawn_point / size: Vector2 值字段（同样需要还原）
	##   - seed / death_rule / day_duration / night_duration / cycle_duration_seconds / sunrise_time / sunset_time / transition_duration
	## 不保存：biomes / resources（仅生成时使用，加载时不需要，可大幅减小存档体积）
	var snapshot: Dictionary = {}
	var fields_to_save: Array = [
		"tiles", "objects",
		"spawn_point", "size", "seed",
		"death_rule",
		"day_duration", "night_duration",
		"cycle_duration_seconds", "sunrise_time", "sunset_time", "transition_duration"
	]
	for field in fields_to_save:
		if world_data.has(field):
			snapshot[field] = world_data[field]
	return snapshot