extends Control
class_name PortraitView
## 圆形角色头像（HUD 左下角）
## SubViewport 实时渲染玩家半身像 + 圆形遮罩 + 青铜圆环；外观/装备变化时刷新
## 不复制玩家模型节点，只复制 appearance 与装备外观覆盖层，避免影响世界内角色。

const VIEW_SIZE: int = 340
const PORTRAIT_SIZE: float = 150.0
const RING_COLOR: Color = Color(0.78, 0.64, 0.36)

var _player: Player3D = null
var _viewport: SubViewport = null
var _model: CharacterModel = null
var _texture_rect: TextureRect = null
var _ring: Panel = null


func setup(p_player: Player3D) -> void:
	_player = p_player
	_build()
	# CharacterModel 的 _ready 在节点入树后才会构建材质，延后一帧再应用外观
	_apply_player_visuals.call_deferred()


func _apply_player_visuals() -> void:
	if _player == null or _model == null:
		return
	_model.set_customization_enabled(true)
	refresh_visuals()


func _build() -> void:
	custom_minimum_size = Vector2(PORTRAIT_SIZE, PORTRAIT_SIZE)
	size = Vector2(PORTRAIT_SIZE, PORTRAIT_SIZE)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	# 圆形底（深灰，避免头像透明处露出世界）
	var bg: Panel = Panel.new()
	bg.size = size
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var bg_style: StyleBoxFlat = StyleBoxFlat.new()
	bg_style.bg_color = Color(0.06, 0.07, 0.09, 0.92)
	bg_style.set_corner_radius_all(int(PORTRAIT_SIZE * 0.5))
	bg.add_theme_stylebox_override("panel", bg_style)
	add_child(bg)

	_viewport = SubViewport.new()
	_viewport.size = Vector2i(VIEW_SIZE, VIEW_SIZE)
	_viewport.own_world_3d = true
	_viewport.transparent_bg = false
	_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_viewport)
	var world: Node3D = Node3D.new()
	_viewport.add_child(world)
	_model = CharacterModel.new()
	world.add_child(_model)
	var env: WorldEnvironment = WorldEnvironment.new()
	var e: Environment = Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.07, 0.075, 0.095)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.86, 0.86, 0.9)
	e.ambient_light_energy = 0.85
	env.environment = e
	world.add_child(env)
	var light: DirectionalLight3D = DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-18, -24, 0)
	light.light_energy = 1.15
	world.add_child(light)
	var cam: Camera3D = Camera3D.new()
	cam.fov = 32.0
	cam.position = Vector3(0, 1.50, 1.15)
	cam.look_at_from_position(Vector3(0, 1.50, 1.15), Vector3(0, 1.45, 0.0))
	world.add_child(cam)

	var tex_holder: Control = Control.new()
	tex_holder.name = "TextureHolder"
	tex_holder.position = Vector2(3, 3)
	tex_holder.size = Vector2(PORTRAIT_SIZE - 6, PORTRAIT_SIZE - 6)
	tex_holder.clip_contents = true
	tex_holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(tex_holder)
	_texture_rect = TextureRect.new()
	_texture_rect.texture = _viewport.get_texture()
	_texture_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_texture_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_texture_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_texture_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var shader: Shader = Shader.new()
	shader.code = "shader_type canvas_item;\nvoid fragment() {\n\tvec2 d = UV - vec2(0.5);\n\tif (length(d) > 0.5) {\n\t\tdiscard;\n\t}\n\tCOLOR = texture(TEXTURE, UV);\n}\n"
	var mat: ShaderMaterial = ShaderMaterial.new()
	mat.shader = shader
	_texture_rect.material = mat
	tex_holder.add_child(_texture_rect)

	# 青铜圆环（盖在头像之上）
	_ring = Panel.new()
	_ring.size = size
	_ring.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var ring_style: StyleBoxFlat = StyleBoxFlat.new()
	ring_style.bg_color = Color(0, 0, 0, 0)
	ring_style.border_color = RING_COLOR
	ring_style.set_border_width_all(3)
	ring_style.set_corner_radius_all(int(PORTRAIT_SIZE * 0.5))
	_ring.add_theme_stylebox_override("panel", ring_style)
	add_child(_ring)


func refresh_visuals() -> void:
	## 同步外观与装备染色（不重建视口）
	if _player == null or _model == null:
		return
	_model.restore_appearance(_player.get_appearance_snapshot())
	_model.set_equipment_visuals(_player.get_equipment_visual_overrides())
	_model.rotation = Vector3.ZERO
	_model.animate(0.0, 0.0, false)
