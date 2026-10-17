extends Node2D
class_name ObjectRenderer
## 物件渲染器（2.5D Y-sort 风格）
## 把每个物件作为独立 Sprite2D 节点挂到本节点下，开启 y_sort_enabled
## Player/NPC/建筑也挂到这里，统一参与 Y 排序（越靠下越在前）
##
## 设计要点：
##   - 物件 atlas region 覆盖整个物件（w×h sub-tiles），不再逐 sub-tile 绘制
##   - Sprite2D 锚点 = 物件底部中心（root_pos tile 底部），y_sort 按根部 Y 排序
##   - root_pos 是多格物件的左下角 tile（与世界数据约定一致）
##   - 视野外物件不创建节点，玩家移动时按需增删（节点池）

const TILE_SIZE: int = 32
const VIEW_RANGE: int = 28
const ATLAS_TILE: int = 16  # 与 AssetsPaths.OBJECT_ATLAS_TILE 一致

var _object_sprites: Dictionary = {}  # { Vector2: Sprite2D }
var _world: World
var _player: Player
var _last_tile: Vector2 = Vector2(-999, -999)
## §11.6 缓存上次所在 chunk，仅跨 chunk 时触发 _refresh_visible
## objects 在 chunk 内不会变化（除非玩家采集/砍伐触发 _on_object_changed）
var _last_chunk: Vector2 = Vector2(INF, INF)
var _object_atlas: Texture2D

func _ready() -> void:
	y_sort_enabled = true  # 开启 Y 排序
	_world = get_parent() as World
	# Player 可能尚未 reparent 到本节点，延迟获取
	call_deferred("_init_player")
	_object_atlas = AssetsPaths.load_texture(AssetsPaths.OBJECT_ATLAS)
	EventBus.subscribe("object_changed", _on_object_changed)
	EventBus.subscribe("tile_changed", _on_tile_changed)
	# §11.6 监听 chunk 流式加载：chunk 加载/卸载后立即刷新物件 sprite
	EventBus.subscribe("chunks_streamed", _on_chunks_streamed)

func _on_chunks_streamed(_data: Variant) -> void:
	## chunk 流式加载/卸载后刷新可见物件
	_refresh_visible()

func _init_player() -> void:
	## 通过 group 查找 Player（reparent 后路径会变，group 查找更健壮）
	_world = get_parent() as World
	var tree: SceneTree = get_tree()
	if tree:
		_player = tree.get_first_node_in_group("player") as Player

func _on_object_changed(_data: Variant) -> void:
	## 物件变化时全量刷新（采集/砍伐/删除等）
	_refresh_all()

func _on_tile_changed(_data: Variant) -> void:
	## tile 变化可能影响物件显示（如采集后 dirt 变 grass），全量刷新
	_refresh_all()

func _process(_delta: float) -> void:
	if not _world or _world.world_data.is_empty():
		return
	if not _player or not is_instance_valid(_player):
		_init_player()
		return
	# §11.6 仅跨 chunk 时触发 _refresh_visible，不在跨 tile 时触发
	# objects 在 chunk 内不会变化（除非玩家采集/砍伐触发 _on_object_changed 全量刷新）
	# 这样可以把 9216 次遍历的频率从 ~5-10/秒 降到 ~0-1/秒
	var tile_pos: Vector2 = (_player.position / TILE_SIZE).floor()
	var chunk_cx: int = floori(tile_pos.x / float(World.CHUNK_SIZE))
	var chunk_cy: int = floori(tile_pos.y / float(World.CHUNK_SIZE))
	var current_chunk: Vector2 = Vector2(chunk_cx, chunk_cy)
	if current_chunk != _last_chunk:
		_last_chunk = current_chunk
		_last_tile = tile_pos
		_refresh_visible()

func _refresh_all() -> void:
	## 清空所有 sprite，重新创建视野内的（物件变化时调用）
	for sprite in _object_sprites.values():
		if is_instance_valid(sprite):
			sprite.queue_free()
	_object_sprites.clear()
	# 反注册所有 AABBPhysics 静态固体
	var physics: AABBPhysics = _get_physics()
	if physics:
		physics._static_solids.clear()
	_refresh_visible()

func _refresh_visible() -> void:
	## §11.6 增量刷新视野内物件
	## 只遍历已加载的 chunk（9 个），不再访问全量 world_data.objects
	## 创建缺失的，移除已卸载 chunk 的或被删除的 sprite
	if not _world or _world.world_data.is_empty():
		return
	if _object_atlas == null:
		return
	# 收集当前已加载 chunk 内的所有物件
	# 注意：objects 是平铺字典（key 为 tile_pos），不在 chunk.tiles 内
	# 通过遍历 chunk 范围内的 tile_pos 查询 world_data.objects
	var objects: Dictionary = _world.world_data.get("objects", {})
	var visible_objects: Dictionary = {}  # { Vector2: Dictionary } 仅含当前视野内的物件
	for chunk in _world.get_loaded_chunks():
		var chunk_obj: Chunk = chunk as Chunk
		if chunk_obj == null:
			continue
		# chunk 范围：[chunk_x*32, (chunk_x+1)*32) × [chunk_y*32, (chunk_y+1)*32)
		var cx_base: int = int(chunk_obj.chunk_position.x) * World.CHUNK_SIZE
		var cy_base: int = int(chunk_obj.chunk_position.y) * World.CHUNK_SIZE
		for x in range(cx_base, cx_base + World.CHUNK_SIZE):
			for y in range(cy_base, cy_base + World.CHUNK_SIZE):
				var pos: Vector2 = Vector2(x, y)
				if objects.has(pos):
					visible_objects[pos] = objects[pos]

	# 创建视野内缺失的物件 sprite
	for tile_pos in visible_objects.keys():
		var obj_data: Dictionary = visible_objects[tile_pos]
		# 跳过多格物件的引用 tile（只渲染主位置）
		if obj_data.has("root"):
			continue
		if _object_sprites.has(tile_pos):
			continue  # 已存在
		_create_object_sprite(tile_pos, obj_data)

	# 移除：已不在加载 chunk 范围内的 sprite，或物件已被删除的
	var to_remove: Array = []
	for pos in _object_sprites:
		if not visible_objects.has(pos):
			to_remove.append(pos)
			continue
	for pos in to_remove:
		var sprite = _object_sprites[pos]
		if is_instance_valid(sprite):
			sprite.queue_free()
		# 反注册 AABBPhysics 静态固体
		var physics: AABBPhysics = _get_physics()
		if physics:
			physics.unregister_static_solid(pos)
		_object_sprites.erase(pos)

func _create_object_sprite(root_pos: Vector2, obj_data: Dictionary) -> void:
	## 为单个物件创建 Sprite2D 节点
	## root_pos = 多格物件的左下角 tile（主位置）
	## atlas region 覆盖整个物件区域（w×h sub-tiles）
	## sprite position = 物件底部中心像素坐标，offset 让纹理左下角对齐到 position
	var obj_type: String = String(obj_data.get("type", ""))
	if obj_type == "":
		return

	# 兼容旧 type 别名
	var atlas_pos_val: Variant = AssetsPaths.OBJECT_ATLAS_POS.get(obj_type, null)
	if atlas_pos_val == null:
		match obj_type:
			"fruit_tree":
				atlas_pos_val = AssetsPaths.OBJECT_ATLAS_POS.get("apple_tree_fruit", null)
				if atlas_pos_val != null:
					obj_type = "apple_tree_fruit"
			"stone":
				atlas_pos_val = AssetsPaths.OBJECT_ATLAS_POS.get("stone_large", null)
				if atlas_pos_val != null:
					obj_type = "stone_large"
			_:
				return  # 未知类型不渲染（ore_* 等矿石暂不渲染）

	var col: int = int((atlas_pos_val as Vector2i).x)
	var row: int = int((atlas_pos_val as Vector2i).y)
	var size_val: Variant = AssetsPaths.OBJECT_ATLAS_SIZE.get(obj_type, null)
	var w: int = 1
	var h: int = 1
	if size_val != null:
		w = int((size_val as Vector2i).x)
		h = int((size_val as Vector2i).y)

	# AtlasTexture: region 覆盖整个物件
	var atlas_tex := AtlasTexture.new()
	atlas_tex.atlas = _object_atlas
	atlas_tex.region = Rect2(
		float(col * ATLAS_TILE),
		float(row * ATLAS_TILE),
		float(w * ATLAS_TILE),
		float(h * ATLAS_TILE)
	)

	var sprite := Sprite2D.new()
	sprite.texture = atlas_tex
	# scale: atlas tile 16px → 显示 32px
	var scale_factor: float = float(TILE_SIZE) / float(ATLAS_TILE)
	sprite.scale = Vector2(scale_factor, scale_factor)
	# position = 物件底部中心（root_pos 是左下角 tile，物件向左上延伸）
	# 底部中心 x = (root_pos.x - (w-1)/2 + 0.5) * TILE_SIZE
	# 底部 y = (root_pos.y + 1) * TILE_SIZE（root_pos tile 底部边缘）
	var bottom_x: float = (root_pos.x - float(w - 1) / 2.0 + 0.5) * TILE_SIZE
	var bottom_y: float = (root_pos.y + 1) * TILE_SIZE
	sprite.position = Vector2(bottom_x, bottom_y)
	sprite.centered = false
	# offset 让纹理左下角对齐到 position（offset 是源像素，会被 scale 放大）
	# 纹理左上角默认在 position，要让左下角在 position：左上角 = position + (-w*ATLAS/2, -h*ATLAS)
	sprite.offset = Vector2(-w * ATLAS_TILE / 2.0, -h * ATLAS_TILE)

	add_child(sprite)
	_object_sprites[root_pos] = sprite

	# 注册静态固体到 AABBPhysics（让角色碰撞推回）
	# 仅 blocks_movement=true 的对象才注册
	_register_solid_to_physics(root_pos, obj_type, w, h)

func clear_all() -> void:
	## 清空所有物件 sprite（场景切换时调用）
	for sprite in _object_sprites.values():
		if is_instance_valid(sprite):
			sprite.queue_free()
	_object_sprites.clear()
	# 清空 AABBPhysics 中的静态固体
	var physics: AABBPhysics = _get_physics()
	if physics:
		physics._static_solids.clear()

## 获取 AABBPhysics 节点
func _get_physics() -> AABBPhysics:
	var tree: SceneTree = get_tree()
	if tree:
		return tree.get_first_node_in_group("aabb_physics") as AABBPhysics
	return null

## 注册静态固体到 AABBPhysics
## root_pos: 物件左下角 tile（主位置）
## obj_type: 物件类型名（用于查 hitbox 和 blocks_movement）
## sprite_w/sprite_h: 显示尺寸（tile 数，用于计算底部中心）
func _register_solid_to_physics(root_pos: Vector2, obj_type: String, sprite_w: int, sprite_h: int) -> void:
	# 仅 blocks_movement=true 的对象才注册
	if not DataRegistry.is_object_blocking(obj_type):
		return
	var physics: AABBPhysics = _get_physics()
	if physics == null:
		return
	# 查 hitbox 像素尺寸
	var hitbox_px: Vector2 = DataRegistry.get_object_hitbox(obj_type)
	# 计算 hitbox 底部中心的世界像素坐标
	# sprite 底部中心 x = (root_pos.x - (w-1)/2 + 0.5) * TILE_SIZE
	# sprite 底部 y = (root_pos.y + 1) * TILE_SIZE
	# hitbox 与 sprite 底部中心 x 对齐，底部 y 对齐
	var bottom_center_x: float = (root_pos.x - float(sprite_w - 1) / 2.0 + 0.5) * TILE_SIZE
	var bottom_center_y: float = (root_pos.y + 1) * TILE_SIZE
	physics.register_static_solid(root_pos, hitbox_px, Vector2(bottom_center_x, bottom_center_y), obj_type)
