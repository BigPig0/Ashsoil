extends RefCounted
class_name SkillVfx
## 技能程序化视觉特效：施法闪光/护盾/光束/爆炸/陨石/藤蔓/区域法等
## 全部基于 Godot 内置网格 + Tween + CPUParticles3D 生成，资源缺失也可显示

static func _mat(color: Color, alpha: float = 0.8, emissive: bool = true) -> StandardMaterial3D:
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_color = Color(color.r, color.g, color.b, alpha)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	if emissive:
		mat.emission_enabled = true
		mat.emission = color
		mat.emission_energy_multiplier = 1.8
	return mat


static func _host(parent: Node) -> Node:
	if parent == null:
		return null
	if parent.is_inside_tree():
		var scene: Node = parent.get_tree().current_scene
		return scene if scene != null else parent
	return null


static func spawn_ring(parent: Node, pos: Vector3, radius: float, color: Color, duration: float = 0.45) -> void:
	var host: Node = _host(parent)
	if host == null:
		return
	var ring: MeshInstance3D = MeshInstance3D.new()
	var torus: TorusMesh = TorusMesh.new()
	torus.inner_radius = maxf(radius * 0.82, 0.05)
	torus.outer_radius = maxf(radius, 0.1)
	torus.rings = 24
	torus.ring_segments = 8
	ring.mesh = torus
	var mat: StandardMaterial3D = _mat(color, 0.8)
	ring.material_override = mat
	host.add_child(ring)
	ring.global_position = Vector3(pos.x, pos.y + 0.08, pos.z)
	ring.scale = Vector3(0.45, 0.6, 0.45)
	var tw: Tween = host.create_tween()
	tw.set_parallel(true)
	tw.tween_property(ring, "scale", Vector3(1.35, 1.0, 1.35), duration)
	tw.tween_property(mat, "albedo_color:a", 0.0, duration)
	tw.chain().tween_callback(ring.queue_free)


static func spawn_sphere_burst(parent: Node, pos: Vector3, radius: float, color: Color, duration: float = 0.45) -> void:
	var host: Node = _host(parent)
	if host == null:
		return
	var mi: MeshInstance3D = MeshInstance3D.new()
	var sphere: SphereMesh = SphereMesh.new()
	sphere.radius = maxf(radius, 0.2)
	sphere.height = maxf(radius, 0.2) * 2.0
	sphere.radial_segments = 16
	sphere.rings = 8
	mi.mesh = sphere
	var mat: StandardMaterial3D = _mat(color, 0.45)
	mi.material_override = mat
	host.add_child(mi)
	mi.global_position = pos
	mi.scale = Vector3.ONE * 0.25
	var tw: Tween = host.create_tween()
	tw.set_parallel(true)
	tw.tween_property(mi, "scale", Vector3.ONE * 1.4, duration)
	tw.tween_property(mat, "albedo_color:a", 0.0, duration)
	tw.chain().tween_callback(mi.queue_free)


static func spawn_pillar(parent: Node, pos: Vector3, radius: float, height: float, color: Color, duration: float = 0.6) -> void:
	var host: Node = _host(parent)
	if host == null:
		return
	var mi: MeshInstance3D = MeshInstance3D.new()
	var cyl: CylinderMesh = CylinderMesh.new()
	cyl.top_radius = maxf(radius * 0.25, 0.05)
	cyl.bottom_radius = maxf(radius, 0.1)
	cyl.height = maxf(height, 0.5)
	cyl.radial_segments = 16
	mi.mesh = cyl
	var mat: StandardMaterial3D = _mat(color, 0.55)
	mi.material_override = mat
	host.add_child(mi)
	mi.global_position = Vector3(pos.x, pos.y + height * 0.5, pos.z)
	mi.scale = Vector3(0.6, 0.1, 0.6)
	var tw: Tween = host.create_tween()
	tw.set_parallel(true)
	tw.tween_property(mi, "scale", Vector3(1.0, 1.0, 1.0), minf(duration * 0.35, 0.2))
	tw.tween_property(mat, "albedo_color:a", 0.0, duration)
	tw.chain().tween_callback(mi.queue_free)


static func spawn_particles(parent: Node, pos: Vector3, color: Color, count: int = 14, speed: float = 4.0, lifetime: float = 0.55, gravity: float = -3.0) -> void:
	var host: Node = _host(parent)
	if host == null:
		return
	var p: CPUParticles3D = CPUParticles3D.new()
	p.emitting = false
	p.one_shot = true
	p.amount = maxi(count, 1)
	p.lifetime = lifetime
	p.explosiveness = 0.95
	p.randomness = 0.4
	p.direction = Vector3.UP
	p.spread = 180.0
	p.initial_velocity_min = speed * 0.4
	p.initial_velocity_max = speed
	p.gravity = Vector3(0, gravity, 0)
	p.scale_amount_min = 0.5
	p.scale_amount_max = 1.4
	var mesh: SphereMesh = SphereMesh.new()
	mesh.radius = 0.055
	mesh.height = 0.11
	mesh.radial_segments = 6
	mesh.rings = 3
	mesh.material = _mat(color, 0.95)
	p.mesh = mesh
	host.add_child(p)
	p.global_position = pos
	p.emitting = true
	var tw: Tween = host.create_tween()
	tw.tween_interval(lifetime + 0.25)
	tw.tween_callback(p.queue_free)


static func spawn_beam(parent: Node, from_pos: Vector3, to_pos: Vector3, color: Color, width: float = 0.16, duration: float = 0.28) -> void:
	var host: Node = _host(parent)
	if host == null:
		return
	var delta: Vector3 = to_pos - from_pos
	var length: float = delta.length()
	if length < 0.05:
		return
	var mi: MeshInstance3D = MeshInstance3D.new()
	var box: BoxMesh = BoxMesh.new()
	box.size = Vector3(width, width, length)
	mi.mesh = box
	var mat: StandardMaterial3D = _mat(color, 0.85)
	mi.material_override = mat
	host.add_child(mi)
	mi.global_position = (from_pos + to_pos) * 0.5
	if delta.normalized().cross(Vector3.UP).length() < 0.01:
		mi.look_at(from_pos + delta + Vector3(0.001, 0, 0), Vector3.UP)
	else:
		mi.look_at(to_pos, Vector3.UP)
	var tw: Tween = host.create_tween()
	tw.tween_property(mat, "albedo_color:a", 0.0, duration)
	tw.tween_callback(mi.queue_free)


static func spawn_lightning_arc(parent: Node, from_pos: Vector3, to_pos: Vector3, color: Color, duration: float = 0.28) -> void:
	var delta: Vector3 = to_pos - from_pos
	var dist: float = delta.length()
	if dist < 0.1:
		return
	var segs: int = 4
	var prev: Vector3 = from_pos
	for i in range(1, segs + 1):
		var t: float = float(i) / float(segs)
		var pt: Vector3 = from_pos + delta * t
		if i < segs:
			pt += Vector3(randf_range(-0.35, 0.35), randf_range(-0.2, 0.2), randf_range(-0.35, 0.35)) * minf(dist * 0.15, 0.8)
		spawn_beam(parent, prev, pt, color, 0.13, duration)
		prev = pt
	spawn_sphere_burst(parent, to_pos, 0.6, color, duration)


static func spawn_explosion(parent: Node, pos: Vector3, radius: float, color: Color) -> void:
	spawn_ring(parent, pos, radius, color, 0.4)
	spawn_sphere_burst(parent, pos + Vector3(0, 0.4, 0), radius * 0.65, color, 0.4)
	spawn_particles(parent, pos + Vector3(0, 0.4, 0), color, 16, 5.0, 0.55)


static func spawn_meteor(parent: Node, pos: Vector3, radius: float, color: Color) -> void:
	var host: Node = _host(parent)
	if host == null:
		return
	var mi: MeshInstance3D = MeshInstance3D.new()
	var sphere: SphereMesh = SphereMesh.new()
	sphere.radius = 0.55
	sphere.height = 1.1
	sphere.radial_segments = 12
	sphere.rings = 6
	mi.mesh = sphere
	var mat: StandardMaterial3D = _mat(color, 0.95)
	mi.material_override = mat
	host.add_child(mi)
	var start: Vector3 = pos + Vector3(2.5, 9.0, -1.5)
	mi.global_position = start
	spawn_particles(parent, start, color, 10, 1.5, 0.4, 0.5)
	var tw: Tween = host.create_tween()
	tw.tween_property(mi, "global_position", pos + Vector3(0, 0.3, 0), 0.35).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.tween_callback(func() -> void:
		spawn_explosion(parent, pos, radius, color)
		mi.queue_free()
	)


static func spawn_rocks(parent: Node, pos: Vector3, radius: float, color: Color) -> void:
	var host: Node = _host(parent)
	if host == null:
		return
	for i in 5:
		var mi: MeshInstance3D = MeshInstance3D.new()
		var box: BoxMesh = BoxMesh.new()
		box.size = Vector3(0.5, 0.5, 0.5)
		mi.mesh = box
		mi.material_override = _mat(color, 0.95, false)
		host.add_child(mi)
		var off: Vector3 = Vector3(randf_range(-radius * 0.6, radius * 0.6), 0, randf_range(-radius * 0.6, radius * 0.6))
		mi.global_position = pos + off + Vector3(0, 6.0 + i * 0.5, 0)
		mi.rotation = Vector3(randf() * TAU, randf() * TAU, 0)
		var tw: Tween = host.create_tween()
		tw.tween_interval(i * 0.06)
		tw.tween_property(mi, "global_position", pos + off + Vector3(0, 0.2, 0), 0.3).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		tw.tween_callback(func() -> void:
			spawn_particles(parent, mi.global_position, color, 4, 2.5, 0.35)
			mi.queue_free()
		)


static func spawn_vines(parent: Node, pos: Vector3, radius: float, color: Color, duration: float = 0.9) -> void:
	var host: Node = _host(parent)
	if host == null:
		return
	for i in 7:
		var mi: MeshInstance3D = MeshInstance3D.new()
		var cone: CylinderMesh = CylinderMesh.new()
		cone.top_radius = 0.03
		cone.bottom_radius = 0.12
		cone.height = randf_range(0.9, 1.6)
		cone.radial_segments = 6
		mi.mesh = cone
		mi.material_override = _mat(color, 0.95, false)
		host.add_child(mi)
		var ang: float = TAU * float(i) / 7.0 + randf() * 0.3
		var r: float = radius * randf_range(0.25, 0.85)
		mi.global_position = pos + Vector3(cos(ang) * r, cone.height * 0.45, sin(ang) * r)
		mi.rotation = Vector3(randf_range(-0.25, 0.25), randf() * TAU, randf_range(-0.25, 0.25))
		mi.scale = Vector3(0.2, 0.1, 0.2)
		var tw: Tween = host.create_tween()
		tw.tween_property(mi, "scale", Vector3.ONE, 0.18)
		tw.tween_interval(duration)
		tw.tween_property(mi, "scale", Vector3(0.1, 0.1, 0.1), 0.25)
		tw.tween_callback(mi.queue_free)


static func spawn_marker(parent: Node, pos: Vector3, color: Color, duration: float = 5.0, height: float = 4.0) -> void:
	## 持续标记光柱（探测技能标记目标）：保持可见 duration 秒后淡出
	var host: Node = _host(parent)
	if host == null:
		return
	var mi: MeshInstance3D = MeshInstance3D.new()
	var cyl: CylinderMesh = CylinderMesh.new()
	cyl.top_radius = 0.06
	cyl.bottom_radius = 0.18
	cyl.height = height
	cyl.radial_segments = 10
	mi.mesh = cyl
	var mat: StandardMaterial3D = _mat(color, 0.55)
	mi.material_override = mat
	host.add_child(mi)
	mi.global_position = pos + Vector3(0, height * 0.5, 0)
	spawn_ring(parent, pos, 0.9, color, 0.5)
	var tw: Tween = host.create_tween()
	tw.tween_interval(maxf(duration - 0.4, 0.1))
	tw.tween_property(mat, "albedo_color:a", 0.0, 0.4)
	tw.tween_callback(mi.queue_free)


static func spawn_bubble_on(target: Node3D, color: Color, duration: float, radius: float = 0.85) -> void:
	if target == null or not is_instance_valid(target) or not target.is_inside_tree():
		return
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.name = "SkillBubble"
	var sphere: SphereMesh = SphereMesh.new()
	sphere.radius = radius
	sphere.height = radius * 2.1
	sphere.radial_segments = 20
	sphere.rings = 10
	mi.mesh = sphere
	var mat: StandardMaterial3D = _mat(color, 0.28)
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi.material_override = mat
	target.add_child(mi)
	mi.position = Vector3(0, 1.0, 0)
	var tw: Tween = target.create_tween()
	tw.tween_property(mi, "scale", Vector3(1.08, 1.08, 1.08), 0.5).set_trans(Tween.TRANS_SINE)
	tw.tween_property(mi, "scale", Vector3(1.0, 1.0, 1.0), 0.5).set_trans(Tween.TRANS_SINE)
	tw.tween_interval(maxf(duration - 1.0, 0.05))
	tw.tween_property(mat, "albedo_color:a", 0.0, 0.35)
	tw.tween_callback(mi.queue_free)


static func spawn_cast_flash(parent: Node, pos: Vector3, skill: Dictionary, affinity_name: String) -> void:
	## 施法通用视觉：职业系别色环 + 粒子 + 类别专属图形
	var color: Color = SkillResolver.color_for(skill)
	var anim: String = str(skill.get("animation", ""))
	spawn_ring(parent, pos, 1.1, color, 0.4)
	spawn_particles(parent, pos + Vector3(0, 0.6, 0), color, 14, 4.0, 0.5)
	spawn_pillar(parent, pos, 0.55, 2.2, color, 0.45)
	if anim.contains("heal") or anim.contains("life_") or anim.contains("purify") or anim.contains("resurrect") or anim.contains("blessing") or anim.contains("divine"):
		spawn_pillar(parent, pos, 0.75, 3.0, Color(0.5, 1.0, 0.65), 0.7)
		spawn_particles(parent, pos + Vector3(0, 0.3, 0), Color(0.55, 1.0, 0.65), 18, 2.5, 0.9, 1.2)
	elif anim.contains("stealth") or anim.contains("void") or anim.contains("teleport") or anim.contains("flash_step") or anim.contains("flight") or anim.contains("wind_step"):
		spawn_sphere_burst(parent, pos + Vector3(0, 0.9, 0), 1.0, color, 0.45)
		spawn_particles(parent, pos + Vector3(0, 0.9, 0), color, 10, 3.0, 0.45, 0.5)
	elif anim.contains("meteor") or anim.contains("rockfall") or anim.contains("punishment") or anim.contains("lightning") or anim.contains("thunder") or anim.contains("storm"):
		spawn_lightning_arc(parent, pos + Vector3(0, 4.5, 0), pos + Vector3(0, 0.3, 0), color, 0.3)
	elif anim.contains("shield") or anim.contains("barrier") or anim.contains("mirror") or anim.contains("iron_skin") or anim.contains("armor") or anim.contains("diamond") or anim.contains("void_walk"):
		spawn_sphere_burst(parent, pos + Vector3(0, 0.9, 0), 1.1, color, 0.55)
	elif anim.contains("vine") or anim.contains("bloom") or anim.contains("growth") or anim.contains("tree") or anim.contains("forest") or anim.contains("thorn") or anim.contains("parasitic"):
		spawn_vines(parent, pos, 1.6, color, 0.5)
	spawn_sphere_burst(parent, pos + Vector3(0, 0.4, 0), 0.9, color, 0.35)
	if affinity_name != "":
		pass


static func make_zone_visual(zone: Node3D, kind: String, radius: float, color: Color, duration: float, direction: Vector3) -> void:
	## 持续区域视觉（挂载到 SkillZone3D 节点，随节点销毁）
	var disc: MeshInstance3D = MeshInstance3D.new()
	var cyl: CylinderMesh = CylinderMesh.new()
	cyl.top_radius = radius
	cyl.bottom_radius = radius
	cyl.height = 0.06
	cyl.radial_segments = 24
	disc.mesh = cyl
	var disc_mat: StandardMaterial3D = _mat(color, 0.22)
	disc.material_override = disc_mat
	disc.position = Vector3(0, 0.06, 0)
	zone.add_child(disc)
	var ring: MeshInstance3D = MeshInstance3D.new()
	var torus: TorusMesh = TorusMesh.new()
	torus.inner_radius = maxf(radius * 0.9, 0.1)
	torus.outer_radius = radius
	ring.mesh = torus
	ring.material_override = _mat(color, 0.7)
	ring.position = Vector3(0, 0.1, 0)
	zone.add_child(ring)
	match kind:
		"fire", "fire_aura":
			for i in 5:
				var flame: MeshInstance3D = MeshInstance3D.new()
				var cone: CylinderMesh = CylinderMesh.new()
				cone.top_radius = 0.08
				cone.bottom_radius = 0.45
				cone.height = 1.4
				cone.radial_segments = 8
				flame.mesh = cone
				flame.material_override = _mat(Color(1.0, 0.45, 0.1), 0.55)
				var ang: float = TAU * float(i) / 5.0
				var rr: float = radius * 0.55
				flame.position = Vector3(cos(ang) * rr, 0.7, sin(ang) * rr)
				zone.add_child(flame)
			spawn_particles(zone, Vector3(0, 0.5, 0), Color(1.0, 0.55, 0.15), 18, 2.4, 1.0, 0.6)
		"ice":
			for i in 8:
				var shard: MeshInstance3D = MeshInstance3D.new()
				var cone2: CylinderMesh = CylinderMesh.new()
				cone2.top_radius = 0.02
				cone2.bottom_radius = 0.18
				cone2.height = randf_range(0.7, 1.5)
				cone2.radial_segments = 6
				shard.mesh = cone2
				shard.material_override = _mat(Color(0.6, 0.9, 1.0), 0.75)
				var ang2: float = TAU * float(i) / 8.0
				var rr2: float = radius * randf_range(0.3, 0.85)
				shard.position = Vector3(cos(ang2) * rr2, cone2.height * 0.45, sin(ang2) * rr2)
				zone.add_child(shard)
		"lightning", "energy":
			spawn_particles(zone, Vector3(0, 1.2, 0), color, 20, 3.5, 0.8, 0.0)
			var halo: MeshInstance3D = MeshInstance3D.new()
			var torus2: TorusMesh = TorusMesh.new()
			torus2.inner_radius = radius * 0.45
			torus2.outer_radius = radius * 0.5
			halo.mesh = torus2
			halo.material_override = _mat(color, 0.55)
			halo.position = Vector3(0, 1.8, 0)
			halo.rotation = Vector3(PI / 2.0, 0, 0)
			zone.add_child(halo)
		"wind":
			for i in 6:
				var band: MeshInstance3D = MeshInstance3D.new()
				var t3: TorusMesh = TorusMesh.new()
				t3.inner_radius = maxf(radius * (0.35 + i * 0.08) - 0.06, 0.05)
				t3.outer_radius = radius * (0.35 + i * 0.08)
				band.mesh = t3
				band.material_override = _mat(Color(0.75, 1.0, 0.85), 0.5)
				band.position = Vector3(0, 0.35 + i * 0.42, 0)
				band.rotation = Vector3(0.15 * (i % 2), 0, 0.12)
				zone.add_child(band)
		"plant":
			spawn_vines(zone, Vector3.ZERO, radius, Color(0.4, 0.85, 0.35), duration)
		"gravity", "shadow":
			spawn_particles(zone, Vector3(0, 1.0, 0), color, 16, 1.6, 1.2, 0.4)
			var orb: MeshInstance3D = MeshInstance3D.new()
			var sm: SphereMesh = SphereMesh.new()
			sm.radius = 0.35
			sm.height = 0.7
			orb.mesh = sm
			orb.material_override = _mat(color, 0.75)
			orb.position = Vector3(0, 1.4, 0)
			zone.add_child(orb)
		"heal":
			spawn_particles(zone, Vector3(0, 0.4, 0), Color(0.5, 1.0, 0.6), 16, 1.8, 1.0, 1.0)
		"shadow_clone":
			var clone: MeshInstance3D = MeshInstance3D.new()
			var cap: CapsuleMesh = CapsuleMesh.new()
			cap.radius = 0.3
			cap.height = 1.5
			clone.mesh = cap
			clone.material_override = _mat(Color(0.25, 0.1, 0.4), 0.75)
			clone.position = Vector3(0.9, 0.75, 0)
			zone.add_child(clone)
	if direction.length_squared() > 0.01:
		zone.rotation.y = atan2(direction.x, direction.z)


static func spawn_block_wall(zone: Node3D, length: float, height: float, kind: String, color: Color) -> void:
	## 阻挡型技能（荆棘墙/飓风墙）：半透明墙体视觉
	var mi: MeshInstance3D = MeshInstance3D.new()
	var box: BoxMesh = BoxMesh.new()
	box.size = Vector3(maxf(length, 1.0), maxf(height, 1.0), 0.35)
	mi.mesh = box
	mi.material_override = _mat(color, 0.45)
	mi.position = Vector3(0, height * 0.5, 0)
	zone.add_child(mi)
	if kind == "plant":
		for i in 5:
			var thorn: MeshInstance3D = MeshInstance3D.new()
			var cone: CylinderMesh = CylinderMesh.new()
			cone.top_radius = 0.02
			cone.bottom_radius = 0.16
			cone.height = 2.0
			cone.radial_segments = 6
			thorn.mesh = cone
			thorn.material_override = _mat(Color(0.35, 0.75, 0.3), 0.85, false)
			thorn.position = Vector3(-length * 0.4 + i * length * 0.2, 1.0, 0)
			zone.add_child(thorn)
	else:
		spawn_particles(zone, Vector3(0, 1.0, 0), Color(0.75, 1.0, 0.85), 14, 2.2, 0.7, 0.0)
