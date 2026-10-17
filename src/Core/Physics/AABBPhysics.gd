extends Node
class_name AABBPhysics
## 像素级 AABB 物理引擎
## 负责角色与 tile / 静态对象的碰撞响应
## 参考 Terraria 做法：分轴推回（先 X 后 Y），每帧扫 AABB 覆盖的 tile

const TILE_SIZE: int = 32

## 静态固体对象列表（按 root_pos 索引）
## _static_solids[root_pos] = { "rect": Rect2 (世界像素坐标), "obj_type": String }
## 由 ObjectRenderer 在创建对象时注册
var _static_solids: Dictionary = {}

func _ready() -> void:
	add_to_group("aabb_physics")

## 注册静态固体（对象/建筑）
## hitbox_px: 像素尺寸 (w, h)
## bottom_center: hitbox 底部中心的世界像素坐标
func register_static_solid(root_pos: Vector2, hitbox_px: Vector2, bottom_center: Vector2, obj_type: String) -> void:
	var rect: Rect2 = Rect2(
		bottom_center.x - hitbox_px.x / 2.0,
		bottom_center.y - hitbox_px.y,
		hitbox_px.x,
		hitbox_px.y
	)
	_static_solids[root_pos] = {
		"rect": rect,
		"obj_type": obj_type
	}

## 反注册
func unregister_static_solid(root_pos: Vector2) -> void:
	_static_solids.erase(root_pos)

## 获取角色 AABB（基于 position + collision_size + collision_offset）
## pivot 在底部中心；collision_offset 是 shape 中心相对 pivot 的偏移
static func get_char_aabb(pos: Vector2, col_size: Vector2, col_offset: Vector2) -> Rect2:
	## 返回角色 AABB（世界像素坐标）
	var center: Vector2 = pos + col_offset
	var half_w: float = col_size.x / 2.0
	var half_h: float = col_size.y / 2.0
	return Rect2(center.x - half_w, center.y - half_h, col_size.x, col_size.y)

## 移动并处理碰撞（分轴推回）
## 返回碰撞后的新位置
## §11.6 修复"角色跳着走"视觉抖动：
## NEAREST 像素过滤 + 浮点位置会导致 sprite 边缘在屏幕像素间抖动
## 把位置 snap 到整数像素，消除子像素抖动
func move_and_collide(
	world: Node,
	pos: Vector2,
	vel: Vector2,
	delta: float,
	col_size: Vector2,
	col_offset: Vector2,
	walkable_terrains: Array
) -> Vector2:
	## 分轴推回：先 X 再 Y
	var new_pos: Vector2 = pos
	## 1. X 轴移动
	var dx: float = vel.x * delta
	if abs(dx) > 0.0:
		new_pos.x = _try_move_axis(world, pos, dx, true, col_size, col_offset, walkable_terrains)
	## 2. Y 轴移动（用 X 推回后的位置作为起点）
	var dy: float = vel.y * delta
	if abs(dy) > 0.0:
		new_pos.y = _try_move_axis(world, new_pos, dy, false, col_size, col_offset, walkable_terrains)
	## §11.6 snap 到整数像素，消除 NEAREST 过滤下的子像素抖动
	return Vector2(float(roundi(new_pos.x)), float(roundi(new_pos.y)))

## 单轴推回
## axis_x=true 处理 X 轴，false 处理 Y 轴
## 返回该轴的新坐标
func _try_move_axis(
	world: Node,
	pos: Vector2,
	delta_v: float,
	axis_x: bool,
	col_size: Vector2,
	col_offset: Vector2,
	walkable_terrains: Array
) -> float:
	## 移动后的目标位置
	var target_pos: Vector2 = pos
	if axis_x:
		target_pos.x = pos.x + delta_v
	else:
		target_pos.y = pos.y + delta_v

	## 1. 检查 tile 碰撞（swept AABB：传入起点 pos 用于计算扫过范围）
	var tile_pushback: float = _check_tile_collision(world, pos, target_pos, axis_x, delta_v, col_size, col_offset, walkable_terrains)
	if tile_pushback != (target_pos.x if axis_x else target_pos.y):
		return tile_pushback

	## 2. 检查静态对象碰撞
	var obj_pushback: float = _check_static_solids_collision(target_pos, axis_x, delta_v, col_size, col_offset)
	if obj_pushback != (target_pos.x if axis_x else target_pos.y):
		return obj_pushback

	## 3. 无碰撞，正常移动
	return target_pos.x if axis_x else target_pos.y

## tile 碰撞检测（swept AABB + 分轴推回）
## 返回推回后的该轴坐标（无碰撞时 = target_pos 的对应轴）
## 关键修复：
##   1. Swept AABB：只检查从 pos 到 target_pos 扫过的新进入 tile 列/行，
##      不重复检查已经在 shape 内的 tile（修复"进入水后反向跳"）
##   2. X 轴只检查 shape 底部 tile 行（地面层）：
##      shape 高度 > tile 高度时上方会进入空白 tile，空白不该阻挡水平移动
##      （修复"水边按方向键反向跳"）
func _check_tile_collision(
	world: Node,
	pos: Vector2,
	target_pos: Vector2,
	axis_x: bool,
	delta_v: float,
	col_size: Vector2,
	col_offset: Vector2,
	walkable_terrains: Array
) -> float:
	var new_aabb: Rect2 = get_char_aabb(target_pos, col_size, col_offset)
	var old_aabb: Rect2 = get_char_aabb(pos, col_size, col_offset)

	var return_val: float = target_pos.x if axis_x else target_pos.y

	# shape 在 target_pos 下的 tile 范围
	var tx_min: int = int(floor(new_aabb.position.x / TILE_SIZE))
	var tx_max: int = int(floor((new_aabb.position.x + new_aabb.size.x - 0.01) / TILE_SIZE))
	var ty_min: int = int(floor(new_aabb.position.y / TILE_SIZE))
	var ty_max: int = int(floor((new_aabb.position.y + new_aabb.size.y - 0.01) / TILE_SIZE))

	if axis_x:
		# X 轴：只检查 shape 底部 tile 行 + 新进入的 tile 列
		# 底部行 = shape 底部所在的 tile（地面层），上方空白 tile 不参与 X 轴碰撞
		var bottom_ty: int = int(floor((new_aabb.position.y + new_aabb.size.y - 0.01) / TILE_SIZE))
		var old_tx_max: int = int(floor((old_aabb.position.x + old_aabb.size.x - 0.01) / TILE_SIZE))
		var old_tx_min: int = int(floor(old_aabb.position.x / TILE_SIZE))
		var check_tx_min: int
		var check_tx_max: int
		if delta_v > 0:
			check_tx_min = old_tx_max + 1
			check_tx_max = tx_max
		else:
			check_tx_min = tx_min
			check_tx_max = old_tx_min - 1
		if check_tx_min > check_tx_max:
			return return_val  # 没穿入新 tile 列，不阻挡
		for tx in range(check_tx_min, check_tx_max + 1):
			if _is_tile_blocked(world, tx, bottom_ty, walkable_terrains):
				return _resolve_axis(target_pos, true, delta_v, tx, bottom_ty, col_size, col_offset)
	else:
		# Y 轴：检查所有 shape x 范围 + 新进入的 tile 行
		var old_ty_max: int = int(floor((old_aabb.position.y + old_aabb.size.y - 0.01) / TILE_SIZE))
		var old_ty_min: int = int(floor(old_aabb.position.y / TILE_SIZE))
		var check_ty_min: int
		var check_ty_max: int
		if delta_v > 0:
			check_ty_min = old_ty_max + 1
			check_ty_max = ty_max
		else:
			check_ty_min = ty_min
			check_ty_max = old_ty_min - 1
		if check_ty_min > check_ty_max:
			return return_val  # 没穿入新 tile 行，不阻挡
		for ty in range(check_ty_min, check_ty_max + 1):
			for tx in range(tx_min, tx_max + 1):
				if _is_tile_blocked(world, tx, ty, walkable_terrains):
					return _resolve_axis(target_pos, false, delta_v, tx, ty, col_size, col_offset)

	return return_val

## 判断指定 tile 是否阻挡（含空白 tile / 不可通行地形 / 阻挡对象）
func _is_tile_blocked(world: Node, tx: int, ty: int, walkable_terrains: Array) -> bool:
	var tile: Dictionary = world.get_tile(Vector2(tx, ty))
	var ttype: String = String(tile.get("type", ""))
	if ttype.is_empty():
		# 空白 tile：walkable_terrains 含 "" 才允许；空列表允许任意（飞行单位）
		if not walkable_terrains.is_empty() and not walkable_terrains.has(""):
			return true
		return false
	# 地形类型不可通行 → 阻挡
	if not walkable_terrains.is_empty() and not walkable_terrains.has(ttype):
		return true
	# tile 上有对象 → 检查 blocks_movement
	var objects: Dictionary = world.world_data.get("objects", {})
	if objects.has(Vector2(tx, ty)):
		var obj: Dictionary = objects[Vector2(tx, ty)]
		var root_pos: Vector2 = Vector2(obj.get("root", Vector2(tx, ty)))
		if _is_obj_blocking_at(world, root_pos, Vector2(tx, ty)):
			return true
	return false

## 推回单轴：把角色推到 tile 边界外
## delta_v > 0 时推到 tile 的左侧/上侧（防止穿入）
## delta_v < 0 时推到 tile 的右侧/下侧
func _resolve_axis(target_pos: Vector2, axis_x: bool, delta_v: float, tx: int, ty: int, col_size: Vector2, col_offset: Vector2) -> float:
	## pivot 在底部中心；shape 中心 = pos + col_offset
	## shape 半宽/半高 = col_size/2
	## 推回逻辑：让 shape 的对应边贴合 tile 边界
	if axis_x:
		var char_center_x: float = target_pos.x + col_offset.x
		var half_w: float = col_size.x / 2.0
		if delta_v > 0:
			## 向右移动撞墙：shape 右边贴 tile 左边
			## char_center_x + half_w = tx * TILE_SIZE
			## target_pos.x = tx * TILE_SIZE - half_w - col_offset.x
			return float(tx * TILE_SIZE) - half_w - col_offset.x - 0.01
		else:
			## 向左移动撞墙：shape 左边贴 tile 右边
			## char_center_x - half_w = (tx+1) * TILE_SIZE
			## target_pos.x = (tx+1) * TILE_SIZE + half_w - col_offset.x
			return float((tx + 1) * TILE_SIZE) + half_w - col_offset.x + 0.01
	else:
		var char_center_y: float = target_pos.y + col_offset.y
		var half_h: float = col_size.y / 2.0
		if delta_v > 0:
			## 向下移动撞墙：shape 下边贴 tile 上边
			return float(ty * TILE_SIZE) - half_h - col_offset.y - 0.01
		else:
			## 向上移动撞墙：shape 上边贴 tile 下边
			return float((ty + 1) * TILE_SIZE) + half_h - col_offset.y + 0.01

## 静态对象 AABB 碰撞检测
## 返回推回后的该轴坐标
func _check_static_solids_collision(
	target_pos: Vector2,
	axis_x: bool,
	delta_v: float,
	col_size: Vector2,
	col_offset: Vector2
) -> float:
	var char_aabb: Rect2 = get_char_aabb(target_pos, col_size, col_offset)
	var return_val: float = target_pos.x if axis_x else target_pos.y
	for key in _static_solids:
		var solid: Dictionary = _static_solids[key]
		var solid_rect: Rect2 = solid["rect"]
		if not char_aabb.intersects(solid_rect):
			continue
		## 相交 → 推回
		if axis_x:
			var half_w: float = col_size.x / 2.0
			if delta_v > 0:
				return_val = solid_rect.position.x - half_w - col_offset.x - 0.01
			else:
				return_val = solid_rect.position.x + solid_rect.size.x + half_w - col_offset.x + 0.01
		else:
			var half_h: float = col_size.y / 2.0
			if delta_v > 0:
				return_val = solid_rect.position.y - half_h - col_offset.y - 0.01
			else:
				return_val = solid_rect.position.y + solid_rect.size.y + half_h - col_offset.y + 0.01
		break  ## 一次推回即可
	return return_val

## 判断对象是否在指定 tile 阻挡（按 hitbox + blocks_movement）
func _is_obj_blocking_at(world: Node, root_pos: Vector2, tile_pos: Vector2) -> bool:
	var objects: Dictionary = world.world_data.get("objects", {})
	var root_obj: Dictionary = objects.get(root_pos, {})
	var obj_type: String = String(root_obj.get("type", ""))
	if obj_type.is_empty():
		return false
	## 查 blocks_movement 标志（未配置时默认 false）
	if not DataRegistry.is_object_blocking(obj_type):
		return false
	## 查 hitbox 像素尺寸
	var hitbox_px: Vector2 = DataRegistry.get_object_hitbox(obj_type)
	## 查 sprite 显示尺寸（计算 hitbox 在 tile 中的位置）
	var sprite_size: Variant = AssetsPaths.OBJECT_ATLAS_SIZE.get(obj_type, Vector2i(1, 1))
	var sprite_w: int = 1
	var sprite_h: int = 1
	if sprite_size is Vector2i:
		sprite_w = sprite_size.x
		sprite_h = sprite_size.y
	## hitbox 占用的 tile（底部中心对齐 + 底部对齐）
	var tiles: Array[Vector2i] = _calc_hitbox_tiles(root_pos, sprite_w, hitbox_px)
	return tile_pos in tiles

## 计算 hitbox 占用 tile（与 Character.get_object_hitbox_tiles 算法一致）
## sprite_w: 显示尺寸的宽度（tile 数）
## hitbox_px: 像素尺寸
static func _calc_hitbox_tiles(root_pos: Vector2, sprite_w: int, hitbox_px: Vector2) -> Array[Vector2i]:
	## sprite 占用 [root_pos.x - (sprite_w-1), root_pos.x]
	## sprite 底部中心 x（tile 浮点坐标） = root_pos.x - (sprite_w-1)/2
	## hitbox 占用 tile：以 sprite 底部中心为中心，左右对称扩展
	## sprite 底部 tile = root_pos.y（y 方向底部对齐）
	## hitbox 像素 → tile 数：向上取整（保证覆盖所有像素）
	var hitbox_w_tiles: int = maxi(int(ceil(hitbox_px.x / float(TILE_SIZE))), 1)
	var hitbox_h_tiles: int = maxi(int(ceil(hitbox_px.y / float(TILE_SIZE))), 1)
	var sprite_center_x: float = float(root_pos.x) - float(sprite_w - 1) / 2.0
	var hitbox_left: float = sprite_center_x - float(hitbox_w_tiles - 1) / 2.0
	var hitbox_right: float = sprite_center_x + float(hitbox_w_tiles - 1) / 2.0
	var x_start: int = int(floor(hitbox_left))
	var x_end: int = int(floor(hitbox_right))
	var y_end: int = int(root_pos.y)
	var y_start: int = y_end - hitbox_h_tiles + 1
	var tiles: Array[Vector2i] = []
	for x in range(x_start, x_end + 1):
		for y in range(y_start, y_end + 1):
			tiles.append(Vector2i(x, y))
	return tiles

## 查询两个角色是否 AABB 相交（用于近战 hitbox 命中判定）
static func aabb_intersects(a_pos: Vector2, a_size: Vector2, a_offset: Vector2, b_pos: Vector2, b_size: Vector2, b_offset: Vector2) -> bool:
	var a: Rect2 = get_char_aabb(a_pos, a_size, a_offset)
	var b: Rect2 = get_char_aabb(b_pos, b_size, b_offset)
	return a.intersects(b)

## 获取对象的 sprite 显示范围 AABB（用于攻击命中判定）
## sprite 占用 tile：x ∈ [root_pos.x - (w-1), root_pos.x]，y ∈ [root_pos.y - (h-1), root_pos.y]
## 像素 AABB：覆盖所有 sprite 占用 tile
## root_pos 是 sprite 的左下角 tile（主位置）
## sprite_w/sprite_h 是 sprite 占用 tile 数
static func get_object_sprite_aabb(root_pos: Vector2, sprite_w: int, sprite_h: int) -> Rect2:
	var x_min_px: float = (root_pos.x - float(sprite_w - 1)) * TILE_SIZE
	var x_max_px: float = (root_pos.x + 1.0) * TILE_SIZE
	var y_min_px: float = (root_pos.y - float(sprite_h - 1)) * TILE_SIZE
	var y_max_px: float = (root_pos.y + 1.0) * TILE_SIZE
	return Rect2(x_min_px, y_min_px, x_max_px - x_min_px, y_max_px - y_min_px)

## 从 obj_type 查 sprite 尺寸（tile 数），未配置返回 (1,1)
static func get_object_sprite_size(obj_type: String) -> Vector2i:
	var sprite_size: Variant = AssetsPaths.OBJECT_ATLAS_SIZE.get(obj_type, Vector2i(1, 1))
	if sprite_size is Vector2i:
		return sprite_size
	return Vector2i(1, 1)
