extends Control
class_name CooldownSweep
## 快捷栏冷却阴影（类魔兽争霸技能栏）：剩余冷却以顺时针旋转的暗色扇形覆盖图标

var ratio: float = 0.0	## 剩余冷却比例（1=刚进入冷却，0=可用）


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	visible = false


func set_ratio(value: float) -> void:
	## 更新剩余比例（0~1）并重绘
	var v: float = clampf(value, 0.0, 1.0)
	if is_equal_approx(v, ratio) and visible == (v > 0.001):
		return
	ratio = v
	visible = v > 0.001
	queue_redraw()


func _draw() -> void:
	if ratio <= 0.001:
		return
	var rect_size: Vector2 = size
	if rect_size.x <= 0.0 or rect_size.y <= 0.0:
		var parent: Control = get_parent_control()
		if parent != null:
			rect_size = parent.size
	if rect_size.x <= 0.0 or rect_size.y <= 0.0:
		return
	var center: Vector2 = rect_size * 0.5
	var radius: float = minf(rect_size.x, rect_size.y) * 0.5
	var start: float = -PI / 2.0		# 12 点方向
	# 已冷却完成比例越大，扇形起边顺时针推进，暗区被顺时针"擦除"
	var elapsed: float = 1.0 - ratio
	var from_angle: float = start + TAU * elapsed
	var to_angle: float = start + TAU
	var steps: int = maxi(4, int(40.0 * ratio))
	var points: PackedVector2Array = PackedVector2Array()
	points.append(center)
	for i in steps + 1:
		var a: float = lerpf(from_angle, to_angle, float(i) / float(steps))
		points.append(center + Vector2(cos(a), sin(a)) * radius)
	draw_colored_polygon(points, Color(0.02, 0.02, 0.04, 0.66))
