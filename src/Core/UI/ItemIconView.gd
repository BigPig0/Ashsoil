extends Control
class_name ItemIconView
## V4.0 程序化物品图标（新资源体系：不再使用像素贴图）
##
## 依据物品 id / type / category 映射到低多边形几何轮廓，在格子内用 draw_* 绘制：
## 工具（剑/斧/镐/弓/盾）、装备（头盔/胸甲/靴子）、材料（木/石/矿/植物）、食物、药水、
## 建筑（篝火/箱子/门/墙）、技能（闪电）、天赋（棱星）等。
## 好处：任意分辨率清晰、与灰烬低多边形风格统一、MOD 新物品无需美术资源即可显示可辨识图标。

var item_id: String = ""
var item_type: String = ""
var item_category: String = ""
var _icon_texture: Texture2D = null


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	resized.connect(queue_redraw)


func set_item(item: Dictionary) -> void:
	## 绑定物品数据并重绘（空字典 = 清空）
	if item == null or item.is_empty():
		clear()
		return
	item_id = str(item.get("id", ""))
	item_type = str(item.get("type", ""))
	item_category = str(item.get("category", ""))
	# 优先使用数据声明的图标贴图（core/MOD assets）；缺失回退程序化绘制
	_icon_texture = PathResolver.load_icon_for_data(item)
	queue_redraw()


func clear() -> void:
	item_id = ""
	item_type = ""
	item_category = ""
	_icon_texture = null
	queue_redraw()


func _draw() -> void:
	if item_id.is_empty():
		return
	var rect: Rect2 = Rect2(Vector2.ZERO, size)
	if rect.size.x < 4.0 or rect.size.y < 4.0:
		return
	if _icon_texture != null:
		_draw_texture_icon(rect)
		return
	var glyph: String = glyph_for(item_id, item_type, item_category)
	var base: Color = palette_for(item_id, item_type, glyph)
	# 底部低频阴影（低多边形软投影，让图标从格子里浮起来）
	draw_circle(rect.position + Vector2(rect.size.x * 0.5, rect.size.y * 0.84), rect.size.x * 0.24, Color(0, 0, 0, 0.22))
	_draw_glyph(glyph, rect.grow(-rect.size.x * 0.10), base)


func _draw_texture_icon(rect: Rect2) -> void:
	## 等比居中绘制外部图标贴图（保留原始宽高比）
	var tex_size: Vector2 = _icon_texture.get_size()
	if tex_size.x <= 0.0 or tex_size.y <= 0.0:
		return
	var draw_size: Vector2 = tex_size * minf(rect.size.x / tex_size.x, rect.size.y / tex_size.y) * 0.9
	var pos: Vector2 = rect.position + (rect.size - draw_size) * 0.5
	draw_texture_rect(_icon_texture, Rect2(pos, draw_size), false, Color.WHITE)


# ---------- 图标映射 ----------

static func glyph_for(id: String, type: String, category: String) -> String:
	var k: String = id.to_lower()
	if category == "talent" or k.begins_with("talent."):
		return "talent"
	if category == "skill" or k.begins_with("skill.") or k.begins_with("ability."):
		return "skill"
	if k.begins_with("building."):
		return _building_glyph(k)
	if type == "accessory":
		return "accessory"
	if "pickaxe" in k:
		return "pickaxe"
	if "watering" in k:
		return "can"
	if "fishing" in k:
		return "rod"
	if "torch" in k:
		return "torch"
	if "seed" in k:
		return "seed"
	if "arrow" in k or type == "ammo":
		return "arrow"
	if "bow" in k or type == "bow":
		return "bow"
	if "gun" in k or "pistol" in k or "rifle" in k:
		return "gun"
	if "axe" in k or "sickle" in k:
		return "axe"
	if "sword" in k or "machete" in k or "chainsaw" in k or "blade" in k or type == "sword":
		return "sword"
	if "shield" in k or type == "shield":
		return "shield"
	if "helmet" in k or type == "helmet":
		return "helmet"
	if "boots" in k or type == "boots":
		return "boots"
	if "chest_" in k or "legs_" in k or "armor" in k or type == "equipment":
		return "armor"
	if "potion" in k or "tea" in k or "milk" in k or "booster" in k or "reroll" in k or "reset" in k:
		return "potion"
	if "fish" in k:
		return "fish"
	if "bread" in k or "rice_ball" in k:
		return "bread"
	if "egg" in k:
		return "egg"
	if "stew" in k or "feast" in k or "soup" in k:
		return "bowl"
	if "meat" in k or "fruit" in k or "corn" in k or "tomato" in k or "potato" in k \
			or type == "consumable" or type == "food":
		return "food"
	if "wood" in k or "log" in k or "plank" in k:
		return "wood"
	if "ore" in k or "coal" in k or "core" in k or "fragment" in k or "crystal" in k \
			or "essence" in k or "gland" in k:
		return "ore"
	if "stone" in k or "rock" in k:
		return "stone"
	if "fiber" in k or "wheat" in k or "rice" in k or "root" in k or "mushroom" in k \
			or "petal" in k or "leaf" in k or "chitin" in k or "bone" in k or "shell" in k \
			or "leather" in k or "flesh" in k or "venom" in k:
		return "material"
	if type == "material":
		return "material"
	return "cube"


static func _building_glyph(k: String) -> String:
	if "campfire" in k:
		return "campfire"
	if "chest" in k:
		return "chest"
	if "door" in k:
		return "door"
	if "wall" in k:
		return "wall"
	if "floor" in k:
		return "floor"
	if "fence" in k:
		return "fence"
	return "building"


static func palette_for(id: String, type: String, glyph: String) -> Color:
	## 图标主色：优先按关键材质取色，再按类型/轮廓兜底（低饱和灰烬色调）
	var k: String = id.to_lower()
	if "golden" in k or "gold" in k:
		return Color(0.85, 0.68, 0.30)
	if "adamantine" in k or "mutant" in k:
		return Color(0.62, 0.48, 0.78)
	if "iron" in k or "steel" in k:
		return Color(0.62, 0.68, 0.76)
	if "coal" in k:
		return Color(0.30, 0.31, 0.34)
	if "toxic" in k or "venom" in k or "zombie" in k:
		return Color(0.48, 0.66, 0.34)
	if "radiation" in k:
		return Color(0.72, 0.76, 0.32)
	if "fish" in k:
		return Color(0.55, 0.68, 0.76)
	if "bread" in k or "rice_ball" in k:
		return Color(0.84, 0.68, 0.40)
	if "egg" in k:
		return Color(0.90, 0.86, 0.72)
	if "meat" in k or "flesh" in k:
		return Color(0.72, 0.40, 0.36)
	match glyph:
		"sword":
			return Color(0.74, 0.78, 0.84)
		"axe", "pickaxe":
			return Color(0.68, 0.73, 0.79)
		"bow", "rod":
			return Color(0.64, 0.46, 0.27)
		"gun":
			return Color(0.52, 0.56, 0.62)
		"shield":
			return Color(0.56, 0.64, 0.74)
		"helmet", "boots", "armor":
			return Color(0.60, 0.64, 0.70)
		"accessory":
			return Color(0.84, 0.68, 0.38)
		"arrow":
			return Color(0.76, 0.70, 0.56)
		"seed", "material":
			return Color(0.60, 0.72, 0.44)
		"wood":
			return Color(0.74, 0.54, 0.32)
		"stone":
			return Color(0.58, 0.60, 0.62)
		"ore":
			return Color(0.55, 0.62, 0.72)
		"food":
			return Color(0.80, 0.52, 0.34)
		"potion":
			return Color(0.58, 0.52, 0.82)
		"torch", "campfire":
			return Color(0.92, 0.58, 0.24)
		"can":
			return Color(0.42, 0.66, 0.62)
		"talent":
			return Color(0.88, 0.72, 0.34)
		"skill":
			return Color(0.45, 0.72, 0.88)
		"building", "door", "wall", "floor", "fence", "chest":
			return Color(0.58, 0.50, 0.38)
	if type == "food":
		return Color(0.80, 0.52, 0.34)
	return Color(0.62, 0.65, 0.70)


# ---------- 绘制工具 ----------

func _p(r: Rect2, x: float, y: float) -> Vector2:
	return r.position + Vector2(r.size.x * x, r.size.y * y)


func _poly(r: Rect2, pts: Array, color: Color) -> void:
	var out: PackedVector2Array = PackedVector2Array()
	for p in pts:
		out.append(_p(r, p.x, p.y))
	draw_colored_polygon(out, color)


func _line(r: Rect2, a: Vector2, b: Vector2, color: Color, width: float) -> void:
	draw_line(_p(r, a.x, a.y), _p(r, b.x, b.y), color, width * r.size.x, true)


func _ellipse(r: Rect2, cx: float, cy: float, rx: float, ry: float, color: Color) -> void:
	var pts: PackedVector2Array = PackedVector2Array()
	for i in 20:
		var ang: float = TAU * float(i) / 20.0
		pts.append(_p(r, cx + cos(ang) * rx, cy + sin(ang) * ry))
	draw_colored_polygon(pts, color)


func _shade(c: Color, amount: float) -> Color:
	return Color(clampf(c.r + amount, 0.0, 1.0), clampf(c.g + amount, 0.0, 1.0), clampf(c.b + amount, 0.0, 1.0), c.a)


func _dark(c: Color, amount: float) -> Color:
	return _shade(c, -amount)


# ---------- 轮廓绘制 ----------

func _draw_glyph(glyph: String, r: Rect2, base: Color) -> void:
	match glyph:
		"sword":
			_draw_sword(r, base)
		"axe":
			_draw_axe(r, base)
		"pickaxe":
			_draw_pickaxe(r, base)
		"bow":
			_draw_bow(r, base)
		"gun":
			_draw_gun(r, base)
		"shield":
			_draw_shield(r, base)
		"helmet":
			_draw_helmet(r, base)
		"boots":
			_draw_boots(r, base)
		"armor":
			_draw_armor(r, base)
		"accessory":
			_draw_accessory(r, base)
		"arrow":
			_draw_arrow(r, base)
		"seed":
			_draw_seed(r, base)
		"wood":
			_draw_wood(r, base)
		"stone":
			_draw_stone(r, base)
		"ore":
			_draw_ore(r, base)
		"material":
			_draw_material(r, base)
		"food":
			_draw_food(r, base)
		"fish":
			_draw_fish(r, base)
		"bread":
			_draw_bread(r, base)
		"egg":
			_draw_egg(r, base)
		"bowl":
			_draw_bowl(r, base)
		"potion":
			_draw_potion(r, base)
		"torch":
			_draw_torch(r, base)
		"can":
			_draw_can(r, base)
		"rod":
			_draw_rod(r, base)
		"talent":
			_draw_talent(r, base)
		"skill":
			_draw_skill(r, base)
		"campfire":
			_draw_campfire(r, base)
		"chest":
			_draw_chest(r, base)
		"door":
			_draw_door(r, base)
		"wall":
			_draw_wall(r, base)
		"floor":
			_draw_floor(r, base)
		"fence":
			_draw_fence(r, base)
		"building":
			_draw_building(r, base)
		_:
			_draw_cube(r, base)


func _draw_accessory(r: Rect2, c: Color) -> void:
	# 圆环戒圈 + 顶部宝石（配饰统一轮廓）
	draw_arc(_p(r, 0.5, 0.60), r.size.x * 0.21, 0.0, TAU, 28, c, maxf(2.0, r.size.x * 0.065))
	_poly(r, [Vector2(0.5, 0.18), Vector2(0.62, 0.32), Vector2(0.5, 0.44), Vector2(0.38, 0.32)], _shade(c, 0.25))
	draw_circle(_p(r, 0.5, 0.30), r.size.x * 0.045, _shade(c, 0.65))


func _draw_sword(r: Rect2, c: Color) -> void:
	# 斜向剑身（亮面 + 暗面 + 剑脊）
	_poly(r, [Vector2(0.56, 0.06), Vector2(0.66, 0.14), Vector2(0.38, 0.66), Vector2(0.30, 0.58)], c)
	_poly(r, [Vector2(0.66, 0.14), Vector2(0.70, 0.20), Vector2(0.42, 0.70), Vector2(0.38, 0.66)], _shade(c, 0.14))
	_line(r, Vector2(0.48, 0.36), Vector2(0.62, 0.28), _shade(c, 0.28), 0.035)
	# 护手 + 剑柄 + 剑首
	_poly(r, [Vector2(0.20, 0.62), Vector2(0.44, 0.72), Vector2(0.38, 0.82), Vector2(0.14, 0.72)], Color(0.72, 0.58, 0.30))
	_poly(r, [Vector2(0.24, 0.72), Vector2(0.34, 0.77), Vector2(0.24, 0.90), Vector2(0.14, 0.85)], Color(0.44, 0.30, 0.18))
	draw_circle(_p(r, 0.16, 0.88), r.size.x * 0.055, Color(0.80, 0.66, 0.34))


func _draw_axe(r: Rect2, c: Color) -> void:
	_line(r, Vector2(0.34, 0.88), Vector2(0.58, 0.20), Color(0.46, 0.32, 0.19), 0.10)
	_poly(r, [Vector2(0.54, 0.10), Vector2(0.88, 0.24), Vector2(0.92, 0.46), Vector2(0.64, 0.42), Vector2(0.50, 0.30)], c)
	_poly(r, [Vector2(0.54, 0.10), Vector2(0.70, 0.16), Vector2(0.60, 0.36), Vector2(0.50, 0.30)], _shade(c, 0.16))
	_poly(r, [Vector2(0.28, 0.14), Vector2(0.44, 0.18), Vector2(0.40, 0.30), Vector2(0.24, 0.24)], _dark(c, 0.18))


func _draw_pickaxe(r: Rect2, c: Color) -> void:
	_line(r, Vector2(0.50, 0.92), Vector2(0.50, 0.32), Color(0.46, 0.32, 0.19), 0.09)
	# 左右分体镐刃：由中心向两侧伸出、端部下垂成尖
	_poly(r, [Vector2(0.48, 0.30), Vector2(0.16, 0.18), Vector2(0.04, 0.30), Vector2(0.44, 0.42)], c)
	_poly(r, [Vector2(0.52, 0.30), Vector2(0.84, 0.18), Vector2(0.96, 0.30), Vector2(0.56, 0.42)], c)
	_poly(r, [Vector2(0.48, 0.30), Vector2(0.16, 0.18), Vector2(0.20, 0.28), Vector2(0.44, 0.36)], _shade(c, 0.20))
	_poly(r, [Vector2(0.44, 0.26), Vector2(0.56, 0.26), Vector2(0.56, 0.42), Vector2(0.44, 0.42)], _dark(c, 0.14))


func _draw_bow(r: Rect2, c: Color) -> void:
	# 弓臂（右侧弧）+ 弓弦 + 箭
	draw_arc(_p(r, 0.56, 0.50), r.size.x * 0.33, -1.15, 1.15, 20, c, r.size.x * 0.07, true)
	draw_arc(_p(r, 0.56, 0.50), r.size.x * 0.33, -1.15, 1.15, 20, _shade(c, 0.18), r.size.x * 0.03, true)
	var top: Vector2 = _p(r, 0.56 + cos(-1.15) * 0.33, 0.50 + sin(-1.15) * 0.33)
	var bottom: Vector2 = _p(r, 0.56 + cos(1.15) * 0.33, 0.50 + sin(1.15) * 0.33)
	draw_line(top, bottom, Color(0.80, 0.78, 0.72), r.size.x * 0.022, true)
	_line(r, Vector2(0.12, 0.50), Vector2(0.92, 0.50), Color(0.72, 0.66, 0.50), 0.045)
	_poly(r, [Vector2(0.92, 0.50), Vector2(0.78, 0.42), Vector2(0.80, 0.50)], Color(0.82, 0.78, 0.62))
	_poly(r, [Vector2(0.12, 0.50), Vector2(0.24, 0.42), Vector2(0.22, 0.50)], Color(0.82, 0.78, 0.62))


func _draw_gun(r: Rect2, c: Color) -> void:
	_poly(r, [Vector2(0.14, 0.40), Vector2(0.74, 0.36), Vector2(0.88, 0.44), Vector2(0.88, 0.54), Vector2(0.60, 0.56), Vector2(0.52, 0.72), Vector2(0.36, 0.74), Vector2(0.30, 0.54), Vector2(0.14, 0.52)], c)
	_poly(r, [Vector2(0.14, 0.40), Vector2(0.74, 0.36), Vector2(0.74, 0.44), Vector2(0.14, 0.48)], _shade(c, 0.14))
	draw_circle(_p(r, 0.22, 0.46), r.size.x * 0.045, _dark(c, 0.30))


func _draw_shield(r: Rect2, c: Color) -> void:
	_poly(r, [Vector2(0.50, 0.06), Vector2(0.86, 0.20), Vector2(0.80, 0.66), Vector2(0.50, 0.92), Vector2(0.20, 0.66), Vector2(0.14, 0.20)], c)
	_poly(r, [Vector2(0.50, 0.16), Vector2(0.76, 0.26), Vector2(0.72, 0.60), Vector2(0.50, 0.78), Vector2(0.28, 0.60), Vector2(0.24, 0.26)], _shade(c, 0.12))
	_poly(r, [Vector2(0.50, 0.30), Vector2(0.60, 0.44), Vector2(0.50, 0.60), Vector2(0.40, 0.44)], Color(0.88, 0.74, 0.38))


func _draw_helmet(r: Rect2, c: Color) -> void:
	_poly(r, [Vector2(0.22, 0.60), Vector2(0.26, 0.30), Vector2(0.50, 0.10), Vector2(0.74, 0.30), Vector2(0.78, 0.60)], c)
	_poly(r, [Vector2(0.50, 0.10), Vector2(0.74, 0.30), Vector2(0.78, 0.60), Vector2(0.62, 0.58), Vector2(0.58, 0.34)], _shade(c, 0.14))
	_poly(r, [Vector2(0.14, 0.60), Vector2(0.86, 0.60), Vector2(0.86, 0.72), Vector2(0.14, 0.72)], _dark(c, 0.18))
	_poly(r, [Vector2(0.34, 0.42), Vector2(0.66, 0.42), Vector2(0.66, 0.50), Vector2(0.34, 0.50)], Color(0.10, 0.11, 0.13))


func _draw_boots(r: Rect2, c: Color) -> void:
	# 单只靴：靴筒 + 脚踝弯 + 圆鞋头 + 厚鞋底
	_poly(r, [Vector2(0.26, 0.10), Vector2(0.52, 0.10), Vector2(0.54, 0.44), Vector2(0.72, 0.54),
		Vector2(0.88, 0.62), Vector2(0.90, 0.80), Vector2(0.26, 0.80)], c)
	_poly(r, [Vector2(0.26, 0.10), Vector2(0.52, 0.10), Vector2(0.52, 0.28), Vector2(0.26, 0.28)], _shade(c, 0.16))
	_poly(r, [Vector2(0.30, 0.34), Vector2(0.48, 0.34), Vector2(0.48, 0.42), Vector2(0.30, 0.42)], Color(0.82, 0.68, 0.34))
	_poly(r, [Vector2(0.24, 0.72), Vector2(0.92, 0.72), Vector2(0.92, 0.84), Vector2(0.24, 0.84)], _dark(c, 0.30))
	_poly(r, [Vector2(0.54, 0.44), Vector2(0.72, 0.54), Vector2(0.88, 0.62), Vector2(0.90, 0.80), Vector2(0.62, 0.80)], _dark(c, 0.10))


func _draw_armor(r: Rect2, c: Color) -> void:
	_poly(r, [Vector2(0.24, 0.14), Vector2(0.42, 0.10), Vector2(0.50, 0.20), Vector2(0.58, 0.10), Vector2(0.76, 0.14), Vector2(0.84, 0.52), Vector2(0.70, 0.72), Vector2(0.30, 0.72), Vector2(0.16, 0.52)], c)
	_poly(r, [Vector2(0.50, 0.20), Vector2(0.76, 0.14), Vector2(0.84, 0.52), Vector2(0.70, 0.72), Vector2(0.50, 0.72)], _shade(c, 0.12))
	_line(r, Vector2(0.50, 0.24), Vector2(0.50, 0.68), _dark(c, 0.24), 0.035)


func _draw_arrow(r: Rect2, c: Color) -> void:
	_line(r, Vector2(0.20, 0.82), Vector2(0.76, 0.24), Color(0.62, 0.52, 0.36), 0.055)
	_poly(r, [Vector2(0.86, 0.14), Vector2(0.64, 0.26), Vector2(0.76, 0.38)], c)
	_poly(r, [Vector2(0.20, 0.82), Vector2(0.36, 0.76), Vector2(0.30, 0.88)], Color(0.78, 0.52, 0.36))
	_poly(r, [Vector2(0.20, 0.82), Vector2(0.30, 0.66), Vector2(0.38, 0.74)], Color(0.78, 0.52, 0.36))


func _draw_seed(r: Rect2, c: Color) -> void:
	_ellipse(r, 0.48, 0.56, 0.22, 0.28, c)
	_ellipse(r, 0.42, 0.48, 0.07, 0.10, _shade(c, 0.18))
	_line(r, Vector2(0.56, 0.28), Vector2(0.58, 0.48), Color(0.42, 0.66, 0.36), 0.045)
	_poly(r, [Vector2(0.58, 0.34), Vector2(0.78, 0.24), Vector2(0.74, 0.42)], Color(0.52, 0.76, 0.40))


func _draw_wood(r: Rect2, c: Color) -> void:
	_ellipse(r, 0.22, 0.38, 0.07, 0.11, _shade(c, 0.18))
	_poly(r, [Vector2(0.22, 0.27), Vector2(0.82, 0.27), Vector2(0.82, 0.49), Vector2(0.22, 0.49)], c)
	_poly(r, [Vector2(0.22, 0.49), Vector2(0.82, 0.49), Vector2(0.82, 0.55), Vector2(0.22, 0.55)], _dark(c, 0.16))
	_poly(r, [Vector2(0.16, 0.58), Vector2(0.76, 0.58), Vector2(0.76, 0.78), Vector2(0.16, 0.78)], _shade(c, 0.08))
	_ellipse(r, 0.16, 0.68, 0.07, 0.10, _shade(c, 0.22))


func _draw_stone(r: Rect2, c: Color) -> void:
	_poly(r, [Vector2(0.18, 0.74), Vector2(0.24, 0.42), Vector2(0.46, 0.24), Vector2(0.74, 0.32), Vector2(0.86, 0.62), Vector2(0.70, 0.82), Vector2(0.34, 0.84)], c)
	_poly(r, [Vector2(0.46, 0.24), Vector2(0.74, 0.32), Vector2(0.60, 0.56), Vector2(0.36, 0.50)], _shade(c, 0.16))
	_poly(r, [Vector2(0.24, 0.42), Vector2(0.46, 0.24), Vector2(0.36, 0.50), Vector2(0.18, 0.74)], _dark(c, 0.12))


func _draw_ore(r: Rect2, c: Color) -> void:
	_poly(r, [Vector2(0.18, 0.76), Vector2(0.26, 0.44), Vector2(0.48, 0.26), Vector2(0.76, 0.34), Vector2(0.86, 0.64), Vector2(0.68, 0.84), Vector2(0.34, 0.84)], Color(0.38, 0.38, 0.42))
	_poly(r, [Vector2(0.48, 0.26), Vector2(0.76, 0.34), Vector2(0.62, 0.58), Vector2(0.38, 0.52)], Color(0.30, 0.30, 0.34))
	var gem: Color = c
	for g in [Vector2(0.42, 0.44), Vector2(0.62, 0.38), Vector2(0.58, 0.66)]:
		_poly(r, [Vector2(g.x, g.y - 0.07), Vector2(g.x + 0.07, g.y), Vector2(g.x, g.y + 0.07), Vector2(g.x - 0.07, g.y)], gem)
		_poly(r, [Vector2(g.x, g.y - 0.07), Vector2(g.x + 0.07, g.y), Vector2(g.x, g.y)], _shade(gem, 0.20))


func _draw_material(r: Rect2, c: Color) -> void:
	# 通用材料：三簇纤维/骨片
	for i in 3:
		var off: float = float(i) * 0.14 - 0.14
		_line(r, Vector2(0.50 + off, 0.84), Vector2(0.38 + off, 0.22), c, 0.06)
		_poly(r, [Vector2(0.38 + off, 0.22), Vector2(0.30 + off, 0.08), Vector2(0.48 + off, 0.14)], _shade(c, 0.16))
	draw_circle(_p(r, 0.50, 0.80), r.size.x * 0.07, _dark(c, 0.20))


func _draw_food(r: Rect2, c: Color) -> void:
	_ellipse(r, 0.50, 0.58, 0.30, 0.24, c)
	_ellipse(r, 0.40, 0.50, 0.10, 0.07, _shade(c, 0.18))
	_poly(r, [Vector2(0.50, 0.30), Vector2(0.62, 0.14), Vector2(0.70, 0.28), Vector2(0.56, 0.34)], Color(0.52, 0.72, 0.38))
	_line(r, Vector2(0.50, 0.34), Vector2(0.54, 0.22), Color(0.42, 0.34, 0.20), 0.04)


func _draw_fish(r: Rect2, c: Color) -> void:
	# 鱼：椭圆鱼身 + 尾鳍 + 眼睛（农场/钓鱼 MOD）
	_ellipse(r, 0.52, 0.54, 0.26, 0.18, c)
	_poly(r, [Vector2(0.26, 0.54), Vector2(0.08, 0.38), Vector2(0.10, 0.70)], _shade(c, 0.12))
	_poly(r, [Vector2(0.52, 0.36), Vector2(0.66, 0.20), Vector2(0.62, 0.44)], _dark(c, 0.12))
	draw_circle(_p(r, 0.72, 0.50), r.size.x * 0.035, Color(0.10, 0.12, 0.14))


func _draw_bread(r: Rect2, c: Color) -> void:
	# 面包/饭团：椭圆面包体 + 顶部亮面 + 三道割纹
	_ellipse(r, 0.50, 0.56, 0.30, 0.20, c)
	_poly(r, [Vector2(0.24, 0.50), Vector2(0.50, 0.28), Vector2(0.76, 0.50), Vector2(0.52, 0.44)], _shade(c, 0.16))
	for i in 3:
		_line(r, Vector2(0.36 + float(i) * 0.14, 0.40), Vector2(0.42 + float(i) * 0.14, 0.56), _dark(c, 0.24), 0.035)


func _draw_egg(r: Rect2, c: Color) -> void:
	# 蛋：白色椭圆 + 蛋黄
	_ellipse(r, 0.50, 0.54, 0.20, 0.26, Color(0.94, 0.92, 0.84))
	_ellipse(r, 0.44, 0.46, 0.06, 0.09, Color(0.98, 0.97, 0.92))
	draw_circle(_p(r, 0.50, 0.62), r.size.x * 0.10, c)


func _draw_bowl(r: Rect2, c: Color) -> void:
	# 炖菜/汤：碗 + 汤面 + 蒸汽
	_poly(r, [Vector2(0.16, 0.52), Vector2(0.84, 0.52), Vector2(0.72, 0.82), Vector2(0.28, 0.82)], Color(0.66, 0.52, 0.36))
	_ellipse(r, 0.50, 0.52, 0.34, 0.09, c)
	for i in 3:
		draw_arc(_p(r, 0.36 + float(i) * 0.14, 0.36), r.size.x * 0.07, -PI * 0.7, PI * 0.2, 8, Color(0.92, 0.92, 0.88, 0.7), r.size.x * 0.025, true)


func _draw_potion(r: Rect2, c: Color) -> void:
	_poly(r, [Vector2(0.40, 0.12), Vector2(0.60, 0.12), Vector2(0.58, 0.34), Vector2(0.76, 0.62), Vector2(0.68, 0.86), Vector2(0.32, 0.86), Vector2(0.24, 0.62), Vector2(0.42, 0.34)], Color(0.74, 0.78, 0.82, 0.92))
	_poly(r, [Vector2(0.34, 0.52), Vector2(0.66, 0.52), Vector2(0.72, 0.68), Vector2(0.64, 0.80), Vector2(0.36, 0.80), Vector2(0.28, 0.68)], c)
	draw_circle(_p(r, 0.42, 0.64), r.size.x * 0.035, _shade(c, 0.28))
	_poly(r, [Vector2(0.38, 0.06), Vector2(0.62, 0.06), Vector2(0.62, 0.16), Vector2(0.38, 0.16)], Color(0.50, 0.36, 0.22))


func _draw_torch(r: Rect2, c: Color) -> void:
	_line(r, Vector2(0.44, 0.92), Vector2(0.54, 0.42), Color(0.48, 0.34, 0.20), 0.10)
	_poly(r, [Vector2(0.54, 0.42), Vector2(0.42, 0.30), Vector2(0.50, 0.12), Vector2(0.62, 0.06), Vector2(0.68, 0.24), Vector2(0.62, 0.42)], c)
	_poly(r, [Vector2(0.54, 0.34), Vector2(0.52, 0.18), Vector2(0.60, 0.26), Vector2(0.60, 0.38)], Color(1.0, 0.86, 0.42))


func _draw_can(r: Rect2, c: Color) -> void:
	_poly(r, [Vector2(0.26, 0.30), Vector2(0.68, 0.30), Vector2(0.74, 0.82), Vector2(0.22, 0.82)], c)
	_poly(r, [Vector2(0.68, 0.30), Vector2(0.74, 0.82), Vector2(0.58, 0.82), Vector2(0.58, 0.30)], _dark(c, 0.18))
	_line(r, Vector2(0.70, 0.34), Vector2(0.88, 0.22), _dark(c, 0.10), 0.07)
	draw_arc(_p(r, 0.44, 0.30), r.size.x * 0.16, PI, TAU, 12, _dark(c, 0.24), r.size.x * 0.05, true)
	draw_circle(_p(r, 0.86, 0.20), r.size.x * 0.04, Color(0.55, 0.80, 0.90))


func _draw_rod(r: Rect2, c: Color) -> void:
	_line(r, Vector2(0.18, 0.86), Vector2(0.74, 0.12), c, 0.06)
	# 钓线 + 鱼钩（从竿梢垂下）
	_line(r, Vector2(0.74, 0.14), Vector2(0.78, 0.62), Color(0.86, 0.86, 0.82), 0.018)
	draw_arc(_p(r, 0.74, 0.64), r.size.x * 0.06, 0.0, PI, 10, Color(0.86, 0.86, 0.82), r.size.x * 0.02, true)
	# 绕线轮
	draw_circle(_p(r, 0.30, 0.62), r.size.x * 0.055, _dark(c, 0.18))
	draw_circle(_p(r, 0.30, 0.62), r.size.x * 0.022, _shade(c, 0.24))


func _draw_talent(r: Rect2, c: Color) -> void:
	_poly(r, [Vector2(0.50, 0.04), Vector2(0.62, 0.38), Vector2(0.96, 0.50), Vector2(0.62, 0.62), Vector2(0.50, 0.96), Vector2(0.38, 0.62), Vector2(0.04, 0.50), Vector2(0.38, 0.38)], c)
	_poly(r, [Vector2(0.50, 0.18), Vector2(0.58, 0.42), Vector2(0.82, 0.50), Vector2(0.58, 0.58), Vector2(0.50, 0.82), Vector2(0.42, 0.58), Vector2(0.18, 0.50), Vector2(0.42, 0.42)], _shade(c, 0.20))


func _draw_skill(r: Rect2, c: Color) -> void:
	_poly(r, [Vector2(0.62, 0.04), Vector2(0.30, 0.50), Vector2(0.48, 0.50), Vector2(0.36, 0.96), Vector2(0.72, 0.42), Vector2(0.54, 0.42), Vector2(0.68, 0.04)], c)
	_poly(r, [Vector2(0.62, 0.04), Vector2(0.54, 0.42), Vector2(0.68, 0.42), Vector2(0.72, 0.42)], _shade(c, 0.20))


func _draw_campfire(r: Rect2, c: Color) -> void:
	_line(r, Vector2(0.20, 0.78), Vector2(0.82, 0.86), Color(0.44, 0.30, 0.18), 0.09)
	_line(r, Vector2(0.24, 0.86), Vector2(0.80, 0.76), Color(0.52, 0.36, 0.22), 0.08)
	_poly(r, [Vector2(0.50, 0.10), Vector2(0.66, 0.40), Vector2(0.60, 0.58), Vector2(0.50, 0.66), Vector2(0.38, 0.54), Vector2(0.34, 0.38)], c)
	_poly(r, [Vector2(0.50, 0.26), Vector2(0.58, 0.44), Vector2(0.50, 0.58), Vector2(0.42, 0.44)], Color(1.0, 0.84, 0.40))


func _draw_chest(r: Rect2, c: Color) -> void:
	_poly(r, [Vector2(0.18, 0.34), Vector2(0.82, 0.34), Vector2(0.82, 0.82), Vector2(0.18, 0.82)], c)
	_poly(r, [Vector2(0.18, 0.20), Vector2(0.82, 0.20), Vector2(0.82, 0.34), Vector2(0.18, 0.34)], _shade(c, 0.16))
	_poly(r, [Vector2(0.18, 0.50), Vector2(0.82, 0.50), Vector2(0.82, 0.56), Vector2(0.18, 0.56)], _dark(c, 0.24))
	_poly(r, [Vector2(0.46, 0.46), Vector2(0.54, 0.46), Vector2(0.54, 0.62), Vector2(0.46, 0.62)], Color(0.88, 0.74, 0.38))


func _draw_door(r: Rect2, c: Color) -> void:
	_poly(r, [Vector2(0.24, 0.10), Vector2(0.76, 0.10), Vector2(0.76, 0.90), Vector2(0.24, 0.90)], c)
	_poly(r, [Vector2(0.30, 0.16), Vector2(0.70, 0.16), Vector2(0.70, 0.84), Vector2(0.30, 0.84)], _shade(c, 0.10))
	_poly(r, [Vector2(0.64, 0.48), Vector2(0.70, 0.48), Vector2(0.70, 0.60), Vector2(0.64, 0.60)], Color(0.86, 0.72, 0.38))


func _draw_wall(r: Rect2, c: Color) -> void:
	for row in 3:
		for col in 2:
			var x: float = 0.14 + float(col) * 0.36 + (0.08 if row % 2 == 1 else 0.0)
			var y: float = 0.22 + float(row) * 0.24
			_poly(r, [
				Vector2(x, y), Vector2(x + 0.32, y),
				Vector2(x + 0.32, y + 0.20), Vector2(x, y + 0.20),
			], _shade(c, 0.06 if (row + col) % 2 == 0 else -0.06))


func _draw_floor(r: Rect2, c: Color) -> void:
	_poly(r, [Vector2(0.12, 0.62), Vector2(0.50, 0.30), Vector2(0.88, 0.62), Vector2(0.50, 0.90)], c)
	_poly(r, [Vector2(0.12, 0.62), Vector2(0.50, 0.30), Vector2(0.50, 0.50), Vector2(0.24, 0.70)], _shade(c, 0.14))
	_line(r, Vector2(0.50, 0.30), Vector2(0.50, 0.90), _dark(c, 0.20), 0.03)


func _draw_fence(r: Rect2, c: Color) -> void:
	_line(r, Vector2(0.16, 0.34), Vector2(0.84, 0.42), _shade(c, 0.10), 0.08)
	_line(r, Vector2(0.16, 0.60), Vector2(0.84, 0.68), _shade(c, 0.10), 0.08)
	for x in [0.30, 0.58, 0.82]:
		_line(r, Vector2(x, 0.22), Vector2(x, 0.86), c, 0.09)


func _draw_building(r: Rect2, c: Color) -> void:
	_poly(r, [Vector2(0.50, 0.08), Vector2(0.94, 0.42), Vector2(0.06, 0.42)], _shade(c, 0.12))
	_poly(r, [Vector2(0.16, 0.42), Vector2(0.84, 0.42), Vector2(0.84, 0.90), Vector2(0.16, 0.90)], c)
	_poly(r, [Vector2(0.42, 0.62), Vector2(0.58, 0.62), Vector2(0.58, 0.90), Vector2(0.42, 0.90)], _dark(c, 0.28))
	_poly(r, [Vector2(0.24, 0.52), Vector2(0.34, 0.52), Vector2(0.34, 0.62), Vector2(0.24, 0.62)], Color(0.78, 0.82, 0.86))


func _draw_cube(r: Rect2, c: Color) -> void:
	# 默认图标：等距立方（低多边形）
	_poly(r, [Vector2(0.50, 0.10), Vector2(0.88, 0.30), Vector2(0.88, 0.70), Vector2(0.50, 0.90), Vector2(0.12, 0.70), Vector2(0.12, 0.30)], _shade(c, 0.04))
	_poly(r, [Vector2(0.50, 0.10), Vector2(0.88, 0.30), Vector2(0.50, 0.50), Vector2(0.12, 0.30)], _shade(c, 0.18))
	_poly(r, [Vector2(0.50, 0.50), Vector2(0.88, 0.30), Vector2(0.88, 0.70), Vector2(0.50, 0.90)], _dark(c, 0.16))
	_poly(r, [Vector2(0.50, 0.50), Vector2(0.12, 0.30), Vector2(0.12, 0.70), Vector2(0.50, 0.90)], _dark(c, 0.06))
