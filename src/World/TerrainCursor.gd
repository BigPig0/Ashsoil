extends Node2D
class_name TerrainCursor
## 地形改造光标（数据驱动）
## 监听 edit_mode_changed 事件，在 mode == "terrain" 时激活
##
## 行为：
##   1. 跟随鼠标显示半透明 tile 预览（选中地形）
##   2. 检查鼠标位置 tile 是否可改造：
##      - 不能改造 → 显示红色滤镜
##      - 可改造   → 显示正常半透明预览
##   3. 左键点击 → 改造 tile
##   4. 右键 / ESC → 取消改造模式（emit edit_mode_changed mode=none）
##
## 改造条件（数据驱动，从 terrain JSON 读取）：
##   - 鼠标位置 tile 存在（已生成区域）
##   - 该位置无对象（树/石头/建筑等阻挡物）
##   - 该位置 tile 类型与目标不同（避免重复改造）
##   - 当前 tile 类型在该地形的 placeable_on 列表中
##   - 满足 require_not_adjacent_to 规则（如泥地不能邻水）

const TILE_SIZE: int = 32
const PREVIEW_ALPHA: float = 0.6

var _world: World
var _player: Player
var _active: bool = false
var _terrain_type: String = ""  # 当前选中的地形类型（短名）
var _valid_pos: bool = false  # 当前鼠标位置是否可改造

# 通用地形贴图缓存（与 WorldRenderer 一致，按 terrain 短名索引）
# 单 atlas 地形 → Texture2D；多 atlas 地形 → { "narrow": Tex, "wide": Tex }
var _terrain_textures: Dictionary = {}
var _terrain_tile_sizes: Dictionary = {}  # ttype → int（atlas tile 尺寸，单贴图地形无此值）

func _ready() -> void:
	z_index = 50  # 高于地形，低于角色
	EventBus.subscribe("edit_mode_changed", _on_mode_changed)
	# 延迟获取 world/player
	call_deferred("_init_references")
	_load_textures()

func _init_references() -> void:
	_world = get_node_or_null("/root/Main/World") as World
	_player = get_tree().get_first_node_in_group("player") as Player

func _load_textures() -> void:
	## 通用化加载所有启用地形的贴图
	## 单 atlas 地形（texture 为字符串）→ 直接存 Texture2D
	## 多 atlas 地形（texture 为字典）→ 存 { "narrow": Tex, "wide": Tex }
	## atlas tile 尺寸从 terrain JSON 的 tile_size 字段读取
	_terrain_textures.clear()
	_terrain_tile_sizes.clear()
	for terrain in DataRegistry.get_enabled_terrains():
		var ttype: String = String(terrain.get("id", "")).substr("terrain.".length())
		if ttype.is_empty():
			continue
		# 记录 tile_size（用于 atlas region 选取）
		var tile_size: int = int(terrain.get("tile_size", 16))
		if tile_size > 0:
			_terrain_tile_sizes[ttype] = tile_size
		# 加载贴图（复用 AssetsPaths.TERRAIN_TEXTURES 的路径）
		var tex_entry = _load_terrain_texture_entry(ttype)
		if tex_entry != null:
			_terrain_textures[ttype] = tex_entry

func _load_terrain_texture_entry(ttype: String):
	## 加载单个地形的贴图（与 WorldRenderer 实现一致，保持独立避免依赖渲染器初始化顺序）
	var path_entry = AssetsPaths.TERRAIN_TEXTURES.get(ttype, null)
	if path_entry == null:
		return null
	if path_entry is String:
		return AssetsPaths.load_texture(String(path_entry))
	if path_entry is Dictionary:
		var entry: Dictionary = {}
		var narrow_path: String = String(path_entry.get("narrow", ""))
		if not narrow_path.is_empty():
			var tex = AssetsPaths.load_texture(narrow_path)
			if tex != null:
				entry["narrow"] = tex
		var wide_path: String = String(path_entry.get("wide", ""))
		if not wide_path.is_empty():
			var tex = AssetsPaths.load_texture(wide_path)
			if tex != null:
				entry["wide"] = tex
		if entry.is_empty():
			return null
		return entry
	return null

# ============================================================
# 事件处理
# ============================================================
func _on_mode_changed(data: Variant) -> void:
	if not data is Dictionary:
		return
	var mode: String = data.get("mode", "")
	if mode == "terrain":
		_terrain_type = data.get("terrain", "")
		_active = not _terrain_type.is_empty()
		if _active:
			show()
		else:
			hide()
	else:
		# mode == "none" 或 "building"
		_active = false
		_terrain_type = ""
		hide()

# ============================================================
# 每帧更新
# ============================================================
func _process(_delta: float) -> void:
	if not _active:
		return
	if _world == null or _player == null:
		_init_references()
		return
	# 检查当前鼠标位置是否可改造
	_valid_pos = _check_can_edit(_get_mouse_tile_pos())
	queue_redraw()
	# 右键取消
	if Input.is_action_just_pressed("interact"):
		_cancel_edit()
	# 左键改造
	if Input.is_action_just_pressed("attack"):
		if _valid_pos:
			_apply_terrain_edit()

func _get_mouse_tile_pos() -> Vector2:
	## 获取鼠标所在的 tile 坐标
	var mouse_pos: Vector2 = get_global_mouse_position()
	return (mouse_pos / TILE_SIZE).floor()

# ============================================================
# 改造条件检查 - 数据驱动
# ============================================================
func _check_can_edit(tile_pos: Vector2) -> bool:
	## 检查指定 tile 位置是否可以改造
	## 改造规则从 terrain JSON 读取：
	##   - placeable_on: 当前 tile 类型必须在该列表中（空字符串表示空白可放置）
	##   - require_not_adjacent_to: 邻位不能存在的地形类型列表
	if _world == null:
		return false
	# 该位置无对象（树/石头/建筑等阻挡）
	var objects: Dictionary = _world.world_data.get("objects", {})
	if objects.has(tile_pos):
		return false
	var tile: Dictionary = _world.get_tile(tile_pos)
	var current_type: String = String(tile.get("type", ""))
	# 不允许重复点击同类型
	if current_type == _terrain_type:
		return false
	# 数据驱动：placeable_on 检查
	var placeable_on: Array = DataRegistry.get_terrain_placeable_on(_terrain_type)
	if not placeable_on.has(current_type) and not placeable_on.has(""):
		return false
	if current_type != "" and not placeable_on.has(current_type):
		return false
	# 数据驱动：require_not_adjacent_to 检查（如泥地不能邻水）
	var forbidden_adjacent: Array = DataRegistry.get_terrain_require_not_adjacent_to(_terrain_type)
	if not forbidden_adjacent.is_empty():
		if _has_adjacent_type(tile_pos, forbidden_adjacent):
			return false
	return true

func _has_adjacent_type(tile_pos: Vector2, types: Array) -> bool:
	## 检查 4 邻居是否有指定类型之一（空字符串""也匹配空白区域）
	if _world == null:
		return false
	var offsets: Array = [Vector2(0, -1), Vector2(-1, 0), Vector2(1, 0), Vector2(0, 1)]
	for offset in offsets:
		var neighbor: Dictionary = _world.get_tile(tile_pos + offset)
		var ntype: String = String(neighbor.get("type", ""))
		for forbidden in types:
			if ntype == String(forbidden):
				return true
			# 空白区域视为 ""：若 forbidden 为 "" 也算匹配
			if String(forbidden) == "" and ntype == "":
				return true
	return false

# ============================================================
# 执行改造
# ============================================================
func _apply_terrain_edit() -> void:
	## 执行地形改造：将鼠标位置 tile 改为 _terrain_type
	## 改造后的 tile.style 由 terrain JSON 的 default_style 字段决定（如 dirt 默认 "wide"）
	if _world == null:
		return
	var tile_pos: Vector2 = _get_mouse_tile_pos()
	if not _check_can_edit(tile_pos):
		return
	var new_tile: Dictionary = {"type": _terrain_type, "layer": 0}
	# 应用 default_style（如 dirt 编辑器放置默认 wide）
	var default_style: String = DataRegistry.get_terrain_default_style(_terrain_type)
	if not default_style.is_empty():
		new_tile["style"] = default_style
	_world.set_tile(tile_pos, new_tile)
	# 触发反馈事件
	EventBus.emit("terrain_edited", {
		"position": tile_pos,
		"old_type": _world.get_tile(tile_pos).get("type", ""),
		"new_type": _terrain_type
	})

func _cancel_edit() -> void:
	## 取消改造模式
	EventBus.emit("edit_mode_changed", {"mode": "none"})
	_active = false
	_terrain_type = ""
	hide()

# ============================================================
# 绘制预览 - 数据驱动
# ============================================================
func _draw() -> void:
	if not _active or _world == null:
		return
	var tile_pos: Vector2 = _get_mouse_tile_pos()
	var draw_x: float = tile_pos.x * TILE_SIZE
	var draw_y: float = tile_pos.y * TILE_SIZE

	# 加载预览贴图（按 terrain 类型通用化）
	var tex_entry = _terrain_textures.get(_terrain_type, null)
	var tex: Texture2D = null
	var atlas_tile_size: int = int(_terrain_tile_sizes.get(_terrain_type, 16))
	if tex_entry is Texture2D:
		# 单贴图地形：画整张
		tex = tex_entry
		if tex != null:
			var src: Rect2 = Rect2(0.0, 0.0, float(tex.get_width()), float(tex.get_height()))
			var dst: Rect2 = Rect2(draw_x, draw_y, float(TILE_SIZE), float(TILE_SIZE))
			draw_texture_rect_region(tex, dst, src, Color(1, 1, 1, PREVIEW_ALPHA))
	elif tex_entry is Dictionary:
		# atlas 地形：取 [1,1] 纯色 tile 作预览
		var atlas: Texture2D = tex_entry.get("narrow", tex_entry.get("wide", null))
		if atlas != null:
			var src: Rect2 = Rect2(float(atlas_tile_size), float(atlas_tile_size), float(atlas_tile_size), float(atlas_tile_size))
			var dst: Rect2 = Rect2(draw_x, draw_y, float(TILE_SIZE), float(TILE_SIZE))
			draw_texture_rect_region(atlas, dst, src, Color(1, 1, 1, PREVIEW_ALPHA))
		else:
			_draw_color_fallback(draw_x, draw_y)
	else:
		_draw_color_fallback(draw_x, draw_y)

	# 边框
	var border_color: Color = Color.WHITE if _valid_pos else Color.RED
	border_color.a = 0.9
	draw_rect(Rect2(draw_x, draw_y, TILE_SIZE, TILE_SIZE), border_color, false, 2.0)

	# 不可改造时叠加红色滤镜
	if not _valid_pos:
		var red_filter: Color = Color(1.0, 0.0, 0.0, 0.4)
		draw_rect(Rect2(draw_x, draw_y, TILE_SIZE, TILE_SIZE), red_filter, true)

func _draw_color_fallback(draw_x: float, draw_y: float) -> void:
	## 贴图加载失败时用纯色色块作预览（颜色从 terrain JSON 的 color 字段读取）
	var color: Color = DataRegistry.get_terrain_color(_terrain_type)
	color.a = PREVIEW_ALPHA
	draw_rect(Rect2(draw_x, draw_y, TILE_SIZE, TILE_SIZE), color, true)
