extends Control
class_name CursorIcon
## 游戏内自绘鼠标图标（不依赖素材）：手/斧/镐/鱼钩/剑/准星/默认箭头
## 由 Main3D 每帧设置 kind 与屏幕坐标；描边保证在浅色/深色地形上都清晰。

const ICON_SIZE: float = 44.0
const OUTLINE: Color = Color(0.02, 0.02, 0.03, 0.85)
const FILL: Color = Color(0.96, 0.95, 0.9, 0.98)

var kind: String = "arrow"


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(ICON_SIZE, ICON_SIZE)
	size = Vector2(ICON_SIZE, ICON_SIZE)


func set_kind(new_kind: String) -> void:
	if kind == new_kind:
		return
	kind = new_kind
	queue_redraw()


func _draw() -> void:
	match kind:
		"hand":
			_draw_hand()
		"axe":
			_draw_axe()
		"pickaxe":
			_draw_pickaxe()
		"hook":
			_draw_hook()
		"sword":
			_draw_sword()
		"crosshair":
			_draw_crosshair()
		_:
			_draw_arrow()


# ---------- 通用描边绘制 ----------

func _stroke(points: PackedVector2Array, width: float, closed: bool = false) -> void:
	var pts: PackedVector2Array = points.duplicate()
	if closed and pts.size() > 0:
		pts.append(pts[0])
	draw_polyline(pts, OUTLINE, width + 2.2, true)
	draw_polyline(pts, FILL, width, true)


func _shape(points: PackedVector2Array) -> void:
	## 多边形：黑底 + 内缩白面，形成卡通描边
	draw_colored_polygon(points, OUTLINE)
	var center: Vector2 = Vector2.ZERO
	for p in points:
		center += p
	center /= float(maxi(points.size(), 1))
	var inner: PackedVector2Array = PackedVector2Array()
	for p in points:
		inner.append(center + (p - center) * 0.72)
	draw_colored_polygon(inner, FILL)


# ---------- 各类图标 ----------

func _draw_hand() -> void:
	# 手掌
	_shape(PackedVector2Array([
		Vector2(14, 22), Vector2(31, 22), Vector2(32, 34), Vector2(13, 34),
	]))
	# 四指 + 拇指
	_stroke(PackedVector2Array([Vector2(16, 22), Vector2(16, 13)]), 4.0)
	_stroke(PackedVector2Array([Vector2(21, 22), Vector2(21, 10)]), 4.0)
	_stroke(PackedVector2Array([Vector2(26, 22), Vector2(26, 11)]), 4.0)
	_stroke(PackedVector2Array([Vector2(30, 23), Vector2(31, 15)]), 3.6)
	_stroke(PackedVector2Array([Vector2(14, 27), Vector2(7, 21)]), 3.8)


func _draw_axe() -> void:
	# 木柄（左下 → 右上）
	_stroke(PackedVector2Array([Vector2(13, 36), Vector2(30, 13)]), 3.6)
	# 斧刃
	_shape(PackedVector2Array([
		Vector2(28, 12), Vector2(37, 15), Vector2(34, 26), Vector2(25, 21),
	]))


func _draw_pickaxe() -> void:
	# 木柄
	_stroke(PackedVector2Array([Vector2(22, 38), Vector2(22, 14)]), 3.6)
	# 双尖镐头
	_stroke(PackedVector2Array([
		Vector2(9, 11), Vector2(14, 16), Vector2(22, 18), Vector2(30, 16), Vector2(35, 11),
	]), 4.0)


func _draw_hook() -> void:
	# 钓线
	_stroke(PackedVector2Array([Vector2(17, 8), Vector2(17, 24)]), 2.2)
	# J 形鱼钩
	draw_arc(Vector2(23, 25), 7.0, PI, TAU, 18, OUTLINE, 4.4, true)
	draw_arc(Vector2(23, 25), 7.0, PI, TAU, 18, FILL, 2.4, true)
	_stroke(PackedVector2Array([Vector2(30, 25), Vector2(30, 31)]), 2.4)
	# 倒刺
	_stroke(PackedVector2Array([Vector2(30, 30), Vector2(26, 33)]), 2.0)


func _draw_sword() -> void:
	# 剑刃（右下 → 左上）
	_stroke(PackedVector2Array([Vector2(17, 28), Vector2(34, 9)]), 4.6)
	# 剑尖
	_shape(PackedVector2Array([Vector2(33, 12), Vector2(38, 7), Vector2(36, 14)]))
	# 护手
	_stroke(PackedVector2Array([Vector2(11, 24), Vector2(24, 35)]), 3.4)
	# 剑柄 + 剑首
	_stroke(PackedVector2Array([Vector2(16, 30), Vector2(9, 37)]), 3.4)
	draw_circle(Vector2(8, 37), 2.4, OUTLINE)
	draw_circle(Vector2(8, 37), 1.2, FILL)


func _draw_crosshair() -> void:
	var c: Vector2 = Vector2(22, 22)
	draw_arc(c, 9.0, 0.0, TAU, 28, OUTLINE, 4.0, true)
	draw_arc(c, 9.0, 0.0, TAU, 28, FILL, 2.0, true)
	for dir in [Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN]:
		_stroke(PackedVector2Array([c + dir * 11.0, c + dir * 17.0]), 2.2)
	draw_circle(c, 1.8, OUTLINE)
	draw_circle(c, 0.9, FILL)


func _draw_arrow() -> void:
	_shape(PackedVector2Array([
		Vector2(11, 7), Vector2(36, 21), Vector2(11, 35), Vector2(16, 21),
	]))
