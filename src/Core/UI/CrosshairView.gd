extends Control
class_name CrosshairView
## 第一人称准星：屏幕正中固定十字（靶心永远在屏幕中间）


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


func _draw() -> void:
	var center: Vector2 = size * 0.5
	if center == Vector2.ZERO:
		return
	var gap: float = 4.0
	var length: float = 7.0
	var white: Color = Color(1.0, 1.0, 1.0, 0.92)
	var black: Color = Color(0.0, 0.0, 0.0, 0.7)
	var dirs: Array[Vector2] = [Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN]
	for d in dirs:
		var a: Vector2 = center + d * gap
		var b: Vector2 = center + d * (gap + length)
		draw_line(a, b, black, 3.0)
		draw_line(a, b, white, 1.4)
	draw_circle(center, 1.6, white)
